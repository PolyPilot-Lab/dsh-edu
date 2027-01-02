import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../../performance/refresh_rate.dart';

/// The painter listens to the clock directly. Pointer events only update its
/// target, so they never rebuild the controls or intercept taps.
///
/// Registers a [PassiveMotionHandle] whenever the clock is ticking so ambient
/// glow motion never pins 120 Hz via [RefreshRateService]. When [ambientDrift]
/// is false (touch/stylus devices or Skia backends), the clock stays stopped
/// while idle and wakes only during active pointer hover, stopping again once
/// the hover weight settles back to zero.
class GlowMotion {
  GlowMotion({required TickerProvider vsync, required int seconds, this._ambientDrift = true})
    : clock = AnimationController(
        vsync: vsync,
        duration: Duration(seconds: seconds),
      ) {
    clock.addListener(_advance);
  }

  static const _settleEpsilon = 0.002;
  static const _hoverIdle = Duration(seconds: 1);

  final AnimationController clock;
  final PassiveMotionHandle _passive = PassiveMotionHandle();
  bool _enabled = false;
  bool _ambientDrift;
  Offset? _target;
  Offset _pointer = Offset.zero;
  double _weight = 0;
  Duration _previous = Duration.zero;
  Duration _lastHover = Duration.zero;

  /// Whether glow motion is enabled for ambient drift and/or pointer hover.
  bool get isEnabled => _enabled;

  void setActive(bool active, {bool? ambientDrift}) {
    final nextDrift = ambientDrift ?? _ambientDrift;
    if (active == _enabled && nextDrift == _ambientDrift) return;
    _enabled = active;
    _ambientDrift = nextDrift;
    if (!active) {
      if (clock.isAnimating) clock.stop();
      _passive.setActive(false);
      _target = null;
      _weight = 0;
      return;
    }
    if (_ambientDrift || _target != null || _weight > _settleEpsilon) {
      _startClock();
    } else {
      _weight = 0;
      if (clock.isAnimating) clock.stop();
      _passive.setActive(false);
    }
  }

  void _startClock() {
    if (!clock.isAnimating) {
      _previous = Duration.zero;
      clock.repeat();
    }
    _passive.setActive(true);
  }

  void _setHoverTarget(Offset target) {
    _target = target;
    if (_enabled) _startClock();
    _lastHover = _previous;
  }

  void _clearHoverTarget() {
    _target = null;
  }

  void _advance() {
    final now = clock.lastElapsedDuration ?? Duration.zero;
    final deltaUs = math.max(0, (now - _previous).inMicroseconds);
    final step = 1 - math.exp(-deltaUs / 145000);
    _previous = now;
    // A stationary mouse on a full-window backdrop may never send an exit.
    if (!_ambientDrift && now - _lastHover >= _hoverIdle) _clearHoverTarget();
    final target = _target;
    if (target != null) {
      _pointer = _weight < 0.01 ? target : Offset.lerp(_pointer, target, step)!;
    }
    _weight += ((target == null ? 0 : 1) - _weight) * step;
    if (!_ambientDrift && target == null && _weight < _settleEpsilon) {
      _weight = 0;
      clock.stop();
      _passive.setActive(false);
    }
  }

  /// A smoothed position in the full backdrop, shared with clipped bands.
  Offset pointerIn(Size size) => Offset(_pointer.dx * size.width, _pointer.dy * size.height);
  double get proximity => _weight;

  Offset follow(Offset origin, Size size, double strength) {
    return Offset.lerp(origin, pointerIn(size), _weight * strength)!;
  }

  void dispose() {
    _enabled = false;
    _passive.dispose();
    clock.dispose();
  }

  static Widget track(GlowMotion? motion, Widget child) {
    // Hover events bubble through buttons, even when a nested MouseRegion is opaque.
    return Builder(
      builder: (context) {
        void hover(Offset position) {
          final size = context.size;
          if (motion == null || !motion.isEnabled || size == null || size.isEmpty) return;
          motion._setHoverTarget(Offset(position.dx / size.width, position.dy / size.height));
        }

        return MouseRegion(
          opaque: false,
          onExit: motion == null
              ? null
              : (event) {
                  if (event.kind == PointerDeviceKind.mouse) motion._clearHoverTarget();
                },
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: motion == null
                ? null
                : (event) {
                    // Only track true mouse hover; stylus/Magic-Pencil hover on tablets must
                    // never wake ambient glow tickers or bypass BambooShadow's static cache.
                    if (event.kind == PointerDeviceKind.mouse) hover(event.localPosition);
                  },
            child: child,
          ),
        );
      },
    );
  }
}
