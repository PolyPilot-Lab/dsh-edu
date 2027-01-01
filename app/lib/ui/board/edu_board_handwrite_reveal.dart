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

  /// Synchronously invalidates attached clippers/painters BEFORE flushPaint
  /// (safe only when called outside paint, e.g. from markNeedsPaint/layout).
  void invalidateClip() {
    if (!_disposed) notifyListeners();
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
    required RenderObject source,
    required this.left,
    required this.right,
    required this.slotTop,
    required this.slotBottom,
    required this.inkTop,
    required this.inkBottom,
  }) : sources = {source};

  /// Owning RenderObjects already merged into this band. Two distinct visual
  /// lines from the same source are never merged, even indirectly through a
  /// third-party tall sibling.
  final Set<RenderObject> sources;
  double left;
  double right;
  double slotTop;
  double slotBottom;
  double inkTop;
  double inkBottom;
}

bool _isAtomicSubtree(RenderObject node) {
  RenderObject? cur = node;
  while (cur != null) {
    if (cur is RenderMetaData && cur.metaData == #dshRevealAtomic) return true;
    if (cur is RenderParagraph) return false;
    RenderObject? soleChild;
    var count = 0;
    cur.visitChildren((child) {
      count++;
      if (count == 1) soleChild = child;
    });
    if (count != 1) return false;
    cur = soleChild;
  }
  return false;
}

bool _isStandalonePlaceholder(String plain, int offset) {
  for (var i = offset - 1; i >= 0; i--) {
    final c = plain.codeUnitAt(i);
    if (c == 0x0A) break;
    if (c != 0x20 && c != 0x09 && c != 0x0D) return false;
  }
  for (var i = offset + 1; i < plain.length; i++) {
    final c = plain.codeUnitAt(i);
    if (c == 0x0A) break;
    if (c != 0x20 && c != 0x09 && c != 0x0D) return false;
  }
  return true;
}

bool _verticallyOverlaps(double topA, double bottomA, double topB, double bottomB) =>
    math.min(bottomA, bottomB) - math.max(topA, topB) > 1.0;

/// Extracts exact visual line bands from laid-out [RenderParagraph]s and atomic
/// display blocks (`MetaData(metaData: #dshRevealAtomic)`) inside [root].
///
/// Decomposes nested multi-line / block [WidgetSpan] children (such as nested
/// Markdown lists and blockquotes inside `gpt_markdown`) into their inner visual
/// lines while keeping inline math (`#dshRevealAtomic`) and single-line inline
/// chips intact on their parent line.
///
/// Returns an empty list when the subtree has no paragraphs or atomic blocks
/// (such as a solid placeholder box), allowing callers to fall back seamlessly
/// to the uniform [lineHeight] grid.
List<EduRevealLineBand> _extractVisualLineBands(RenderBox root) {
  if (!root.hasSize || root.size.isEmpty) return const [];
  final extracted = <_MutableBand>[];
  var sawVisualNode = false;

  void collectFrom(RenderObject node, List<_MutableBand> out) {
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
          out.add(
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
      // Keep display/inline math and explicit atomic blocks intact.
      return;
    }

    if (node is RenderParagraph) {
      sawVisualNode = true;
      final plain = node.text.toPlainText(includeSemanticsLabels: false);
      if (plain.isEmpty) return;

      // Inspect embedded WidgetSpan children in placeholder order so nested
      // block widgets (e.g. nested Markdown lists) decompose into their own
      // visual lines instead of exposing multiple sub-lines simultaneously.
      final placeholderOffsets = <int>[];
      for (var i = 0; i < plain.length; i++) {
        if (plain.codeUnitAt(i) == 0xFFFC) placeholderOffsets.add(i);
      }
      final widgetChildren = <RenderObject>[];
      if (placeholderOffsets.isNotEmpty) {
        node.visitChildren(widgetChildren.add);
      }

      final excludedOffsets = <int>{};
      final nestedBands = <_MutableBand>[];
      final pairCount = math.min(placeholderOffsets.length, widgetChildren.length);
      for (var k = 0; k < pairCount; k++) {
        final child = widgetChildren[k];
        if (_isAtomicSubtree(child)) continue;
        final sub = <_MutableBand>[];
        collectFrom(child, sub);
        if (sub.isEmpty) continue;
        final offset = placeholderOffsets[k];
        if (sub.length > 1 || _isStandalonePlaceholder(plain, offset)) {
          excludedOffsets.add(offset);
          nestedBands.addAll(sub);
        }
      }

      final transform = node.getTransformTo(root);
      final paraLines = <_MutableBand>[];

      void appendRange(int start, int end) {
        if (start >= end) return;
        final sel = TextSelection(baseOffset: start, extentOffset: end);
        final maxBoxes = node.getBoxesForSelection(sel, boxHeightStyle: ui.BoxHeightStyle.max);
        if (maxBoxes.isEmpty) return;
        final tightBoxes = node.getBoxesForSelection(sel, boxHeightStyle: ui.BoxHeightStyle.tight);

        // Group runs within the same RenderParagraph strictly by Skia's layout
        // line slot (BoxHeightStyle.max gives identical top/bottom to every run
        // and inline WidgetSpan on the same visual line, never merging line k with k+1).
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
      }

      if (excludedOffsets.isEmpty) {
        appendRange(0, plain.length);
      } else {
        var segStart = 0;
        for (final off in placeholderOffsets) {
          if (!excludedOffsets.contains(off)) continue;
          appendRange(segStart, off);
          segStart = off + 1;
        }
        appendRange(segStart, plain.length);
      }

      out.addAll(paraLines);
      out.addAll(nestedBands);
      return;
    }

    node.visitChildren((child) => collectFrom(child, out));
  }

  root.visitChildren((child) => collectFrom(child, extracted));
  if (!sawVisualNode || extracted.isEmpty) return const [];

  // Index each source's lines so tall side-by-side blocks (e.g. a display
  // formula or independent column spanning multiple lines of a sibling
  // paragraph) never absorb or merge with that multi-line paragraph.
  final bySource = <RenderObject, List<_MutableBand>>{};
  for (final band in extracted) {
    final src = band.sources.first;
    (bySource[src] ??= []).add(band);
  }

  bool spansMultipleLinesOfOther(_MutableBand tall, _MutableBand other) {
    for (final src in other.sources) {
      final siblingLines = bySource[src];
      if (siblingLines == null || siblingLines.length <= 1) continue;
      var overlapCount = 0;
      for (final line in siblingLines) {
        if (_verticallyOverlaps(tall.slotTop, tall.slotBottom, line.slotTop, line.slotBottom)) {
          overlapCount++;
          if (overlapCount >= 2) return true;
        }
      }
    }
    return false;
  }

  bool mergedWouldAbsorbSibling(_MutableBand existing, _MutableBand band) {
    final unionTop = math.min(existing.slotTop, band.slotTop);
    final unionBottom = math.max(existing.slotBottom, band.slotBottom);
    for (final src in {...existing.sources, ...band.sources}) {
      final lines = bySource[src];
      if (lines == null || lines.length <= 1) continue;
      var count = 0;
      for (final line in lines) {
        if (_verticallyOverlaps(unionTop, unionBottom, line.slotTop, line.slotBottom)) {
          count++;
          if (count >= 2) return true;
        }
      }
    }
    return false;
  }

  extracted.sort((a, b) {
    final cmpY = a.slotTop.compareTo(b.slotTop);
    return cmpY != 0 ? cmpY : a.left.compareTo(b.left);
  });

  // Merge side-by-side items from DIFFERENT RenderObjects sharing the same
  // single visual row (e.g. a bullet marker or leading icon beside line 1 of a
  // list item, or two single-line table cells) without ever merging distinct
  // lines from the same source or letting a tall formula/column absorb a
  // sibling paragraph's lines.
  final merged = <_MutableBand>[];
  for (final band in extracted) {
    _MutableBand? target;
    for (final existing in merged) {
      if (existing.sources.any(band.sources.contains)) continue;
      final existingMid = (existing.slotTop + existing.slotBottom) * 0.5;
      final bandMid = (band.slotTop + band.slotBottom) * 0.5;
      final sameRow =
          (bandMid >= existing.slotTop && bandMid <= existing.slotBottom) ||
          (existingMid >= band.slotTop && existingMid <= band.slotBottom);
      if (!sameRow) continue;
      if (spansMultipleLinesOfOther(existing, band) ||
          spansMultipleLinesOfOther(band, existing) ||
          mergedWouldAbsorbSibling(existing, band)) {
        continue;
      }
      target = existing;
      break;
    }
    if (target != null) {
      target
        ..sources.addAll(band.sources)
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

  merged.sort((a, b) {
    final cmpY = a.slotTop.compareTo(b.slotTop);
    return cmpY != 0 ? cmpY : a.left.compareTo(b.left);
  });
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
    required this.activeClipLeft,
    required this.activeClipRight,
    required this.lineFrac,
    required this.tipX,
    required this.tipY,
    required this.inLinePause,
    required this.hasSideBySideColumns,
    this.bandClipRects = const [],
  });

  final int activeLine;
  final int lines;
  final double rowHeight;
  final double activeTop;
  final double activeBottom;
  final double activeClipLeft;
  final double activeClipRight;
  final double lineFrac;
  final double tipX;
  final double tipY;
  final bool inLinePause;
  final bool hasSideBySideColumns;
  final List<Rect> bandClipRects;

  static _RevealGeometry compute({
    required Size size,
    required double progress,
    required double lineHeight,
    required bool singleLine,
    List<EduRevealLineBand>? lineBands,
    double overhang = 0.0,
  }) {
    final p = progress.clamp(0.0, 1.0);
    if (singleLine) {
      return _RevealGeometry(
        activeLine: 0,
        lines: 1,
        rowHeight: size.height,
        activeTop: 0.0,
        activeBottom: size.height,
        activeClipLeft: -overhang,
        activeClipRight: size.width + overhang,
        lineFrac: p,
        tipX: size.width * p,
        tipY: size.height * 0.62,
        inLinePause: false,
        hasSideBySideColumns: false,
      );
    }

    if (lineBands != null && lineBands.isNotEmpty) {
      return _computeFromBands(size: size, progress: p, bands: lineBands, overhang: overhang);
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
      activeClipLeft: -overhang,
      activeClipRight: size.width + overhang,
      lineFrac: lineFrac,
      tipX: size.width * lineFrac,
      tipY: activeTop + rowH * 0.62,
      inLinePause: false,
      hasSideBySideColumns: false,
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
    required double overhang,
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

    // Detect whether any two bands share vertical extent (e.g. a tall formula
    // or independent column beside a multi-line paragraph).
    var hasSideBySide = false;
    for (var i = 0; i < bands.length && !hasSideBySide; i++) {
      for (var j = i + 1; j < bands.length; j++) {
        if (_verticallyOverlaps(bands[i].slotTop, bands[i].slotBottom, bands[j].slotTop, bands[j].slotBottom)) {
          hasSideBySide = true;
          break;
        }
      }
    }

    final clipRects = <Rect>[];
    if (hasSideBySide) {
      for (var i = 0; i < bands.length; i++) {
        final b = bands[i];
        var clipLeft = -overhang;
        var clipRight = size.width + overhang;
        double? nearestLeftEdge;
        double? nearestRightEdge;
        EduRevealLineBand? upper;
        EduRevealLineBand? lower;

        for (var j = 0; j < bands.length; j++) {
          if (i == j) continue;
          final o = bands[j];
          if (_verticallyOverlaps(b.slotTop, b.slotBottom, o.slotTop, o.slotBottom)) {
            if (o.right <= b.left + 1.0) {
              if (nearestLeftEdge == null || o.right > nearestLeftEdge) nearestLeftEdge = o.right;
            } else if (o.left >= b.right - 1.0) {
              if (nearestRightEdge == null || o.left < nearestRightEdge) nearestRightEdge = o.left;
            }
          }
          final horizOverlap = math.min(b.right, o.right) - math.max(b.left, o.left) > 0.5;
          if (!horizOverlap) continue;
          final bMidY = (b.slotTop + b.slotBottom) * 0.5;
          final oMidY = (o.slotTop + o.slotBottom) * 0.5;
          if (oMidY < bMidY - 0.5 && o.slotBottom <= b.slotTop + 2.0) {
            if (upper == null || o.slotBottom > upper.slotBottom) upper = o;
          } else if (oMidY > bMidY + 0.5 && o.slotTop >= b.slotBottom - 2.0) {
            if (lower == null || o.slotTop < lower.slotTop) lower = o;
          }
        }

        if (nearestLeftEdge != null) clipLeft = (nearestLeftEdge + b.left) * 0.5;
        if (nearestRightEdge != null) clipRight = (b.right + nearestRightEdge) * 0.5;
        final clipTop = upper == null ? -overhang : _splitYBetween(upper, b, size.height);
        final clipBottom = lower == null
            ? size.height + overhang
            : math.max(clipTop, _splitYBetween(b, lower, size.height));
        clipRects.add(Rect.fromLTRB(clipLeft, clipTop, math.max(clipLeft, clipRight), clipBottom));
      }
    }

    final band = bands[activeLine];
    final activeTop = hasSideBySide
        ? clipRects[activeLine].top
        : (activeLine == 0 ? 0.0 : _splitYBetween(bands[activeLine - 1], band, size.height));
    final activeBottom = hasSideBySide
        ? clipRects[activeLine].bottom
        : (activeLine == bands.length - 1
            ? size.height
            : math.max(activeTop, _splitYBetween(band, bands[activeLine + 1], size.height)));
    final activeClipLeft = hasSideBySide ? clipRects[activeLine].left : -overhang;
    final activeClipRight = hasSideBySide ? clipRects[activeLine].right : size.width + overhang;
    final tipX = band.left + band.width * lineFrac;
    final tipY = band.top + band.height * 0.62;

    return _RevealGeometry(
      activeLine: activeLine,
      lines: bands.length,
      rowHeight: math.max(12.0, band.height),
      activeTop: activeTop,
      activeBottom: activeBottom,
      activeClipLeft: activeClipLeft,
      activeClipRight: activeClipRight,
      lineFrac: lineFrac,
      tipX: tipX,
      tipY: tipY,
      inLinePause: inLinePause,
      hasSideBySideColumns: hasSideBySide,
      bandClipRects: clipRects,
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
  int _contentRevision = 0;

  @override
  void didUpdateWidget(covariant EduBoardHandwriteReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.child, oldWidget.child)) {
      _contentRevision++;
    }
  }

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
      contentRevision: _contentRevision,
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
      return bandsCache == null
          ? ink
          : _LineBandProbe(
              measuredBands: bandsCache,
              contentRevision: _contentRevision,
              child: ink,
            );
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
        ? _LineBandProbe(
            measuredBands: bandsCache,
            contentRevision: _contentRevision,
            child: content,
          )
        : content;
  }
}

// Probes laid-out RenderParagraph line boxes and atomic display-math blocks
// right before ClipPath, _Feather, and NibPainter paint (during paint, after
// flushLayout finishes so reading descendant sizes never trips Flutter's debug
// sizeAccessAllowed assertion), while invalidating cached RenderClipPath clips
// synchronously during markNeedsPaint/update before flushPaint begins.
class _LineBandProbe extends SingleChildRenderObjectWidget {
  const _LineBandProbe({
    required this.measuredBands,
    required this.contentRevision,
    required super.child,
  });

  final EduRevealLineBandCache measuredBands;
  final int contentRevision;

  @override
  _RenderLineBandProbe createRenderObject(BuildContext context) =>
      _RenderLineBandProbe(measuredBands, contentRevision);

  @override
  void updateRenderObject(BuildContext context, _RenderLineBandProbe renderObject) {
    renderObject
      ..measuredBands = measuredBands
      ..contentRevision = contentRevision;
  }
}

class _RenderLineBandProbe extends RenderProxyBox {
  _RenderLineBandProbe(this._measuredBands, this._contentRevision);

  EduRevealLineBandCache _measuredBands;
  int _contentRevision;
  bool _needsMeasure = true;
  bool _notifyingInvalidation = false;

  set measuredBands(EduRevealLineBandCache value) {
    if (identical(_measuredBands, value)) return;
    _measuredBands = value;
    _needsMeasure = true;
    markNeedsPaint();
  }

  set contentRevision(int value) {
    if (_contentRevision == value) return;
    _contentRevision = value;
    _needsMeasure = true;
    markNeedsPaint();
  }

  @override
  void performLayout() {
    super.performLayout();
    _needsMeasure = true;
  }

  @override
  void markNeedsPaint() {
    super.markNeedsPaint();
    _needsMeasure = true;
    // Invalidate RenderClipPath's cached path BEFORE flushPaint starts so a
    // same-size content update at constant progress clips and draws the nib
    // against the new line bands on the very first frame.
    if (attached && !_notifyingInvalidation) {
      _notifyingInvalidation = true;
      try {
        _measuredBands.invalidateClip();
      } finally {
        _notifyingInvalidation = false;
      }
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_needsMeasure) {
      _needsMeasure = false;
      _measuredBands.update(_extractVisualLineBands(this));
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
      overhang: _clipper.overhang,
    );
    // During the brief carriage-return beat at the end of a completed line,
    // keep the finished line 100% opaque without fading its trailing characters.
    if (geo.inLinePause) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final stripLeft = math.max(geo.activeClipLeft, geo.tipX - _width);
    final strip = Rect.fromLTRB(
      stripLeft,
      geo.hasSideBySideColumns
          ? geo.activeTop
          : (geo.activeLine == 0 ? -_clipper.overhang : geo.activeTop),
      math.max(stripLeft, geo.tipX),
      geo.hasSideBySideColumns
          ? geo.activeBottom
          : (geo.activeLine == geo.lines - 1 ? size.height + _clipper.overhang : geo.activeBottom),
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
    this.contentRevision = 0,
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
  final int contentRevision;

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
      overhang: pad,
    );

    if (geo.hasSideBySideColumns && geo.bandClipRects.length == geo.lines) {
      for (var i = 0; i < geo.activeLine; i++) {
        path.addRect(geo.bandClipRects[i]);
      }
      final activeRect = geo.bandClipRects[geo.activeLine];
      if (geo.lineFrac > 0.0) {
        final right = geo.lineFrac >= 1.0 ? activeRect.right : math.min(activeRect.right, geo.tipX);
        if (right > activeRect.left) {
          path.addRect(Rect.fromLTRB(activeRect.left, activeRect.top, right, activeRect.bottom));
        }
      }
      return path;
    }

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
      oldClipper.contentRevision != contentRevision ||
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
