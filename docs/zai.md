# z.ai fork

This fork of T3 Code (branch `zai`, the default here) adds a **z.ai** provider: GLM models through
z.ai's GLM Coding Plan, with the plan's 5-hour, weekly and monthly limits in T3's usage views.

It runs **its own copy of Claude Code** with its own config folder (`~/.t3/zai/`), so your normal
Claude provider, `claude` command and `~/.claude` stay exactly as they are.

## What differs from upstream

| File | Change |
| --- | --- |
| `apps/server/src/provider/zai.ts` (new) | Detects z.ai endpoints, reads plan limits, shows only GLM models |
| `apps/server/src/provider/ClaudeProvider.ts` | Calls it for Claude instances pointed at z.ai (a few lines) |
| `apps/server/src/provider/Drivers/ClaudeSkills.ts` | Reads `ANTHROPIC_AUTH_TOKEN` from Claude settings (1 line) |
| `packages/shared/src/cliRelease.ts`, `scripts/install.sh` | `t3 update` and the installer use this repo's releases |
| `scripts/zai/setup.sh` (new) | Installs the Claude Code copy, the z.ai config and the provider |
| `.github/workflows/zai-release.yml` (new) | Builds `darwin-arm64` and `linux-x64` archives, publishes a release |

Releases are tagged `v<upstream version>-zai.<n>`. A job on the home server (agent-ops
`t3code-zai`) rebases this branch onto each new upstream stable release, starts the release
workflow and sends a notification. A conflicting rebase becomes a board ticket instead.

## Set up a Mac (or Linux machine)

1. **Install the fork's `t3`** (replaces the official `t3` command; keeps `~/.t3/userdata`):

   ```sh
   curl -fsSL https://raw.githubusercontent.com/yurasmetanka/t3code/zai/scripts/install.sh | sh
   t3 --version            # t3 v0.1.16-zai.1 or newer
   ```

2. **Run it as the background service** (it serves the same `~/.t3` your desktop app uses):

   ```sh
   t3 service install
   ```

3. **Point the desktop app at it.** In the T3 Code desktop app, switch off
   **Settings → Environments → Local environment** (the app restarts). Then connect it to the service:
   run `t3 pair` and open the `t3code://pair` link it prints, or use T3 Connect (`t3 up --connect`).
   Your threads are still there: the service uses the same data folder.

4. **Add z.ai** (asks for your z.ai API key once):

   ```sh
   curl -fsSL https://raw.githubusercontent.com/yurasmetanka/t3code/zai/scripts/zai/setup.sh | sh
   ```

   This also installs a nightly `t3 update --yes` (05:00) so the machine follows the fork's releases.
   Turn it off with `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.t3code-zai.update.plist`.

**z.ai** then appears in **Settings → Providers** and in the model picker (GLM-5.4, GLM-5.3 Flash).

## Everyday

- **Update now:** `t3 update --yes`.
- **Update the z.ai Claude Code copy or change the key:** run the setup script again
  (`ZAI_API_KEY=... sh setup.sh` to replace the key).
- **Other GLM models:** add them under the z.ai provider's custom models in **Settings → Providers**,
  or set `ZAI_MODEL` / `ZAI_FAST_MODEL` when running the setup script.
- **Go back to upstream:** `curl -fsSL https://t3.codes/install.sh | sh` (or
  `T3CODE_VERSION=<version>` with the official installer), then `t3 service restart`.

## Notes

- Plan limits come from z.ai's console endpoint (`/api/monitor/usage/quota/limit`), which z.ai does
  not document; if it changes, the limits show as unavailable and chats keep working.
- The macOS build is signed ad hoc (no Apple Developer ID). `t3` downloads it without a quarantine
  flag, so Gatekeeper does not block it.
