#!/bin/bash
# Link the same Flutter desktop app when only Apple's Command Line Tools are available.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
base=${DSH_MAC_BUILD:-"$PWD/app/build/macos-clt"}
out="$base/assembly"
bundle="$base/DSH Go.app"
stage=$(mktemp -d "$base/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
contents="$stage/DSH Go.app/Contents"
resources="$contents/Resources"
frameworks="$contents/Frameworks"
mkdir -p "$contents/MacOS" "$resources" "$frameworks"
swiftc -sdk "$SDKROOT" -target arm64-apple-macosx13.0 -O -swift-version 6 -module-cache-path "$base/plugins/cache" \
  @"$base/plugins/link.rsp" -D DSH_CLT tooling/desktop/macos/clt/main.swift app/macos/Runner/AppDelegate.swift \
  app/ios/Runner/IOSCompanionVoice.swift app/macos/Flutter/GeneratedPluginRegistrant.swift -o "$contents/MacOS/DSH Go"
ditto "$base/plugins/Resources" "$resources"
ditto "$base/plugins/Frameworks" "$frameworks"
for framework in "$out/App.framework" "$out/FlutterMacOS.framework" "$out"/native_assets/*.framework; do
  [[ -d "$framework" ]] || continue
  ditto "$framework" "$frameworks/$(basename "$framework")"
done
test -f "$frameworks/App.framework/App"
test -f "$frameworks/FlutterMacOS.framework/FlutterMacOS"

icons="$stage/App.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=
    if [[ $scale == 2 ]]; then suffix=@2x; fi
    cp "app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$(( size * scale )).png" \
       "$icons/icon_${size}x${size}${suffix}.png"
  done
done
iconutil -c icns "$icons" -o "$resources/AppIcon.icns"
plist="$contents/Info.plist"
cp app/macos/Runner/Info.plist "$plist"
plutil -remove NSMainNibFile "$plist"
version=$(awk '/^version:/{print $2;exit}' app/pubspec.yaml)
for field in "CFBundleDevelopmentRegion=en" "CFBundleExecutable=DSH Go" "CFBundleName=DSH Go" \
  "CFBundleIconFile=AppIcon" "CFBundleIdentifier=local.dshgo.desktop" \
  "CFBundleShortVersionString=${version%+*}" "CFBundleVersion=${version#*+}" \
  "LSMinimumSystemVersion=13.0" "NSHumanReadableCopyright=DSH Go contributors"; do
  plutil -replace "${field%%=*}" -string "${field#*=}" "$plist"
done
plutil -lint "$plist"
for binary in "$frameworks"/*.dylib "$frameworks"/*.framework; do
  [[ -e "$binary" ]] || continue
  codesign --force --sign - "$binary"
done
tooling/desktop/macos/package-client.sh "$stage/DSH Go.app"
if [[ -d "$bundle" ]]; then mv "$bundle" "$stage/previous.app"; fi
mv "$stage/DSH Go.app" "$bundle"
