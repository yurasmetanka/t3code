#!/bin/sh
# Fork-only: set up the z.ai provider for T3 Code.
#
#   curl -fsSL https://raw.githubusercontent.com/yurasmetanka/t3code/zai/scripts/zai/setup.sh | sh
#
# What it does (run it again any time; it only refreshes):
#   1. Downloads its own copy of Claude Code into ~/.t3/zai/bin/claude (checksum-verified, from
#      Anthropic's release bucket). Your normal `claude` and ~/.claude are never touched, and this
#      copy's auto-updater is off, so it never rewrites your main install.
#   2. Writes a separate Claude config dir, ~/.t3/zai/claude-config, pointing at z.ai's
#      Anthropic-compatible endpoint with your z.ai API key (asked once, kept there with mode 600).
#   3. Adds a "z.ai" provider to T3 Code ($T3CODE_HOME/userdata/settings.json) that runs that copy.
#
# Options (environment variables):
#   ZAI_API_KEY        your z.ai key (otherwise it is asked for, or the saved one is kept)
#   ZAI_REGION         global (api.z.ai, default) or cn (open.bigmodel.cn)
#   ZAI_MODEL          main model (default glm-5.4[1m]);  ZAI_FAST_MODEL (default glm-5.3-flash[1m])
#   CLAUDE_VERSION     Claude Code version to install (default: Anthropic's "stable")
#   T3CODE_HOME        T3 home (default ~/.t3)
set -eu

t3_home="${T3CODE_HOME:-$HOME/.t3}"
zai_dir="$t3_home/zai"
bin_dir="$zai_dir/bin"
config_dir="$zai_dir/claude-config"
settings="$t3_home/userdata/settings.json"
download_base="https://downloads.claude.ai/claude-code-releases"
model="${ZAI_MODEL:-glm-5.4[1m]}"
fast_model="${ZAI_FAST_MODEL:-glm-5.3-flash[1m]}"
case "${ZAI_REGION:-global}" in
  global) base_url="https://api.z.ai/api/anthropic" ;;
  cn) base_url="https://open.bigmodel.cn/api/anthropic" ;;
  *) echo "ZAI_REGION must be global or cn" >&2; exit 1 ;;
esac

say() { printf '==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

if command -v jq >/dev/null 2>&1; then json=jq
elif command -v python3 >/dev/null 2>&1; then json=python3
else fail "jq or python3 is required"; fi

if command -v sha256sum >/dev/null 2>&1; then sha() { sha256sum "$1" | cut -d' ' -f1; }
else sha() { shasum -a 256 "$1" | cut -d' ' -f1; }; fi

# --- 1. Claude Code copy -------------------------------------------------------------------------
os="$(uname -s)"; arch="$(uname -m)"
case "$arch" in x86_64 | amd64) arch=x64 ;; arm64 | aarch64) arch=arm64 ;; *) fail "unsupported CPU $arch" ;; esac
case "$os" in
  Darwin) platform="darwin-$arch" ;;
  Linux)
    if ldd /bin/ls 2>&1 | grep -q musl; then platform="linux-$arch-musl"; else platform="linux-$arch"; fi ;;
  *) fail "unsupported OS $os" ;;
esac

version="${CLAUDE_VERSION:-$(curl -fsSL "$download_base/stable")}"
case "$version" in [0-9]*.[0-9]*.[0-9]*) ;; *) fail "could not read Claude Code's stable version" ;; esac
installed=""
[ -x "$bin_dir/claude" ] && installed="$("$bin_dir/claude" --version 2>/dev/null | cut -d' ' -f1 || true)"
if [ "$installed" = "$version" ]; then
  say "Claude Code $version is already installed in $bin_dir"
else
  say "Downloading Claude Code $version ($platform)"
  manifest="$(curl -fsSL "$download_base/$version/manifest.json")"
  if [ "$json" = jq ]; then
    checksum="$(printf '%s' "$manifest" | jq -r --arg p "$platform" '.platforms[$p].checksum // empty')"
  else
    checksum="$(printf '%s' "$manifest" | python3 -c 'import json,sys; print(json.load(sys.stdin)["platforms"].get(sys.argv[1],{}).get("checksum",""))' "$platform")"
  fi
  [ -n "$checksum" ] || fail "Claude Code $version has no build for $platform"
  mkdir -p "$bin_dir"
  tmp="$bin_dir/.claude.download"
  curl -fL --progress-bar -o "$tmp" "$download_base/$version/$platform/claude"
  [ "$(sha "$tmp")" = "$checksum" ] || { rm -f "$tmp"; fail "checksum mismatch for the Claude Code download"; }
  chmod 755 "$tmp"
  mv -f "$tmp" "$bin_dir/claude"
fi

# --- 2. Separate Claude config pointing at z.ai --------------------------------------------------
mkdir -p "$config_dir"
chmod 700 "$zai_dir" "$config_dir"
claude_settings="$config_dir/settings.json"
key="${ZAI_API_KEY:-}"
if [ -z "$key" ] && [ -f "$claude_settings" ]; then
  if [ "$json" = jq ]; then key="$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // empty' "$claude_settings")"
  else key="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("env",{}).get("ANTHROPIC_AUTH_TOKEN",""))' "$claude_settings")"; fi
fi
if [ -z "$key" ]; then
  [ -r /dev/tty ] || fail "set ZAI_API_KEY (no terminal to ask for it)"
  printf 'z.ai API key (https://z.ai/manage-apikey/apikey-list): ' >/dev/tty
  stty -echo </dev/tty 2>/dev/null || true
  IFS= read -r key </dev/tty || true
  stty echo </dev/tty 2>/dev/null || true
  printf '\n' >/dev/tty
  [ -n "$key" ] || fail "no API key given"
fi

say "Writing $claude_settings"
umask 077
if [ "$json" = jq ]; then
  existing="{}"; [ -f "$claude_settings" ] && existing="$(cat "$claude_settings")"
  printf '%s' "$existing" | jq --arg key "$key" --arg url "$base_url" --arg model "$model" --arg fast "$fast_model" '
    .env = ((.env // {}) + {
      ANTHROPIC_BASE_URL: $url,
      ANTHROPIC_AUTH_TOKEN: $key,
      ANTHROPIC_DEFAULT_OPUS_MODEL: $model,
      ANTHROPIC_DEFAULT_SONNET_MODEL: $model,
      ANTHROPIC_DEFAULT_HAIKU_MODEL: $fast,
      CLAUDE_CODE_AUTO_COMPACT_WINDOW: "1000000",
      API_TIMEOUT_MS: "3000000",
      DISABLE_AUTOUPDATER: "1",
      CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1"
    })' >"$claude_settings.tmp"
else
  python3 - "$claude_settings" "$key" "$base_url" "$model" "$fast_model" <<'PY'
import json, os, sys
path, key, url, model, fast = sys.argv[1:]
data = json.load(open(path)) if os.path.exists(path) else {}
data.setdefault("env", {}).update({
    "ANTHROPIC_BASE_URL": url, "ANTHROPIC_AUTH_TOKEN": key,
    "ANTHROPIC_DEFAULT_OPUS_MODEL": model, "ANTHROPIC_DEFAULT_SONNET_MODEL": model,
    "ANTHROPIC_DEFAULT_HAIKU_MODEL": fast, "CLAUDE_CODE_AUTO_COMPACT_WINDOW": "1000000",
    "API_TIMEOUT_MS": "3000000", "DISABLE_AUTOUPDATER": "1",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"})
json.dump(data, open(path + ".tmp", "w"), indent=2)
PY
fi
mv -f "$claude_settings.tmp" "$claude_settings"
# Skip Claude Code's first-run screens in this config dir; T3 drives it headless.
[ -f "$config_dir/.claude.json" ] || printf '{"hasCompletedOnboarding": true}\n' >"$config_dir/.claude.json"
umask 022

# --- 3. The z.ai provider in T3 Code -------------------------------------------------------------
mkdir -p "$(dirname "$settings")"
[ -f "$settings" ] || printf '{}\n' >"$settings"
say "Adding the z.ai provider to $settings"
if [ "$json" = jq ]; then
  jq --arg bin "$bin_dir/claude" --arg home "$config_dir" --arg model "$model" --arg fast "$fast_model" '
    .providerInstances = ((.providerInstances // {}) | .zai = ((.zai // {}) + {
      driver: "claudeAgent",
      displayName: "z.ai",
      accentColor: "#2563eb",
      config: (((.zai.config) // {}) + {
        binaryPath: $bin,
        homePath: $home,
        customModels: [
          {slug: $model, name: "GLM-5.4"},
          {slug: $fast, name: "GLM-5.3 Flash"}
        ]
      })
    }))' "$settings" >"$settings.tmp"
else
  python3 - "$settings" "$bin_dir/claude" "$config_dir" "$model" "$fast_model" <<'PY'
import json, sys
path, binary, home, model, fast = sys.argv[1:]
data = json.load(open(path))
zai = data.setdefault("providerInstances", {}).setdefault("zai", {})
zai.update({"driver": "claudeAgent", "displayName": "z.ai", "accentColor": "#2563eb"})
zai.setdefault("config", {}).update({"binaryPath": binary, "homePath": home, "customModels": [
    {"slug": model, "name": "GLM-5.4"}, {"slug": fast, "name": "GLM-5.3 Flash"}]})
json.dump(data, open(path + ".tmp", "w"), indent=2)
PY
fi
mv -f "$settings.tmp" "$settings"

# --- 4. Nightly self-update of the fork's `t3` ---------------------------------------------------
# The fork publishes releases on GitHub; T3's own Update button only knows upstream versions, so a
# nightly `t3 update --yes` (05:00) keeps this machine on the fork's newest build.
t3_bin="$(command -v t3 || true)"
if [ "${ZAI_AUTO_UPDATE:-1}" != 0 ] && [ -n "$t3_bin" ] && "$t3_bin" --version 2>/dev/null | grep -q -- '-zai\.'; then
  update_log="$zai_dir/update.log"
  case "$os" in
    Darwin)
      label="com.t3code-zai.update"
      plist="$HOME/Library/LaunchAgents/$label.plist"
      mkdir -p "$(dirname "$plist")"
      cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$t3_bin</string><string>update</string><string>--yes</string></array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>5</integer><key>Minute</key><integer>0</integer></dict>
  <key>StandardOutPath</key><string>$update_log</string>
  <key>StandardErrorPath</key><string>$update_log</string>
</dict></plist>
PLIST
      launchctl bootout "gui/$(id -u)" "$plist" 2>/dev/null || true
      launchctl bootstrap "gui/$(id -u)" "$plist"
      say "Nightly update at 05:00 installed (launchd $label, log $update_log)" ;;
    Linux)
      unit_dir="$HOME/.config/systemd/user"
      mkdir -p "$unit_dir"
      printf '[Unit]\nDescription=Update the z.ai T3 Code fork\n\n[Service]\nType=oneshot\nExecStart=%s update --yes\n' \
        "$t3_bin" >"$unit_dir/t3-zai-update.service"
      printf '[Unit]\nDescription=Nightly z.ai T3 Code update\n\n[Timer]\nOnCalendar=*-*-* 05:00:00\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' \
        >"$unit_dir/t3-zai-update.timer"
      systemctl --user daemon-reload && systemctl --user enable --now t3-zai-update.timer >/dev/null
      say "Nightly update at 05:00 installed (systemd user timer t3-zai-update)" ;;
  esac
else
  say "Skipped the nightly update: \`t3\` here is not the z.ai fork (install it first, see docs/zai.md)."
fi

say "Done. Open T3 Code: Settings -> Providers shows \"z.ai\" (a running T3 picks it up by itself)."
say "Re-run this script to update its Claude Code copy or change the key (ZAI_API_KEY=...)."
