// Hand-drawn highlighter brush backdrop that sweeps behind a whiteboard step title.
// Driven by an external progress value (no internal Ticker) so card animations share
// a single clock and remain deterministic under reduced-motion and unit tests.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/motion.dart';

/// Paints a left-to-right hand-drawn highlighter wash behind [child] without
/// altering [child]'s layout box.
class EduBoardTitleBrush extends StatelessWidget {
  const EduBoardTitleBrush({
    super.key,
    required this.progress,
    required this.child,
    required this.color,
    this.chalk = false,
  });

  /// Sweep progress in `0.0..1.0`. Values `<= 0.001` draw nothing; `>= 0.999` fill fully.
  final double progress;

  /// Title widget rendered above the brush stroke.
  final Widget child;

  /// Base highlighter tint (for example warm yellow or pale violet).
  final Color color;

  /// Uses softer chalkboard chalk translucency instead of dry-erase marker opacity.
  final bool chalk;

  @override
  Widget build(BuildContext context) {
    final safeProgress = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;
    final effectiveProgress = AppMotion.reduced(context) ? 1.0 : safeProgress;

    // Positioned.fill keeps the brush strictly out of Stack's sizing pass so title
    // layout never shifts as progress animates, while Clip.none allows a 1-2px
    // organic bleed past the text bounds.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: EduBoardTitleBrushPainter(progress: effectiveProgress, color: color, chalk: chalk),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Custom painter for [EduBoardTitleBrush], exposed for direct canvas testing.
class EduBoardTitleBrushPainter extends CustomPainter {
  const EduBoardTitleBrushPainter({required this.progress, required this.color, this.chalk = false});

  final double progress;
  final Color color;
  final bool chalk;

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isFinite || progress <= 0.001 || size.isEmpty) return;

    final p = progress >= 0.999 ? 1.0 : progress.clamp(0.0, 1.0);
    final sweepWidth = size.width * p;
    if (sweepWidth <= 0.5) return;

    // Dark chalkboard uses a slimmer bottom-third glow (0.58..0.96) so pale chalk
    // glyphs stay crisp, while light boards keep a fuller warm highlighter band.
    final primaryAlpha = chalk ? 0.30 : 0.46;
    final secondaryAlpha = chalk ? 0.08 : 0.14;

    final primaryPaint = Paint()
      ..color = color.withValues(alpha: primaryAlpha)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final secondaryPaint = Paint()
      ..color = color.withValues(alpha: secondaryAlpha)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawPath(primaryPathFor(size, p), primaryPaint);

    // A slightly narrower, phase-shifted second pass mimics uneven marker/chalk density
    // without introducing randomness that would break deterministic rendering.
    final secondaryPath = _buildRibbonPath(
      size: size,
      progress: p,
      topRatioLeft: chalk ? 0.66 : 0.34,
      bottomRatioLeft: chalk ? 0.93 : 0.92,
      slantRatio: chalk ? 0.03 : 0.05,
      verticalOverflow: chalk ? 0.4 : 0.8,
      wavePhase: 2.1,
    );
    canvas.drawPath(secondaryPath, secondaryPaint);
  }

  /// Builds the primary brush ribbon geometry for [size] at normalized progress [p].
  @visibleForTesting
  Path primaryPathFor(Size size, [double? p]) {
    final clamped = (p ?? progress).clamp(0.0, 1.0);
    return _buildRibbonPath(
      size: size,
      progress: clamped,
      topRatioLeft: chalk ? 0.58 : 0.22,
      bottomRatioLeft: chalk ? 0.96 : 0.98,
      slantRatio: chalk ? 0.04 : 0.07,
      verticalOverflow: chalk ? 0.8 : 1.5,
      wavePhase: 0.4,
    );
  }

  /// Evaluates a ribbon along normalized full-width coordinates `u in [0, progress]`
  /// so already-painted ink stays stationary while the right nib advances smoothly.
  static Path _buildRibbonPath({
    required Size size,
    required double progress,
    required double topRatioLeft,
    required double bottomRatioLeft,
    required double slantRatio,
    required double verticalOverflow,
    required double wavePhase,
  }) {
    final fullW = size.width;
    final h = size.height;
    final w = fullW * progress;
    // Scale vertical undulation with band thickness so slimmer chalk highlights stay sleek.
    final bandHeight = (bottomRatioLeft - topRatioLeft) * h;
    final waveAmp = (bandHeight / 18.0).clamp(0.2, 1.4) * 1.25;
    final overflow = math.min(verticalOverflow, h * 0.12);
    final capRadius = math.min(3.0, math.min(w * 0.25, h * 0.18));
    final nibSlant = math.min(2.0, w * 0.15);

    double topY(double u) {
      final base = h * (topRatioLeft - slantRatio * u) - overflow * 0.4;
      final ripple = math.sin(u * math.pi * 2.1 + wavePhase) * waveAmp;
      return base + ripple;
    }

    double botY(double u) {
      final base = h * (bottomRatioLeft - slantRatio * u) + overflow;
      final ripple = math.sin(u * math.pi * 1.8 + wavePhase + 1.3) * waveAmp;
      return math.max(topY(u) + 1.5, base - ripple);
    }

    const segments = 8;
    final topPts = <Offset>[];
    final botPts = <Offset>[];
    for (var i = 0; i <= segments; i++) {
      final frac = i / segments;
      final u = progress * frac;
      final x = fullW * u;
      topPts.add(Offset(x + nibSlant * (1 - 2 * frac) * 0.35 + nibSlant * 0.5, topY(u)));
      botPts.add(Offset(x - nibSlant * 0.5, botY(u)));
    }

    final path = Path()..moveTo(topPts.first.dx, topPts.first.dy);
    for (var i = 1; i < topPts.length; i++) {
      final prev = topPts[i - 1];
      final curr = topPts[i];
      final mid = Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(topPts.last.dx, topPts.last.dy);

    // Rounded chisel right cap at the moving leading edge.
    final rightMidY = (topPts.last.dy + botPts.last.dy) * 0.5;
    path.quadraticBezierTo(
      math.max(topPts.last.dx, botPts.last.dx) + capRadius,
      rightMidY,
      botPts.last.dx,
      botPts.last.dy,
    );

    for (var i = botPts.length - 2; i >= 0; i--) {
      final prev = botPts[i + 1];
      final curr = botPts[i];
      final mid = Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(botPts.first.dx, botPts.first.dy);

    // Rounded chisel left cap anchored at the start of the title.
    final leftMidY = (topPts.first.dy + botPts.first.dy) * 0.5;
    path.quadraticBezierTo(
      math.min(topPts.first.dx, botPts.first.dx) - capRadius,
      leftMidY,
      topPts.first.dx,
      topPts.first.dy,
    );
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant EduBoardTitleBrushPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color || oldDelegate.chalk != chalk;
}
