// Cross-platform hardware stylus shortcut bridge for the infinite whiteboard:
// - iOS / iPadOS: Apple Pencil 2nd-gen / Pro barrel double-tap (`UIPencilInteraction`)
//   and Apple Pencil Pro squeeze (iOS 17.5+) delivered via `dsh/stylus/events`.
// - Android: Stylus hardware barrel / tail keys (`KEYCODE_STYLUS_BUTTON_*`)
//   delivered via the same `dsh/stylus/events` channel.
// - Platforms without a native handler ignore `MissingPluginException` cleanly.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Semantic hardware shortcut emitted by a stylus barrel gesture or button.
enum EduStylusHardwareAction { toggleEraser }

/// Subscribes to native stylus hardware gestures (e.g. Apple Pencil double-tap)
/// while gracefully degrading to a no-op stream on platforms without the channel.
abstract final class EduStylusHardware {
  static const EventChannel _channel = EventChannel('dsh/stylus/events');

  static StreamController<EduStylusHardwareAction>? _controller;
  static StreamSubscription<Object?>? _nativeSub;
  static int _listenerCount = 0;

  /// Optional test hook to inject synthetic hardware stylus events without a channel.
  @visibleForTesting
  static Stream<EduStylusHardwareAction>? debugEventStream;

  /// Broadcast stream of hardware stylus actions. Native channel attachment is
  /// reference-counted so iOS/Android only register interactions while a board
  /// is mounted and listening.
  static Stream<EduStylusHardwareAction> get events {
    final override = debugEventStream;
    if (override != null) return override;
    _controller ??= StreamController<EduStylusHardwareAction>.broadcast(
      onListen: _attachNative,
      onCancel: _detachNative,
    );
    return _controller!.stream;
  }

  /// Parses a raw platform event payload into a semantic stylus action, or `null`
  /// when the user configured the OS to ignore the gesture.
  @visibleForTesting
  static EduStylusHardwareAction? parseEvent(Object? raw) {
    if (raw is String) {
      return switch (raw) {
        'doubleTap' || 'toggleEraser' || 'squeeze' => EduStylusHardwareAction.toggleEraser,
        _ => null,
      };
    }
    if (raw is! Map) return null;
    final event = raw['event']?.toString();
    final preferredAction = raw['preferredAction']?.toString();
    if (preferredAction == 'ignore') return null;
    return switch (event) {
      'doubleTap' || 'toggleEraser' || 'squeeze' => EduStylusHardwareAction.toggleEraser,
      _ => null,
    };
  }

  static void _attachNative() {
    _listenerCount++;
    if (_nativeSub != null) return;
    try {
      _nativeSub = _channel.receiveBroadcastStream().listen(
        (raw) {
          final action = parseEvent(raw);
          if (action != null && (_controller?.hasListener ?? false)) {
            _controller!.add(action);
          }
        },
        onError: (_) {
          // Platforms without `dsh/stylus/events` (desktop/web/unit tests) raise
          // MissingPluginException here; swallow cleanly without disrupting board UI.
        },
      );
    } on MissingPluginException {
      // No native handler registered on this platform.
    }
  }

  static void _detachNative() {
    _listenerCount = _listenerCount > 0 ? _listenerCount - 1 : 0;
    if (_listenerCount > 0) return;
    final sub = _nativeSub;
    _nativeSub = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((_) {}));
    }
  }
}
