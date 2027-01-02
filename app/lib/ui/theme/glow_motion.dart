import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The painter listens to the clock directly. Pointer events only update its
/// target, so they never rebuild the controls or intercept taps.
class GlowMotion {
  GlowMotion({required TickerProvider vsync, required int seconds})
    : clock = AnimationController(
        vsync: vsync,
        duration: Duration(seconds: seconds),
      ) {
    clock.addListener(_advance);
  }

  final AnimationController clock;
  Offset? _target;
  Offset _pointer = Offset.zero;
  double _weight = 0;
  Duration _previous = Duration.zero;

  void setActive(bool active) {
    if (active == clock.isAnimating) return;
    if (active) {
      _previous = Duration.zero;
      clock.repeat();
    } else {
      clock.stop();
      _target = null;
      _weight = 0;
    }
  }

  void _advance() {
    final now = clock.lastElapsedDuration ?? Duration.zero;
    final step = 1 - math.exp(-(now - _previous).inMicroseconds / 145000);
    _previous = now;
    final target = _target;
    if (target != null) {
      _pointer = _weight < 0.01 ? target : Offset.lerp(_pointer, target, step)!;
    }
    _weight += ((target == null ? 0 : 1) - _weight) * step;
  }

  /// A smoothed position in the full backdrop, shared with clipped bands.
  Offset pointerIn(Size size) => Offset(_pointer.dx * size.width, _pointer.dy * size.height);
  double get proximity => _weight;

  Offset follow(Offset origin, Size size, double strength) {
    return Offset.lerp(origin, pointerIn(size), _weight * strength)!;
  }

  void dispose() => clock.dispose();

  static Widget track(GlowMotion? motion, Widget child) {
    // Hover events bubble through buttons, even when a nested MouseRegion is opaque.
    return Builder(
      builder: (context) {
        void hover(Offset position) {
          final size = context.size;
          if (motion == null || size == null || size.isEmpty) return;
          motion._target = Offset(position.dx / size.width, position.dy / size.height);
        }

        return MouseRegion(
          opaque: false,
          onExit: motion == null ? null : (_) => motion._target = null,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerHover: motion == null ? null : (event) => hover(event.localPosition),
            child: child,
          ),
        );
      },
    );
  }
}
