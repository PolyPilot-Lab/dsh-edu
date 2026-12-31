#!/bin/bash
# Local, ad-hoc signed Flutter build for the current Mac.
set -euo pipefail
cd "$(dirname "$0")/../../.."
xcodebuild -version | grep '^Xcode ' || { echo '需要安装并选择完整 Xcode。' >&2; exit 1; }
export DSH_TEST_FONT_DIR="${DSH_TEST_FONT_DIR:-$HOME/Developer/dsh-test-fonts}"
(
  cd app
  flutter pub get --enforce-lockfile
  flutter analyze --no-pub
  flutter test --no-pub test/desktop/desktop_render_perf_test.dart test/desktop/quit_agents_test.dart
  flutter build macos --release --no-pub
)
tooling/desktop/macos/package-client.sh "app/build/macos/Build/Products/Release/DSH-EDU.app"
