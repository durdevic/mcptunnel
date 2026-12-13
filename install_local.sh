#!/bin/bash
# Build the current source and install it as /Applications/MCPTunnel.app.
#
#   ./install_local.sh                 # next patch after the newest tag, sign, install, launch
#   ./install_local.sh --build-only    # build + sign into dist/, leave the app alone
#   ./install_local.sh --version 1.2.0 # explicit version
#   ./install_local.sh --no-launch     # install but do not open the app
#
# The version comes from the newest v* tag unless APP_VERSION / --version is set.
# Always build above the published release: the app's own updater compares versions
# and will otherwise offer to replace your build.
set -euo pipefail

cd "$(dirname "$0")"

app_dest="/Applications/MCPTunnel.app"
dist_dir="$PWD/dist"
bundle="$dist_dir/MCPTunnel.app"
build_only=false
launch=true
version="${APP_VERSION:-}"

identity="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"

fail() { echo "error: $*" >&2; exit 1; }
info() { printf '\033[1m%s\033[0m\n' "$*"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-only) build_only=true ;;
    --no-launch) launch=false ;;
    --version) version="${2:-}"; [[ -n "$version" ]] || fail "--version needs a value"; shift ;;
    -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
  shift
done

[[ -n "$identity" ]] || fail "no Developer ID Application identity found; set CODESIGN_IDENTITY"

if [[ -z "$version" ]]; then
  latest_tag="$(git tag -l 'v*' --sort=-v:refname | head -1 || true)"
  base="${latest_tag#v}"
  base="${base:-0.0.0}"
  [[ "$base" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "cannot derive a version from tag '$latest_tag'"
  IFS=. read -r major minor patch <<< "$base"
  version="$major.$minor.$((patch + 1))"
  info "Newest tag: ${latest_tag:-none} → building $version"
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version must be x.y.z, got '$version'"

build_number="${APP_BUILD_NUMBER:-$(git rev-list --count HEAD)}"

info "Building $version (build $build_number)"
rm -rf "$bundle"
APP_VERSION="$version" APP_BUILD_NUMBER="$build_number" ./build_app.sh "$bundle"

info "Signing with: $identity"
codesign --force --options runtime --timestamp --sign "$identity" \
  "$bundle/Contents/Resources/tunnel-client" >/dev/null
codesign --force --options runtime --timestamp --sign "$identity" "$bundle" >/dev/null
codesign --verify --deep --strict "$bundle"
info "Signed and verified: $bundle"

if $build_only; then
  info "Build only — nothing installed. Copy it with: ditto \"$bundle\" \"$app_dest\""
  exit 0
fi

[[ -w /Applications ]] || fail "/Applications is not writable for this user"

if pgrep -x MCPTunnel >/dev/null; then
  info "Quitting MCP Tunnel (running tunnels will drop; auto-start profiles reconnect)"
  osascript -e 'quit app "MCPTunnel"' >/dev/null 2>&1 || true
  for _ in $(seq 1 25); do pgrep -x MCPTunnel >/dev/null || break; sleep 0.4; done
  if pgrep -x MCPTunnel >/dev/null; then
    pkill -TERM -x MCPTunnel || true
    sleep 1
  fi
  pgrep -x MCPTunnel >/dev/null && fail "MCP Tunnel is still running; quit it and retry"
fi

if [[ -d "$app_dest" ]]; then
  old_version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app_dest/Contents/Info.plist" 2>/dev/null || echo unknown)"
  backup="/Applications/MCPTunnel-$old_version.app"
  if [[ "$backup" != "$app_dest" ]]; then
    rm -rf "$backup"
    mv "$app_dest" "$backup"
    info "Previous $old_version kept at $backup"
  fi
fi

ditto "$bundle" "$app_dest"
codesign --verify --deep --strict "$app_dest"
installed="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app_dest/Contents/Info.plist")"
info "Installed $installed at $app_dest"

if $launch; then
  open "$app_dest"
  info "Launched. Start the profile you need in Status → Tunnels (▶ on the app, or Start Selected)."
else
  info "Not launched. Open it from /Applications when ready."
fi
