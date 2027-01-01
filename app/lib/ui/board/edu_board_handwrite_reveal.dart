// Progressive handwriting reveal that sweeps across wrapped text lines or a
// single-line formula while optionally tracking an angled marker or chalk nib.
// The reveal follows an external clock. Only an explicitly parked nib ticks.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/motion.dart';
import 'edu_board_motion.dart';

/// Geometry snapshot shared between [EduBoardHandwritingClipper] and
/// [EduBoardHandwritingNibPainter] so the revealed edge and nib tip stay aligned.
class _RevealGeometry {
  const _RevealGeometry({
    required this.activeLine,
    required this.lines,
    required this.rowHeight,
    required this.activeTop,
    required this.activeBottom,
    required this.lineFrac,
    required this.tipX,
    required this.tipY,
  });

  final int activeLine;
  final int lines;
  final double rowHeight;
  final double activeTop;
  final double activeBottom;
  final double lineFrac;
  final double tipX;
  final double tipY;

  static _RevealGeometry compute({
    required Size size,
    required double progress,
    required double lineHeight,
    required bool singleLine,
  }) {
    final p = progress.clamp(0.0, 1.0);
    if (singleLine) {
      return _RevealGeometry(
        activeLine: 0,
        lines: 1,
        rowHeight: size.height,
        activeTop: 0.0,
        activeBottom: size.height,
        lineFrac: p,
        tipX: size.width * p,
        tipY: size.height * 0.62,
      );
    }

    final safeLineHeight = (lineHeight.isFinite && lineHeight > 0.0) ? lineHeight : 22.0;
    final lines = math.min(200, math.max(1, (size.height / safeLineHeight).ceil()));
    final rowH = size.height / lines;
    final scaled = p * lines;
    final activeLine = math.min(lines - 1, math.max(0, scaled.floor()));
    final lineFrac = (scaled - activeLine).clamp(0.0, 1.0);
    final activeTop = activeLine * rowH;
    final activeBottom = activeLine == lines - 1 ? size.height : (activeLine + 1) * rowH;

    return _RevealGeometry(
      activeLine: activeLine,
      lines: lines,
      rowHeight: rowH,
      activeTop: activeTop,
      activeBottom: activeBottom,
      lineFrac: lineFrac,
      tipX: size.width * lineFrac,
      tipY: activeTop + rowH * 0.62,
    );
  }
}

/// Reveals [child] progressively like live handwriting without changing layout
/// dimensions at any [progress] value.
class EduBoardHandwriteReveal extends StatelessWidget {
  const EduBoardHandwriteReveal({
    super.key,
    required this.progress,
    required this.child,
    this.lineHeight = 22.0,
    this.singleLine = false,
    this.showNib = false,
    this.restingNib = false,
    this.nibColor = const Color(0xFFE03E2D),
    this.chalk = false,
  });

  /// Baseline reading/writing pace used to compute natural reveal durations.
  static const double charsPerSecond = 14;

  /// Floor duration so very short blocks still feel deliberate rather than flashing.
  static const int minDurationMs = 700;

  /// Ceiling duration so long paragraphs never stall lesson flow.
  static const int maxDurationMs = 2600;

  /// Computes a bounded reveal duration in milliseconds for [chars] characters.
  static int durationMsForChars(int chars) {
    final rawMs = (chars / charsPerSecond * 1000).round();
    return math.min(maxDurationMs, math.max(minDurationMs, rawMs));
  }

  /// Reveal progress in `0.0..1.0`.
  final double progress;

  /// Content revealed progressively; its final layout box is always preserved.
  final Widget child;

  /// Expected wrapped line height in logical pixels when [singleLine] is false.
  final double lineHeight;

  /// Clips left-to-right as a single band (for equations/formulas) instead of wrapping lines.
  final bool singleLine;

  /// Draws an angled marker or chalk nib tracking the active reveal edge.
  final bool showNib;

  /// Keeps the nib at the completed frontier while waiting for more ink.
  final bool restingNib;

  /// Primary ink or chalk tint for the leading nib indicator.
  final Color nibColor;

  /// Uses chalk-stick geometry and contact halo suited for dark chalkboards.
  final bool chalk;

  @override
  Widget build(BuildContext context) {
    // Reduced motion always resolves immediately to the unclipped final child.
    if (AppMotion.reduced(context)) return child;

    final safeProgress = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;

    // Keep the child mounted at opacity 0 before reveal starts so surrounding
    // cards never reflow when handwriting begins.
    if (safeProgress <= 0.001) {
      return Opacity(opacity: 0, child: child);
    }

    final done = safeProgress >= 0.999;
    if (done && !restingNib) return child;

    final clipper = EduBoardHandwritingClipper(progress: safeProgress, lineHeight: lineHeight, singleLine: singleLine);
    final ink = done
        ? child
        : ClipPath(
            clipper: clipper,
            child: _Feather(clipper: clipper, child: child),
          );
    if (!done && !showNib) return ink;

    Widget nib([Animation<double>? pulse, Offset? tip]) => CustomPaint(
      painter: EduBoardHandwritingNibPainter(
        progress: done ? 1 : safeProgress,
        lineHeight: lineHeight,
        singleLine: singleLine,
        color: nibColor,
        chalk: chalk,
        pulse: pulse,
        restingTip: tip,
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        ink,
        Positioned.fill(
          child: IgnorePointer(
            child: done
                ? RepaintBoundary(
                    child: _RestingNib(builder: nib, singleLine: singleLine),
                  )
                : nib(),
          ),
        ),
      ],
    );
  }
}

// ShaderMask normally covers the entire box. Restrict the layer's mask rect
// to the active strip so the same x coordinates on previous lines stay opaque.
class _Feather extends SingleChildRenderObjectWidget {
  const _Feather({required this.clipper, required super.child});

  final EduBoardHandwritingClipper clipper;

  @override
  _RenderFeather createRenderObject(BuildContext context) => _RenderFeather(clipper);

  @override
  void updateRenderObject(BuildContext context, _RenderFeather renderObject) {
    renderObject.clipper = clipper;
  }
}

class _RenderFeather extends RenderProxyBox {
  _RenderFeather(this._clipper);
  static const _width = 14.0;
  static final _gradient = ui.Gradient.linear(Offset.zero, const Offset(_width, 0), const [
    Colors.transparent,
    Colors.black,
  ]);
  EduBoardHandwritingClipper _clipper;

  set clipper(EduBoardHandwritingClipper value) {
    if (value.shouldReclip(_clipper)) markNeedsPaint();
    _clipper = value;
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final geo = _RevealGeometry.compute(
      size: size,
      progress: _clipper.progress,
      lineHeight: _clipper.lineHeight,
      singleLine: _clipper.singleLine,
    );
    final strip = Rect.fromLTRB(
      geo.tipX - _width,
      geo.activeLine == 0 ? -_clipper.overhang : geo.activeTop,
      geo.tipX,
      geo.activeLine == geo.lines - 1 ? size.height + _clipper.overhang : geo.activeBottom,
    );
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    mask
      ..maskRect = strip.shift(offset)
      ..blendMode = BlendMode.dstOut
      ..shader = _gradient;
    layer = mask;
    context.pushLayer(mask, super.paint, offset);
  }
}

class _RestingNib extends StatefulWidget {
  const _RestingNib({required this.builder, required this.singleLine});
  final Widget Function(Animation<double>, Offset?) builder;
  final bool singleLine;

  @override
  State<_RestingNib> createState() => _RestingNibState();
}

class _RestingNibState extends State<_RestingNib> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: EduBoardMotion.nibPulse)..repeat();

  @override
  Widget build(BuildContext context) {
    if (widget.singleLine) return widget.builder(_pulse, null);
    // Stack lays out the ink before the positioned overlay. Resolve the last
    // visible glyph here, never on the halo's paint ticks.
    return LayoutBuilder(
      builder: (context, _) {
        final stack = context.findAncestorRenderObjectOfType<RenderStack>()!;
        return widget.builder(_pulse, _lastTextTip(stack));
      },
    );
  }

  Offset? _lastTextTip(RenderStack stack) {
    RenderParagraph? last;
    void visit(RenderObject node) {
      if (node is RenderParagraph) {
        last = node;
      } else {
        node.visitChildren(visit);
      }
    }

    visit(stack.firstChild!);
    final paragraph = last;
    if (paragraph == null) return null;
    final end = paragraph.text.toPlainText(includeSemanticsLabels: false).length;
    final box = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: end)).lastOrNull;
    if (box == null) return null;
    return paragraph.localToGlobal(Offset(box.end, box.top + (box.bottom - box.top) * 0.62), ancestor: stack);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }
}

/// Progressive line-by-line (or single-line) reveal clipper for [EduBoardHandwriteReveal].
class EduBoardHandwritingClipper extends CustomClipper<Path> {
  const EduBoardHandwritingClipper({
    required this.progress,
    this.lineHeight = 22.0,
    this.singleLine = false,
    this.overhang = defaultOverhang,
  });

  /// Safe paint-time bleed beyond the layout box so cursive descenders and italic
  /// glyphs never clip mid-stroke while preserving exact layout dimensions.
  static const double defaultOverhang = 4.0;

  final double progress;
  final double lineHeight;
  final bool singleLine;
  final double overhang;

  @override
  Path getClip(Size size) {
    final path = Path();
    if (!progress.isFinite || size.isEmpty) return path;

    final p = progress.clamp(0.0, 1.0);
    if (p <= 0.0) return path;

    final pad = (overhang.isFinite && overhang >= 0.0) ? overhang : defaultOverhang;
    if (p >= 1.0) {
      path.addRect(Rect.fromLTRB(-pad, -pad, size.width + pad, size.height + pad));
      return path;
    }

    if (singleLine) {
      path.addRect(Rect.fromLTRB(-pad, -pad, size.width * p, size.height + pad));
      return path;
    }

    final geo = _RevealGeometry.compute(size: size, progress: p, lineHeight: lineHeight, singleLine: false);

    final currentW = size.width * geo.lineFrac;
    // Extend bottom overhang only on the final line so intermediate lines never
    // bleed down into the ascenders of the unrevealed line below.
    final activeBottom = geo.activeLine == geo.lines - 1 ? size.height + pad : geo.activeBottom;

    if (geo.activeLine == 0) {
      if (currentW > 0.0) {
        final right = currentW >= size.width ? size.width + pad : currentW;
        path.addRect(Rect.fromLTRB(-pad, -pad, right, activeBottom));
      }
      return path;
    }

    if (currentW <= 0.0) {
      path.addRect(Rect.fromLTRB(-pad, -pad, size.width + pad, geo.activeTop));
      return path;
    }

    if (currentW >= size.width) {
      path.addRect(Rect.fromLTRB(-pad, -pad, size.width + pad, activeBottom));
      return path;
    }

    // Emit one contiguous staircase polygon instead of two touching rectangles
    // to prevent anti-aliased hairline seams along activeTop.
    path
      ..moveTo(-pad, -pad)
      ..lineTo(size.width + pad, -pad)
      ..lineTo(size.width + pad, geo.activeTop)
      ..lineTo(currentW, geo.activeTop)
      ..lineTo(currentW, activeBottom)
      ..lineTo(-pad, activeBottom)
      ..close();
    return path;
  }

  @override
  bool shouldReclip(covariant EduBoardHandwritingClipper oldClipper) =>
      oldClipper.progress != progress ||
      oldClipper.lineHeight != lineHeight ||
      oldClipper.singleLine != singleLine ||
      oldClipper.overhang != overhang;
}

/// Paints an angled dry-erase marker or chalk nib at the active handwriting frontier.
class EduBoardHandwritingNibPainter extends CustomPainter {
  const EduBoardHandwritingNibPainter({
    required this.progress,
    this.lineHeight = 22.0,
    this.singleLine = false,
    this.color = const Color(0xFFE03E2D),
    this.chalk = false,
    this.pulse,
    this.restingTip,
  }) : super(repaint: pulse);

  final Animation<double>? pulse;
  final Offset? restingTip;

  double get _halo => pulse == null ? 1 : 0.75 + 0.25 * math.cos(2 * math.pi * pulse!.value);

  final double progress;
  final double lineHeight;
  final bool singleLine;
  final Color color;
  final bool chalk;

  static const double _fadeStart = 0.82;

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isFinite || progress <= 0.001 || (progress >= 0.999 && pulse == null) || size.isEmpty) {
      return;
    }

    final p = progress.clamp(0.0, 1.0);
    final fade = pulse == null && p > _fadeStart ? ((1.0 - p) / (1.0 - _fadeStart)).clamp(0.0, 1.0) : 1.0;
    if (fade <= 0.001) return;

    final geo = _RevealGeometry.compute(size: size, progress: p, lineHeight: lineHeight, singleLine: singleLine);

    final scale = (geo.rowHeight / 22.0).clamp(0.75, 1.25);
    final tip = restingTip ?? Offset(geo.tipX, geo.tipY);

    if (chalk) {
      _paintChalkNib(canvas, tip, scale, fade);
    } else {
      _paintMarkerNib(canvas, tip, scale, fade);
    }
  }

  void _paintMarkerNib(Canvas canvas, Offset tip, double scale, double fade) {
    // Concentric translucent circles produce a soft tracking halo without offscreen blur passes.
    canvas.drawCircle(
      tip,
      6.0 * scale,
      Paint()
        ..color = color.withValues(alpha: 0.14 * fade * _halo)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      tip,
      3.1 * scale,
      Paint()
        ..color = color.withValues(alpha: 0.26 * fade * _halo)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    // Tilt the barrel up-and-right so it never obscures freshly written characters to the left.
    canvas.rotate(0.58);

    // Tapered felt marker tip meeting the writing baseline at local origin.
    final tipPath = Path()
      ..moveTo(0, 0)
      ..lineTo(-1.9 * scale, -5.2 * scale)
      ..lineTo(1.9 * scale, -5.2 * scale)
      ..close();
    canvas.drawPath(
      tipPath,
      Paint()
        ..color = color.withValues(alpha: 0.94 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Narrow collar separating the colored felt nib from the barrel body.
    final collarRect = Rect.fromLTRB(-2.3 * scale, -7.4 * scale, 2.3 * scale, -5.0 * scale);
    canvas.drawRect(
      collarRect,
      Paint()
        ..color = const Color(0xFFF3F4F6).withValues(alpha: 0.92 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Angled dry-erase marker barrel with a color accent band and subtle outline.
    final barrelRRect = RRect.fromRectAndCorners(
      Rect.fromLTRB(-2.5 * scale, -18.2 * scale, 2.5 * scale, -7.2 * scale),
      topLeft: Radius.circular(1.8 * scale),
      topRight: Radius.circular(1.8 * scale),
    );
    canvas.drawRRect(
      barrelRRect,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.92 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawRect(
      Rect.fromLTRB(-2.5 * scale, -15.4 * scale, 2.5 * scale, -11.4 * scale),
      Paint()
        ..color = color.withValues(alpha: 0.85 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawRRect(
      barrelRRect,
      Paint()
        ..color = const Color(0xFF1F2937).withValues(alpha: 0.24 * fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85 * scale
        ..isAntiAlias = true,
    );

    // Crisp ink contact dot anchored at the writing point.
    canvas.drawCircle(
      Offset.zero,
      1.25 * scale,
      Paint()
        ..color = color.withValues(alpha: 0.96 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  void _paintChalkNib(Canvas canvas, Offset tip, double scale, double fade) {
    final chalkBody = Color.lerp(color, Colors.white, 0.28) ?? color;

    canvas.drawCircle(
      tip,
      6.4 * scale,
      Paint()
        ..color = chalkBody.withValues(alpha: 0.15 * fade * _halo)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      tip,
      3.3 * scale,
      Paint()
        ..color = chalkBody.withValues(alpha: 0.28 * fade * _halo)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(0.62);

    // Slightly worn beveled stick of chalk meeting the board at local origin.
    final bodyPath = Path()
      ..moveTo(-1.7 * scale, 0.0)
      ..lineTo(1.7 * scale, -1.1 * scale)
      ..lineTo(2.3 * scale, -15.8 * scale)
      ..quadraticBezierTo(0.0, -16.9 * scale, -2.3 * scale, -15.8 * scale)
      ..close();
    canvas.drawPath(
      bodyPath,
      Paint()
        ..color = chalkBody.withValues(alpha: 0.90 * fade)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );

    // Soft highlight ridge along the upper-left face for depth against dark boards.
    canvas.drawLine(
      Offset(-1.1 * scale, -2.0 * scale),
      Offset(-1.4 * scale, -14.6 * scale),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.38 * fade)
        ..strokeWidth = 1.1 * scale
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    // Subtle powdery contact edge.
    canvas.drawLine(
      Offset(-1.5 * scale, -0.1 * scale),
      Offset(1.5 * scale, -1.0 * scale),
      Paint()
        ..color = color.withValues(alpha: 0.95 * fade)
        ..strokeWidth = 1.3 * scale
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EduBoardHandwritingNibPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.lineHeight != lineHeight ||
      oldDelegate.singleLine != singleLine ||
      oldDelegate.color != color ||
      oldDelegate.chalk != chalk ||
      oldDelegate.pulse != pulse ||
      oldDelegate.restingTip != restingTip;
}
