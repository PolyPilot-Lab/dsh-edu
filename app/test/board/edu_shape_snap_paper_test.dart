import 'dart:math' as math;

import 'package:dsh_app/board/edu_shape_recognizer.dart';
import 'package:dsh_app/ui/board/edu_paper_background.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deterministic synthetic hand-drawn noise helper (no flakiness across runs).
double _jitter(int i, double amp) => math.sin(i * 1.91 + 0.37) * amp * 0.65 + math.cos(i * 3.17) * amp * 0.35;

List<Offset> _noisyLine(Offset a, Offset b, {int samples = 36, double noise = 2.4}) {
  final dir = b - a;
  final len = dir.distance;
  final n = len > 0 ? Offset(-dir.dy / len, dir.dx / len) : Offset.zero;
  return [
    for (var i = 0; i <= samples; i++)
      Offset.lerp(a, b, i / samples)! + n * (i == 0 || i == samples ? 0.0 : _jitter(i, noise)),
  ];
}

List<Offset> _noisyEllipse({
  required Offset center,
  required double rx,
  required double ry,
  double rotationRad = 0.0,
  double startRad = 0.0,
  double sweepRad = 2.0 * math.pi,
  int samples = 72,
  double noise = 2.8,
}) {
  final c = math.cos(rotationRad);
  final s = math.sin(rotationRad);
  final pts = <Offset>[];
  for (var i = 0; i <= samples; i++) {
    final t = startRad + sweepRad * (i / samples);
    final jitter = _jitter(i, noise);
    final lx = (rx + jitter) * math.cos(t);
    final ly = (ry + jitter * 0.85) * math.sin(t);
    pts.add(Offset(center.dx + lx * c - ly * s, center.dy + lx * s + ly * c));
  }
  return pts;
}

List<Offset> _noisyPolygon(
  List<Offset> corners, {
  int perEdge = 18,
  double noise = 2.2,
  int startOffset = 0,
}) {
  final raw = <Offset>[];
  for (var e = 0; e < corners.length; e++) {
    final a = corners[e];
    final b = corners[(e + 1) % corners.length];
    final seg = _noisyLine(a, b, samples: perEdge, noise: noise);
    raw.addAll(e == 0 ? seg : seg.skip(1));
  }
  if (startOffset == 0) return raw;
  // Rotate stroke start into the middle of an edge to stress mid-edge start handling.
  final loop = raw.sublist(0, raw.length - 1);
  final idx = startOffset % loop.length;
  return [
    ...loop.sublist(idx),
    ...loop.sublist(0, idx + 1),
  ];
}

List<Offset> _extractDistinctCorners(List<Offset> closedPolyline, {double minTurnDeg = 20.0}) {
  final pts = (closedPolyline.first - closedPolyline.last).distance < 1e-3
      ? closedPolyline.sublist(0, closedPolyline.length - 1)
      : closedPolyline;
  final out = <Offset>[];
  final minRad = minTurnDeg * math.pi / 180.0;
  for (var i = 0; i < pts.length; i++) {
    final prev = pts[(i - 1 + pts.length) % pts.length];
    final curr = pts[i];
    final next = pts[(i + 1) % pts.length];
    final v1 = curr - prev;
    final v2 = next - curr;
    final m1 = v1.distance;
    final m2 = v2.distance;
    if (m1 < 1e-6 || m2 < 1e-6) continue;
    final cosVal = ((v1.dx * v2.dx + v1.dy * v2.dy) / (m1 * m2)).clamp(-1.0, 1.0);
    if (math.acos(cosVal) >= minRad) {
      out.add(curr);
    }
  }
  return out;
}

Widget _wrapApp(
  Widget child, {
  Brightness brightness = Brightness.light,
  double width = 520,
  double height = 420,
}) {
  final base = brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme();
  return MaterialApp(
    theme: applyEduStudioTheme(base),
    home: MediaQuery(
      data: MediaQueryData(size: Size(width, height)),
      child: Scaffold(
        body: SizedBox(width: width, height: height, child: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduShapeRecognizer — lines & angle snapping', () {
    test('recognizes noisy nearly-horizontal line and snaps to exact 0°', () {
      // 3° tilt (< 7° snapAngleDeg) with ±2.8dp hand wobble.
      final raw = _noisyLine(const Offset(30, 120), const Offset(270, 132), samples: 40, noise: 2.8);
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.line);
      expect(res.labelZh, '直线');
      expect(res.confidence, greaterThanOrEqualTo(0.80));
      expect(res.axisAlignedAngleRad, closeTo(0.0, 1e-6));
      expect(res.snappedPoints.length, greaterThanOrEqualTo(16));

      final y0 = res.snappedPoints.first.dy;
      for (final p in res.snappedPoints) {
        expect(p.dy, closeTo(y0, 1e-5));
      }
    });

    test('recognizes noisy nearly-vertical line and snaps to exact 90°', () {
      final raw = _noisyLine(const Offset(140, 20), const Offset(149, 240), samples: 36, noise: 2.4);
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.line);
      expect(res.axisAlignedAngleRad!.abs(), closeTo(math.pi / 2, 1e-6));
      final x0 = res.snappedPoints.first.dx;
      for (final p in res.snappedPoints) {
        expect(p.dx, closeTo(x0, 1e-5));
      }
    });

    test('snaps 42° diagonal line to 45° and preserves 25° diagonal line angle', () {
      // 42° -> within 7° of 45°, snaps to pi/4.
      const rad42 = 42.0 * math.pi / 180.0;
      final near45 = _noisyLine(
        const Offset(20, 20),
        Offset(20 + 200 * math.cos(rad42), 20 + 200 * math.sin(rad42)),
        noise: 2.2,
      );
      final snapped45 = EduShapeRecognizer.recognize(near45);
      expect(snapped45, isNotNull);
      expect(snapped45!.kind, EduRecognizedShapeKind.line);
      expect(snapped45.axisAlignedAngleRad, closeTo(math.pi / 4, 1e-6));

      // 25° -> outside 7° tolerance of both 0° and 45°, stays ~25°.
      const rad25 = 25.0 * math.pi / 180.0;
      final diag25 = _noisyLine(
        const Offset(20, 20),
        Offset(20 + 200 * math.cos(rad25), 20 + 200 * math.sin(rad25)),
        noise: 2.0,
      );
      final unsnapped = EduShapeRecognizer.recognize(diag25);
      expect(unsnapped, isNotNull);
      expect(unsnapped!.kind, EduRecognizedShapeKind.line);
      expect(unsnapped.axisAlignedAngleRad, closeTo(rad25, 0.04));
    });
  });

  group('EduShapeRecognizer — circles & ellipses', () {
    test('recognizes noisy hand-drawn circle with confidence >= 0.85 and exact canonical circularity', () {
      final raw = _noisyEllipse(
        center: const Offset(200, 180),
        rx: 84,
        ry: 80,
        sweepRad: 2.0 * math.pi * 0.96, // slight realistic gap
        samples: 80,
        noise: 3.0,
      );
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.circle);
      expect(res.labelZh, '正圆');
      expect(res.confidence, greaterThanOrEqualTo(0.85));
      expect(res.snappedPoints.length, 65); // 64 segments closed
      expect(res.snappedPoints.first, res.snappedPoints.last);

      // Verify exact circularity of snapped points.
      final center = res.boundingBox.center;
      final radii = [for (final p in res.snappedPoints) (p - center).distance];
      final minR = radii.reduce(math.min);
      final maxR = radii.reduce(math.max);
      expect(maxR / minR, closeTo(1.0, 1e-4));
      expect(minR, closeTo(82.0, 6.0));
    });

    test('handles circle drawn with mild overshoot past start point', () {
      final raw = _noisyEllipse(
        center: const Offset(150, 150),
        rx: 70,
        ry: 70,
        sweepRad: 2.0 * math.pi * 1.10, // 36° overshoot
        samples: 88,
        noise: 2.5,
      );
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.circle);
      expect(res.confidence, greaterThanOrEqualTo(0.85));
    });

    test('recognizes noisy horizontal & rotated ellipses distinctly from circles', () {
      final horiz = _noisyEllipse(
        center: const Offset(220, 160),
        rx: 120,
        ry: 58,
        rotationRad: 3.0 * math.pi / 180.0, // within 7° -> snaps to 0°
        samples: 84,
        noise: 2.6,
      );
      final resHoriz = EduShapeRecognizer.recognize(horiz);
      expect(resHoriz, isNotNull);
      expect(resHoriz!.kind, EduRecognizedShapeKind.ellipse);
      expect(resHoriz.labelZh, '椭圆');
      expect(resHoriz.confidence, greaterThanOrEqualTo(0.82));
      expect(resHoriz.snappedPoints.length, 65);
      expect(resHoriz.snappedPoints.first, resHoriz.snappedPoints.last);
      expect(resHoriz.axisAlignedAngleRad, closeTo(0.0, 1e-5));

      const rotRad = 32.0 * math.pi / 180.0;
      final rotated = _noisyEllipse(
        center: const Offset(240, 200),
        rx: 110,
        ry: 52,
        rotationRad: rotRad,
        samples: 84,
        noise: 2.4,
      );
      final resRot = EduShapeRecognizer.recognize(rotated);
      expect(resRot, isNotNull);
      expect(resRot!.kind, EduRecognizedShapeKind.ellipse);
      expect(resRot.confidence, greaterThanOrEqualTo(0.80));
      expect(resRot.axisAlignedAngleRad, closeTo(rotRad, 0.08));
    });

    test('distinguishes rounded-corner hand-drawn square from circle', () {
      // Square with 12dp rounded corners at each vertex — realistic handwriting.
      const half = 75.0;
      const r = 12.0;
      const cx = 180.0;
      const cy = 180.0;
      final pts = <Offset>[];
      void addArc(double acx, double acy, double a0, double a1) {
        for (var i = 0; i <= 6; i++) {
          final a = a0 + (a1 - a0) * (i / 6);
          pts.add(Offset(acx + r * math.cos(a), acy + r * math.sin(a)));
        }
      }

      // Top edge -> top-right arc -> right edge -> bottom-right arc -> ...
      pts.addAll(_noisyLine(const Offset(cx - half + r, cy - half), const Offset(cx + half - r, cy - half), samples: 12, noise: 1.5));
      addArc(cx + half - r, cy - half + r, -math.pi / 2, 0);
      pts.addAll(_noisyLine(const Offset(cx + half, cy - half + r), const Offset(cx + half, cy + half - r), samples: 12, noise: 1.5));
      addArc(cx + half - r, cy + half - r, 0, math.pi / 2);
      pts.addAll(_noisyLine(const Offset(cx + half - r, cy + half), const Offset(cx - half + r, cy + half), samples: 12, noise: 1.5));
      addArc(cx - half + r, cy + half - r, math.pi / 2, math.pi);
      pts.addAll(_noisyLine(const Offset(cx - half, cy + half - r), const Offset(cx - half, cy - half + r), samples: 12, noise: 1.5));
      addArc(cx - half + r, cy - half + r, math.pi, 1.5 * math.pi);

      final res = EduShapeRecognizer.recognize(pts);
      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.rectangle);
      expect(res.confidence, greaterThanOrEqualTo(0.80));
    });
  });

  group('EduShapeRecognizer — triangles & rectangles', () {
    test('rdpSimplify collapses noise along edges while preserving sharp corners', () {
      final lShape = [
        ..._noisyLine(const Offset(0, 0), const Offset(100, 0), samples: 20, noise: 1.5),
        ..._noisyLine(const Offset(100, 0), const Offset(100, 100), samples: 20, noise: 1.5).skip(1),
      ];
      final simplified = EduShapeRecognizer.rdpSimplify(lShape, 4.0);
      expect(simplified.length, 3);
      expect(simplified.first, const Offset(0, 0));
      expect(simplified[1].dx, closeTo(100, 2.5));
      expect(simplified[1].dy, closeTo(0, 2.5));
      expect(simplified.last, const Offset(100, 100));
    });

    test('recognizes noisy triangle even when drawn starting mid-edge', () {
      final raw = _noisyPolygon(
        const [Offset(180, 40), Offset(300, 230), Offset(60, 230)],
        perEdge: 20,
        noise: 2.6,
        startOffset: 9,
      );
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.triangle);
      expect(res.labelZh, '三角形');
      expect(res.confidence, greaterThanOrEqualTo(0.80));
      expect(res.snappedPoints.first, res.snappedPoints.last);

      final corners = _extractDistinctCorners(res.snappedPoints);
      expect(corners.length, 3);
    });

    test('recognizes noisy tilted rectangle and snaps corners to exact 90° axis-aligned box', () {
      // Rectangle tilted 3.5° (within 7° snapAngleDeg) and started mid-edge.
      const tilt = 3.5 * math.pi / 180.0;
      final baseCorners = const [
        Offset(-90, -55),
        Offset(90, -55),
        Offset(90, 55),
        Offset(-90, 55),
      ].map((p) {
        final rx = p.dx * math.cos(tilt) - p.dy * math.sin(tilt);
        final ry = p.dx * math.sin(tilt) + p.dy * math.cos(tilt);
        return Offset(220 + rx, 170 + ry);
      }).toList();

      final raw = _noisyPolygon(baseCorners, perEdge: 18, noise: 2.4, startOffset: 8);
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.rectangle);
      expect(res.labelZh, '矩形');
      expect(res.confidence, greaterThanOrEqualTo(0.80));
      expect(res.axisAlignedAngleRad, closeTo(0.0, 1e-6));
      expect(res.snappedPoints.first, res.snappedPoints.last);

      final corners = _extractDistinctCorners(res.snappedPoints);
      expect(corners.length, 4);

      // Every interior angle must be exact 90° and every edge horizontal or vertical.
      for (var i = 0; i < 4; i++) {
        final prev = corners[(i + 3) % 4];
        final curr = corners[i];
        final next = corners[(i + 1) % 4];
        final v1 = prev - curr;
        final v2 = next - curr;
        final dot = (v1.dx * v2.dx + v1.dy * v2.dy) / (v1.distance * v2.distance);
        expect(dot.abs(), lessThan(1e-5));
        final edge = next - curr;
        final isHorizOrVert = edge.dx.abs() < 1e-4 || edge.dy.abs() < 1e-4;
        expect(isHorizOrVert, isTrue);
      }
    });

    test('recognizes rotated rectangle (28°) with exact orthogonal corners', () {
      const rot = 28.0 * math.pi / 180.0;
      final baseCorners = const [
        Offset(-85, -50),
        Offset(85, -50),
        Offset(85, 50),
        Offset(-85, 50),
      ].map((p) {
        final rx = p.dx * math.cos(rot) - p.dy * math.sin(rot);
        final ry = p.dx * math.sin(rot) + p.dy * math.cos(rot);
        return Offset(250 + rx, 200 + ry);
      }).toList();

      final raw = _noisyPolygon(baseCorners, perEdge: 18, noise: 2.0);
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.rectangle);
      expect(res.confidence, greaterThanOrEqualTo(0.80));
      expect(res.axisAlignedAngleRad, closeTo(rot, 0.08));

      final corners = _extractDistinctCorners(res.snappedPoints);
      expect(corners.length, 4);
      for (var i = 0; i < 4; i++) {
        final v1 = corners[(i + 3) % 4] - corners[i];
        final v2 = corners[(i + 1) % 4] - corners[i];
        final dot = (v1.dx * v2.dx + v1.dy * v2.dy) / (v1.distance * v2.distance);
        expect(dot.abs(), lessThan(1e-5));
      }
    });
  });

  group('EduShapeRecognizer — arrows', () {
    test('recognizes noisy dual-barb continuous arrow and emits symmetric wings', () {
      final raw = <Offset>[
        ..._noisyLine(const Offset(40, 140), const Offset(250, 145), samples: 30, noise: 2.0),
        ..._noisyLine(const Offset(250, 145), const Offset(216, 124), samples: 8, noise: 1.0).skip(1),
        ..._noisyLine(const Offset(216, 124), const Offset(250, 145), samples: 6, noise: 0.8).skip(1),
        ..._noisyLine(const Offset(250, 145), const Offset(216, 166), samples: 8, noise: 1.0).skip(1),
      ];
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.arrow);
      expect(res.labelZh, '箭头');
      expect(res.confidence, greaterThanOrEqualTo(0.85));
      expect(res.axisAlignedAngleRad, closeTo(0.0, 1e-6)); // 1.4° tilt snapped to 0°
      expect(res.arrowheadWings.length, 2);

      final wing0Len = (res.arrowheadWings[0][0] - res.arrowheadWings[0][1]).distance;
      final wing1Len = (res.arrowheadWings[1][0] - res.arrowheadWings[1][1]).distance;
      expect(wing0Len, closeTo(wing1Len, 1e-5));
      expect(wing0Len, greaterThanOrEqualTo(12.0));
    });

    test('recognizes noisy single-barb diagonal arrow', () {
      final raw = <Offset>[
        ..._noisyLine(const Offset(40, 220), const Offset(200, 60), samples: 28, noise: 2.0),
        ..._noisyLine(const Offset(200, 60), const Offset(164, 72), samples: 8, noise: 1.0).skip(1),
      ];
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.arrow);
      expect(res.confidence, greaterThanOrEqualTo(0.78));
      expect(res.arrowheadWings.length, 2);
    });

    test('recognizes closed-triangle-head arrow stroke', () {
      final raw = <Offset>[
        ..._noisyLine(const Offset(30, 120), const Offset(230, 120), samples: 28, noise: 1.8),
        ..._noisyLine(const Offset(230, 120), const Offset(198, 102), samples: 8, noise: 0.9).skip(1),
        ..._noisyLine(const Offset(198, 102), const Offset(198, 138), samples: 8, noise: 0.9).skip(1),
        ..._noisyLine(const Offset(198, 138), const Offset(230, 120), samples: 8, noise: 0.9).skip(1),
      ];
      final res = EduShapeRecognizer.recognize(raw);

      expect(res, isNotNull);
      expect(res!.kind, EduRecognizedShapeKind.arrow);
      expect(res.confidence, greaterThanOrEqualTo(0.85));
    });
  });

  group('EduShapeRecognizer — scribble rejection & degenerate safety', () {
    test('rejects random multi-tooth zigzag and chaotic scribble', () {
      final zigzag = <Offset>[];
      for (var i = 0; i < 6; i++) {
        final x0 = 20.0 + i * 35.0;
        final y0 = i.isEven ? 60.0 : 140.0;
        final x1 = 20.0 + (i + 1) * 35.0;
        final y1 = i.isEven ? 140.0 : 60.0;
        final seg = _noisyLine(Offset(x0, y0), Offset(x1, y1), samples: 8, noise: 1.2);
        zigzag.addAll(i == 0 ? seg : seg.skip(1));
      }
      expect(EduShapeRecognizer.recognize(zigzag), isNull);

      // Chaotic figure-8 / Lissajous scribble.
      final figure8 = <Offset>[
        for (var i = 0; i <= 96; i++)
          Offset(
            180 + 90 * math.sin(2.0 * math.pi * i / 96),
            160 + 70 * math.sin(4.0 * math.pi * i / 96),
          ),
      ];
      expect(EduShapeRecognizer.recognize(figure8), isNull);

      // Multi-turn spiral.
      final spiral = <Offset>[
        for (var i = 0; i <= 120; i++)
          Offset(
            200 + (12 + i * 0.8) * math.cos(i * 0.14),
            200 + (12 + i * 0.8) * math.sin(i * 0.14),
          ),
      ];
      expect(EduShapeRecognizer.recognize(spiral), isNull);
    });

    test('handles degenerate, tiny, duplicate, and NaN/Infinity inputs without throwing', () {
      expect(EduShapeRecognizer.recognize(const []), isNull);
      expect(EduShapeRecognizer.recognize(const [Offset(0, 0), Offset(50, 0), Offset(100, 0)]), isNull);
      expect(EduShapeRecognizer.recognize(List.filled(20, const Offset(42, 42))), isNull);
      expect(
        EduShapeRecognizer.recognize(const [
          Offset(10, 10),
          Offset(12, 11),
          Offset(14, 12),
          Offset(15, 12),
          Offset(16, 13),
        ]),
        isNull,
      );
      expect(
        () => EduShapeRecognizer.recognize(const [
          Offset(0, 0),
          Offset(double.nan, 10),
          Offset(100, 10),
          Offset(200, 10),
        ]),
        returnsNormally,
      );
      expect(
        EduShapeRecognizer.recognize(const [
          Offset(0, 0),
          Offset(double.nan, 10),
          Offset(100, 10),
          Offset(200, 10),
        ]),
        isNull,
      );
      expect(
        EduShapeRecognizer.recognize(const [
          Offset(0, 0),
          Offset(double.infinity, 0),
          Offset(100, 0),
          Offset(200, 0),
        ]),
        isNull,
      );
    });
  });

  group('EduHoldToSnapTracker — deterministic dwell state machine', () {
    test('does not snap at 300ms, snaps once at 360ms, and ignores subsequent samples', () {
      final tracker = EduHoldToSnapTracker();
      final circle = _noisyEllipse(center: const Offset(150, 150), rx: 72, ry: 70, samples: 60, noise: 2.2);

      var timeMs = 1000;
      for (final p in circle) {
        final res = tracker.addSample(p, timeMs);
        expect(res, isNull);
        timeMs += 8;
      }
      final dwellAnchorPoint = circle.last;

      // 300ms dwell within 6dp radius -> must NOT snap yet.
      expect(tracker.addSample(dwellAnchorPoint + const Offset(2.0, -1.5), timeMs + 300), isNull);
      expect(tracker.hasSnapped, isFalse);

      // 360ms dwell -> snaps ONCE!
      final snapped = tracker.addSample(dwellAnchorPoint + const Offset(1.0, 2.0), timeMs + 360);
      expect(snapped, isNotNull);
      expect(snapped!.kind, EduRecognizedShapeKind.circle);
      expect(tracker.hasSnapped, isTrue);
      expect(tracker.lastResult, same(snapped));

      // Continuing to hold or move after snapping must NOT fire a second time.
      expect(tracker.addSample(dwellAnchorPoint, timeMs + 750), isNull);
      expect(tracker.checkDwell(timeMs + 1200), isNull);

      // Reset clears state cleanly for the next stroke.
      tracker.reset();
      expect(tracker.hasSnapped, isFalse);
      expect(tracker.sampleCount, 0);
      expect(tracker.pathLength, 0.0);
    });

    test('moving beyond dwellRadius resets the dwell clock and checkDwell works without move events', () {
      final tracker = EduHoldToSnapTracker();
      final line = _noisyLine(const Offset(20, 100), const Offset(200, 102), samples: 24, noise: 1.5);

      var t = 0;
      for (final p in line) {
        expect(tracker.addSample(p, t), isNull);
        t += 10;
      }
      final endPt = line.last;

      // Dwell 300ms, then nudge 12dp (> 6dp dwellRadius) to reset the dwell timer.
      expect(tracker.addSample(endPt + const Offset(1, 0), t + 300), isNull);
      final movedPt = endPt + const Offset(14, 0);
      expect(tracker.addSample(movedPt, t + 320), isNull);

      // 60ms after reset (380ms since original stop) -> must NOT snap!
      expect(tracker.checkDwell(t + 380), isNull);
      expect(tracker.hasSnapped, isFalse);

      // 360ms after reset (no extra pointer moves) -> checkDwell snaps cleanly!
      final snapped = tracker.checkDwell(t + 320 + 360);
      expect(snapped, isNotNull);
      expect(snapped!.kind, EduRecognizedShapeKind.line);
      expect(tracker.hasSnapped, isTrue);
    });

    test('does not snap short strokes under minPathLength', () {
      final tracker = EduHoldToSnapTracker(minPathLength: 36.0);
      final tiny = _noisyLine(const Offset(50, 50), const Offset(70, 50), samples: 6, noise: 0.5);
      var t = 0;
      for (final p in tiny) {
        tracker.addSample(p, t);
        t += 10;
      }
      expect(tracker.pathLength, lessThan(36.0));
      expect(tracker.checkDwell(t + 600), isNull);
      expect(tracker.hasSnapped, isFalse);
    });

    test('dense stylus jitter samples during 350ms hold do not distort shape recognition', () {
      final tracker = EduHoldToSnapTracker();
      final rect = _noisyPolygon(
        const [Offset(60, 60), Offset(240, 60), Offset(240, 180), Offset(60, 180)],
        perEdge: 16,
        noise: 2.0,
      );
      var t = 0;
      for (final p in rect) {
        expect(tracker.addSample(p, t), isNull);
        t += 8;
      }
      // Simulate 25 dense stylus jitter ticks within 3dp over 375ms at the end.
      EduShapeRecognitionResult? snapped;
      for (var i = 1; i <= 25; i++) {
        t += 15;
        final jittered = rect.last + Offset(math.sin(i * 1.7) * 2.5, math.cos(i * 2.3) * 2.5);
        final res = tracker.addSample(jittered, t);
        if (res != null) {
          expect(snapped, isNull, reason: 'Must snap only once');
          snapped = res;
        }
      }
      expect(snapped, isNotNull);
      expect(snapped!.kind, EduRecognizedShapeKind.rectangle);
      expect(snapped.confidence, greaterThanOrEqualTo(0.80));
    });
  });

  group('EduPaperBackground & EduPaperStylePicker', () {
    test('EduPaperStyle wireName round-trips and parses legacy aliases', () {
      for (final style in EduPaperStyle.values) {
        expect(EduPaperStyle.parse(style.wireName), style);
      }
      expect(EduPaperStyle.parse('dotGrid'), EduPaperStyle.dotGrid);
      expect(EduPaperStyle.parse('gridPaper'), EduPaperStyle.graphGrid);
      expect(EduPaperStyle.parse('slateChalk'), EduPaperStyle.chalkboard);
      expect(EduPaperStyle.parse('unknown_value'), EduPaperStyle.plain);
      expect(EduPaperStyle.chalkboard.isDarkSurface, isTrue);
      expect(EduPaperStyle.plain.isDarkSurface, isFalse);
    });

    test('EduPaperBackgroundPainter shouldRepaint strictly compares fields', () {
      const base = EduPaperBackgroundPainter(
        pan: Offset(12, -24),
        zoom: 1.5,
        style: EduPaperStyle.graphGrid,
        brightness: Brightness.light,
        gridSpacing: 28.0,
      );
      expect(
        base.shouldRepaint(
          const EduPaperBackgroundPainter(
            pan: Offset(12, -24),
            zoom: 1.5,
            style: EduPaperStyle.graphGrid,
            brightness: Brightness.light,
            gridSpacing: 28.0,
          ),
        ),
        isFalse,
      );
      expect(
        base.shouldRepaint(
          const EduPaperBackgroundPainter(
            pan: Offset(13, -24),
            zoom: 1.5,
            style: EduPaperStyle.graphGrid,
            brightness: Brightness.light,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const EduPaperBackgroundPainter(
            pan: Offset(12, -24),
            zoom: 2.0,
            style: EduPaperStyle.graphGrid,
            brightness: Brightness.light,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const EduPaperBackgroundPainter(
            pan: Offset(12, -24),
            zoom: 1.5,
            style: EduPaperStyle.cornell,
            brightness: Brightness.light,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const EduPaperBackgroundPainter(
            pan: Offset(12, -24),
            zoom: 1.5,
            style: EduPaperStyle.graphGrid,
            brightness: Brightness.dark,
          ),
        ),
        isTrue,
      );
    });

    testWidgets('EduPaperBackground paints all 5 styles at zooms 0.25, 1.0, 4.0 in light & dark modes', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        for (final style in EduPaperStyle.values) {
          for (final zoom in const [0.25, 1.0, 4.0, 8.0]) {
            await tester.pumpWidget(
              _wrapApp(
                EduPaperBackground(
                  style: style,
                  pan: const Offset(-45.5, 32.25),
                  zoom: zoom,
                  brightness: brightness,
                  child: const SizedBox.expand(),
                ),
                brightness: brightness,
              ),
            );
            expect(tester.takeException(), isNull, reason: 'Failed for $style @ zoom=$zoom ($brightness)');
          }
        }
      }

      // Guard degenerate zoom / zero size cleanly without throwing.
      await tester.pumpWidget(
        _wrapApp(
          const SizedBox.shrink(
            child: EduPaperBackground(
              style: EduPaperStyle.graphGrid,
              pan: Offset(double.nan, double.infinity),
              zoom: double.nan,
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduPaperStylePicker switches all 5 styles, meets 44dp touch target, and has zero overflow', (
      tester,
    ) async {
      // Narrow 360px phone layout & wide 1280px desktop layout in light and dark modes.
      for (final cfg in const [
        (width: 360.0, brightness: Brightness.light),
        (width: 360.0, brightness: Brightness.dark),
        (width: 1280.0, brightness: Brightness.light),
        (width: 1280.0, brightness: Brightness.dark),
      ]) {
        var current = EduPaperStyle.plain;
        final history = <EduPaperStyle>[];

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (context, setState) => Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: EduPaperStylePicker(
                    selected: current,
                    onChanged: (next) {
                      history.add(next);
                      setState(() => current = next);
                    },
                  ),
                ),
              ),
            ),
            width: cfg.width,
            brightness: cfg.brightness,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow or error at width=${cfg.width}, ${cfg.brightness}');

        // Every pill must be visible, tappable, and >= 44dp tall.
        for (final style in EduPaperStyle.values) {
          final finder = find.byKey(EduPaperStylePicker.optionKey(style));
          expect(finder, findsOneWidget);
          final size = tester.getSize(finder);
          expect(size.height, greaterThanOrEqualTo(44.0));
          expect(size.width, greaterThanOrEqualTo(44.0));

          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        expect(history, EduPaperStyle.values);
        expect(current, EduPaperStyle.chalkboard);
      }
    });

    testWidgets('EduPaperStylePicker compact popup mode opens and switches style cleanly', (tester) async {
      EduPaperStyle? picked;
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: EduPaperStylePicker(
              selected: EduPaperStyle.dotGrid,
              compact: true,
              onChanged: (s) => picked = s,
            ),
          ),
          width: 360,
        ),
      );
      await tester.pumpAndSettle();

      final trigger = find.byKey(EduPaperStylePicker.compactTriggerKey);
      expect(trigger, findsOneWidget);
      expect(tester.getSize(trigger).height, greaterThanOrEqualTo(44.0));

      await tester.tap(trigger);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EduPaperStylePicker.optionKey(EduPaperStyle.cornell)));
      await tester.pumpAndSettle();
      expect(picked, EduPaperStyle.cornell);
    });
  });
}
