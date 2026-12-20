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
SUPPORT_DIR="$HOME/Library/Application Support/MCPTunnel"
LAUNCHER="$SUPPORT_DIR/opencode-bridge-launcher.sh"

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

bootstrap_agent() {
  local attempt
  # launchd may still be unloading the previous job after bootout returns.
  for attempt in 1 2 3 4; do
    if launchctl bootstrap "$DOMAIN" "$PLIST" >/dev/null 2>&1; then
      return
    fi
    sleep 1
  done
  launchctl bootstrap "$DOMAIN" "$PLIST"
}

wait_for_health() {
  local url deadline
  url="$(health_url)"
  deadline=$((SECONDS + 60))
  while (( SECONDS < deadline )); do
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

  # shellcheck source=launch-node.sh
  source "$DIR/launch-node.sh"
  local node_bin opencode_bin path_value nvm_dir agent_nvm_dir="" agent_file
  node_bin="$(command -v node || true)"
  nvm_dir="${NVM_DIR:-$HOME/.nvm}"
  path_value="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  if [[ "$node_bin" == "$nvm_dir"/versions/node/*/bin/node ]]; then
    agent_nvm_dir="$nvm_dir"
  elif [[ -n "$node_bin" ]]; then
    path_value="$(dirname "$node_bin"):$path_value"
  fi
  if ! PATH="$path_value" NVM_DIR="$agent_nvm_dir" resolve_node >/dev/null; then
    fail "Node.js 20.6 or newer was not found. Install Node and retry."
  fi
  opencode_bin="$(command -v opencode || true)"
  if [[ -n "$opencode_bin" ]]; then
    path_value="$(dirname "$opencode_bin"):$path_value"
  else
    echo "warning: opencode was not found on PATH; set OPENCODE_BIN in $DIR/.env" >&2
  fi

  mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR" "$SUPPORT_DIR"
  install -m 600 "$DIR/launch-node.sh" "$LAUNCHER"
  touch "$OUT_LOG" "$ERR_LOG"
  agent_file="$(mktemp "$HOME/Library/LaunchAgents/.$LABEL.XXXXXXXX")"

  cat > "$agent_file" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$(xml_escape "$LAUNCHER")</string>
    <string>$(xml_escape "$DIR")</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$(xml_escape "$SUPPORT_DIR")</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$(xml_escape "$path_value")</string>
    <key>NVM_DIR</key>
    <string>$(xml_escape "$agent_nvm_dir")</string>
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

  if ! plutil -lint "$agent_file" >/dev/null; then
    rm -f "$agent_file"
    fail "could not generate a valid LaunchAgent"
  fi
  mv -f "$agent_file" "$PLIST"
  launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
  bootstrap_agent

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
  [[ -f "$PLIST" ]] || fail "$LABEL is not installed. Run: $0 install"
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$PLIST" 2>/dev/null)" != "$LAUNCHER" ||
        "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:2' "$PLIST" 2>/dev/null)" != "$DIR" ]] ||
      ! cmp -s "$DIR/launch-node.sh" "$LAUNCHER"; then
    echo "Updating the bridge login service to locate Node at startup."
    cmd_install
    return
  fi
  load_env
  if is_loaded; then
    launchctl kickstart -k "$DOMAIN/$LABEL"
  else
    bootstrap_agent
  fi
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
