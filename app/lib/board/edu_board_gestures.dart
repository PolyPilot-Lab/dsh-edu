// Pure pointer-stream recognizer for tablet whiteboard editing shortcuts:
// 2-finger tap (undo), 3-finger tap (redo), and stylus double-tap (toggle eraser),
// with palm rejection and pinch-drag mutual exclusion.
// Kept in lib/board/ with zero lib/ui/ or Flutter Widget imports; all timestamps
// are supplied by the caller so recognition is deterministic without timers.

import 'dart:ui' show Offset, PointerDeviceKind;

/// Discrete whiteboard editing shortcuts recognized from raw pointer events.
enum EduBoardEditShortcut { undo, redo, toggleEraser }

final class _PointerTrack {
  _PointerTrack({required this.downPosition, required this.downMs});

  final Offset downPosition;
  final int downMs;
  double maxDisplacement = 0.0;
}

final class _StylusTap {
  const _StylusTap({required this.position, required this.upMs});

  final Offset position;
  final int upMs;
}

/// Deterministic pointer-event tracker for tablet board shortcuts.
///
/// Consumes raw `down` / `move` / `up` / `cancel` calls with caller-provided
/// millisecond timestamps so UI layers can resolve multi-finger undo/redo and
/// stylus double-tap eraser toggle without conflicting with pinch-zoom or palms.
final class EduBoardGestureTracker {
  EduBoardGestureTracker({
    this.tapSlop = 12.0,
    this.maxTapMs = 320,
    this.multiFingerSpreadMs = 140,
    this.doubleTapWindowMs = 340,
    this.doubleTapSlop = 24.0,
  });

  final double tapSlop;
  final int maxTapMs;
  final int multiFingerSpreadMs;
  final int doubleTapWindowMs;
  final double doubleTapSlop;

  final Map<int, _PointerTrack> _activeTouches = <int, _PointerTrack>{};
  final Map<int, _PointerTrack> _activeStyluses = <int, _PointerTrack>{};

  int _peakTouchCount = 0;
  int _totalTouchDowns = 0;
  int _touchFirstDownMs = 0;
  int _touchLastDownMs = 0;
  bool _touchTapInvalidated = false;
  bool _anyTouchExceededSlop = false;
  bool _isPinching = false;

  _StylusTap? _pendingStylusTap;

  /// The most recent stylus up can still become a double-tap.
  bool get hasPendingStylusTap => _pendingStylusTap != null;

  /// Resolving a single tap must not reset a concurrent multi-finger gesture.
  void clearPendingStylusTap() => _pendingStylusTap = null;

  bool isStylusTapCandidate(int pointer, {required int timeMs}) {
    final stylus = _activeStyluses[pointer];
    return stylus != null && _isTap(stylus, timeMs);
  }

  /// True once 2+ touch pointers participated in the current touch cycle and
  /// any touch pointer moved beyond [tapSlop]; resets only when all active
  /// touch pointers lift or cancel.
  bool get isPinching => _isPinching;

  /// True while at least two non-rejected touch pointers are currently down.
  bool get isMultiTouchActive => _activeTouches.length >= 2;

  /// True while at least one primary stylus pointer is currently down.
  bool get stylusActive => _activeStyluses.isNotEmpty;

  void down(int pointer, Offset position, {PointerDeviceKind kind = PointerDeviceKind.touch, int timeMs = 0}) {
    if (kind == PointerDeviceKind.stylus) {
      if (_activeStyluses.containsKey(pointer)) return;
      // Stylus landing preempts any in-flight touch cycle so mixed stylus+touch
      // gestures never resolve as multi-finger shortcuts or leak touch state.
      if (_activeTouches.isNotEmpty) {
        _resetTouchCycle();
      }
      _activeStyluses[pointer] = _PointerTrack(downPosition: position, downMs: timeMs);
      // Decide at down so a distant stroke can start immediately, even if
      // its first few samples stay inside tapSlop.
      if (_pendingStylusTap case final pending?) {
        final interval = timeMs - pending.upMs;
        final dist = (position - pending.position).distance;
        if (_activeStyluses.length > 1 ||
            interval < 0 ||
            interval > doubleTapWindowMs ||
            !dist.isFinite ||
            dist > doubleTapSlop) {
          _pendingStylusTap = null;
        }
      }
      return;
    }

    // Only primary touch pointers participate in multi-finger shortcuts;
    // invertedStylus and non-touch device kinds are ignored completely.
    if (kind != PointerDeviceKind.touch) return;

    // Palm rejection: touch pointers landing during an active stylus stroke
    // are ignored so resting hands never cancel strokes or trigger shortcuts.
    if (stylusActive) return;

    if (_activeTouches.containsKey(pointer)) return;

    if (_activeTouches.isEmpty) {
      _touchFirstDownMs = timeMs;
      _touchLastDownMs = timeMs;
      _peakTouchCount = 0;
      _totalTouchDowns = 0;
      _touchTapInvalidated = false;
      _anyTouchExceededSlop = false;
      _isPinching = false;
    } else {
      _touchLastDownMs = timeMs;
      final spread = _touchLastDownMs - _touchFirstDownMs;
      if (spread < 0 || spread > multiFingerSpreadMs) {
        _touchTapInvalidated = true;
      }
    }

    _activeTouches[pointer] = _PointerTrack(downPosition: position, downMs: timeMs);
    _totalTouchDowns++;
    if (_activeTouches.length > _peakTouchCount) {
      _peakTouchCount = _activeTouches.length;
    }
    if (_peakTouchCount >= 2 && _anyTouchExceededSlop) {
      _isPinching = true;
    }
    // Require all participating fingers to overlap at the peak (no rolling
    // re-taps) and reject 4+ finger touches from firing undo/redo.
    if (_totalTouchDowns != _peakTouchCount || _peakTouchCount > 3) {
      _touchTapInvalidated = true;
    }
  }

  void move(int pointer, Offset position, {int timeMs = 0}) {
    final stylus = _activeStyluses[pointer];
    if (stylus != null) {
      final dist = (position - stylus.downPosition).distance;
      if (!dist.isFinite) {
        stylus.maxDisplacement = double.infinity;
      } else if (dist > stylus.maxDisplacement) {
        stylus.maxDisplacement = dist;
      }
      return;
    }

    // Palm rejection: ignore touch movement while a stylus pointer is active.
    if (stylusActive) return;

    final touch = _activeTouches[pointer];
    if (touch == null) return;

    final dist = (position - touch.downPosition).distance;
    if (!dist.isFinite) {
      touch.maxDisplacement = double.infinity;
      _anyTouchExceededSlop = true;
      _touchTapInvalidated = true;
      if (_peakTouchCount >= 2) {
        _isPinching = true;
      }
      return;
    }
    if (dist > touch.maxDisplacement) {
      touch.maxDisplacement = dist;
    }
    if (dist > tapSlop) {
      _anyTouchExceededSlop = true;
      _touchTapInvalidated = true;
      if (_peakTouchCount >= 2) {
        _isPinching = true;
      }
    }
  }

  void cancel(int pointer) {
    if (_activeStyluses.remove(pointer) != null) {
      _pendingStylusTap = null;
      return;
    }
    if (_activeTouches.remove(pointer) != null) {
      _touchTapInvalidated = true;
      if (_activeTouches.isEmpty) {
        _resetTouchCycle();
      }
    }
  }

  EduBoardEditShortcut? up(int pointer, {int timeMs = 0}) {
    final stylus = _activeStyluses.remove(pointer);
    if (stylus != null) {
      return _finishStylusUp(stylus, timeMs);
    }

    // Palm rejection: ignore touch lifts while a stylus pointer is active.
    if (stylusActive) return null;

    final touch = _activeTouches.remove(pointer);
    if (touch == null) return null;

    final elapsed = timeMs - _touchFirstDownMs;
    if (elapsed < 0 || elapsed > maxTapMs) {
      _touchTapInvalidated = true;
    }
    if (!touch.maxDisplacement.isFinite || touch.maxDisplacement > tapSlop) {
      _touchTapInvalidated = true;
    }

    // Multi-finger shortcuts fire once only when the final active touch lifts.
    if (_activeTouches.isNotEmpty) {
      return null;
    }

    final validTap =
        !_touchTapInvalidated &&
        !_anyTouchExceededSlop &&
        _totalTouchDowns == _peakTouchCount &&
        (_peakTouchCount == 2 || _peakTouchCount == 3);
    final peak = _peakTouchCount;
    _resetTouchCycle();

    if (!validTap) return null;
    return peak == 2 ? EduBoardEditShortcut.undo : EduBoardEditShortcut.redo;
  }

  void reset() {
    _activeStyluses.clear();
    _pendingStylusTap = null;
    _resetTouchCycle();
  }

  bool _isTap(_PointerTrack stylus, int timeMs) {
    final duration = timeMs - stylus.downMs;
    return stylus.maxDisplacement.isFinite &&
        stylus.maxDisplacement <= tapSlop &&
        duration >= 0 &&
        duration <= maxTapMs;
  }

  EduBoardEditShortcut? _finishStylusUp(_PointerTrack stylus, int timeMs) {
    if (_activeStyluses.isNotEmpty || !_isTap(stylus, timeMs)) {
      _pendingStylusTap = null;
      return null;
    }

    if (_pendingStylusTap != null) {
      _pendingStylusTap = null;
      return EduBoardEditShortcut.toggleEraser;
    }

    _pendingStylusTap = _StylusTap(position: stylus.downPosition, upMs: timeMs);
    return null;
  }

  void _resetTouchCycle() {
    _activeTouches.clear();
    _peakTouchCount = 0;
    _totalTouchDowns = 0;
    _touchFirstDownMs = 0;
    _touchLastDownMs = 0;
    _touchTapInvalidated = false;
    _anyTouchExceededSlop = false;
    _isPinching = false;
  }
}
