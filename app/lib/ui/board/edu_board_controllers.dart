// Decoupled ValueNotifier / ChangeNotifier animation & overlay controllers
// for the DSH-EDU infinite whiteboard.
//
// Keeping high-frequency 60/120fps ticks (camera glide/pan/zoom, single-card
// progressive writing, AI teacher cue overlays, and lecture autoplay progress)
// in dedicated listenables ensures each animated layer rebuilds or repaints
// strictly inside its own narrow scope / RepaintBoundary without triggering
// full EduBoardPage widget-tree rebuilds.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_layout.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_store.dart';
import '../theme/motion.dart';
import 'edu_board_canvas.dart' show EduTeacherCueState;
import 'edu_board_motion.dart';

/// Live 2D whiteboard camera controller.
///
/// Pan, pinch-zoom, and animated camera glides update this [ValueNotifier] so
/// only the camera transform wrapper and [EduBoardMinimap] rebuild/repaint,
/// never top chrome, bottom toolbars, or step card internals.
final class EduBoardCameraNotifier extends ValueNotifier<EduBoardCamera> {
  EduBoardCameraNotifier([super.value = const EduBoardCamera()]);

  AnimationController? _glideController;
  TickerProvider? _glideVsync;
  EduBoardCamera _glideFrom = const EduBoardCamera();
  EduBoardCamera _glideTo = const EduBoardCamera();
  Curve _glideCurve = EduBoardMotion.cameraGlideCurve;
  bool _glideUseSpring = false;
  bool _subCardGlide = false;
  bool _disposed = false;

  /// Returns whether two camera snapshots have identical coordinates and zoom.
  static bool sameCamera(EduBoardCamera a, EduBoardCamera b) =>
      a.x == b.x && a.y == b.y && a.zoom == b.zoom;

  /// Whether a camera glide animation is currently running.
  bool get isGliding => _glideController?.isAnimating ?? false;

  /// Whether the running glide is a sub-card follow pan rather than an explicit
  /// step-framing or recenter transition.
  bool get isSubCardGlide => isGliding && _subCardGlide;

  /// Late measurements refine a step transition at its intended reading zoom.
  EduBoardCamera get destination => isGliding ? _glideTo : value;

  @override
  set value(EduBoardCamera newValue) {
    if (_disposed || sameCamera(value, newValue)) return;
    super.value = newValue;
  }

  /// Stops any active camera glide without modifying the current camera pose.
  void stopGlide() {
    if (_disposed) return;
    _subCardGlide = false;
    _glideController?.stop();
  }

  /// Stops any active glide and jumps immediately to [target].
  void jumpTo(EduBoardCamera target) {
    if (_disposed) return;
    _subCardGlide = false;
    _glideController?.stop();
    value = target;
  }

  /// Smoothly glides from the current camera pose to [target].
  ///
  /// When [reducedMotion] is true (or [duration] is non-positive), snaps
  /// immediately to [target] without starting a ticker.
  void glideTo(
    EduBoardCamera target,
    TickerProvider vsync, {
    bool reducedMotion = false,
    Duration duration = EduBoardMotion.cameraGlideMin,
    Curve curve = EduBoardMotion.cameraGlideCurve,
    bool subCardPan = false,
  }) {
    if (_disposed) return;
    if (reducedMotion || duration <= Duration.zero || sameCamera(value, target)) {
      jumpTo(target);
      return;
    }
    if (_glideController == null || !identical(_glideVsync, vsync)) {
      _glideController?.dispose();
      _glideVsync = vsync;
      _glideController = AnimationController(vsync: vsync, duration: duration)
        ..addListener(_onGlideTick);
    } else {
      _glideController!
        ..stop()
        ..duration = duration;
    }
    _glideFrom = value;
    _glideTo = target;
    _glideCurve = curve;
    _glideUseSpring = false;
    _subCardGlide = subCardPan;
    _glideController!
      ..value = 0.0
      ..forward();
  }

  /// Settles an overscaled pinch camera smoothly back to clamped [target]
  /// along a critically damped spring (`AppMotion.layoutSpring`, zero bounce).
  void settleTo(
    EduBoardCamera target,
    TickerProvider vsync, {
    bool reducedMotion = false,
    double velocity = 0.0,
  }) {
    if (_disposed) return;
    if (reducedMotion || sameCamera(value, target)) {
      jumpTo(target);
      return;
    }
    if (_glideController == null || !identical(_glideVsync, vsync)) {
      _glideController?.dispose();
      _glideVsync = vsync;
      _glideController = AnimationController(vsync: vsync, duration: EduBoardMotion.cameraGlideMin)
        ..addListener(_onGlideTick);
    } else {
      _glideController!.stop();
    }
    _glideFrom = value;
    _glideTo = target;
    _glideUseSpring = true;
    _subCardGlide = false;
    final sim = AppMotion.settle(
      AppMotion.layoutSpring,
      0.0,
      1.0,
      velocity,
      landing: true,
      extent: 1.0,
    );
    _glideController!.animateWith(sim);
  }

  void _onGlideTick() {
    final controller = _glideController;
    if (_disposed || controller == null) return;
    final raw = controller.value.clamp(0.0, 1.0);
    final t = _glideUseSpring ? raw : _glideCurve.transform(raw);
    value = EduBoardCamera.lerp(_glideFrom, _glideTo, t);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _subCardGlide = false;
    _glideController?.dispose();
    _glideController = null;
    _glideVsync = null;
    super.dispose();
  }
}

/// Per-step progressive teacher board-writing animation controller.
///
/// Each step card subscribes exclusively to [progressFor] for its own `stepId`,
/// so only the single card currently being written rebuilds/repaints while all
/// sibling step cards perform zero rebuilds.
final class EduBoardWritingNotifier extends ChangeNotifier {
  EduBoardWritingNotifier({TickerProvider? vsync}) : _defaultVsync = vsync;

  final TickerProvider? _defaultVsync;
  final Map<String, ValueNotifier<double>> _stepNotifiers = {};

  AnimationController? _controller;
  TickerProvider? _controllerVsync;
  String? _activeStepId;
  double _progress = 1.0;
  bool _disposed = false;

  /// Step id currently undergoing progressive writing, or null if idle.
  String? get activeStepId => _activeStepId;

  /// Current writing reveal progress `0.0..1.0` for [activeStepId] (`1.0` when idle).
  double get progress => _progress;

  /// Whether a writing reveal animation is currently in progress.
  bool get isWriting => _activeStepId != null && _progress < 0.999;

  /// Default board-writing pace: ~8 characters per second (calmer than legacy 14),
  /// bounded so tiny and long steps both stay genuinely readable line-by-line.
  static const int writingCharsPerSecond = 8;
  static const int minWritingMs = 1200;
  static const int maxWritingMs = 16000;

  /// Scales progressive writing duration proportionally to visible step text length
  /// using [pace] (default: [EduBoardWritePace.normal]).
  static int durationMsForStep(
    EduBoardStep step, {
    EduBoardWritePace pace = EduBoardWritePace.normal,
  }) {
    final chars =
        step.title.trim().runes.length +
        (step.formula?.trim().runes.length ?? 0) +
        step.body.trim().runes.length +
        (step.why?.trim().runes.length ?? 0);
    return pace.durationMsForChars(chars);
  }

  /// Returns a dedicated [ValueListenable] for [stepId] (`0.0..1.0`).
  ///
  /// Non-active cards remain pinned at `1.0` and receive zero notifications
  /// while another step is animating.
  ValueListenable<double> progressFor(String stepId) {
    assert(!_disposed, 'Cannot call progressFor on a disposed EduBoardWritingNotifier.');
    return _stepNotifiers.putIfAbsent(
      stepId,
      () => ValueNotifier<double>(stepId == _activeStepId ? _progress : 1.0),
    );
  }

  /// Synchronous reveal progress (`0.0..1.0`) for [stepId].
  double progressOf(String stepId) => stepId == _activeStepId ? _progress : 1.0;

  /// Whether [stepId] currently has an active moving writing nib.
  bool isWritingStep(String stepId) => _activeStepId == stepId && _progress < 0.999;

  /// Reserve the next card before its first frame without running a ticker.
  /// Voice start (or the silent fallback) opens the gate via [startWriting].
  void holdForVoice(String stepId) {
    if (_disposed) return;
    _controller?.stop();
    final previousId = _activeStepId;
    if (previousId != null && previousId != stepId) {
      _stepNotifiers[previousId]?.value = 1.0;
    }
    _activeStepId = stepId;
    _progress = 0;
    _stepNotifiers[stepId]?.value = 0;
    notifyListeners();
  }

  /// Starts progressive writing reveal for [stepId].
  ///
  /// Any previously active step is snapped cleanly to `1.0`.
  void startWriting(
    String stepId, {
    TickerProvider? vsync,
    int durationMs = 850,
    bool reducedMotion = false,
  }) {
    if (_disposed) return;
    final previousId = _activeStepId;
    if (previousId != null && previousId != stepId) {
      _stepNotifiers[previousId]?.value = 1.0;
    }
    _activeStepId = stepId;

    if (reducedMotion || durationMs <= 0) {
      _controller?.stop();
      _progress = 1.0;
      if (_controller != null) {
        _controller!.value = 1.0;
      }
      _stepNotifiers[stepId]?.value = 1.0;
      notifyListeners();
      return;
    }

    final controller = _ensureController(vsync);
    controller
      ..stop()
      ..duration = Duration(milliseconds: durationMs);
    _progress = 0.0;
    controller.value = 0.0;
    _stepNotifiers[stepId]?.value = 0.0;
    controller.forward();
    notifyListeners();
  }

  /// Starts content-proportional progressive writing reveal for [step].
  void startWritingForStep(
    EduBoardStep step, {
    TickerProvider? vsync,
    int? durationMs,
    EduBoardWritePace pace = EduBoardWritePace.normal,
    bool reducedMotion = false,
  }) {
    startWriting(
      step.id,
      vsync: vsync,
      durationMs: durationMs ?? durationMsForStep(step, pace: pace),
      reducedMotion: reducedMotion,
    );
  }

  /// Pauses an in-progress writing reveal in place (preserving current progress
  /// and nib position when a student interrupts mid-lecture).
  void pauseWriting() {
    if (_disposed) return;
    if (_controller?.isAnimating ?? false) {
      _controller!.stop();
      notifyListeners();
    }
  }

  /// Resumes writing for [stepId] from [fromProgress] to `1.0` over [remainingMs]
  /// (used when popping a LIFO interrupt checkpoint from [EduBoardPlayer]).
  void resumeWriting(
    String stepId, {
    required double fromProgress,
    required int remainingMs,
    TickerProvider? vsync,
    bool reducedMotion = false,
  }) {
    if (_disposed) return;
    final previousId = _activeStepId;
    if (previousId != null && previousId != stepId) {
      _stepNotifiers[previousId]?.value = 1.0;
    }
    _activeStepId = stepId;
    final clampedStart = fromProgress.isFinite ? fromProgress.clamp(0.0, 1.0) : 0.0;
    if (reducedMotion || remainingMs <= 0 || clampedStart >= 0.999) {
      _controller?.stop();
      _progress = 1.0;
      if (_controller != null) {
        _controller!.value = 1.0;
      }
      _stepNotifiers[stepId]?.value = 1.0;
      notifyListeners();
      return;
    }

    final remainingFraction = math.max(0.001, 1.0 - clampedStart);
    final totalDurationMs = (remainingMs / remainingFraction).round().clamp(remainingMs, 30000);
    final controller = _ensureController(vsync);
    controller
      ..stop()
      ..duration = Duration(milliseconds: totalDurationMs);
    _progress = clampedStart;
    controller.value = clampedStart;
    _stepNotifiers[stepId]?.value = clampedStart;
    controller.forward(from: clampedStart);
    notifyListeners();
  }

  /// Immediately completes an in-progress writing animation (e.g. tap-to-skip).
  void finishNow() {
    if (_disposed) return;
    if ((_controller?.isAnimating ?? false) || (_activeStepId != null && _progress < 1.0)) {
      _controller?.stop();
      _progress = 1.0;
      if (_controller != null) {
        _controller!.value = 1.0;
      }
      if (_activeStepId case final stepId?) {
        _stepNotifiers[stepId]?.value = 1.0;
      }
      notifyListeners();
    }
  }

  /// Resets writing state cleanly to idle (`activeStepId = null`, `progress = 1.0`)
  /// and disposes cached per-step progress notifiers so switching across boards
  /// never accumulates stale entries.
  void clear() {
    if (_disposed) return;
    _controller?.stop();
    final previousId = _activeStepId;
    final changed = previousId != null || _progress != 1.0;
    _activeStepId = null;
    _progress = 1.0;
    if (_controller != null) {
      _controller!.value = 1.0;
    }
    for (final notifier in _stepNotifiers.values) {
      notifier.dispose();
    }
    _stepNotifiers.clear();
    if (changed) notifyListeners();
  }

  AnimationController _ensureController(TickerProvider? vsync) {
    final resolved = vsync ?? _defaultVsync;
    if (resolved == null) {
      throw StateError(
        'EduBoardWritingNotifier requires a TickerProvider via constructor or startWriting(vsync: ...).',
      );
    }
    if (_controller == null || !identical(_controllerVsync, resolved)) {
      _controller?.dispose();
      _controllerVsync = resolved;
      _controller = AnimationController(
        vsync: resolved,
        duration: const Duration(milliseconds: 850),
      )..addListener(_onTick);
    }
    return _controller!;
  }

  void _onTick() {
    final controller = _controller;
    if (_disposed || controller == null) return;
    final next = controller.value.clamp(0.0, 1.0);
    if (next == _progress) return;
    _progress = next;
    if (_activeStepId case final stepId?) {
      _stepNotifiers[stepId]?.value = next;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _controller?.dispose();
    _controller = null;
    _controllerVsync = null;
    for (final notifier in _stepNotifiers.values) {
      notifier.dispose();
    }
    _stepNotifiers.clear();
    super.dispose();
  }
}

/// Summary returned by [EduBoardCueOverlayNotifier.applyCues] so callers can
/// coordinate camera focus and progressive step reveals without re-parsing cues.
final class EduCueApplyResult {
  const EduCueApplyResult({
    this.focusStepId,
    this.focusStepOrder,
    this.revealSteps = const [],
    this.cleared = false,
  });

  final String? focusStepId;
  final int? focusStepOrder;
  final List<EduBoardStep> revealSteps;
  final bool cleared;
}

final class _ActiveCueEntry {
  _ActiveCueEntry({
    required this.cue,
    required this.resolvedStepId,
    required this.anim,
    required this.drawMs,
    this.holdMs = 0,
    this.fadeMs = 0,
  });

  final EduBoardCue cue;
  final String resolvedStepId;
  final AnimationController? anim;
  final int drawMs;
  final int holdMs;
  final int fadeMs;
  AnimationController? fadeOutAnim;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  bool get isFadingOut => fadeOutAnim != null;

  int get totalMs => drawMs + holdMs + fadeMs;

  EduTeacherCueState toState() {
    final animValue = anim?.value ?? 1.0;
    final activeElapsed = animValue * totalMs;
    final progress = drawMs <= 0 ? 1.0 : (activeElapsed / drawMs).clamp(0.0, 1.0);
    var opacity = 1.0;
    if (fadeMs > 0) {
      final fadeStart = drawMs + holdMs;
      if (activeElapsed > fadeStart) {
        opacity = (1.0 - (activeElapsed - fadeStart) / fadeMs).clamp(0.0, 1.0);
      }
    }
    if (fadeOutAnim case final fade?) {
      opacity *= (1.0 - fade.value).clamp(0.0, 1.0);
    }
    return EduTeacherCueState(
      cue: cue,
      resolvedStepId: resolvedStepId,
      progress: progress,
      opacity: opacity,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    anim?.dispose();
    fadeOutAnim?.dispose();
    fadeOutAnim = null;
  }
}

/// Decoupled controller for live AI teacher dynamic annotation cues.
///
/// Owns per-cue staggered [AnimationController]s, `atPhrase` delayed cue timers
/// via [scheduleTimedCue], and automatic removal of finished laser sweeps.
/// Attach this notifier as the `repaint` listenable of a cue-overlay
/// [CustomPainter] inside a [RepaintBoundary] so cue animations never trigger
/// page or card rebuilds.
final class EduBoardCueOverlayNotifier extends ChangeNotifier {
  EduBoardCueOverlayNotifier({
    TickerProvider? vsync,
    int maxConcurrentCues = 12,
  })  : _defaultVsync = vsync,
        _maxConcurrentCues = math.max(1, maxConcurrentCues);

  final TickerProvider? _defaultVsync;
  final int _maxConcurrentCues;
  final List<_ActiveCueEntry> _entries = [];

  /// Cues that were replaced or cleared and are softly fading out. They are
  /// painted but no longer counted as active marks.
  final List<_ActiveCueEntry> _fading = [];
  final List<Timer> _scheduledTimers = [];

  List<EduTeacherCueState> _cachedStates = const [];
  List<EduTeacherCueState> _visibleStates = const [];
  int _version = 0;
  bool _showCues = true;
  bool _disposed = false;

  /// Current immutable snapshot of active animated teacher cues.
  List<EduTeacherCueState> get cues => _cachedStates;

  /// Active cues when [showCues] is enabled, or an empty list when hidden.
  List<EduTeacherCueState> get visibleCues => _showCues ? _visibleStates : const [];

  /// Monotonically increasing revision bumped on every visual state change.
  int get version => _version;

  bool get isEmpty => _entries.isEmpty;
  bool get isNotEmpty => _entries.isNotEmpty;
  int get length => _entries.length;

  /// Number of pending `atPhrase` / delayed cues waiting to fire.
  int get pendingScheduledCount => _scheduledTimers.length;

  bool get showCues => _showCues;
  set showCues(bool next) {
    if (_disposed || _showCues == next) return;
    _showCues = next;
    _version++;
    notifyListeners();
  }

  /// Estimates a millisecond trigger delay for an `atPhrase` substring spoken
  /// within [spokenText] over [totalDurationMs].
  static int estimatePhraseDelayMs(String spokenText, String phrase, int totalDurationMs) {
    if (totalDurationMs <= 0) return 0;
    final needle = phrase.trim();
    final haystack = spokenText.trim();
    if (needle.isEmpty || haystack.isEmpty) return 0;
    final index = haystack.indexOf(needle);
    if (index <= 0) return 0;
    return ((index / haystack.length) * totalDurationMs).round().clamp(0, totalDurationMs);
  }

  /// Only cues that fire now contribute to the returned focus and reveal.
  /// [onDelayed] delivers later actions together with their visual marks.
  ///
  /// When [doc] is provided, each cue's target step is resolved via
  /// [EduBoardCue.resolveStep]. Otherwise [resolveStepId] or `cue.stepId` is used.
  EduCueApplyResult applyCues(
    List<EduBoardCue> cues, {
    EduBoardDoc? doc,
    EduBoardDoc Function()? currentDoc,
    String? Function(EduBoardCue cue)? resolveStepId,
    TickerProvider? vsync,
    bool reducedMotion = false,
    int initialDelayMs = 0,
    int? staggerMs,
    ValueChanged<EduCueApplyResult>? onDelayed,
  }) {
    if (_disposed || cues.isEmpty) return const EduCueApplyResult();

    String? focusStepId;
    int? focusStepOrder;
    final revealSteps = <EduBoardStep>[];
    var cleared = false;
    var visualStagger = 0;
    var mutated = false;

    for (final cue in cues) {
      if (cue.kind == EduCueKind.clear) {
        if (_clearInternal(cancelScheduled: true, fadeMs: reducedMotion ? 0 : 300)) {
          mutated = true;
        }
        visualStagger = 0;
        cleared = true;
        continue;
      }

      final step = doc != null && resolveStepId == null ? cue.resolveStep(doc) : null;
      final resolvedStepId = resolveStepId != null
          ? resolveStepId(cue)
          : doc != null
          ? step?.id
          : cue.stepId?.trim();
      if (resolvedStepId == null || resolvedStepId.isEmpty) continue;

      final delayMs = initialDelayMs + visualStagger * (staggerMs ?? (reducedMotion ? 0 : 420));
      if (cue.kind != EduCueKind.focus && !(reducedMotion && cue.kind == EduCueKind.laser)) {
        visualStagger++;
      }
      if (delayMs > 0) {
        scheduleTimedCue(
          cue,
          delayMs,
          doc: doc,
          currentDoc: currentDoc,
          resolveStepId: resolveStepId,
          vsync: vsync,
          reducedMotion: reducedMotion,
          onApplied: onDelayed,
        );
        continue;
      }
      focusStepId = resolvedStepId;
      focusStepOrder = step?.order;
      if (step != null && cue.reveal) revealSteps.add(step);
      if (cue.kind == EduCueKind.focus) continue;

      // Replace duplicate cue with same id, a prior transient sentence cue on the
      // same step, or an older mark of the same kind on the same step. The old mark
      // fades out (400ms) instead of vanishing so the board never piles up loops.
      for (var i = _entries.length - 1; i >= 0; i--) {
        final existing = _entries[i];
        // Generated cue IDs can repeat across replies and omit the target.
        // A mark on a different region must not retire a sticky annotation.
        if (existing.cue.until == EduCueLifetime.sticky &&
            (existing.resolvedStepId != resolvedStepId ||
                existing.cue.target != cue.target ||
                existing.cue.toStepId != cue.toStepId ||
                existing.cue.toTarget != cue.toTarget)) {
          continue;
        }
        final sameId = existing.cue.id == cue.id;
        final replaceTransient =
            cue.until == EduCueLifetime.sentence &&
            existing.cue.until == EduCueLifetime.sentence &&
            existing.resolvedStepId == resolvedStepId;
        final sameKindOnStep =
            existing.resolvedStepId == resolvedStepId &&
            existing.cue.kind == cue.kind &&
            (cue.kind == EduCueKind.circle || cue.kind == EduCueKind.underline);
        if (sameId || replaceTransient || sameKindOnStep) {
          _entries.removeAt(i);
          _retireEntry(existing, fadeMs: reducedMotion ? 0 : 400, vsync: vsync);
          mutated = true;
        }
      }

      // Enforce concurrent mark cap to keep the teacher layer tidy.
      while (_entries.length >= _maxConcurrentCues) {
        _retireEntry(_entries.removeAt(0), fadeMs: 0, vsync: vsync);
        mutated = true;
      }

      final isLaser = cue.kind == EduCueKind.laser;
      final isSentenceTransient = !isLaser && cue.until == EduCueLifetime.sentence;
      // Under reduced motion, skip ephemeral fading lasers and snap other marks immediately.
      if (reducedMotion && isLaser) continue;

      final drawMs = EduBoardMotion.cueDurationFor(cue.kind, reducedMotion: false).inMilliseconds;
      final holdMs = isLaser ? 300 : (isSentenceTransient ? 1800 : 0);
      final fadeMs = isLaser ? 620 : (isSentenceTransient ? EduBoardMotion.cueRetireFade.inMilliseconds : 0);
      final totalMs = drawMs + holdMs + fadeMs;

      AnimationController? anim;
      if (!reducedMotion) {
        final resolvedVsync = vsync ?? _defaultVsync;
        if (resolvedVsync == null) {
          throw StateError(
            'EduBoardCueOverlayNotifier requires a TickerProvider via constructor or applyCues(vsync: ...).',
          );
        }
        anim = AnimationController(
          vsync: resolvedVsync,
          duration: Duration(milliseconds: totalMs > 0 ? totalMs : 1),
        )..addListener(_onCueTick);
      }

      final entry = _ActiveCueEntry(
        cue: cue,
        resolvedStepId: resolvedStepId,
        anim: anim,
        drawMs: drawMs,
        holdMs: holdMs,
        fadeMs: fadeMs,
      );
      _entries.add(entry);
      _showCues = true;
      mutated = true;

      if (anim != null) {
        final controller = anim;
        final future = controller.forward();
        if (isLaser || isSentenceTransient) {
          unawaited(
            future.whenComplete(() {
              if (_disposed || entry.isDisposed) return;
              if (controller.status != AnimationStatus.completed) return;
              if (_entries.remove(entry)) {
                entry.dispose();
                _rebuildCacheAndNotify();
              }
            }),
          );
        }
      }
    }

    if (mutated) {
      _rebuildCacheAndNotify();
    }

    return EduCueApplyResult(
      focusStepId: focusStepId,
      focusStepOrder: focusStepOrder,
      revealSteps: List<EduBoardStep>.unmodifiable(revealSteps),
      cleared: cleared,
    );
  }

  /// Schedules a single cue (e.g. an `atPhrase`-aligned teacher annotation)
  /// to activate after [delayMs] milliseconds.
  ///
  /// Returns a cancel callback for canceling this scheduled cue early.
  /// Calling [clear], [cancelScheduled], or [dispose] cancels all pending timers.
  VoidCallback scheduleTimedCue(
    EduBoardCue cue,
    int delayMs, {
    EduBoardDoc? doc,
    EduBoardDoc Function()? currentDoc,
    String? Function(EduBoardCue cue)? resolveStepId,
    TickerProvider? vsync,
    bool reducedMotion = false,
    VoidCallback? onFired,
    VoidCallback? onDue,
    ValueChanged<EduCueApplyResult>? onApplied,
  }) {
    if (_disposed) return () {};
    void fire() {
      if (_disposed) return;
      // Patches can remove or reorder steps without changing the board ID.
      // Resolve again before mutating either the overlay or the visible range.
      final live = currentDoc?.call() ?? doc;
      if (doc != null && live != null && !identical(doc, live)) {
        final target = cue.resolveStep(doc)?.id;
        if (target == null || cue.resolveStep(live)?.id != target) return;
      }
      if (onDue != null) {
        onDue();
        onFired?.call();
        return;
      }
      final result = applyCues(
        [cue],
        doc: live,
        resolveStepId: resolveStepId,
        vsync: vsync,
        reducedMotion: reducedMotion,
      );
      onApplied?.call(result);
      onFired?.call();
    }

    if (delayMs <= 0) {
      fire();
      return () {};
    }

    late final Timer timer;
    timer = Timer(Duration(milliseconds: delayMs), () {
      _scheduledTimers.remove(timer);
      fire();
    });
    _scheduledTimers.add(timer);
    return () {
      if (timer.isActive) timer.cancel();
      _scheduledTimers.remove(timer);
    };
  }

  /// Cancels all pending timers created by [scheduleTimedCue] without clearing
  /// already-displayed cues.
  void cancelScheduled() {
    for (final timer in _scheduledTimers) {
      timer.cancel();
    }
    _scheduledTimers.clear();
  }

  /// Cancels all pending scheduled cues and retires all active cues.
  ///
  /// With [fadeMs] > 0 (and a usable vsync) the marks fade out softly while the
  /// active count drops to zero synchronously; [immediate] skips the fade.
  void clear({bool notify = true, int fadeMs = 300, bool immediate = false}) {
    final hadEntries = _clearInternal(cancelScheduled: true, fadeMs: immediate ? 0 : fadeMs);
    if (hadEntries) _rebuildCacheAndNotify(notify: notify);
  }

  bool _clearInternal({required bool cancelScheduled, int fadeMs = 0}) {
    if (cancelScheduled) {
      this.cancelScheduled();
    }
    final purgeFading = fadeMs <= 0 && _fading.isNotEmpty;
    if (purgeFading) {
      for (final entry in _fading) {
        entry.dispose();
      }
      _fading.clear();
    }
    if (_entries.isEmpty) return purgeFading;
    final pending = List.of(_entries);
    _entries.clear();
    for (final entry in pending) {
      _retireEntry(entry, fadeMs: fadeMs, vsync: _defaultVsync);
    }
    return true;
  }

  /// Moves an active [entry] out of the active list; fades it over [fadeMs]
  /// when possible, otherwise disposes it at once.
  void _retireEntry(_ActiveCueEntry entry, {required int fadeMs, TickerProvider? vsync}) {
    if (entry.isDisposed) return;
    final resolvedVsync = vsync ?? _defaultVsync;
    if (fadeMs <= 0 || resolvedVsync == null) {
      entry.dispose();
      return;
    }
    entry.anim?.stop();
    final fade = AnimationController(
      vsync: resolvedVsync,
      duration: Duration(milliseconds: fadeMs),
    )..addListener(_onCueTick);
    entry.fadeOutAnim = fade;
    _fading.add(entry);
    unawaited(
      fade.forward().whenComplete(() {
        if (_disposed || entry.isDisposed) return;
        if (_fading.remove(entry)) {
          entry.dispose();
          _rebuildCacheAndNotify();
        }
      }),
    );
  }

  void _onCueTick() {
    if (_disposed) return;
    final next = [for (final entry in _entries) entry.toState()];
    final visible = [for (final entry in _entries) entry.toState(), for (final entry in _fading) entry.toState()];
    final activeUnchanged = _sameCueStates(_cachedStates, next);
    final visibleUnchanged = _sameCueStates(_visibleStates, visible);
    if (activeUnchanged && visibleUnchanged) return;
    _cachedStates = List<EduTeacherCueState>.unmodifiable(next);
    _visibleStates = List<EduTeacherCueState>.unmodifiable(visible);
    _version++;
    notifyListeners();
  }

  void _rebuildCacheAndNotify({bool notify = true}) {
    if (_disposed) return;
    _cachedStates = _entries.isEmpty
        ? const []
        : List<EduTeacherCueState>.unmodifiable([for (final entry in _entries) entry.toState()]);
    _visibleStates = (_entries.isEmpty && _fading.isEmpty)
        ? const []
        : List<EduTeacherCueState>.unmodifiable([
            for (final entry in _entries) entry.toState(),
            for (final entry in _fading) entry.toState(),
          ]);
    _version++;
    if (notify) notifyListeners();
  }

  static bool _sameCueStates(List<EduTeacherCueState> a, List<EduTeacherCueState> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ca = a[i];
      final cb = b[i];
      if (ca.cue.id != cb.cue.id ||
          ca.resolvedStepId != cb.resolvedStepId ||
          ca.progress != cb.progress ||
          ca.opacity != cb.opacity) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _clearInternal(cancelScheduled: true, fadeMs: 0);
    _cachedStates = const [];
    _visibleStates = const [];
    super.dispose();
  }
}

/// Decoupled lecture walkthrough autoplay progress controller.
///
/// Tracks `{active, progress, currentStepId}` with an internal
/// [AnimationController] so only the compact progress indicator on the lecture
/// button repaints at 60fps.
final class EduBoardAutoPlayNotifier extends ChangeNotifier {
  EduBoardAutoPlayNotifier({
    TickerProvider? vsync,
    this.onStepComplete,
  }) : _defaultVsync = vsync;

  final TickerProvider? _defaultVsync;

  /// Optional callback fired when the step progress or watchdog timer completes.
  VoidCallback? onStepComplete;

  AnimationController? _controller;
  TickerProvider? _controllerVsync;
  Timer? _watchdogTimer;

  bool _active = false;
  double _progress = 0.0;
  String? _currentStepId;
  bool _disposed = false;

  bool get active => _active;
  double get progress => _progress;
  String? get currentStepId => _currentStepId;
  bool get isAnimating => _controller?.isAnimating ?? false;

  /// Starts or advances lecture autoplay on [stepId].
  ///
  /// When [startProgress] is true (default), runs the smooth `0.0 -> 1.0`
  /// pacing bar over [duration] and invokes [onStepComplete] on completion.
  void startStep(
    String stepId, {
    Duration duration = const Duration(milliseconds: 3600),
    TickerProvider? vsync,
    bool startProgress = true,
  }) {
    if (_disposed) return;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _active = true;
    _currentStepId = stepId;

    if (!startProgress || duration <= Duration.zero) {
      _controller?.stop();
      _progress = 0.0;
      if (_controller != null) {
        _controller!.value = 0.0;
      }
      notifyListeners();
      return;
    }

    final controller = _ensureController(vsync);
    controller
      ..stop()
      ..duration = duration;
    _progress = 0.0;
    controller.value = 0.0;
    controller.forward();
    notifyListeners();
  }

  /// Pauses the fallback pacing bar while real TTS audio speaks [currentStepId],
  /// optionally arming a safety [watchdogTimeout] (e.g. 45s).
  void pauseForSpeech({Duration? watchdogTimeout}) {
    if (_disposed || !_active) return;
    final wasAnimating = _controller?.isAnimating ?? false;
    _controller?.stop();
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    if (watchdogTimeout != null && watchdogTimeout > Duration.zero) {
      _watchdogTimer = Timer(watchdogTimeout, () {
        _watchdogTimer = null;
        if (_disposed || !_active) return;
        onStepComplete?.call();
      });
    }
    if (wasAnimating) notifyListeners();
  }

  /// Runs a brief completion breath (default 600ms) after real TTS speech ends
  /// cleanly before advancing to the next step.
  void runCompletionBreath({
    Duration duration = const Duration(milliseconds: 600),
    TickerProvider? vsync,
  }) {
    if (_disposed || !_active) return;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    final controller = _ensureController(vsync);
    controller
      ..stop()
      ..duration = duration;
    _progress = 0.0;
    controller.value = 0.0;
    controller.forward();
    notifyListeners();
  }

  /// Directly updates [progress] (`0.0..1.0`) when driven externally.
  void setProgress(double value) {
    if (_disposed) return;
    final clamped = value.clamp(0.0, 1.0);
    if (clamped == _progress) return;
    _progress = clamped;
    notifyListeners();
  }

  /// Stops autoplay and resets `{active: false, progress: 0.0, currentStepId: null}`.
  void stop() {
    if (_disposed) return;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _controller?.stop();
    final changed = _active || _progress != 0.0 || _currentStepId != null;
    _active = false;
    _progress = 0.0;
    _currentStepId = null;
    if (_controller != null) {
      _controller!.value = 0.0;
    }
    if (changed) notifyListeners();
  }

  AnimationController _ensureController(TickerProvider? vsync) {
    final resolved = vsync ?? _defaultVsync;
    if (resolved == null) {
      throw StateError(
        'EduBoardAutoPlayNotifier requires a TickerProvider via constructor or startStep(vsync: ...).',
      );
    }
    if (_controller == null || !identical(_controllerVsync, resolved)) {
      _controller?.dispose();
      _controllerVsync = resolved;
      _controller = AnimationController(
        vsync: resolved,
        duration: const Duration(milliseconds: 3600),
      )
        ..addListener(_onTick)
        ..addStatusListener(_onStatus);
    }
    return _controller!;
  }

  void _onTick() {
    final controller = _controller;
    if (_disposed || controller == null || !_active) return;
    final next = controller.value.clamp(0.0, 1.0);
    if (next == _progress) return;
    _progress = next;
    notifyListeners();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_disposed && _active) {
      onStepComplete?.call();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _controller?.dispose();
    _controller = null;
    _controllerVsync = null;
    super.dispose();
  }
}
