---
name: codex-reconnecting-fix
description: Diagnose and fix Codex Desktop repeatedly showing "Reconnecting", "request timed out", or "正在重新连接" when TUN mode is off, especially on macOS with local proxy clients such as Clash, Mihomo, or mixed HTTP/SOCKS proxies. Use when the user asks to make Codex work without TUN, configure Codex proxy variables, inspect local proxy ports, apply launchctl proxy environment variables for GUI launches, verify the fix, restart guidance, or safely roll back those proxy changes.
---

# Codex Reconnecting Fix

## Core Rule

Do not write files or change `launchctl` until the user has seen the detected proxy type, port, target path, and exact planned changes. After the user confirms, use the one-shot `fix` command so `.env`, `launchctl`, and verification stay in sync.

Prefer HTTP or Mixed ports. Do not treat SOCKS5-only ports as HTTP. If only SOCKS5 is found, stop and ask the user to enable an HTTP or Mixed port. Only use SOCKS5 fallback when the user explicitly confirms they cannot enable HTTP/Mixed and wants the fallback.

## One-Shot Workflow

1. Run read-only diagnosis first:

   ```bash
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh check
   ```

2. Preview every planned change before writing:

   ```bash
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh preview --home "$HOME"
   ```

   Show the user:
   - target file path, normally `$HOME/.codex/.env`
   - detected proxy type and port
   - whether `.env` exists
   - complete resulting `.env` content
   - complete planned `launchctl` variables

3. If the user confirms, run the one-shot fix:

   ```bash
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh fix --home "$HOME"
   ```

   This command:
   - creates or updates `$HOME/.codex/.env`, preserving unrelated settings
   - applies matching `launchctl setenv` values for Finder, Dock, and Spotlight launches
   - verifies `launchctl`, proxied `chatgpt.com`, and existing Codex process inheritance

4. If the user only wants to check current status, run:

   ```bash
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh verify --home "$HOME"
   ```

5. Roll back if needed:

   ```bash
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh rollback-launchctl
   /Users/lg/.codex/skills/codex-reconnecting-fix/scripts/codex-reconnect-proxy.sh rollback-env --home "$HOME"
   ```

## Interpretation

- If direct `curl https://chatgpt.com` times out but proxied curl succeeds, the network path needs the proxy.
- If Codex Desktop is already running and `ps eww -p <pid>` lacks proxy variables, the fix is still correct but will not affect those old processes. Tell the user to fully quit Codex Desktop with `Cmd+Q`, confirm no `/Applications/Codex.app` processes remain, then reopen Codex.
- `~/.codex/.env` is useful for Codex CLI and subprocesses, but macOS GUI apps may need `launchctl setenv` to inherit proxy variables.
- Use `NO_PROXY=localhost,127.0.0.1,::1` and `no_proxy=localhost,127.0.0.1,::1` with either HTTP/Mixed or explicit SOCKS5 fallback.
