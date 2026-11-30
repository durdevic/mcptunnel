#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
if [[ "${1:-}" != --notarize || $# -gt 2 ]]; then
    echo "Usage: ./sign_and_notarize.sh --notarize [absolute output directory]" >&2
    exit 1
fi

IDENTITY="${CODESIGN_IDENTITY:-Developer ID Application: Uros Durdevic (WR2MB7Q9R5)}"
output_dir="${2:-$PWD/dist}"
if [[ "$output_dir" != /* ]]; then
    echo "Provide an absolute output directory." >&2
    exit 1
fi

# Notarytool credentials validation
NOTARY_ARGS=()
if [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
    NOTARY_ARGS=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
    NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
else
    echo "Error: Set either NOTARY_PROFILE or (ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID) environment variables." >&2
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

codesign --force --timestamp --options runtime --sign "$IDENTITY" "$app/Contents/Resources/tunnel-client"
codesign --force --timestamp --options runtime --entitlements entitlements.plist --sign "$IDENTITY" "$app"
codesign --verify --deep --strict --all-architectures "$app"

ditto -c -k --keepParent "$app" "$scratch/submission.zip"
xcrun notarytool submit "$scratch/submission.zip" "${NOTARY_ARGS[@]}" --wait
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
codesign --force --timestamp --sign "$IDENTITY" "$scratch/release.dmg"
xcrun notarytool submit "$scratch/release.dmg" "${NOTARY_ARGS[@]}" --wait
xcrun stapler staple "$scratch/release.dmg"
xcrun stapler validate "$scratch/release.dmg"
spctl --assess --type open --context context:primary-signature -vv "$scratch/release.dmg"

mv -n "$scratch/release.zip" "$zip_path"
mv -n "$scratch/release.dmg" "$dmg_path"
[[ ! -e "$scratch/release.zip" && ! -e "$scratch/release.dmg" ]]

shasum -a 256 "$zip_path" "$dmg_path"
echo "Release built, signed, and notarized in $output_dir"
