// Fork-only: z.ai (GLM Coding Plan) support for Claude instances whose ANTHROPIC_BASE_URL points at
// z.ai's Anthropic-compatible endpoint. Kept in one file so upstream rebases touch little else.
import type { ServerProviderUsageLimits, ServerProviderUsageWindow } from "@t3tools/contracts";
import * as Duration from "effect/Duration";
import * as Effect from "effect/Effect";

import {
  clampPercent,
  makeUnavailableUsageLimits,
  makeUsageLimits,
} from "@t3tools/provider-core/server/usageLimits";

const ZAI_HOSTS: Readonly<Record<string, string>> = {
  "api.z.ai": "https://api.z.ai",
  "open.bigmodel.cn": "https://open.bigmodel.cn",
};

const QUOTA_TIMEOUT = Duration.seconds(10);

/** The z.ai origin a Claude base URL points at, or undefined for any other endpoint. */
export function zaiOrigin(baseUrl: string | undefined): string | undefined {
  const url = URL.parse(baseUrl?.trim() ?? "");
  return url === null ? undefined : ZAI_HOSTS[url.hostname];
}

export const ZAI_AUTH_METADATA = { type: "zai", label: "z.ai GLM Coding Plan" } as const;

interface ZaiQuotaLimit {
  readonly type?: unknown;
  readonly unit?: unknown;
  readonly number?: unknown;
  readonly percentage?: unknown;
  readonly nextResetTime?: unknown;
}

// z.ai encodes a window as `number` × `unit`: unit 3 is hours, 6 is weeks, 5 is months.
function windowFor(limit: ZaiQuotaLimit): Omit<ServerProviderUsageWindow, "usedPercent"> | undefined {
  if (limit.type === "TOKENS_LIMIT" && limit.unit === 3 && limit.number === 5) {
    return { id: "five_hour", kind: "session", label: "Session", windowDurationMins: 5 * 60 };
  }
  if (limit.type === "TOKENS_LIMIT" && limit.unit === 6 && limit.number === 1) {
    return { id: "seven_day", kind: "weekly", label: "Weekly", windowDurationMins: 7 * 24 * 60 };
  }
  if (limit.type === "TIME_LIMIT") {
    return { id: "mcp_monthly", kind: "monthly", label: "Web tools (monthly)" };
  }
  return undefined;
}

/** Maps z.ai's quota response (`{ data: { limits: [...] } }`) to T3 usage windows. */
export function zaiQuotaToUsageLimits(body: unknown, checkedAt: string): ServerProviderUsageLimits {
  const envelope = body as { success?: unknown; msg?: unknown; data?: { limits?: unknown } } | null;
  // z.ai answers HTTP 200 with `{ success: false, code: 401, msg }` for a bad key.
  if (envelope?.success === false) {
    return makeUnavailableUsageLimits({
      checkedAt,
      reason: "probeFailed",
      message: `z.ai: ${typeof envelope.msg === "string" ? envelope.msg : "quota request failed"}`,
    });
  }
  const data = envelope?.data;
  const limits = Array.isArray(data?.limits) ? (data.limits as ReadonlyArray<ZaiQuotaLimit>) : [];
  const windows: ServerProviderUsageWindow[] = [];
  for (const limit of limits) {
    const window = windowFor(limit);
    if (window === undefined || windows.some((existing) => existing.id === window.id)) continue;
    const resetsAt =
      typeof limit.nextResetTime === "number" && Number.isFinite(limit.nextResetTime)
        ? new Date(limit.nextResetTime).toISOString()
        : undefined;
    windows.push({
      ...window,
      usedPercent: clampPercent(typeof limit.percentage === "number" ? limit.percentage : 0),
      ...(resetsAt ? { resetsAt } : {}),
    });
  }
  return windows.length === 0
    ? makeUnavailableUsageLimits({
        checkedAt,
        reason: "probeFailed",
        message: "z.ai returned no quota windows.",
      })
    : makeUsageLimits({ checkedAt, windows });
}

/** Reads the plan's quota windows. Uses z.ai's console endpoint, which is not a documented API. */
export const fetchZaiUsageLimits = Effect.fn("fetchZaiUsageLimits")(function* (input: {
  readonly origin: string;
  readonly token: string | undefined;
  readonly checkedAt: string;
}) {
  const { origin, token, checkedAt } = input;
  if (!token?.trim()) {
    return makeUnavailableUsageLimits({
      checkedAt,
      reason: "probeFailed",
      message: "Set ANTHROPIC_AUTH_TOKEN to your z.ai API key to see plan limits.",
    });
  }
  return yield* Effect.tryPromise(async (signal) => {
    const response = await fetch(`${origin}/api/monitor/usage/quota/limit`, {
      headers: { Authorization: token.trim(), Accept: "application/json" },
      signal,
    });
    if (!response.ok) throw new Error(`z.ai quota request failed with HTTP ${response.status}`);
    return zaiQuotaToUsageLimits(await response.json(), checkedAt);
  }).pipe(
    Effect.timeout(QUOTA_TIMEOUT),
    Effect.tapError((cause) => Effect.logWarning("Could not read z.ai plan limits.", { cause })),
    Effect.orElseSucceed(() =>
      makeUnavailableUsageLimits({
        checkedAt,
        reason: "probeFailed",
        message: "Could not read z.ai plan limits.",
      }),
    ),
  );
});

/** z.ai serves GLM, so Claude's bundled models would only be remapped; show the GLM ones. */
export function zaiModels<M extends { readonly isCustom: boolean }>(
  models: ReadonlyArray<M>,
): ReadonlyArray<M> {
  const custom = models.filter((model) => model.isCustom);
  return custom.length > 0 ? custom : models;
}
