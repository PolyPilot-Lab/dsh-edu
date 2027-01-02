// Native desktop OS file drag-and-drop bridge (`dsh/desktop_drop`).
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/attachments.dart' show inlineImageType, maxFileBytes, maxImageBytes;
import 'platform.dart';

/// Phase of a native desktop OS file drag-and-drop interaction.
enum DesktopDropPhase { entered, updated, exited, dropped }

/// Parsed payload from the native macOS/Windows `dsh/desktop_drop` channel.
@immutable
final class DesktopDropEvent {
  const DesktopDropEvent({
    required this.phase,
    this.position,
    this.paths = const [],
  });

  final DesktopDropPhase phase;

  /// Logical viewport offset inside the Flutter window, or null when unavailable.
  final Offset? position;

  /// Local filesystem paths dragged by the user (populated on [DesktopDropPhase.dropped]
  /// and optionally during hover phases).
  final List<String> paths;
}

/// Result of validating and reading a locally dropped file into memory.
@immutable
final class DesktopDroppedFileResult {
  const DesktopDroppedFileResult.ok(this.name, this.bytes) : error = null;
  const DesktopDroppedFileResult.error(this.error) : name = null, bytes = null;

  final String? name;
  final Uint8List? bytes;
  final String? error;

  bool get isOk => error == null && name != null && bytes != null;
}

/// Validates and reads a single local file path dropped from the OS file manager,
/// enforcing the same size ceilings as `AttachmentPicker` before loading bytes.
Future<DesktopDroppedFileResult> readDroppedDesktopFile(String rawPath) async {
  final path = rawPath.trim();
  if (path.isEmpty) {
    return const DesktopDroppedFileResult.error('未识别到有效文件路径');
  }
  final name = _basename(path);
  try {
    final stat = await FileStat.stat(path);
    if (stat.type == FileSystemEntityType.notFound) {
      return DesktopDroppedFileResult.error('找不到文件「$name」');
    }
    if (stat.type != FileSystemEntityType.file) {
      return DesktopDroppedFileResult.error('暂不支持直接拖入文件夹「$name」，请拖入单个文件或图片');
    }
    if (stat.size <= 0) {
      return DesktopDroppedFileResult.error('文件「$name」为空，无法导入');
    }
    if (stat.size > maxFileBytes) {
      return DesktopDroppedFileResult.error('文件「$name」超过 200 MB 上限，无法导入');
    }
    final bytes = await File(path).readAsBytes();
    if (bytes.isEmpty) {
      return DesktopDroppedFileResult.error('文件「$name」为空，无法导入');
    }
    if (inlineImageType(bytes) != null && bytes.length > maxImageBytes) {
      return DesktopDroppedFileResult.error('图片「$name」超过 20 MB 上限，无法导入');
    }
    return DesktopDroppedFileResult.ok(name, bytes);
  } on FileSystemException {
    return DesktopDroppedFileResult.error('无法读取文件「$name」，请检查文件权限后重试');
  } on Object {
    return DesktopDroppedFileResult.error('读取文件「$name」失败，请改用点击上传');
  }
}

String _basename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  final base = idx >= 0 ? normalized.substring(idx + 1) : normalized;
  return base.isEmpty ? path : base;
}

/// Callback contract for a mounted drop target registered with [DesktopFileDropService].
final class DesktopDropTargetRegistration {
  DesktopDropTargetRegistration({
    required this.rectProvider,
    required this.isEnabled,
    required this.onHoverChanged,
    required this.onPathsDropped,
  });

  final Rect? Function() rectProvider;
  final bool Function() isEnabled;
  final ValueChanged<bool> onHoverChanged;
  final ValueChanged<List<String>> onPathsDropped;
}

/// Coordinates native OS file drop events across mounted drop zones.
///
/// Only installs a `MethodChannel('dsh/desktop_drop')` handler when running on
/// desktop (`isDesktop`) or when explicitly triggered in widget tests via
/// [dispatchForTesting].
class DesktopFileDropService {
  DesktopFileDropService._();

  static final DesktopFileDropService instance = DesktopFileDropService._();

  static const _channel = MethodChannel('dsh/desktop_drop');

  final List<DesktopDropTargetRegistration> _targets = [];
  DesktopDropTargetRegistration? _hovered;
  bool _handlerInstalled = false;

  /// Registers a mounted drop zone and ensures the desktop method channel
  /// listener is active on desktop platforms.
  void register(DesktopDropTargetRegistration target) {
    if (!_targets.contains(target)) {
      _targets.add(target);
    }
    _ensureInstalled();
  }

  /// Removes a drop zone on dispose and clears its hover state if active.
  void unregister(DesktopDropTargetRegistration target) {
    if (identical(_hovered, target)) {
      _hovered = null;
    }
    _targets.remove(target);
  }

  void _ensureInstalled() {
    if (_handlerInstalled || !isDesktop) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    final phase = switch (call.method) {
      'entered' => DesktopDropPhase.entered,
      'updated' => DesktopDropPhase.updated,
      'exited' => DesktopDropPhase.exited,
      'dropped' => DesktopDropPhase.dropped,
      _ => null,
    };
    if (phase == null) return null;

    Offset? position;
    var paths = const <String>[];
    if (call.arguments case final Map<Object?, Object?> args) {
      final rawX = args['x'];
      final rawY = args['y'];
      if (rawX is num && rawY is num && rawX.isFinite && rawY.isFinite) {
        position = Offset(rawX.toDouble(), rawY.toDouble());
      }
      final rawPaths = args['paths'];
      if (rawPaths is List) {
        paths = [
          for (final item in rawPaths)
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ];
      }
    }
    dispatch(DesktopDropEvent(phase: phase, position: position, paths: paths));
    return true;
  }

  /// Routes a [DesktopDropEvent] to the topmost matching enabled target.
  void dispatch(DesktopDropEvent event) {
    switch (event.phase) {
      case DesktopDropPhase.entered:
      case DesktopDropPhase.updated:
        final hit = _hitTest(event.position);
        _setHovered(hit);
      case DesktopDropPhase.exited:
        _setHovered(null);
      case DesktopDropPhase.dropped:
        final hit = _hitTest(event.position) ?? _hovered;
        _setHovered(null);
        if (hit != null && hit.isEnabled() && event.paths.isNotEmpty) {
          hit.onPathsDropped(List.unmodifiable(event.paths));
        }
    }
  }

  DesktopDropTargetRegistration? _hitTest(Offset? position) {
    for (var i = _targets.length - 1; i >= 0; i--) {
      final target = _targets[i];
      if (!target.isEnabled()) continue;
      final rect = target.rectProvider();
      if (rect == null || rect.isEmpty) continue;
      if (position == null || rect.contains(position)) {
        return target;
      }
    }
    return null;
  }

  void _setHovered(DesktopDropTargetRegistration? next) {
    if (identical(_hovered, next)) return;
    final prev = _hovered;
    _hovered = next;
    prev?.onHoverChanged(false);
    next?.onHoverChanged(true);
  }

  @visibleForTesting
  void dispatchForTesting(DesktopDropEvent event) => dispatch(event);

  @visibleForTesting
  void resetForTesting() {
    _hovered = null;
    _targets.clear();
  }
}
