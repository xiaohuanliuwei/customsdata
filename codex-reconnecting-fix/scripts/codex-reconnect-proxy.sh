#!/usr/bin/env bash
set -euo pipefail

NO_PROXY_VALUE="localhost,127.0.0.1,::1"
PROXY_VARS=(HTTP_PROXY HTTPS_PROXY http_proxy https_proxy NO_PROXY no_proxy)

usage() {
  cat <<'USAGE'
Usage:
  codex-reconnect-proxy.sh check
  codex-reconnect-proxy.sh preview [--home PATH] [--socks-fallback]
  codex-reconnect-proxy.sh fix [--home PATH] [--socks-fallback]
  codex-reconnect-proxy.sh verify [--home PATH] [--socks-fallback]
  codex-reconnect-proxy.sh apply-env [--home PATH] [--socks-fallback]
  codex-reconnect-proxy.sh apply-launchctl [--socks-fallback]
  codex-reconnect-proxy.sh rollback-env [--home PATH]
  codex-reconnect-proxy.sh rollback-launchctl

Default behavior prefers HTTP/HTTPS or Mixed local proxy ports.
Use --socks-fallback only after the user explicitly confirms SOCKS5 fallback.
USAGE
}

home_dir="$HOME"
socks_fallback=0
command="${1:-}"
if [[ -n "$command" ]]; then
  shift
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --home)
      home_dir="${2:?--home requires a path}"
      shift 2
      ;;
    --socks-fallback)
      socks_fallback=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

proxy_snapshot() {
  scutil --proxy 2>/dev/null || true
}

proxy_value() {
  local key="$1"
  awk -v key="$key" '$1 == key { print $3; exit }'
}

detect_proxy() {
  local snapshot http_enable http_host http_port https_enable https_host https_port socks_enable socks_host socks_port
  snapshot="$(proxy_snapshot)"
  http_enable="$(printf '%s\n' "$snapshot" | proxy_value HTTPEnable)"
  http_host="$(printf '%s\n' "$snapshot" | proxy_value HTTPProxy)"
  http_port="$(printf '%s\n' "$snapshot" | proxy_value HTTPPort)"
  https_enable="$(printf '%s\n' "$snapshot" | proxy_value HTTPSEnable)"
  https_host="$(printf '%s\n' "$snapshot" | proxy_value HTTPSProxy)"
  https_port="$(printf '%s\n' "$snapshot" | proxy_value HTTPSPort)"
  socks_enable="$(printf '%s\n' "$snapshot" | proxy_value SOCKSEnable)"
  socks_host="$(printf '%s\n' "$snapshot" | proxy_value SOCKSProxy)"
  socks_port="$(printf '%s\n' "$snapshot" | proxy_value SOCKSPort)"

  if [[ "$http_enable" == "1" && "${http_host:-}" =~ ^(127\.0\.0\.1|localhost)$ && -n "${http_port:-}" ]]; then
    printf 'http %s\n' "$http_port"
    return
  fi

  if [[ "$https_enable" == "1" && "${https_host:-}" =~ ^(127\.0\.0\.1|localhost)$ && -n "${https_port:-}" ]]; then
    printf 'http %s\n' "$https_port"
    return
  fi

  if [[ "$socks_enable" == "1" && "${socks_host:-}" =~ ^(127\.0\.0\.1|localhost)$ && -n "${socks_port:-}" ]]; then
    printf 'socks5 %s\n' "$socks_port"
    return
  fi

  printf 'none none\n'
}

probe_port() {
  local port="$1"
  if command -v nc >/dev/null 2>&1; then
    nc -vz 127.0.0.1 "$port" >/dev/null 2>&1 && echo "listening" || echo "not-listening"
  else
    echo "unknown"
  fi
}

planned_env_block() {
  local type="$1" port="$2"
  if [[ "$type" == "http" ]]; then
    cat <<EOF
HTTP_PROXY=http://127.0.0.1:$port
HTTPS_PROXY=http://127.0.0.1:$port
http_proxy=http://127.0.0.1:$port
https_proxy=http://127.0.0.1:$port
NO_PROXY=$NO_PROXY_VALUE
no_proxy=$NO_PROXY_VALUE
EOF
  elif [[ "$type" == "socks5" ]]; then
    cat <<EOF
ALL_PROXY=socks5://127.0.0.1:$port
all_proxy=socks5://127.0.0.1:$port
NO_PROXY=$NO_PROXY_VALUE
no_proxy=$NO_PROXY_VALUE
EOF
  fi
}

planned_launchctl_block() {
  local type="$1" port="$2"
  if [[ "$type" == "http" ]]; then
    cat <<EOF
HTTP_PROXY=http://127.0.0.1:$port
HTTPS_PROXY=http://127.0.0.1:$port
http_proxy=http://127.0.0.1:$port
https_proxy=http://127.0.0.1:$port
NO_PROXY=$NO_PROXY_VALUE
no_proxy=$NO_PROXY_VALUE
EOF
  elif [[ "$type" == "socks5" ]]; then
    cat <<EOF
ALL_PROXY=socks5://127.0.0.1:$port
all_proxy=socks5://127.0.0.1:$port
NO_PROXY=$NO_PROXY_VALUE
no_proxy=$NO_PROXY_VALUE
EOF
  fi
}

render_resulting_env() {
  local env_file="$1" type="$2" port="$3"
  local tmp_existing
  tmp_existing="$(mktemp)"
  if [[ -f "$env_file" ]]; then
    cp "$env_file" "$tmp_existing"
  fi

  if [[ "$type" == "http" ]]; then
    grep -Ev '^(HTTP_PROXY|HTTPS_PROXY|http_proxy|https_proxy|ALL_PROXY|all_proxy|NO_PROXY|no_proxy)=' "$tmp_existing" || true
  else
    grep -Ev '^(HTTP_PROXY|HTTPS_PROXY|http_proxy|https_proxy|ALL_PROXY|all_proxy|NO_PROXY|no_proxy)=' "$tmp_existing" || true
  fi
  planned_env_block "$type" "$port"
  rm -f "$tmp_existing"
}

write_env() {
  local env_file="$1" type="$2" port="$3"
  mkdir -p "$(dirname "$env_file")"
  local tmp
  tmp="$(mktemp)"
  render_resulting_env "$env_file" "$type" "$port" > "$tmp"
  mv "$tmp" "$env_file"
}

apply_launchctl() {
  local type="$1" port="$2"
  if [[ "$type" == "http" ]]; then
    launchctl setenv HTTP_PROXY "http://127.0.0.1:$port"
    launchctl setenv HTTPS_PROXY "http://127.0.0.1:$port"
    launchctl setenv http_proxy "http://127.0.0.1:$port"
    launchctl setenv https_proxy "http://127.0.0.1:$port"
    launchctl unsetenv ALL_PROXY || true
    launchctl unsetenv all_proxy || true
  else
    launchctl setenv ALL_PROXY "socks5://127.0.0.1:$port"
    launchctl setenv all_proxy "socks5://127.0.0.1:$port"
    launchctl unsetenv HTTP_PROXY || true
    launchctl unsetenv HTTPS_PROXY || true
    launchctl unsetenv http_proxy || true
    launchctl unsetenv https_proxy || true
  fi
  launchctl setenv NO_PROXY "$NO_PROXY_VALUE"
  launchctl setenv no_proxy "$NO_PROXY_VALUE"
}

rollback_launchctl() {
  for var in "${PROXY_VARS[@]}" ALL_PROXY all_proxy; do
    launchctl unsetenv "$var" || true
  done
}

rollback_env() {
  local env_file="$1"
  [[ -f "$env_file" ]] || return 0
  local tmp
  tmp="$(mktemp)"
  grep -Ev '^(HTTP_PROXY|HTTPS_PROXY|http_proxy|https_proxy|ALL_PROXY|all_proxy|NO_PROXY|no_proxy)=' "$env_file" > "$tmp" || true
  mv "$tmp" "$env_file"
}

require_proxy_or_stop() {
  local type="$1" port="$2"
  if [[ "$type" == "none" ]]; then
    echo "No local HTTP/Mixed/SOCKS5 proxy was detected from macOS system proxy settings." >&2
    exit 1
  fi
  if [[ "$type" == "socks5" && "$socks_fallback" -ne 1 ]]; then
    echo "Only a SOCKS5 proxy port was detected: $port" >&2
    echo "Stop here. Ask the user to enable an HTTP or Mixed proxy port first." >&2
    echo "Use --socks-fallback only after explicit user confirmation." >&2
    exit 3
  fi
}

proxy_url_for() {
  local type="$1" port="$2"
  if [[ "$type" == "http" ]]; then
    printf 'http://127.0.0.1:%s\n' "$port"
  else
    printf 'socks5://127.0.0.1:%s\n' "$port"
  fi
}

verify_current_state() {
  local env_file="$1" type="$2" port="$3" proxy_url
  proxy_url="$(proxy_url_for "$type" "$port")"

  echo "Verify target env path: $env_file"
  if [[ -f "$env_file" ]]; then
    echo "Env file exists: yes"
    if [[ "$type" == "http" ]]; then
      grep -q "^HTTP_PROXY=http://127.0.0.1:$port$" "$env_file" && echo "Env HTTP_PROXY: ok" || echo "Env HTTP_PROXY: missing-or-mismatch"
      grep -q "^HTTPS_PROXY=http://127.0.0.1:$port$" "$env_file" && echo "Env HTTPS_PROXY: ok" || echo "Env HTTPS_PROXY: missing-or-mismatch"
    else
      grep -q "^ALL_PROXY=socks5://127.0.0.1:$port$" "$env_file" && echo "Env ALL_PROXY: ok" || echo "Env ALL_PROXY: missing-or-mismatch"
    fi
  else
    echo "Env file exists: no"
  fi

  echo "launchctl HTTPS_PROXY: $(launchctl getenv HTTPS_PROXY 2>/dev/null || true)"
  echo "launchctl HTTP_PROXY: $(launchctl getenv HTTP_PROXY 2>/dev/null || true)"
  echo "launchctl NO_PROXY: $(launchctl getenv NO_PROXY 2>/dev/null || true)"
  echo "Proxy port probe: $(probe_port "$port")"

  if command -v curl >/dev/null 2>&1; then
    if curl -I --proxy "$proxy_url" --max-time 10 https://chatgpt.com >/tmp/codex-reconnect-proxy-curl.out 2>&1; then
      echo "Proxied chatgpt.com request: ok"
    elif grep -q 'HTTP/1.1 200 Connection established' /tmp/codex-reconnect-proxy-curl.out 2>/dev/null; then
      echo "Proxied chatgpt.com tunnel: ok"
    else
      echo "Proxied chatgpt.com request: failed"
      sed -n '1,12p' /tmp/codex-reconnect-proxy-curl.out 2>/dev/null || true
    fi
    rm -f /tmp/codex-reconnect-proxy-curl.out
  fi

  local found=0 missing=0
  while IFS= read -r pid; do
    [[ -n "$pid" ]] || continue
    found=1
    if ps eww -p "$pid" | grep -q "HTTPS_PROXY=http://127.0.0.1:$port"; then
      echo "Running Codex PID $pid: has proxy"
    else
      echo "Running Codex PID $pid: missing proxy; restart Codex Desktop"
      missing=1
    fi
  done < <(pgrep -f '/Applications/Codex.app' || true)

  [[ "$found" -eq 1 ]] || echo "Running Codex processes: none"
  [[ "$missing" -eq 0 ]] || echo "Restart required: quit Codex Desktop with Cmd+Q and reopen it."
}

case "$command" in
  check)
    read -r type port < <(detect_proxy)
    echo "Detected proxy type: $type"
    echo "Detected port: $port"
    if [[ "$port" != "none" ]]; then
      echo "Port probe: $(probe_port "$port")"
    fi
    echo "Target env path: $home_dir/.codex/.env"
    [[ -f "$home_dir/.codex/.env" ]] && echo "Env file exists: yes" || echo "Env file exists: no"
    echo
    echo "System proxy snapshot:"
    proxy_snapshot
    ;;
  preview)
    read -r type port < <(detect_proxy)
    require_proxy_or_stop "$type" "$port"
    env_file="$home_dir/.codex/.env"
    echo "Target env path: $env_file"
    echo "Detected proxy type: $type"
    echo "Detected port: $port"
    echo "Port probe: $(probe_port "$port")"
    [[ -f "$env_file" ]] && echo "Env file exists: yes" || echo "Env file exists: no"
    echo
    echo "Resulting .env content:"
    render_resulting_env "$env_file" "$type" "$port"
    echo
    echo "Planned launchctl environment:"
    planned_launchctl_block "$type" "$port"
    ;;
  fix)
    read -r type port < <(detect_proxy)
    require_proxy_or_stop "$type" "$port"
    env_file="$home_dir/.codex/.env"
    write_env "$env_file" "$type" "$port"
    apply_launchctl "$type" "$port"
    echo "Updated $env_file"
    echo "Updated launchctl proxy environment for the current login session."
    echo
    verify_current_state "$env_file" "$type" "$port"
    echo
    echo "Next step: fully quit Codex Desktop with Cmd+Q, then reopen it."
    ;;
  verify)
    read -r type port < <(detect_proxy)
    require_proxy_or_stop "$type" "$port"
    verify_current_state "$home_dir/.codex/.env" "$type" "$port"
    ;;
  apply-env)
    read -r type port < <(detect_proxy)
    require_proxy_or_stop "$type" "$port"
    env_file="$home_dir/.codex/.env"
    write_env "$env_file" "$type" "$port"
    echo "Updated $env_file"
    ;;
  apply-launchctl)
    read -r type port < <(detect_proxy)
    require_proxy_or_stop "$type" "$port"
    apply_launchctl "$type" "$port"
    echo "Updated launchctl proxy environment for the current login session."
    ;;
  rollback-env)
    rollback_env "$home_dir/.codex/.env"
    echo "Removed proxy variables from $home_dir/.codex/.env"
    ;;
  rollback-launchctl)
    rollback_launchctl
    echo "Removed proxy variables from launchctl current login session."
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
