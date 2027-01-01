// Zoom-invariant Academic Studio Vector Paper Background Painter & Selector.
//
// Renders 5 crisp procedural study surfaces (plain warm ivory, dot grid,
// coordinate graph grid, Cornell notes, and matte slate chalkboard) at any
// zoom level (0.2x..8x) with adaptive LOD subdivision/fading and zero bitmap
// assets, paired with a compact light/dark-safe Academic Studio style picker.

import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import '../edu/edu_studio_tokens.dart';

/// Five authentic Academic Studio procedural paper & board study surfaces.
enum EduPaperStyle {
  plain('纯纸', 'plain'),
  dotGrid('点阵', 'dot_grid'),
  graphGrid('方格', 'graph_grid'),
  cornell('康奈尔', 'cornell'),
  chalkboard('黑板', 'chalkboard');

  const EduPaperStyle(this.label, this.wireName);

  /// Short Simplified Chinese studio label.
  final String label;

  /// Stable serialized wire token.
  final String wireName;

  /// Whether this surface is inherently dark regardless of host theme brightness.
  bool get isDarkSurface => this == EduPaperStyle.chalkboard;

  /// Parses serialized tokens (accepts snake_case, camelCase, and legacy aliases).
  static EduPaperStyle parse(Object? raw) => switch (raw) {
    'dot_grid' || 'dotGrid' || 'dot' => EduPaperStyle.dotGrid,
    'graph_grid' || 'graphGrid' || 'graph' || 'gridPaper' => EduPaperStyle.graphGrid,
    'cornell' || 'cornellNotes' => EduPaperStyle.cornell,
    'chalkboard' || 'slate_chalk' || 'slateChalk' => EduPaperStyle.chalkboard,
    _ => EduPaperStyle.plain,
  };
}

/// Resolved vector paper palette aligned with [EduStudioPalette].
@immutable
final class EduPaperSurfacePalette {
  const EduPaperSurfacePalette({
    required this.base,
    required this.baseBottom,
    required this.minorMark,
    required this.majorMark,
    required this.subMark,
    required this.marginRule,
    required this.accentWash,
    required this.vignetteEdge,
  });

  final Color base;
  final Color baseBottom;
  final Color minorMark;
  final Color majorMark;
  final Color subMark;
  final Color marginRule;
  final Color accentWash;
  final Color vignetteEdge;

  /// Resolves harmonious Academic Studio colors for [style] and [brightness].
  factory EduPaperSurfacePalette.resolve(EduPaperStyle style, Brightness brightness) {
    if (style == EduPaperStyle.chalkboard) {
      return const EduPaperSurfacePalette(
        base: Color(0xFF172721),
        baseBottom: Color(0xFF101C18),
        minorMark: Color(0xFF334E44),
        majorMark: Color(0xFF47695C),
        subMark: Color(0xFF263C34),
        marginRule: Color(0xFFE59888),
        accentWash: Color(0xFF78CFA3),
        vignetteEdge: Color(0xFF0A120F),
      );
    }

    final dark = brightness == Brightness.dark;
    final studio = EduStudioPalette.forBrightness(brightness);

    return switch (style) {
      EduPaperStyle.plain => EduPaperSurfacePalette(
        base: studio.canvas,
        baseBottom: studio.canvasBottom,
        minorMark: studio.hairline,
        majorMark: studio.outline,
        subMark: studio.hairline,
        marginRule: studio.teacherRed,
        accentWash: studio.accent,
        vignetteEdge: dark ? const Color(0xFF0B110F) : const Color(0xFFEAE3D5),
      ),
      EduPaperStyle.dotGrid => EduPaperSurfacePalette(
        base: studio.canvas,
        baseBottom: studio.canvasBottom,
        minorMark: dark ? const Color(0xFF3E564C) : const Color(0xFFB7B0A1),
        majorMark: dark ? const Color(0xFF5D7F70) : const Color(0xFF8C8474),
        subMark: dark ? const Color(0xFF2B3E36) : const Color(0xFFD6D0C3),
        marginRule: studio.teacherRed,
        accentWash: studio.accent,
        vignetteEdge: studio.canvasBottom,
      ),
      EduPaperStyle.graphGrid => EduPaperSurfacePalette(
        base: studio.canvas,
        baseBottom: studio.canvasBottom,
        minorMark: dark ? const Color(0xFF22352E) : const Color(0xFFD8E4E8),
        majorMark: dark ? const Color(0xFF324F44) : const Color(0xFFB2CAD4),
        subMark: dark ? const Color(0xFF1A2923) : const Color(0xFFE8EFEF),
        marginRule: studio.accent,
        accentWash: studio.accent,
        vignetteEdge: studio.canvasBottom,
      ),
      EduPaperStyle.cornell => EduPaperSurfacePalette(
        base: studio.canvas,
        baseBottom: studio.canvasBottom,
        minorMark: dark ? const Color(0xFF253730) : const Color(0xFFE2DDD1),
        majorMark: dark ? const Color(0xFF354F44) : const Color(0xFFCFC8B8),
        subMark: dark ? const Color(0xFF1C2B25) : const Color(0xFFECE8DE),
        marginRule: dark ? const Color(0xFFD97366) : const Color(0xFFC95A4C),
        accentWash: studio.accent,
        vignetteEdge: studio.canvasBottom,
      ),
      EduPaperStyle.chalkboard => throw StateError('Handled above'),
    };
  }
}

/// World-transform-aware, zoom-invariant vector background painter for study boards.
///
/// Maps world coordinates via `screen = pan + world * zoom`. Automatically fades
/// minor divisions when zoomed far out (`zoom < 0.45`) and reveals subtle
/// half-cell subdivisions when zoomed far in (`zoom > 2.5`), keeping strokes
/// crisp at every scale without bitmap textures.
class EduPaperBackgroundPainter extends CustomPainter {
  const EduPaperBackgroundPainter({
    required this.pan,
    required this.zoom,
    required this.style,
    required this.brightness,
    this.gridSpacing = 28.0,
  });

  final Offset pan;
  final double zoom;
  final EduPaperStyle style;
  final Brightness brightness;
  final double gridSpacing;

  static const int _majorCells = 5;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || !size.width.isFinite || !size.height.isFinite) {
      return;
    }

    final safeZoom = zoom.isFinite ? zoom.clamp(0.15, 12.0) : 1.0;
    final safeSpacing = gridSpacing.isFinite && gridSpacing > 2.0 ? gridSpacing : 28.0;
    final safePan = Offset(pan.dx.isFinite ? pan.dx : 0.0, pan.dy.isFinite ? pan.dy : 0.0);
    final colors = EduPaperSurfacePalette.resolve(style, brightness);
    final bounds = Offset.zero & size;

    // 1. Base studio paper / matte slate gradient wash.
    final bgShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [colors.base, colors.baseBottom],
    ).createShader(bounds);
    canvas.drawRect(bounds, Paint()..shader = bgShader);

    // 2. Style-specific vector geometry.
    switch (style) {
      case EduPaperStyle.plain:
        _paintPlainPaper(canvas, size, colors);
      case EduPaperStyle.dotGrid:
        _paintDotGrid(canvas, size, safePan, safeZoom, safeSpacing, colors);
      case EduPaperStyle.graphGrid:
        _paintGraphGrid(canvas, size, safePan, safeZoom, safeSpacing, colors);
      case EduPaperStyle.cornell:
        _paintCornellNotes(canvas, size, safePan, safeZoom, safeSpacing, colors);
      case EduPaperStyle.chalkboard:
        _paintChalkboard(canvas, size, safePan, safeZoom, safeSpacing, colors);
    }
  }

  void _paintPlainPaper(Canvas canvas, Size size, EduPaperSurfacePalette colors) {
    // Ultra-calm archival paper warmth vignette (pure vector gradient).
    final vignette = RadialGradient(
      center: Alignment.center,
      radius: 0.95,
      colors: [
        Colors.transparent,
        colors.vignetteEdge.withValues(alpha: brightness == Brightness.dark ? 0.22 : 0.16),
      ],
      stops: const [0.62, 1.0],
    ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..shader = vignette);
  }

  void _paintDotGrid(
    Canvas canvas,
    Size size,
    Offset pan,
    double zoom,
    double spacing,
    EduPaperSurfacePalette colors,
  ) {
    final baseStep = spacing * zoom;
    final majorStep = _effectiveMajorStep(baseStep);

    // Adaptive LOD: fade minor dots smoothly when zoomed far out (zoom < 0.45).
    final minorFade = _minorFadeForZoom(zoom);
    // Adaptive LOD: fade in half-step precision dots when zoomed far in (zoom > 2.5).
    final subFade = _subFadeForZoom(zoom);

    if (subFade > 0.02) {
      final subStep = baseStep * 0.5;
      if (subStep >= 14.0) {
        final subPts = _collectGridPoints(size, pan, subStep);
        if (subPts.isNotEmpty) {
          canvas.drawPoints(
            PointMode.points,
            subPts,
            Paint()
              ..color = colors.subMark.withValues(alpha: 0.72 * subFade)
              ..strokeCap = StrokeCap.round
              ..strokeWidth = 1.45,
          );
        }
      }
    }

    if (minorFade > 0.02 && baseStep >= 7.5) {
      final minorPts = _collectGridPoints(size, pan, baseStep);
      if (minorPts.isNotEmpty) {
        canvas.drawPoints(
          PointMode.points,
          minorPts,
          Paint()
            ..color = colors.minorMark.withValues(alpha: 0.88 * minorFade)
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.1,
        );
      }
    }

    // Crisp major anchor dots at every 5th grid cell.
    final majorPts = _collectGridPoints(size, pan, majorStep);
    if (majorPts.isNotEmpty) {
      canvas.drawPoints(
        PointMode.points,
        majorPts,
        Paint()
          ..color = colors.majorMark.withValues(alpha: 0.92)
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2.8,
      );
    }
  }

  void _paintGraphGrid(
    Canvas canvas,
    Size size,
    Offset pan,
    double zoom,
    double spacing,
    EduPaperSurfacePalette colors,
  ) {
    final baseStep = spacing * zoom;
    final majorStep = _effectiveMajorStep(baseStep);
    final minorFade = _minorFadeForZoom(zoom);
    final subFade = _subFadeForZoom(zoom);

    // 1. Adaptive fine subdivision grid when zoomed far in (zoom > 2.5).
    if (subFade > 0.02) {
      final subStep = zoom > 5.0 ? baseStep * 0.25 : baseStep * 0.5;
      if (subStep >= 12.0) {
        _drawOrthogonalLines(
          canvas,
          size,
          pan,
          subStep,
          Paint()
            ..color = colors.subMark.withValues(alpha: 0.75 * subFade)
            ..strokeWidth = 0.6,
        );
      }
    }

    // 2. Minor coordinate grid lines (zoom-invariant hairline, fades below 0.45x).
    if (minorFade > 0.02 && baseStep >= 7.0) {
      _drawOrthogonalLines(
        canvas,
        size,
        pan,
        baseStep,
        Paint()
          ..color = colors.minorMark.withValues(alpha: 0.92 * minorFade)
          ..strokeWidth = 0.75,
      );
    }

    // 3. Major coordinate grid lines every 5 cells (always crisp & zoom-invariant).
    _drawOrthogonalLines(
      canvas,
      size,
      pan,
      majorStep,
      Paint()
        ..color = colors.majorMark.withValues(alpha: 0.95)
        ..strokeWidth = 1.15,
    );

    // 4. Subtle origin crosshairs when world origin (0, 0) lies inside viewport.
    final originX = pan.dx;
    final originY = pan.dy;
    if (originX >= -1 && originX <= size.width + 1) {
      canvas.drawLine(
        Offset(originX, 0),
        Offset(originX, size.height),
        Paint()
          ..color = colors.marginRule.withValues(alpha: 0.28)
          ..strokeWidth = 1.25,
      );
    }
    if (originY >= -1 && originY <= size.height + 1) {
      canvas.drawLine(
        Offset(0, originY),
        Offset(size.width, originY),
        Paint()
          ..color = colors.marginRule.withValues(alpha: 0.28)
          ..strokeWidth = 1.25,
      );
    }
  }

  void _paintCornellNotes(
    Canvas canvas,
    Size size,
    Offset pan,
    double zoom,
    double spacing,
    EduPaperSurfacePalette colors,
  ) {
    final baseStep = spacing * zoom;
    final minorFade = _minorFadeForZoom(zoom);
    final majorRowStep = _effectiveMajorStep(baseStep);

    // World-anchored Cornell structural coordinates (visible cleanly at pan=0, zoom=1).
    final cueWorldX = (size.width * 0.26).clamp(84.0, 224.0);
    final headerWorldY = spacing * 2.4;
    final summaryWorldY = math.max(spacing * 8.0, size.height * 0.78);

    final cueX = pan.dx + cueWorldX * zoom;
    final headerY = pan.dy + headerWorldY * zoom;
    final summaryY = pan.dy + summaryWorldY * zoom;

    // 1. Quiet tonal cue-column & bottom summary band tints.
    if (cueX > 0) {
      canvas.drawRect(
        Rect.fromLTRB(0, 0, math.min(size.width, cueX), size.height),
        Paint()..color = colors.accentWash.withValues(alpha: brightness == Brightness.dark ? 0.045 : 0.032),
      );
    }
    if (summaryY < size.height) {
      canvas.drawRect(
        Rect.fromLTRB(0, math.max(0, summaryY), size.width, size.height),
        Paint()..color = colors.accentWash.withValues(alpha: brightness == Brightness.dark ? 0.035 : 0.025),
      );
    }

    // 2. Subtle horizontal writing rules with adaptive LOD fade.
    if (minorFade > 0.02 && baseStep >= 8.0) {
      final rulePaint = Paint()
        ..color = colors.minorMark.withValues(alpha: 0.85 * minorFade)
        ..strokeWidth = 0.75;
      var y = _firstScreenCoord(pan.dy, baseStep);
      while (y <= size.height) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), rulePaint);
        y += baseStep;
      }
    } else {
      // Far zoom-out fallback: keep subtle major writing bands legible.
      final majorPaint = Paint()
        ..color = colors.majorMark.withValues(alpha: 0.55)
        ..strokeWidth = 0.8;
      var y = _firstScreenCoord(pan.dy, majorRowStep);
      while (y <= size.height) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), majorPaint);
        y += majorRowStep;
      }
    }

    // 3. Top header rule (if inside viewport).
    if (headerY >= -2 && headerY <= size.height + 2) {
      canvas.drawLine(
        Offset(0, headerY),
        Offset(size.width, headerY),
        Paint()
          ..color = colors.majorMark.withValues(alpha: 0.92)
          ..strokeWidth = 1.25,
      );
    }

    // 4. Iconic Cornell vertical cue-column double margin rule.
    if (cueX >= -6 && cueX <= size.width + 6) {
      final startY = math.max(0.0, headerY);
      final endY = math.min(size.height, summaryY);
      if (endY > startY) {
        final primaryRule = Paint()
          ..color = colors.marginRule.withValues(alpha: brightness == Brightness.dark ? 0.52 : 0.58)
          ..strokeWidth = 1.25;
        final secondaryRule = Paint()
          ..color = colors.marginRule.withValues(alpha: brightness == Brightness.dark ? 0.24 : 0.28)
          ..strokeWidth = 0.75;
        canvas.drawLine(Offset(cueX, startY), Offset(cueX, endY), primaryRule);
        canvas.drawLine(Offset(cueX - 3.5, startY), Offset(cueX - 3.5, endY), secondaryRule);
      }
    }

    // 5. Bottom summary divider rule.
    if (summaryY >= -2 && summaryY <= size.height + 2) {
      canvas.drawLine(
        Offset(0, summaryY),
        Offset(size.width, summaryY),
        Paint()
          ..color = colors.marginRule.withValues(alpha: brightness == Brightness.dark ? 0.50 : 0.54)
          ..strokeWidth = 1.3,
      );
    }
  }

  void _paintChalkboard(
    Canvas canvas,
    Size size,
    Offset pan,
    double zoom,
    double spacing,
    EduPaperSurfacePalette colors,
  ) {
    final bounds = Offset.zero & size;

    // 1. Subtle overhead classroom light sheen + matte slate corner vignette.
    final highlight = RadialGradient(
      center: const Alignment(0.0, -0.35),
      radius: 0.95,
      colors: [
        const Color(0xFF233B32).withValues(alpha: 0.42),
        Colors.transparent,
        colors.vignetteEdge.withValues(alpha: 0.55),
      ],
      stops: const [0.0, 0.55, 1.0],
    ).createShader(bounds);
    canvas.drawRect(bounds, Paint()..shader = highlight);

    // 2. Subtle procedural chalk-dust eraser-wipe arcs & slate micro-stipples
    //    (deterministic vector texture, zero bitmap assets).
    final sheenPaint = Paint()
      ..color = const Color(0xFFDDECE4).withValues(alpha: 0.028)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(18.0, size.shortestSide * 0.06)
      ..strokeCap = StrokeCap.round;

    final sweep1 = Path()
      ..moveTo(size.width * 0.08, size.height * 0.24)
      ..quadraticBezierTo(size.width * 0.44, size.height * 0.14, size.width * 0.86, size.height * 0.30);
    final sweep2 = Path()
      ..moveTo(size.width * 0.14, size.height * 0.72)
      ..quadraticBezierTo(size.width * 0.56, size.height * 0.62, size.width * 0.92, size.height * 0.78);
    canvas.drawPath(sweep1, sheenPaint);
    canvas.drawPath(sweep2, sheenPaint);

    // 3. Faint world-anchored chalk alignment dots with adaptive LOD.
    final baseStep = spacing * zoom;
    final majorStep = _effectiveMajorStep(baseStep);
    final minorFade = _minorFadeForZoom(zoom);
    if (minorFade > 0.05 && baseStep >= 11.0) {
      final pts = _collectGridPoints(size, pan, baseStep);
      if (pts.isNotEmpty) {
        canvas.drawPoints(
          PointMode.points,
          pts,
          Paint()
            ..color = colors.minorMark.withValues(alpha: 0.55 * minorFade)
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 1.6,
        );
      }
    } else {
      final pts = _collectGridPoints(size, pan, majorStep);
      if (pts.isNotEmpty) {
        canvas.drawPoints(
          PointMode.points,
          pts,
          Paint()
            ..color = colors.majorMark.withValues(alpha: 0.48)
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 1.9,
        );
      }
    }

    // 4. Deterministic matte slate chalk-dust flecks anchored to viewport.
    final dustPts = <Offset>[];
    final cols = (size.width / 64.0).ceil().clamp(2, 24);
    final rows = (size.height / 64.0).ceil().clamp(2, 16);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final h = ((r * 73856093) ^ (c * 19349663)) & 0xFFFF;
        final fx = ((h & 0xFF) / 255.0);
        final fy = (((h >> 8) & 0xFF) / 255.0);
        dustPts.add(Offset((c + fx) * (size.width / cols), (r + fy) * (size.height / rows)));
      }
    }
    canvas.drawPoints(
      PointMode.points,
      dustPts,
      Paint()
        ..color = const Color(0xFFE6F2EC).withValues(alpha: 0.055)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.3,
    );
  }

  // ---------------------------------------------------------------------------
  // Adaptive LOD & Grid Geometry Helpers
  // ---------------------------------------------------------------------------

  static double _minorFadeForZoom(double zoom) => ((zoom - 0.22) / (0.45 - 0.22)).clamp(0.0, 1.0);

  static double _subFadeForZoom(double zoom) => ((zoom - 2.5) / 1.5).clamp(0.0, 1.0);

  static double _effectiveMajorStep(double baseStep) {
    var step = baseStep * _majorCells;
    while (step < 18.0) {
      step *= 2.0;
    }
    return step;
  }

  static double _firstScreenCoord(double panCoord, double step) {
    final rem = panCoord % step;
    if (!rem.isFinite || rem < 0.0 || rem >= step) return 0.0;
    return rem;
  }

  static void _drawOrthogonalLines(Canvas canvas, Size size, Offset pan, double step, Paint paint) {
    if (!step.isFinite || step < 4.0) return;
    var x = _firstScreenCoord(pan.dx, step);
    while (x <= size.width) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      x += step;
    }
    var y = _firstScreenCoord(pan.dy, step);
    while (y <= size.height) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      y += step;
    }
  }

  static List<Offset> _collectGridPoints(Size size, Offset pan, double step) {
    if (!step.isFinite || step < 6.0) return const [];
    final startX = _firstScreenCoord(pan.dx, step);
    final startY = _firstScreenCoord(pan.dy, step);
    final cols = ((size.width - startX) / step).floor() + 1;
    final rows = ((size.height - startY) / step).floor() + 1;
    if (cols <= 0 || rows <= 0 || cols * rows > 12000) return const [];

    final pts = <Offset>[];
    for (var r = 0; r < rows; r++) {
      final y = startY + r * step;
      for (var c = 0; c < cols; c++) {
        pts.add(Offset(startX + c * step, y));
      }
    }
    return pts;
  }

  @override
  bool shouldRepaint(covariant EduPaperBackgroundPainter oldDelegate) =>
      oldDelegate.style != style ||
      oldDelegate.pan != pan ||
      oldDelegate.zoom != zoom ||
      oldDelegate.brightness != brightness ||
      oldDelegate.gridSpacing != gridSpacing;
}

/// Convenience widget hosting [EduPaperBackgroundPainter] inside a
/// [RepaintBoundary] so camera pan/zoom repaints stay isolated.
class EduPaperBackground extends StatelessWidget {
  const EduPaperBackground({
    super.key,
    required this.style,
    this.pan = Offset.zero,
    this.zoom = 1.0,
    this.brightness,
    this.gridSpacing = 28.0,
    this.child,
  });

  final EduPaperStyle style;
  final Offset pan;
  final double zoom;
  final Brightness? brightness;
  final double gridSpacing;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final effectiveBrightness = brightness ?? Theme.of(context).brightness;
    return RepaintBoundary(
      child: CustomPaint(
        painter: EduPaperBackgroundPainter(
          pan: pan,
          zoom: zoom,
          style: style,
          brightness: effectiveBrightness,
          gridSpacing: gridSpacing,
        ),
        child: child,
      ),
    );
  }
}

/// Calm compact Academic Studio paper background selector with live vector
/// mini-preview swatches, light/dark parity, `>= 44dp` touch targets, and
/// zero overflow from `360px` to `1280px`.
class EduPaperStylePicker extends StatelessWidget {
  const EduPaperStylePicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.compact = false,
  });

  final EduPaperStyle selected;
  final ValueChanged<EduPaperStyle> onChanged;

  /// When `true`, renders a single trigger pill opening a popup menu with all 5
  /// paper swatches. When `false` (default), renders the responsive pill bar.
  final bool compact;

  /// Deterministic test/semantics key for each paper option.
  static Key optionKey(EduPaperStyle style) => ValueKey<String>('edu_paper_style_${style.wireName}');

  /// Key for the compact popup trigger button.
  static const Key compactTriggerKey = ValueKey<String>('edu_paper_style_compact_trigger');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final brightness = theme.brightness;

    if (compact) {
      return _buildCompactPopup(context, palette, brightness);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final isNarrow = maxW.isFinite && maxW < 456.0;
        final needsScroll = maxW.isFinite && maxW < 268.0;

        final pills = <Widget>[
          for (var i = 0; i < EduPaperStyle.values.length; i++) ...[
            if (i > 0) SizedBox(width: isNarrow ? 4 : 6),
            _PaperStylePill(
              key: optionKey(EduPaperStyle.values[i]),
              style: EduPaperStyle.values[i],
              selected: EduPaperStyle.values[i] == selected,
              stacked: isNarrow,
              palette: palette,
              brightness: brightness,
              onTap: () => onChanged(EduPaperStyle.values[i]),
            ),
          ],
        ];

        final content = isNarrow && !needsScroll
            ? Row(
                mainAxisSize: MainAxisSize.max,
                children: [
                  for (var i = 0; i < EduPaperStyle.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      child: _PaperStylePill(
                        key: optionKey(EduPaperStyle.values[i]),
                        style: EduPaperStyle.values[i],
                        selected: EduPaperStyle.values[i] == selected,
                        stacked: true,
                        palette: palette,
                        brightness: brightness,
                        onTap: () => onChanged(EduPaperStyle.values[i]),
                      ),
                    ),
                  ],
                ],
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: pills),
              );

        return DecoratedBox(
          decoration: BoxDecoration(
            color: palette.isDark
                ? palette.surfaceContainer.withValues(alpha: 0.92)
                : palette.card.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.hairline, width: 0.9),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: content,
          ),
        );
      },
    );
  }

  Widget _buildCompactPopup(BuildContext context, EduStudioPalette palette, Brightness brightness) {
    return PopupMenuButton<EduPaperStyle>(
      key: compactTriggerKey,
      initialValue: selected,
      tooltip: '切换纸张背景',
      onSelected: onChanged,
      color: palette.isDark ? palette.surfaceHigh : palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.hairline, width: 0.9),
      ),
      itemBuilder: (context) => [
        for (final style in EduPaperStyle.values)
          PopupMenuItem<EduPaperStyle>(
            key: optionKey(style),
            value: style,
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PaperMiniSwatch(
                  style: style,
                  brightness: brightness,
                  selected: style == selected,
                  palette: palette,
                  size: const Size(24, 18),
                ),
                const SizedBox(width: 10),
                Text(
                  style.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: style == selected ? FontWeight.w600 : FontWeight.w400,
                    color: style == selected ? palette.accent : palette.ink,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.isDark ? palette.surfaceContainer : palette.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.hairline, width: 0.9),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PaperMiniSwatch(
                  style: selected,
                  brightness: brightness,
                  selected: true,
                  palette: palette,
                  size: const Size(22, 16),
                ),
                const SizedBox(width: 6),
                Text(
                  selected.label,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: palette.ink),
                ),
                const SizedBox(width: 2),
                Icon(Icons.expand_more_rounded, size: 16, color: palette.inkSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaperStylePill extends StatelessWidget {
  const _PaperStylePill({
    super.key,
    required this.style,
    required this.selected,
    required this.stacked,
    required this.palette,
    required this.brightness,
    required this.onTap,
  });

  final EduPaperStyle style;
  final bool selected;
  final bool stacked;
  final EduStudioPalette palette;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = selected ? palette.accentContainer : Colors.transparent;
    final borderColor = selected ? palette.accent.withValues(alpha: 0.72) : Colors.transparent;
    final textColor = selected ? palette.onAccentContainer : palette.inkSecondary;

    return Semantics(
      button: true,
      selected: selected,
      label: '${style.label}背景',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              padding: stacked
                  ? const EdgeInsets.symmetric(horizontal: 4, vertical: 5)
                  : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor, width: 1.0),
              ),
              child: stacked
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PaperMiniSwatch(
                          style: style,
                          brightness: brightness,
                          selected: selected,
                          palette: palette,
                          size: const Size(22, 14),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          style.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.15,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                            color: textColor,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PaperMiniSwatch(
                          style: style,
                          brightness: brightness,
                          selected: selected,
                          palette: palette,
                          size: const Size(22, 16),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          style.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.2,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                            color: textColor,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaperMiniSwatch extends StatelessWidget {
  const _PaperMiniSwatch({
    required this.style,
    required this.brightness,
    required this.selected,
    required this.palette,
    required this.size,
  });

  final EduPaperStyle style;
  final Brightness brightness;
  final bool selected;
  final EduStudioPalette palette;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected
        ? palette.accent
        : style.isDarkSurface
        ? const Color(0xFF47695C)
        : palette.outline.withValues(alpha: 0.45);

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: CustomPaint(
          painter: _MiniSwatchPainter(style: style, brightness: brightness),
          foregroundPainter: _SwatchBorderPainter(color: borderColor),
        ),
      ),
    );
  }
}

class _MiniSwatchPainter extends CustomPainter {
  const _MiniSwatchPainter({required this.style, required this.brightness});

  final EduPaperStyle style;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = EduPaperSurfacePalette.resolve(style, brightness);
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.base);

    switch (style) {
      case EduPaperStyle.plain:
        break;
      case EduPaperStyle.dotGrid:
        final p = Paint()
          ..color = colors.majorMark
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.6;
        final pts = <Offset>[];
        for (var y = 3.5; y < size.height - 1; y += 4.5) {
          for (var x = 4.0; x < size.width - 1; x += 5.0) {
            pts.add(Offset(x, y));
          }
        }
        canvas.drawPoints(PointMode.points, pts, p);
      case EduPaperStyle.graphGrid:
        final p = Paint()
          ..color = colors.majorMark
          ..strokeWidth = 0.7;
        for (var x = 5.5; x < size.width; x += 5.5) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
        }
        for (var y = 5.0; y < size.height; y += 5.0) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
      case EduPaperStyle.cornell:
        final linePaint = Paint()
          ..color = colors.majorMark
          ..strokeWidth = 0.6;
        for (var y = 4.0; y < size.height - 2; y += 3.5) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
        }
        final rulePaint = Paint()
          ..color = colors.marginRule.withValues(alpha: 0.85)
          ..strokeWidth = 1.0;
        final cueX = size.width * 0.32;
        final sumY = size.height * 0.76;
        canvas.drawLine(Offset(cueX, 0), Offset(cueX, sumY), rulePaint);
        canvas.drawLine(Offset(0, sumY), Offset(size.width, sumY), rulePaint);
      case EduPaperStyle.chalkboard:
        final chalk = Paint()
          ..color = const Color(0xFFDDECE4).withValues(alpha: 0.55)
          ..strokeWidth = 1.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          Offset(size.width * 0.22, size.height * 0.58),
          Offset(size.width * 0.78, size.height * 0.44),
          chalk,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniSwatchPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.brightness != brightness;
}

class _SwatchBorderPainter extends CustomPainter {
  const _SwatchBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _SwatchBorderPainter oldDelegate) => oldDelegate.color != color;
}
