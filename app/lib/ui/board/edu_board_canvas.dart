// 2D infinite whiteboard viewport:
// - Infinite-plane hit-testable multi-column cards (viewport-space projection + local scale)
// - 3 authentic board surfaces (warm dry-erase whiteboard, engineering grid paper, green chalkboard)
// - Variable-width calligraphy pen/chalk, multiply chisel highlighter, straight-line & tapered arrows
// - Apple Pencil / Stylus quick-ink, hover preview cursor, inverted-stylus eraser, palm rejection
// - Glowing fading laser pointer (EduBoardTool.laser)
// - Animated AI teacher dynamic annotations (hand-drawn red circle, wavy underline, curved callout arrow, laser sweep)
// - Circle-to-ask lasso ring overlay

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_layout.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart' show EduBoardBranchLink;
import 'edu_board_labs.dart';
import 'edu_board_motion.dart';

/// Animated render state of one AI teacher dynamic annotation on the whiteboard.
final class EduTeacherCueState {
  const EduTeacherCueState({
    required this.cue,
    required this.resolvedStepId,
    required this.progress,
    required this.opacity,
  });

  final EduBoardCue cue;
  final String resolvedStepId;

  /// Drawing animation progress `0.0..1.0`.
  final double progress;

  /// Fade-out opacity `0.0..1.0` (used for decaying laser sweeps).
  final double opacity;
}

class EduBoardCanvas extends StatefulWidget {
  const EduBoardCanvas({
    super.key,
    required this.doc,
    required this.layout,
    required this.camera,
    required this.tool,
    required this.ink,
    required this.inkVersion,
    required this.activeStepId,
    required this.circledStepIds,
    required this.cardBuilder,
    required this.onCameraChanged,
    required this.onUserMoved,
    required this.onInkChanged,
    required this.onInkCommitted,
    required this.onCardMeasured,
    required this.onLassoHits,
    required this.onViewportChanged,
    this.surface = EduBoardSurface.whiteboard,
    this.inkWeight = EduInkWeight.medium,
    this.showInk = true,
    this.strokeShape = EduStrokeShape.freehand,
    this.stylusOnly = false,
    this.quickStylusTool = EduBoardTool.bluePen,
    this.teacherCues = const [],
    this.showTeacherCues = true,
    this.stepAnchors = const {},
    this.anchorVersion = 0,
    this.onInteractiveTouch,
    this.branchLinks = const [],
    this.cueOverlayListenable,
    this.teacherCuesGetter,
    this.cameraListenable,
  });

  final EduBoardDoc doc;
  final EduBoardLayout layout;
  final EduBoardCamera camera;
  final EduBoardTool tool;
  final EduInkController ink;
  final int inkVersion;
  final String? activeStepId;
  final Set<String> circledStepIds;
  final Widget Function(BuildContext context, EduBoardStep step, bool active) cardBuilder;
  final ValueChanged<EduBoardCamera> onCameraChanged;
  final VoidCallback onUserMoved;
  final VoidCallback onInkChanged;
  final VoidCallback onInkCommitted;
  final void Function(String stepId, double height) onCardMeasured;
  final ValueChanged<List<String>> onLassoHits;
  final ValueChanged<Size> onViewportChanged;
  final EduBoardSurface surface;
  final EduInkWeight inkWeight;
  final bool showInk;
  final EduStrokeShape strokeShape;
  final bool stylusOnly;
  final EduBoardTool quickStylusTool;
  final List<EduTeacherCueState> teacherCues;
  final bool showTeacherCues;

  /// Optional measured card-local bounding boxes for cue sub-regions (`formula`, `lab`).
  final Map<String, Map<EduCueTarget, Rect>> stepAnchors;
  final int anchorVersion;

  /// Fired when the user begins interacting with an embedded lab/slider control.
  final VoidCallback? onInteractiveTouch;

  /// Spatial side-branch connectors drawn as curved dashed arrows with label pills.
  final List<EduBoardBranchLink> branchLinks;

  /// Optional decoupled repaint listenable for teacher cue overlays (`EduBoardCueOverlayNotifier`).
  final Listenable? cueOverlayListenable;

  /// Optional getter returning live teacher cue states whenever [cueOverlayListenable] ticks.
  final List<EduTeacherCueState> Function()? teacherCuesGetter;

  /// Optional live camera listenable (`EduBoardCameraNotifier`) for 120fps pan/zoom/glide isolation.
  final ValueListenable<EduBoardCamera>? cameraListenable;

  @override
  State<EduBoardCanvas> createState() => _EduBoardCanvasState();
}

class _LaserSample {
  const _LaserSample(this.world, this.atMs);
  final Offset world;
  final int atMs;
}

class _EduBoardCanvasState extends State<EduBoardCanvas> with SingleTickerProviderStateMixin {
  final Map<int, Offset> _pointers = {};
  int? _activeStylusPointer;
  final List<_LaserSample> _laserTrail = [];
  late final AnimationController _laserTicker = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..addListener(_pruneLaser);

  bool _childLocked = false;
  bool _panning = false;
  bool _drawing = false;
  bool _lasering = false;
  bool _lassoing = false;
  Offset? _panStartLocal;
  EduBoardCamera? _panStartCam;
  Offset? _pinchStartFocal;
  double? _pinchStartDist;
  EduBoardCamera? _pinchStartCam;
  Offset? _activeTipWorld;
  Offset? _hoverWorld;
  bool _hoverIsStylus = false;
  List<Offset> _lassoPoints = const [];
  Size _lastViewport = Size.zero;

  static const _laserLifetimeMs = 1100;

  @override
  void dispose() {
    _laserTicker.dispose();
    super.dispose();
  }

  void _pruneLaser() {
    if (_laserTrail.isEmpty) {
      if (_laserTicker.isAnimating) _laserTicker.stop();
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _laserTrail.removeWhere((s) => now - s.atMs > _laserLifetimeMs);
    if (_laserTrail.isEmpty && !_lasering) {
      _laserTicker.stop();
    }
    if (mounted) setState(() {});
  }

  EduBoardCamera get _liveCamera => widget.cameraListenable?.value ?? widget.camera;

  void _pushLaser(Offset world) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_laserTrail.isEmpty || (world - _laserTrail.last.world).distance >= 1.5 / _liveCamera.zoom) {
      _laserTrail.add(_LaserSample(world, now));
      if (_laserTrail.length > 90) _laserTrail.removeAt(0);
    }
    if (!_laserTicker.isAnimating) _laserTicker.repeat();
    setState(() => _activeTipWorld = world);
  }

  bool get _isInkTool =>
      widget.tool == EduBoardTool.bluePen ||
      widget.tool == EduBoardTool.redPen ||
      widget.tool == EduBoardTool.highlighter ||
      widget.tool == EduBoardTool.eraser;

  double? _stylusPressure(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus && e.pressureMax > e.pressureMin) {
      return ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(0.0, 1.0);
    }
    return null;
  }

  void _onChildLock(bool locked) {
    _childLocked = locked;
    if (locked) {
      widget.onInteractiveTouch?.call();
      if (_panning) {
        _panning = false;
        _panStartLocal = null;
        _panStartCam = null;
      }
    }
  }

  void _handlePointerHover(PointerHoverEvent e) {
    final isStylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (!isStylus && !_isInkTool && widget.tool != EduBoardTool.laser) {
      if (_hoverWorld != null) setState(() => _hoverWorld = null);
      return;
    }
    setState(() {
      _hoverWorld = _liveCamera.screenToWorld(e.localPosition);
      _hoverIsStylus = isStylus;
    });
  }

  void _handlePointerDown(PointerDownEvent e) {
    if (e.buttons != 0 && (e.buttons & kPrimaryButton) == 0) return;
    final isStylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;

    // Hardware-grade palm rejection: a stray touch/palm landing while Apple Pencil /
    // stylus is actively writing or lasering is silently ignored (never cancels stroke
    // and never combines with stylus into a 2-finger pinch!).
    if (_activeStylusPointer != null && !isStylus) {
      return;
    }

    // Conversely, if a wrist/palm was already resting on the glass before the stylus
    // touched down, preempt any tentative touch pan/pinch so the stylus writes immediately.
    if (isStylus) {
      _panning = false;
      _panStartLocal = null;
      _panStartCam = null;
      _pinchStartFocal = null;
      _pinchStartDist = null;
      _pinchStartCam = null;
      _activeStylusPointer = e.pointer;
      _hoverWorld = null;
    } else {
      _pointers[e.pointer] = e.localPosition;
      _hoverWorld = null;

      // Second finger (touch-only) promotes to focal pinch-zoom and cleanly cancels
      // any tentative single-finger stroke so pinch never leaves stray dots.
      if (_pointers.length == 2) {
        if (_drawing) {
          _drawing = false;
          _activeTipWorld = null;
          if (widget.ink.cancel()) widget.onInkChanged();
        }
        _lasering = false;
        if (_lassoing) {
          setState(() {
            _lassoing = false;
            _lassoPoints = const [];
          });
        }
        _panning = false;
        final pts = _pointers.values.toList();
        _pinchStartFocal = (pts[0] + pts[1]) / 2;
        _pinchStartDist = math.max(8.0, (pts[0] - pts[1]).distance);
        _pinchStartCam = _liveCamera;
        widget.onUserMoved();
        return;
      }
      if (_pointers.length > 2) return;
    }

    if (widget.tool == EduBoardTool.laser && (!widget.stylusOnly || isStylus)) {
      _lasering = true;
      _pushLaser(_liveCamera.screenToWorld(e.localPosition));
      return;
    }

    if (widget.tool == EduBoardTool.lasso && (!widget.stylusOnly || isStylus)) {
      widget.onUserMoved();
      setState(() {
        _lassoing = true;
        _lassoPoints = [_liveCamera.screenToWorld(e.localPosition)];
      });
      return;
    }

    // Stylus quick-ink + palm rejection:
    // - Apple Pencil / stylus writes immediately even when toolbar is in pan mode!
    // - When [stylusOnly] is enabled, finger touch pans smoothly instead of leaving stray palm marks.
    final EduBoardTool? effectiveInkTool;
    if (e.kind == PointerDeviceKind.invertedStylus) {
      effectiveInkTool = EduBoardTool.eraser;
    } else if (isStylus) {
      effectiveInkTool = _isInkTool ? widget.tool : widget.quickStylusTool;
    } else if (_isInkTool && !widget.stylusOnly) {
      effectiveInkTool = widget.tool;
    } else {
      effectiveInkTool = null;
    }

    if (effectiveInkTool != null) {
      widget.onUserMoved();
      final cam = _liveCamera;
      final world = cam.screenToWorld(e.localPosition);
      final started = widget.ink.begin(
        world,
        effectiveInkTool,
        cam.zoom,
        weight: widget.inkWeight,
        shape: effectiveInkTool == EduBoardTool.eraser ? EduStrokeShape.freehand : widget.strokeShape,
        pressure: _stylusPressure(e),
        timestampMicros: e.timeStamp.inMicroseconds,
      );
      if (started) {
        _drawing = true;
        setState(() => _activeTipWorld = world);
        widget.onInkChanged();
      }
      return;
    }
    if (!_childLocked) {
      _panning = true;
      _panStartLocal = e.localPosition;
      _panStartCam = _liveCamera;
    }
  }

  void _handlePointerMove(PointerMoveEvent e) {
    if (_activeStylusPointer != null) {
      if (e.pointer != _activeStylusPointer) return;
    } else {
      if (!_pointers.containsKey(e.pointer)) return;
      _pointers[e.pointer] = e.localPosition;

      if (_pointers.length == 2 && _pinchStartFocal != null && _pinchStartDist != null && _pinchStartCam != null) {
        final pts = _pointers.values.toList();
        final focal = (pts[0] + pts[1]) / 2;
        final dist = math.max(8.0, (pts[0] - pts[1]).distance);
        final scaleFactor = dist / _pinchStartDist!;
        final base = _pinchStartCam!;
        final nextZoom = (base.zoom * scaleFactor).clamp(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom);
        final ratio = nextZoom / base.zoom;
        final nextX = focal.dx - (_pinchStartFocal!.dx - base.x) * ratio;
        final nextY = focal.dy - (_pinchStartFocal!.dy - base.y) * ratio;
        widget.onCameraChanged(EduBoardCamera(x: nextX, y: nextY, zoom: nextZoom));
        return;
      }
    }
    if (_lasering) {
      _pushLaser(_liveCamera.screenToWorld(e.localPosition));
      return;
    }
    if (_lassoing) {
      final cam = _liveCamera;
      final world = cam.screenToWorld(e.localPosition);
      if (_lassoPoints.isEmpty || (world - _lassoPoints.last).distance >= 2.0 / cam.zoom) {
        setState(() => _lassoPoints = [..._lassoPoints, world]);
      }
      return;
    }
    if (_drawing) {
      final world = _liveCamera.screenToWorld(e.localPosition);
      final changed = widget.ink.move(
        world,
        pressure: _stylusPressure(e),
        timestampMicros: e.timeStamp.inMicroseconds,
      );
      setState(() => _activeTipWorld = world);
      if (changed) widget.onInkChanged();
      return;
    }
    if (_panning && !_childLocked && _panStartLocal != null && _panStartCam != null) {
      final delta = e.localPosition - _panStartLocal!;
      if (delta.distance > 3) {
        widget.onUserMoved();
        widget.onCameraChanged(_panStartCam!.translateBy(delta));
      }
    }
  }

  void _handlePointerUpOrCancel(PointerEvent e, {required bool cancelled}) {
    final isActiveStylus = _activeStylusPointer == e.pointer;
    if (isActiveStylus) {
      _activeStylusPointer = null;
    } else {
      _pointers.remove(e.pointer);
      if (_pointers.length < 2) {
        _pinchStartFocal = null;
        _pinchStartDist = null;
        _pinchStartCam = null;
      }
      // If stylus is still writing, lifting a resting palm does not disturb it.
      if (_activeStylusPointer != null || _pointers.isNotEmpty) return;
    }

    _panning = false;
    _panStartLocal = null;
    _panStartCam = null;

    if (_lasering) {
      _lasering = false;
      setState(() => _activeTipWorld = null);
      return;
    }
    if (_lassoing) {
      final pts = _lassoPoints;
      setState(() {
        _lassoing = false;
        _lassoPoints = const [];
      });
      if (!cancelled && pts.isNotEmpty) {
        final rects = {for (final entry in widget.layout.steps.entries) entry.key: entry.value.rect};
        widget.onLassoHits(hitTestLasso(pts, rects));
      }
      return;
    }
    if (_drawing) {
      _drawing = false;
      setState(() => _activeTipWorld = null);
      if (cancelled) {
        if (widget.ink.cancel()) widget.onInkChanged();
      } else if (widget.ink.end()) {
        widget.onInkChanged();
        widget.onInkCommitted();
      }
    }
  }

  void _handlePointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    widget.onUserMoved();
    final cam = _liveCamera;
    final ctrlOrMeta = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    if (ctrlOrMeta) {
      final factor = math.exp(-e.scrollDelta.dy * 0.003);
      widget.onCameraChanged(cam.zoomAround(e.localPosition, factor));
    } else {
      widget.onCameraChanged(cam.translateBy(-e.scrollDelta));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chalk = widget.surface == EduBoardSurface.chalkboard;
    final darkBoard = chalk;

    final paperColor = switch (widget.surface) {
      EduBoardSurface.chalkboard => const Color(0xFF182822),
      EduBoardSurface.gridPaper => const Color(0xFFF6F9FC),
      EduBoardSurface.whiteboard => const Color(0xFFFAF9F5),
    };
    final accentColor = chalk ? const Color(0xFF7CC4FF) : scheme.primary;
    final headerTextColor = chalk ? const Color(0xFFEAF4EE) : scheme.onSurface;
    final dividerColor = chalk ? const Color(0xFF3A574B) : scheme.outlineVariant.withValues(alpha: 0.72);
    final drawingMode =
        ((_isInkTool || widget.tool == EduBoardTool.laser) && !widget.stylusOnly) || widget.tool == EduBoardTool.lasso;

    // Group visible placed steps per visual column to draw subtle derivation flow arrows.
    final colStepMap = <int, List<EduPlacedStep>>{};
    for (final p in widget.layout.steps.values) {
      (colStepMap[p.visualColumn] ??= []).add(p);
    }
    for (final list in colStepMap.values) {
      list.sort((a, b) => a.rect.top.compareTo(b.rect.top));
    }

    // Merge doc-level and prop-level spatial branch links without duplicates.
    final mergedBranchLinks = <EduBoardBranchLink>[];
    final seenBranchKeys = <String>{};
    for (final link in [...widget.doc.branchLinks, ...widget.branchLinks]) {
      final k = '${link.fromStepId}=>${link.toColumnId}';
      if (seenBranchKeys.add(k)) {
        mergedBranchLinks.add(link);
      }
    }

    // Pre-resolve step/column lookup tables once per canvas build (not per camera frame).
    final stepRects = {for (final entry in widget.layout.steps.entries) entry.key: entry.value.rect};
    final stepModels = {for (final entry in widget.layout.steps.entries) entry.key: entry.value.step};
    final columnTopStepRects = <String, Rect>{};
    for (final col in widget.doc.columns) {
      for (final step in col.steps) {
        final placed = widget.layout.steps[step.id];
        if (placed != null) {
          columnTopStepRects[col.id] = placed.rect;
          break;
        }
      }
    }

    // Cache built step cards across camera frames so 120fps pan/zoom/glide skips rebuilding cards.
    final cardCache = <String, Widget>{};
    Widget cardFor(EduPlacedStep placed) => cardCache.putIfAbsent(
      placed.step.id,
      () => RepaintBoundary(
        child: SizedBox(
          width: placed.rect.width,
          child: _MeasureHeight(
            onHeight: (h) => widget.onCardMeasured(placed.step.id, h),
            child: widget.cardBuilder(
              context,
              placed.step,
              placed.step.id == widget.activeStepId,
            ),
          ),
        ),
      ),
    );

    Widget buildViewportStack(Size viewport, EduBoardCamera cam) {
      final vis = cam.visibleWorldRect(viewport).inflate(EduBoardMetrics.columnWidth * 0.85);
      double sx(double wx) => wx * cam.zoom + cam.x;
      double sy(double wy) => wy * cam.zoom + cam.y;

      return Stack(
        fit: StackFit.expand,
        children: [
          // 1. Authentic adaptive board surface (isolated in RepaintBoundary)
          RepaintBoundary(
            child: CustomPaint(
              painter: _BoardSurfacePainter(
                camera: cam,
                surface: widget.surface,
                systemDark: darkBoard,
              ),
            ),
          ),

          // 2. Subtle notebook margin rule on engineering grid paper
          if (widget.surface == EduBoardSurface.gridPaper)
            Positioned(
              left: sx(EduBoardMetrics.boardOriginX - 18),
              top: sy(EduBoardMetrics.boardOriginY - 24),
              width: math.max(1.0, 1.5 * cam.zoom),
              height: math.max(900, widget.layout.bounds.height + 160) * cam.zoom,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFE06D6D).withValues(alpha: darkBoard ? 0.30 : 0.36),
                  ),
                ),
              ),
            ),

          // 3. Hand-drawn column headers & dashed vertical board partition lines
          for (final col in widget.layout.columns)
            if (col.left + col.width >= vis.left && col.left <= vis.right) ...[
              Positioned(
                left: sx(col.left),
                top: sy(EduBoardMetrics.boardOriginY - 2),
                child: IgnorePointer(
                  child: Transform.scale(
                    scale: cam.zoom,
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: col.width,
                      height: EduBoardMetrics.columnHeaderHeight,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            col.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: headerTextColor,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 3),
                          SizedBox(
                            width: math.min(col.width * 0.72, math.max(96.0, col.title.length * 14.5)),
                            height: 6,
                            child: CustomPaint(
                              painter: _MarkerUnderlinePainter(
                                color: accentColor.withValues(alpha: chalk ? 0.78 : 0.62),
                                seed: col.visualIndex,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (col.visualIndex + 1 < widget.layout.columns.length)
                Positioned(
                  left: sx(col.left + col.width + EduBoardMetrics.columnGap / 2),
                  top: sy(EduBoardMetrics.boardOriginY + 12),
                  child: IgnorePointer(
                    child: Transform.scale(
                      scale: cam.zoom,
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 2,
                        height: math.max(420, col.bottom - EduBoardMetrics.boardOriginY + 16),
                        child: CustomPaint(
                          painter: _DashedVerticalRulePainter(color: dividerColor),
                        ),
                      ),
                    ),
                  ),
                ),
            ],

          // 4. Subtle hand-drawn vertical flow arrows connecting steps inside each column
          for (final list in colStepMap.values)
            for (var i = 0; i + 1 < list.length; i++)
              if (list[i].rect.overlaps(vis) || list[i + 1].rect.overlaps(vis))
                Positioned(
                  left: sx(list[i].rect.center.dx - 10),
                  top: sy(list[i].rect.bottom),
                  child: IgnorePointer(
                    child: Transform.scale(
                      scale: cam.zoom,
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 20,
                        height: math.max(8.0, list[i + 1].rect.top - list[i].rect.bottom),
                        child: CustomPaint(
                          painter: _StepFlowArrowPainter(
                            color: accentColor.withValues(alpha: chalk ? 0.55 : 0.42),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

          // 4.5 Spatial branching curved dashed arrows with label pills
          if (mergedBranchLinks.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _BranchLinksPainter(
                      camera: cam,
                      branchLinks: mergedBranchLinks,
                      stepRects: stepRects,
                      columnTopStepRects: columnTopStepRects,
                      accentColor: accentColor,
                      pillBg: chalk ? const Color(0xFF1F362E) : paperColor,
                      textColor: chalk ? const Color(0xFFE7F5EE) : scheme.onSurface,
                      labelStyle: theme.textTheme.labelSmall!,
                    ),
                  ),
                ),
              ),
            ),

          // 5. Step zones (100% hit-testable at ANY world coordinate & zoom!)
          for (final placed in widget.layout.steps.values)
            if (placed.rect.overlaps(vis) || placed.step.id == widget.activeStepId)
              Positioned(
                key: ValueKey('board-card-${placed.step.id}'),
                left: sx(placed.rect.left),
                top: sy(placed.rect.top),
                child: IgnorePointer(
                  ignoring: drawingMode,
                  child: Transform.scale(
                    scale: cam.zoom,
                    alignment: Alignment.topLeft,
                    child: cardFor(placed),
                  ),
                ),
              ),

          // 6. World-space student ink + fading laser + hover ring + lasso (isolated RepaintBoundary)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _WorldInkPainter(
                    camera: cam,
                    ink: widget.ink,
                    version: widget.inkVersion,
                    showInk: widget.showInk,
                    darkBoard: darkBoard,
                    chalk: chalk,
                    lassoPoints: _lassoPoints,
                    circledRects: [
                      for (final id in widget.circledStepIds) ?widget.layout.steps[id]?.rect,
                    ],
                    laserTrail: List.of(_laserTrail),
                    laserNowMs: DateTime.now().millisecondsSinceEpoch,
                    accentColor: accentColor,
                    activeTool: widget.tool,
                    quickStylusTool: widget.quickStylusTool,
                    inkWeight: widget.inkWeight,
                    activeTipWorld: _activeTipWorld,
                    hoverWorld: _hoverWorld,
                    hoverIsStylus: _hoverIsStylus,
                  ),
                ),
              ),
            ),
          ),

          // 7. Animated AI teacher dynamic annotations (isolated RepaintBoundary driven by cueOverlayListenable)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _TeacherCueOverlayPainter(
                    camera: cam,
                    chalk: chalk,
                    stepRects: stepRects,
                    stepModels: stepModels,
                    stepAnchors: widget.stepAnchors,
                    anchorVersion: widget.anchorVersion,
                    showTeacherCues: widget.showTeacherCues,
                    teacherCues: widget.teacherCues,
                    teacherCuesGetter: widget.teacherCuesGetter,
                    labelStyle: theme.textTheme.labelSmall!,
                    repaint: widget.cueOverlayListenable,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        if (viewport != _lastViewport && viewport.width > 0 && viewport.height > 0) {
          _lastViewport = viewport;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onViewportChanged(viewport);
          });
        }

        return ColoredBox(
          color: paperColor,
          child: MouseRegion(
            onExit: (_) {
              if (_hoverWorld != null) setState(() => _hoverWorld = null);
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerHover: _handlePointerHover,
              onPointerDown: _handlePointerDown,
              onPointerMove: _handlePointerMove,
              onPointerUp: (e) => _handlePointerUpOrCancel(e, cancelled: false),
              onPointerCancel: (e) => _handlePointerUpOrCancel(e, cancelled: true),
              onPointerSignal: _handlePointerSignal,
              child: ClipRect(
                child: EduBoardGestureLock(
                  onLockChanged: _onChildLock,
                  child: widget.cameraListenable != null
                      ? ValueListenableBuilder<EduBoardCamera>(
                          valueListenable: widget.cameraListenable!,
                          builder: (_, cam, _) => buildViewportStack(viewport, cam),
                        )
                      : buildViewportStack(viewport, widget.camera),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BoardSurfacePainter extends CustomPainter {
  _BoardSurfacePainter({
    required this.camera,
    required this.surface,
    required this.systemDark,
  });

  final EduBoardCamera camera;
  final EduBoardSurface surface;
  final bool systemDark;

  @override
  void paint(Canvas canvas, Size size) {
    final step = dotGridSpacing(camera.zoom);
    final ox = camera.x % step;
    final oy = camera.y % step;

    if (surface == EduBoardSurface.gridPaper) {
      final minorColor = systemDark ? const Color(0xFF1F2D3D) : const Color(0xFFE3ECF6);
      final majorColor = systemDark ? const Color(0xFF2A3E54) : const Color(0xFFC8D9EC);
      final minorPaint = Paint()
        ..color = minorColor
        ..strokeWidth = 0.85;
      final majorPaint = Paint()
        ..color = majorColor
        ..strokeWidth = 1.15;
      final majorStep = step * 4;
      final mox = camera.x % majorStep;
      final moy = camera.y % majorStep;

      for (var x = ox; x <= size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), minorPaint);
      }
      for (var y = oy; y <= size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), minorPaint);
      }
      for (var x = mox; x <= size.width; x += majorStep) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), majorPaint);
      }
      for (var y = moy; y <= size.height; y += majorStep) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), majorPaint);
      }
      return;
    }

    final dotColor = switch (surface) {
      EduBoardSurface.chalkboard => const Color(0xFF2E473E),
      EduBoardSurface.whiteboard => systemDark ? const Color(0xFF2B3A4C) : const Color(0xFFD5DCE5),
      EduBoardSurface.gridPaper => const Color(0xFFD5DCE5),
    };
    final paint = Paint()..color = dotColor;
    final radius = surface == EduBoardSurface.chalkboard ? 0.95 : 1.05;
    for (var x = ox; x <= size.width; x += step) {
      for (var y = oy; y <= size.height; y += step) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_BoardSurfacePainter old) =>
      old.camera.x != camera.x ||
      old.camera.y != camera.y ||
      old.camera.zoom != camera.zoom ||
      old.surface != surface ||
      old.systemDark != systemDark;
}

class _MarkerUnderlinePainter extends CustomPainter {
  _MarkerUnderlinePainter({required this.color, required this.seed});

  final Color color;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final tilt = (seed.isEven ? 1.0 : -1.0) * 1.4;
    final p1 = Path()
      ..moveTo(0, size.height * 0.55 + tilt * 0.3)
      ..quadraticBezierTo(
        size.width * 0.48,
        size.height * 0.25 - tilt * 0.5,
        size.width,
        size.height * 0.52 + tilt * 0.2,
      );
    canvas.drawPath(
      p1,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    final p2 = Path()
      ..moveTo(size.width * 0.08, size.height * 0.88)
      ..quadraticBezierTo(size.width * 0.55, size.height * 0.65, size.width * 0.86, size.height * 0.82);
    canvas.drawPath(
      p2,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_MarkerUnderlinePainter old) => old.color != color || old.seed != seed;
}

class _DashedVerticalRulePainter extends CustomPainter {
  _DashedVerticalRulePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    for (var y = 0.0; y < size.height; y += 14) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(size.height, y + 6)), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedVerticalRulePainter old) => old.color != color;
}

class _StepFlowArrowPainter extends CustomPainter {
  _StepFlowArrowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final bottom = math.max(4.0, size.height - 2.5);
    canvas.drawLine(Offset(cx, 1.5), Offset(cx, bottom), paint);
    final head = Path()
      ..moveTo(cx - 3.8, bottom - 4.2)
      ..lineTo(cx, bottom)
      ..lineTo(cx + 3.8, bottom - 4.2);
    canvas.drawPath(head, paint);
  }

  @override
  bool shouldRepaint(_StepFlowArrowPainter old) => old.color != color;
}

class _BranchLinksPainter extends CustomPainter {
  _BranchLinksPainter({
    required this.camera,
    required this.branchLinks,
    required this.stepRects,
    required this.columnTopStepRects,
    required this.accentColor,
    required this.pillBg,
    required this.textColor,
    required this.labelStyle,
  });

  final EduBoardCamera camera;
  final List<EduBoardBranchLink> branchLinks;
  final Map<String, Rect> stepRects;
  final Map<String, Rect> columnTopStepRects;
  final Color accentColor;
  final Color pillBg;
  final Color textColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (branchLinks.isEmpty) return;
    canvas.save();
    canvas.translate(camera.x, camera.y);
    canvas.scale(camera.zoom);

    final linePaint = Paint()
      ..color = accentColor.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    final headPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.88)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final link in branchLinks) {
      final fromRect = stepRects[link.fromStepId];
      final toRect = columnTopStepRects[link.toColumnId];
      if (fromRect == null || toRect == null) continue;

      final p0 = Offset(fromRect.right + 2, fromRect.center.dy);
      final p1 = Offset(toRect.left - 4, toRect.top + math.min(34.0, toRect.height * 0.35));
      final dx = math.max(36.0, (p1.dx - p0.dx).abs() * 0.45);
      final c1 = Offset(p0.dx + dx, p0.dy);
      final c2 = Offset(p1.dx - dx, p1.dy);

      final path = Path()
        ..moveTo(p0.dx, p0.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p1.dx, p1.dy);

      // Anchor dot at source step's right edge.
      canvas.drawCircle(p0, 3.2, Paint()..color = accentColor.withValues(alpha: 0.85));

      // Dashed cubic curve.
      for (final metric in path.computeMetrics()) {
        var dist = 0.0;
        const dash = 6.5;
        const gap = 4.5;
        while (dist < metric.length) {
          final end = math.min(metric.length, dist + dash);
          canvas.drawPath(metric.extractPath(dist, end), linePaint);
          dist += dash + gap;
        }
      }

      // Arrowhead aligned to arrival tangent.
      final dir = p1 - c2;
      final norm = dir / math.max(1.0, dir.distance);
      final perp = Offset(-norm.dy, norm.dx);
      final w1 = p1 - norm * 9.0 + perp * 4.8;
      final w2 = p1 - norm * 9.0 - perp * 4.8;
      canvas.drawLine(w1, p1, headPaint);
      canvas.drawLine(w2, p1, headPaint);

      // Label pill at curve midpoint (t = 0.5).
      final label = link.label?.trim();
      if (label != null && label.isNotEmpty) {
        final mid = Offset(
          0.125 * p0.dx + 0.375 * c1.dx + 0.375 * c2.dx + 0.125 * p1.dx,
          0.125 * p0.dy + 0.375 * c1.dy + 0.375 * c2.dy + 0.125 * p1.dy,
        );
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: labelStyle.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: textColor,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 132);
        const padX = 7.0;
        const padY = 3.0;
        final w = tp.width + padX * 2;
        final h = tp.height + padY * 2;
        final rrect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: mid, width: w, height: h),
          const Radius.circular(999),
        );
        canvas.drawRRect(rrect, Paint()..color = pillBg.withValues(alpha: 0.94));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = accentColor.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        tp.paint(canvas, Offset(mid.dx - tp.width / 2, mid.dy - tp.height / 2));
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_BranchLinksPainter old) =>
      old.camera.x != camera.x ||
      old.camera.y != camera.y ||
      old.camera.zoom != camera.zoom ||
      old.branchLinks.length != branchLinks.length ||
      old.stepRects.length != stepRects.length ||
      old.accentColor != accentColor ||
      old.pillBg != pillBg;
}

class _WorldInkPainter extends CustomPainter {
  _WorldInkPainter({
    required this.camera,
    required this.ink,
    required this.version,
    required this.showInk,
    required this.darkBoard,
    required this.chalk,
    required this.lassoPoints,
    required this.circledRects,
    required this.laserTrail,
    required this.laserNowMs,
    required this.accentColor,
    required this.activeTool,
    required this.quickStylusTool,
    required this.inkWeight,
    required this.activeTipWorld,
    required this.hoverWorld,
    required this.hoverIsStylus,
  });

  final EduBoardCamera camera;
  final EduInkController ink;
  final int version;
  final bool showInk;
  final bool darkBoard;
  final bool chalk;
  final List<Offset> lassoPoints;
  final List<Rect> circledRects;
  final List<_LaserSample> laserTrail;
  final int laserNowMs;
  final Color accentColor;
  final EduBoardTool activeTool;
  final EduBoardTool quickStylusTool;
  final EduInkWeight inkWeight;
  final Offset? activeTipWorld;
  final Offset? hoverWorld;
  final bool hoverIsStylus;

  Color _colorFor(EduInkKind kind) => switch (kind) {
    EduInkKind.blue => chalk
        ? const Color(0xFF7FD0FF)
        : darkBoard
        ? const Color(0xFF7CA7FF)
        : const Color(0xFF1F4EC4),
    EduInkKind.red => chalk
        ? const Color(0xFFFF9080)
        : darkBoard
        ? const Color(0xFFFF8370)
        : const Color(0xFFD9402B),
    EduInkKind.highlighter => const Color(0xFFFFDF59).withValues(alpha: darkBoard ? 0.30 : 0.44),
  };

  void _drawStroke(Canvas canvas, EduInkStroke stroke) {
    final pts = stroke.points;
    if (pts.isEmpty) return;
    final color = _colorFor(stroke.kind);

    if (stroke.kind == EduInkKind.highlighter) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..blendMode = darkBoard ? BlendMode.srcOver : BlendMode.multiply;
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, stroke.width / 2, Paint()..color = color);
        return;
      }
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length - 1; i++) {
        final mid = (pts[i] + pts[i + 1]) / 2;
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);
      canvas.drawPath(path, paint);
      return;
    }

    if (pts.length == 1) {
      canvas.drawCircle(pts.first, stroke.width * 0.48, Paint()..color = color);
      return;
    }

    void fillTapered(List<Offset> segPts, List<double> segPrs, double w) {
      final outline = buildTaperedStrokeOutline(segPts, segPrs, w);
      if (outline.length < 3) return;
      final path = Path()..moveTo(outline.first.dx, outline.first.dy);
      for (var i = 1; i < outline.length; i++) {
        final prev = outline[i - 1];
        final curr = outline[i];
        final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
        path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    fillTapered(pts, stroke.pressures, stroke.width);
    for (final wing in stroke.extras) {
      if (wing.length >= 2) {
        fillTapered(wing, List.filled(wing.length, 0.92), stroke.width * 0.92);
      }
    }
  }

  void _drawFadingLaserTrail(Canvas canvas) {
    if (laserTrail.isEmpty) return;
    double opacityAt(_LaserSample sample) {
      const life = _EduBoardCanvasState._laserLifetimeMs;
      final remaining = (1.0 - (laserNowMs - sample.atMs) / life).clamp(0.0, 1.0);
      return remaining * remaining;
    }

    for (var i = 1; i < laserTrail.length; i++) {
      final a = laserTrail[i - 1];
      final b = laserTrail[i];
      final alpha = opacityAt(b);
      if (alpha <= 0.02) continue;
      final width = (2.0 + 4.5 * alpha) / camera.zoom.clamp(0.35, 2.5);
      canvas.drawLine(
        a.world,
        b.world,
        Paint()
          ..color = const Color(0xFFFF3B30).withValues(alpha: 0.28 * alpha)
          ..strokeWidth = width * 2.4
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        a.world,
        b.world,
        Paint()
          ..color = const Color(0xFFFF453A).withValues(alpha: 0.92 * alpha)
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }
    final tip = laserTrail.last;
    final tipAlpha = opacityAt(tip);
    if (tipAlpha > 0.05) {
      final r = 5.5 / camera.zoom.clamp(0.4, 2.5);
      canvas.drawCircle(tip.world, r * 2.1, Paint()..color = const Color(0xFFFF3B30).withValues(alpha: 0.24 * tipAlpha));
      canvas.drawCircle(tip.world, r * 0.85, Paint()..color = Colors.white.withValues(alpha: 0.95 * tipAlpha));
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(camera.x, camera.y);
    canvas.scale(camera.zoom);

    // 1. Student world-space ink (highlighters underneath pen strokes)
    if (showInk) {
      for (final s in ink.strokes) {
        if (s.kind == EduInkKind.highlighter) _drawStroke(canvas, s);
      }
      if (ink.activeStroke case final active? when active.kind == EduInkKind.highlighter) {
        _drawStroke(canvas, active);
      }
      for (final s in ink.strokes) {
        if (s.kind != EduInkKind.highlighter) _drawStroke(canvas, s);
      }
      if (ink.activeStroke case final active? when active.kind != EduInkKind.highlighter) {
        _drawStroke(canvas, active);
      }
    }

    // 2. Fading glowing laser pointer comet trail
    _drawFadingLaserTrail(canvas);

    // 3. Live tactile nib / eraser / Apple Pencil hover preview ring
    final cursorWorld = activeTipWorld ?? hoverWorld;
    if (cursorWorld != null) {
      final previewTool = hoverIsStylus && activeTool == EduBoardTool.pan ? quickStylusTool : activeTool;
      if (previewTool == EduBoardTool.eraser) {
        final r = activeTipWorld != null ? ink.activeEraseRadius : 16.0 / camera.zoom.clamp(0.3, 4.0);
        canvas.drawCircle(cursorWorld, r, Paint()..color = const Color(0xFFDB4B37).withValues(alpha: 0.10));
        canvas.drawCircle(
          cursorWorld,
          r,
          Paint()
            ..color = const Color(0xFFDB4B37).withValues(alpha: 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4 / camera.zoom.clamp(0.4, 2.5),
        );
      } else if (previewTool == EduBoardTool.laser) {
        final r = 5.0 / camera.zoom.clamp(0.4, 2.5);
        canvas.drawCircle(cursorWorld, r * 1.8, Paint()..color = const Color(0xFFFF3B30).withValues(alpha: 0.25));
        canvas.drawCircle(cursorWorld, r * 0.7, Paint()..color = const Color(0xFFFF3B30));
      } else if (previewTool == EduBoardTool.bluePen ||
          previewTool == EduBoardTool.redPen ||
          previewTool == EduBoardTool.highlighter) {
        final kind = switch (previewTool) {
          EduBoardTool.redPen => EduInkKind.red,
          EduBoardTool.highlighter => EduInkKind.highlighter,
          _ => EduInkKind.blue,
        };
        final ringColor = _colorFor(kind);
        final r = (ink.activeStroke?.width ?? ((kind == EduInkKind.highlighter ? 14.0 : 4.2) * inkWeight.factor)) * 0.65;
        canvas.drawCircle(
          cursorWorld,
          math.max(3.5, r),
          Paint()
            ..color = ringColor.withValues(alpha: activeTipWorld != null ? 0.55 : 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 / camera.zoom.clamp(0.4, 2.5),
        );
      }
    }

    // 4. Settled circle-to-ask highlight ring(s)
    for (final rect in circledRects) {
      final padded = rect.inflate(10);
      canvas.drawRRect(
        RRect.fromRectAndRadius(padded, const Radius.circular(18)),
        Paint()
          ..color = accentColor.withValues(alpha: 0.11)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(padded, const Radius.circular(18)),
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
    }

    // 5. Live lasso trail
    if (lassoPoints.length >= 2) {
      final path = Path()..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      for (var i = 1; i < lassoPoints.length; i++) {
        path.lineTo(lassoPoints[i].dx, lassoPoints[i].dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = accentColor.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_WorldInkPainter old) =>
      old.camera.x != camera.x ||
      old.camera.y != camera.y ||
      old.camera.zoom != camera.zoom ||
      old.version != version ||
      old.showInk != showInk ||
      old.darkBoard != darkBoard ||
      old.chalk != chalk ||
      old.activeTipWorld != activeTipWorld ||
      old.hoverWorld != hoverWorld ||
      old.laserTrail.isNotEmpty ||
      laserTrail.isNotEmpty ||
      old.lassoPoints.length != lassoPoints.length ||
      old.circledRects.length != circledRects.length;
}

class _TeacherCueOverlayPainter extends CustomPainter {
  _TeacherCueOverlayPainter({
    required this.camera,
    required this.chalk,
    required this.stepRects,
    required this.stepModels,
    required this.stepAnchors,
    required this.anchorVersion,
    required this.showTeacherCues,
    required this.teacherCues,
    required this.teacherCuesGetter,
    required this.labelStyle,
    super.repaint,
  });

  final EduBoardCamera camera;
  final bool chalk;
  final Map<String, Rect> stepRects;
  final Map<String, EduBoardStep> stepModels;
  final Map<String, Map<EduCueTarget, Rect>> stepAnchors;
  final int anchorVersion;
  final bool showTeacherCues;
  final List<EduTeacherCueState> teacherCues;
  final List<EduTeacherCueState> Function()? teacherCuesGetter;
  final TextStyle labelStyle;

  Color _cueColor(String name) {
    final trimmed = name.trim();
    if (trimmed.startsWith('#') && trimmed.length == 7) {
      final rgb = int.tryParse(trimmed.substring(1), radix: 16);
      if (rgb != null) return Color(0xFF000000 | rgb);
    }
    return switch (trimmed) {
      'amber' || 'yellow' => chalk ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
      'blue' => chalk ? const Color(0xFF7FD0FF) : const Color(0xFF2563EB),
      'green' => chalk ? const Color(0xFF86EFAC) : const Color(0xFF1F9463),
      _ => chalk ? const Color(0xFFFF8A7A) : const Color(0xFFE03E2D),
    };
  }

  /// Draws an animated path progressively up to [progress] (`0..1`), returning
  /// the live stroke-tip position while actively drawing (`0 < progress < 1`).
  Offset? _drawPartialPath(Canvas canvas, Path full, double progress, Paint paint) {
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0.001) return null;
    if (p >= 0.999) {
      canvas.drawPath(full, paint);
      return null;
    }
    Offset? tip;
    for (final metric in full.computeMetrics()) {
      final dist = metric.length * p;
      final seg = metric.extractPath(0, dist);
      canvas.drawPath(seg, paint);
      tip = metric.getTangentForOffset(dist)?.position ?? tip;
    }
    return tip;
  }

  /// Draws a crisp moving red marker / chalk nib highlight right at the live
  /// stroke tip while a teacher circle, underline, or arrow is being traced.
  void _drawTeacherMarkerNib(Canvas canvas, Offset pos, Color color, double alpha) {
    canvas.drawCircle(pos, 11.0, Paint()..color = color.withValues(alpha: (chalk ? 0.34 : 0.24) * alpha));
    canvas.drawCircle(pos, 5.8, Paint()..color = color.withValues(alpha: 0.72 * alpha));
    canvas.drawCircle(pos, 2.8, Paint()..color = Colors.white.withValues(alpha: 0.96 * alpha));

    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(0.62);
    if (chalk) {
      final stick = RRect.fromRectAndRadius(
        const Rect.fromLTRB(-2.4, -14.5, 2.4, -1.0),
        const Radius.circular(1.3),
      );
      canvas.drawRRect(stick, Paint()..color = color.withValues(alpha: 0.92 * alpha));
      canvas.drawRRect(
        stick,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.65 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    } else {
      final nib = Path()
        ..moveTo(0, 0)
        ..lineTo(-2.3, -4.8)
        ..lineTo(2.3, -4.8)
        ..close();
      canvas.drawPath(nib, Paint()..color = color.withValues(alpha: 0.96 * alpha));
      final barrel = RRect.fromRectAndRadius(
        const Rect.fromLTRB(-2.8, -16.0, 2.8, -4.4),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(barrel, Paint()..color = const Color(0xFF27313F).withValues(alpha: 0.92 * alpha));
      canvas.drawRect(
        const Rect.fromLTRB(-2.8, -8.8, 2.8, -6.8),
        Paint()..color = color.withValues(alpha: 0.95 * alpha),
      );
    }
    canvas.restore();
  }

  void _drawTeacherNote(
    Canvas canvas,
    String note,
    Offset anchor,
    Color color,
    double alpha, {
    bool alignRight = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: note,
        style: labelStyle.copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: (chalk ? const Color(0xFF14221C) : Colors.white).withValues(alpha: alpha),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 190);
    final padX = 8.0;
    final padY = 4.0;
    final w = tp.width + padX * 2;
    final h = tp.height + padY * 2;
    final left = alignRight ? anchor.dx - w : anchor.dx;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, anchor.dy, w, h),
      const Radius.circular(9),
    );
    canvas.drawRRect(
      rect.shift(const Offset(0, 2)),
      Paint()..color = Colors.black.withValues(alpha: 0.14 * alpha),
    );
    canvas.drawRRect(rect, Paint()..color = color.withValues(alpha: 0.94 * alpha));
    tp.paint(canvas, Offset(left + padX, anchor.dy + padY));
  }

  static final _tallFormulaRe = RegExp(r'\\(?:int|sum|prod|d?frac|begin|cases|lim)|\\\\');

  Rect _formulaRectFor(Rect cardRect, EduBoardStep? step) {
    final formula = step?.formula?.trim();
    if (formula == null || formula.isEmpty) {
      return Rect.fromLTWH(cardRect.left + 16, cardRect.top + 12, cardRect.width - 32, 34);
    }
    final tall = _tallFormulaRe.hasMatch(formula);
    return Rect.fromLTWH(cardRect.left + 16, cardRect.top + 42, cardRect.width - 32, tall ? 58 : 38);
  }

  double _measureTeacherNoteWidth(String note) {
    final tp = TextPainter(
      text: TextSpan(
        text: note,
        style: labelStyle.copyWith(fontSize: 11.5, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 190);
    return tp.width + 16.0;
  }

  void _drawTeacherCue(
    Canvas canvas,
    EduTeacherCueState state,
    Map<String, ({double rightX, int row})> topBadgeCursors,
  ) {
    final cardRect = stepRects[state.resolvedStepId];
    if (cardRect == null || state.opacity <= 0.01) return;
    final stepModel = stepModels[state.resolvedStepId];
    final cue = state.cue;
    // A delayed mark may outlive its destination in the visible layout.
    // Never paint the callout on the source card alone.
    if (cue.toStepId != null && !stepRects.containsKey(cue.toStepId)) return;
    final color = _cueColor(cue.color);
    final alpha = state.opacity.clamp(0.0, 1.0);
    // A constant laser speed keeps the persistence window fixed in both time and distance.
    final progress = state.progress.clamp(0.0, 1.0);
    final t = cue.kind == EduCueKind.laser ? progress : EduBoardMotion.cueDrawCurve.transform(progress);

    final measuredLocal = stepAnchors[state.resolvedStepId]?[cue.target];
    final targetRect = switch (cue.target) {
      EduCueTarget.formula => measuredLocal != null
          ? Rect.fromLTRB(
              math.max(cardRect.left + 8, cardRect.left + measuredLocal.left - 10),
              cardRect.top + measuredLocal.top - 3,
              math.min(cardRect.right - 8, cardRect.left + measuredLocal.right + 10),
              cardRect.top + measuredLocal.bottom + 3,
            )
          : _formulaRectFor(cardRect, stepModel),
      EduCueTarget.lab => measuredLocal != null
          ? measuredLocal.shift(cardRect.topLeft)
          : Rect.fromLTWH(
              cardRect.left + 14,
              cardRect.top + 124,
              cardRect.width - 28,
              math.max(110, cardRect.height - 168),
            ),
      EduCueTarget.title => measuredLocal != null
          ? measuredLocal.shift(cardRect.topLeft)
          : Rect.fromLTWH(cardRect.left + 12, cardRect.top + 6, cardRect.width - 24, 30),
      EduCueTarget.body => measuredLocal != null
          ? measuredLocal.shift(cardRect.topLeft)
          : Rect.fromLTWH(
              cardRect.left + 14,
              cardRect.top + 86,
              cardRect.width - 28,
              math.max(36, cardRect.height - 150),
            ),
      EduCueTarget.card => cardRect.inflate(5),
    };

    void drawStackedTopNote(String note, double noteAlpha) {
      if (noteAlpha <= 0.02) return;
      final w = _measureTeacherNoteWidth(note);
      final cur = topBadgeCursors[state.resolvedStepId] ?? (rightX: cardRect.right - 6, row: 0);
      var rx = cur.rightX;
      var row = cur.row;
      final minLeft = row == 0 ? cardRect.left + 152 : cardRect.left + 8;
      if (rx - w < minLeft && rx < cardRect.right - 8) {
        row++;
        rx = cardRect.right - 6;
      }
      final y = cardRect.top - 28 - row * 26.0;
      _drawTeacherNote(canvas, note, Offset(rx, y), color, noteAlpha, alignRight: true);
      topBadgeCursors[state.resolvedStepId] = (rightX: rx - w - 6, row: row);
    }

    switch (cue.kind) {
      case EduCueKind.circle:
        final cx = targetRect.center.dx;
        final cy = targetRect.center.dy;
        final rx = targetRect.width * 0.52;
        final ry = targetRect.height * 0.58;
        final loop = Path();
        const steps = 44;
        for (var i = 0; i <= steps; i++) {
          final a = -math.pi * 0.82 + (i / steps) * (math.pi * 2.14);
          final wobble = 1.0 + 0.026 * math.sin(a * 3.0);
          final x = cx + math.cos(a) * rx * wobble;
          final y = cy + math.sin(a) * ry * wobble;
          if (i == 0) {
            loop.moveTo(x, y);
          } else {
            loop.lineTo(x, y);
          }
        }
        _drawPartialPath(
          canvas,
          loop,
          t,
          Paint()
            ..color = color.withValues(alpha: (chalk ? 0.28 : 0.18) * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        _drawPartialPath(
          canvas,
          loop,
          t,
          Paint()
            ..color = color.withValues(alpha: (chalk ? 0.34 : 0.24) * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.8
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        final tip = _drawPartialPath(
          canvas,
          loop,
          t,
          Paint()
            ..color = color.withValues(alpha: 0.96 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        if (tip != null) {
          _drawTeacherMarkerNib(canvas, tip, color, alpha);
        }
        if (cue.note case final note? when t > 0.45) {
          final noteAlpha = ((t - 0.45) / 0.35).clamp(0.0, 1.0) * alpha;
          drawStackedTopNote(note, noteAlpha);
        }

      case EduCueKind.underline:
        final y = targetRect.bottom + 3;
        final wave1 = Path()
          ..moveTo(targetRect.left + 8, y)
          ..quadraticBezierTo(targetRect.center.dx - 30, y - 2.6, targetRect.center.dx, y + 0.5)
          ..quadraticBezierTo(targetRect.center.dx + 40, y + 2.6, targetRect.right - 8, y - 0.8);
        final wave2 = Path()
          ..moveTo(targetRect.left + 18, y + 4.0)
          ..quadraticBezierTo(targetRect.center.dx, y + 2.0, targetRect.right - 20, y + 3.4);
        final t1 = (t / 0.74).clamp(0.0, 1.0);
        final t2 = ((t - 0.62) / 0.38).clamp(0.0, 1.0);
        _drawPartialPath(
          canvas,
          wave1,
          t1,
          Paint()
            ..color = color.withValues(alpha: (chalk ? 0.24 : 0.16) * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.4
            ..strokeCap = StrokeCap.round,
        );
        final tip1 = _drawPartialPath(
          canvas,
          wave1,
          t1,
          Paint()
            ..color = color.withValues(alpha: 0.95 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0
            ..strokeCap = StrokeCap.round,
        );
        final tip2 = _drawPartialPath(
          canvas,
          wave2,
          t2,
          Paint()
            ..color = color.withValues(alpha: 0.56 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.7
            ..strokeCap = StrokeCap.round,
        );
        if (tip1 != null) {
          _drawTeacherMarkerNib(canvas, tip1, color, alpha);
        } else if (tip2 != null) {
          _drawTeacherMarkerNib(canvas, tip2, color, alpha);
        }
        if (cue.note case final note? when t > 0.45) {
          final noteAlpha = ((t - 0.45) / 0.35).clamp(0.0, 1.0) * alpha;
          drawStackedTopNote(note, noteAlpha);
        }

      case EduCueKind.arrow:
        final tip = Offset(math.min(cardRect.right - 6, targetRect.right + 4), targetRect.center.dy);
        final tail = Offset(cardRect.right + 14, targetRect.top - 2);
        final ctrl = Offset(cardRect.right + 20, targetRect.center.dy - 10);
        final shaft = Path()
          ..moveTo(tail.dx, tail.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, tip.dx, tip.dy);
        final shaftT = (t / 0.78).clamp(0.0, 1.0);
        _drawPartialPath(
          canvas,
          shaft,
          shaftT,
          Paint()
            ..color = color.withValues(alpha: (chalk ? 0.26 : 0.17) * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        final paint = Paint()
          ..color = color.withValues(alpha: 0.95 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.1
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final shaftTip = _drawPartialPath(canvas, shaft, shaftT, paint);
        if (t > 0.70) {
          final headT = ((t - 0.70) / 0.30).clamp(0.0, 1.0);
          final dir = tip - ctrl;
          final norm = dir / math.max(1.0, dir.distance);
          final perp = Offset(-norm.dy, norm.dx);
          final w1 = tip - norm * (12.5 * headT) + perp * (6.8 * headT);
          final w2 = tip - norm * (12.5 * headT) - perp * (6.8 * headT);
          canvas.drawLine(w1, tip, paint);
          canvas.drawLine(w2, tip, paint);
        }
        if (shaftTip != null) {
          _drawTeacherMarkerNib(canvas, shaftTip, color, alpha);
        } else if (t > 0.01 && t < 0.99) {
          _drawTeacherMarkerNib(canvas, tip, color, alpha);
        }
        if (cue.note case final note? when t > 0.30) {
          final noteAlpha = ((t - 0.30) / 0.32).clamp(0.0, 1.0) * alpha;
          _drawTeacherNote(
            canvas,
            note,
            Offset(cardRect.right + 18, tail.dy - 26),
            color,
            noteAlpha,
            alignRight: true,
          );
        }

      case EduCueKind.laser:
        if (cue.note case final note? when alpha > 0.2) {
          drawStackedTopNote(note, alpha);
        }
        if (t == 1.0) break;

        final persistence = EduBoardMotion.cueLaserAfterglow.inMilliseconds / EduBoardMotion.cueLaser.inMilliseconds;
        // Smoothly extinguish the beam over the last half-window, leaving the note on its own timer.
        final remaining = ((1.0 - t) / (persistence / 2)).clamp(0.0, 1.0);
        final beamAlpha = alpha * remaining * remaining * (3 - 2 * remaining);
        final spanX = math.max(24.0, targetRect.width - 16);
        final startX = targetRect.left + 8;
        final waveAmp = math.min(6.5, targetRect.height * 0.22);
        Offset laserPoint(double u) {
          final x = startX + spanX * u;
          final y = targetRect.center.dy + math.sin(u * math.pi * 2.2) * waveAmp;
          return Offset(x, y);
        }

        const segs = 12;
        final tailStart = t - persistence;
        for (var i = 0; i < segs; i++) {
          final frac = (i + 1) / segs;
          final u1 = tailStart + persistence * frac;
          if (u1 <= 0) continue;
          final p0 = laserPoint(math.max(0.0, tailStart + persistence * (i / segs)));
          final p1 = laserPoint(u1);
          final intensity = frac * frac * beamAlpha;
          canvas.drawLine(
            p0,
            p1,
            Paint()
              ..color = const Color(0xFFFF2D20).withValues(alpha: (chalk ? 0.30 : 0.22) * intensity)
              ..strokeWidth = 4.0 + 7.5 * frac
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawLine(
            p0,
            p1,
            Paint()
              ..color = const Color(0xFFFF453A).withValues(alpha: 0.92 * intensity)
              ..strokeWidth = 1.4 + 2.4 * frac
              ..strokeCap = StrokeCap.round,
          );
        }
        final head = laserPoint(t);
        canvas.drawCircle(
          head,
          18.0,
          Paint()..color = const Color(0xFFFF2D20).withValues(alpha: (chalk ? 0.26 : 0.18) * beamAlpha),
        );
        canvas.drawCircle(
          head,
          10.5,
          Paint()..color = const Color(0xFFFF3B30).withValues(alpha: 0.48 * beamAlpha),
        );
        canvas.drawCircle(
          head,
          5.8,
          Paint()..color = const Color(0xFFFF453A).withValues(alpha: 0.95 * beamAlpha),
        );
        canvas.drawCircle(
          head,
          3.0,
          Paint()..color = Colors.white.withValues(alpha: beamAlpha),
        );

      case EduCueKind.spotlight:
        final spotRect = RRect.fromRectAndRadius(targetRect.inflate(6), const Radius.circular(10));
        final spotColor = cue.color == 'red' ? const Color(0xFFF59E0B) : color;
        canvas.drawRRect(
          spotRect,
          Paint()
            ..color = spotColor.withValues(alpha: (chalk ? 0.24 : 0.22) * t * alpha)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          spotRect,
          Paint()
            ..color = spotColor.withValues(alpha: 0.65 * t * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
        if (cue.note case final note? when t > 0.35) {
          drawStackedTopNote(note, ((t - 0.35) / 0.4).clamp(0.0, 1.0) * alpha);
        }

      case EduCueKind.cross:
        final slash1 = Path()
          ..moveTo(targetRect.left + 4, targetRect.bottom - 4)
          ..quadraticBezierTo(
            targetRect.center.dx - 6,
            targetRect.center.dy - 3,
            targetRect.right - 4,
            targetRect.top + 4,
          );
        final slash2 = Path()
          ..moveTo(targetRect.left + 8, targetRect.top + 5)
          ..quadraticBezierTo(
            targetRect.center.dx + 4,
            targetRect.center.dy + 2,
            targetRect.right - 8,
            targetRect.bottom - 5,
          );
        final crossPaint = Paint()
          ..color = color.withValues(alpha: 0.92 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round;
        final p1 = (t / 0.55).clamp(0.0, 1.0);
        for (final m in slash1.computeMetrics()) {
          canvas.drawPath(m.extractPath(0, m.length * p1), crossPaint);
        }
        if (t > 0.45) {
          final p2 = ((t - 0.45) / 0.55).clamp(0.0, 1.0);
          for (final m in slash2.computeMetrics()) {
            canvas.drawPath(m.extractPath(0, m.length * p2), crossPaint..strokeWidth = 2.3);
          }
        }
        if (cue.note case final note? when t > 0.5) {
          drawStackedTopNote(note, ((t - 0.5) / 0.35).clamp(0.0, 1.0) * alpha);
        }

      case EduCueKind.link:
        Rect? destRect;
        final destId = cue.toStepId ?? state.resolvedStepId;
        final destCard = stepRects[destId];
        if (destCard != null) {
          final destAnchor = stepAnchors[destId]?[cue.toTarget];
          destRect = switch (cue.toTarget) {
            EduCueTarget.formula => destAnchor != null
                ? destAnchor.shift(destCard.topLeft)
                : _formulaRectFor(destCard, stepModels[destId]),
            EduCueTarget.lab => destAnchor != null
                ? destAnchor.shift(destCard.topLeft)
                : Rect.fromLTWH(
                    destCard.left + 14,
                    destCard.top + 124,
                    destCard.width - 28,
                    math.max(96, destCard.height - 160),
                  ),
            EduCueTarget.title => destAnchor != null
                ? destAnchor.shift(destCard.topLeft)
                : Rect.fromLTWH(destCard.left + 12, destCard.top + 6, destCard.width - 24, 30),
            EduCueTarget.body => destAnchor != null
                ? destAnchor.shift(destCard.topLeft)
                : Rect.fromLTWH(
                    destCard.left + 14,
                    destCard.top + 86,
                    destCard.width - 28,
                    math.max(36, destCard.height - 150),
                  ),
            EduCueTarget.card => destCard.inflate(4),
          };
        }
        if (destRect != null) {
          final startPt = Offset(targetRect.right, targetRect.center.dy);
          final endPt = destId == state.resolvedStepId
              ? Offset(destRect.center.dx, destRect.top)
              : Offset(destRect.left, destRect.center.dy);
          final mid = Offset(
            (startPt.dx + endPt.dx) * 0.5 + (destId == state.resolvedStepId ? 36 : 0),
            math.min(startPt.dy, endPt.dy) - 24,
          );
          final curve = Path()
            ..moveTo(startPt.dx, startPt.dy)
            ..quadraticBezierTo(mid.dx, mid.dy, endPt.dx, endPt.dy);
          final linkPaint = Paint()
            ..color = color.withValues(alpha: 0.86 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round;
          for (final metric in curve.computeMetrics()) {
            final maxLen = metric.length * t;
            const dash = 7.0;
            const gap = 5.0;
            for (var d = 0.0; d < maxLen; d += dash + gap) {
              canvas.drawPath(metric.extractPath(d, math.min(d + dash, maxLen)), linkPaint);
            }
            if (t > 0.85) {
              final tangent = metric.getTangentForOffset(maxLen);
              if (tangent != null) {
                final angle = math.atan2(tangent.vector.dy, tangent.vector.dx);
                const headLen = 9.0;
                final p = tangent.position;
                final head = Path()
                  ..moveTo(p.dx - headLen * math.cos(angle - 0.5), p.dy - headLen * math.sin(angle - 0.5))
                  ..lineTo(p.dx, p.dy)
                  ..lineTo(p.dx - headLen * math.cos(angle + 0.5), p.dy - headLen * math.sin(angle + 0.5));
                canvas.drawPath(head, linkPaint);
              }
            }
          }
        }
        if (cue.note case final note? when t > 0.45) {
          drawStackedTopNote(note, ((t - 0.45) / 0.35).clamp(0.0, 1.0) * alpha);
        }

      case EduCueKind.focus || EduCueKind.clear:
        break;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!showTeacherCues) return;
    final cues = teacherCuesGetter?.call() ?? teacherCues;
    if (cues.isEmpty) return;

    canvas.save();
    canvas.translate(camera.x, camera.y);
    canvas.scale(camera.zoom);

    final topBadgeCursors = <String, ({double rightX, int row})>{};
    for (final cueState in cues) {
      _drawTeacherCue(canvas, cueState, topBadgeCursors);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_TeacherCueOverlayPainter old) =>
      old.camera.x != camera.x ||
      old.camera.y != camera.y ||
      old.camera.zoom != camera.zoom ||
      old.chalk != chalk ||
      old.showTeacherCues != showTeacherCues ||
      old.anchorVersion != anchorVersion ||
      old.teacherCues != teacherCues ||
      old.teacherCuesGetter != teacherCuesGetter ||
      old.stepRects.length != stepRects.length;
}

class _MeasureHeight extends StatefulWidget {
  const _MeasureHeight({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_MeasureHeight> createState() => _MeasureHeightState();
}

class _MeasureHeightState extends State<_MeasureHeight> {
  double? _last;

  void _report() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height.ceilToDouble();
    if (h > 0 && (_last == null || (h - _last!).abs() >= 2)) {
      _last = h;
      widget.onHeight(h);
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _report());
        return false;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}
