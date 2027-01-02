// Unified drop-target wrapper combining desktop OS file drag-and-drop
// (`DesktopFileDropService`) with Flutter's in-app `DragTarget`.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/material.dart';

import '../../desktop/desktop_file_drop.dart';
import '../../state/attachments.dart' show DraftAttachment, attachmentBudgetProblem, attachmentProblem;

/// Typed in-app drag payload accepted by [DesktopFileDropZone]'s `DragTarget`.
@immutable
final class EduDropFilePayload {
  const EduDropFilePayload({
    required this.name,
    required this.bytes,
  });

  final String name;
  final Uint8List bytes;
}

/// Callback for reading a dropped local path into memory; injectable in tests.
typedef DesktopFileDropReader = Future<DesktopDroppedFileResult> Function(String path, {int heldBytes});

/// Captured at drop time, before any asynchronous file access.
typedef DesktopDropScope = ({int heldBytes, bool Function() isCurrent});

/// A nested navigator can still report its own top route under a root dialog.
bool isForegroundRoute(BuildContext context) {
  var route = ModalRoute.of(context);
  while (route != null) {
    if (!route.isCurrent) return false;
    route = ModalRoute.of(route.navigator!.context);
  }
  return true;
}

/// Wraps [builder] with both native desktop OS file drag-and-drop support and
/// Flutter's [DragTarget], surfacing a unified `isHovering` flag.
class DesktopFileDropZone extends StatefulWidget {
  const DesktopFileDropZone({
    super.key,
    required this.builder,
    this.enabled = true,
    this.onFileDropped,
    this.onDropError,
    this.captureDropScope,
    this.fileReader = readDroppedDesktopFile,
  });

  final Widget Function(BuildContext context, bool isHovering) builder;
  final bool enabled;
  final ValueChanged<({String name, Uint8List bytes})>? onFileDropped;
  final ValueChanged<String>? onDropError;
  final DesktopDropScope Function()? captureDropScope;
  final DesktopFileDropReader fileReader;

  @override
  State<DesktopFileDropZone> createState() => _DesktopFileDropZoneState();
}

class _DesktopFileDropZoneState extends State<DesktopFileDropZone> {
  final GlobalKey _zoneKey = GlobalKey();
  late final DesktopDropTargetRegistration _registration;
  bool _osHovering = false;
  bool _flutterHovering = false;
  int _dropEpoch = 0;
  late Offset _hitPosition;

  bool get _isHovering => widget.enabled && (_osHovering || _flutterHovering);
  bool get _canDrop => mounted && widget.enabled && widget.onFileDropped != null && isForegroundRoute(context);

  @override
  void initState() {
    super.initState();
    _registration = DesktopDropTargetRegistration(
      rectProvider: _resolveGlobalRect,
      isEnabled: () => _canDrop,
      hitTest: (position) {
        if (!_hitsZone(position)) return false;
        _hitPosition = position;
        return true;
      },
      onHoverChanged: _handleOsHoverChanged,
      onPathsDropped: _handleOsPathsDropped,
    );
    DesktopFileDropService.instance.register(_registration);
  }

  @override
  void didUpdateWidget(covariant DesktopFileDropZone oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _dropEpoch++;
      if (_osHovering || _flutterHovering) {
        _osHovering = false;
        _flutterHovering = false;
      }
    }
  }

  @override
  void dispose() {
    _dropEpoch++;
    DesktopFileDropService.instance.unregister(_registration);
    super.dispose();
  }

  Rect? _resolveGlobalRect() {
    final box = _zoneKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  bool _hitsZone(Offset position) {
    final box = _zoneKey.currentContext?.findRenderObject();
    if (box == null || !box.attached) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, View.of(context).viewId);
    return result.path.any((entry) => identical(entry.target, box));
  }

  void _handleOsHoverChanged(bool hovering) {
    if (!mounted || _osHovering == hovering) return;
    setState(() => _osHovering = hovering);
  }

  void _handleOsPathsDropped(List<String> paths) {
    if (!_canDrop || paths.isEmpty) return;
    unawaited(_readAndForwardFirstFile(paths.first, ++_dropEpoch, _hitPosition));
  }

  Future<void> _readAndForwardFirstFile(String path, int epoch, Offset position) async {
    final scope = widget.captureDropScope?.call();
    if (scope?.isCurrent() == false) return;
    final result = await widget.fileReader(path, heldBytes: scope?.heldBytes ?? 0);
    if (!_canDrop || epoch != _dropEpoch || scope?.isCurrent() == false || !_hitsZone(position)) return;
    if (result.isOk) {
      widget.onFileDropped?.call((name: result.name!, bytes: result.bytes!));
    } else if (result.error case final err?) {
      widget.onDropError?.call(err);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<EduDropFilePayload>(
      onWillAcceptWithDetails: (details) {
        final accept = _canDrop && details.data.bytes.isNotEmpty;
        if (accept && !_flutterHovering) {
          setState(() => _flutterHovering = true);
        }
        return accept;
      },
      onLeave: (_) {
        if (_flutterHovering) {
          setState(() => _flutterHovering = false);
        }
      },
      onAcceptWithDetails: (details) {
        if (_flutterHovering) {
          setState(() => _flutterHovering = false);
        }
        if (!_canDrop) return;
        _dropEpoch++;
        final scope = widget.captureDropScope?.call();
        if (scope?.isCurrent() == false) return;
        final payload = details.data;
        final file = DraftAttachment.sniff(payload.name, payload.bytes);
        final issue = attachmentProblem(file) ?? attachmentBudgetProblem(scope?.heldBytes ?? 0, file);
        if (issue != null) {
          widget.onDropError?.call(issue);
          return;
        }
        widget.onFileDropped?.call((name: payload.name, bytes: payload.bytes));
      },
      builder: (context, candidateData, _) => Listener(
        key: _zoneKey,
        behavior: HitTestBehavior.opaque,
        child: widget.builder(context, _isHovering || (widget.enabled && candidateData.isNotEmpty)),
      ),
    );
  }
}
