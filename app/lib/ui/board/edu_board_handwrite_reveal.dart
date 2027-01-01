// Progressive handwriting reveal that sweeps across wrapped text lines or a
// single-line formula while optionally tracking an angled marker or chalk nib.
// Multi-line text reveals against real laid-out RenderParagraph line boxes so
// adjacent lines never peek above/below the clip frontier and the nib tracks
// each line's true left..right glyph bounds without sweeping empty margins.
// The reveal follows an external clock. Only an explicitly parked nib ticks.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/motion.dart';
import 'edu_board_motion.dart';

/// Measured visual line band in the reveal container's local coordinates.
@immutable
class EduRevealLineBand {
  const EduRevealLineBand({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });

  final double left;
  final double right;
  final double top;
  final double bottom;

  double get width => math.max(0.0, right - left);
  double get height => math.max(0.0, bottom - top);

  @override
  bool operator ==(Object other) =>
      other is EduRevealLineBand &&
      (other.left - left).abs() < 0.25 &&
      (other.right - right).abs() < 0.25 &&
      (other.top - top).abs() < 0.25 &&
      (other.bottom - bottom).abs() < 0.25;

  @override
  int get hashCode => Object.hash(
    (left * 4).round(),
    (right * 4).round(),
    (top * 4).round(),
    (bottom * 4).round(),
  );
}

/// Shared layout-time cache of measured visual line bands so clip, soft
/// feather, and moving nib stay pixel-locked with O(1) per-frame cost.
class EduRevealLineBandCache extends ChangeNotifier {
  List<EduRevealLineBand> bands = const [];
  bool _notifyScheduled = false;
  bool _disposed = false;

  bool update(List<EduRevealLineBand> next) {
    if (_bandsEqual(bands, next)) return false;
    bands = next;
    return true;
  }

  /// Schedules a post-frame reclip/repaint notification when layout metrics
  /// change without a size or progress change (e.g. deferred font load).
  void scheduleNotify() {
    if (_disposed || _notifyScheduled) return;
    _notifyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static bool _bandsEqual(List<EduRevealLineBand> a, List<EduRevealLineBand> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Extracts merged visual line bands from laid-out [RenderParagraph]s inside [root].
///
/// Returns an empty list when the subtree has no paragraphs (such as a solid
/// placeholder box), allowing callers to fall back seamlessly to the uniform
/// [lineHeight] grid.
List<EduRevealLineBand> _extractVisualLineBands(RenderBox root) {
  if (!root.hasSize || root.size.isEmpty) return const [];
  final raw = <Rect>[];
  var sawParagraph = false;

  void visit(RenderObject node) {
    if (node is RenderParagraph) {
      sawParagraph = true;
      final plain = node.text.toPlainText(includeSemanticsLabels: false);
      if (plain.isEmpty) return;
      final boxes = node.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: plain.length),
        boxHeightStyle: ui.BoxHeightStyle.tight,
      );
      if (boxes.isEmpty) return;
      final transform = node.getTransformTo(root);
      for (final box in boxes) {
        final rect = MatrixUtils.transformRect(transform, box.toRect());
        if (!rect.left.isFinite || !rect.top.isFinite || !rect.right.isFinite || !rect.bottom.isFinite) {
          continue;
        }
        if (rect.width <= 0.5 || rect.height <= 0.5) continue;
        raw.add(rect);
      }
      // Do not descend into inline WidgetSpan children (e.g. inline $x^2$);
      // getBoxesForSelection already includes their exact line placeholder box.
      return;
    }
    node.visitChildren(visit);
  }

  root.visitChildren(visit);
  if (!sawParagraph || raw.isEmpty) return const [];

  // Group boxes sharing the same visual line (mixed styles, bold/italic runs,
  // inline math spans, or a leading bullet/icon beside the first text line).
  raw.sort((a, b) {
    final cmpY = (a.top + a.bottom).compareTo(b.top + b.bottom);
    return cmpY != 0 ? cmpY : a.left.compareTo(b.left);
  });

  final merged = <Rect>[];
  for (final r in raw) {
    if (merged.isEmpty) {
      merged.add(r);
      continue;
    }
    final prev = merged.last;
    final overlap = math.min(prev.bottom, r.bottom) - math.max(prev.top, r.top);
    final minH = math.min(prev.height, r.height);
    if (overlap >= minH * 0.35) {
      merged[merged.length - 1] = prev.expandToInclude(r);
    } else {
      merged.add(r);
    }
  }

  merged.sort((a, b) => a.top.compareTo(b.top));
  final maxW = root.size.width;
  final maxH = root.size.height;
  return [
    for (final r in merged)
      EduRevealLineBand(
        left: r.left.clamp(0.0, maxW),
        right: r.right.clamp(0.0, maxW),
        top: r.top.clamp(0.0, maxH),
        bottom: r.bottom.clamp(0.0, maxH),
      ),
  ];
}

/// Geometry snapshot shared between [EduBoardHandwritingClipper], [_RenderFeather],
/// and [EduBoardHandwritingNibPainter] so the revealed edge, feather, and nib tip
/// stay pixel-locked.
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
    required this.activeRight,
  });

  final int activeLine;
  final int lines;
  final double rowHeight;
  final double activeTop;
  final double activeBottom;
  final double lineFrac;
  final double tipX;
  final double tipY;
  final double activeRight;

  static _RevealGeometry compute({
    required Size size,
    required double progress,
    required double lineHeight,
    required bool singleLine,
    List<EduRevealLineBand>? lineBands,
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
        activeRight: size.width,
      );
    }

    if (lineBands != null && lineBands.isNotEmpty) {
      return _computeFromBands(size: size, progress: p, bands: lineBands);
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
      activeRight: size.width,
    );
  }

  static _RevealGeometry _computeFromBands({
    required Size size,
    required double progress,
    required List<EduRevealLineBand> bands,
  }) {
    // Allocate reveal progress proportionally to each visual line's actual width
    // (with a floor so 1-char lines remain perceptible) for constant pen velocity.
    const minBandWeight = 24.0;
    var totalWeight = 0.0;
    final weights = List<double>.filled(bands.length, 0.0);
    for (var i = 0; i < bands.length; i++) {
      final w = math.max(minBandWeight, bands[i].width);
      weights[i] = w;
      totalWeight += w;
    }

    final target = progress * totalWeight;
    var activeLine = bands.length - 1;
    var acc = 0.0;
    var lineFrac = 1.0;
    for (var i = 0; i < bands.length; i++) {
      final nextAcc = acc + weights[i];
      if (target < nextAcc || i == bands.length - 1) {
        activeLine = i;
        lineFrac = ((target - acc) / weights[i]).clamp(0.0, 1.0);
        break;
      }
      acc = nextAcc;
    }

    final band = bands[activeLine];
    // Split clip boundaries dead-center in the whitespace gap between adjacent
    // glyph boxes so line i+1 never peeks above line i's clip edge.
    final activeTop = activeLine == 0
        ? 0.0
        : ((bands[activeLine - 1].bottom + band.top) * 0.5).clamp(0.0, size.height);
    final activeBottom = activeLine == bands.length - 1
        ? size.height
        : ((band.bottom + bands[activeLine + 1].top) * 0.5).clamp(activeTop, size.height);
    final tipX = band.left + band.width * lineFrac;
    final tipY = band.top + band.height * 0.62;

    return _RevealGeometry(
      activeLine: activeLine,
      lines: bands.length,
      rowHeight: math.max(12.0, band.height),
      activeTop: activeTop,
      activeBottom: activeBottom,
      lineFrac: lineFrac,
      tipX: tipX,
      tipY: tipY,
      activeRight: band.right,
    );
  }
}

/// Reveals [child] progressively like live handwriting without changing layout
/// dimensions at any [progress] value.
class EduBoardHandwriteReveal extends StatefulWidget {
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

  /// Fallback wrapped line height in logical pixels when [singleLine] is false
  /// and the subtree contains no laid-out [RenderParagraph]s.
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
  State<EduBoardHandwriteReveal> createState() => _EduBoardHandwriteRevealState();
}

class _EduBoardHandwriteRevealState extends State<EduBoardHandwriteReveal> {
  final EduRevealLineBandCache _measuredBands = EduRevealLineBandCache();

  @override
  void dispose() {
    _measuredBands.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion always resolves immediately to the unclipped final child.
    if (AppMotion.reduced(context)) return widget.child;

    final safeProgress = widget.progress.isFinite ? widget.progress.clamp(0.0, 1.0) : 0.0;

    // Keep the child mounted at opacity 0 before reveal starts so surrounding
    // cards never reflow when handwriting begins.
    if (safeProgress <= 0.001) {
      return Opacity(opacity: 0, child: widget.child);
    }

    final done = safeProgress >= 0.999;
    if (done && !widget.restingNib) return widget.child;

    final bandsCache = widget.singleLine ? null : _measuredBands;
    final clipper = EduBoardHandwritingClipper(
      progress: safeProgress,
      lineHeight: widget.lineHeight,
      singleLine: widget.singleLine,
      measuredBands: bandsCache,
    );
    final ink = done
        ? widget.child
        : ClipPath(
            clipper: clipper,
            child: _Feather(
              clipper: clipper,
              measuredBands: bandsCache,
              child: widget.child,
            ),
          );
    if (!done && !widget.showNib) return ink;

    Widget nib([Animation<double>? pulse, Offset? tip]) => CustomPaint(
      painter: EduBoardHandwritingNibPainter(
        progress: done ? 1 : safeProgress,
        lineHeight: widget.lineHeight,
        singleLine: widget.singleLine,
        color: widget.nibColor,
        chalk: widget.chalk,
        pulse: pulse,
        restingTip: tip,
        measuredBands: done ? null : bandsCache,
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
                    child: _RestingNib(builder: nib, singleLine: widget.singleLine),
                  )
                : nib(),
          ),
        ),
      ],
    );
  }
}

// ShaderMask normally covers the entire box. Restrict the layer's mask rect
// to the active strip so the same x coordinates on previous lines stay opaque,
// while probing the laid-out RenderParagraph line boxes once per layout pass.
class _Feather extends SingleChildRenderObjectWidget {
  const _Feather({
    required this.clipper,
    required this.measuredBands,
    required super.child,
  });

  final EduBoardHandwritingClipper clipper;
  final EduRevealLineBandCache? measuredBands;

  @override
  _RenderFeather createRenderObject(BuildContext context) => _RenderFeather(clipper, measuredBands);

  @override
  void updateRenderObject(BuildContext context, _RenderFeather renderObject) {
    renderObject
      ..clipper = clipper
      ..measuredBands = measuredBands;
  }
}

class _RenderFeather extends RenderProxyBox {
  _RenderFeather(this._clipper, this._measuredBands);
  static const _width = 14.0;
  static final _gradient = ui.Gradient.linear(Offset.zero, const Offset(_width, 0), const [
    Colors.transparent,
    Colors.black,
  ]);
  EduBoardHandwritingClipper _clipper;
  EduRevealLineBandCache? _measuredBands;

  set clipper(EduBoardHandwritingClipper value) {
    if (value.shouldReclip(_clipper)) markNeedsPaint();
    _clipper = value;
  }

  set measuredBands(EduRevealLineBandCache? value) {
    if (identical(_measuredBands, value)) return;
    _measuredBands = value;
    markNeedsLayout();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void performLayout() {
    final prevSize = hasSize ? size : null;
    super.performLayout();
    final cache = _measuredBands;
    if (cache == null || _clipper.singleLine) return;
    final changed = cache.update(_extractVisualLineBands(this));
    if (changed && prevSize == size) {
      cache.scheduleNotify();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final geo = _RevealGeometry.compute(
      size: size,
      progress: _clipper.progress,
      lineHeight: _clipper.lineHeight,
      singleLine: _clipper.singleLine,
      lineBands: _measuredBands?.bands,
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
    this.lineBands,
    EduRevealLineBandCache? measuredBands,
  }) : _measuredBands = measuredBands,
       super(reclip: measuredBands);

  /// Safe paint-time bleed beyond the layout box so cursive descenders and italic
  /// glyphs never clip mid-stroke while preserving exact layout dimensions.
  static const double defaultOverhang = 4.0;

  final double progress;
  final double lineHeight;
  final bool singleLine;
  final double overhang;
  final List<EduRevealLineBand>? lineBands;
  final EduRevealLineBandCache? _measuredBands;

  List<EduRevealLineBand>? get _effectiveBands {
    final explicit = lineBands;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final cached = _measuredBands?.bands;
    return (cached != null && cached.isNotEmpty) ? cached : null;
  }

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

    final geo = _RevealGeometry.compute(
      size: size,
      progress: p,
      lineHeight: lineHeight,
      singleLine: false,
      lineBands: _effectiveBands,
    );

    final currentW = geo.lineFrac <= 0.0 ? 0.0 : geo.tipX;
    // Extend bottom overhang only on the final line so intermediate lines never
    // bleed down into the ascenders of the unrevealed line below.
    final activeBottom = geo.activeLine == geo.lines - 1 ? size.height + pad : geo.activeBottom;
    final lineDone = geo.lineFrac >= 1.0 || currentW >= size.width;

    if (geo.activeLine == 0) {
      if (currentW > 0.0) {
        final right = lineDone ? size.width + pad : currentW;
        path.addRect(Rect.fromLTRB(-pad, -pad, right, activeBottom));
      }
      return path;
    }

    if (currentW <= 0.0) {
      path.addRect(Rect.fromLTRB(-pad, -pad, size.width + pad, geo.activeTop));
      return path;
    }

    if (lineDone) {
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
      oldClipper.overhang != overhang ||
      !identical(oldClipper._measuredBands, _measuredBands) ||
      !identical(oldClipper.lineBands, lineBands);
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
    EduRevealLineBandCache? measuredBands,
  }) : _measuredBands = measuredBands,
       super(repaint: pulse ?? measuredBands);

  final Animation<double>? pulse;
  final Offset? restingTip;
  final EduRevealLineBandCache? _measuredBands;

  double get _halo => pulse == null ? 1 : 0.75 + 0.25 * math.cos(2 * math.pi * pulse!.value);

  final double progress;
  final double lineHeight;
  final bool singleLine;
  final Color color;
  final bool chalk;

  static const double _fadeStart = 0.82;

  /// Resolves the nib contact point in local coordinates for [size].
  @visibleForTesting
  Offset resolveTip(Size size) {
    if (restingTip != null) return restingTip!;
    final geo = _RevealGeometry.compute(
      size: size,
      progress: progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0,
      lineHeight: lineHeight,
      singleLine: singleLine,
      lineBands: _measuredBands?.bands,
    );
    return Offset(geo.tipX, geo.tipY);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isFinite || progress <= 0.001 || (progress >= 0.999 && pulse == null) || size.isEmpty) {
      return;
    }

    final p = progress.clamp(0.0, 1.0);
    final fade = pulse == null && p > _fadeStart ? ((1.0 - p) / (1.0 - _fadeStart)).clamp(0.0, 1.0) : 1.0;
    if (fade <= 0.001) return;

    final geo = _RevealGeometry.compute(
      size: size,
      progress: p,
      lineHeight: lineHeight,
      singleLine: singleLine,
      lineBands: _measuredBands?.bands,
    );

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
      oldDelegate.restingTip != restingTip ||
      !identical(oldDelegate._measuredBands, _measuredBands);
}
