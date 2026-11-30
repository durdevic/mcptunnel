#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app_path="${1:-$PWD/dist/MCPTunnel.app}"
version="${APP_VERSION:-1.0.8}"
build_number="${APP_BUILD_NUMBER:-9}"
helper_version=v0.0.21

if [[ "$app_path" != /* || "$app_path" != *.app || -e "$app_path" || -L "$app_path" ]]; then
    echo "Provide an unused absolute .app output path." >&2
    exit 1
fi
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$build_number" =~ ^[0-9]+$ ]]; then
    echo "Set APP_VERSION to a dotted release version and APP_BUILD_NUMBER to an integer." >&2
    exit 1
fi

mkdir -p "$(dirname "$app_path")"
scratch="$(mktemp -d "$(dirname "$app_path")/.mcptunnel.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
bundle="$scratch/MCPTunnel.app"
contents="$bundle/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/ThirdParty"

for arch in arm64 x86_64; do
    case "$arch" in
        arm64)
            upstream_arch=arm64
            digest=353a535d2513f599f9fe7897606e89b3248611453b30203ebddfb6e62fd4f58b
            ;;
        x86_64)
            upstream_arch=amd64
            digest=4aff53fb903374b83284657c39cf940e7cb9cfebfb7b2eb8c2e85da94c583770
            ;;
    esac

    artifact="tunnel-client-$helper_version-darwin-$upstream_arch"
    upstream="$scratch/upstream-$arch"
    mkdir -p "$upstream"
    curl -q --fail --silent --show-error --location \
        "https://github.com/openai/tunnel-client/releases/download/$helper_version/$artifact.zip" \
        -o "$upstream/helper.zip"
    printf '%s  %s\n' "$digest" "$upstream/helper.zip" | shasum -a 256 -c -
    unzip -q "$upstream/helper.zip" tunnel-client LICENSE NOTICE \
        "$artifact-licenses.txt" "$artifact.spdx.json" -d "$upstream"
    xcrun lipo "$upstream/tunnel-client" -verify_arch "$arch"

    notices="$resources/ThirdParty/tunnel-client-$upstream_arch"
    mkdir -p "$notices"
    cp "$upstream"/{LICENSE,NOTICE} "$upstream/$artifact-licenses.txt" "$upstream/$artifact.spdx.json" "$notices/"

    echo "Building MCP Tunnel for $arch"
    triple="$arch-apple-macosx13.0"
    swift build -c release --triple "$triple" --scratch-path "$scratch/swift-$arch"
    bin_path="$(swift build -c release --triple "$triple" --scratch-path "$scratch/swift-$arch" --show-bin-path)"
    cp "$bin_path/MCPTunnel" "$scratch/MCPTunnel-$arch"
done

xcrun lipo -create "$scratch"/MCPTunnel-{arm64,x86_64} -output "$contents/MacOS/MCPTunnel"
xcrun lipo -create "$scratch"/upstream-{arm64,x86_64}/tunnel-client -output "$resources/tunnel-client"
chmod 755 "$contents/MacOS/MCPTunnel" "$resources/tunnel-client"
cp Resources/AppIcon.icns "$resources/"
cp Resources/PresetIcons/*.png "$resources/"
cp -R Resources/PresetIcons "$resources/"
cp LICENSE "$resources/LICENSE-MCPTunnel.txt"

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MCPTunnel</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.uros.mcptunnel</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>MCP Tunnel</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build_number</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
</dict>
</plist>
PLIST

for binary in "$contents/MacOS/MCPTunnel" "$resources/tunnel-client"; do
    for arch in arm64 x86_64; do
        xcrun lipo "$binary" -verify_arch "$arch"
        min_os="$(xcrun vtool -arch "$arch" -show-build "$binary" | awk '$1 == "minos" { print $2 }')"
        if [[ "$min_os" != 13.0 ]]; then
            echo "Expected macOS 13.0 deployment target for $arch in $binary, found $min_os." >&2
            exit 1
        fi
    done
done
codesign --force --sign - "$resources/tunnel-client"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict --all-architectures "$bundle"
mv -n "$bundle" "$app_path"
[[ ! -e "$bundle" ]]
echo "Local app: $app_path"
