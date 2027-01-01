#!/bin/bash
# Build the same Flutter entry point on Apple silicon without an Interface Builder toolchain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
[[ $(uname -m) == arm64 ]] || { echo "Requires Apple silicon" >&2; exit 1; }
export FLUTTER_ROOT=${FLUTTER_ROOT:-$(cd "$(dirname "$(command -v flutter)")/.." && pwd)}
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export DSH_TEST_FONT_DIR="${DSH_TEST_FONT_DIR:-$HOME/Developer/dsh-test-fonts}"
export DSH_MAC_BUILD="${DSH_MAC_BUILD:-$PWD/app/build/macos-clt}"
base=$DSH_MAC_BUILD
cache="$HOME/Library/Caches/dsh-go"
mkdir -p "$base" "$cache"
(
  cd app
  flutter pub get --enforce-lockfile
  flutter analyze --no-pub
  flutter test --no-pub test/desktop
  version=$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' pubspec.yaml)
  [[ -n $version ]] || { echo "Missing version in app/pubspec.yaml" >&2; exit 1; }
  flutter assemble --no-version-check --output="$base/assembly" \
    -dTargetPlatform=darwin -dDarwinArchs=arm64 -dTargetFile=lib/main.dart \
    -dBuildMode=release -dSdkRoot="$SDKROOT" -dTreeShakeIcons=false \
    -dBuildName="$version" -dBuildNumber=1 release_macos_bundle_flutter_assets
)
# flutter_webrtc 1.6.3 macOS Package.swift pins this binary and checksum.
archive="$cache/WebRTC-150.7871.04.zip"
if [[ ! -f "$archive" ]]; then
  curl -fsSL --retry 3 https://github.com/webrtc-sdk/Specs/releases/download/150.7871.04/WebRTC.xcframework.zip -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "9532fe3ce47507c304f37a4355b907be1e89967971d614a04603005a546249be  $archive" | shasum -a 256 -c -
ditto -xk "$archive" "$base/rtc"
tooling/desktop/macos/clt/plugins.sh
tooling/desktop/macos/clt/link.sh
