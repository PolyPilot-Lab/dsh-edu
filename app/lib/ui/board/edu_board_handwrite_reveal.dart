// Progressive handwriting reveal that sweeps across wrapped text lines or a
// single-line formula while optionally tracking an angled marker or chalk nib.
// Multi-line text reveals against exact Skia RenderParagraph line slots and
// tight glyph ink bounds so adjacent lines never peek above the clip frontier,
// atomic display formulas never split horizontally, and the nib tracks each
// line's true left..right glyph bounds with a crisp inter-line carriage beat.
// The reveal follows an external clock. Only an explicitly parked nib ticks.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/motion.dart';
import 'edu_board_motion.dart';

/// Measured visual line band in the reveal container's local coordinates.
///
/// Tracks both tight glyph ink bounds ([top]..[bottom]) and Skia layout line
/// slot bounds ([slotTop]..[slotBottom]) so inter-line clip boundaries stay
/// safely inside the whitespace moat above the next line.
@immutable
class EduRevealLineBand {
  const EduRevealLineBand({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    double? slotTop,
    double? slotBottom,
  }) : slotTop = slotTop ?? top,
       slotBottom = slotBottom ?? bottom;

  final double left;
  final double right;
  final double top;
  final double bottom;
  final double slotTop;
  final double slotBottom;

  double get width => math.max(0.0, right - left);
  double get height => math.max(0.0, bottom - top);

  @override
  bool operator ==(Object other) =>
      other is EduRevealLineBand &&
      (other.left - left).abs() < 0.25 &&
      (other.right - right).abs() < 0.25 &&
      (other.top - top).abs() < 0.25 &&
      (other.bottom - bottom).abs() < 0.25 &&
      (other.slotTop - slotTop).abs() < 0.25 &&
      (other.slotBottom - slotBottom).abs() < 0.25;

  @override
  int get hashCode => Object.hash(
    (left * 4).round(),
    (right * 4).round(),
    (top * 4).round(),
    (bottom * 4).round(),
    (slotTop * 4).round(),
    (slotBottom * 4).round(),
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

class _MutableBand {
  _MutableBand({
    required this.source,
    required this.left,
    required this.right,
    required this.slotTop,
    required this.slotBottom,
    required this.inkTop,
    required this.inkBottom,
  });

  /// Owning RenderObject: distinct visual lines from the same RenderParagraph
  /// are never merged across lines, even when tall inline math spans occur.
  final RenderObject source;
  double left;
  double right;
  double slotTop;
  double slotBottom;
  double inkTop;
  double inkBottom;
}

/// Extracts exact visual line bands from laid-out [RenderParagraph]s and atomic
/// display blocks (`MetaData(metaData: #dshRevealAtomic)`) inside [root].
///
/// Returns an empty list when the subtree has no paragraphs or atomic blocks
/// (such as a solid placeholder box), allowing callers to fall back seamlessly
/// to the uniform [lineHeight] grid.
List<EduRevealLineBand> _extractVisualLineBands(RenderBox root) {
  if (!root.hasSize || root.size.isEmpty) return const [];
  final extracted = <_MutableBand>[];
  var sawVisualNode = false;

  void visit(RenderObject node) {
    if (node is RenderMetaData && node.metaData == #dshRevealAtomic) {
      if (node.hasSize && !node.size.isEmpty) {
        final rect = MatrixUtils.transformRect(node.getTransformTo(root), Offset.zero & node.size);
        if (rect.left.isFinite &&
            rect.top.isFinite &&
            rect.right.isFinite &&
            rect.bottom.isFinite &&
            rect.width > 0.5 &&
            rect.height > 0.5) {
          sawVisualNode = true;
          extracted.add(
            _MutableBand(
              source: node,
              left: rect.left,
              right: rect.right,
              slotTop: rect.top,
              slotBottom: rect.bottom,
              inkTop: rect.top,
              inkBottom: rect.bottom,
            ),
          );
        }
      }
      // Keep display math / atomic blocks intact as one horizontal reveal unit.
      return;
    }

    if (node is RenderParagraph) {
      sawVisualNode = true;
      final plain = node.text.toPlainText(includeSemanticsLabels: false);
      if (plain.isEmpty) return;
      final sel = TextSelection(baseOffset: 0, extentOffset: plain.length);
      final maxBoxes = node.getBoxesForSelection(sel, boxHeightStyle: ui.BoxHeightStyle.max);
      if (maxBoxes.isEmpty) return;
      final tightBoxes = node.getBoxesForSelection(sel, boxHeightStyle: ui.BoxHeightStyle.tight);
      final transform = node.getTransformTo(root);

      // Group runs within the same RenderParagraph strictly by Skia's layout
      // line slot (BoxHeightStyle.max gives identical top/bottom to every run
      // and WidgetSpan on the same visual line, never merging line k with k+1).
      final paraLines = <_MutableBand>[];
      for (var i = 0; i < maxBoxes.length; i++) {
        final maxRect = MatrixUtils.transformRect(transform, maxBoxes[i].toRect());
        if (!maxRect.left.isFinite || !maxRect.top.isFinite || !maxRect.right.isFinite || !maxRect.bottom.isFinite) {
          continue;
        }
        if (maxRect.width <= 0.5 || maxRect.height <= 0.5) continue;

        var inkRect = maxRect;
        if (i < tightBoxes.length) {
          final candidate = MatrixUtils.transformRect(transform, tightBoxes[i].toRect());
          if (candidate.left.isFinite &&
              candidate.top.isFinite &&
              candidate.right.isFinite &&
              candidate.bottom.isFinite &&
              candidate.width > 0.5 &&
              candidate.height > 0.5 &&
              candidate.overlaps(maxRect.inflate(2.0))) {
            inkRect = candidate;
          }
        }

        _MutableBand? match;
        for (final line in paraLines) {
          if ((line.slotTop - maxRect.top).abs() <= 0.75 && (line.slotBottom - maxRect.bottom).abs() <= 0.75) {
            match = line;
            break;
          }
        }
        if (match != null) {
          match
            ..left = math.min(match.left, math.min(maxRect.left, inkRect.left))
            ..right = math.max(match.right, math.max(maxRect.right, inkRect.right))
            ..slotTop = math.min(match.slotTop, maxRect.top)
            ..slotBottom = math.max(match.slotBottom, maxRect.bottom)
            ..inkTop = math.min(match.inkTop, inkRect.top)
            ..inkBottom = math.max(match.inkBottom, inkRect.bottom);
        } else {
          paraLines.add(
            _MutableBand(
              source: node,
              left: math.min(maxRect.left, inkRect.left),
              right: math.max(maxRect.right, inkRect.right),
              slotTop: maxRect.top,
              slotBottom: maxRect.bottom,
              inkTop: inkRect.top,
              inkBottom: inkRect.bottom,
            ),
          );
        }
      }
      extracted.addAll(paraLines);
      // Stop here: inline WidgetSpan children (e.g. inline $x^2$) are already
      // represented by their exact line placeholder TextBox in this paragraph.
      return;
    }

    node.visitChildren(visit);
  }

  root.visitChildren(visit);
  if (!sawVisualNode || extracted.isEmpty) return const [];

  extracted.sort((a, b) {
    final cmpY = a.slotTop.compareTo(b.slotTop);
    return cmpY != 0 ? cmpY : a.left.compareTo(b.left);
  });

  // Merge side-by-side items from DIFFERENT RenderObjects sharing the same
  // visual row (e.g. a bullet marker or leading icon beside line 1 of a list
  // item, or two columns of a table row) without ever merging distinct lines
  // of the same RenderParagraph.
  final merged = <_MutableBand>[];
  for (final band in extracted) {
    _MutableBand? target;
    for (final existing in merged) {
      if (identical(existing.source, band.source)) continue;
      final existingMid = (existing.slotTop + existing.slotBottom) * 0.5;
      final bandMid = (band.slotTop + band.slotBottom) * 0.5;
      final sameRow =
          (bandMid >= existing.slotTop && bandMid <= existing.slotBottom) ||
          (existingMid >= band.slotTop && existingMid <= band.slotBottom);
      if (sameRow) {
        target = existing;
        break;
      }
    }
    if (target != null) {
      target
        ..left = math.min(target.left, band.left)
        ..right = math.max(target.right, band.right)
        ..slotTop = math.min(target.slotTop, band.slotTop)
        ..slotBottom = math.max(target.slotBottom, band.slotBottom)
        ..inkTop = math.min(target.inkTop, band.inkTop)
        ..inkBottom = math.max(target.inkBottom, band.inkBottom);
    } else {
      merged.add(band);
    }
  }

  merged.sort((a, b) => a.slotTop.compareTo(b.slotTop));
  final maxW = root.size.width;
  final maxH = root.size.height;
  return [
    for (final r in merged)
      EduRevealLineBand(
        left: r.left.clamp(0.0, maxW),
        right: r.right.clamp(0.0, maxW),
        top: r.inkTop.clamp(0.0, maxH),
        bottom: r.inkBottom.clamp(0.0, maxH),
        slotTop: r.slotTop.clamp(0.0, maxH),
        slotBottom: r.slotBottom.clamp(0.0, maxH),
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
    required this.inLinePause,
  });

  final int activeLine;
  final int lines;
  final double rowHeight;
  final double activeTop;
  final double activeBottom;
  final double lineFrac;
  final double tipX;
  final double tipY;
  final bool inLinePause;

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
        inLinePause: false,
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
      inLinePause: false,
    );
  }

  /// Places the clip boundary inside the whitespace gap between [upper] and
  /// [lower], biased closer to [upper.bottom] so 65% of the gap forms a safety
  /// moat above [lower.top] against cursive ascender overhang and high-DPR AA.
  static double _splitYBetween(EduRevealLineBand upper, EduRevealLineBand lower, double maxH) {
    final inkGap = lower.top - upper.bottom;
    if (inkGap > 0.0) {
      final biased = upper.bottom + inkGap * 0.35;
      final maxSafe = inkGap >= 1.5 ? lower.top - 0.75 : biased;
      return math.min(biased, maxSafe).clamp(0.0, maxH);
    }
    return ((upper.slotBottom + lower.slotTop) * 0.5).clamp(0.0, maxH);
  }

  static _RevealGeometry _computeFromBands({
    required Size size,
    required double progress,
    required List<EduRevealLineBand> bands,
  }) {
    // Allocate reveal progress proportionally to each visual line's actual width
    // with a brief carriage-return beat between consecutive lines so each line
    // settles crisply before the next line starts.
    const minBandWeight = 24.0;
    const interLinePauseWeight = 18.0;
    var totalWeight = 0.0;
    final weights = List<double>.filled(bands.length, 0.0);
    for (var i = 0; i < bands.length; i++) {
      final w = math.max(minBandWeight, bands[i].width);
      weights[i] = w;
      totalWeight += w;
      if (i < bands.length - 1) totalWeight += interLinePauseWeight;
    }

    final target = progress * totalWeight;
    var activeLine = bands.length - 1;
    var acc = 0.0;
    var lineFrac = 1.0;
    var inLinePause = false;
    for (var i = 0; i < bands.length; i++) {
      final lineEnd = acc + weights[i];
      if (target < lineEnd || i == bands.length - 1) {
        activeLine = i;
        lineFrac = ((target - acc) / weights[i]).clamp(0.0, 1.0);
        break;
      }
      final pauseEnd = lineEnd + interLinePauseWeight;
      if (target < pauseEnd) {
        activeLine = i;
        lineFrac = 1.0;
        inLinePause = true;
        break;
      }
      acc = pauseEnd;
    }

    final band = bands[activeLine];
    final activeTop = activeLine == 0 ? 0.0 : _splitYBetween(bands[activeLine - 1], band, size.height);
    final activeBottom = activeLine == bands.length - 1
        ? size.height
        : math.max(activeTop, _splitYBetween(band, bands[activeLine + 1], size.height));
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
      inLinePause: inLinePause,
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
    if (!done && !widget.showNib) {
      return bandsCache == null ? ink : _LineBandProbe(measuredBands: bandsCache, child: ink);
    }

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
    final content = Stack(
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
    return !done && bandsCache != null
        ? _LineBandProbe(measuredBands: bandsCache, child: content)
        : content;
  }
}

// Probes laid-out RenderParagraph line boxes and atomic display-math blocks
// once per layout pass right before ClipPath, _Feather, and NibPainter paint
// (during paint, after flushLayout finishes so reading descendant sizes never
// trips Flutter's debug sizeAccessAllowed assertion).
class _LineBandProbe extends SingleChildRenderObjectWidget {
  const _LineBandProbe({
    required this.measuredBands,
    required super.child,
  });

  final EduRevealLineBandCache measuredBands;

  @override
  _RenderLineBandProbe createRenderObject(BuildContext context) => _RenderLineBandProbe(measuredBands);

  @override
  void updateRenderObject(BuildContext context, _RenderLineBandProbe renderObject) {
    renderObject.measuredBands = measuredBands;
  }
}

class _RenderLineBandProbe extends RenderProxyBox {
  _RenderLineBandProbe(this._measuredBands);

  EduRevealLineBandCache _measuredBands;
  bool _needsMeasure = true;
  Size? _lastMeasuredSize;

  set measuredBands(EduRevealLineBandCache value) {
    if (identical(_measuredBands, value)) return;
    _measuredBands = value;
    _needsMeasure = true;
    markNeedsPaint();
  }

  @override
  void performLayout() {
    super.performLayout();
    _needsMeasure = true;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_needsMeasure) {
      _needsMeasure = false;
      final changed = _measuredBands.update(_extractVisualLineBands(this));
      if (changed && _lastMeasuredSize == size) {
        _measuredBands.scheduleNotify();
      }
      _lastMeasuredSize = size;
    }
    super.paint(context, offset);
  }
}

// ShaderMask normally covers the entire box. Restrict the layer's mask rect
// to the active strip so the same x coordinates on previous lines stay opaque.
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
    markNeedsPaint();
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
      lineBands: _measuredBands?.bands,
    );
    // During the brief carriage-return beat at the end of a completed line,
    // keep the finished line 100% opaque without fading its trailing characters.
    if (geo.inLinePause) {
      layer = null;
      super.paint(context, offset);
      return;
    }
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

  /// Exposes the currently active visual line bands for test assertions.
  @visibleForTesting
  List<EduRevealLineBand> get resolvedBands => _effectiveBands ?? const [];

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
