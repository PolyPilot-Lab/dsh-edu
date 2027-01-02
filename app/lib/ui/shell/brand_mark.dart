import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/app_info.dart';
import '../../state/edu_edition.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/theme.dart';
import 'brand_glyph.g.dart';

/// Reads [eduEditionProvider] when inside a [ProviderScope], falling back to
/// the compile-time [eduEdition] flag in standalone widget tests.
bool _isEduEdition(BuildContext context) {
  try {
    return ProviderScope.containerOf(context, listen: false).read(eduEditionProvider);
  } on StateError {
    return eduEdition;
  }
}

/// The brand mark: DSH-EDU renders the minimalist Academic Studio emblem
/// (open notebook, study grid, and fountain nib); upstream DSH Go renders the
/// fish-tail glass glyph generated from `assets/brand/` (`brand_glyph.g.dart`).
///
/// - By default the colour glyph, tuned for light or dark surfaces.
/// - [color]: one flat tint (a quiet footer, white on the poster card).
/// - [tile]: the launcher tile, the glyph on the icon's gradient rounded square.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, this.color, this.tile = false});

  /// Height of the glyph (its width is [aspect] × this), or the side of the tile when
  /// [tile] is true.
  final double size;

  /// A flat tint instead of the colour glyph. Ignored on a tile.
  final Color? color;

  /// Draw the launcher tile (splash, about, update).
  final bool tile;

  /// Width / height of the glyph.
  static const aspect = BrandGlyph.aspect;

  /// The glyph's visual centre, the area centroid of its ink, as fractions of its
  /// width and height from the top left. A little below the box's centre: the body
  /// carries the weight.
  static final visualCentre = Offset(
    (BrandGlyph.centroid.dx - BrandGlyph.box.left) / BrandGlyph.box.width,
    (BrandGlyph.centroid.dy - BrandGlyph.box.top) / BrandGlyph.box.height,
  );

  /// How far to move a glyph of height [size] so its visual centre, not its box,
  /// sits on the centre of the space it is centred in.
  static Offset opticalShift(double size) =>
      Offset((0.5 - visualCentre.dx) * size * aspect, (0.5 - visualCentre.dy) * size);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final edu = _isEduEdition(context);
    final palette = Theme.of(context).extension<EduStudioPalette>();
    if (edu && palette != null && (tile || color == null)) {
      return Image.asset(
        '${palette.iconAsset}.png',
        semanticLabel: AppInfo.wordmark,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
      );
    }
    final style = tile
        ? _Style.tile
        : color != null
        ? _Style.mono
        : dark
        ? _Style.dark
        : _Style.light;
    return Semantics(
      label: AppInfo.wordmark,
      image: true,
      child: CustomPaint(
        size: tile ? Size.square(size) : Size(size * aspect, size),
        painter: edu ? _EduStudioEmblemPainter(style, color, dark: dark) : _BrandPainter(style, color),
      ),
    );
  }
}

enum _Style { light, dark, mono, tile }

/// Minimalist Academic Studio emblem for DSH-EDU: a geometric open notebook
/// with a subtle 2×2 study grid on the left folio and a crisp fountain pen nib
/// poised above the spine. Zero whale geometry.
class _EduStudioEmblemPainter extends CustomPainter {
  const _EduStudioEmblemPainter(this.style, this.color, {required this.dark});

  final _Style style;
  final Color? color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (style == _Style.tile) {
      final side = size.shortestSide;
      final rect = Offset.zero & size;
      final radius = Radius.circular(side * 0.24);
      final tileRRect = RRect.fromRectAndRadius(rect, radius);

      // Deep scholarly slate-teal tile surface.
      final bgColors = dark
          ? const [Color(0xFF1E3E36), Color(0xFF112420)]
          : const [Color(0xFF215E78), Color(0xFF13384B)];
      canvas.drawRRect(
        tileRRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: bgColors,
          ).createShader(rect),
      );

      // Crisp inner hairline rim.
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(side * 0.015), Radius.circular(side * 0.225)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (side * 0.018).clamp(0.75, 1.5)
          ..color = Colors.white.withValues(alpha: dark ? 0.14 : 0.20),
      );

      // Centred emblem inside the tile with balanced breathing room.
      final glyphRect = rect.deflate(side * 0.21);
      _paintEmblem(
        canvas,
        glyphRect,
        primary: const Color(0xFFFAF8F3),
        secondary: const Color(0xFF8CD9B8),
        nibAccent: const Color(0xFFF0C274),
        pageFill: Colors.white.withValues(alpha: 0.12),
      );
    } else {
      final w = size.width;
      final h = size.height;
      final glyphRect = Rect.fromLTWH(w * 0.04, h * 0.05, w * 0.92, h * 0.90);
      if (style == _Style.mono) {
        final ink = color!;
        _paintEmblem(
          canvas,
          glyphRect,
          primary: ink,
          secondary: ink.withValues(alpha: ink.a * 0.72),
          nibAccent: ink,
          pageFill: ink.withValues(alpha: ink.a * 0.10),
        );
      } else if (style == _Style.dark) {
        const p = EduStudioPalette.dark;
        _paintEmblem(
          canvas,
          glyphRect,
          primary: p.accent,
          secondary: const Color(0xFF6EC2E0),
          nibAccent: p.amber,
          pageFill: p.accent.withValues(alpha: 0.13),
        );
      } else {
        const p = EduStudioPalette.light;
        _paintEmblem(
          canvas,
          glyphRect,
          primary: p.accent,
          secondary: p.mastery,
          nibAccent: p.amber,
          pageFill: p.accent.withValues(alpha: 0.09),
        );
      }
    }
    canvas.restore();
  }

  static void _paintEmblem(
    Canvas canvas,
    Rect bounds, {
    required Color primary,
    required Color secondary,
    required Color nibAccent,
    required Color pageFill,
  }) {
    final w = bounds.width;
    final h = bounds.height;
    final ox = bounds.left;
    final oy = bounds.top;
    final stroke = (h * 0.072).clamp(1.15, 4.2);

    Offset pt(double nx, double ny) => Offset(ox + w * nx, oy + h * ny);

    // Open notebook spread sitting slightly low so optical weight aligns with
    // BrandMark.visualCentre (~0.56).
    final leftPage = Path()
      ..moveTo(pt(0.50, 0.34).dx, pt(0.50, 0.34).dy)
      ..quadraticBezierTo(pt(0.32, 0.28).dx, pt(0.32, 0.28).dy, pt(0.10, 0.31).dx, pt(0.10, 0.31).dy)
      ..lineTo(pt(0.10, 0.81).dx, pt(0.10, 0.81).dy)
      ..quadraticBezierTo(pt(0.32, 0.78).dx, pt(0.32, 0.78).dy, pt(0.50, 0.86).dx, pt(0.50, 0.86).dy)
      ..close();

    final rightPage = Path()
      ..moveTo(pt(0.50, 0.34).dx, pt(0.50, 0.34).dy)
      ..quadraticBezierTo(pt(0.68, 0.28).dx, pt(0.68, 0.28).dy, pt(0.90, 0.31).dx, pt(0.90, 0.31).dy)
      ..lineTo(pt(0.90, 0.81).dx, pt(0.90, 0.81).dy)
      ..quadraticBezierTo(pt(0.68, 0.78).dx, pt(0.68, 0.78).dy, pt(0.50, 0.86).dx, pt(0.50, 0.86).dy)
      ..close();

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = pageFill;
    canvas
      ..drawPath(leftPage, fillPaint)
      ..drawPath(rightPage, fillPaint);

    final outlinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = primary;
    canvas
      ..drawPath(leftPage, outlinePaint)
      ..drawPath(rightPage, outlinePaint);

    // Subtle 2×2 study-grid accent on the left folio (four balanced cells).
    final gridPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = secondary;
    final cellW = w * 0.085;
    final cellH = h * 0.085;
    final cellRadius = Radius.circular((cellW * 0.28).clamp(0.6, 2.4));
    for (final (gx, gy) in const [(0.20, 0.44), (0.32, 0.44), (0.20, 0.58), (0.32, 0.58)]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(ox + w * gx, oy + h * gy, cellW, cellH), cellRadius),
        gridPaint,
      );
    }

    // Two clean notebook rule lines on the right folio.
    final rulePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (stroke * 0.78).clamp(0.9, 3.0)
      ..strokeCap = StrokeCap.round
      ..color = secondary;
    canvas
      ..drawLine(pt(0.60, 0.49), pt(0.80, 0.48), rulePaint)
      ..drawLine(pt(0.60, 0.63), pt(0.76, 0.62), rulePaint);

    // Minimalist geometric fountain pen nib poised cleanly above the spine.
    final nib = Path()
      ..moveTo(pt(0.50, 0.04).dx, pt(0.50, 0.04).dy)
      ..lineTo(pt(0.61, 0.21).dx, pt(0.61, 0.21).dy)
      ..lineTo(pt(0.55, 0.30).dx, pt(0.55, 0.30).dy)
      ..lineTo(pt(0.45, 0.30).dx, pt(0.45, 0.30).dy)
      ..lineTo(pt(0.39, 0.21).dx, pt(0.39, 0.21).dy)
      ..close();
    canvas.drawPath(
      nib,
      Paint()
        ..style = PaintingStyle.fill
        ..color = primary,
    );

    // Warm breather dot at the heart of the nib.
    canvas.drawCircle(
      pt(0.50, 0.19),
      (h * 0.036).clamp(0.9, 2.8),
      Paint()
        ..style = PaintingStyle.fill
        ..color = nibAccent,
    );
  }

  @override
  bool shouldRepaint(_EduStudioEmblemPainter old) => old.style != style || old.color != color || old.dark != dark;
}

class _BrandPainter extends CustomPainter {
  const _BrandPainter(this.style, this.color);

  final _Style style;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (style == _Style.tile) {
      const box = BrandGlyph.tileBox;
      canvas.scale(size.width / box.width, size.height / box.height);
      canvas.translate(-box.left, -box.top);
      canvas.drawPath(BrandGlyph.tile, Paint()..shader = BrandGlyph.tileFill);
      _glass(canvas, dark: true);
    } else {
      const box = BrandGlyph.box;
      canvas.scale(size.height / box.height);
      canvas.translate(-box.left, -box.top);
      if (style == _Style.mono) {
        final paint = Paint()..color = color!;
        canvas.drawPath(BrandGlyph.body, paint);
        canvas.drawPath(BrandGlyph.bubble, paint);
      } else {
        _glass(canvas, dark: style == _Style.dark);
      }
    }
    canvas.restore();
  }

  /// The colour glyph: the tail's gradient over the whole silhouette, the fin (behind
  /// the stem) and the belly (in front of it) over that, then the bubble.
  static void _glass(Canvas canvas, {required bool dark}) {
    canvas
      ..drawPath(BrandGlyph.body, Paint()..shader = dark ? BrandGlyph.tailDark : BrandGlyph.tailLight)
      ..drawPath(BrandGlyph.fin, Paint()..shader = dark ? BrandGlyph.finDark : BrandGlyph.finLight)
      ..drawPath(BrandGlyph.belly, Paint()..shader = dark ? BrandGlyph.bellyDark : BrandGlyph.bellyLight)
      ..drawPath(BrandGlyph.bubble, Paint()..shader = dark ? BrandGlyph.bubbleDark : BrandGlyph.bubbleLight);
  }

  @override
  bool shouldRepaint(_BrandPainter old) => old.style != style || old.color != color;
}

/// The glyph and a wordmark on one line.
///
/// Everything follows the word's size (0.95 × [height] by default, times the app's
/// text scale):
/// - the glyph is [glyphScale] × the word's size tall;
/// - its visual centre ([BrandMark.visualCentre]) sits on the centre of the word's
///   main band: the x-height for a lowercase word (「dsh-go」), the cap height for
///   capitals (「DSH」);
/// - [gapScale] × the word's size separates the glyph's ink from the word.
class BrandLockup extends StatelessWidget {
  const BrandLockup({
    super.key,
    this.height = 20,
    this.fontSize,
    this.label = AppInfo.wordmark,
    this.color,
    this.glyphColor,
    this.word,
  });

  /// The lockup's size; the word is set at 0.95 × this unless [fontSize] is given.
  final double height;

  /// The word's size, overriding the one derived from [height].
  final double? fontSize;

  final String label;

  /// The word's colour (default: onSurface).
  final Color? color;

  /// A flat glyph tint instead of the colour glyph.
  final Color? glyphColor;

  /// Drawn in place of [label] at the word's size (the drawer's online count);
  /// the glyph still centres on [label]'s band.
  final Widget? word;

  /// Glyph height / word size.
  static const glyphScale = 1.25;

  /// Gap between the glyph and the word / word size.
  static const gapScale = 0.36;

  /// x-height and cap height of the system sans, in ems (Roboto: 1082 and 1456 of
  /// 2048 units).
  static const xHeight = 0.528;
  static const capHeight = 0.711;

  /// Height above the baseline of the line the glyph centres on, for [label] set at
  /// [size].
  static double centreRise(String label, double size) =>
      (label.contains(RegExp('[a-z]')) ? xHeight : capHeight) * size / 2;

  /// Where the word starts, from the lockup's left edge, for a word drawn at [size]
  /// (after text scaling): glyph width + gap.
  static double wordInset(double size) => size * glyphScale * BrandMark.aspect + size * gapScale;

  double get _size => fontSize ?? height * 0.95;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The word's drawn size: the glyph and the gap scale with the text.
    final drawn = MediaQuery.textScalerOf(context).scale(_size);
    final glyph = drawn * glyphScale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        _GlyphBaseline(
          // A baseline this far below the glyph's top puts its visual centre on the
          // word's x-height (or cap-height) centre when the row aligns baselines.
          baseline: glyph * BrandMark.visualCentre.dy + centreRise(label, drawn),
          child: BrandMark(size: glyph, color: glyphColor),
        ),
        SizedBox(width: drawn * gapScale),
        word ??
            Text(
              label,
              style: AppType.wordmark(size: _size, color: color ?? scheme.onSurface),
            ),
      ],
    );
  }
}

/// Reports [baseline] as its child's alphabetic baseline.
class _GlyphBaseline extends SingleChildRenderObjectWidget {
  const _GlyphBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlyphBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderGlyphBaseline renderObject) {
    renderObject.baseline = baseline;
  }
}

class _RenderGlyphBaseline extends RenderProxyBox {
  _RenderGlyphBaseline(this._baseline);

  double _baseline;

  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => _baseline;
}
