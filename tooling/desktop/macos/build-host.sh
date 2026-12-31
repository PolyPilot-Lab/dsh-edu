#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
node -e 'if (+process.versions.node.split(".")[0]<22) process.exit(1)'
mkdir -p dist
tmp=$(mktemp -d "$PWD/dist/build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/DSH Go Host.app"
osacompile -o "$app" tooling/desktop/macos/Host.applescript
res="$app/Contents/Resources"
cp -R runtime/agent-host "$res/"
cp -L "$(command -v node)" "$res/node"
cp tooling/desktop/macos/host.sh "$res/"
chmod +x "$res/host.sh"
plutil -replace CFBundleIdentifier -string local.dshgo.host "$app/Contents/Info.plist"
mkdir "$tmp/App.iconset"
cp app/ios/Runner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png "$tmp/App.iconset/icon_512x512@2x.png"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$tmp/App.iconset/icon_512x512@2x.png" --out "$tmp/App.iconset/icon_${size}x${size}.png" >/dev/null
done
iconutil -c icns "$tmp/App.iconset" -o "$res/applet.icns"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "dist/DSH Go Host.zip"
