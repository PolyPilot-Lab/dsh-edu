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

/// Precomputed layout-time reveal plan built once per layout/content change so
/// clip, soft feather, and moving nib share O(log n) lookup and O(1) path
/// generation with zero per-frame band extraction or O(n²) overlap scans.
class _RevealBandPlan {
  _RevealBandPlan._({
    required this.size,
    required this.bands,
    required this.bandStartWeight,
    required this.bandEndWeight,
    required this.totalWeight,
    required this.slots,
    required this.groupStarts,
    required this.groupClipTops,
  });

  static const double _minBandWeight = 24.0;
  static const double _interLinePauseWeight = 18.0;

  final Size size;
  final List<EduRevealLineBand> bands;
  final List<double> bandStartWeight;
  final List<double> bandEndWeight;
  final double totalWeight;
  final List<_BandSlot> slots;
  final List<int> groupStarts;
  final List<double> groupClipTops;

  static _RevealBandPlan build(List<EduRevealLineBand> bands, Size size) {
    final n = bands.length;
    final startWeights = List<double>.filled(n, 0.0);
    final endWeights = List<double>.filled(n, 0.0);
    var acc = 0.0;
    for (var i = 0; i < n; i++) {
      final w = math.max(_minBandWeight, bands[i].width);
      startWeights[i] = acc;
      acc += w;
      endWeights[i] = acc;
      if (i < n - 1) acc += _interLinePauseWeight;
    }

    // Partition sorted bands into vertical-overlap connected components in O(n).
    // Non-overlapping paragraphs (singleton groups) always keep full-row vertical
    // ceilings/floors against adjacent groups, while side-by-side layouts (such as
    // a Markdown table row or Row with tall formula + wrapped lines) only apply
    // column clipping locally inside their own vertical-overlap component.
    final groupStarts = <int>[];
    final groupEnds = <int>[];
    final groupSlotTops = <double>[];
    final groupSlotBottoms = <double>[];
    final groupInkTops = <double>[];
    final groupInkBottoms = <double>[];

    var gStart = 0;
    var gSlotTop = bands[0].slotTop;
    var gSlotBottom = bands[0].slotBottom;
    var gInkTop = bands[0].top;
    var gInkBottom = bands[0].bottom;

    for (var i = 1; i < n; i++) {
      final b = bands[i];
      if (b.slotTop < gSlotBottom - 1.0) {
        if (b.slotTop < gSlotTop) gSlotTop = b.slotTop;
        if (b.slotBottom > gSlotBottom) gSlotBottom = b.slotBottom;
        if (b.top < gInkTop) gInkTop = b.top;
        if (b.bottom > gInkBottom) gInkBottom = b.bottom;
      } else {
        groupStarts.add(gStart);
        groupEnds.add(i);
        groupSlotTops.add(gSlotTop);
        groupSlotBottoms.add(gSlotBottom);
        groupInkTops.add(gInkTop);
        groupInkBottoms.add(gInkBottom);

        gStart = i;
        gSlotTop = b.slotTop;
        gSlotBottom = b.slotBottom;
        gInkTop = b.top;
        gInkBottom = b.bottom;
      }
    }
    groupStarts.add(gStart);
    groupEnds.add(n);
    groupSlotTops.add(gSlotTop);
    groupSlotBottoms.add(gSlotBottom);
    groupInkTops.add(gInkTop);
    groupInkBottoms.add(gInkBottom);

    final groupCount = groupStarts.length;
    final groupClipTops = List<double>.filled(groupCount, 0.0);
    final groupClipBottoms = List<double>.filled(groupCount, size.height);
    for (var g = 1; g < groupCount; g++) {
      final split = _RevealGeometry._splitYBetweenBounds(
        upperInkBottom: groupInkBottoms[g - 1],
        upperSlotBottom: groupSlotBottoms[g - 1],
        lowerInkTop: groupInkTops[g],
        lowerSlotTop: groupSlotTops[g],
        maxH: size.height,
      );
      groupClipTops[g] = split;
      groupClipBottoms[g - 1] = split;
    }

    final slots = List<_BandSlot>.filled(n, const _BandSlot.empty());
    for (var g = 0; g < groupCount; g++) {
      final start = groupStarts[g];
      final end = groupEnds[g];
      final gTop = groupClipTops[g];
      final gBottom = math.max(gTop, groupClipBottoms[g]);

      if (end - start == 1) {
        slots[start] = _BandSlot(
          groupIndex: g,
          isSideBySide: false,
          left: 0.0,
          right: size.width,
          top: gTop,
          bottom: gBottom,
          atLeftEdge: true,
          atRightEdge: true,
          atTopEdge: g == 0,
          atBottomEdge: g == groupCount - 1,
        );
        continue;
      }

      // Pass 1 (inside local overlap group g): horizontal column split edges.
      final count = end - start;
      final colLefts = List<double>.filled(count, 0.0);
      final colRights = List<double>.filled(count, size.width);
      final atLeftEdges = List<bool>.filled(count, true);
      final atRightEdges = List<bool>.filled(count, true);

      for (var k = 0; k < count; k++) {
        final b = bands[start + k];
        double? nearestLeftEdge;
        double? nearestRightEdge;
        for (var m = 0; m < count; m++) {
          if (k == m) continue;
          final o = bands[start + m];
          if (!_verticallyOverlaps(b.slotTop, b.slotBottom, o.slotTop, o.slotBottom)) continue;
          if (o.right <= b.left + 1.0) {
            if (nearestLeftEdge == null || o.right > nearestLeftEdge) nearestLeftEdge = o.right;
          } else if (o.left >= b.right - 1.0) {
            if (nearestRightEdge == null || o.left < nearestRightEdge) nearestRightEdge = o.left;
          }
        }
        if (nearestLeftEdge != null) {
          colLefts[k] = (nearestLeftEdge + b.left) * 0.5;
          atLeftEdges[k] = false;
        }
        if (nearestRightEdge != null) {
          colRights[k] = (b.right + nearestRightEdge) * 0.5;
          atRightEdges[k] = false;
        }
      }

      // Pass 2 (inside local overlap group g): vertical intra-column split edges,
      // strictly bounded by [gTop, gBottom] so no column can leak into other groups.
      for (var k = 0; k < count; k++) {
        final b = bands[start + k];
        final bMidY = (b.slotTop + b.slotBottom) * 0.5;
        EduRevealLineBand? upper;
        EduRevealLineBand? lower;

        for (var m = 0; m < count; m++) {
          if (k == m) continue;
          final o = bands[start + m];
          final colOverlap = math.min(colRights[k], colRights[m]) - math.max(colLefts[k], colLefts[m]) > 0.5;
          if (!colOverlap) continue;
          final oMidY = (o.slotTop + o.slotBottom) * 0.5;
          if (oMidY < bMidY - 0.5 && o.slotBottom <= b.slotTop + 2.0) {
            if (upper == null || o.slotBottom > upper.slotBottom) upper = o;
          } else if (oMidY > bMidY + 0.5 && o.slotTop >= b.slotBottom - 2.0) {
            if (lower == null || o.slotTop < lower.slotTop) lower = o;
          }
        }

        final top = upper == null ? gTop : _RevealGeometry._splitYBetween(upper, b, size.height).clamp(gTop, gBottom);
        final bottom = lower == null
            ? gBottom
            : _RevealGeometry._splitYBetween(b, lower, size.height).clamp(top, gBottom);
        slots[start + k] = _BandSlot(
          groupIndex: g,
          isSideBySide: true,
          left: colLefts[k],
          right: math.max(colLefts[k], colRights[k]),
          top: top,
          bottom: math.max(top, bottom),
          atLeftEdge: atLeftEdges[k],
          atRightEdge: atRightEdges[k],
          atTopEdge: upper == null && g == 0,
          atBottomEdge: lower == null && g == groupCount - 1,
        );
      }
    }

    return _RevealBandPlan._(
      size: size,
      bands: bands,
      bandStartWeight: startWeights,
      bandEndWeight: endWeights,
      totalWeight: acc,
      slots: slots,
      groupStarts: groupStarts,
      groupClipTops: groupClipTops,
    );
  }

  Rect clipRectFor(int index, {double overhang = 0.0}) {
    final s = slots[index];
    return Rect.fromLTRB(
      s.atLeftEdge ? -overhang : s.left,
      s.atTopEdge ? -overhang : s.top,
      s.atRightEdge ? size.width + overhang : s.right,
      s.atBottomEdge ? size.height + overhang : s.bottom,
    );
  }

  _RevealGeometry resolve(double progress, {double overhang = 0.0}) {
    final n = bands.length;
    final target = progress * totalWeight;

    // Binary search for the first band whose end-of-slot (including inter-line
    // beat) exceeds target in O(log n).
    var lo = 0;
    var hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final slotEnd = mid < n - 1 ? bandEndWeight[mid] + _interLinePauseWeight : totalWeight;
      if (target < slotEnd) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final activeLine = lo;
    final startW = bandStartWeight[activeLine];
    final endW = bandEndWeight[activeLine];
    final double lineFrac;
    final bool inLinePause;
    if (target < endW || activeLine == n - 1) {
      final span = endW - startW;
      lineFrac = span > 0.0 ? ((target - startW) / span).clamp(0.0, 1.0) : 1.0;
      inLinePause = false;
    } else {
      lineFrac = 1.0;
      inLinePause = true;
    }

    final band = bands[activeLine];
    final slot = slots[activeLine];
    final activeTop = slot.top;
    final activeBottom = slot.bottom;
    final activeClipLeft = slot.atLeftEdge ? -overhang : slot.left;
    final activeClipRight = slot.atRightEdge ? size.width + overhang : slot.right;
    final tipX = band.left + band.width * lineFrac;
    final tipY = band.top + band.height * 0.62;

    return _RevealGeometry(
      activeLine: activeLine,
      activeGroup: slot.groupIndex,
      activeGroupStart: groupStarts[slot.groupIndex],
      groupClipTop: groupClipTops[slot.groupIndex],
      lines: n,
      rowHeight: math.max(12.0, band.height),
      activeTop: activeTop,
      activeBottom: activeBottom,
      activeClipLeft: activeClipLeft,
      activeClipRight: activeClipRight,
      atBottomEdge: slot.atBottomEdge,
      lineFrac: lineFrac,
      tipX: tipX,
      tipY: tipY,
      inLinePause: inLinePause,
      isSideBySideBand: slot.isSideBySide,
      plan: this,
    );
  }
}

class _BandSlot {
  const _BandSlot({
    required this.groupIndex,
    required this.isSideBySide,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.atLeftEdge,
    required this.atRightEdge,
    required this.atTopEdge,
    required this.atBottomEdge,
  });

  const _BandSlot.empty()
    : groupIndex = 0,
      isSideBySide = false,
      left = 0.0,
      right = 0.0,
      top = 0.0,
      bottom = 0.0,
      atLeftEdge = true,
      atRightEdge = true,
      atTopEdge = true,
      atBottomEdge = true;

  final int groupIndex;
  final bool isSideBySide;
  final double left;
  final double right;
  final double top;
  final double bottom;
  final bool atLeftEdge;
  final bool atRightEdge;
  final bool atTopEdge;
  final bool atBottomEdge;
}

/// Shared layout-time cache of measured visual line bands and their precomputed
/// reveal plan so clip, soft feather, and moving nib stay pixel-locked with
/// O(log n) per-frame cost and zero re-extraction during progress ticks.
class EduRevealLineBandCache extends ChangeNotifier {
  List<EduRevealLineBand> bands = const [];
  _RevealBandPlan? _cachedPlan;
  bool _notifyScheduled = false;
  bool _disposed = false;

  bool update(List<EduRevealLineBand> next, {Size? size}) {
    final bandsChanged = !_bandsEqual(bands, next);
    if (bandsChanged) {
      bands = next;
      _cachedPlan = null;
    }
    if (size != null && !size.isEmpty && bands.isNotEmpty) {
      if (_cachedPlan == null || _cachedPlan!.size != size) {
        _cachedPlan = _RevealBandPlan.build(bands, size);
      }
    } else if (bands.isEmpty) {
      _cachedPlan = null;
    }
    return bandsChanged;
  }

  _RevealBandPlan? _planFor(Size size) {
    if (bands.isEmpty || size.isEmpty) return null;
    final existing = _cachedPlan;
    if (existing != null && existing.size == size) return existing;
    final built = _RevealBandPlan.build(bands, size);
    _cachedPlan = built;
    return built;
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
  /// (safe only when called outside paint, e.g. from child markNeedsPaint/layout).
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

/// Debug counter of full visual-line band extractions for regression testing
/// that progress ticks never trigger redundant subtree traversals.
@visibleForTesting
int debugEduRevealExtractCount = 0;

bool _bandsShareRow(_MutableBand a, _MutableBand b) {
  final aMid = (a.slotTop + a.slotBottom) * 0.5;
  final bMid = (b.slotTop + b.slotBottom) * 0.5;
  return (bMid >= a.slotTop && bMid <= a.slotBottom) || (aMid >= b.slotTop && aMid <= b.slotBottom);
}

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
List<EduRevealLineBand> _extractVisualLineBands(RenderBox root, {RenderObject? scanRoot}) {
  if (!root.hasSize || root.size.isEmpty) return const [];
  assert(() {
    debugEduRevealExtractCount++;
    return true;
  }());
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

  (scanRoot ?? root).visitChildren((child) => collectFrom(child, extracted));
  if (!sawVisualNode || extracted.isEmpty) return const [];

  extracted.sort((a, b) {
    final cmpY = a.slotTop.compareTo(b.slotTop);
    return cmpY != 0 ? cmpY : a.left.compareTo(b.left);
  });

  // Precompute prefix max slotBottom so we can find all bands vertically
  // overlapping an interval [top, bottom] in O(k) local window time instead of O(n).
  final n = extracted.length;
  final prefixMaxBottom = List<double>.filled(n, 0.0);
  var runMax = -double.infinity;
  for (var i = 0; i < n; i++) {
    if (extracted[i].slotBottom > runMax) runMax = extracted[i].slotBottom;
    prefixMaxBottom[i] = runMax;
  }

  // Returns true if [top, bottom] vertically overlaps any two bands that are
  // stacked on different visual rows (whether from the same RenderParagraph or
  // from independent stacked Text widgets), preventing a tall formula or column
  // from merging with or absorbing an adjacent multi-line stack.
  bool spansStackedLines(double top, double bottom) {
    // Binary search for the first index i with prefixMaxBottom[i] > top + 1.0.
    var lo = 0;
    var hi = n;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (prefixMaxBottom[mid] > top + 1.0) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final local = <_MutableBand>[];
    for (var i = lo; i < n; i++) {
      final b = extracted[i];
      if (b.slotTop >= bottom - 1.0) break;
      if (_verticallyOverlaps(top, bottom, b.slotTop, b.slotBottom)) {
        for (final prev in local) {
          if (prev.sources.any(b.sources.contains) || !_bandsShareRow(prev, b)) {
            return true;
          }
        }
        local.add(b);
      }
    }
    return false;
  }

  final isStackedSpanner = List<bool>.generate(
    n,
    (i) => spansStackedLines(extracted[i].slotTop, extracted[i].slotBottom),
  );

  // Returns true if merging [left, right] x [top, bottom] would bridge across
  // an independent multi-row spanner (e.g. left & right side columns separated
  // by a tall center formula), which would otherwise destroy column boundaries.
  bool crossesStackedSpanner(double left, double right, double top, double bottom) {
    var lo = 0;
    var hi = n;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (prefixMaxBottom[mid] > top + 1.0) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    for (var i = lo; i < n; i++) {
      final b = extracted[i];
      if (b.slotTop >= bottom - 1.0) break;
      if (!isStackedSpanner[i]) continue;
      if (_verticallyOverlaps(top, bottom, b.slotTop, b.slotBottom) &&
          b.left < right - 1.0 &&
          b.right > left + 1.0) {
        return true;
      }
    }
    return false;
  }

  // Merge side-by-side items from DIFFERENT RenderObjects sharing the same
  // single visual row (e.g. a bullet marker beside line 1 of a list item, or
  // single-line table header cells) in O(n) using an active sweep window,
  // without ever merging distinct lines from the same source, letting a tall
  // formula/column absorb a stacked multi-line peer, or bridging left/right
  // columns across an independent tall center block.
  final merged = <_MutableBand>[];
  final activeMerged = <_MutableBand>[];
  for (var i = 0; i < n; i++) {
    final band = extracted[i];
    activeMerged.removeWhere((m) => m.slotBottom <= band.slotTop + 1.0);
    _MutableBand? target;
    if (!isStackedSpanner[i]) {
      for (final existing in activeMerged) {
        if (existing.sources.any(band.sources.contains)) continue;
        if (!_bandsShareRow(existing, band)) continue;
        final unionTop = math.min(existing.slotTop, band.slotTop);
        final unionBottom = math.max(existing.slotBottom, band.slotBottom);
        if (spansStackedLines(unionTop, unionBottom)) continue;
        final unionLeft = math.min(existing.left, band.left);
        final unionRight = math.max(existing.right, band.right);
        if (crossesStackedSpanner(unionLeft, unionRight, unionTop, unionBottom)) continue;
        target = existing;
        break;
      }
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
      activeMerged.add(band);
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
    required this.activeGroup,
    required this.activeGroupStart,
    required this.groupClipTop,
    required this.lines,
    required this.rowHeight,
    required this.activeTop,
    required this.activeBottom,
    required this.activeClipLeft,
    required this.activeClipRight,
    required this.atBottomEdge,
    required this.lineFrac,
    required this.tipX,
    required this.tipY,
    required this.inLinePause,
    required this.isSideBySideBand,
    this.plan,
  });

  final int activeLine;
  final int activeGroup;
  final int activeGroupStart;
  final double groupClipTop;
  final int lines;
  final double rowHeight;
  final double activeTop;
  final double activeBottom;
  final double activeClipLeft;
  final double activeClipRight;
  final bool atBottomEdge;
  final double lineFrac;
  final double tipX;
  final double tipY;
  final bool inLinePause;
  final bool isSideBySideBand;
  final _RevealBandPlan? plan;

  static _RevealGeometry compute({
    required Size size,
    required double progress,
    required double lineHeight,
    required bool singleLine,
    List<EduRevealLineBand>? lineBands,
    EduRevealLineBandCache? measuredBands,
    double overhang = 0.0,
  }) {
    final p = progress.clamp(0.0, 1.0);
    if (singleLine) {
      return _RevealGeometry(
        activeLine: 0,
        activeGroup: 0,
        activeGroupStart: 0,
        groupClipTop: 0.0,
        lines: 1,
        rowHeight: size.height,
        activeTop: 0.0,
        activeBottom: size.height,
        activeClipLeft: -overhang,
        activeClipRight: size.width + overhang,
        atBottomEdge: true,
        lineFrac: p,
        tipX: size.width * p,
        tipY: size.height * 0.62,
        inLinePause: false,
        isSideBySideBand: false,
      );
    }

    if (lineBands != null && lineBands.isNotEmpty) {
      return _RevealBandPlan.build(lineBands, size).resolve(p, overhang: overhang);
    }
    final cachedPlan = measuredBands?._planFor(size);
    if (cachedPlan != null) {
      return cachedPlan.resolve(p, overhang: overhang);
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
      activeGroup: activeLine,
      activeGroupStart: activeLine,
      groupClipTop: activeTop,
      lines: lines,
      rowHeight: rowH,
      activeTop: activeTop,
      activeBottom: activeBottom,
      activeClipLeft: -overhang,
      activeClipRight: size.width + overhang,
      atBottomEdge: activeLine == lines - 1,
      lineFrac: lineFrac,
      tipX: size.width * lineFrac,
      tipY: activeTop + rowH * 0.62,
      inLinePause: false,
      isSideBySideBand: false,
    );
  }

  /// Places the clip boundary inside the whitespace gap between [upper] and
  /// [lower], biased closer to [upper.bottom] so 65% of the gap forms a safety
  /// moat above [lower.top] against cursive ascender overhang and high-DPR AA.
  static double _splitYBetween(EduRevealLineBand upper, EduRevealLineBand lower, double maxH) =>
      _splitYBetweenBounds(
        upperInkBottom: upper.bottom,
        upperSlotBottom: upper.slotBottom,
        lowerInkTop: lower.top,
        lowerSlotTop: lower.slotTop,
        maxH: maxH,
      );

  static double _splitYBetweenBounds({
    required double upperInkBottom,
    required double upperSlotBottom,
    required double lowerInkTop,
    required double lowerSlotTop,
    required double maxH,
  }) {
    final inkGap = lowerInkTop - upperInkBottom;
    if (inkGap > 0.0) {
      final biased = upperInkBottom + inkGap * 0.35;
      final maxSafe = inkGap >= 1.5 ? lowerInkTop - 0.75 : biased;
      return math.min(biased, maxSafe).clamp(0.0, maxH);
    }
    return ((upperSlotBottom + lowerSlotTop) * 0.5).clamp(0.0, maxH);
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
  final _LineProbeLink _probeLink = _LineProbeLink();

  @override
  void dispose() {
    _probeLink.detach();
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
    final observedChild = !done && bandsCache != null
        ? _ChildContentObserver(link: _probeLink, child: widget.child)
        : widget.child;
    final ink = done
        ? widget.child
        : ClipPath(
            clipper: clipper,
            child: _Feather(
              clipper: clipper,
              measuredBands: bandsCache,
              child: observedChild,
            ),
          );
    if (!done && !widget.showNib) {
      return bandsCache == null
          ? ink
          : _LineBandProbe(
              measuredBands: bandsCache,
              link: _probeLink,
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
            link: _probeLink,
            child: content,
          )
        : content;
  }
}

// Bridges the inner child-subtree observer (_ChildContentObserver, mounted below
// ClipPath and _Feather) with the outer measurement probe (_LineBandProbe,
// mounted above ClipPath) so:
// 1. Progress ticks repainting ClipPath/_Feather/Nib NEVER mark bands dirty
//    (0 redundant re-extractions across progress animations), while
// 2. Actual content/layout changes inside widget.child (including same-size
//    text swaps and loose RepaintBoundary chunks like MarkdownBody blocks)
//    synchronously mark the outer probe dirty and invalidate RenderClipPath's
//    cached clip BEFORE flushPaint so Frame 1 is pixel-locked.
class _LineProbeLink {
  _RenderLineBandProbe? probe;
  _RenderChildContentObserver? observer;
  bool _invalidating = false;

  void markContentDirty({bool invalidateClip = true}) {
    final p = probe;
    if (p == null) return;
    final alreadyDirty = p._needsMeasure;
    p._needsMeasure = true;
    if (!invalidateClip || alreadyDirty || !p.attached || _invalidating) return;
    _invalidating = true;
    try {
      p.markNeedsPaint();
      p._measuredBands.invalidateClip();
    } finally {
      _invalidating = false;
    }
  }

  void detach() {
    probe = null;
    observer = null;
  }
}

class _ChildContentObserver extends SingleChildRenderObjectWidget {
  const _ChildContentObserver({
    required this.link,
    required super.child,
  });

  final _LineProbeLink link;

  @override
  _RenderChildContentObserver createRenderObject(BuildContext context) => _RenderChildContentObserver(link);

  @override
  void updateRenderObject(BuildContext context, _RenderChildContentObserver renderObject) {
    renderObject.link = link;
  }
}

class _RenderChildContentObserver extends RenderProxyBox {
  _RenderChildContentObserver(this._link);

  _LineProbeLink _link;

  set link(_LineProbeLink value) {
    if (identical(_link, value)) return;
    if (identical(_link.observer, this)) _link.observer = null;
    _link = value;
    if (attached) {
      _link.observer = this;
      _link.markContentDirty();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _link.observer = this;
    _link.markContentDirty(invalidateClip: false);
  }

  @override
  void detach() {
    if (identical(_link.observer, this)) _link.observer = null;
    super.detach();
  }

  @override
  void markNeedsLayout() {
    super.markNeedsLayout();
    if (attached) _link.markContentDirty();
  }

  @override
  void markNeedsPaint() {
    super.markNeedsPaint();
    if (attached) _link.markContentDirty();
  }

  @override
  void performLayout() {
    super.performLayout();
    _link.markContentDirty(invalidateClip: false);
  }
}

// Probes laid-out RenderParagraph line boxes and atomic display-math blocks
// right before ClipPath, _Feather, and NibPainter paint (during paint, after
// flushLayout finishes so reading descendant sizes never trips Flutter's debug
// sizeAccessAllowed assertion), re-extracting strictly when _ChildContentObserver
// or a container resize marks content dirty.
class _LineBandProbe extends SingleChildRenderObjectWidget {
  const _LineBandProbe({
    required this.measuredBands,
    required this.link,
    required super.child,
  });

  final EduRevealLineBandCache measuredBands;
  final _LineProbeLink link;

  @override
  _RenderLineBandProbe createRenderObject(BuildContext context) => _RenderLineBandProbe(measuredBands, link);

  @override
  void updateRenderObject(BuildContext context, _RenderLineBandProbe renderObject) {
    renderObject
      ..measuredBands = measuredBands
      ..link = link;
  }
}

class _RenderLineBandProbe extends RenderProxyBox {
  _RenderLineBandProbe(this._measuredBands, this._link);

  EduRevealLineBandCache _measuredBands;
  _LineProbeLink _link;
  bool _needsMeasure = true;
  Size? _lastMeasuredSize;

  set measuredBands(EduRevealLineBandCache value) {
    if (identical(_measuredBands, value)) return;
    _measuredBands = value;
    _needsMeasure = true;
    markNeedsPaint();
  }

  set link(_LineProbeLink value) {
    if (identical(_link, value)) return;
    if (identical(_link.probe, this)) _link.probe = null;
    _link = value;
    if (attached) {
      _link.probe = this;
      _needsMeasure = true;
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _link.probe = this;
  }

  @override
  void detach() {
    if (identical(_link.probe, this)) _link.probe = null;
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (_lastMeasuredSize != size) {
      _needsMeasure = true;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_needsMeasure || _lastMeasuredSize != size) {
      _needsMeasure = false;
      _lastMeasuredSize = size;
      _measuredBands.update(
        _extractVisualLineBands(this, scanRoot: _link.observer ?? this),
        size: size,
      );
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
      measuredBands: _measuredBands,
      overhang: _clipper.overhang,
    );
    // During the brief carriage-return beat at the end of a completed line,
    // keep the finished line 100% opaque without fading its trailing characters.
    if (geo.inLinePause) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final fullStripLeft = geo.tipX - _width;
    final stripLeft = geo.isSideBySideBand
        ? math.max(geo.activeClipLeft, fullStripLeft)
        : fullStripLeft;
    final strip = Rect.fromLTRB(
      stripLeft,
      geo.isSideBySideBand
          ? geo.activeTop
          : (geo.activeGroup == 0 ? -_clipper.overhang : geo.activeTop),
      math.max(stripLeft, geo.tipX),
      geo.isSideBySideBand
          ? geo.activeBottom
          : (geo.atBottomEdge ? size.height + _clipper.overhang : geo.activeBottom),
    );
    // When a side-by-side column clamps stripLeft to avoid erasing the left
    // neighbor column, shift the gradient origin by the same delta so the tip
    // still fades softly to transparent instead of turning hard-edged.
    final shift = stripLeft - fullStripLeft;
    final shader = shift <= 0.001
        ? _gradient
        : ui.Gradient.linear(Offset(-shift, 0), Offset(_width - shift, 0), const [
            Colors.transparent,
            Colors.black,
          ]);
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    mask
      ..maskRect = strip.shift(offset)
      ..blendMode = BlendMode.dstOut
      ..shader = shader;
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
  List<EduRevealLineBand> get resolvedBands {
    final explicit = lineBands;
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return _measuredBands?.bands ?? const [];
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
      lineBands: lineBands,
      measuredBands: _measuredBands,
      overhang: pad,
    );

    if (geo.isSideBySideBand && geo.plan != null) {
      final plan = geo.plan!;
      if (geo.activeGroup > 0) {
        path.addRect(Rect.fromLTRB(-pad, -pad, size.width + pad, geo.groupClipTop));
      }
      for (var i = geo.activeGroupStart; i < geo.activeLine; i++) {
        path.addRect(plan.clipRectFor(i, overhang: pad));
      }
      final activeRect = plan.clipRectFor(geo.activeLine, overhang: pad);
      if (geo.lineFrac > 0.0) {
        final right = geo.lineFrac >= 1.0 ? activeRect.right : math.min(activeRect.right, geo.tipX);
        if (right > activeRect.left) {
          path.addRect(Rect.fromLTRB(activeRect.left, activeRect.top, right, activeRect.bottom));
        }
      }
      return path;
    }

    final currentW = geo.lineFrac <= 0.0 ? 0.0 : geo.tipX;
    // Extend bottom overhang only on the final group/line so intermediate lines
    // never bleed down into the ascenders of the unrevealed line below.
    final activeBottom = geo.atBottomEdge ? size.height + pad : geo.activeBottom;
    final lineDone = geo.lineFrac >= 1.0 || currentW >= size.width;

    if (geo.activeGroup == 0) {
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
      measuredBands: _measuredBands,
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
      measuredBands: _measuredBands,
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
