import { describe, expect, it } from "vitest";

import { zaiModels, zaiOrigin, zaiQuotaToUsageLimits } from "./zai.ts";

describe("zai", () => {
  it("recognizes z.ai endpoints only", () => {
    expect(zaiOrigin("https://api.z.ai/api/anthropic")).toBe("https://api.z.ai");
    expect(zaiOrigin("https://open.bigmodel.cn/api/anthropic")).toBe("https://open.bigmodel.cn");
    expect(zaiOrigin("https://openrouter.ai/api")).toBeUndefined();
    expect(zaiOrigin(undefined)).toBeUndefined();
  });

  it("maps the 5-hour, weekly and MCP windows", () => {
    const reset = Date.UTC(2026, 11, 13, 5, 0, 0);
    const limits = zaiQuotaToUsageLimits(
      {
        data: {
          limits: [
            { type: "TOKENS_LIMIT", unit: 3, number: 5, percentage: 42.5, nextResetTime: reset },
            { type: "TOKENS_LIMIT", unit: 6, number: 1, percentage: 7 },
            { type: "TIME_LIMIT", percentage: 120 },
          ],
        },
      },
      "2026-12-13T00:00:00.000Z",
    );
    expect(limits.unavailable).toBeUndefined();
    expect(limits.windows.map((window) => [window.id, window.kind, window.usedPercent])).toEqual([
      ["five_hour", "session", 42.5],
      ["seven_day", "weekly", 7],
      ["mcp_monthly", "monthly", 100],
    ]);
    expect(limits.windows[0]?.resetsAt).toBe(new Date(reset).toISOString());
  });

  it("surfaces z.ai's error for a rejected key", () => {
    const limits = zaiQuotaToUsageLimits(
      { code: 401, msg: "token expired or incorrect", success: false },
      "2026-12-13T00:00:00.000Z",
    );
    expect(limits.unavailable?.message).toBe("z.ai: token expired or incorrect");
  });

  it("reports no windows as unavailable", () => {
    expect(zaiQuotaToUsageLimits({ data: {} }, "2026-12-13T00:00:00.000Z").unavailable?.reason).toBe(
      "probeFailed",
    );
  });

  it("keeps only custom GLM models when there are any", () => {
    const models = [
      { slug: "claude-opus-5-5", isCustom: false },
      { slug: "glm-5.4[1m]", isCustom: true },
    ];
    expect(zaiModels(models).map((model) => model.slug)).toEqual(["glm-5.4[1m]"]);
    expect(zaiModels([models[0]!])).toHaveLength(1);
  });
});
