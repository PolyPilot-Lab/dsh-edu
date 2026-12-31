#!/bin/bash
set -euo pipefail
: "${SDKROOT:?Need the macOS SDK}" "${FLUTTER_ROOT:?Need the Flutter SDK}"
base=${DSH_MAC_BUILD:?Need the build directory}
out=$base/plugins
registry=${PUB_HOSTED_URL:-https://pub.dev}
cache="${PUB_CACHE:-$HOME/.pub-cache}/hosted/${registry##*//}"
target=arm64-apple-macosx13.0
flutter="$FLUTTER_ROOT/bin/cache/artifacts/engine/darwin-x64-release/FlutterMacOS.xcframework/macos-arm64_x86_64"
mkdir -p "$out"/{tmp,cache,objects,modules,Resources,Frameworks,logs}
export TMPDIR="$out/tmp/" CLANG_MODULE_CACHE_PATH="$out/cache" SWIFT_MODULECACHE_PATH="$out/cache"
[[ -e "$flutter/FlutterMacOS.framework/FlutterMacOS" ]] || { echo "Missing release FlutterMacOS.framework"; exit 1; }
package_dir() {
  local version
  version=$(awk -v name="$1:" '$1==name && NF==1{grab=1;next} grab&&$1=="version:"{gsub(/"/,"",$2);print $2;exit}' app/pubspec.lock)
  [[ -d "$cache/$1-$version" ]] || { echo "Missing $1-$version" >&2; exit 1; }
  printf '%s\n' "$cache/$1-$version"
}
compile_module() {
  local module=$1 pkg src obj log manifest res
  pkg=$(package_dir "$module")
  if [[ -d "$pkg/darwin/$module" ]]; then pkg="$pkg/darwin/$module"; else pkg="$pkg/macos/$module"; fi
  src="$pkg/Sources/$module"
  [[ ! -d "$pkg/Classes" ]] || src="$pkg/Classes"
  [[ -f "$pkg/Package.swift" && -d "$src" ]] || { echo "Missing sources for $module"; return 1; }
  local sources=()
  while IFS= read -r -d '' file; do sources+=("$file"); done < <(find "$src" -type f -name '*.swift' -print0)
  log="$out/logs/$module.log"
  obj="$out/objects/$module.o"
  if [[ ! -s "$obj" || ! -s "$out/modules/$module.swiftmodule" || "$0" -nt "$obj" ]]; then
    echo "Compiling $module (${#sources[@]} files)"
    swiftc -sdk "$SDKROOT" -target "$target" -swift-version 5 -parse-as-library -O -whole-module-optimization \
      -module-cache-path "$out/cache" -F "$flutter" -module-name "$module" -emit-module \
      -emit-module-path "$out/modules/$module.swiftmodule" -emit-object -o "$obj" "${sources[@]}" \
      >"$log" 2>&1 || { head -55 "$log"; return 1; }
  fi
  for manifest in "$src/PrivacyInfo.xcprivacy" "$src/Resources/PrivacyInfo.xcprivacy"; do
    if [[ -f "$manifest" ]]; then
      res="$out/Resources/${module}_${module}.bundle/Contents"
      mkdir -p "$res/Resources"
      cp "$manifest" "$res/Resources/"
      cat > "$res/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.dshgo.resources.${module//_/-}</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
    fi
  done
}
swift_modules=(connectivity_plus file_picker_darwin file_selector_macos flutter_secure_storage_darwin mobile_scanner screen_retriever_macos share_plus shared_preferences_foundation tray_manager url_launcher_macos webview_flutter_wkwebview window_manager)
build_swift() {
  local jobs=() module pid failed=0
  for module in "${swift_modules[@]}"; do
    compile_module "$module" &
    jobs+=("$!")
    if (( ${#jobs[@]} >= 4 )); then
      for pid in "${jobs[@]}"; do wait "$pid" || failed=1; done
      jobs=()
    fi
  done
  if (( ${#jobs[@]} )); then
    for pid in "${jobs[@]}"; do wait "$pid" || failed=1; done
  fi
  (( failed == 0 ))
}
build_sherpa() {
  local sherpa
  sherpa=$(package_dir sherpa_onnx_macos)
  cp "$sherpa/macos/sherpa_onnx_macos/sherpa-onnx.xcframework/macos-arm64_x86_64/libsherpa-onnx-c-api.dylib" "$out/Frameworks/"
}
build_webrtc() {
  local pkg src file obj include
  pkg=$(package_dir flutter_webrtc)
  src="$pkg/macos/flutter_webrtc/Sources/flutter_webrtc"
  include="$src/include/flutter_webrtc"
  local slices=("$base"/rtc/WebRTC.xcframework/macos-*/WebRTC.framework)
  local framework=${slices[0]}
  [[ -f "$framework/WebRTC" ]] || { echo 'Missing WebRTC macOS slice'; return 1; }
  local rtc="${framework%/*}"
  mkdir -p "$out/modules/flutter_webrtc"
  cat > "$out/modules/flutter_webrtc/WebRTCPlugin.h" <<HEADER
#import <TargetConditionals.h>
#import "$include/FlutterWebRTCPlugin.h"
HEADER
  cat > "$out/modules/flutter_webrtc/module.modulemap" <<'MAP'
module flutter_webrtc {
  header "WebRTCPlugin.h"
  export *
}
MAP
  echo "Compiling flutter_webrtc"
  for file in "$src"/*.m; do
    obj="$out/objects/rtc_${file##*/}"
    obj="${obj%.m}.o"
    if [[ ! -s "$obj" || "$0" -nt "$obj" || "$file" -nt "$obj" ]]; then
      clang -target "$target" -isysroot "$SDKROOT" -fobjc-arc -fmodules -fblocks -O2 \
        -fmodules-cache-path="$out/cache" -I "$include" -F "$flutter" -F "$rtc" -include TargetConditionals.h \
        -c "$file" -o "$obj" >"$out/logs/${file##*/}.log" 2>&1 || { head -55 "$out/logs/${file##*/}.log"; return 1; }
    fi
  done
  if file "$framework/WebRTC" | grep -q 'dynamically linked shared library'; then
    ditto "$framework" "$out/Frameworks/WebRTC.framework"
  fi
  {
    printf '%s\n' "-F" "$flutter" "-F" "$rtc" "-I" "$out/modules" "-I" "$out/modules/flutter_webrtc"
    printf '%s\n' '-Xlinker' '-rpath' '-Xlinker' '@executable_path/../Frameworks'
    printf '%s\n' "-L" "$out/Frameworks" "-lsherpa-onnx-c-api" "-lc++"
    for sys in FlutterMacOS WebRTC ScreenCaptureKit AVFoundation CoreMedia CoreVideo AudioToolbox VideoToolbox CoreFoundation CoreGraphics CoreImage CoreAudio QuartzCore AppKit Security; do
      printf '%s\n' "-framework" "$sys"
    done
    printf '%s\n' "$out"/objects/*.o
  } > "$out/link.rsp"
  if [[ -f app/macos/Flutter/GeneratedPluginRegistrant.swift ]]; then
    echo "Link-checking the Flutter generated registrant"
    swiftc -sdk "$SDKROOT" -target "$target" -swift-version 5 -module-cache-path "$out/cache" \
      -emit-library -module-name DshRegistrationCheck app/macos/Flutter/GeneratedPluginRegistrant.swift \
      "@$out/link.rsp" -o "$out/registration-check.dylib" >"$out/logs/link.log" 2>&1 || { head -75 "$out/logs/link.log"; return 1; }
  fi
}
case "${1:-all}" in
  swift) build_sherpa; build_swift ;;
  rtc) build_webrtc ;;
  all) build_sherpa; build_swift; build_webrtc ;;
  *) exit 64 ;;
esac
