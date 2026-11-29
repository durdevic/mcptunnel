#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
if [[ "${1:-}" != --notarize || $# -gt 2 ]]; then
    echo "Usage: ./sign_and_notarize.sh --notarize [absolute output directory]" >&2
    exit 1
fi
: "${CODESIGN_IDENTITY:?Set CODESIGN_IDENTITY to your Developer ID Application identity.}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile.}"
output_dir="${2:-$PWD/dist}"
if [[ "$output_dir" != /* ]]; then
    echo "Provide an absolute output directory." >&2
    exit 1
fi

zip_path="$output_dir/MCPTunnel-Notarized.zip"
dmg_path="$output_dir/MCPTunnel.dmg"
for output in "$zip_path" "$dmg_path"; do
    if [[ -e "$output" || -L "$output" ]]; then
        echo "Choose an output directory without an existing release: $output" >&2
        exit 1
    fi
done
mkdir -p "$output_dir"
scratch="$(mktemp -d "$output_dir/.mcptunnel-release.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/MCPTunnel.app"
./build_app.sh "$app"

codesign --force --timestamp --options runtime --sign "$CODESIGN_IDENTITY" "$app/Contents/Resources/tunnel-client"
codesign --force --timestamp --options runtime --entitlements entitlements.plist --sign "$CODESIGN_IDENTITY" "$app"
codesign --verify --deep --strict --all-architectures "$app"

ditto -c -k --keepParent "$app" "$scratch/submission.zip"
xcrun notarytool submit "$scratch/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
ditto -c -k --keepParent "$app" "$scratch/release.zip"

ditto -x -k "$scratch/release.zip" "$scratch/verified"
verified_app="$scratch/verified/MCPTunnel.app"
codesign --verify --deep --strict --all-architectures "$verified_app"
xcrun stapler validate "$verified_app"
spctl --assess --type execute -vv "$verified_app"

mkdir "$scratch/dmg"
ditto "$verified_app" "$scratch/dmg/MCPTunnel.app"
ln -s /Applications "$scratch/dmg/Applications"
hdiutil create -volname 'MCP Tunnel Installer' -srcfolder "$scratch/dmg" -format UDZO "$scratch/release.dmg"
codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$scratch/release.dmg"
xcrun notarytool submit "$scratch/release.dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$scratch/release.dmg"
xcrun stapler validate "$scratch/release.dmg"
spctl --assess --type open --context context:primary-signature -vv "$scratch/release.dmg"

mv -n "$scratch/release.zip" "$zip_path"
mv -n "$scratch/release.dmg" "$dmg_path"
[[ ! -e "$scratch/release.zip" && ! -e "$scratch/release.dmg" ]]
shasum -a 256 "$zip_path" "$dmg_path"
