// Whether this run is the desktop app (docs/design/desktop.md): one Flutter app, the
// screens change on a computer.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show MediaQueryData;

/// Tests run on a computer too: they say which layout they mean.
@visibleForTesting
bool? debugDesktop;

/// The window's own title bar (desktop/ui/desktop_title_bar.dart): what a dialog leaves free.
const desktopTitleBar = 40.0;

bool get isDesktop => debugDesktop ?? (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// The Mac's traffic lights end near x=70 and y=23. Keep the background
/// full bleed. Toolbars can use the room to their right, while other root
/// routes use the top safe area. DesktopFrame consumes it for nested pages.
const macControlsWidth = 84.0;
const macControlsHeight = 28.0;

MediaQueryData windowMedia(MediaQueryData media) {
  if (defaultTargetPlatform != TargetPlatform.macOS || media.padding.top >= macControlsHeight) return media;
  return media.copyWith(
    padding: media.padding.copyWith(top: macControlsHeight),
    viewPadding: media.viewPadding.copyWith(
      top: media.viewPadding.top < macControlsHeight ? macControlsHeight : media.viewPadding.top,
    ),
  );
}
