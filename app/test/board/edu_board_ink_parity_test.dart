import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/ui/board/edu_board_ink_renderer.dart';
import 'package:dsh_app/ui/board/edu_board_motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Computes the minimum Euclidean distance from [target] to any sampled point
/// along [path].
double _minDistanceToPath(Path path, Offset target, {int samplesPerContour = 240}) {
  var best = double.infinity;
  for (final metric in path.computeMetrics()) {
    final len = metric.length;
    if (len <= 0) continue;
    for (var i = 0; i <= samplesPerContour; i++) {
      final pos = metric.getTangentForOffset(len * i / samplesPerContour)?.position;
      if (pos == null) continue;
      final d = (pos - target).distance;
      if (d < best) best = d;
    }
  }
  return best;
}

/// Legacy naive midpoint quadratic Bezier path for comparison against PP
/// corner-preserving cutoff.
Path _naiveMidpointPath(List<Offset> pts) {
  final path = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (var i = 1; i < pts.length - 1; i++) {
    final mid = (pts[i] + pts[i + 1]) * 0.5;
    path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
  }
  path.lineTo(pts.last.dx, pts.last.dy);
  return path;
}

void main() {
  group('PP corner-preserving quadratic Bezier cutoff', () {
    test('cornerBezierCutoff & isSharpInkCorner classify sharp digits vs smooth curves', () {
      // Exact PP pen.js formula: t = min(0.5, 2.0 * width / segLen).
      expect(cornerBezierCutoff(60.0, 3.0), closeTo(0.10, 1e-9));
      expect(cornerBezierCutoff(12.0, 3.0), closeTo(0.50, 1e-9));
      expect(cornerBezierCutoff(4.0, 3.0), closeTo(0.50, 1e-9));
      expect(cornerBezierCutoff(0.0, 3.0), 0.5);

      // Sharp corners: 90° ('4'/'L'), ~116° ('7'), ~135° ('Z'), 180° hairpin.
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(50, 0), const Offset(50, 50)), isTrue);
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(60, 0), const Offset(20, 80)), isTrue);
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(50, 0), const Offset(0, 50)), isTrue);
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(50, 0), const Offset(0, 0)), isTrue);

      // Smooth curve bends (~15° and ~35°).
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(20, 0), const Offset(39.3, 5.2)), isFalse);
      expect(isSharpInkCorner(const Offset(0, 0), const Offset(20, 0), const Offset(36.4, 11.5)), isFalse);
    });

    test('preserves crisp corners on 7, 4, and Z shapes vs naive midpoint rounding', () {
      // Digit '7': horizontal top bar + steep diagonal downstroke.
      const seven = [Offset(0, 0), Offset(60, 0), Offset(20, 80)];
      final crispSeven = buildCornerPreservingCenterlinePath(seven, width: 3.0);
      final naiveSeven = _naiveMidpointPath(seven);

      final crispDist = _minDistanceToPath(crispSeven, const Offset(60, 0));
      final naiveDist = _minDistanceToPath(naiveSeven, const Offset(60, 0));
      expect(crispDist, lessThan(3.5));
      expect(naiveDist, greaterThan(12.0));
      expect(crispDist, lessThan(naiveDist * 0.25));

      // Straight top bar stays dead straight at midpoint x = 30 (not pulled down early).
      expect(_minDistanceToPath(crispSeven, const Offset(30, 0)), lessThan(0.25));

      // Digit '4': two sharp bends (diagonal -> horizontal -> vertical).
      const four = [Offset(40, 0), Offset(0, 50), Offset(60, 50), Offset(60, 100)];
      final crispFour = buildCornerPreservingCenterlinePath(four, width: 3.0);
      expect(_minDistanceToPath(crispFour, const Offset(0, 50)), lessThan(3.5));
      expect(_minDistanceToPath(crispFour, const Offset(60, 50)), lessThan(3.0));

      // Letter 'Z': two acute ~135° corners.
      const zPts = [Offset(0, 0), Offset(60, 0), Offset(0, 60), Offset(60, 60)];
      final crispZ = buildCornerPreservingCenterlinePath(zPts, width: 3.0);
      expect(_minDistanceToPath(crispZ, const Offset(60, 0)), lessThan(3.5));
      expect(_minDistanceToPath(crispZ, const Offset(0, 60)), lessThan(3.5));

      // Filled tapered stroke path also hugs the sharp '7' vertex cleanly.
      final taperedSeven = buildTaperedStrokePath(seven, const [0.9, 1.0, 0.9], 3.2);
      expect(taperedSeven.getBounds().right, greaterThan(60.0));
      expect(taperedSeven.getBounds().top, lessThan(0.0));
    });

    test('keeps smooth circular arc jitter-free and midpoint-interpolated', () {
      const radius = 60.0;
      final arc = [
        for (var i = 0; i <= 16; i++)
          Offset(
            radius * math.cos(i * math.pi / 16),
            radius * math.sin(i * math.pi / 16),
          ),
      ];
      final hybrid = buildCornerPreservingCenterlinePath(arc, width: 3.0);
      final naive = _naiveMidpointPath(arc);

      final hybridLen = hybrid.computeMetrics().first.length;
      final naiveLen = naive.computeMetrics().first.length;
      expect(hybridLen, closeTo(naiveLen, 0.25));
      expect(hybrid.getBounds().width, closeTo(naive.getBounds().width, 0.25));
      expect(hybrid.getBounds().height, closeTo(naive.getBounds().height, 0.25));
    });
  });

  group('Miter-clamped tapered outline geometry', () {
    test('produces zero NaN, zero huge spikes, and zero bowtie hollow on 180° hairpin reversals', () {
      const hairpin = [Offset(0, 0), Offset(60, 0), Offset(0, 0)];
      const pressures = [1.0, 1.0, 1.0];
      const width = 4.0;

      final outline = buildTaperedStrokeOutline(hairpin, pressures, width);
      expect(outline.length, greaterThanOrEqualTo(8));
      for (final p in outline) {
        expect(p.dx.isFinite, isTrue);
        expect(p.dy.isFinite, isTrue);
        // Bounded cleanly within miterLimit * radius around [0..60] x [0].
        expect(p.dx, inInclusiveRange(-width * 1.5, 60.0 + width * 1.5));
        expect(p.dy.abs(), lessThanOrEqualTo(width * 1.2));
      }

      final path = buildTaperedStrokePath(hairpin, pressures, width);
      final bounds = path.getBounds();
      expect(bounds.isEmpty, isFalse);
      expect(bounds.right, lessThanOrEqualTo(60.0 + width * 1.5));
      expect(bounds.height, lessThanOrEqualTo(width * 2.2));
      // Interior of hairpin bar is solidly filled (no bowtie void).
      expect(path.contains(const Offset(30, 0)), isTrue);
      expect(path.contains(const Offset(55, 0)), isTrue);
    });

    test('clamps extreme CW and CCW acute turns and handles degenerate points cleanly', () {
      for (final turnY in [0.15, -0.15, 6.0, -6.0]) {
        final pts = [const Offset(0, 0), const Offset(50, 0), Offset(2, turnY)];
        final outline = buildTaperedStrokeOutline(pts, const [0.9, 1.0, 0.9], 4.0);
        expect(outline, isNotEmpty);
        for (final p in outline) {
          expect(p.dx.isFinite, isTrue);
          expect(p.dy.isFinite, isTrue);
          // Even at 179.8° acute turns, outer apex never spikes beyond miterLimit.
          expect(p.dx, lessThanOrEqualTo(50.0 + 4.0 * kDefaultMiterLimit));
        }
      }

      // 90° corner preserves full crisp outer miter corner (no 30% pinch).
      final rightAngle = buildTaperedStrokeOutline(
        const [Offset(0, 0), Offset(60, 0), Offset(60, 60)],
        const [1.0, 1.0, 1.0],
        4.0,
        taperStart: false,
        taperEnd: false,
      );
      expect(
        rightAngle.any((p) => (p.dx - 62.0).abs() < 0.05 && (p.dy - (-2.0)).abs() < 0.05),
        isTrue,
      );

      // Coincident / invalid inputs return cleanly with zero NaN.
      expect(buildTaperedStrokeOutline(const [Offset(10, 10), Offset(10, 10)], const [1.0, 1.0], 4.0), isEmpty);
      expect(buildTaperedStrokeOutline(const [Offset(0, 0), Offset(20, 0)], const [1.0, 1.0], 0.0), isEmpty);
      final withDupes = buildTaperedStrokeOutline(
        const [Offset(0, 0), Offset(0, 0), Offset(30, 0), Offset(30, 0), Offset(30, 30)],
        const [1.0, 1.0, 1.0, 1.0, 1.0],
        4.0,
      );
      expect(withDupes, isNotEmpty);
      for (final p in withDupes) {
        expect(p.dx.isFinite && p.dy.isFinite, isTrue);
      }
    });
  });

  group('EduInkStrokeRenderer O(1) Expando cache & surface parity', () {
    test('reuses identical cached Path for committed strokes and updates when points append', () {
      final stroke = EduInkStroke(
        kind: EduInkKind.blue,
        width: 3.2,
        points: const [Offset(0, 0), Offset(30, 0), Offset(30, 40)],
        pressures: const [0.85, 1.0, 0.9],
      );

      final first = EduInkStrokeRenderer.resolveGeometry(stroke);
      final second = EduInkStrokeRenderer.resolveGeometry(stroke);
      expect(identical(first, second), isTrue);
      expect(identical(first.primaryPath, second.primaryPath), isTrue);
      expect(identical(first.centerlinePath, second.centerlinePath), isTrue);

      // Appending a point while stroke grows invalidates and recompiles cleanly.
      stroke.addPoint(const Offset(55, 40), pressure: 0.95);
      final third = EduInkStrokeRenderer.resolveGeometry(stroke);
      expect(identical(second, third), isFalse);
      expect(identical(second.primaryPath, third.primaryPath), isFalse);
      expect(third.pointCount, 4);

      // Subsequent frames with no new points hit the updated cache in O(1).
      final fourth = EduInkStrokeRenderer.resolveGeometry(stroke);
      expect(identical(third, fourth), isTrue);
      expect(identical(third.primaryPath, fourth.primaryPath), isTrue);

      // Explicit width override (e.g. VLM snapshot minPenWidth) updates cache cleanly.
      final wider = EduInkStrokeRenderer.resolveGeometry(stroke, effectiveWidth: 6.4);
      expect(identical(fourth, wider), isFalse);
      expect(wider.effectiveWidth, closeTo(6.4, 1e-6));
      expect(identical(wider, EduInkStrokeRenderer.resolveGeometry(stroke, effectiveWidth: 6.4)), isTrue);
    });

    test('paints cleanly across whiteboard, gridPaper, chalkboard, and VLM snapshot presets', () async {
      final bluePen = EduInkStroke(
        kind: EduInkKind.blue,
        width: 3.2,
        points: const [Offset(12, 16), Offset(72, 16), Offset(36, 84)],
      );
      final redArrow = EduInkStroke(
        kind: EduInkKind.red,
        width: 3.0,
        points: const [Offset(90, 20), Offset(150, 50)],
        extras: const [
          [Offset(138, 36), Offset(150, 50)],
          [Offset(136, 52), Offset(150, 50)],
        ],
      );
      final singleDot = EduInkStroke(
        kind: EduInkKind.blue,
        width: 3.2,
        points: const [Offset(20, 96)],
      );
      final highlighter = EduInkStroke(
        kind: EduInkKind.highlighter,
        width: 14.0,
        points: const [Offset(10, 48), Offset(80, 48), Offset(120, 72)],
      );
      final erased = EduInkStroke(
        kind: EduInkKind.red,
        width: 3.2,
        points: const [Offset(14, 104), Offset(94, 104)],
      );
      final ghost = EduErasedStrokeGhost(stroke: erased, startedAtMs: 1000);

      final styles = [
        EduInkRenderStyle.forSurface(EduBoardSurface.whiteboard),
        EduInkRenderStyle.forSurface(EduBoardSurface.gridPaper),
        EduInkRenderStyle.forSurface(EduBoardSurface.chalkboard),
        EduInkRenderStyle.forVlmSnapshot(),
      ];

      expect(styles[0].effectiveHighlighterBlendMode, BlendMode.multiply);
      expect(styles[1].effectiveHighlighterBlendMode, BlendMode.multiply);
      expect(styles[2].effectiveHighlighterBlendMode, BlendMode.screen);
      expect(styles[2].chalk, isTrue);
      expect(styles[3].effectiveHighlighterBlendMode, BlendMode.multiply);

      for (final style in styles) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 180, 120));
        EduInkStrokeRenderer.paintStrokes(
          canvas,
          [bluePen, redArrow, singleDot, highlighter],
          style: style,
          activeStroke: singleDot,
          erasedGhosts: [ghost],
          nowMs: 1060,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(180, 120);
        expect(image.width, 180);
        expect(image.height, 120);
        image.dispose();
        picture.dispose();
      }
    });

    test('EduErasedStrokeGhost dissolves 0.55->0.0 with 1.0->1.02 pop and skips on reducedMotion', () {
      final stroke = EduInkStroke(
        kind: EduInkKind.blue,
        width: 3.0,
        points: const [Offset(10, 10), Offset(60, 10)],
      );
      final ghost = EduErasedStrokeGhost(stroke: stroke, startedAtMs: 500);

      expect(ghost.durationMs, 140);
      expect(ghost.opacityAt(500), closeTo(0.55, 1e-6));
      expect(ghost.scaleAt(500), closeTo(1.0, 1e-6));
      expect(ghost.isExpiredAt(500), isFalse);

      final midOpacity = ghost.opacityAt(570);
      final midScale = ghost.scaleAt(570);
      expect(midOpacity, greaterThan(0.0));
      expect(midOpacity, lessThan(0.55));
      expect(midScale, greaterThan(1.0));
      expect(midScale, lessThan(1.02));

      final lateOpacity = ghost.opacityAt(620);
      final lateScale = ghost.scaleAt(620);
      expect(lateOpacity, lessThan(midOpacity));
      expect(lateScale, greaterThan(midScale));

      expect(ghost.opacityAt(640), 0.0);
      expect(ghost.scaleAt(640), closeTo(1.02, 1e-6));
      expect(ghost.isExpiredAt(640), isTrue);

      // Reduced motion skips dissolve completely.
      expect(ghost.opacityAt(500, reducedMotion: true), 0.0);
      expect(ghost.scaleAt(500, reducedMotion: true), 1.0);
      expect(ghost.isExpiredAt(500, reducedMotion: true), isTrue);

      final list = [ghost];
      expect(EduErasedStrokeGhost.pruneExpired(list, 570), isTrue);
      expect(list, hasLength(1));
      expect(EduErasedStrokeGhost.pruneExpired(list, 570, reducedMotion: true), isFalse);
      expect(list, isEmpty);

      // EduInkController records erased strokes on sweep erase and clears on end/cancel.
      final ctrl = EduInkController([stroke]);
      expect(ctrl.begin(const Offset(35, -10), EduBoardTool.eraser, 1.0), isTrue);
      expect(ctrl.move(const Offset(35, 30)), isTrue);
      expect(ctrl.lastErasedStrokes, hasLength(1));
      expect(identical(ctrl.lastErasedStrokes.single, stroke), isTrue);
      expect(ctrl.end(), isTrue);
      expect(ctrl.lastErasedStrokes, isEmpty);
    });
  });

  group('EduBoardMotion tokens & reduced-motion discipline', () {
    test('defines exact whiteboard motion tokens and distance-adaptive camera timing', () {
      expect(EduBoardMotion.cardEnter, const Duration(milliseconds: 240));
      expect(EduBoardMotion.cameraGlideCurve, const Cubic(0.22, 1.0, 0.36, 1.0));
      expect(EduBoardMotion.cueCircle, const Duration(milliseconds: 600));
      expect(EduBoardMotion.cueUnderline, const Duration(milliseconds: 450));
      expect(EduBoardMotion.cueArrow, const Duration(milliseconds: 580));
      expect(EduBoardMotion.cueCross, const Duration(milliseconds: 520));
      expect(EduBoardMotion.cueLink, const Duration(milliseconds: 700));
      expect(EduBoardMotion.cueSpotlight, const Duration(milliseconds: 260));
      expect(EduBoardMotion.cueRetireFade, const Duration(milliseconds: 400));
      expect(EduBoardMotion.eraseDissolve, const Duration(milliseconds: 140));
      expect(EduBoardMotion.lassoMorph, const Duration(milliseconds: 320));
      expect(EduBoardMotion.surfaceCrossfade, const Duration(milliseconds: 240));
      expect(EduBoardMotion.focusChromeExit, const Duration(milliseconds: 160));
      expect(EduBoardMotion.penCaseSlide, const Duration(milliseconds: 240));
      expect(EduBoardMotion.toastIn, const Duration(milliseconds: 120));
      expect(EduBoardMotion.toastHold, const Duration(milliseconds: 900));
      expect(EduBoardMotion.toastOut, const Duration(milliseconds: 120));

      // Never scale(0) on entrances.
      expect(EduBoardMotion.spotlightEnterScale, greaterThanOrEqualTo(0.94));
      expect(EduBoardMotion.hudEnterScale, greaterThanOrEqualTo(0.94));

      // Distance-adaptive camera duration clamps strictly to 340..520ms.
      expect(EduBoardMotion.cameraDurationForDistance(0), const Duration(milliseconds: 340));
      expect(EduBoardMotion.cameraDurationForDistance(120), const Duration(milliseconds: 340));
      final mid = EduBoardMotion.cameraDurationForDistance(510);
      expect(mid.inMilliseconds, inInclusiveRange(341, 519));
      expect(EduBoardMotion.cameraDurationForDistance(900), const Duration(milliseconds: 520));
      expect(EduBoardMotion.cameraDurationForDistance(4000), const Duration(milliseconds: 520));
      expect(EduBoardMotion.cameraDurationForDistance(double.nan), const Duration(milliseconds: 340));
      expect(EduBoardMotion.cameraDurationForDistance(600, reducedMotion: true), Duration.zero);

      // Pinch rubber-band applies soft resistance and hard-clamps under reducedMotion.
      final over = EduBoardMotion.rubberBandZoom(4.5, minZoom: 0.15, maxZoom: 3.0);
      expect(over, greaterThan(3.0));
      expect(over, lessThan(3.0 * (1.0 + EduBoardMotion.pinchRubberBandFraction)));
      expect(EduBoardMotion.rubberBandZoom(4.5, minZoom: 0.15, maxZoom: 3.0, reducedMotion: true), 3.0);
    });

    testWidgets('respects AppMotion.reduced(context) zero-duration discipline', (tester) async {
      late BuildContext normalCtx;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: Builder(
            builder: (context) {
              normalCtx = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(EduBoardMotion.reduced(normalCtx), isFalse);
      expect(EduBoardMotion.of(normalCtx, EduBoardMotion.cardEnter), const Duration(milliseconds: 240));
      expect(EduBoardMotion.of(normalCtx, EduBoardMotion.eraseDissolve), const Duration(milliseconds: 140));
      expect(EduBoardMotion.cameraDurationForDistance(600, context: normalCtx).inMilliseconds, inInclusiveRange(340, 520));
      expect(EduBoardMotion.cueDurationFor(EduCueKind.circle, context: normalCtx), const Duration(milliseconds: 600));

      late BuildContext reducedCtx;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              reducedCtx = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(EduBoardMotion.reduced(reducedCtx), isTrue);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.cardEnter), Duration.zero);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.surfaceCrossfade), Duration.zero);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.lassoMorph), Duration.zero);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.eraseDissolve), Duration.zero);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.penCaseSlide), Duration.zero);
      expect(EduBoardMotion.of(reducedCtx, EduBoardMotion.toastIn), Duration.zero);
      expect(EduBoardMotion.cameraDurationForDistance(600, context: reducedCtx), Duration.zero);
      for (final kind in EduCueKind.values) {
        expect(EduBoardMotion.cueDurationFor(kind, context: reducedCtx), Duration.zero);
      }
    });
  });
}
