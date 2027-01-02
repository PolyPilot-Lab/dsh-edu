// Unified drop-target wrapper combining desktop OS file drag-and-drop
// (`DesktopFileDropService`) with Flutter's in-app `DragTarget`.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../desktop/desktop_file_drop.dart';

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
typedef DesktopFileDropReader = Future<DesktopDroppedFileResult> Function(String path);

/// Wraps [builder] with both native desktop OS file drag-and-drop support and
/// Flutter's [DragTarget], surfacing a unified `isHovering` flag.
class DesktopFileDropZone extends StatefulWidget {
  const DesktopFileDropZone({
    super.key,
    required this.builder,
    this.enabled = true,
    this.onFileDropped,
    this.onDropError,
    this.fileReader = readDroppedDesktopFile,
  });

  final Widget Function(BuildContext context, bool isHovering) builder;
  final bool enabled;
  final ValueChanged<({String name, Uint8List bytes})>? onFileDropped;
  final ValueChanged<String>? onDropError;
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

  bool get _isHovering => widget.enabled && (_osHovering || _flutterHovering);

  @override
  void initState() {
    super.initState();
    _registration = DesktopDropTargetRegistration(
      rectProvider: _resolveGlobalRect,
      isEnabled: () =>
          mounted &&
          widget.enabled &&
          widget.onFileDropped != null &&
          (ModalRoute.of(context)?.isCurrent ?? true),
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

  void _handleOsHoverChanged(bool hovering) {
    if (!mounted || _osHovering == hovering) return;
    setState(() => _osHovering = hovering);
  }

  void _handleOsPathsDropped(List<String> paths) {
    if (!mounted || !widget.enabled || paths.isEmpty) return;
    final epoch = ++_dropEpoch;
    unawaited(_readAndForwardFirstFile(paths.first, epoch));
  }

  Future<void> _readAndForwardFirstFile(String path, int epoch) async {
    final result = await widget.fileReader(path);
    if (!mounted || !widget.enabled || epoch != _dropEpoch) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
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
        final accept = widget.enabled && widget.onFileDropped != null && details.data.bytes.isNotEmpty;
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
        if (!widget.enabled) return;
        final payload = details.data;
        if (payload.bytes.isEmpty) {
          widget.onDropError?.call('文件「${payload.name}」为空，无法导入');
          return;
        }
        widget.onFileDropped?.call((name: payload.name, bytes: payload.bytes));
      },
      builder: (context, candidateData, _) => KeyedSubtree(
        key: _zoneKey,
        child: widget.builder(context, _isHovering || (widget.enabled && candidateData.isNotEmpty)),
      ),
    );
  }
}
