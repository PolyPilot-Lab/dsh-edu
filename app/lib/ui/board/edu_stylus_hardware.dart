// Cross-platform hardware stylus shortcut bridge for the infinite whiteboard:
// - iOS / iPadOS: Apple Pencil 2nd-gen / Pro barrel double-tap (`UIPencilInteraction`)
//   and Apple Pencil Pro squeeze (iOS 17.5+) delivered via `dsh/stylus/events`.
// - Android: Stylus hardware barrel / tail keys (`KEYCODE_STYLUS_BUTTON_*`)
//   delivered via the same `dsh/stylus/events` channel.
// - Other hosts use pointer gestures only.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Semantic hardware shortcut emitted by a stylus barrel gesture or button.
enum EduStylusHardwareAction { toggleEraser, androidPrimary, androidSecondary }

/// Subscribes to native stylus hardware gestures (e.g. Apple Pencil double-tap)
/// while gracefully degrading to a no-op stream on platforms without the channel.
abstract final class EduStylusHardware {
  static const EventChannel _channel = EventChannel('dsh/stylus/events');

  static final _nativeEvents = _channel
      .receiveBroadcastStream()
      .map(parseEvent)
      .where((action) => action != null)
      .cast<EduStylusHardwareAction>();

  /// Optional test hook to inject synthetic hardware stylus events without a channel.
  @visibleForTesting
  static Stream<EduStylusHardwareAction>? debugEventStream;

  /// Broadcast stream of hardware stylus actions. Native channel attachment is
  /// reference-counted so iOS/Android only register interactions while a board
  /// is mounted and listening.
  static Stream<EduStylusHardwareAction> get events {
    final override = debugEventStream;
    if (override != null) return override;
    // EventChannel reports missing listen/cancel handlers via FlutterError, not stream errors.
    if (kIsWeb || !(Platform.isIOS || Platform.isAndroid)) return const Stream.empty();
    return _nativeEvents;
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
    if (event == 'doubleTap' && raw['source'] == 'android_stylus_key') {
      if (raw['keyCode'] == 308) return EduStylusHardwareAction.androidPrimary;
      if (raw['keyCode'] == 309) return EduStylusHardwareAction.androidSecondary;
    }
    return switch (event) {
      'doubleTap' || 'toggleEraser' || 'squeeze' => EduStylusHardwareAction.toggleEraser,
      _ => null,
    };
  }
}
