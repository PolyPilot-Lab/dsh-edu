import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_lasso.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:flutter_test/flutter_test.dart';

List<Offset> _circlePoints(Offset center, double rx, double ry, int count, {double start = 0, double sweep = math.pi * 2}) {
  return [
    for (var i = 0; i < count; i++)
      Offset(
        center.dx + rx * math.cos(start + sweep * i / count),
        center.dy + ry * math.sin(start + sweep * i / count),
      ),
  ];
}

EduBoardLayout _sampleLayout({bool withLab = false}) {
  final s1 = EduBoardStep(
    id: 's1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.derivation,
    title: '链式求导',
    body: '先对外层求导，再乘以内层导数。',
    formula: r"f'(x) = 3(x^2+1)^2 \cdot 2x",
    lab: withLab ? const EduLabTangent(coefficient: 1, power: 2, at: 1) : null,
  );
  final s2 = EduBoardStep(
    id: 's2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.result,
    title: '代入求值',
    body: '把 x = 1 代入导式得到 24。',
    formula: r"f'(1) = 24",
  );
  return EduBoardLayout(
    columns: const [
      EduPlacedColumn(visualIndex: 0, title: '主推导', left: 100, width: 380, bottom: 520, isContinuation: false),
    ],
    steps: {
      's1': EduPlacedStep(step: s1, visualColumn: 0, rect: const Rect.fromLTWH(100, 50, 380, 220)),
      's2': EduPlacedStep(step: s2, visualColumn: 0, rect: const Rect.fromLTWH(100, 290, 380, 200)),
    },
    bounds: const Rect.fromLTRB(100, 50, 480, 490),
  );
}

Map<String, Map<EduCueTarget, Rect>> _sampleAnchors() => {
  's1': {
    EduCueTarget.title: const Rect.fromLTWH(16, 12, 348, 36),
    EduCueTarget.formula: const Rect.fromLTWH(16, 58, 348, 48),
    EduCueTarget.body: const Rect.fromLTWH(16, 114, 348, 46),
    EduCueTarget.lab: const Rect.fromLTWH(16, 166, 348, 44),
  },
  's2': {
    EduCueTarget.title: const Rect.fromLTWH(16, 12, 348, 36),
    EduCueTarget.formula: const Rect.fromLTWH(16, 58, 348, 44),
    EduCueTarget.body: const Rect.fromLTWH(16, 110, 348, 76),
  },
};

bool _pointInPolygon(Offset p, List<Offset> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final pi = poly[i];
    final pj = poly[j];
    final intersects = ((pi.dy > p.dy) != (pj.dy > p.dy)) &&
        (p.dx < (pj.dx - pi.dx) * (p.dy - pi.dy) / (pj.dy - pi.dy) + pi.dx);
    if (intersects) inside = !inside;
  }
  return inside;
}

void main() {
  group('classifyLassoGesture', () {
    test('classifies empty, single point, and small jitter as tap', () {
      expect(classifyLassoGesture(const []), EduLassoGesture.tap);
      expect(classifyLassoGesture(const [Offset(50, 50)]), EduLassoGesture.tap);
      expect(
        classifyLassoGesture(const [Offset(50, 50), Offset(54, 52), Offset(52, 55), Offset(55, 53)]),
        EduLassoGesture.tap,
      );
    });

    test('classifies wide horizontal stroke (120x8) as line', () {
      final line = [
        for (var i = 0; i <= 10; i++) Offset(20.0 + i * 12.0, 100.0 + (i.isEven ? 0.0 : 8.0)),
      ];
      expect(classifyLassoGesture(line), EduLassoGesture.line);
    });

    test('classifies closed and nearly-closed loops (including wide formula loops) as loop', () {
      final closedCircle = _circlePoints(const Offset(100, 100), 40, 35, 16);
      expect(classifyLassoGesture(closedCircle), EduLassoGesture.loop);

      // Hand-drawn slightly open loop (closure <= 0.5 * span).
      final openLoop = _circlePoints(const Offset(100, 100), 45, 32, 14, sweep: math.pi * 1.72);
      expect(classifyLassoGesture(openLoop), EduLassoGesture.loop);

      // Wide formula ring where width > height * 2.2 must still be a loop.
      final wideFormulaLoop = _circlePoints(const Offset(200, 100), 90, 22, 20);
      expect(classifyLassoGesture(wideFormulaLoop), EduLassoGesture.loop);
    });

    test('respects zoom scaling for gesture thresholds', () {
      // A 10x10 world stroke is tiny at zoom 1.0 (tap), but 30x30 screen px at zoom 3.0.
      final smallLoop = _circlePoints(const Offset(50, 50), 10, 10, 12);
      expect(classifyLassoGesture(smallLoop, zoom: 0.5), EduLassoGesture.tap);
      expect(classifyLassoGesture(smallLoop, zoom: 2.0), EduLassoGesture.loop);

      // A 28x4 horizontal swipe is a line when zoomed in (36/2 = 18), tap when zoomed out.
      final shortSwipe = const [Offset(0, 0), Offset(14, 2), Offset(28, 4)];
      expect(classifyLassoGesture(shortSwipe, zoom: 2.0), EduLassoGesture.line);
      expect(classifyLassoGesture(shortSwipe, zoom: 0.4), EduLassoGesture.tap);
    });

    test('uses width>=height fallback for intermediate non-loop strokes', () {
      final vertical = const [Offset(50, 20), Offset(52, 50), Offset(50, 80)];
      expect(classifyLassoGesture(vertical), EduLassoGesture.tap);

      final diagonalWide = const [Offset(0, 0), Offset(30, 10), Offset(60, 35)];
      expect(classifyLassoGesture(diagonalWide), EduLassoGesture.line);
    });
  });

  group('resamplePolyline', () {
    test('handles empty, zero count, and single point safely', () {
      expect(resamplePolyline(const [], 10), isEmpty);
      expect(resamplePolyline(const [Offset(1, 2)], 0), isEmpty);
      expect(resamplePolyline(const [Offset(1, 2)], 1), const [Offset(1, 2)]);
      expect(resamplePolyline(const [Offset(3, 4)], 4), List.filled(4, const Offset(3, 4)));
      expect(resamplePolyline(const [Offset(5, 5), Offset(5, 5)], 3), List.filled(3, const Offset(5, 5)));
    });

    test('preserves endpoints and produces uniform arc spacing when open', () {
      const poly = [Offset(0, 0), Offset(10, 0), Offset(10, 10)];
      final res = resamplePolyline(poly, 5, closed: false);
      expect(res.length, 5);
      expect(res.first, const Offset(0, 0));
      expect(res.last, const Offset(10, 10));
      for (var i = 1; i < res.length; i++) {
        expect((res[i] - res[i - 1]).distance, closeTo(5.0, 1e-6));
      }
    });

    test('closes the perimeter evenly without duplicate seam vertex when closed', () {
      const square = [Offset(0, 0), Offset(10, 0), Offset(10, 10), Offset(0, 10)];
      final res = resamplePolyline(square, 8, closed: true);
      expect(res.length, 8);
      expect(res.first, const Offset(0, 0));
      for (var i = 0; i < res.length; i++) {
        final next = res[(i + 1) % res.length];
        expect((next - res[i]).distance, closeTo(5.0, 1e-6));
      }
    });
  });

  group('superellipseLoop', () {
    test('returns 48 deterministic points enclosing target with pad margin', () {
      for (final target in const [
        Rect.fromLTWH(20, 30, 80, 32),
        Rect.fromLTWH(100, 80, 320, 44),
        Rect.fromLTWH(100, 50, 380, 220),
      ]) {
        final loopA = superellipseLoop(target, pad: 8.0);
        final loopB = superellipseLoop(target, pad: 8.0);

        expect(loopA.length, kLassoLoopPointCount);
        expect(loopA, equals(loopB));

        var left = double.infinity;
        var top = double.infinity;
        var right = double.negativeInfinity;
        var bottom = double.negativeInfinity;
        for (final p in loopA) {
          expect(target.contains(p), isFalse, reason: 'Point $p dipped inside $target');
          if (p.dx < left) left = p.dx;
          if (p.dy < top) top = p.dy;
          if (p.dx > right) right = p.dx;
          if (p.dy > bottom) bottom = p.dy;
        }

        expect(left, lessThan(target.left));
        expect(top, lessThan(target.top));
        expect(right, greaterThan(target.right));
        expect(bottom, greaterThan(target.bottom));

        // Verify all four corners of target sit inside the closed loop polygon.
        final closedPoly = loopA.take(44).toList();
        for (final corner in [target.topLeft, target.topRight, target.bottomLeft, target.bottomRight]) {
          expect(_pointInPolygon(corner, closedPoly), isTrue, reason: 'Corner $corner outside loop for $target');
        }
      }
    });
  });

  group('morphLoopPoints', () {
    test('matches aligned source at t=0, target at t=1, and midpoint at t=0.5', () {
      const targetRect = Rect.fromLTWH(120, 100, 160, 44);
      // Hand stroke starting at angle 0 (opposite side of superellipse startAngle).
      final from = _circlePoints(targetRect.center, 95, 36, 18, start: 0);
      final to = superellipseLoop(targetRect);

      final at0 = morphLoopPoints(from, to, 0.0);
      final atHalf = morphLoopPoints(from, to, 0.5);
      final at1 = morphLoopPoints(from, to, 1.0);

      expect(at0.length, kLassoLoopPointCount);
      expect(atHalf.length, kLassoLoopPointCount);
      expect(at1.length, kLassoLoopPointCount);

      // Start alignment picks the source vertex nearest `to.first`.
      expect((at0.first - to.first).distance, lessThan(30.0));
      // At t=1 we land identically on `to`.
      for (var i = 0; i < kLassoLoopPointCount; i++) {
        expect(at1[i].dx, closeTo(to[i].dx, 1e-9));
        expect(at1[i].dy, closeTo(to[i].dy, 1e-9));
        // Continuity: t=0.5 is exact midpoint between t=0 and t=1.
        expect(atHalf[i].dx, closeTo((at0[i].dx + at1[i].dx) * 0.5, 1e-6));
        expect(atHalf[i].dy, closeTo((at0[i].dy + at1[i].dy) * 0.5, 1e-6));
      }

      // Opposite winding hand stroke must not collapse through center at t=0.5.
      final reversedFrom = from.reversed.toList();
      final reversedHalf = morphLoopPoints(reversedFrom, to, 0.5);
      for (final p in reversedHalf) {
        expect((p - targetRect.center).distance, greaterThan(18.0));
      }
    });

    test('clamps out-of-range t and handles empty inputs safely', () {
      final to = superellipseLoop(const Rect.fromLTWH(0, 0, 100, 40));
      expect(morphLoopPoints(const [], const [], 0.5), isEmpty);
      expect(morphLoopPoints(const [], to, 0.5), equals(to));
      expect(morphLoopPoints(to, to, -0.5), equals(morphLoopPoints(to, to, 0.0)));
      expect(morphLoopPoints(to, to, 1.5), equals(morphLoopPoints(to, to, 1.0)));
    });
  });

  group('hitTestLassoRegion & resolveCueTargetWorldRect', () {
    test('tap hits measured title, formula, body, lab, or falls back to card and blank null', () {
      final layout = _sampleLayout(withLab: true);
      final anchors = _sampleAnchors();

      // Card s1 starts at (100, 50).
      final hitTitle = hitTestLassoRegion(points: const [Offset(180, 75)], layout: layout, stepAnchors: anchors);
      expect(hitTitle?.stepId, 's1');
      expect(hitTitle?.stepOrder, 0);
      expect(hitTitle?.target, EduCueTarget.title);
      expect(hitTitle?.worldRect, const Rect.fromLTWH(116, 62, 348, 36));

      final hitFormula = hitTestLassoRegion(points: const [Offset(200, 130)], layout: layout, stepAnchors: anchors);
      expect(hitFormula?.target, EduCueTarget.formula);
      expect(hitFormula?.worldRect, const Rect.fromLTWH(116, 108, 348, 48));

      final hitBody = hitTestLassoRegion(points: const [Offset(200, 185)], layout: layout, stepAnchors: anchors);
      expect(hitBody?.target, EduCueTarget.body);
      expect(hitBody?.worldRect, const Rect.fromLTWH(116, 164, 348, 46));

      final hitLab = hitTestLassoRegion(points: const [Offset(200, 235)], layout: layout, stepAnchors: anchors);
      expect(hitLab?.target, EduCueTarget.lab);
      expect(hitLab?.worldRect, const Rect.fromLTWH(116, 216, 348, 44));

      // Tap inside card margin (outside all sub-anchors) -> card rect.
      final hitMargin = hitTestLassoRegion(points: const [Offset(105, 55)], layout: layout, stepAnchors: anchors);
      expect(hitMargin?.stepId, 's1');
      expect(hitMargin?.target, EduCueTarget.card);
      expect(hitMargin?.worldRect, const Rect.fromLTWH(100, 50, 380, 220));

      // Tap within 36px tolerance outside card edge still resolves to card.
      final hitNear = hitTestLassoRegion(points: const [Offset(80, 120)], layout: layout, stepAnchors: anchors);
      expect(hitNear?.stepId, 's1');
      expect(hitNear?.target, EduCueTarget.card);

      // Tap far away in blank space -> null.
      final hitBlank = hitTestLassoRegion(points: const [Offset(900, 900)], layout: layout, stepAnchors: anchors);
      expect(hitBlank, isNull);
    });

    test('line underline targets the region directly above the stroke', () {
      final layout = _sampleLayout(withLab: true);
      final anchors = _sampleAnchors();

      // Formula world rect is y in [108, 156]; draw horizontal underline right below at y=160.
      final underlineFormula = [
        for (var i = 0; i <= 8; i++) Offset(140.0 + i * 25.0, 160.0 + (i.isEven ? 0.0 : 3.0)),
      ];
      final hit = hitTestLassoRegion(points: underlineFormula, layout: layout, stepAnchors: anchors);
      expect(hit?.stepId, 's1');
      expect(hit?.target, EduCueTarget.formula);
      expect(hit?.worldRect, const Rect.fromLTWH(116, 108, 348, 48));

      // Underline in empty space far from any card -> null.
      final blankLine = const [Offset(700, 700), Offset(760, 702), Offset(820, 700)];
      expect(hitTestLassoRegion(points: blankLine, layout: layout, stepAnchors: anchors), isNull);
    });

    test('loop hits largest overlapping measured sub-region', () {
      final layout = _sampleLayout(withLab: true);
      final anchors = _sampleAnchors();

      // Circle around s2's formula (s2 top=290, formula world y in [348, 392]).
      final loop = _circlePoints(const Offset(260, 370), 90, 26, 16);
      final hit = hitTestLassoRegion(points: loop, layout: layout, stepAnchors: anchors);
      expect(hit?.stepId, 's2');
      expect(hit?.stepOrder, 1);
      expect(hit?.target, EduCueTarget.formula);
      expect(hit?.worldRect, const Rect.fromLTWH(116, 348, 348, 44));
    });

    test('loop falls back to relative-y estimation when anchors are missing', () {
      final layoutWithLab = _sampleLayout(withLab: true);
      const emptyAnchors = <String, Map<EduCueTarget, Rect>>{};

      // s1 rect is top=50, height=220 (0.55*220 = 121).
      final loopTitle = _circlePoints(const Offset(260, 82), 60, 20, 14); // relY = 32 < 60
      final hitTitle = hitTestLassoRegion(points: loopTitle, layout: layoutWithLab, stepAnchors: emptyAnchors);
      expect(hitTitle?.target, EduCueTarget.title);
      expect(hitTitle?.worldRect, const Rect.fromLTWH(100, 50, 380, 220));

      final loopFormula = _circlePoints(const Offset(260, 132), 60, 20, 14); // relY = 82 < 110
      final hitFormula = hitTestLassoRegion(points: loopFormula, layout: layoutWithLab, stepAnchors: emptyAnchors);
      expect(hitFormula?.target, EduCueTarget.formula);

      final loopLab = _circlePoints(const Offset(260, 215), 60, 24, 14); // relY = 165 > 121 & has lab
      final hitLab = hitTestLassoRegion(points: loopLab, layout: layoutWithLab, stepAnchors: emptyAnchors);
      expect(hitLab?.target, EduCueTarget.lab);

      // Without lab, lower area falls back to body.
      final layoutNoLab = _sampleLayout(withLab: false);
      final hitBody = hitTestLassoRegion(points: loopLab, layout: layoutNoLab, stepAnchors: emptyAnchors);
      expect(hitBody?.target, EduCueTarget.body);
    });

    test('resolveCueTargetWorldRect translates measured anchors and estimates missing ones', () {
      final layout = _sampleLayout(withLab: true);
      final anchors = _sampleAnchors();
      final cardRect = layout.steps['s1']!.rect;

      expect(resolveCueTargetWorldRect('missing', EduCueTarget.card, layout, anchors), isNull);
      expect(resolveCueTargetWorldRect('s1', EduCueTarget.card, layout, anchors), cardRect);
      expect(
        resolveCueTargetWorldRect('s1', EduCueTarget.formula, layout, anchors),
        const Rect.fromLTWH(116, 108, 348, 48),
      );

      // Missing anchors: returns bounded sub-rectangles strictly inside cardRect.
      for (final target in const [EduCueTarget.title, EduCueTarget.formula, EduCueTarget.body, EduCueTarget.lab]) {
        final est = resolveCueTargetWorldRect('s1', target, layout, const {});
        expect(est, isNotNull);
        expect(est!.width, greaterThan(0));
        expect(est.height, greaterThan(0));
        expect(est.left, greaterThanOrEqualTo(cardRect.left));
        expect(est.right, lessThanOrEqualTo(cardRect.right));
        expect(est.top, greaterThanOrEqualTo(cardRect.top));
        expect(est.bottom, lessThanOrEqualTo(cardRect.bottom));
      }
    });
  });
}
