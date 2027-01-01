// Pure geometry for circle-to-ask (lasso) gesture classification, sub-region
// hit testing, and deterministic hand-drawn superellipse tightening morphs.
// Kept in lib/board/ with zero lib/ui/ or Flutter Widget imports.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'edu_board_cue.dart' show EduCueTarget;
import 'edu_board_ink.dart' show EduInkStroke, strokeIntersectsSegment;
import 'edu_board_layout.dart' show EduBoardLayout, EduPlacedStep;
import 'edu_board_model.dart' show EduBoardStep;

/// Duration (ms) for tightening a freehand lasso stroke into a clean superellipse.
const double lassoMorphDurationMs = 320.0;

/// Uniform point count used when resampling and morphing lasso loops.
const int kLassoLoopPointCount = 48;

/// Coarse gesture shape recognized from a single-finger lasso stroke.
enum EduLassoGesture { tap, line, loop }

/// World-space sub-region hit resolved from a student lasso gesture.
final class EduLassoRegionHit {
  const EduLassoRegionHit({
    required this.stepId,
    required this.target,
    required this.worldRect,
    this.stepOrder = 0,
  });

  final String stepId;
  final int stepOrder;
  final EduCueTarget target;
  final Rect worldRect;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduLassoRegionHit &&
          stepId == other.stepId &&
          stepOrder == other.stepOrder &&
          target == other.target &&
          worldRect == other.worldRect;

  @override
  int get hashCode => Object.hash(stepId, stepOrder, target, worldRect);

  @override
  String toString() =>
      'EduLassoRegionHit(stepId: $stepId, stepOrder: $stepOrder, target: ${target.name}, worldRect: $worldRect)';
}

/// Complete world-space result emitted when a student finishes a lasso stroke.
final class EduLassoSelection {
  const EduLassoSelection({
    required this.lassoPolygon,
    required this.gesture,
    required this.stepIds,
    required this.inkStrokes,
    this.regionHit,
    this.zoom = 1.0,
  });

  final List<Offset> lassoPolygon;
  final EduLassoGesture gesture;
  final List<String> stepIds;
  final List<EduInkStroke> inkStrokes;
  final EduLassoRegionHit? regionHit;
  final double zoom;

  bool get hasSteps => stepIds.isNotEmpty;
  bool get hasInk => inkStrokes.isNotEmpty;
  bool get isEmpty => !hasSteps && !hasInk;
}

/// Classifies a world-space lasso stroke as [EduLassoGesture.tap],
/// [EduLassoGesture.line], or [EduLassoGesture.loop] using zoom-normalized
/// thresholds so recognition feels consistent across zoom levels.
EduLassoGesture classifyLassoGesture(List<Offset> points, {double zoom = 1.0}) {
  if (points.length <= 1) return EduLassoGesture.tap;
  final k = zoom.isFinite && zoom > 0 ? zoom : 1.0;

  final box = _boundsOf(points);
  final w = box.width;
  final h = box.height;
  final diag = math.sqrt(w * w + h * h);
  final arcLen = _polylineLength(points);

  if (diag < 16.0 / k || arcLen < 16.0 / k) {
    return EduLassoGesture.tap;
  }

  // Evaluate closed/nearly-closed loops before horizontal lines so circling a
  // wide single-line formula (w > h * 2.2) is still recognized as a loop.
  final span = math.max(w, h);
  final closure = (points.first - points.last).distance;
  if (points.length >= 6 && w > 18.0 / k && h > 18.0 / k && closure <= span * 0.5) {
    return EduLassoGesture.loop;
  }

  if (w > h * 2.2 && w > 36.0 / k) {
    return EduLassoGesture.line;
  }

  return w >= h ? EduLassoGesture.line : EduLassoGesture.tap;
}

/// Resamples [points] to [count] points evenly spaced by cumulative arc length.
///
/// When [closed] is true, the closing segment back to the first point is
/// included in the perimeter and the final duplicate vertex is omitted so the
/// resulting ring can be cyclically rotated without creating a zero-length seam.
List<Offset> resamplePolyline(List<Offset> points, int count, {bool closed = false}) {
  if (count <= 0 || points.isEmpty) return const [];
  if (count == 1) return [points.first];
  if (points.length == 1) return List<Offset>.filled(count, points.first);

  final src = <Offset>[...points];
  if (closed && (src.first - src.last).distance > 1e-6) {
    src.add(src.first);
  }

  final cum = List<double>.filled(src.length, 0.0);
  for (var i = 1; i < src.length; i++) {
    cum[i] = cum[i - 1] + (src[i] - src[i - 1]).distance;
  }
  final total = cum.last;
  if (total <= 1e-9) {
    return List<Offset>.filled(count, points.first);
  }

  final divisor = closed ? count : (count - 1);
  final out = <Offset>[];
  var seg = 0;
  for (var i = 0; i < count; i++) {
    if (!closed && i == count - 1) {
      out.add(src.last);
      continue;
    }
    final targetDist = (total * i) / divisor;
    while (seg < src.length - 2 && cum[seg + 1] < targetDist) {
      seg++;
    }
    final segStart = cum[seg];
    final segLen = cum[seg + 1] - segStart;
    final frac = segLen > 1e-9 ? ((targetDist - segStart) / segLen).clamp(0.0, 1.0) : 0.0;
    out.add(Offset.lerp(src[seg], src[seg + 1], frac)!);
  }
  return out;
}

/// Generates a deterministic hand-drawn superellipse ring around [target].
///
/// The effective exponent is raised only when needed on large cards so every
/// sampled point stays outside [target] while hugging `target.inflate(pad)`.
List<Offset> superellipseLoop(
  Rect target, {
  int count = kLassoLoopPointCount,
  double exponent = 2.6,
  double startAngle = -math.pi * 0.82,
  double sweep = math.pi * 2.14,
  double pad = 8.0,
}) {
  if (count <= 0) return const [];
  final safePad = pad.isFinite && pad > 0 ? pad : 0.0;
  final baseExp = exponent.isFinite && exponent >= 0.5 ? exponent : 2.6;

  final cx = target.center.dx;
  final cy = target.center.dy;
  final halfW = math.max(0.0, target.width * 0.5);
  final halfH = math.max(0.0, target.height * 0.5);

  // Reserve a small non-negative outward wobble band inside `pad` so the inner
  // superellipse envelope strictly encloses all four corners of `target`.
  final wobbleAmp = safePad > 0 ? math.min(safePad * 0.16, 2.0) : 0.0;
  final innerPad = safePad - wobbleAmp;
  final rx = math.max(1.0, halfW + innerPad);
  final ry = math.max(1.0, halfH + innerPad);

  final nEff = _cornerClearingExponent(halfW, halfH, rx, ry, baseExp);
  final invPow = 2.0 / nEff;

  if (count == 1) {
    return [_superellipsePoint(cx, cy, rx, ry, invPow, startAngle, wobbleAmp, 0.0)];
  }

  final out = <Offset>[];
  for (var i = 0; i < count; i++) {
    final u = i / (count - 1);
    final angle = startAngle + sweep * u;
    out.add(_superellipsePoint(cx, cy, rx, ry, invPow, angle, wobbleAmp, u));
  }
  return out;
}

/// Smoothly morphs a freehand [from] stroke into a target [to] loop at `t ∈ [0, 1]`.
///
/// Resamples [from] as a closed ring, aligns its winding and starting vertex to
/// `to.first` so the loop never twists inside-out or tears the overshoot tail of
/// [superellipseLoop], and linearly interpolates each vertex pair.
/// At `t == 0` the result equals the aligned [from] loop; at `t == 1` it equals
/// the resampled (or exact 48-point) [to] loop.
List<Offset> morphLoopPoints(List<Offset> from, List<Offset> to, double t) {
  if (from.isEmpty && to.isEmpty) return const [];
  final target = to.isEmpty
      ? resamplePolyline(from, kLassoLoopPointCount, closed: true)
      : (to.length == kLassoLoopPointCount
            ? List<Offset>.of(to)
            : resamplePolyline(to, kLassoLoopPointCount, closed: true));
  if (from.isEmpty) return target;

  var source = resamplePolyline(from, kLassoLoopPointCount, closed: true);

  // Match winding order so opposite-direction hand strokes never bow-tie at t = 0.5.
  final fromArea = _signedArea(source);
  final toArea = _signedArea(target);
  if (fromArea * toArea < -1e-3) {
    source = source.reversed.toList(growable: false);
  }

  // Rotate cyclic `source` so its first vertex starts nearest `target.first`.
  final anchor = target.first;
  var bestIndex = 0;
  var bestDistSq = double.infinity;
  for (var i = 0; i < source.length; i++) {
    final d = (source[i] - anchor).distanceSquared;
    if (d < bestDistSq) {
      bestDistSq = d;
      bestIndex = i;
    }
  }
  final alignedFrom = bestIndex == 0
      ? source
      : <Offset>[...source.sublist(bestIndex), ...source.sublist(0, bestIndex)];

  final clamped = t.isFinite ? t.clamp(0.0, 1.0) : 0.0;
  if (clamped == 0.0) return alignedFrom;
  if (clamped == 1.0) return target;

  return [
    for (var i = 0; i < kLassoLoopPointCount; i++) Offset.lerp(alignedFrom[i], target[i], clamped)!,
  ];
}

/// Resolves which card and sub-region a world-space lasso stroke targets.
///
/// [stepAnchors] maps each `stepId` to its measured local-space sub-region
/// rectangles (relative to `placedStep.rect.topLeft`). When a measured anchor
/// matches, [EduLassoRegionHit.worldRect] is that translated anchor rectangle;
/// otherwise it falls back to the step card's world rectangle.
EduLassoRegionHit? hitTestLassoRegion({
  required List<Offset> points,
  required EduBoardLayout layout,
  required Map<String, Map<EduCueTarget, Rect>> stepAnchors,
  Set<String> unlockedPredictStepIds = const {},
  double zoom = 1.0,
}) {
  if (points.isEmpty || layout.steps.isEmpty) return null;
  final gesture = classifyLassoGesture(points, zoom: zoom);
  final hit = switch (gesture) {
    EduLassoGesture.tap => _hitTestTap(_boundsOf(points).center, layout, stepAnchors),
    EduLassoGesture.line => _hitTestLine(points, layout, stepAnchors),
    EduLassoGesture.loop => _hitTestLoop(points, layout, stepAnchors),
  };
  if (hit == null || hit.target == EduCueTarget.card) return hit;
  final placed = layout.steps[hit.stepId]!;
  final step = placed.step;
  if (step.predict == null) return hit;

  // A reset can precede the new measurements. Conversely a remounted card
  // can lose the answer widget before the page drops its unlock. Require
  // both a measured region and permission to select an answer.
  final hasMedia = (step.formula?.trim().isNotEmpty ?? false) || step.lab != null || step.uiJson != null;
  final prompt = hit.target == EduCueTarget.body && hasMedia && step.body.trim().isNotEmpty;
  final visible = unlockedPredictStepIds.contains(step.id) || hit.target == EduCueTarget.title || prompt;
  if (visible && hit.worldRect != placed.rect) return hit;
  return EduLassoRegionHit(stepId: step.id, stepOrder: step.order, target: EduCueTarget.card, worldRect: placed.rect);
}

/// Selects student handwriting strokes actually enclosed or touched by a
/// world-space lasso stroke, preserving stroke order and never falling back to
/// an unrelated ink cluster.
///
/// - For [EduLassoGesture.loop]: matches strokes with any sample point inside
///   the closed polygon (ray casting) or any segment crossing/touching a
///   polygon edge.
/// - For [EduLassoGesture.line] / [EduLassoGesture.tap]: matches strokes within
///   a zoom-normalized hit tolerance of the stroke polyline or tap point.
List<EduInkStroke> selectInkStrokesInLasso(
  List<Offset> lassoPoints,
  List<EduInkStroke> strokes, {
  double zoom = 1.0,
}) {
  if (lassoPoints.isEmpty || strokes.isEmpty) return const [];
  final poly = <Offset>[
    for (final p in lassoPoints)
      if (p.dx.isFinite && p.dy.isFinite) p,
  ];
  if (poly.isEmpty) return const [];

  final k = zoom.isFinite && zoom > 0 ? zoom : 1.0;
  final gesture = classifyLassoGesture(poly, zoom: k);
  final selected = <EduInkStroke>[];

  final isExplicitClosedPoly =
      poly.length >= 4 &&
      (poly.first - poly.last).distance <= 1e-3 &&
      _boundsOf(poly).width > 1e-3 &&
      _boundsOf(poly).height > 1e-3;
  if ((gesture == EduLassoGesture.loop && poly.length >= 3) || isExplicitClosedPoly) {
    final polyBounds = _boundsOf(poly);
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (!_strokeBoundsOverlap(stroke, polyBounds.inflate(stroke.width * 0.5 + 1.0))) {
        continue;
      }
      if (_strokeHitsClosedPolygon(stroke, poly)) {
        selected.add(stroke);
      }
    }
    return List.unmodifiable(selected);
  }

  if (gesture == EduLassoGesture.line && poly.length >= 2) {
    final radius = 20.0 / k;
    final lineBounds = _boundsOf(poly).inflate(radius);
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (!_strokeBoundsOverlap(stroke, lineBounds.inflate(stroke.width * 0.5 + 1.0))) {
        continue;
      }
      if (_strokeHitsPolyline(stroke, poly, radius)) {
        selected.add(stroke);
      }
    }
    return List.unmodifiable(selected);
  }

  final tapCenter = _boundsOf(poly).center;
  final tapRadius = 22.0 / k;
  final tapBounds = Rect.fromCircle(center: tapCenter, radius: tapRadius);
  for (final stroke in strokes) {
    if (stroke.points.isEmpty) continue;
    if (!_strokeBoundsOverlap(stroke, tapBounds.inflate(stroke.width * 0.5 + 1.0))) {
      continue;
    }
    if (_strokeHitsSegmentWithExtras(stroke, tapCenter, tapCenter, tapRadius)) {
      selected.add(stroke);
    }
  }
  return List.unmodifiable(selected);
}

/// Resolves the world-space rectangle for drawing a cue or tightened lasso ring
/// around [target] on [stepId].
///
/// Uses the card's measured local anchor when available, falls back to a
/// bounded proportional estimate inside the card for unmeasured sub-regions,
/// and returns the full card rect for [EduCueTarget.card].
Rect? resolveCueTargetWorldRect(
  String stepId,
  EduCueTarget target,
  EduBoardLayout layout,
  Map<String, Map<EduCueTarget, Rect>> stepAnchors,
) {
  final placed = layout.steps[stepId];
  if (placed == null) return null;
  return resolveEduCueTargetRect(
    cardRect: placed.rect,
    step: placed.step,
    target: target,
    measuredAnchors: stepAnchors[stepId],
  );
}

Rect? _measuredTargetRect(Rect card, EduCueTarget target, Rect? local) {
  if (target == EduCueTarget.card || local == null || !local.isFinite || local.isEmpty) return null;
  return local.shift(card.topLeft);
}

final _tallFormulaRe = RegExp(r'\\(?:int|sum|prod|[dt]?frac|begin|cases|lim)|\\\\');

/// Resolves a card-local anchor into world space. Only visual highlights opt
/// into extra space around a measured formula or the entire card.
Rect resolveEduCueTargetRect({
  required Rect cardRect,
  required EduBoardStep step,
  required EduCueTarget target,
  Map<EduCueTarget, Rect>? measuredAnchors,
  double formulaPadX = 0,
  double formulaPadY = 0,
  double cardInflate = 0,
}) {
  final measured = _measuredTargetRect(cardRect, target, measuredAnchors?[target]);
  if (measured != null) {
    if (target != EduCueTarget.formula || (formulaPadX == 0 && formulaPadY == 0)) return measured;
    // Keep the usual 8-unit gutter without trimming an edge-aligned formula.
    return Rect.fromLTRB(
      measured.left - math.min(formulaPadX, math.max(0.0, measured.left - cardRect.left - 8)),
      measured.top - formulaPadY,
      measured.right + math.min(formulaPadX, math.max(0.0, cardRect.right - 8 - measured.right)),
      measured.bottom + formulaPadY,
    );
  }

  final h = cardRect.height;
  final labTop = h * 0.55;
  final hasLab = step.lab != null || step.uiJson != null;
  final bodyBottom = hasLab ? labTop : h - math.min(14.0, h * 0.08);
  // Scale the title/formula stack together on short cards, leaving room
  // for the body even below a tall formula.
  final scale = math.min(1.0, bodyBottom / 120.0);
  Rect band(double inset, double top, double bottom) {
    final dx = math.min(inset, cardRect.width * 0.08);
    return Rect.fromLTRB(cardRect.left + dx, cardRect.top + top, cardRect.right - dx, cardRect.top + bottom);
  }

  late final formula = step.formula?.trim() ?? '';
  late final formulaBottom = formula.isEmpty ? 46.0 : (_tallFormulaRe.hasMatch(formula) ? 100.0 : 80.0);
  return switch (target) {
    EduCueTarget.card => cardRect.inflate(cardInflate),
    EduCueTarget.title => band(12, 6 * scale, 36 * scale),
    EduCueTarget.formula => band(16, (formula.isEmpty ? 12 : 42) * scale, formulaBottom * scale),
    EduCueTarget.body => band(14, (formulaBottom + 6) * scale, bodyBottom),
    EduCueTarget.lab => band(14, labTop, h - math.min(12.0, h * 0.06)),
  };
}

EduLassoRegionHit? _hitTestTap(
  Offset point,
  EduBoardLayout layout,
  Map<String, Map<EduCueTarget, Rect>> stepAnchors,
) {
  EduPlacedStep? matched;
  var bestDist = 36.0;
  var bestContainingArea = double.infinity;

  for (final placed in layout.steps.values) {
    final rect = placed.rect;
    if (rect.contains(point)) {
      final area = rect.width * rect.height;
      if (bestDist > 0 || area < bestContainingArea) {
        bestDist = 0.0;
        bestContainingArea = area;
        matched = placed;
      }
      continue;
    }
    if (bestDist == 0.0) continue;
    final d = _pointToRectDistance(point, rect);
    if (d <= bestDist) {
      bestDist = d;
      matched = placed;
    }
  }
  if (matched == null) return null;

  final anchors = stepAnchors[matched.step.id];
  if (anchors != null && anchors.isNotEmpty) {
    EduCueTarget? bestTarget;
    Rect? bestWorld;
    var bestArea = double.infinity;
    for (final MapEntry(key: target, value: local) in anchors.entries) {
      final world = _measuredTargetRect(matched.rect, target, local);
      if (world == null) continue;
      if (!world.contains(point)) continue;
      final area = world.width * world.height;
      if (area < bestArea) {
        bestArea = area;
        bestTarget = target;
        bestWorld = world;
      }
    }
    if (bestTarget != null && bestWorld != null) {
      return EduLassoRegionHit(
        stepId: matched.step.id,
        stepOrder: matched.step.order,
        target: bestTarget,
        worldRect: bestWorld,
      );
    }
  }

  return EduLassoRegionHit(
    stepId: matched.step.id,
    stepOrder: matched.step.order,
    target: EduCueTarget.card,
    worldRect: matched.rect,
  );
}

EduLassoRegionHit? _hitTestLine(
  List<Offset> points,
  EduBoardLayout layout,
  Map<String, Map<EduCueTarget, Rect>> stepAnchors,
) {
  final box = _boundsOf(points);
  final lineY = box.center.dy;
  // An underline refers to the content immediately above it (~28 world units tall).
  final bandLeft = box.width >= 1.0 ? box.left : box.center.dx - 6.0;
  final bandRight = box.width >= 1.0 ? box.right : box.center.dx + 6.0;
  final aboveBand = Rect.fromLTRB(bandLeft, lineY - 28.0, bandRight, lineY);

  EduPlacedStep? bestAnchorCard;
  EduCueTarget? bestAnchorTarget;
  Rect? bestAnchorWorld;
  var bestAnchorOverlap = 0.0;

  EduPlacedStep? bestCard;
  var bestCardOverlap = 0.0;

  for (final placed in layout.steps.values) {
    final cardOverlap = _overlapArea(aboveBand, placed.rect);
    if (cardOverlap <= 0) continue;
    if (cardOverlap > bestCardOverlap) {
      bestCardOverlap = cardOverlap;
      bestCard = placed;
    }

    final anchors = stepAnchors[placed.step.id];
    if (anchors == null || anchors.isEmpty) continue;
    for (final MapEntry(key: target, value: local) in anchors.entries) {
      final world = _measuredTargetRect(placed.rect, target, local);
      if (world == null) continue;
      final overlap = _overlapArea(aboveBand, world);
      if (overlap > bestAnchorOverlap) {
        bestAnchorOverlap = overlap;
        bestAnchorCard = placed;
        bestAnchorTarget = target;
        bestAnchorWorld = world;
      }
    }
  }

  if (bestAnchorCard != null && bestAnchorTarget != null && bestAnchorWorld != null) {
    return EduLassoRegionHit(
      stepId: bestAnchorCard.step.id,
      stepOrder: bestAnchorCard.step.order,
      target: bestAnchorTarget,
      worldRect: bestAnchorWorld,
    );
  }

  if (bestCard != null) {
    return EduLassoRegionHit(
      stepId: bestCard.step.id,
      stepOrder: bestCard.step.order,
      target: EduCueTarget.card,
      worldRect: bestCard.rect,
    );
  }

  return _hitTestTap(Offset(box.center.dx, lineY), layout, stepAnchors);
}

EduLassoRegionHit? _hitTestLoop(
  List<Offset> points,
  EduBoardLayout layout,
  Map<String, Map<EduCueTarget, Rect>> stepAnchors,
) {
  final box = _boundsOf(points);
  EduPlacedStep? bestCard;
  var bestCardOverlap = 0.0;

  for (final placed in layout.steps.values) {
    final overlap = _overlapArea(box, placed.rect);
    if (overlap > bestCardOverlap) {
      bestCardOverlap = overlap;
      bestCard = placed;
    }
  }
  if (bestCard == null) return null;

  final anchors = stepAnchors[bestCard.step.id];
  if (anchors != null && anchors.isNotEmpty) {
    EduCueTarget? bestTarget;
    Rect? bestWorld;
    var bestOverlap = 0.0;
    for (final MapEntry(key: target, value: local) in anchors.entries) {
      final world = _measuredTargetRect(bestCard.rect, target, local);
      if (world == null) continue;
      final overlap = _overlapArea(box, world);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        bestTarget = target;
        bestWorld = world;
      }
    }
    if (bestTarget != null && bestWorld != null) {
      return EduLassoRegionHit(
        stepId: bestCard.step.id,
        stepOrder: bestCard.step.order,
        target: bestTarget,
        worldRect: bestWorld,
      );
    }
  }

  // Keep the full-card hit box for an unmeasured loop, but infer its
  // label from the same bands used for painting and tightening the ring.
  final step = bestCard.step;
  // The equation number is drawn separately to the right of the measured
  // formula. A loop on the number still belongs to the same equation row.
  final formula = _measuredTargetRect(bestCard.rect, EduCueTarget.formula, anchors?[EduCueTarget.formula]);
  if (formula != null &&
      (step.tag?.trim().isNotEmpty ?? false) &&
      box.center.dx >= formula.right &&
      box.center.dy >= formula.top &&
      box.center.dy < formula.bottom) {
    return EduLassoRegionHit(
      stepId: step.id, stepOrder: step.order, target: EduCueTarget.formula, worldRect: formula,
    );
  }
  var estimated = EduCueTarget.card;
  var nearest = double.infinity;
  for (final target in [
    EduCueTarget.title,
    if (step.formula?.trim().isNotEmpty ?? false) EduCueTarget.formula,
    if (step.body.trim().isNotEmpty) EduCueTarget.body,
    if (step.lab != null || step.uiJson != null) EduCueTarget.lab,
  ]) {
    final rect = resolveEduCueTargetRect(cardRect: bestCard.rect, step: step, target: target, measuredAnchors: anchors);
    final distance = _pointToRectDistance(box.center, rect);
    if (distance < nearest) {
      nearest = distance;
      estimated = target;
    }
  }
  return EduLassoRegionHit(stepId: step.id, stepOrder: step.order, target: estimated, worldRect: bestCard.rect);
}

double _cornerClearingExponent(double halfW, double halfH, double rx, double ry, double baseExp) {
  if (halfW <= 0 || halfH <= 0 || rx <= halfW || ry <= halfH) return baseExp;
  final u = halfW / rx;
  final v = halfH / ry;
  if (math.pow(u, baseExp) + math.pow(v, baseExp) <= 0.98) return baseExp;

  final maxRatio = math.max(u, v);
  if (maxRatio >= 0.9999) return 64.0;
  var lo = baseExp;
  var hi = math.max(baseExp, math.log(0.49) / math.log(maxRatio)).clamp(baseExp, 64.0);
  for (var i = 0; i < 16; i++) {
    final mid = (lo + hi) * 0.5;
    if (math.pow(u, mid) + math.pow(v, mid) <= 0.98) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

Offset _superellipsePoint(
  double cx,
  double cy,
  double rx,
  double ry,
  double invPow,
  double angle,
  double wobbleAmp,
  double u,
) {
  final c = math.cos(angle);
  final s = math.sin(angle);
  final dx = rx * (c < 0 ? -1.0 : 1.0) * math.pow(c.abs(), invPow).toDouble();
  final dy = ry * (s < 0 ? -1.0 : 1.0) * math.pow(s.abs(), invPow).toDouble();
  if (wobbleAmp <= 0) return Offset(cx + dx, cy + dy);

  final dist = math.sqrt(dx * dx + dy * dy);
  if (dist <= 1e-6) return Offset(cx + dx, cy + dy);

  // Strictly non-negative deterministic outward wave plus a gentle pen-lift
  // flare on the overshoot tail so the curve never dips inside the target rect.
  final wave = 0.5 + 0.30 * math.sin(angle * 3.0 + 0.7) + 0.20 * math.cos(angle * 5.0 - 0.4);
  final tailLift = u > 0.88 ? ((u - 0.88) / 0.12) * 0.45 : 0.0;
  final radialExtra = wobbleAmp * (wave + tailLift);
  return Offset(cx + dx + (dx / dist) * radialExtra, cy + dy + (dy / dist) * radialExtra);
}

Rect _boundsOf(List<Offset> points) {
  var left = points.first.dx;
  var top = points.first.dy;
  var right = left;
  var bottom = top;
  for (var i = 1; i < points.length; i++) {
    final p = points[i];
    if (p.dx < left) left = p.dx;
    if (p.dy < top) top = p.dy;
    if (p.dx > right) right = p.dx;
    if (p.dy > bottom) bottom = p.dy;
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

double _polylineLength(List<Offset> points) {
  var len = 0.0;
  for (var i = 1; i < points.length; i++) {
    len += (points[i] - points[i - 1]).distance;
  }
  return len;
}

double _signedArea(List<Offset> points) {
  if (points.length < 3) return 0.0;
  var sum = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    sum += a.dx * b.dy - b.dx * a.dy;
  }
  return sum * 0.5;
}

double _overlapArea(Rect a, Rect b) {
  final inter = a.intersect(b);
  if (inter.width <= 0 || inter.height <= 0) return 0.0;
  return inter.width * inter.height;
}

double _pointToRectDistance(Offset p, Rect r) {
  final cx = p.dx.clamp(r.left, r.right);
  final cy = p.dy.clamp(r.top, r.bottom);
  return (p - Offset(cx, cy)).distance;
}

bool _strokeBoundsOverlap(EduInkStroke stroke, Rect target) {
  final b = stroke.bounds;
  if (!b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite) {
    return false;
  }
  return b.overlaps(target);
}

bool _pointInPolygon(Offset p, List<Offset> poly) {
  if (poly.length < 3) return false;
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final pi = poly[i];
    final pj = poly[j];
    final intersects =
        ((pi.dy > p.dy) != (pj.dy > p.dy)) &&
        (p.dx < (pj.dx - pi.dx) * (p.dy - pi.dy) / (pj.dy - pi.dy) + pi.dx);
    if (intersects) inside = !inside;
  }
  return inside;
}

bool _strokeHitsClosedPolygon(EduInkStroke stroke, List<Offset> poly) {
  for (final p in stroke.points) {
    if (_pointInPolygon(p, poly)) return true;
  }
  for (final wing in stroke.extras) {
    for (final p in wing) {
      if (_pointInPolygon(p, poly)) return true;
    }
  }
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    if (_strokeHitsSegmentWithExtras(stroke, poly[j], poly[i], 0.0)) {
      return true;
    }
  }
  return false;
}

bool _strokeHitsPolyline(EduInkStroke stroke, List<Offset> poly, double radius) {
  for (var i = 1; i < poly.length; i++) {
    if (_strokeHitsSegmentWithExtras(stroke, poly[i - 1], poly[i], radius)) {
      return true;
    }
  }
  return false;
}

bool _strokeHitsSegmentWithExtras(EduInkStroke stroke, Offset a, Offset b, double radius) {
  if (strokeIntersectsSegment(stroke, a, b, radius)) return true;
  if (stroke.extras.isEmpty) return false;
  final hitR = radius + stroke.width * 0.5;
  final hitRSq = hitR * hitR;
  for (final wing in stroke.extras) {
    if (wing.isEmpty) continue;
    if (_pointToSegmentDistSq(wing.first, a, b) <= hitRSq) return true;
    for (var i = 1; i < wing.length; i++) {
      final p0 = wing[i - 1];
      final p1 = wing[i];
      if (_segmentsIntersect(p0, p1, a, b)) return true;
      if (_pointToSegmentDistSq(p1, a, b) <= hitRSq ||
          _pointToSegmentDistSq(a, p0, p1) <= hitRSq ||
          _pointToSegmentDistSq(b, p0, p1) <= hitRSq) {
        return true;
      }
    }
  }
  return false;
}

double _pointToSegmentDistSq(Offset p, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final norm = dx * dx + dy * dy;
  final t = norm > 0 ? (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / norm).clamp(0.0, 1.0) : 0.0;
  final ex = p.dx - (a.dx + dx * t);
  final ey = p.dy - (a.dy + dy * t);
  return ex * ex + ey * ey;
}

bool _segmentsIntersect(Offset p0, Offset p1, Offset a, Offset b) {
  final cross = (b.dx - a.dx) * (p1.dy - p0.dy) - (b.dy - a.dy) * (p1.dx - p0.dx);
  if (cross.abs() < 1e-9) return false;
  final t = ((p0.dx - a.dx) * (p1.dy - p0.dy) - (p0.dy - a.dy) * (p1.dx - p0.dx)) / cross;
  final s = ((p0.dx - a.dx) * (b.dy - a.dy) - (p0.dy - a.dy) * (b.dx - a.dx)) / cross;
  return t >= 0 && t <= 1 && s >= 0 && s <= 1;
}
