// Native desktop OS file drag-and-drop bridge (`dsh/desktop_drop`).
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../state/attachments.dart' show readDroppedAttachment;
import '../state/edu_edition.dart' show eduEdition;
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
Future<DesktopDroppedFileResult> readDroppedDesktopFile(String path, {int heldBytes = 0}) async {
  if (path.trim().isEmpty) {
    return DesktopDroppedFileResult.error(appL10n.desktopDropInvalidPath);
  }
  final name = _basename(path);
  try {
    // Reject symlinks before stat() follows them so a benign decoy filename
    // from an untrusted archive cannot silently read an unrelated local target.
    // Check both raw and separator-trimmed paths because POSIX lstat follows
    // symlinks when a trailing slash is present.
    final probePath = _stripTrailingSeparators(path);
    if (FileSystemEntity.isLinkSync(path) || (probePath != path && FileSystemEntity.isLinkSync(probePath))) {
      return DesktopDroppedFileResult.error(appL10n.desktopDropSymlinkUnsupported(name));
    }
    final stat = await FileStat.stat(path);
    if (stat.type == FileSystemEntityType.notFound) {
      return DesktopDroppedFileResult.error(appL10n.desktopDropNotFound(name));
    }
    if (stat.type == FileSystemEntityType.directory) {
      return DesktopDroppedFileResult.error(appL10n.desktopDropDirectoryUnsupported(name));
    }
    if (stat.type != FileSystemEntityType.file) {
      return DesktopDroppedFileResult.error(appL10n.desktopDropUnsupportedType(name));
    }
    if (stat.size <= 0) {
      return DesktopDroppedFileResult.error(appL10n.desktopDropEmptyFile(name));
    }
    final result = await readDroppedAttachment(File(path), name: name, size: stat.size, heldBytes: heldBytes);
    if (result.attachments.isEmpty) {
      return DesktopDroppedFileResult.error(result.problem ?? appL10n.stateShareReadFailed(name));
    }
    return DesktopDroppedFileResult.ok(name, result.attachments.single.bytes);
  } on FileSystemException {
    return DesktopDroppedFileResult.error(appL10n.desktopDropPermissionDenied(name));
  } on Object {
    return DesktopDroppedFileResult.error(appL10n.desktopDropReadFailed(name));
  }
}

String _stripTrailingSeparators(String path) {
  var normalized = Platform.isWindows ? path.replaceAll('\\', '/') : path;
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized;
}

String _basename(String path) {
  // Strip trailing separators without trimming spaces, so parent directories
  // never leak into error messages while exact filenames remain intact.
  final normalized = _stripTrailingSeparators(path);
  final idx = normalized.lastIndexOf('/');
  final base = idx >= 0 ? normalized.substring(idx + 1) : normalized;
  return base.isEmpty ? normalized : base;
}

/// Callback contract for a mounted drop target registered with [DesktopFileDropService].
final class DesktopDropTargetRegistration {
  DesktopDropTargetRegistration({
    required this.rectProvider,
    required this.isEnabled,
    required this.onHoverChanged,
    required this.onPathsDropped,
    this.hitTest,
  });

  final Rect? Function() rectProvider;
  final bool Function(Offset position)? hitTest;
  final bool Function() isEnabled;
  final ValueChanged<bool> onHoverChanged;
  final ValueChanged<List<String>> onPathsDropped;
}

/// Coordinates native OS file drop events across mounted EDU drop zones.
///
/// Native window drag registration starts disabled and is only enabled via
/// `setEnabled` on `MethodChannel('dsh/desktop_drop')` when running desktop
/// DSH-EDU (`isDesktop && eduEdition`) with at least one enabled foreground
/// drop target mounted. Non-EDU builds (`DSH_EDU_EDITION=false`) and screens
/// without active drop zones never intercept OS drags.
class DesktopFileDropService {
  DesktopFileDropService._();

  static final DesktopFileDropService instance = DesktopFileDropService._();

  static const _channel = MethodChannel('dsh/desktop_drop');

  final List<DesktopDropTargetRegistration> _targets = [];
  DesktopDropTargetRegistration? _hovered;
  bool _handlerInstalled = false;
  bool _nativeEnabled = false;

  /// Overrides the build-time [eduEdition] gate in unit tests.
  @visibleForTesting
  bool? debugEduEdition;

  bool get _editionEnabled => debugEduEdition ?? eduEdition;

  /// Registers a mounted drop zone and synchronizes native drag enablement.
  void register(DesktopDropTargetRegistration target) {
    if (!_targets.contains(target)) {
      _targets.add(target);
    }
    _ensureInstalled();
    syncNativeEnabled();
  }

  /// Removes a drop zone on dispose, clears hover if active, and updates native state.
  void unregister(DesktopDropTargetRegistration target) {
    if (identical(_hovered, target)) {
      _hovered = null;
    }
    _targets.remove(target);
    syncNativeEnabled();
  }

  /// Pushes the current active-target state to native macOS/Windows runners so
  /// the OS window only accepts file drops while a foreground EDU target is live.
  void syncNativeEnabled() {
    final shouldEnable = isDesktop && _editionEnabled && _targets.any((t) => t.isEnabled());
    if (shouldEnable) {
      _ensureInstalled();
    } else if (_hovered != null && !_targets.any((t) => identical(t, _hovered) && t.isEnabled())) {
      _setHovered(null);
    }
    if (shouldEnable == _nativeEnabled) return;
    _nativeEnabled = shouldEnable;
    unawaited(_sendNativeEnabled(shouldEnable));
  }

  Future<void> _sendNativeEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setEnabled', {'enabled': enabled});
    } on MissingPluginException {
      // Headless tests and Linux runners do not attach a native drop channel.
    } on PlatformException {
      // Native window may already be tearing down.
    }
  }

  void _ensureInstalled() {
    if (_handlerInstalled || !isDesktop || !_editionEnabled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (!_editionEnabled) {
      _setHovered(null);
      return false;
    }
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
            if (item is String && item.trim().isNotEmpty) item,
        ];
      }
    }
    return dispatch(DesktopDropEvent(phase: phase, position: position, paths: paths));
  }

  /// Routes a [DesktopDropEvent] to the topmost matching enabled target.
  /// Returns `true` when an enabled target handled the event.
  bool dispatch(DesktopDropEvent event) {
    if (!_editionEnabled) {
      _setHovered(null);
      return false;
    }
    switch (event.phase) {
      case DesktopDropPhase.entered:
      case DesktopDropPhase.updated:
        final hit = _hitTest(event.position);
        _setHovered(hit);
        return hit != null;
      case DesktopDropPhase.exited:
        _setHovered(null);
        return true;
      case DesktopDropPhase.dropped:
        final hit = _hitTest(event.position);
        _setHovered(null);
        if (hit != null && hit.isEnabled() && event.paths.isNotEmpty) {
          hit.onPathsDropped(List.unmodifiable(event.paths));
          return true;
        }
        return false;
    }
  }

  DesktopDropTargetRegistration? _hitTest(Offset? position) {
    if (position == null || !position.isFinite) return null;
    for (var i = _targets.length - 1; i >= 0; i--) {
      final target = _targets[i];
      if (!target.isEnabled()) continue;
      final rect = target.rectProvider();
      if (rect == null || rect.isEmpty) continue;
      if (rect.contains(position) && (target.hitTest?.call(position) ?? true)) {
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
  bool dispatchForTesting(DesktopDropEvent event) => dispatch(event);

  @visibleForTesting
  void resetForTesting() {
    _hovered = null;
    _targets.clear();
    _nativeEnabled = false;
    debugEduEdition = null;
    if (_handlerInstalled) {
      _handlerInstalled = false;
      _channel.setMethodCallHandler(null);
    }
  }
}
