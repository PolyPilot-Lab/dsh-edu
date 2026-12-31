#!/bin/bash
# Re-sign a built DSH Go.app (path from the repository root) with this Mac's Developer ID under the
# hardened runtime, wrap it in a DMG and notarize it, so a copy downloaded from GitHub opens on a
# double-click. Once per Mac: the "Developer ID Application" certificate in the login keychain and
#   xcrun notarytool store-credentials dsh-go
# node.entitlements is Node's own release set without get-task-allow, which notarization rejects:
# V8 needs JIT, and npm installs native addons that nobody here signed.
set -euo pipefail
cd "$(dirname "$0")/../../.."
app=${1:-app/build/macos-clt/DSH Go.app}
identity=$(security find-identity -v -p codesigning | awk '/"Developer ID Application: /{print $2; exit}')
[[ -n $identity ]] || { echo '钥匙串里没有 Developer ID Application 证书。' >&2; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="dist/dsh-go-$version-macos-arm64.dmg"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/DSH Go.app"
ditto "$app" "$bundle"

sign() { codesign --force --options runtime --timestamp --sign "$identity" "$@"; }
for code in "$bundle/Contents/Frameworks"/*.dylib "$bundle/Contents/Frameworks"/*.framework; do
  [[ -e $code ]] || continue
  sign "$code"
done
sign --entitlements tooling/desktop/macos/node.entitlements "$bundle/Contents/Resources/node/bin/node"
sign --entitlements app/macos/Runner/Release.entitlements "$bundle"
codesign --verify --strict --deep "$bundle"

ln -s /Applications "$stage/Applications"
mkdir -p dist
hdiutil create -volname "DSH Go" -srcfolder "$stage" -format UDZO -ov "$dmg"
codesign --force --timestamp --sign "$identity" "$dmg"
result=$(xcrun notarytool submit "$dmg" --keychain-profile dsh-go --wait --output-format json)
if [[ $(plutil -extract status raw - <<<"$result") != Accepted ]]; then
  xcrun notarytool log "$(plutil -extract id raw - <<<"$result")" --keychain-profile dsh-go >&2
  exit 1
fi
xcrun stapler staple "$dmg"
spctl -a -t open --context context:primary-signature -vv "$dmg"
spctl -a -t exec -vv "$bundle"
shasum -a 256 "$dmg"
