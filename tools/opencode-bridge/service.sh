#!/bin/bash
# Manage the opencode-bridge as a per-user macOS LaunchAgent.
#
#   ./service.sh install    build/refresh the agent and start it at login
#   ./service.sh uninstall  stop it and remove the agent
#   ./service.sh restart    restart the bridge
#   ./service.sh status     show launchd state and health
#   ./service.sh logs       follow the bridge log
#
set -euo pipefail

LABEL="io.mcptunnel.opencode-bridge"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG_DIR="$HOME/Library/Logs/opencode-bridge"
OUT_LOG="$LOG_DIR/out.log"
ERR_LOG="$LOG_DIR/err.log"
DOMAIN="gui/$(id -u)"

fail() {
  echo "error: $*" >&2
  exit 1
}

xml_escape() {
  local value="$1"
  value="${value//&/&amp;}"
  value="${value//</&lt;}"
  value="${value//>/&gt;}"
  printf '%s' "$value"
}

load_env() {
  if [[ -f "$DIR/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "$DIR/.env"
    set +a
  fi
}

health_url() {
  echo "http://127.0.0.1:${OPENCODE_BRIDGE_PORT:-19503}/healthz"
}

is_loaded() {
  launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1
}

wait_for_health() {
  local url
  url="$(health_url)"
  for _ in $(seq 1 40); do
    if curl -fsS --max-time 1 "$url" >/dev/null 2>&1; then
      echo "bridge is healthy: $url"
      return 0
    fi
    sleep 0.5
  done
  echo "bridge did not become healthy at $url" >&2
  [[ -f "$ERR_LOG" ]] && tail -n 30 "$ERR_LOG" >&2
  return 1
}

cmd_install() {
  load_env

  [[ -f "$DIR/.env" ]] || {
    cp "$DIR/.env.example" "$DIR/.env"
    fail "created $DIR/.env from .env.example. Edit OPENCODE_DEFAULT_DIRECTORY and OPENCODE_MODEL, then rerun: $0 install"
  }

  grep -q '/Users/you/' "$DIR/.env" && \
    fail "$DIR/.env still contains the example placeholder path. Set OPENCODE_DEFAULT_DIRECTORY to a real repository."

  [[ -d "${OPENCODE_DEFAULT_DIRECTORY:-}" ]] || \
    fail "OPENCODE_DEFAULT_DIRECTORY is not set to an existing directory in $DIR/.env"

  [[ -d "$DIR/node_modules" ]] || \
    fail "dependencies are missing. Run: (cd \"$DIR\" && npm install)"

  local node_bin opencode_bin node_dir path_value
  node_bin="$(command -v node || true)"
  [[ -n "$node_bin" ]] || fail "node was not found on PATH"
  opencode_bin="$(command -v opencode || true)"
  node_dir="$(dirname "$node_bin")"
  path_value="$node_dir:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  if [[ -n "$opencode_bin" ]]; then
    path_value="$(dirname "$opencode_bin"):$path_value"
  else
    echo "warning: opencode was not found on PATH; set OPENCODE_BIN in $DIR/.env" >&2
  fi

  mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR"
  : > "$OUT_LOG"
  : > "$ERR_LOG"

  cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(xml_escape "$node_bin")</string>
    <string>--env-file</string>
    <string>$(xml_escape "$DIR/.env")</string>
    <string>$(xml_escape "$DIR/src/index.mjs")</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$(xml_escape "$DIR")</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$(xml_escape "$path_value")</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>
  <key>ThrottleInterval</key>
  <integer>10</integer>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>$(xml_escape "$OUT_LOG")</string>
  <key>StandardErrorPath</key>
  <string>$(xml_escape "$ERR_LOG")</string>
</dict>
</plist>
PLIST_EOF

  plutil -lint "$PLIST" >/dev/null
  launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "$DOMAIN" "$PLIST"
  launchctl kickstart -k "$DOMAIN/$LABEL"

  echo "installed $PLIST"
  echo "logs: $ERR_LOG"
  wait_for_health
  echo
  echo "MCP Tunnel profile URL: http://127.0.0.1:${OPENCODE_BRIDGE_PORT:-19503}/mcp"
}

cmd_uninstall() {
  launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
  rm -f "$PLIST"
  echo "removed $LABEL (logs kept in $LOG_DIR)"
}

cmd_restart() {
  is_loaded || fail "$LABEL is not installed. Run: $0 install"
  launchctl kickstart -k "$DOMAIN/$LABEL"
  wait_for_health
}

cmd_status() {
  load_env
  if is_loaded; then
    echo "$LABEL is loaded"
    launchctl print "$DOMAIN/$LABEL" | sed -n '1,12p'
  else
    echo "$LABEL is not loaded"
  fi
  echo
  curl -sS --max-time 2 "$(health_url)" || echo "health check failed: $(health_url)"
  echo
}

cmd_logs() {
  [[ -f "$ERR_LOG" ]] || fail "no log yet at $ERR_LOG"
  tail -n 100 -f "$ERR_LOG"
}

case "${1:-}" in
  install) cmd_install ;;
  uninstall) cmd_uninstall ;;
  restart) cmd_restart ;;
  status) cmd_status ;;
  logs) cmd_logs ;;
  *)
    echo "usage: $0 {install|uninstall|restart|status|logs}" >&2
    exit 2
    ;;
esac
