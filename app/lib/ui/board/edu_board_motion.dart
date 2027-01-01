// Centralized whiteboard motion tokens, distance-adaptive camera timing, and
// reduced-motion helpers extending [AppMotion] for DSH-EDU's infinite board.
//
// Adheres strictly to `.agents/skills/flutter-motion/SKILL.md`:
// - Calm, short, interruptible, zero-bounce on reading surfaces.
// - Never scale(0) on entrances (all scale starts >= 0.94).
// - Never easeIn on entrances; never overshoot SpringCurve on Opacity.
// - Every duration resolves via [AppMotion.of] / [AppMotion.reduced] to zero
//   when animations are disabled.

import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../../board/edu_board_cue.dart';
import '../theme/motion.dart';

/// Whiteboard-specific motion tokens building on [AppMotion].
abstract final class EduBoardMotion {
  // ── Feedback & Micro-Interaction Durations ─────────────────────────────────

  /// Tool button press, swatch tap, weight dot selection, live waveform bar EMA.
  static const boardMicro = AppMotion.press;

  /// Floating HUD pill / lasso action bar / LIFO resume chip entrance.
  static const hudIn = AppMotion.quick;

  /// Floating HUD pill exit (faster than entrance).
  static const hudOut = Duration(milliseconds: 120);

  /// Compact undo / redo / eraser-toggle gesture toast enter, hold, and exit.
  static const toastIn = Duration(milliseconds: 120);
  static const toastHold = Duration(milliseconds: 900);
  static const toastOut = Duration(milliseconds: 120);

  /// Voice dock waveform bar smoothing window.
  static const waveBarSmooth = AppMotion.press;

  // ── Card, Surface & Chrome Transition Durations ────────────────────────────

  /// Full cycle of the stationary pen's contact halo.
  static const nibPulse = Duration(seconds: 2);

  /// New step card entrance (opacity `0 -> 1` + `8dp` vertical rise).
  static const cardEnter = AppMotion.standard;

  /// Active step left marker accent bar thickness transition.
  static const cardAccentShift = AppMotion.quick;

  /// Whiteboard <-> Grid Paper <-> Chalkboard surface polarity crossfade.
  static const surfaceCrossfade = AppMotion.standard;

  /// Top & bottom chrome exit when entering tablet handwriting focus mode.
  static const focusChromeExit = AppMotion.quick;

  /// Floating side pen-case slide-in when entering tablet handwriting focus mode.
  static const penCaseSlide = AppMotion.standard;

  /// Side pen-case left <-> right hand flip glide.
  static const penCaseFlip = AppMotion.collapse;

  /// Split-pane (80/20 <-> 100%) and layout pane transitions.
  static const paneTransition = AppMotion.emphasized;

  // ── Ink, Eraser & Circle-to-Ask Lasso Durations ────────────────────────────

  /// Swept-erased stroke ghost dissolve (`0.55 -> 0.0` opacity, `1.0 -> 1.02` pop).
  static const int eraseDissolveMs = 140;
  static const eraseDissolve = Duration(milliseconds: eraseDissolveMs);

  /// Freehand lasso stroke -> 48-point superellipse tightening morph.
  static const lassoMorph = Duration(milliseconds: 320);

  // ── Camera Glide Bounds & PP Board Curve ───────────────────────────────────

  /// Intra-column camera follow glide lower bound (`340ms`).
  static const cameraGlideMin = Duration(milliseconds: 340);

  /// Cross-column / overview-fit camera glide upper bound (`520ms`).
  static const cameraGlideMax = Duration(milliseconds: 520);

  /// Signature whiteboard camera glide curve (`cubic-bezier(0.22, 1, 0.36, 1)`):
  /// swift initial travel with a long, calm settle and zero overshoot.
  static const cameraGlideCurve = Cubic(0.22, 1.0, 0.36, 1.0);

  // ── Teacher Dynamic Cue Durations ──────────────────────────────────────────

  /// Soft amber spotlight halo entrance (`260ms`).
  static const cueSpotlight = Duration(milliseconds: 260);

  /// Hand-drawn wave underline (`450ms`).
  static const cueUnderline = Duration(milliseconds: 450);

  /// Line-by-line highlighter band draw (`380ms`) & multi-line stagger (`260ms`).
  static const cueUnderlineLine = Duration(milliseconds: 380);
  static const cueUnderlineStagger = Duration(milliseconds: 260);

  /// Two-stroke deliberate X mistake strike-through (`520ms`).
  static const cueCross = Duration(milliseconds: 520);

  /// Curved callout arrow (`580ms`).
  static const cueArrow = Duration(milliseconds: 580);

  /// Wobbly hand-drawn ellipse / capsule circle (`600ms`).
  static const cueCircle = Duration(milliseconds: 600);

  /// Curved dashed connector linking formula fragment to diagram (`700ms`).
  static const cueLink = Duration(milliseconds: 700);

  /// Ephemeral crimson laser pointer sweep (`880ms`).
  static const cueLaser = Duration(milliseconds: 880);

  /// Optical persistence spans 180/880 ≈ 0.205 of [cueLaser]. Under reduced
  /// motion [of] resolves both to zero and the overlay skips the laser.
  static const cueLaserAfterglow = Duration(milliseconds: 180);

  /// Graceful retire fade-out when a sentence ends or a mark is replaced (`400ms`).
  static const cueRetireFade = Duration(milliseconds: 400);

  /// Clear-all active teacher cues fade (`300ms`).
  static const cueClearFade = Duration(milliseconds: 300);

  /// Equation-link jump highlight flash (`1800ms`).
  static const eqFlash = Duration(milliseconds: 1800);

  // ── Spatial & Geometric Motion Constants ───────────────────────────────────

  /// Vertical rise distance (dp) for step card & HUD entrances.
  static const cardEnterRise = AppMotion.rise;

  /// Spotlight subtle scale entrance start (`0.97 -> 1.0`, never `scale(0)`).
  static const spotlightEnterScale = 0.97;

  /// Fluid-mode floating pill scale start (`0.96 -> 1.0`, never `scale(0)`).
  static const hudEnterScale = 0.96;

  /// Side pen-case edge slide distance (dp).
  static const penCaseSlideOffset = 24.0;

  /// Compact gesture toast vertical slide distance (dp).
  static const toastSlideOffset = 4.0;

  /// Maximum elastic pinch overscale margin (±12% past `minZoom` / `maxZoom`).
  static const pinchRubberBandFraction = 0.12;

  // ── Monotonic & Non-Overshooting Curves ────────────────────────────────────

  static const cardEnterCurve = AppMotion.enter;
  static const surfaceCrossfadeCurve = AppMotion.std;
  static const lassoMorphCurve = AppMotion.enter;
  static const eraseDissolveCurve = AppMotion.exit;
  static const cueDrawCurve = Curves.easeOutCubic;
  static const cueRetireCurve = Curves.easeOut;
  static const focusChromeExitCurve = AppMotion.exit;
  static const penCaseSlideCurve = AppMotion.enter;
  static const penCaseFlipCurve = AppMotion.glide;
  static const toastInCurve = AppMotion.enter;
  static const toastOutCurve = AppMotion.exit;
  static const paneCurve = AppMotion.glide;

  // ── Accessibility & Adaptive Timing Helpers ────────────────────────────────

  /// Whether system or app accessibility disables animations.
  static bool reduced(BuildContext context) => AppMotion.reduced(context);

  /// Whether fluid motion is active (always false when [reduced] is true).
  static bool fluid(BuildContext context) => AppMotion.fluid(context);

  /// Resolves [duration] respecting [AppMotion.reduced].
  static Duration of(BuildContext context, Duration duration) => AppMotion.of(context, duration);

  /// Scales camera glide duration by screen travel distance [px], clamped to
  /// `340ms..520ms` (`<= 120px -> 340ms`, `>= 900px -> 520ms`).
  ///
  /// Returns [Duration.zero] immediately when [reducedMotion] is true or
  /// [context] has reduced motion enabled.
  static Duration cameraDurationForDistance(
    double px, {
    BuildContext? context,
    bool reducedMotion = false,
  }) {
    if (reducedMotion || (context != null && AppMotion.reduced(context))) {
      return Duration.zero;
    }
    final dist = px.isFinite ? px.abs() : 0.0;
    const minDist = 120.0;
    const maxDist = 900.0;
    final t = ((dist - minDist) / (maxDist - minDist)).clamp(0.0, 1.0);
    final minMs = cameraGlideMin.inMilliseconds;
    final maxMs = cameraGlideMax.inMilliseconds;
    final ms = (minMs + (maxMs - minMs) * t).round().clamp(minMs, maxMs);
    return Duration(milliseconds: ms);
  }

  /// Resolves the draw duration for a teacher [EduCueKind], honoring
  /// [reducedMotion] and [context] accessibility settings.
  static Duration cueDurationFor(
    EduCueKind kind, {
    BuildContext? context,
    bool reducedMotion = false,
  }) {
    if (reducedMotion || (context != null && AppMotion.reduced(context))) {
      return Duration.zero;
    }
    return switch (kind) {
      EduCueKind.spotlight => cueSpotlight,
      EduCueKind.circle => cueCircle,
      EduCueKind.underline => cueUnderline,
      EduCueKind.arrow => cueArrow,
      EduCueKind.cross => cueCross,
      EduCueKind.link => cueLink,
      EduCueKind.laser => cueLaser,
      EduCueKind.clear => cueClearFade,
      EduCueKind.focus => Duration.zero,
    };
  }

  /// Applies soft elastic resistance (`AppMotion.rubberBand`, ±12% max margin)
  /// when pinch-zooming past [minZoom] or [maxZoom]. Hard-clamps directly when
  /// [reducedMotion] is true.
  static double rubberBandZoom(
    double rawZoom, {
    required double minZoom,
    required double maxZoom,
    bool reducedMotion = false,
  }) {
    if (!rawZoom.isFinite) return minZoom;
    if (reducedMotion || minZoom >= maxZoom) {
      return rawZoom.clamp(minZoom, maxZoom).toDouble();
    }
    if (rawZoom < minZoom) {
      final limit = minZoom * pinchRubberBandFraction;
      final excess = minZoom - rawZoom;
      return math.max(minZoom * 0.5, minZoom - AppMotion.rubberBand(excess, limit: limit));
    }
    if (rawZoom > maxZoom) {
      final limit = maxZoom * pinchRubberBandFraction;
      final excess = rawZoom - maxZoom;
      return maxZoom + AppMotion.rubberBand(excess, limit: limit);
    }
    return rawZoom;
  }

  /// Critically damped settle spring (zero bounce) for snapping an overscaled
  /// pinch zoom cleanly back to `[minZoom, maxZoom]`.
  static SpringSimulation settleZoom(double from, double to, {double velocity = 0.0}) {
    final extent = math.max(0.05, (to - from).abs());
    return AppMotion.settle(
      AppMotion.layoutSpring,
      from,
      to,
      velocity,
      landing: true,
      extent: extent,
    );
  }
}
