#!/bin/bash
# Run from the repository root. Bundle the runtime, verify upstream assets and sign locally.
set -euo pipefail
bundle=${1:?Expected a built DSH-EDU.app}
contents="$bundle/Contents"
test -x "$contents/MacOS/DSH-EDU"
assets="$contents/Frameworks/App.framework/Resources/flutter_assets"
test -s "$assets/assets/brand/mac_tray.png"
for part in package.json bin lib; do
  diff -qr "runtime/agent-host/$part" "$assets/packages/dsh_agent_host/$part"
done

# Same Node release as tooling/build-desktop.ps1, with the macOS distribution's npm.
case "$(uname -m)" in
  arm64) arch=arm64; hash=3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b ;;
  x86_64) arch=x64; hash=c31d8e8e0312aa534472f9bbc08745cc00df11ec32038a29a52c34a486478741 ;;
  *) exit 1 ;;
esac
name="node-v22.24.0-darwin-$arch"
cache="$HOME/Library/Caches/dsh-go"
mkdir -p "$cache" dist
archive="$cache/$name.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl -fsSL --retry 3 "https://nodejs.org/dist/v22.24.0/$name.tar.gz" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "$hash  $archive" | shasum -a 256 -c -
runtime="$contents/Resources/node"
mkdir -p "$runtime"
tar -xzf "$archive" -C "$runtime" --strip-components 1 "$name/bin/node" "$name/bin/npm" "$name/bin/npx" "$name/lib/node_modules/npm" "$name/LICENSE"
codesign --force --sign - "$runtime/bin/node"
"$runtime/bin/node" --version
"$runtime/bin/node" "$runtime/lib/node_modules/npm/bin/npm-cli.js" --version
codesign --force --sign - --entitlements app/macos/Runner/Release.entitlements "$bundle"
codesign --verify --strict --deep "$bundle"
ditto -c -k --keepParent "$bundle" "dist/DSH-EDU.zip"
