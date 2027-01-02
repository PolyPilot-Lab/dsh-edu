// 2D infinite whiteboard viewport:
// - Infinite-plane hit-testable multi-column cards (viewport-space projection + local scale)
// - 3 authentic board surfaces (warm dry-erase whiteboard, engineering grid paper, green chalkboard)
// - Variable-width calligraphy pen/chalk, multiply chisel highlighter, straight-line & tapered arrows
// - Apple Pencil / Stylus quick-ink, hover preview cursor, inverted-stylus eraser, palm rejection
// - Glowing fading laser pointer (EduBoardTool.laser)
// - Animated AI teacher dynamic annotations (hand-drawn red circle, wavy underline, curved callout arrow, laser sweep)
// - Circle-to-ask lasso ring overlay

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ClipOp;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_gestures.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_lasso.dart';
import '../../board/edu_board_layout.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart' show EduBoardBranchLink;
import '../../board/edu_board_visual_frame.dart';
import '../../feel/feel.dart';
import '../common/stylus_slider.dart';
import '../theme/typography.dart';
import 'edu_board_card.dart' show EduBoardCardAnchors;
import '../edu/edu_studio_tokens.dart';
import 'edu_board_ink_renderer.dart';
import 'edu_board_interaction.dart';
import 'edu_board_motion.dart';
import 'edu_stylus_hardware.dart';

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
    this.onInteractionContact,
    this.onLiveEdit,
    this.onVisualUsable,
    this.branchLinks = const [],
    this.cueOverlayListenable,
    this.teacherCuesGetter,
    this.cameraListenable,
    this.onLassoRegionHit,
    this.onLassoCompleted,
    this.activeLassoPolygon = const [],
    this.activeLassoHighlightRect,
    this.isStepVisibleForLasso,
    this.unlockedPredictStepIds = const {},
    this.onEditShortcut,
    this.onCameraSettle,
    this.onPointerInteractionStart,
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
  final EduBoardContactCallback? onInteractionContact;
  final ValueChanged<String>? onLiveEdit;
  final EduVisualUsabilityCallback? onVisualUsable;

  /// Spatial side-branch connectors drawn as curved dashed arrows with label pills.
  final List<EduBoardBranchLink> branchLinks;

  /// Optional decoupled repaint listenable for teacher cue overlays (`EduBoardCueOverlayNotifier`).
  final Listenable? cueOverlayListenable;

  /// Optional getter returning live teacher cue states whenever [cueOverlayListenable] ticks.
  final List<EduTeacherCueState> Function()? teacherCuesGetter;

  /// Optional live camera listenable (`EduBoardCameraNotifier`) for 120fps pan/zoom/glide isolation.
  final ValueListenable<EduBoardCamera>? cameraListenable;

  /// Optional sub-region hit reported alongside legacy [onLassoHits] for circle-to-ask lasso.
  final ValueChanged<EduLassoRegionHit?>? onLassoRegionHit;

  /// Optional full lasso completion callback carrying world-space polygon,
  /// gesture kind, hit step IDs, and hit student ink strokes.
  final ValueChanged<EduLassoSelection>? onLassoCompleted;

  /// Persistent world-space lasso polygon kept highlighted on the canvas
  /// (e.g. when selecting blank-canvas handwriting without hitting a card).
  final List<Offset> activeLassoPolygon;

  /// Optional world-space bounding rect highlighted for non-loop blank-canvas
  /// handwriting selections (line/tap).
  final Rect? activeLassoHighlightRect;

  /// Optional visibility predicate excluding 0-progress voice-gated cards from
  /// lasso hit-testing and morph targets.
  final bool Function(String stepId)? isStepVisibleForLasso;

  /// Read at the end of each gesture, including after a prediction reset.
  final Set<String> unlockedPredictStepIds;

  /// Optional tablet gesture shortcut callback (2-finger undo, 3-finger redo, stylus double-tap eraser).
  final ValueChanged<EduBoardEditShortcut>? onEditShortcut;

  /// Optional smooth spring settle callback when an overscaled pinch zoom releases.
  final ValueChanged<EduBoardCamera>? onCameraSettle;

  /// Optional callback fired immediately on pointer down so active camera glides stop cleanly.
  final VoidCallback? onPointerInteractionStart;

  @override
  State<EduBoardCanvas> createState() => _EduBoardCanvasState();
}

class _LaserSample {
  const _LaserSample(this.world, this.atMs);
  final Offset world;
  final int atMs;
}

class _EduBoardCanvasState extends State<EduBoardCanvas> with TickerProviderStateMixin implements GestureArenaMember {
  final Map<int, Offset> _pointers = {};
  final EduBoardGestureTracker _gestureTracker = EduBoardGestureTracker();
  int? _activeStylusPointer;
  int? _controlPointer;
  final _boardGesture = EagerGestureRecognizer();
  ({PointerDownEvent down, GestureArenaEntry entry, List<PointerMoveEvent> moves})? _pendingPen;
  PointerEvent? _pendingPenUp;
  Timer? _tapTimer;
  ({VoidCallback replay, List<PointerMoveEvent> moves})? _deferredInk;
  final List<_LaserSample> _laserTrail = [];
  final List<EduErasedStrokeGhost> _erasedGhosts = [];
  final ValueNotifier<int> _inkFxTick = ValueNotifier<int>(0);
  int _lastEraseHapticMs = 0;

  late final AnimationController _fxTicker = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..addListener(_onFxTick);

  late final AnimationController _lassoMorphController = AnimationController(
    vsync: this,
    duration: EduBoardMotion.lassoMorph,
  )..addListener(_onLassoMorphTick);

  List<Offset> _lassoMorphFrom = const [];
  List<Offset> _lassoMorphTarget = const [];
  Rect? _lassoMorphRect;
  String? _lassoMorphStepId;

  bool get _childLocked => _contacts.isNotEmpty;
  int? _routedPointer;
  final _contacts = <EduBoardInteractionContact, int>{};
  final _edits = <EduBoardInteractionContact>{};
  bool _panning = false;
  bool _drawing = false;
  bool _lasering = false;
  bool _lassoing = false;
  Offset? _panStartLocal;
  EduBoardCamera? _panStartCam;
  Offset? _pinchStartFocal;
  Offset? _pinchLastFocal;
  double? _pinchStartDist;
  EduBoardCamera? _pinchStartCam;
  bool _pinchMovedNotified = false;
  Offset? _activeTipWorld;
  Offset? _hoverWorld;
  bool _hoverIsStylus = false;
  bool _hoverIsInvertedStylus = false;
  int _lastHoverStylusButtons = 0;
  ({int button, int ms})? _lastHoverBarrelTap;
  Timer? _barrelPairWindow;
  ({EduStylusHardwareAction button, bool hover})? _lastBarrelEvent;
  StreamSubscription<EduStylusHardwareAction>? _stylusHardwareSub;
  bool _isCurrentRoute = true;
  List<Offset> _lassoPoints = const [];
  Size _lastViewport = Size.zero;

  static const _laserLifetimeMs = 1100;
  static const _barrelDoubleTapWindowMs = 450;

  int get _nowMs => clock.now().millisecondsSinceEpoch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (_isCurrentRoute != isCurrent || _stylusHardwareSub == null) {
      _isCurrentRoute = isCurrent;
      _syncStylusHardwareSubscription();
    }
  }

  void _syncStylusHardwareSubscription() {
    if (!_isCurrentRoute || widget.onEditShortcut == null) {
      unawaited(_stylusHardwareSub?.cancel());
      _stylusHardwareSub = null;
      _lastHoverStylusButtons = 0;
      _lastHoverBarrelTap = null;
      _barrelPairWindow?.cancel();
      _barrelPairWindow = null;
      _lastBarrelEvent = null;
      return;
    }
    _stylusHardwareSub ??= EduStylusHardware.events.listen(
      _handleStylusHardwareAction,
      onError: (_, _) {},
    );
  }

  void _handleStylusHardwareAction(EduStylusHardwareAction action, {bool hover = false}) {
    if (!mounted || !_isCurrentRoute) return;
    final cb = widget.onEditShortcut;
    if (cb == null) return;
    if (action != EduStylusHardwareAction.toggleEraser) {
      // Pair one hover barrel release with its Android key release, never two same-source events.
      _barrelPairWindow?.cancel();
      _barrelPairWindow = null;
      if (_lastBarrelEvent == (button: action, hover: !hover)) {
        _lastBarrelEvent = null;
        return;
      }
      _lastBarrelEvent = (button: action, hover: hover);
      _barrelPairWindow = Timer(const Duration(milliseconds: 150), () => _lastBarrelEvent = null);
    }
    // Cancel any pending single-tap preview so a hardware double-tap never leaves a stray dot.
    if (_deferredInk != null || _tapTimer != null) {
      _deferredInk = null;
      _tapTimer?.cancel();
      _tapTimer = null;
      _gestureTracker.clearPendingStylusTap();
      if (widget.ink.cancel()) widget.onInkChanged();
    }
    cb(EduBoardEditShortcut.toggleEraser);
  }

  @override
  void didUpdateWidget(covariant EduBoardCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onEditShortcut == null) != (widget.onEditShortcut == null)) {
      _syncStylusHardwareSubscription();
    }
    if (oldWidget.doc.id != widget.doc.id || oldWidget.ink != widget.ink) {
      _resetInput(oldWidget.ink);
    }
    if (widget.circledStepIds.isEmpty && _lassoMorphTarget.isNotEmpty) {
      _clearLassoMorph();
    }
  }

  void _resetInput(EduInkController ink) {
    _cancelContacts();
    _cancelPendingPen();
    if (_tapTimer != null || _drawing) ink.cancel();
    _deferredInk = null;
    _activeStylusPointer = null;
    _controlPointer = null;
    _routedPointer = null;
    _activeTipWorld = null;
    _lastHoverStylusButtons = 0;
    _lastHoverBarrelTap = null;
    _barrelPairWindow?.cancel();
    _barrelPairWindow = null;
    _lastBarrelEvent = null;
    _drawing = false;
    _pointers.clear();
    _gestureTracker.reset();
  }

  @override
  void dispose() {
    unawaited(_stylusHardwareSub?.cancel());
    _stylusHardwareSub = null;
    _resetInput(widget.ink);
    _boardGesture.dispose();
    _fxTicker.dispose();
    _lassoMorphController.dispose();
    _inkFxTick.dispose();
    super.dispose();
  }

  void _bumpInkFx() {
    if (mounted) _inkFxTick.value++;
  }

  void _onLassoMorphTick() {
    _bumpInkFx();
  }

  void _onFxTick() {
    final now = _nowMs;
    if (_laserTrail.isNotEmpty) {
      _laserTrail.removeWhere((s) => now - s.atMs > _laserLifetimeMs);
    }
    if (_erasedGhosts.isNotEmpty) {
      EduErasedStrokeGhost.pruneExpired(
        _erasedGhosts,
        now,
        reducedMotion: mounted && EduBoardMotion.reduced(context),
      );
    }
    if (_laserTrail.isEmpty && _erasedGhosts.isEmpty && !_lasering) {
      if (_fxTicker.isAnimating) _fxTicker.stop();
    }
    _bumpInkFx();
  }

  void _ensureFxTicker() {
    if (!_fxTicker.isAnimating) _fxTicker.repeat();
  }

  void _spawnErasedGhosts(List<EduInkStroke> erased) {
    if (erased.isEmpty) return;
    final now = _nowMs;
    if (now - _lastEraseHapticMs >= 80) {
      _lastEraseHapticMs = now;
      Feel.tick();
    }
    if (EduBoardMotion.reduced(context)) return;
    for (final stroke in erased) {
      _erasedGhosts.add(EduErasedStrokeGhost(stroke: stroke, startedAtMs: now));
    }
    _ensureFxTicker();
    _bumpInkFx();
  }

  void _startLassoMorph(List<Offset> rawPoints, EduLassoRegionHit hit) {
    final target =
        resolveCueTargetWorldRect(hit.stepId, hit.target, widget.layout, widget.stepAnchors) ?? hit.worldRect;
    _lassoMorphFrom = List<Offset>.of(rawPoints);
    _lassoMorphTarget = superellipseLoop(target, pad: 8.0);
    _lassoMorphRect = target;
    _lassoMorphStepId = hit.stepId;

    final duration = EduBoardMotion.of(context, EduBoardMotion.lassoMorph);
    if (duration == Duration.zero) {
      _lassoMorphController.stop();
      _lassoMorphController.value = 1.0;
    } else {
      _lassoMorphController
        ..stop()
        ..duration = duration
        ..value = 0.0
        ..forward();
    }
    _bumpInkFx();
  }

  void _clearLassoMorph() {
    _lassoMorphController.stop();
    _lassoMorphFrom = const [];
    _lassoMorphTarget = const [];
    _lassoMorphRect = null;
    _lassoMorphStepId = null;
    _bumpInkFx();
  }

  ({List<Offset> points, Rect rect, double fillOpacity, String stepId})? _currentLassoMorphState() {
    if (_lassoMorphTarget.isEmpty || _lassoMorphRect == null || _lassoMorphStepId == null) {
      return null;
    }
    if (!widget.circledStepIds.contains(_lassoMorphStepId) && !_lassoMorphController.isAnimating) {
      return null;
    }
    final rawT = _lassoMorphController.value.clamp(0.0, 1.0);
    final curvedT = rawT >= 0.999 ? 1.0 : EduBoardMotion.lassoMorphCurve.transform(rawT);
    final pts = rawT >= 0.999
        ? _lassoMorphTarget
        : morphLoopPoints(_lassoMorphFrom, _lassoMorphTarget, curvedT);
    // Soft tinted fill fades in monotonically over the first ~220ms of the 320ms morph.
    final fillOpacity = (rawT / (220.0 / 320.0)).clamp(0.0, 1.0);
    return (
      points: pts,
      rect: _lassoMorphRect!,
      fillOpacity: fillOpacity,
      stepId: _lassoMorphStepId!,
    );
  }

  EduBoardCamera get _liveCamera => widget.cameraListenable?.value ?? widget.camera;

  void _pushLaser(Offset world) {
    final now = _nowMs;
    if (_laserTrail.isEmpty || (world - _laserTrail.last.world).distance >= 1.5 / _liveCamera.zoom) {
      _laserTrail.add(_LaserSample(world, now));
      if (_laserTrail.length > 90) _laserTrail.removeAt(0);
    }
    _ensureFxTicker();
    _activeTipWorld = world;
    _bumpInkFx();
  }

  bool get _isInkTool =>
      widget.tool == EduBoardTool.bluePen ||
      widget.tool == EduBoardTool.redPen ||
      widget.tool == EduBoardTool.highlighter ||
      widget.tool == EduBoardTool.eraser;

  double? _stylusPressure(PointerEvent e) {
    final stylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (stylus && e.pressureMax > e.pressureMin) {
      return ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(0.0, 1.0);
    }
    return null;
  }

  bool _claimControl(int pointer) {
    if (_activeStylusPointer != null) return false;
    _controlPointer = pointer;
    return true;
  }

  // Descendant taps enter the arena first. Keep the samples until a control
  // wins a tap or a drag crosses the board's slop, before a child can pan.
  @override
  void acceptGesture(int pointer) {
    final pen = _pendingPen;
    if (pen == null || pen.down.pointer != pointer) return;
    final up = _pendingPenUp;
    _pendingPen = null;
    _pendingPenUp = null;
    _startBoardAction(pen.down, isStylus: true);
    for (final move in pen.moves) {
      _handlePointerMove(move);
    }
    if (up != null) _handlePointerUpOrCancel(up, cancelled: false);
  }

  @override
  void rejectGesture(int pointer) {
    if (_pendingPen?.down.pointer != pointer) return;
    _pendingPen = null;
    if (_pendingPenUp == null) {
      _controlPointer = pointer;
    } else {
      _activeStylusPointer = null;
      _pendingPenUp = null;
    }
    widget.ink.commitPendingTap();
    _gestureTracker.reset();
  }

  void _cancelPendingPen() {
    final pen = _pendingPen;
    _pendingPen = null;
    _pendingPenUp = null;
    pen?.entry.resolve(GestureDisposition.rejected);
  }

  bool _acceptsContact(PointerDownEvent event) =>
      _activeStylusPointer == null &&
      (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus ||
          event.buttons == 0 || event.buttons & kPrimaryButton != 0);

  // Gesture recognizers report the edit after the raw event has traversed
  // the canvas. Ink commits in its own listener and supplies its pointer.
  void _onChildEdit(String stepId, String componentId, int? pointerId) {
    final pointer = pointerId ?? _routedPointer;
    if (pointer == null) {
      // Keyboard and picker edits arrive after the original gesture has ended.
      if (componentId == EduBoardVisualTarget.embeddedUi.name) widget.onLiveEdit?.call(stepId);
      return;
    }
    final contact = EduBoardInteractionContact(stepId: stepId, componentId: componentId, pointerId: pointer);
    if (_contacts.containsKey(contact)) _edits.add(contact);
  }

  void _onContact(EduBoardInteractionContact contact, EduBoardContactPhase phase) {
    if (phase == EduBoardContactPhase.down) {
      _contacts.update(contact, (count) => count + 1, ifAbsent: () => 1);
      widget.onInteractionContact?.call(contact, phase);
    } else if (phase == EduBoardContactPhase.up) {
      // Flutter resolves tap/drag callbacks after routing the raw pointer up.
      // Keep the inhibitor until the winning control can report its edit.
      scheduleMicrotask(() => _releaseContact(contact, cancelled: false));
    } else {
      _releaseContact(contact, cancelled: true);
    }
  }

  void _releaseContact(EduBoardInteractionContact contact, {required bool cancelled}) {
    final count = _contacts[contact];
    if (count == null) return;
    final edited = count == 1 && _edits.remove(contact);
    if (count == 1) {
      _contacts.remove(contact);
    } else {
      _contacts[contact] = count - 1;
    }
    widget.onInteractionContact?.call(
      contact,
      cancelled ? EduBoardContactPhase.cancel : edited ? EduBoardContactPhase.edited : EduBoardContactPhase.up,
    );
  }

  void _cancelContacts({int? exceptPointer}) {
    for (final entry in _contacts.entries.toList()) {
      if (entry.key.pointerId == exceptPointer) continue;
      for (var i = 0; i < entry.value; i++) {
        _releaseContact(entry.key, cancelled: true);
      }
    }
  }

  void _onChildLock(bool locked) {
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
    final isInverted = e.kind == PointerDeviceKind.invertedStylus;
    final isStylus = e.kind == PointerDeviceKind.stylus || isInverted;
    const barrelMask = kPrimaryStylusButton | kSecondaryStylusButton;
    if (e.kind == PointerDeviceKind.stylus && widget.onEditShortcut != null) {
      final pressed = e.buttons & barrelMask;
      final released = _lastHoverStylusButtons & ~pressed;
      _lastHoverStylusButtons = pressed;
      if (released == kPrimaryStylusButton || released == kSecondaryStylusButton) {
        final nowMs = e.timeStamp.inMilliseconds;
        final prev = _lastHoverBarrelTap;
        if (prev != null &&
            prev.button == released &&
            nowMs >= prev.ms &&
            nowMs - prev.ms <= _barrelDoubleTapWindowMs) {
          _lastHoverBarrelTap = null;
          _handleStylusHardwareAction(
            released == kPrimaryStylusButton
                ? EduStylusHardwareAction.primaryBarrel
                : EduStylusHardwareAction.secondaryBarrel,
            hover: true,
          );
        } else {
          _lastHoverBarrelTap = (button: released, ms: nowMs);
        }
      }
    } else {
      _lastHoverStylusButtons = 0;
    }
    if (!isStylus && !_isInkTool && widget.tool != EduBoardTool.laser) {
      if (_hoverWorld != null || _hoverIsInvertedStylus) {
        setState(() {
          _hoverWorld = null;
          _hoverIsInvertedStylus = false;
        });
      }
      return;
    }
    setState(() {
      _hoverWorld = _liveCamera.screenToWorld(e.localPosition);
      _hoverIsStylus = isStylus;
      _hoverIsInvertedStylus = isInverted;
    });
  }

  void _cancelTouchInk() {
    if (!_drawing) return;
    _drawing = false;
    _activeTipWorld = null;
    if (widget.ink.cancel()) widget.onInkChanged();
  }

  void _endInk() {
    if (widget.ink.end()) {
      widget.onInkChanged();
      widget.onInkCommitted();
    }
  }

  // Recognizers run synchronously after the raw listener. A later keyboard
  // edit is independent even if a finger is still touching the canvas.
  void _routePointer(int pointer) {
    if (_routedPointer == null) scheduleMicrotask(() => _routedPointer = null);
    _routedPointer = pointer;
  }

  void _handlePointerDown(PointerDownEvent e) {
    _routePointer(e.pointer);
    final isStylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    // Android can report just the barrel button bits on pen contact.
    if (!isStylus && e.buttons != 0 && (e.buttons & kPrimaryButton) == 0) return;
    if (_activeStylusPointer != null) {
      // Ignoring a palm here alone would still let a child slider act on it.
      _boardGesture.addPointer(e);
      return;
    }
    widget.onPointerInteractionStart?.call();
    // Child listeners run first on down. A slider owns the entire drag,
    // including moves outside its bounds, and never counts as a pen tap.
    if (_controlPointer == e.pointer) {
      widget.ink.commitPendingTap();
      _gestureTracker.reset();
    } else {
      _gestureTracker.down(e.pointer, e.localPosition, kind: e.kind, timeMs: e.timeStamp.inMilliseconds);
    }
    if (widget.ink.hasPendingTap && e.kind != PointerDeviceKind.touch) {
      if (e.kind == PointerDeviceKind.stylus && _gestureTracker.hasPendingStylusTap) {
        // The second down may be in time even if its up falls outside the window.
        _tapTimer?.cancel();
      } else {
        widget.ink.commitPendingTap();
      }
    }

    // Preempt a resting palm, including any tentative touch stroke or pinch.
    if (isStylus) {
      _cancelContacts(exceptPointer: e.pointer);
      _pointers.clear();
      _cancelTouchInk();
      _panning = false;
      _panStartLocal = null;
      _panStartCam = null;
      _pinchStartFocal = null;
      _pinchLastFocal = null;
      _pinchStartDist = null;
      _pinchStartCam = null;
      _pinchMovedNotified = false;
      _activeStylusPointer = e.pointer;
      _lastHoverStylusButtons = 0;
      _lastHoverBarrelTap = null;
      if (_hoverWorld != null || _hoverIsInvertedStylus) {
        setState(() {
          _hoverWorld = null;
          _hoverIsInvertedStylus = false;
        });
      }
      if (_controlPointer == e.pointer) return;
      if (widget.stylusOnly && widget.tool != EduBoardTool.pan) {
        if (_isInkTool && e.kind == PointerDeviceKind.stylus && e.buttons == kPrimaryButton) {
          _pendingPen = (down: e, entry: GestureBinding.instance.gestureArena.add(e.pointer, this), moves: []);
          return;
        }
        _boardGesture.addPointer(e);
      }
    } else {
      _pointers[e.pointer] = e.localPosition;
      _hoverWorld = null;
      _hoverIsInvertedStylus = false;

      // A resting palm between taps must not resolve the first tap. Keep
      // tracking fingers so intentional pinch and undo/redo still work.
      if (_pointers.length == 1 && widget.ink.hasPendingTap) return;

      // Second finger (touch-only) arms focal pinch-zoom (or a 2-finger undo tap)
      // and cleanly cancels any tentative single-finger stroke so pinch/tap never
      // leaves stray dots.
      if (_pointers.length == 2) {
        _cancelTouchInk();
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
        _pinchLastFocal = _pinchStartFocal;
        _pinchStartDist = math.max(8.0, (pts[0] - pts[1]).distance);
        _pinchStartCam = _liveCamera;
        _pinchMovedNotified = false;
        return;
      }
      if (_pointers.length > 2) {
        // 3+ fingers (e.g. 3-finger redo tap) disarms 2-finger pinch cleanly.
        _pinchStartFocal = null;
        _pinchLastFocal = null;
        _pinchStartDist = null;
        _pinchStartCam = null;
        _pinchMovedNotified = false;
        return;
      }
    }

    _startBoardAction(e, isStylus: isStylus);
  }

  void _startBoardAction(PointerDownEvent e, {required bool isStylus}) {
    if (widget.tool == EduBoardTool.laser && (!widget.stylusOnly || isStylus)) {
      _lasering = true;
      _pushLaser(_liveCamera.screenToWorld(e.localPosition));
      return;
    }

    if (widget.tool == EduBoardTool.lasso && (!widget.stylusOnly || isStylus)) {
      widget.onUserMoved();
      _clearLassoMorph();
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
      final inkTool = effectiveInkTool;
      widget.onUserMoved();
      final cam = _liveCamera;
      final world = cam.screenToWorld(e.localPosition);
      final weight = widget.inkWeight;
      final shape = effectiveInkTool == EduBoardTool.eraser ? EduStrokeShape.freehand : widget.strokeShape;
      void begin() {
        if (!widget.ink.begin(
          world,
          inkTool,
          cam.zoom,
          weight: weight,
          shape: shape,
          pressure: _stylusPressure(e),
          timestampMicros: e.timeStamp.inMicroseconds,
        )) {
          return;
        }
        _drawing = true;
        _spawnErasedGhosts(widget.ink.lastErasedStrokes);
        setState(() => _activeTipWorld = world);
        widget.onInkChanged();
      }

      // Erasing mutates committed strokes on begin. A second begin would also
      // cancel a pen dot still being previewed while we wait for a double-tap.
      if (!widget.ink.inputEnabled) return;
      if (e.kind == PointerDeviceKind.stylus &&
          widget.onEditShortcut != null &&
          (effectiveInkTool == EduBoardTool.eraser || widget.ink.hasPendingTap)) {
        final moves = <PointerMoveEvent>[];
        void replay() {
          begin();
          if (!_drawing) return;
          for (final move in moves) {
            _moveInk(move, cam);
          }
        }

        _deferredInk = (replay: replay, moves: moves);
      } else {
        begin();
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
    _routePointer(e.pointer);
    if (_controlPointer == e.pointer) return;
    final pen = _pendingPen;
    if (pen != null && pen.down.pointer == e.pointer) {
      pen.moves.add(e);
      if ((e.localPosition - pen.down.localPosition).distance > _gestureTracker.tapSlop) {
        pen.entry.resolve(GestureDisposition.accepted);
      }
      return;
    }
    _gestureTracker.move(e.pointer, e.localPosition, timeMs: e.timeStamp.inMilliseconds);

    if (_activeStylusPointer != null) {
      if (e.pointer != _activeStylusPointer) return;
      if (_deferredInk case final ink?) {
        if (_gestureTracker.isStylusTapCandidate(e.pointer, timeMs: e.timeStamp.inMilliseconds)) {
          ink.moves.add(e);
          return;
        }
        _deferredInk = null;
        widget.ink.commitPendingTap();
        ink.replay();
      }
    } else {
      if (!_pointers.containsKey(e.pointer)) return;
      _pointers[e.pointer] = e.localPosition;

      if (_pointers.length == 2 && _pinchStartFocal != null && _pinchStartDist != null && _pinchStartCam != null) {
        if (!_gestureTracker.isPinching) return;
        if (!_pinchMovedNotified) {
          _pinchMovedNotified = true;
          _cancelContacts();
          widget.onUserMoved();
        }
        final pts = _pointers.values.toList();
        final focal = (pts[0] + pts[1]) / 2;
        final dist = math.max(8.0, (pts[0] - pts[1]).distance);
        final scaleFactor = dist / _pinchStartDist!;
        final base = _pinchStartCam!;
        final rawZoom = base.zoom * scaleFactor;
        final nextZoom = EduBoardMotion.rubberBandZoom(
          rawZoom,
          minZoom: EduBoardMetrics.minZoom,
          maxZoom: EduBoardMetrics.maxZoom,
          reducedMotion: EduBoardMotion.reduced(context),
        );
        final ratio = nextZoom / base.zoom;
        final nextX = focal.dx - (_pinchStartFocal!.dx - base.x) * ratio;
        final nextY = focal.dy - (_pinchStartFocal!.dy - base.y) * ratio;
        _pinchLastFocal = focal;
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
      _moveInk(e, _liveCamera);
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

  void _moveInk(PointerMoveEvent e, EduBoardCamera camera) {
    final world = camera.screenToWorld(e.localPosition);
    final changed = widget.ink.move(world, pressure: _stylusPressure(e), timestampMicros: e.timeStamp.inMicroseconds);
    if (widget.ink.lastErasedStrokes.isNotEmpty) {
      _spawnErasedGhosts(widget.ink.lastErasedStrokes);
    }
    final moved = _activeTipWorld != world;
    setState(() => _activeTipWorld = world);
    if (!changed && moved) _bumpInkFx();
    if (changed) widget.onInkChanged();
  }

  void _handlePointerUpOrCancel(PointerEvent e, {required bool cancelled}) {
    _routePointer(e.pointer);
    if (_pendingPen?.down.pointer == e.pointer) {
      if (!cancelled) {
        // Flutter sweeps unresolved taps after the up event has been routed.
        _pendingPenUp = e;
        return;
      }
      _cancelPendingPen();
    }
    if (_controlPointer == e.pointer) {
      _controlPointer = null;
      _activeStylusPointer = null;
      return;
    }
    final isActiveStylus = _activeStylusPointer == e.pointer;
    if (!isActiveStylus && !_pointers.containsKey(e.pointer)) return;
    final EduBoardEditShortcut? shortcut;
    if (cancelled) {
      _gestureTracker.cancel(e.pointer);
      shortcut = null;
    } else {
      shortcut = _gestureTracker.up(e.pointer, timeMs: e.timeStamp.inMilliseconds);
    }

    if (isActiveStylus) {
      _activeStylusPointer = null;
    } else {
      _pointers.remove(e.pointer);
      if (_pointers.length < 2) {
        if (_pinchMovedNotified) {
          final cam = _liveCamera;
          if (cam.zoom < EduBoardMetrics.minZoom || cam.zoom > EduBoardMetrics.maxZoom) {
            final clampedZoom = cam.zoom.clamp(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom).toDouble();
            final focal = _pinchLastFocal ?? Offset(_lastViewport.width * 0.5, _lastViewport.height * 0.5);
            final target = cam.zoomAround(focal, clampedZoom / cam.zoom);
            if (widget.onCameraSettle case final settle?) {
              settle(target);
            } else {
              widget.onCameraChanged(target);
            }
          }
        }
        _pinchStartFocal = null;
        _pinchLastFocal = null;
        _pinchStartDist = null;
        _pinchStartCam = null;
        _pinchMovedNotified = false;
      }
      if (_pointers.isNotEmpty) return;
    }

    _panning = false;
    _panStartLocal = null;
    _panStartCam = null;

    // Multi-finger touch shortcuts (2-finger undo, 3-finger redo).
    if (!isActiveStylus && (shortcut == EduBoardEditShortcut.undo || shortcut == EduBoardEditShortcut.redo)) {
      widget.onEditShortcut?.call(shortcut!);
      return;
    }

    if (isActiveStylus && widget.onEditShortcut != null) {
      final deferred = _deferredInk;
      _deferredInk = null;
      if (shortcut == EduBoardEditShortcut.toggleEraser) {
        _drawing = false;
        if (widget.ink.cancel()) widget.onInkChanged();
        widget.onEditShortcut!(EduBoardEditShortcut.toggleEraser);
        return;
      }
      widget.ink.commitPendingTap();
      if (!cancelled && _gestureTracker.hasPendingStylusTap && (_drawing || deferred != null)) {
        _drawing = false;
        setState(() => _activeTipWorld = null);
        widget.ink.deferTap((commit) {
          _tapTimer?.cancel();
          _tapTimer = null;
          _gestureTracker.clearPendingStylusTap();
          if (!commit) return;
          deferred?.replay();
          _drawing = false;
          _activeTipWorld = null;
          _endInk();
        });
        _tapTimer = Timer(Duration(milliseconds: _gestureTracker.doubleTapWindowMs + 1), widget.ink.commitPendingTap);
        widget.onInkChanged();
        return;
      }
      if (!cancelled) deferred?.replay();
    }

    if (_lasering) {
      _lasering = false;
      _activeTipWorld = null;
      _bumpInkFx();
      return;
    }
    if (_lassoing) {
      final pts = _lassoPoints;
      setState(() {
        _lassoing = false;
        _lassoPoints = const [];
      });
      if (!cancelled && pts.isNotEmpty) {
        final cam = _liveCamera;
        final isVisible = widget.isStepVisibleForLasso;
        final lassoLayout = isVisible == null
            ? widget.layout
            : EduBoardLayout(
                columns: widget.layout.columns,
                steps: {
                  for (final entry in widget.layout.steps.entries)
                    if (isVisible(entry.key)) entry.key: entry.value,
                },
                bounds: widget.layout.bounds,
                columnGap: widget.layout.columnGap,
              );
        final gesture = classifyLassoGesture(pts, zoom: cam.zoom);
        final regionHit = hitTestLassoRegion(
          points: pts,
          layout: lassoLayout,
          stepAnchors: widget.stepAnchors,
          unlockedPredictStepIds: widget.unlockedPredictStepIds,
          zoom: cam.zoom,
        );
        final rects = {for (final entry in lassoLayout.steps.entries) entry.key: entry.value.rect};
        final legacyHits = hitTestLasso(pts, rects);
        final mergedHits = <String>[
          if (regionHit != null) regionHit.stepId,
          for (final id in legacyHits)
            if (regionHit == null || id != regionHit.stepId) id,
        ];
        final candidateStrokes = widget.showInk
            ? (isVisible == null
                  ? widget.ink.strokes
                  : [
                      for (final stroke in widget.ink.strokes)
                        if (stroke.cardId == null || isVisible(stroke.cardId!)) stroke,
                    ])
            : const <EduInkStroke>[];
        final hitInkStrokes = selectInkStrokesInLasso(pts, candidateStrokes, zoom: cam.zoom);
        if (regionHit != null) {
          _startLassoMorph(pts, regionHit);
        } else {
          _clearLassoMorph();
        }
        widget.onLassoRegionHit?.call(regionHit);
        widget.onLassoHits(mergedHits);
        widget.onLassoCompleted?.call(
          EduLassoSelection(
            lassoPolygon: List<Offset>.unmodifiable(pts),
            gesture: gesture,
            stepIds: List<String>.unmodifiable(mergedHits),
            inkStrokes: hitInkStrokes,
            regionHit: regionHit,
            zoom: cam.zoom,
          ),
        );
      }
      return;
    }
    if (_drawing) {
      _drawing = false;
      setState(() => _activeTipWorld = null);
      if (cancelled) {
        if (widget.ink.cancel()) widget.onInkChanged();
      } else {
        _endInk();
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

    final desk = theme.extension<EduStudioPalette>();
    final studio = desk?.isDark == chalk ? desk : null;
    final paperColor = studio?.boardPaper ?? switch (widget.surface) {
      EduBoardSurface.chalkboard => const Color(0xFF182822),
      EduBoardSurface.gridPaper => const Color(0xFFF6F9FC),
      EduBoardSurface.whiteboard => const Color(0xFFFAF9F5),
    };
    final accentColor = studio?.accent ?? (chalk ? const Color(0xFF7CC4FF) : scheme.primary);
    final headerTextColor = studio?.ink ?? (chalk ? const Color(0xFFEAF4EE) : scheme.onSurface);
    final dividerColor = studio?.hairline ?? (chalk ? const Color(0xFF3A574B) : scheme.outlineVariant.withValues(alpha: 0.72));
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
            child: EduBoardGestureLock(
              stepId: placed.step.id,
              onLockChanged: _onChildLock,
              acceptsPointer: _acceptsContact,
              onContact: _onContact,
              onVisualUsable: drawingMode ? null : widget.onVisualUsable,
              onEdit: _onChildEdit,
              child: widget.cardBuilder(
                context,
                placed.step,
                placed.step.id == widget.activeStepId,
              ),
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
                grid: studio?.boardGrid,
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
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: col.width),
                                child: Text(
                                  col.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.boardHandStyle(
                                    size: 16.0,
                                    weight: FontWeight.w700,
                                    height: 1.25,
                                    color: headerTextColor,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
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
                  left: sx(col.left + col.width + widget.layout.columnGap / 2),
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
                      pillBg: studio?.surfaceContainer ?? (chalk ? const Color(0xFF1F362E) : paperColor),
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
                // Inverse-transform before testing the unscaled card bounds.
                child: Transform.scale(
                  scale: cam.zoom,
                  alignment: Alignment.topLeft,
                  child: IgnorePointer(
                    ignoring: drawingMode,
                    child: cardFor(placed),
                  ),
                ),
              ),

          // 6. World-space student ink + 140ms erase dissolve + fading laser + hover ring + 320ms lasso morph
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _WorldInkPainter(
                    camera: cam,
                    surface: widget.surface,
                    ink: widget.ink,
                    version: widget.inkVersion,
                    showInk: widget.showInk,
                    darkBoard: darkBoard,
                    chalk: chalk,
                    reducedMotion: EduBoardMotion.reduced(context),
                    lassoPoints: _lassoPoints,
                    lassoMorphGetter: _currentLassoMorphState,
                    activeLassoPolygon: widget.activeLassoPolygon,
                    activeLassoHighlightRect: widget.activeLassoHighlightRect,
                    circledRects: [
                      for (final id in widget.circledStepIds)
                        if (id != _lassoMorphStepId) ?widget.layout.steps[id]?.rect,
                    ],
                    erasedGhostsGetter: () => _erasedGhosts,
                    laserTrailGetter: () => _laserTrail,
                    nowMsGetter: () => _nowMs,
                    accentColor: accentColor,
                    activeTool: widget.tool,
                    quickStylusTool: widget.quickStylusTool,
                    inkWeight: widget.inkWeight,
                    activeTipGetter: () => _activeTipWorld,
                    activeEraseRadius: widget.ink.isErasing ? widget.ink.activeEraseRadius : null,
                    hoverWorld: _hoverWorld,
                    hoverIsStylus: _hoverIsStylus,
                    hoverIsInvertedStylus: _hoverIsInvertedStylus,
                    repaint: _inkFxTick,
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

        return AnimatedContainer(
          duration: EduBoardMotion.of(context, EduBoardMotion.surfaceCrossfade),
          curve: EduBoardMotion.surfaceCrossfadeCurve,
          color: paperColor,
          child: MouseRegion(
            onExit: (_) {
              _lastHoverStylusButtons = 0;
              if (_hoverWorld != null || _hoverIsInvertedStylus) {
                setState(() {
                  _hoverWorld = null;
                  _hoverIsInvertedStylus = false;
                });
              }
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
                child: StylusControlScope(
                  claim: _claimControl,
                  penWrites: widget.stylusOnly && _isInkTool,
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
    required this.grid,
  });

  final EduBoardCamera camera;
  final EduBoardSurface surface;
  final bool systemDark;
  final Color? grid;

  @override
  void paint(Canvas canvas, Size size) {
    final step = dotGridSpacing(camera.zoom);
    final ox = camera.x % step;
    final oy = camera.y % step;

    if (surface == EduBoardSurface.gridPaper) {
      final minorColor = grid?.withValues(alpha: 0.5) ?? (systemDark ? const Color(0xFF1F2D3D) : const Color(0xFFE3ECF6));
      final majorColor = grid ?? (systemDark ? const Color(0xFF2A3E54) : const Color(0xFFC8D9EC));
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

    final dotColor = grid ?? switch (surface) {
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
      old.grid != grid || old.systemDark != systemDark;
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
    required this.surface,
    required this.ink,
    required this.version,
    required this.showInk,
    required this.darkBoard,
    required this.chalk,
    required this.reducedMotion,
    required this.lassoPoints,
    required this.lassoMorphGetter,
    required this.activeLassoPolygon,
    required this.activeLassoHighlightRect,
    required this.circledRects,
    required this.erasedGhostsGetter,
    required this.laserTrailGetter,
    required this.nowMsGetter,
    required this.accentColor,
    required this.activeTool,
    required this.quickStylusTool,
    required this.inkWeight,
    required this.activeTipGetter,
    required this.activeEraseRadius,
    required this.hoverWorld,
    required this.hoverIsStylus,
    required this.hoverIsInvertedStylus,
    super.repaint,
  });

  final EduBoardCamera camera;
  final EduBoardSurface surface;
  final EduInkController ink;
  final int version;
  final bool showInk;
  final bool darkBoard;
  final bool chalk;
  final bool reducedMotion;
  final List<Offset> lassoPoints;
  final ({List<Offset> points, Rect rect, double fillOpacity, String stepId})? Function() lassoMorphGetter;
  final List<Offset> activeLassoPolygon;
  final Rect? activeLassoHighlightRect;
  final List<Rect> circledRects;
  final List<EduErasedStrokeGhost> Function() erasedGhostsGetter;
  final List<_LaserSample> Function() laserTrailGetter;
  final int Function() nowMsGetter;
  final Color accentColor;
  final EduBoardTool activeTool;
  final EduBoardTool quickStylusTool;
  final EduInkWeight inkWeight;
  final Offset? Function() activeTipGetter;
  final double? activeEraseRadius;
  final Offset? hoverWorld;
  final bool hoverIsStylus;
  final bool hoverIsInvertedStylus;

  EduInkRenderStyle get _inkStyle => EduInkRenderStyle.forSurface(surface, darkBoard: darkBoard);

  void _drawFadingLaserTrail(Canvas canvas, List<_LaserSample> laserTrail, int laserNowMs) {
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
    final nowMs = nowMsGetter();
    final inkStyle = _inkStyle;
    final laserTrail = laserTrailGetter();
    final activeTipWorld = activeTipGetter();

    canvas.save();
    canvas.translate(camera.x, camera.y);
    canvas.scale(camera.zoom);

    // 1. Student world-space ink (O(1) cached committed strokes + 140ms erase dissolve ghosts)
    if (showInk) {
      EduInkStrokeRenderer.paintStrokes(
        canvas,
        ink.strokes,
        style: inkStyle,
        activeStroke: ink.activeStroke,
        erasedGhosts: erasedGhostsGetter(),
        nowMs: nowMs,
        reducedMotion: reducedMotion,
      );
    }

    // 2. Fading glowing laser pointer comet trail
    _drawFadingLaserTrail(canvas, laserTrail, nowMs);

    // 3. Live tactile nib / pressure-scaled eraser / Apple Pencil hover preview ring
    final cursorWorld = activeTipWorld ?? hoverWorld;
    if (cursorWorld != null) {
      final erasingActive = activeTipWorld != null && activeEraseRadius != null;
      final previewTool = erasingActive || (activeTipWorld == null && hoverIsInvertedStylus)
          ? EduBoardTool.eraser
          : (hoverIsStylus && activeTool == EduBoardTool.pan ? quickStylusTool : activeTool);
      if (previewTool == EduBoardTool.eraser) {
        final r = activeEraseRadius ?? 16.0 / camera.zoom.clamp(0.3, 4.0);
        canvas.drawCircle(
          cursorWorld,
          r,
          Paint()..color = const Color(0xFFDB4B37).withValues(alpha: erasingActive ? 0.14 : 0.10),
        );
        canvas.drawCircle(
          cursorWorld,
          r,
          Paint()
            ..color = const Color(0xFFDB4B37).withValues(alpha: erasingActive ? 0.85 : 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = (erasingActive ? 1.7 : 1.4) / camera.zoom.clamp(0.4, 2.5),
        );
        if (erasingActive) {
          canvas.drawCircle(
            cursorWorld,
            2.2 / camera.zoom.clamp(0.4, 2.5),
            Paint()..color = const Color(0xFFDB4B37).withValues(alpha: 0.75),
          );
        }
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
        final ringColor = inkStyle.colorFor(kind);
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

    // 4. Tightened 48-point superellipse circle-to-ask lasso ring + soft region highlight
    if (lassoMorphGetter() case final morph? when morph.points.length >= 2) {
      if (morph.fillOpacity > 0.01) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(morph.rect.inflate(6), const Radius.circular(14)),
          Paint()
            ..color = accentColor.withValues(alpha: 0.11 * morph.fillOpacity)
            ..style = PaintingStyle.fill,
        );
      }
      final loopPath = Path()..moveTo(morph.points.first.dx, morph.points.first.dy);
      for (var i = 1; i < morph.points.length; i++) {
        loopPath.lineTo(morph.points[i].dx, morph.points[i].dy);
      }
      canvas.drawPath(
        loopPath,
        Paint()
          ..color = accentColor.withValues(alpha: 0.20)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        loopPath,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 4b. Fallback settled highlight ring(s) for additional circled cards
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

    // 4c. Persistent blank-canvas handwriting lasso contour / bounding frame
    if (lassoMorphGetter() == null && circledRects.isEmpty) {
      if (activeLassoPolygon.length >= 3) {
        final polyPath = Path()..moveTo(activeLassoPolygon.first.dx, activeLassoPolygon.first.dy);
        for (var i = 1; i < activeLassoPolygon.length; i++) {
          polyPath.lineTo(activeLassoPolygon[i].dx, activeLassoPolygon[i].dy);
        }
        polyPath.close();
        canvas.drawPath(
          polyPath,
          Paint()
            ..color = accentColor.withValues(alpha: 0.10)
            ..style = PaintingStyle.fill,
        );
        canvas.drawPath(
          polyPath,
          Paint()
            ..color = accentColor.withValues(alpha: 0.22)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.6
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          polyPath,
          Paint()
            ..color = accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      } else if (activeLassoHighlightRect case final rect?) {
        final padded = rect.inflate(10);
        canvas.drawRRect(
          RRect.fromRectAndRadius(padded, const Radius.circular(14)),
          Paint()
            ..color = accentColor.withValues(alpha: 0.10)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(padded, const Radius.circular(14)),
          Paint()
            ..color = accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      }
    }

    // 5. Live freehand lasso trail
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
      old.surface != surface ||
      old.version != version ||
      old.showInk != showInk ||
      old.darkBoard != darkBoard ||
      old.chalk != chalk ||
      old.reducedMotion != reducedMotion ||
      old.hoverWorld != hoverWorld ||
      old.hoverIsStylus != hoverIsStylus ||
      old.hoverIsInvertedStylus != hoverIsInvertedStylus ||
      old.activeTool != activeTool ||
      old.activeEraseRadius != activeEraseRadius ||
      old.lassoPoints.length != lassoPoints.length ||
      !identical(old.activeLassoPolygon, activeLassoPolygon) ||
      old.activeLassoHighlightRect != activeLassoHighlightRect ||
      old.circledRects.length != circledRects.length;
}

/// Endpoints for a curved callout arrow cue (`tail -> ctrl -> tip`).
/// Numbered formulas need room for both wings and the moving marker.
@visibleForTesting
({Offset tail, Offset ctrl, Offset tip}) computeEduCueArrowGeometry({
  required Rect cardRect,
  required Rect targetRect,
  required EduCueTarget target,
  Rect? formulaTag,
}) {
  if (target == EduCueTarget.formula && formulaTag != null) {
    // A wing reaches hypot(12.5, 6.8) plus half its 3.1 stroke width.
    final x = math.min(targetRect.right - 2, formulaTag.left - 17);
    final y = math.min(targetRect.top - 10, formulaTag.top - 18);
    return (
      tip: Offset(x, math.min(targetRect.top + 6, formulaTag.top)),
      tail: Offset(cardRect.right + 12, y),
      ctrl: Offset(x, y),
    );
  }
  return (
    tip: Offset(math.min(cardRect.right - 6, targetRect.right + 4), targetRect.center.dy),
    tail: Offset(cardRect.right + 14, targetRect.top - 2),
    ctrl: Offset(cardRect.right + 20, targetRect.center.dy - 10),
  );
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
  void _drawTeacherMarkerNib(Canvas canvas, Offset pos, Color color, double alpha, {Rect? formulaTag}) {
    canvas.save();
    // The barrel and its glow can extend beyond even a fitted stroke.
    if (formulaTag != null) canvas.clipRect(formulaTag.inflate(1), clipOp: ClipOp.difference);
    canvas.drawCircle(pos, 11.0, Paint()..color = color.withValues(alpha: (chalk ? 0.34 : 0.24) * alpha));
    canvas.drawCircle(pos, 5.8, Paint()..color = color.withValues(alpha: 0.72 * alpha));
    canvas.drawCircle(pos, 2.8, Paint()..color = Colors.white.withValues(alpha: 0.96 * alpha));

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
        style: AppType.boardHandStyle(
          size: 12.0,
          weight: FontWeight.w700,
          height: 1.25,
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

  double _measureTeacherNoteWidth(String note) {
    final tp = TextPainter(
      text: TextSpan(
        text: note,
        style: AppType.boardHandStyle(size: 12.0, weight: FontWeight.w700, height: 1.25),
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
    final cue = state.cue;
    // A delayed mark may outlive its destination in the visible layout.
    // Never paint the callout on the source card alone.
    if (cue.toStepId != null && !stepRects.containsKey(cue.toStepId)) return;
    final anchors = stepAnchors[state.resolvedStepId];
    final formulaMark =
        cue.target == EduCueTarget.formula && (cue.kind == EduCueKind.arrow || cue.kind == EduCueKind.circle);
    // Wait for the first card layout rather than painting across an unmeasured number.
    if (formulaMark && anchors == null && (stepModels[state.resolvedStepId]?.tag?.trim().isNotEmpty ?? false)) return;
    final tag = formulaMark && anchors is EduBoardCardAnchors ? anchors.formulaTag?.shift(cardRect.topLeft) : null;
    final color = _cueColor(cue.color);
    final alpha = state.opacity.clamp(0.0, 1.0);
    // A constant laser speed keeps the persistence window fixed in both time and distance.
    final progress = state.progress.clamp(0.0, 1.0);
    final t = cue.kind == EduCueKind.laser ? progress : EduBoardMotion.cueDrawCurve.transform(progress);

    final targetRect = resolveEduCueTargetRect(
      cardRect: cardRect,
      step: stepModels[state.resolvedStepId]!,
      target: cue.target,
      measuredAnchors: stepAnchors[state.resolvedStepId],
      formulaPadX: 10,
      formulaPadY: 3,
      cardInflate: 5,
    );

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
        var loop = Path();
        final isElongated =
            targetRect.width > targetRect.height * 3.5 || targetRect.height > targetRect.width * 2.2;
        if (isElongated) {
          // Elongated formulas/strips get a hugging hand-drawn superellipse capsule so
          // the stroke never slices through corners.
          final pts = superellipseLoop(targetRect, count: kLassoLoopPointCount, exponent: 3.4, pad: 6.0);
          if (pts.isNotEmpty) {
            loop.moveTo(pts.first.dx, pts.first.dy);
            for (var i = 1; i < pts.length; i++) {
              loop.lineTo(pts[i].dx, pts[i].dy);
            }
          }
        } else {
          final cx = targetRect.center.dx;
          final cy = targetRect.center.dy;
          final rx = targetRect.width * 0.52;
          final ry = targetRect.height * 0.58;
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
        }
        if (tag != null) {
          // Fit the actual loop, including superellipse padding or ellipse wobble,
          // and leave room for half the outer 7.4 stroke. Keep the left edge fixed.
          final bounds = loop.getBounds();
          final right = tag.left - 5;
          if (bounds.right > right) {
            final scale = (right - bounds.left) / bounds.width;
            final fit = Matrix4.diagonal3Values(scale, 1, 1)..setTranslationRaw(bounds.left * (1 - scale), 0, 0);
            loop = loop.transform(fit.storage);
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
          _drawTeacherMarkerNib(canvas, tip, color, alpha, formulaTag: tag);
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
        final (:tail, :ctrl, :tip) = computeEduCueArrowGeometry(
          cardRect: cardRect,
          targetRect: targetRect,
          target: cue.target,
          formulaTag: tag,
        );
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
          _drawTeacherMarkerNib(canvas, shaftTip, color, alpha, formulaTag: tag);
        } else if (t > 0.01 && t < 0.99) {
          _drawTeacherMarkerNib(canvas, tip, color, alpha, formulaTag: tag);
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
        final enterScale = EduBoardMotion.spotlightEnterScale + (1.0 - EduBoardMotion.spotlightEnterScale) * t;
        final baseSpot = targetRect.inflate(6);
        final scaledRect = Rect.fromCenter(
          center: baseSpot.center,
          width: baseSpot.width * enterScale,
          height: baseSpot.height * enterScale,
        );
        final spotRect = RRect.fromRectAndRadius(scaledRect, const Radius.circular(10));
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
        final destId = cue.toStepId ?? state.resolvedStepId;
        final destCard = stepRects[destId];
        if (destCard != null) {
          final destRect = resolveEduCueTargetRect(
            cardRect: destCard,
            step: stepModels[destId]!,
            target: cue.toTarget,
            measuredAnchors: stepAnchors[destId],
            cardInflate: 4,
          );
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
      !mapEquals(old.stepAnchors, stepAnchors) ||
      !mapEquals(old.stepRects, stepRects) ||
      !mapEquals(old.stepModels, stepModels);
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
