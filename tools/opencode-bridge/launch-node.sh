#!/bin/bash
# Locate an installed Node without loading interactive shell startup files.

usable_node() {
  [[ -n "$1" && -x "$1" ]] && "$1" --env-file=/dev/null --version >/dev/null 2>&1
}

nvm_node() (
  local candidate
  export NVM_DIR="$1"
  [[ -s "$NVM_DIR/nvm.sh" ]] || return 1
  # nvm is sourced in a subshell without errexit or nounset, and without shell startup files.
  set +eu
  source "$NVM_DIR/nvm.sh" --no-use || return 1
  if nvm use --silent default >/dev/null 2>&1; then
    candidate="$(command -v node)"
    if usable_node "$candidate"; then
      printf '%s\n' "$candidate"
      return
    fi
  fi
  nvm use --silent node >/dev/null 2>&1 || return 1
  candidate="$(command -v node)"
  usable_node "$candidate" && printf '%s\n' "$candidate"
)

resolve_node() {
  local candidate
  if [[ -n "${NVM_DIR:-}" ]] && nvm_node "$NVM_DIR"; then
    return
  fi
  while IFS= read -r candidate; do
    if usable_node "$candidate"; then
      printf '%s\n' "$candidate"
      return
    fi
  done < <(/usr/bin/which -a node)
  [[ "${NVM_DIR:-}" != "$HOME/.nvm" ]] && nvm_node "$HOME/.nvm"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  bridge_dir="$1"
  node_bin="$(resolve_node)" && [[ -n "$node_bin" ]] || {
    echo "error: Node.js 20.6 or newer was not found. Install Node and restart the bridge." >&2
    exit 1
  }
  export PATH="$(dirname "$node_bin"):$PATH"
  export MCPTUNNEL_BRIDGE_DIRECTORY="$bridge_dir"
  # Node enters the checkout itself, keeping the launcher out of protected folders.
  exec "$node_bin" --env-file="$bridge_dir/.env" \
    --import 'data:text/javascript,process.chdir(process.env.MCPTUNNEL_BRIDGE_DIRECTORY)' \
    "$bridge_dir/src/index.mjs"
fi
