// Pure-Dart geometric shape recognizer, canonical stroke synthesizer, and
// deterministic 350ms Hold-to-Snap dwell tracker for handwriting ink.
//
// Recognizes hand-drawn straight lines, arrows, circles, ellipses, triangles,
// and axis-aligned or rotated rectangles with confidence scoring, angle
// snapping, and crisp resampled canonical polylines. Zero imports from lib/ui/.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// Canonical geometric primitives recognized by [EduShapeRecognizer].
enum EduRecognizedShapeKind {
  line('直线'),
  arrow('箭头'),
  circle('正圆'),
  ellipse('椭圆'),
  triangle('三角形'),
  rectangle('矩形');

  const EduRecognizedShapeKind(this.labelZh);

  /// Concise Simplified Chinese label for Academic Studio HUD badges.
  final String labelZh;
}

/// Result returned when a freehand stroke matches a canonical geometric shape.
final class EduShapeRecognitionResult {
  EduShapeRecognitionResult({
    required this.kind,
    required this.confidence,
    required List<Offset> snappedPoints,
    required this.boundingBox,
    this.axisAlignedAngleRad,
    List<List<Offset>> arrowheadWings = const [],
  }) : snappedPoints = List.unmodifiable(snappedPoints),
       arrowheadWings = List.unmodifiable([for (final w in arrowheadWings) List<Offset>.unmodifiable(w)]);

  final EduRecognizedShapeKind kind;

  /// Match confidence in `0.0..1.0`.
  final double confidence;

  /// Clean, high-resolution canonical polyline ready to replace the raw stroke.
  final List<Offset> snappedPoints;

  /// Axis-aligned bounding box of [snappedPoints].
  final Rect boundingBox;

  /// Orientation angle in radians (snapped to cardinal/45° axes when within
  /// `snapAngleDeg`). `null` for rotation-invariant circles or unsnapped shapes.
  final double? axisAlignedAngleRad;

  /// Optional separated arrowhead wing polylines for multi-path ink renderers
  /// (each wing is `[barbTip, arrowTip]`). Empty for non-arrow shapes.
  final List<List<Offset>> arrowheadWings;

  /// Localized Chinese shape name (`直线`/`箭头`/`正圆`/`椭圆`/`三角形`/`矩形`).
  String get labelZh => kind.labelZh;
}

/// Pure-Dart geometric shape recognizer for Hold-to-Snap handwriting ink.
abstract final class EduShapeRecognizer {
  static const int _minRawPoints = 4;
  static const double _minPathLength = 20.0;
  static const double _minDiagonal = 14.0;
  static const int _resampleCount = 96;
  static const int _circleSegments = 64;
  static const int _lineSegments = 24;
  static const int _polygonEdgeSegments = 16;

  /// Analyzes [rawPoints] and returns a canonical [EduShapeRecognitionResult]
  /// if confidence meets or exceeds [minConfidence], otherwise returns `null`.
  ///
  /// Handles degenerate, tiny, duplicate, or non-finite inputs cleanly without
  /// throwing.
  static EduShapeRecognitionResult? recognize(
    List<Offset> rawPoints, {
    double minConfidence = 0.72,
    double snapAngleDeg = 7.0,
  }) {
    if (rawPoints.length < _minRawPoints) return null;
    if (!minConfidence.isFinite || !snapAngleDeg.isFinite) return null;

    final clampedMinConf = minConfidence.clamp(0.0, 1.0);
    final snapAngleRad = snapAngleDeg.clamp(0.0, 44.0) * math.pi / 180.0;

    // Reject strokes containing any non-finite or absurd coordinates.
    for (final p in rawPoints) {
      if (!p.dx.isFinite || !p.dy.isFinite || p.dx.abs() > 1e8 || p.dy.abs() > 1e8) {
        return null;
      }
    }

    final cleaned = _deduplicate(rawPoints, minStep: 0.4);
    if (cleaned.length < 2) return null;

    final pathLen = _polylineLength(cleaned);
    final bounds = _computeBounds(cleaned);
    final diag = _hypot(bounds.width, bounds.height);
    if (pathLen < _minPathLength || diag < _minDiagonal) return null;

    final uniform = _resampleUniform(cleaned, _resampleCount);

    final candidates = <EduShapeRecognitionResult>[];

    // 1. Evaluate open-stroke primitives (straight line & single/dual-barb arrow).
    final lineCandidate = _tryRecognizeLine(
      cleaned: cleaned,
      uniform: uniform,
      pathLen: pathLen,
      snapAngleRad: snapAngleRad,
    );
    if (lineCandidate != null) candidates.add(lineCandidate);

    final arrowCandidate = _tryRecognizeArrow(
      cleaned: cleaned,
      pathLen: pathLen,
      snapAngleRad: snapAngleRad,
    );
    if (arrowCandidate != null) candidates.add(arrowCandidate);

    // 2. Evaluate closed-loop primitives (circle, ellipse, triangle, rectangle).
    final loopInfo = _extractClosedLoop(cleaned, pathLen, diag);
    if (loopInfo != null) {
      final loopUniform = _resampleUniform(loopInfo.points, _resampleCount);
      final loopLen = _polylineLength(loopInfo.points);
      final loopBounds = _computeBounds(loopInfo.points);
      final loopDiag = _hypot(loopBounds.width, loopBounds.height);

      if (loopLen >= _minPathLength && loopDiag >= _minDiagonal) {
        final signedArea = _signedArea(loopUniform);
        final absArea = signedArea.abs();
        final closedPerim = loopLen + (loopInfo.points.first - loopInfo.points.last).distance;
        final iq = closedPerim > 1e-6 ? (4.0 * math.pi * absArea) / (closedPerim * closedPerim) : 0.0;

        // Require meaningful enclosed area (rejects collapsed lines and figure-8s).
        if (iq >= 0.28) {
          final conicCandidate = _tryRecognizeCircleOrEllipse(
            loopUniform: loopUniform,
            diag: loopDiag,
            snapAngleRad: snapAngleRad,
          );
          if (conicCandidate != null) candidates.add(conicCandidate);

          final polyCandidates = _tryRecognizePolygons(
            loopUniform: loopUniform,
            loopLen: closedPerim,
            diag: loopDiag,
            snapAngleRad: snapAngleRad,
          );
          candidates.addAll(polyCandidates);
        }
      }
    }

    if (candidates.isEmpty) return null;

    // Pick the strongest candidate, preferring arrow over line if both somehow match
    // because an arrow has an explicit barb feature that a plain line lacks.
    candidates.sort((a, b) => b.confidence.compareTo(a.confidence));
    var best = candidates.first;
    if (best.kind == EduRecognizedShapeKind.line && arrowCandidate != null) {
      if (arrowCandidate.confidence >= clampedMinConf && arrowCandidate.confidence >= best.confidence - 0.06) {
        best = arrowCandidate;
      }
    }

    return best.confidence >= clampedMinConf ? best : null;
  }

  /// Ramer-Douglas-Peucker polyline simplification keeping endpoints and any
  /// vertex deviating farther than [epsilon] from its chord.
  static List<Offset> rdpSimplify(List<Offset> points, double epsilon) {
    if (points.length <= 2 || !epsilon.isFinite || epsilon <= 0) {
      return List<Offset>.of(points);
    }

    final keep = List<bool>.filled(points.length, false);
    keep[0] = true;
    keep[points.length - 1] = true;

    final stack = <(int, int)>[(0, points.length - 1)];
    final epsSq = epsilon * epsilon;

    while (stack.isNotEmpty) {
      final (start, end) = stack.removeLast();
      if (end - start <= 1) continue;

      final a = points[start];
      final b = points[end];
      var maxDistSq = -1.0;
      var maxIdx = -1;

      for (var i = start + 1; i < end; i++) {
        final dSq = _pointToSegmentDistSq(points[i], a, b);
        if (dSq > maxDistSq) {
          maxDistSq = dSq;
          maxIdx = i;
        }
      }

      if (maxDistSq > epsSq && maxIdx > start && maxIdx < end) {
        keep[maxIdx] = true;
        stack.add((start, maxIdx));
        stack.add((maxIdx, end));
      }
    }

    final out = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      if (keep[i]) out.add(points[i]);
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Line Recognizer
  // ---------------------------------------------------------------------------

  static EduShapeRecognitionResult? _tryRecognizeLine({
    required List<Offset> cleaned,
    required List<Offset> uniform,
    required double pathLen,
    required double snapAngleRad,
  }) {
    final p0 = cleaned.first;
    final p1 = cleaned.last;
    final chord = (p1 - p0).distance;
    if (chord < 20.0) return null;

    final smoothed = _smoothPolyline(uniform, passes: 2);
    final smoothLen = _polylineLength(smoothed);
    if (smoothLen <= 1e-6) return null;

    final smoothEff = (chord / smoothLen).clamp(0.0, 1.0);
    final rawEff = (chord / pathLen).clamp(0.0, 1.0);
    if (smoothEff < 0.91 || rawEff < 0.72) return null;

    final dir = (p1 - p0) / chord;

    // Perpendicular deviation and forward monotonicity along the chord.
    var sumPerpSq = 0.0;
    var maxPerp = 0.0;
    var reversalLen = 0.0;
    var prevProj = 0.0;
    var minProj = 0.0;
    var maxProj = chord;

    for (var i = 0; i < uniform.length; i++) {
      final rel = uniform[i] - p0;
      final proj = rel.dx * dir.dx + rel.dy * dir.dy;
      final perp = (rel.dx * dir.dy - rel.dy * dir.dx).abs();
      sumPerpSq += perp * perp;
      if (perp > maxPerp) maxPerp = perp;
      if (proj < minProj) minProj = proj;
      if (proj > maxProj) maxProj = proj;
      if (i > 0 && proj < prevProj) {
        reversalLen += prevProj - proj;
      }
      prevProj = proj;
    }

    final rmsNorm = math.sqrt(sumPerpSq / uniform.length) / chord;
    final maxNorm = maxPerp / chord;
    final reversalRatio = reversalLen / math.max(1.0, pathLen);
    final overshootRatio = (math.max(0.0, -minProj) + math.max(0.0, maxProj - chord)) / chord;

    if (rmsNorm > 0.055 || maxNorm > 0.12 || reversalRatio > 0.08 || overshootRatio > 0.10) {
      return null;
    }

    final confidence = (1.0 -
            5.2 * rmsNorm -
            1.5 * maxNorm -
            1.4 * (1.0 - smoothEff) -
            2.2 * reversalRatio -
            1.5 * overshootRatio)
        .clamp(0.0, 1.0);

    // Fit TLS direction for cleaner orientation before angle snapping.
    final rawAngle = math.atan2(p1.dy - p0.dy, p1.dx - p0.dx);
    final snappedAngle = _snapAngleToStep(rawAngle, math.pi / 4.0, snapAngleRad);
    final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
    final snappedDir = Offset(math.cos(snappedAngle), math.sin(snappedAngle));
    final half = chord * 0.5;
    final start = mid - snappedDir * half;
    final end = mid + snappedDir * half;

    final snapped = _sampleLine(start, end, _lineSegments);
    return EduShapeRecognitionResult(
      kind: EduRecognizedShapeKind.line,
      confidence: confidence,
      snappedPoints: snapped,
      boundingBox: _computeBounds(snapped),
      axisAlignedAngleRad: _normalizeAngle(snappedAngle),
    );
  }

  // ---------------------------------------------------------------------------
  // Arrow Recognizer (single-barb & dual-barb continuous strokes)
  // ---------------------------------------------------------------------------

  static EduShapeRecognitionResult? _tryRecognizeArrow({
    required List<Offset> cleaned,
    required double pathLen,
    required double snapAngleRad,
  }) {
    if (cleaned.length < 5 || pathLen < 42.0) return null;

    final tail = cleaned.first;

    // Locate the arrow tip: first peak achieving >= 96% of max distance from tail
    // before the stroke reverses into the barb(s).
    var maxDistFromTail = 0.0;
    for (final p in cleaned) {
      final d = (p - tail).distance;
      if (d > maxDistFromTail) maxDistFromTail = d;
    }
    if (maxDistFromTail < 36.0) return null;

    final peakThreshold = maxDistFromTail * 0.96;
    var tipIdx = -1;
    var peakDist = -1.0;
    for (var i = 2; i < cleaned.length - 1; i++) {
      final d = (cleaned[i] - tail).distance;
      if (d >= peakThreshold) {
        if (d >= peakDist) {
          peakDist = d;
          tipIdx = i;
        }
      } else if (tipIdx != -1 && d < peakDist - 3.0) {
        // Left the tip peak heading backwards into the barb.
        break;
      }
    }
    if (tipIdx < 2 || tipIdx >= cleaned.length - 1) return null;

    final shaftRaw = cleaned.sublist(0, tipIdx + 1);
    final headRaw = cleaned.sublist(tipIdx);
    final tip = cleaned[tipIdx];

    final shaftChord = (tip - tail).distance;
    final shaftArc = _polylineLength(shaftRaw);
    final headArc = _polylineLength(headRaw);

    // Shaft must be substantial; head must exist yet remain proportional to shaft.
    if (shaftChord < 36.0) return null;
    if (headArc < math.max(9.0, shaftChord * 0.07) || headArc > shaftChord * 1.25) return null;

    // Endpoint should remain in the tip region (rejects closed triangles / U-turns).
    final endToTail = (cleaned.last - tail).distance;
    if (endToTail < shaftChord * 0.50) return null;

    // Verify shaft straightness.
    final shaftUniform = _resampleUniform(shaftRaw, 48);
    final shaftSmoothed = _smoothPolyline(shaftUniform, passes: 2);
    final shaftSmoothEff = (shaftChord / math.max(1e-6, _polylineLength(shaftSmoothed))).clamp(0.0, 1.0);
    if (shaftSmoothEff < 0.90 || shaftChord / math.max(1e-6, shaftArc) < 0.72) return null;

    final u = (tip - tail) / shaftChord;
    final n = Offset(-u.dy, u.dx);

    var shaftPerpSq = 0.0;
    var shaftMaxPerp = 0.0;
    var shaftReversal = 0.0;
    var prevProj = 0.0;
    for (var i = 0; i < shaftUniform.length; i++) {
      final rel = shaftUniform[i] - tail;
      final proj = rel.dx * u.dx + rel.dy * u.dy;
      final perp = (rel.dx * n.dx + rel.dy * n.dy).abs();
      shaftPerpSq += perp * perp;
      if (perp > shaftMaxPerp) shaftMaxPerp = perp;
      if (i > 0 && proj < prevProj) shaftReversal += prevProj - proj;
      prevProj = proj;
    }

    final shaftRmsNorm = math.sqrt(shaftPerpSq / shaftUniform.length) / shaftChord;
    final shaftMaxNorm = shaftMaxPerp / shaftChord;
    final shaftRevRatio = shaftReversal / math.max(1.0, shaftArc);
    if (shaftRmsNorm > 0.06 || shaftMaxNorm > 0.13 || shaftRevRatio > 0.08) return null;

    // Analyze arrowhead barbs in the tip-centered local frame (-u backwards, ±n lateral).
    var maxBack = 0.0;
    var maxForwardOvershoot = 0.0;
    var maxPosLat = 0.0;
    var maxNegLat = 0.0;
    var bestPosBarb = Offset.zero;
    var bestNegBarb = Offset.zero;
    var maxPosBarbLen = 0.0;
    var maxNegBarbLen = 0.0;

    for (final p in headRaw) {
      final rel = p - tip;
      final back = -(rel.dx * u.dx + rel.dy * u.dy);
      final lat = rel.dx * n.dx + rel.dy * n.dy;
      if (back > maxBack) maxBack = back;
      if (-back > maxForwardOvershoot) maxForwardOvershoot = -back;
      final dist = rel.distance;
      if (lat > 0) {
        if (lat > maxPosLat) maxPosLat = lat;
        if (dist > maxPosBarbLen) {
          maxPosBarbLen = dist;
          bestPosBarb = Offset(back, lat.abs());
        }
      } else if (lat < 0) {
        if (-lat > maxNegLat) maxNegLat = -lat;
        if (dist > maxNegBarbLen) {
          maxNegBarbLen = dist;
          bestNegBarb = Offset(back, lat.abs());
        }
      }
    }

    final maxLat = math.max(maxPosLat, maxNegLat);
    if (maxForwardOvershoot > math.max(10.0, shaftChord * 0.10)) return null;
    if (maxBack < math.max(6.0, shaftChord * 0.05) || maxBack > shaftChord * 0.45) return null;
    if (maxLat < math.max(4.5, shaftChord * 0.035) || maxLat > shaftChord * 0.38) return null;

    // Validate barb angle(s) relative to -u (authentic arrowhead cone: 12°..65°).
    bool validBarb(Offset b, double len) {
      if (len < math.max(8.0, shaftChord * 0.06)) return false;
      if (b.dx <= 0 || b.dy <= 0) return false;
      final deg = math.atan2(b.dy, b.dx) * 180.0 / math.pi;
      return deg >= 12.0 && deg <= 65.0;
    }

    final hasPos = validBarb(bestPosBarb, maxPosBarbLen);
    final hasNeg = validBarb(bestNegBarb, maxNegBarbLen);
    if (!hasPos && !hasNeg) return null;

    // Measure ideal barb angle score (sweet spot around 25°..42°).
    double barbAnglePenalty(Offset b) {
      final deg = math.atan2(b.dy, b.dx) * 180.0 / math.pi;
      if (deg >= 20.0 && deg <= 48.0) return 0.0;
      return (math.min((deg - 20.0).abs(), (deg - 48.0).abs()) / 40.0).clamp(0.0, 0.25);
    }

    final dualBarb = hasPos && hasNeg;
    final anglePenalty = dualBarb
        ? 0.5 * (barbAnglePenalty(bestPosBarb) + barbAnglePenalty(bestNegBarb))
        : barbAnglePenalty(hasPos ? bestPosBarb : bestNegBarb);

    // Check symmetry bonus/penalty when dual-barb.
    var symmetryPenalty = 0.0;
    if (dualBarb) {
      final minLen = math.min(maxPosBarbLen, maxNegBarbLen);
      final maxLen = math.max(maxPosBarbLen, maxNegBarbLen);
      symmetryPenalty = (1.0 - minLen / math.max(1e-6, maxLen)) * 0.10;
    }

    final confidence = (0.94 +
            (dualBarb ? 0.05 : -0.02) -
            4.2 * shaftRmsNorm -
            1.2 * shaftMaxNorm -
            1.1 * (1.0 - shaftSmoothEff) -
            anglePenalty -
            symmetryPenalty)
        .clamp(0.0, 1.0);

    // Synthesize crisp canonical arrow with snapped shaft & symmetric wings.
    final rawAngle = math.atan2(tip.dy - tail.dy, tip.dx - tail.dx);
    final snappedAngle = _snapAngleToStep(rawAngle, math.pi / 4.0, snapAngleRad);
    final mid = Offset((tail.dx + tip.dx) * 0.5, (tail.dy + tip.dy) * 0.5);
    final dir = Offset(math.cos(snappedAngle), math.sin(snappedAngle));
    final perp = Offset(-dir.dy, dir.dx);
    final half = shaftChord * 0.5;
    final snappedTail = mid - dir * half;
    final snappedTip = mid + dir * half;

    final observedBarbLen = dualBarb
        ? 0.5 * (maxPosBarbLen + maxNegBarbLen)
        : (hasPos ? maxPosBarbLen : maxNegBarbLen);
    final barbLen = observedBarbLen
        .clamp(shaftChord * 0.13, shaftChord * 0.24)
        .clamp(12.0, 36.0);
    const barbHalfAngle = 28.0 * math.pi / 180.0;
    final cosB = math.cos(barbHalfAngle);
    final sinB = math.sin(barbHalfAngle);

    final barbLeft = snappedTip - dir * (barbLen * cosB) + perp * (barbLen * sinB);
    final barbRight = snappedTip - dir * (barbLen * cosB) - perp * (barbLen * sinB);

    final shaftPts = _sampleLine(snappedTail, snappedTip, _lineSegments);
    final wingLeft = _sampleLine(snappedTip, barbLeft, 6);
    final wingRight = _sampleLine(snappedTip, barbRight, 6);

    // Single continuous canonical polyline: tail -> tip -> barbLeft -> tip -> barbRight.
    final snapped = <Offset>[
      ...shaftPts,
      ...wingLeft.skip(1),
      snappedTip,
      ...wingRight.skip(1),
    ];

    return EduShapeRecognitionResult(
      kind: EduRecognizedShapeKind.arrow,
      confidence: confidence,
      snappedPoints: snapped,
      boundingBox: _computeBounds(snapped),
      axisAlignedAngleRad: _normalizeAngle(snappedAngle),
      arrowheadWings: [
        [barbLeft, snappedTip],
        [barbRight, snappedTip],
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Closed-Loop Extraction (handles small gaps and mild start/end overshoot)
  // ---------------------------------------------------------------------------

  static _ClosedLoopInfo? _extractClosedLoop(List<Offset> cleaned, double pathLen, double diag) {
    if (cleaned.length < 6) return null;

    final endGap = (cleaned.first - cleaned.last).distance;
    final gapRatio = endGap / math.max(1e-6, pathLen);
    final gapDiag = endGap / math.max(1e-6, diag);

    // Standard closure check.
    if (endGap <= math.max(28.0, diag * 0.34) && gapRatio <= 0.22 && gapDiag <= 0.42) {
      return _ClosedLoopInfo(points: cleaned, gapDist: endGap);
    }

    // Check for slight overshoot: closest point pair between first 18% and last 22%.
    final n = cleaned.length;
    final headLimit = math.max(2, (n * 0.18).floor());
    final tailStart = math.min(n - 2, (n * 0.76).ceil());
    if (tailStart <= headLimit + 3) return null;

    var bestDist = double.infinity;
    var bestI = 0;
    var bestJ = n - 1;
    for (var i = 0; i <= headLimit; i++) {
      for (var j = tailStart; j < n; j++) {
        final d = (cleaned[i] - cleaned[j]).distance;
        if (d < bestDist) {
          bestDist = d;
          bestI = i;
          bestJ = j;
        }
      }
    }

    if (bestDist <= math.max(22.0, diag * 0.22)) {
      final trimmed = cleaned.sublist(bestI, bestJ + 1);
      final trimmedLen = _polylineLength(trimmed);
      if (trimmed.length >= 6 && trimmedLen >= pathLen * 0.68) {
        return _ClosedLoopInfo(points: trimmed, gapDist: bestDist);
      }
    }

    return null;
  }

  // ---------------------------------------------------------------------------
  // Circle & Ellipse Recognizer (PCA + least-squares semi-axes + Gauss-Newton)
  // ---------------------------------------------------------------------------

  static EduShapeRecognitionResult? _tryRecognizeCircleOrEllipse({
    required List<Offset> loopUniform,
    required double diag,
    required double snapAngleRad,
  }) {
    final n = loopUniform.length;
    if (n < 8) return null;

    // Initial center: blend bounding-box center & uniform-sample mean to stay
    // resilient against small start/end gaps.
    final bounds = _computeBounds(loopUniform);
    var sumX = 0.0;
    var sumY = 0.0;
    for (final p in loopUniform) {
      sumX += p.dx;
      sumY += p.dy;
    }
    var center = Offset(
      0.65 * (sumX / n) + 0.35 * bounds.center.dx,
      0.65 * (sumY / n) + 0.35 * bounds.center.dy,
    );

    // PCA principal axes around center.
    var cxx = 0.0;
    var cyy = 0.0;
    var cxy = 0.0;
    for (final p in loopUniform) {
      final dx = p.dx - center.dx;
      final dy = p.dy - center.dy;
      cxx += dx * dx;
      cyy += dy * dy;
      cxy += dx * dy;
    }
    cxx /= n;
    cyy /= n;
    cxy /= n;

    var theta = 0.5 * math.atan2(2.0 * cxy, cxx - cyy);
    var e1 = Offset(math.cos(theta), math.sin(theta));
    var e2 = Offset(-e1.dy, e1.dx);

    // Fit semi-axes (a, b) via exact 2x2 least squares on (u^2/a^2 + v^2/b^2 - 1)^2,
    // followed by 3 damped Gauss-Newton steps refining the center (cx, cy).
    (double, double)? fitAxes(Offset c) {
      var sUU = 0.0;
      var sUV = 0.0;
      var sVV = 0.0;
      var sU = 0.0;
      var sV = 0.0;
      var maxAbsU = 0.0;
      var maxAbsV = 0.0;

      for (final p in loopUniform) {
        final dx = p.dx - c.dx;
        final dy = p.dy - c.dy;
        final u = dx * e1.dx + dy * e1.dy;
        final v = dx * e2.dx + dy * e2.dy;
        final u2 = u * u;
        final v2 = v * v;
        sUU += u2 * u2;
        sUV += u2 * v2;
        sVV += v2 * v2;
        sU += u2;
        sV += v2;
        if (u.abs() > maxAbsU) maxAbsU = u.abs();
        if (v.abs() > maxAbsV) maxAbsV = v.abs();
      }

      final det = sUU * sVV - sUV * sUV;
      if (det > 1e-9) {
        final invA2 = (sVV * sU - sUV * sV) / det;
        final invB2 = (sUU * sV - sUV * sU) / det;
        if (invA2 > 1e-12 && invB2 > 1e-12) {
          return (1.0 / math.sqrt(invA2), 1.0 / math.sqrt(invB2));
        }
      }
      if (maxAbsU > 2.0 && maxAbsV > 2.0) {
        return (maxAbsU, maxAbsV);
      }
      return null;
    }

    double radialRmsFor(Offset c, double a, double b) {
      var sq = 0.0;
      for (final p in loopUniform) {
        final dx = p.dx - c.dx;
        final dy = p.dy - c.dy;
        final u = (dx * e1.dx + dy * e1.dy) / a;
        final v = (dx * e2.dx + dy * e2.dy) / b;
        final err = _hypot(u, v) - 1.0;
        sq += err * err;
      }
      return math.sqrt(sq / n);
    }

    var fitted = fitAxes(center);
    if (fitted == null) return null;
    var (a, b) = fitted;
    var bestRms = radialRmsFor(center, a, b);

    // Refine center up to 4 Gauss-Newton iterations.
    final initialCenter = center;
    for (var iter = 0; iter < 4; iter++) {
      var j00 = 0.0;
      var j01 = 0.0;
      var j11 = 0.0;
      var g0 = 0.0;
      var g1 = 0.0;
      final invA2 = 1.0 / (a * a);
      final invB2 = 1.0 / (b * b);

      for (final p in loopUniform) {
        final dx = p.dx - center.dx;
        final dy = p.dy - center.dy;
        final u = dx * e1.dx + dy * e1.dy;
        final v = dx * e2.dx + dy * e2.dy;
        final r = _hypot(u / a, v / b);
        if (r < 1e-6) continue;
        final res = r - 1.0;
        final drDu = -(u * invA2) / r;
        final drDv = -(v * invB2) / r;
        j00 += drDu * drDu;
        j01 += drDu * drDv;
        j11 += drDv * drDv;
        g0 += drDu * res;
        g1 += drDv * res;
      }

      final det = j00 * j11 - j01 * j01;
      if (det.abs() < 1e-12) break;
      final stepU = -(j11 * g0 - j01 * g1) / det;
      final stepV = -(j00 * g1 - j01 * g0) / det;
      final nextCenter = center + e1 * stepU + e2 * stepV;
      if ((nextCenter - initialCenter).distance > diag * 0.25) break;

      final nextAxes = fitAxes(nextCenter);
      if (nextAxes == null) break;
      final nextRms = radialRmsFor(nextCenter, nextAxes.$1, nextAxes.$2);
      if (nextRms + 1e-5 < bestRms) {
        center = nextCenter;
        a = nextAxes.$1;
        b = nextAxes.$2;
        bestRms = nextRms;
      } else {
        break;
      }
    }

    // Ensure a >= b (major axis is e1).
    if (b > a) {
      final tmp = a;
      a = b;
      b = tmp;
      theta = _normalizeAngle(theta + math.pi * 0.5);
      e1 = Offset(math.cos(theta), math.sin(theta));
      e2 = Offset(-e1.dy, e1.dx);
    }

    if (b < 7.0 || a < 10.0) return null;
    final aspectRatio = (b / a).clamp(0.0, 1.0);
    if (aspectRatio < 0.20) return null;

    // Validate radial error, full angular coverage, and single-loop winding.
    var radialSq = 0.0;
    var radialMax = 0.0;
    var totalAngle = 0.0;
    var backwardAngle = 0.0;
    double? prevAngle;
    var windingSign = 0.0;
    const binCount = 12;
    final hitBins = List<bool>.filled(binCount, false);

    // First pass: determine overall winding sign.
    final angles = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      final dx = loopUniform[i].dx - center.dx;
      final dy = loopUniform[i].dy - center.dy;
      final u = (dx * e1.dx + dy * e1.dy) / a;
      final v = (dx * e2.dx + dy * e2.dy) / b;
      final r = _hypot(u, v);
      final err = (r - 1.0).abs();
      radialSq += err * err;
      if (err > radialMax) radialMax = err;

      final ang = math.atan2(v, u);
      angles[i] = ang;
      final bin = (((ang + math.pi) / (2.0 * math.pi)) * binCount).floor().clamp(0, binCount - 1);
      hitBins[bin] = true;

      if (prevAngle != null) {
        totalAngle += _angleDelta(prevAngle, ang);
      }
      prevAngle = ang;
    }

    windingSign = totalAngle >= 0 ? 1.0 : -1.0;
    for (var i = 1; i < n; i++) {
      final d = _angleDelta(angles[i - 1], angles[i]);
      if (d * windingSign < 0) backwardAngle += d.abs();
    }

    final radialRms = math.sqrt(radialSq / n);
    final absTotalAngle = totalAngle.abs();
    final coveredBins = hitBins.where((hit) => hit).length;
    final backRatio = backwardAngle / (2.0 * math.pi);

    // Reject partial arcs, multi-turn spirals, figure-8s, and boxy/spiky loops.
    if (coveredBins < 10) return null;
    if (absTotalAngle < 1.45 * math.pi || absTotalAngle > 2.45 * math.pi) return null;
    if (backRatio > 0.16) return null;
    if (radialRms > 0.105 || radialMax > 0.28) return null;

    if (aspectRatio >= 0.84) {
      // True circle.
      final radius = (a + b) * 0.5;
      var circleSq = 0.0;
      for (final p in loopUniform) {
        final err = (p - center).distance / radius - 1.0;
        circleSq += err * err;
      }
      final circleRms = math.sqrt(circleSq / n);
      final effErr = 0.65 * radialRms + 0.35 * circleRms;
      final confidence = (1.0 - 3.4 * effErr - 0.55 * math.max(0.0, radialMax - 0.12) - 0.5 * backRatio)
          .clamp(0.0, 1.0);

      final snapped = _sampleCircle(center, radius, _circleSegments);
      return EduShapeRecognitionResult(
        kind: EduRecognizedShapeKind.circle,
        confidence: confidence,
        snappedPoints: snapped,
        boundingBox: _computeBounds(snapped),
        axisAlignedAngleRad: null,
      );
    }

    // Ellipse: snap major axis to 0° or 90° when close.
    final snappedAngle = _snapAngleToStep(theta, math.pi * 0.5, snapAngleRad);
    final snappedE1 = Offset(math.cos(snappedAngle), math.sin(snappedAngle));
    final snappedE2 = Offset(-snappedE1.dy, snappedE1.dx);

    final confidence = (1.0 - 3.7 * radialRms - 0.60 * math.max(0.0, radialMax - 0.12) - 0.5 * backRatio)
        .clamp(0.0, 1.0);

    final snapped = _sampleEllipse(center, a, b, snappedE1, snappedE2, _circleSegments);
    return EduShapeRecognitionResult(
      kind: EduRecognizedShapeKind.ellipse,
      confidence: confidence,
      snappedPoints: snapped,
      boundingBox: _computeBounds(snapped),
      axisAlignedAngleRad: _normalizeAngle(snappedAngle),
    );
  }

  // ---------------------------------------------------------------------------
  // Polygon Recognizers (Triangle & Rectangle via RDP + Corner Clustering)
  // ---------------------------------------------------------------------------

  static List<EduShapeRecognitionResult> _tryRecognizePolygons({
    required List<Offset> loopUniform,
    required double loopLen,
    required double diag,
    required double snapAngleRad,
  }) {
    final n = loopUniform.length;
    if (n < 8) return const [];

    // Anchor the cyclic loop at the point farthest from the centroid so the
    // RDP start/end lies right at a true polygon corner instead of mid-edge.
    var cx = 0.0;
    var cy = 0.0;
    for (final p in loopUniform) {
      cx += p.dx;
      cy += p.dy;
    }
    final centroid = Offset(cx / n, cy / n);

    var anchorIdx = 0;
    var maxDistSq = -1.0;
    for (var i = 0; i < n; i++) {
      final dSq = (loopUniform[i] - centroid).distanceSquared;
      if (dSq > maxDistSq) {
        maxDistSq = dSq;
        anchorIdx = i;
      }
    }

    final rotated = <Offset>[
      for (var i = anchorIdx; i < n; i++) loopUniform[i],
      for (var i = 0; i <= anchorIdx; i++) loopUniform[i],
    ];

    EduShapeRecognitionResult? bestTriangle;
    EduShapeRecognitionResult? bestRectangle;

    const epsFactors = <double>[0.024, 0.035, 0.048, 0.065, 0.085];
    for (final factor in epsFactors) {
      final simplified = rdpSimplify(rotated, diag * factor);
      final corners = _clusterAndPruneCorners(simplified, diag);
      if (corners.length == 3) {
        final tri = _evaluateTriangle(
          rawCorners: corners,
          loopUniform: loopUniform,
          loopLen: loopLen,
          diag: diag,
          snapAngleRad: snapAngleRad,
        );
        if (tri != null && (bestTriangle == null || tri.confidence > bestTriangle.confidence)) {
          bestTriangle = tri;
        }
      } else if (corners.length == 4) {
        final rect = _evaluateRectangle(
          rawCorners: corners,
          loopUniform: loopUniform,
          loopLen: loopLen,
          diag: diag,
          snapAngleRad: snapAngleRad,
        );
        if (rect != null && (bestRectangle == null || rect.confidence > bestRectangle.confidence)) {
          bestRectangle = rect;
        }
      } else if (corners.length == 5) {
        // Handle a single rounded corner split into two small bevel corners.
        final mergedTo4 = _mergeShortestBevelEdge(corners, diag);
        if (mergedTo4 != null) {
          final rect = _evaluateRectangle(
            rawCorners: mergedTo4,
            loopUniform: loopUniform,
            loopLen: loopLen,
            diag: diag,
            snapAngleRad: snapAngleRad,
          );
          if (rect != null && (bestRectangle == null || rect.confidence > bestRectangle.confidence)) {
            bestRectangle = rect;
          }
        }
      }
    }

    return [
      ?bestTriangle,
      ?bestRectangle,
    ];
  }

  /// Removes closing duplicate, merges nearby rounded-corner vertex clusters,
  /// and prunes near-collinear mid-edge wobble vertices.
  static List<Offset> _clusterAndPruneCorners(List<Offset> simplified, double diag) {
    if (simplified.length < 4) return const [];
    final verts = List<Offset>.of(simplified);
    if ((verts.first - verts.last).distance < 1e-4) {
      verts.removeLast();
    }
    if (verts.length < 3) return const [];

    final mergeRadius = math.max(8.0, diag * 0.085);
    const minTurnRad = 22.0 * math.pi / 180.0;

    var changed = true;
    var guard = 0;
    while (changed && verts.length > 3 && guard < 16) {
      changed = false;
      guard++;

      // 1. Merge closest adjacent pair if within mergeRadius.
      var shortestIdx = -1;
      var shortestDist = mergeRadius;
      for (var i = 0; i < verts.length; i++) {
        final next = (i + 1) % verts.length;
        final d = (verts[i] - verts[next]).distance;
        if (d < shortestDist) {
          shortestDist = d;
          shortestIdx = i;
        }
      }
      if (shortestIdx != -1) {
        final next = (shortestIdx + 1) % verts.length;
        final mid = Offset(
          (verts[shortestIdx].dx + verts[next].dx) * 0.5,
          (verts[shortestIdx].dy + verts[next].dy) * 0.5,
        );
        verts[shortestIdx] = mid;
        verts.removeAt(next);
        changed = true;
        continue;
      }

      // 2. Remove the most-collinear vertex if exterior turn < minTurnRad.
      var smallestTurn = minTurnRad;
      var smallestIdx = -1;
      for (var i = 0; i < verts.length; i++) {
        final prev = verts[(i - 1 + verts.length) % verts.length];
        final curr = verts[i];
        final next = verts[(i + 1) % verts.length];
        final turn = _exteriorTurnAngle(prev, curr, next);
        if (turn < smallestTurn) {
          smallestTurn = turn;
          smallestIdx = i;
        }
      }
      if (smallestIdx != -1) {
        verts.removeAt(smallestIdx);
        changed = true;
      }
    }

    return verts;
  }

  /// Attempts to collapse one short rounded-corner bevel in a 5-vertex loop
  /// by intersecting its two flanking edges.
  static List<Offset>? _mergeShortestBevelEdge(List<Offset> verts, double diag) {
    if (verts.length != 5) return null;
    var minIdx = 0;
    var minLen = double.infinity;
    for (var i = 0; i < 5; i++) {
      final d = (verts[i] - verts[(i + 1) % 5]).distance;
      if (d < minLen) {
        minLen = d;
        minIdx = i;
      }
    }
    if (minLen > diag * 0.22) return null;

    final pPrev = verts[(minIdx - 1 + 5) % 5];
    final pA = verts[minIdx];
    final pB = verts[(minIdx + 1) % 5];
    final pNext = verts[(minIdx + 2) % 5];

    final hit = _intersectLines(pPrev, pA, pB, pNext);
    final merged = hit != null && (hit - pA).distance < diag * 0.25
        ? hit
        : Offset((pA.dx + pB.dx) * 0.5, (pA.dy + pB.dy) * 0.5);

    final out = <Offset>[];
    for (var i = 0; i < 5; i++) {
      if (i == minIdx) {
        out.add(merged);
      } else if (i == (minIdx + 1) % 5) {
        continue;
      } else {
        out.add(verts[i]);
      }
    }
    return out.length == 4 ? out : null;
  }

  static EduShapeRecognitionResult? _evaluateTriangle({
    required List<Offset> rawCorners,
    required List<Offset> loopUniform,
    required double loopLen,
    required double diag,
    required double snapAngleRad,
  }) {
    if (rawCorners.length != 3) return null;
    if (!_isConvexPolygon(rawCorners)) return null;

    final refined = _refinePolygonCornersByEdgeFit(rawCorners, loopUniform, diag);
    if (!_isConvexPolygon(refined)) return null;

    final edges = <double>[
      (refined[1] - refined[0]).distance,
      (refined[2] - refined[1]).distance,
      (refined[0] - refined[2]).distance,
    ];
    final minEdge = edges.reduce(math.min);
    final maxEdge = edges.reduce(math.max);
    if (minEdge < 16.0 || minEdge / math.max(1e-6, maxEdge) < 0.18) return null;

    for (var i = 0; i < 3; i++) {
      final interior = _interiorAngle(refined[(i + 2) % 3], refined[i], refined[(i + 1) % 3]);
      final deg = interior * 180.0 / math.pi;
      if (deg < 16.0 || deg > 148.0) return null;
    }

    final fit = _measurePolygonFit(refined, loopUniform, loopLen, diag);
    if (fit.rmsNorm > 0.055 || fit.maxNorm > 0.125 || fit.perimRatio < 0.78 || fit.perimRatio > 1.20) {
      return null;
    }
    if (fit.minEdgeCoverage < 0.08) return null;

    // Optional clean base-edge alignment when an edge is nearly horizontal/vertical.
    var snappedCorners = refined;
    double? snappedAxisAngle;
    var bestAxisDelta = snapAngleRad + 1e-6;
    var bestTarget = 0.0;
    for (var i = 0; i < 3; i++) {
      final e = refined[(i + 1) % 3] - refined[i];
      final ang = math.atan2(e.dy, e.dx);
      final target = _snapAngleToStep(ang, math.pi * 0.5, snapAngleRad);
      final delta = _angleDelta(ang, target);
      if (delta.abs() < bestAxisDelta) {
        bestAxisDelta = delta.abs();
        bestTarget = delta;
        snappedAxisAngle = _normalizeAngle(target);
      }
    }
    if (snappedAxisAngle != null && bestTarget.abs() <= snapAngleRad) {
      final center = Offset(
        (refined[0].dx + refined[1].dx + refined[2].dx) / 3.0,
        (refined[0].dy + refined[1].dy + refined[2].dy) / 3.0,
      );
      snappedCorners = [for (final c in refined) _rotateAround(c, center, bestTarget)];
    }

    final confidence = (1.0 -
            5.0 * fit.rmsNorm -
            1.3 * math.max(0.0, fit.maxNorm - 0.035) -
            0.85 * (1.0 - math.min(1.0, fit.perimRatio)))
        .clamp(0.0, 1.0);

    final snapped = _sampleClosedPolygon(snappedCorners, _polygonEdgeSegments);
    return EduShapeRecognitionResult(
      kind: EduRecognizedShapeKind.triangle,
      confidence: confidence,
      snappedPoints: snapped,
      boundingBox: _computeBounds(snapped),
      axisAlignedAngleRad: snappedAxisAngle,
    );
  }

  static EduShapeRecognitionResult? _evaluateRectangle({
    required List<Offset> rawCorners,
    required List<Offset> loopUniform,
    required double loopLen,
    required double diag,
    required double snapAngleRad,
  }) {
    if (rawCorners.length != 4) return null;
    if (!_isConvexPolygon(rawCorners)) return null;

    final refined = _refinePolygonCornersByEdgeFit(rawCorners, loopUniform, diag);
    if (!_isConvexPolygon(refined)) return null;

    // Validate corner near-orthogonality and opposite-edge balance.
    var cornerErrSum = 0.0;
    var maxCornerErr = 0.0;
    final edgeLens = List<double>.filled(4, 0.0);
    for (var i = 0; i < 4; i++) {
      final prev = refined[(i + 3) % 4];
      final curr = refined[i];
      final next = refined[(i + 1) % 4];
      edgeLens[i] = (next - curr).distance;
      final interior = _interiorAngle(prev, curr, next);
      final err = (interior - math.pi * 0.5).abs();
      cornerErrSum += err;
      if (err > maxCornerErr) maxCornerErr = err;
    }

    final meanCornerErr = cornerErrSum * 0.25;
    if (maxCornerErr > 28.0 * math.pi / 180.0 || meanCornerErr > 18.0 * math.pi / 180.0) {
      return null;
    }
    if (edgeLens.reduce(math.min) < 14.0) return null;

    final oppRatio0 = math.min(edgeLens[0], edgeLens[2]) / math.max(1e-6, math.max(edgeLens[0], edgeLens[2]));
    final oppRatio1 = math.min(edgeLens[1], edgeLens[3]) / math.max(1e-6, math.max(edgeLens[1], edgeLens[3]));
    if (oppRatio0 < 0.65 || oppRatio1 < 0.65) return null;

    // Compute 4-fold symmetric orientation across all 4 edges (mod pi/2).
    var sin4 = 0.0;
    var cos4 = 0.0;
    for (var i = 0; i < 4; i++) {
      final v = refined[(i + 1) % 4] - refined[i];
      final len = v.distance;
      final ang = math.atan2(v.dy, v.dx);
      sin4 += len * math.sin(4.0 * ang);
      cos4 += len * math.cos(4.0 * ang);
    }
    var orientRad = 0.25 * math.atan2(sin4, cos4); // In [-pi/4, pi/4].
    if (orientRad.abs() <= snapAngleRad) {
      orientRad = 0.0;
    }

    // Fit exact orthogonal rectangle aligned to orientRad using the 4 edges.
    final u = Offset(math.cos(orientRad), math.sin(orientRad));
    final v = Offset(-u.dy, u.dx);

    var cx = 0.0;
    var cy = 0.0;
    for (final c in refined) {
      cx += c.dx;
      cy += c.dy;
    }
    final center = Offset(cx * 0.25, cy * 0.25);

    // Project refined corners onto (u, v) and take paired min/max means so
    // the snapped box has exact 90° corners matching the drawn extents.
    final us = [for (final c in refined) (c.dx - center.dx) * u.dx + (c.dy - center.dy) * u.dy]..sort();
    final vs = [for (final c in refined) (c.dx - center.dx) * v.dx + (c.dy - center.dy) * v.dy]..sort();
    final uMin = (us[0] + us[1]) * 0.5;
    final uMax = (us[2] + us[3]) * 0.5;
    final vMin = (vs[0] + vs[1]) * 0.5;
    final vMax = (vs[2] + vs[3]) * 0.5;

    final width = uMax - uMin;
    final height = vMax - vMin;
    if (width < 14.0 || height < 14.0) return null;
    if (math.min(width, height) / math.max(width, height) < 0.12) return null;

    final orthoCorners = <Offset>[
      center + u * uMin + v * vMin,
      center + u * uMax + v * vMin,
      center + u * uMax + v * vMax,
      center + u * uMin + v * vMax,
    ];

    final fit = _measurePolygonFit(orthoCorners, loopUniform, loopLen, diag);
    if (fit.rmsNorm > 0.052 || fit.maxNorm > 0.125 || fit.perimRatio < 0.78 || fit.perimRatio > 1.20) {
      return null;
    }
    if (fit.minEdgeCoverage < 0.06) return null;

    final confidence = (1.0 -
            4.8 * fit.rmsNorm -
            1.15 * math.max(0.0, fit.maxNorm - 0.038) -
            0.30 * meanCornerErr -
            0.75 * (1.0 - math.min(1.0, fit.perimRatio)))
        .clamp(0.0, 1.0);

    final snapped = _sampleClosedPolygon(orthoCorners, _polygonEdgeSegments);
    return EduShapeRecognitionResult(
      kind: EduRecognizedShapeKind.rectangle,
      confidence: confidence,
      snappedPoints: snapped,
      boundingBox: _computeBounds(snapped),
      axisAlignedAngleRad: orientRad == 0.0 ? 0.0 : _normalizeAngle(orientRad),
    );
  }

  /// Assigns each uniform loop point to its nearest polygon edge, fits a TLS
  /// line per edge, and intersects adjacent fitted lines to sharpen rounded corners.
  static List<Offset> _refinePolygonCornersByEdgeFit(
    List<Offset> corners,
    List<Offset> loopUniform,
    double diag,
  ) {
    final k = corners.length;
    final buckets = List.generate(k, (_) => <Offset>[]);

    for (final p in loopUniform) {
      var bestEdge = 0;
      var bestDistSq = double.infinity;
      for (var i = 0; i < k; i++) {
        final dSq = _pointToSegmentDistSq(p, corners[i], corners[(i + 1) % k]);
        if (dSq < bestDistSq) {
          bestDistSq = dSq;
          bestEdge = i;
        }
      }
      buckets[bestEdge].add(p);
    }

    final lines = List<(Offset, Offset)?>.filled(k, null);
    for (var i = 0; i < k; i++) {
      final pts = buckets[i];
      if (pts.length >= 3) {
        lines[i] = _fitTlsLine(pts);
      }
      lines[i] ??= (corners[i], corners[(i + 1) % k]);
    }

    final out = <Offset>[];
    for (var i = 0; i < k; i++) {
      final prevLine = lines[(i - 1 + k) % k]!;
      final currLine = lines[i]!;
      final hit = _intersectLines(prevLine.$1, prevLine.$2, currLine.$1, currLine.$2);
      if (hit != null && (hit - corners[i]).distance <= diag * 0.22) {
        out.add(hit);
      } else {
        out.add(corners[i]);
      }
    }
    return out;
  }

  static _PolygonFit _measurePolygonFit(
    List<Offset> corners,
    List<Offset> loopUniform,
    double loopLen,
    double diag,
  ) {
    final k = corners.length;
    var sumSq = 0.0;
    var maxDist = 0.0;
    final edgeCounts = List<int>.filled(k, 0);

    for (final p in loopUniform) {
      var bestDistSq = double.infinity;
      var bestEdge = 0;
      for (var i = 0; i < k; i++) {
        final dSq = _pointToSegmentDistSq(p, corners[i], corners[(i + 1) % k]);
        if (dSq < bestDistSq) {
          bestDistSq = dSq;
          bestEdge = i;
        }
      }
      sumSq += bestDistSq;
      final d = math.sqrt(bestDistSq);
      if (d > maxDist) maxDist = d;
      edgeCounts[bestEdge]++;
    }

    var polyPerim = 0.0;
    for (var i = 0; i < k; i++) {
      polyPerim += (corners[(i + 1) % k] - corners[i]).distance;
    }

    final minCount = edgeCounts.reduce(math.min);
    return _PolygonFit(
      rmsNorm: math.sqrt(sumSq / loopUniform.length) / math.max(1e-6, diag),
      maxNorm: maxDist / math.max(1e-6, diag),
      perimRatio: polyPerim / math.max(1e-6, loopLen),
      minEdgeCoverage: minCount / math.max(1, loopUniform.length),
    );
  }

  // ---------------------------------------------------------------------------
  // Canonical Polyline Generators
  // ---------------------------------------------------------------------------

  static List<Offset> _sampleLine(Offset a, Offset b, int segments) {
    final out = <Offset>[];
    for (var i = 0; i <= segments; i++) {
      final t = i / segments;
      out.add(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
    }
    return out;
  }

  static List<Offset> _sampleCircle(Offset center, double radius, int segments) {
    final out = <Offset>[];
    for (var i = 0; i <= segments; i++) {
      final angle = (2.0 * math.pi * i) / segments;
      if (i == segments) {
        out.add(out.first);
      } else {
        out.add(Offset(center.dx + radius * math.cos(angle), center.dy + radius * math.sin(angle)));
      }
    }
    return out;
  }

  static List<Offset> _sampleEllipse(
    Offset center,
    double a,
    double b,
    Offset e1,
    Offset e2,
    int segments,
  ) {
    final out = <Offset>[];
    for (var i = 0; i <= segments; i++) {
      if (i == segments) {
        out.add(out.first);
      } else {
        final t = (2.0 * math.pi * i) / segments;
        final c = math.cos(t);
        final s = math.sin(t);
        out.add(center + e1 * (a * c) + e2 * (b * s));
      }
    }
    return out;
  }

  static List<Offset> _sampleClosedPolygon(List<Offset> corners, int segmentsPerEdge) {
    final out = <Offset>[];
    final k = corners.length;
    for (var i = 0; i < k; i++) {
      final a = corners[i];
      final b = corners[(i + 1) % k];
      for (var s = 0; s < segmentsPerEdge; s++) {
        final t = s / segmentsPerEdge;
        out.add(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
      }
    }
    out.add(out.first);
    return out;
  }

  // ---------------------------------------------------------------------------
  // Geometry Utilities
  // ---------------------------------------------------------------------------

  static List<Offset> _deduplicate(List<Offset> raw, {required double minStep}) {
    final out = <Offset>[raw.first];
    final minSq = minStep * minStep;
    for (var i = 1; i < raw.length - 1; i++) {
      if ((raw[i] - out.last).distanceSquared >= minSq) {
        out.add(raw[i]);
      }
    }
    if ((raw.last - out.last).distanceSquared >= 1e-8) {
      out.add(raw.last);
    }
    return out;
  }

  static double _hypot(double x, double y) => math.sqrt(x * x + y * y);

  static double _polylineLength(List<Offset> pts) {
    var total = 0.0;
    for (var i = 1; i < pts.length; i++) {
      total += (pts[i] - pts[i - 1]).distance;
    }
    return total;
  }

  static Rect _computeBounds(List<Offset> pts) {
    if (pts.isEmpty) return Rect.zero;
    var left = pts.first.dx;
    var right = pts.first.dx;
    var top = pts.first.dy;
    var bottom = pts.first.dy;
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i];
      if (p.dx < left) left = p.dx;
      if (p.dx > right) right = p.dx;
      if (p.dy < top) top = p.dy;
      if (p.dy > bottom) bottom = p.dy;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  static List<Offset> _resampleUniform(List<Offset> pts, int count) {
    if (pts.length <= 1 || count <= 1) return List<Offset>.of(pts);
    final total = _polylineLength(pts);
    if (total <= 1e-6) return List<Offset>.filled(count, pts.first);

    final step = total / (count - 1);
    final out = <Offset>[pts.first];
    var acc = 0.0;
    var prev = pts.first;

    var i = 1;
    while (i < pts.length && out.length < count - 1) {
      final curr = pts[i];
      final seg = (curr - prev).distance;
      if (acc + seg >= step && seg > 1e-9) {
        final t = (step - acc) / seg;
        final interpolated = Offset(prev.dx + (curr.dx - prev.dx) * t, prev.dy + (curr.dy - prev.dy) * t);
        out.add(interpolated);
        prev = interpolated;
        acc = 0.0;
      } else {
        acc += seg;
        prev = curr;
        i++;
      }
    }
    while (out.length < count) {
      out.add(pts.last);
    }
    return out;
  }

  static List<Offset> _smoothPolyline(List<Offset> pts, {int passes = 1}) {
    if (pts.length <= 2) return pts;
    var cur = pts;
    for (var pass = 0; pass < passes; pass++) {
      final next = List<Offset>.filled(cur.length, Offset.zero);
      next[0] = cur.first;
      next[cur.length - 1] = cur.last;
      for (var i = 1; i < cur.length - 1; i++) {
        next[i] = Offset(
          0.25 * cur[i - 1].dx + 0.5 * cur[i].dx + 0.25 * cur[i + 1].dx,
          0.25 * cur[i - 1].dy + 0.5 * cur[i].dy + 0.25 * cur[i + 1].dy,
        );
      }
      cur = next;
    }
    return cur;
  }

  static double _pointToSegmentDistSq(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.distanceSquared;
    if (lenSq <= 1e-12) return (p - a).distanceSquared;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq).clamp(0.0, 1.0);
    final projX = a.dx + ab.dx * t;
    final projY = a.dy + ab.dy * t;
    final dx = p.dx - projX;
    final dy = p.dy - projY;
    return dx * dx + dy * dy;
  }

  static double _signedArea(List<Offset> pts) {
    var area2 = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      area2 += a.dx * b.dy - b.dx * a.dy;
    }
    return area2 * 0.5;
  }

  static bool _isConvexPolygon(List<Offset> verts) {
    final k = verts.length;
    if (k < 3) return false;
    var sign = 0.0;
    for (var i = 0; i < k; i++) {
      final a = verts[i];
      final b = verts[(i + 1) % k];
      final c = verts[(i + 2) % k];
      final cross = (b.dx - a.dx) * (c.dy - b.dy) - (b.dy - a.dy) * (c.dx - b.dx);
      if (cross.abs() < 1e-4) return false;
      if (sign == 0.0) {
        sign = cross;
      } else if (sign * cross < 0) {
        return false;
      }
    }
    return sign != 0.0;
  }

  static double _exteriorTurnAngle(Offset prev, Offset curr, Offset next) {
    final v1 = curr - prev;
    final v2 = next - curr;
    final m1 = v1.distance;
    final m2 = v2.distance;
    if (m1 < 1e-6 || m2 < 1e-6) return 0.0;
    final cosVal = ((v1.dx * v2.dx + v1.dy * v2.dy) / (m1 * m2)).clamp(-1.0, 1.0);
    return math.acos(cosVal);
  }

  static double _interiorAngle(Offset prev, Offset curr, Offset next) {
    final v1 = prev - curr;
    final v2 = next - curr;
    final m1 = v1.distance;
    final m2 = v2.distance;
    if (m1 < 1e-6 || m2 < 1e-6) return 0.0;
    final cosVal = ((v1.dx * v2.dx + v1.dy * v2.dy) / (m1 * m2)).clamp(-1.0, 1.0);
    return math.acos(cosVal);
  }

  static (Offset, Offset)? _fitTlsLine(List<Offset> pts) {
    if (pts.length < 2) return null;
    var mx = 0.0;
    var my = 0.0;
    for (final p in pts) {
      mx += p.dx;
      my += p.dy;
    }
    mx /= pts.length;
    my /= pts.length;

    var cxx = 0.0;
    var cyy = 0.0;
    var cxy = 0.0;
    for (final p in pts) {
      final dx = p.dx - mx;
      final dy = p.dy - my;
      cxx += dx * dx;
      cyy += dy * dy;
      cxy += dx * dy;
    }
    if (cxx + cyy < 1e-6) return null;
    final theta = 0.5 * math.atan2(2.0 * cxy, cxx - cyy);
    final dir = Offset(math.cos(theta), math.sin(theta));
    final mean = Offset(mx, my);
    return (mean - dir * 100.0, mean + dir * 100.0);
  }

  static Offset? _intersectLines(Offset p1, Offset p2, Offset p3, Offset p4) {
    final x1 = p1.dx;
    final y1 = p1.dy;
    final x2 = p2.dx;
    final y2 = p2.dy;
    final x3 = p3.dx;
    final y3 = p3.dy;
    final x4 = p4.dx;
    final y4 = p4.dy;

    final denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4);
    if (denom.abs() < 1e-6) return null;
    final pre = x1 * y2 - y1 * x2;
    final post = x3 * y4 - y3 * x4;
    final x = (pre * (x3 - x4) - (x1 - x2) * post) / denom;
    final y = (pre * (y3 - y4) - (y1 - y2) * post) / denom;
    if (!x.isFinite || !y.isFinite) return null;
    return Offset(x, y);
  }

  static Offset _rotateAround(Offset p, Offset center, double angleRad) {
    final dx = p.dx - center.dx;
    final dy = p.dy - center.dy;
    final c = math.cos(angleRad);
    final s = math.sin(angleRad);
    return Offset(center.dx + dx * c - dy * s, center.dy + dx * s + dy * c);
  }

  static double _snapAngleToStep(double angleRad, double stepRad, double toleranceRad) {
    if (toleranceRad <= 0) return angleRad;
    final nearest = (angleRad / stepRad).round() * stepRad;
    final diff = _angleDelta(angleRad, nearest).abs();
    return diff <= toleranceRad ? nearest : angleRad;
  }

  static double _angleDelta(double fromRad, double toRad) {
    var d = toRad - fromRad;
    while (d > math.pi) {
      d -= 2.0 * math.pi;
    }
    while (d < -math.pi) {
      d += 2.0 * math.pi;
    }
    return d;
  }

  static double _normalizeAngle(double rad) {
    var a = rad;
    while (a > math.pi) {
      a -= 2.0 * math.pi;
    }
    while (a <= -math.pi) {
      a += 2.0 * math.pi;
    }
    return a == -0.0 ? 0.0 : a;
  }
}

final class _ClosedLoopInfo {
  const _ClosedLoopInfo({required this.points, required this.gapDist});
  final List<Offset> points;
  final double gapDist;
}

final class _PolygonFit {
  const _PolygonFit({
    required this.rmsNorm,
    required this.maxNorm,
    required this.perimRatio,
    required this.minEdgeCoverage,
  });

  final double rmsNorm;
  final double maxNorm;
  final double perimRatio;
  final double minEdgeCoverage;
}

/// Deterministic pure-Dart state machine for GoodNotes-style **Hold-to-Snap**.
///
/// Feed pointer coordinates `(point, timeMs)` as the user draws; once the
/// pointer has traveled at least [minPathLength] (`36dp` default) and then
/// dwells within [dwellRadius] (`6dp` default) for at least [holdDurationMs]
/// (`350ms` default), [EduShapeRecognizer.recognize] fires once per stroke.
final class EduHoldToSnapTracker {
  EduHoldToSnapTracker({
    this.holdDurationMs = 350,
    this.dwellRadius = 6.0,
    this.minPathLength = 36.0,
    this.minConfidence = 0.72,
    this.snapAngleDeg = 7.0,
  });

  final int holdDurationMs;
  final double dwellRadius;
  final double minPathLength;
  final double minConfidence;
  final double snapAngleDeg;

  final List<Offset> _points = <Offset>[];
  double _pathLength = 0.0;
  Offset? _dwellAnchor;
  int? _dwellStartMs;
  int? _evaluatedDwellStartMs;
  bool _hasSnapped = false;
  EduShapeRecognitionResult? _lastResult;

  /// Whether this stroke has already snapped to a canonical shape.
  bool get hasSnapped => _hasSnapped;

  /// Accumulated stroke arc length in logical/world units.
  double get pathLength => _pathLength;

  /// Number of finite samples recorded for the current stroke.
  int get sampleCount => _points.length;

  /// The last recognized shape for the current stroke, if any.
  EduShapeRecognitionResult? get lastResult => _lastResult;

  /// Unmodifiable view of the recorded raw stroke points.
  List<Offset> get points => List<Offset>.unmodifiable(_points);

  /// Clears all state for the next stroke.
  void reset() {
    _points.clear();
    _pathLength = 0.0;
    _dwellAnchor = null;
    _dwellStartMs = null;
    _evaluatedDwellStartMs = null;
    _hasSnapped = false;
    _lastResult = null;
  }

  /// Feeds a new pointer sample `(point, timeMs)` and returns a recognized
  /// [EduShapeRecognitionResult] on the exact instant the hold threshold is
  /// satisfied, or `null` otherwise.
  EduShapeRecognitionResult? addSample(Offset point, int timeMs) {
    if (_hasSnapped) return null;
    if (!point.dx.isFinite || !point.dy.isFinite) return null;

    if (_points.isEmpty) {
      _points.add(point);
      _dwellAnchor = point;
      _dwellStartMs = timeMs;
      return null;
    }

    final step = (point - _points.last).distance;
    _pathLength += step;
    _points.add(point);

    final anchor = _dwellAnchor!;
    if ((point - anchor).distance > dwellRadius) {
      _dwellAnchor = point;
      _dwellStartMs = timeMs;
      _evaluatedDwellStartMs = null;
      return null;
    }

    if (timeMs < _dwellStartMs!) {
      _dwellStartMs = timeMs;
      return null;
    }

    return checkDwell(timeMs);
  }

  /// Evaluates dwell completion at [currentTimeMs] even when the pointer is
  /// completely stationary and no new move events are arriving.
  EduShapeRecognitionResult? checkDwell(int currentTimeMs) {
    if (_hasSnapped) return null;
    final dwellStart = _dwellStartMs;
    if (dwellStart == null || _points.length < 4) return null;
    if (_pathLength < minPathLength) return null;

    final elapsed = currentTimeMs - dwellStart;
    if (elapsed < holdDurationMs) return null;
    if (_evaluatedDwellStartMs == dwellStart) return null;

    _evaluatedDwellStartMs = dwellStart;
    final result = EduShapeRecognizer.recognize(
      _points,
      minConfidence: minConfidence,
      snapAngleDeg: snapAngleDeg,
    );
    if (result != null) {
      _hasSnapped = true;
      _lastResult = result;
    }
    return result;
  }
}
