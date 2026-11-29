#!/bin/bash
set -euo pipefail

release_url="https://github.com/durdevic/mcptunnel/releases/latest"
printf 'Download the notarized DMG from %s\nOpen it and drag MCP Tunnel into Applications. Enter your credentials in the setup wizard.\n' "$release_url"
if [[ "$(uname -s)" == Darwin ]]; then
    open "$release_url"
fi
