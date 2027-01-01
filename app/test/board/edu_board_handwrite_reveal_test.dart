import 'dart:ui' as ui;

import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({
  required double progress,
  required Widget child,
  double lineHeight = 22.0,
  bool singleLine = false,
  bool showNib = false,
  Color nibColor = const Color(0xFFE03E2D),
  bool chalk = false,
  bool disableAnimations = false,
}) {
  Widget body = Center(
    child: EduBoardHandwriteReveal(
      progress: progress,
      lineHeight: lineHeight,
      singleLine: singleLine,
      showNib: showNib,
      nibColor: nibColor,
      chalk: chalk,
      child: child,
    ),
  );
  if (disableAnimations) {
    body = MediaQuery(data: const MediaQueryData(disableAnimations: true), child: body);
  }
  return MaterialApp(home: Scaffold(body: body));
}

List<CustomPaint> _findNibPaints(WidgetTester tester) {
  return tester
      .widgetList<CustomPaint>(
        find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(CustomPaint)),
      )
      .where((w) => w.painter is EduBoardHandwritingNibPainter)
      .toList();
}

/// Estimates the 2D covered area of [path] inside [size] via uniform cell sampling.
double _estimatePathArea(Path path, Size size, {int steps = 60}) {
  final dx = size.width / steps;
  final dy = size.height / steps;
  var hits = 0;
  for (var ix = 0; ix < steps; ix++) {
    final x = (ix + 0.5) * dx;
    for (var iy = 0; iy < steps; iy++) {
      final y = (iy + 0.5) * dy;
      if (path.contains(Offset(x, y))) {
        hits++;
      }
    }
  }
  return (hits / (steps * steps)) * size.width * size.height;
}

void main() {
  group('EduBoardHandwriteReveal', () {
    test('durationMsForChars clamps to [700, 2600] at 14 chars/s', () {
      expect(EduBoardHandwriteReveal.charsPerSecond, 14);
      expect(EduBoardHandwriteReveal.minDurationMs, 700);
      expect(EduBoardHandwriteReveal.maxDurationMs, 2600);

      expect(EduBoardHandwriteReveal.durationMsForChars(0), 700);
      expect(EduBoardHandwriteReveal.durationMsForChars(1), 700);
      expect(EduBoardHandwriteReveal.durationMsForChars(-10), 700);
      expect(EduBoardHandwriteReveal.durationMsForChars(30), 2143);
      expect(EduBoardHandwriteReveal.durationMsForChars(50), 2600);
    });

    testWidgets('progress 0 renders Opacity(0) with identical size to progress 1.0', (tester) async {
      const sample = Text('因式分解步骤说明', style: TextStyle(fontSize: 16, height: 22 / 16));

      await tester.pumpWidget(_host(progress: 0.0, showNib: true, child: sample));
      final opacityFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(Opacity));
      expect(opacityFinder, findsOneWidget);
      expect(tester.widget<Opacity>(opacityFinder).opacity, 0.0);
      expect(find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath)), findsNothing);
      expect(_findNibPaints(tester), isEmpty);

      final revealSizeAtZero = tester.getSize(find.byType(EduBoardHandwriteReveal));
      final textSizeAtZero = tester.getSize(find.text('因式分解步骤说明'));

      await tester.pumpWidget(_host(progress: 0.5, showNib: true, child: sample));
      final revealSizeAtHalf = tester.getSize(find.byType(EduBoardHandwriteReveal));
      final textSizeAtHalf = tester.getSize(find.text('因式分解步骤说明'));

      await tester.pumpWidget(_host(progress: 1.0, showNib: true, child: sample));
      final revealSizeAtOne = tester.getSize(find.byType(EduBoardHandwriteReveal));
      final textSizeAtOne = tester.getSize(find.text('因式分解步骤说明'));

      expect(revealSizeAtZero, revealSizeAtOne);
      expect(revealSizeAtHalf, revealSizeAtOne);
      expect(textSizeAtZero, textSizeAtOne);
      expect(textSizeAtHalf, textSizeAtOne);
    });

    testWidgets('progress 0.5 with showNib mounts ClipPath, nib painter, and child text', (tester) async {
      const sample = Text('逐行书写揭示内容', style: TextStyle(fontSize: 16));

      await tester.pumpWidget(_host(progress: 0.5, showNib: true, nibColor: const Color(0xFF1E88E5), child: sample));

      expect(find.text('逐行书写揭示内容'), findsOneWidget);

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      expect(clipFinder, findsOneWidget);
      final clipper = tester.widget<ClipPath>(clipFinder).clipper;
      expect(clipper, isA<EduBoardHandwritingClipper>());
      final handwriteClipper = clipper! as EduBoardHandwritingClipper;
      expect(handwriteClipper.progress, closeTo(0.5, 1e-6));
      expect(handwriteClipper.lineHeight, 22.0);
      expect(handwriteClipper.singleLine, isFalse);

      final nibPaints = _findNibPaints(tester);
      expect(nibPaints, hasLength(1));
      final painter = nibPaints.single.painter! as EduBoardHandwritingNibPainter;
      expect(painter.progress, closeTo(0.5, 1e-6));
      expect(painter.color, const Color(0xFF1E88E5));
      expect(painter.chalk, isFalse);
    });

    testWidgets('progress 1.0 returns child directly without ClipPath or nib painter', (tester) async {
      await tester.pumpWidget(_host(progress: 1.0, showNib: true, child: const Text('书写完成')));

      expect(find.text('书写完成'), findsOneWidget);
      expect(find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath)), findsNothing);
      expect(find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(Opacity)), findsNothing);
      expect(_findNibPaints(tester), isEmpty);
    });

    testWidgets('disableAnimations returns child directly without ClipPath or nib', (tester) async {
      for (final progress in [0.0, 0.5]) {
        await tester.pumpWidget(
          _host(progress: progress, showNib: true, disableAnimations: true, child: const Text('无障碍直出')),
        );

        expect(find.text('无障碍直出'), findsOneWidget);
        expect(
          find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath)),
          findsNothing,
        );
        expect(find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(Opacity)), findsNothing);
        expect(_findNibPaints(tester), isEmpty);
      }
    });

    testWidgets('multi-line 3-line clip covered area increases monotonically from 0.4 to 0.75', (tester) async {
      const threeLineText = Text(
        'Line one: define f(x)\nLine two: differentiate\nLine three: solve f\'(x) = 0',
        style: TextStyle(fontSize: 16, height: 22 / 16),
      );

      await tester.pumpWidget(_host(progress: 1.0, lineHeight: 22.0, child: threeLineText));
      final boxSize = tester.getSize(find.byType(EduBoardHandwriteReveal));
      expect(boxSize.height, greaterThanOrEqualTo(44.0));

      final clip40 = const EduBoardHandwritingClipper(
        progress: 0.4,
        lineHeight: 22.0,
        singleLine: false,
      ).getClip(boxSize);
      final clip58 = const EduBoardHandwritingClipper(
        progress: 0.58,
        lineHeight: 22.0,
        singleLine: false,
      ).getClip(boxSize);
      final clip75 = const EduBoardHandwritingClipper(
        progress: 0.75,
        lineHeight: 22.0,
        singleLine: false,
      ).getClip(boxSize);

      final area40 = _estimatePathArea(clip40, boxSize);
      final area58 = _estimatePathArea(clip58, boxSize);
      final area75 = _estimatePathArea(clip75, boxSize);

      expect(area40, greaterThan(0));
      expect(area58, greaterThan(area40));
      expect(area75, greaterThan(area58));
      expect(clip75.getBounds().height, greaterThan(clip40.getBounds().height));
    });

    testWidgets('singleLine at progress 0.5 clips to half-width frontier with overhang bleed', (tester) async {
      const formula = SizedBox(width: 240, height: 40, child: Center(child: Text('E = mc^2')));
      await tester.pumpWidget(_host(progress: 0.5, singleLine: true, showNib: true, child: formula));

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final size = tester.getSize(find.byType(EduBoardHandwriteReveal));
      final bounds = clipper.getClip(size).getBounds();
      const pad = EduBoardHandwritingClipper.defaultOverhang;

      expect(bounds.left, closeTo(-pad, 1e-6));
      expect(bounds.top, closeTo(-pad, 1e-6));
      expect(bounds.right, closeTo(size.width * 0.5, 0.5));
      expect(bounds.bottom, closeTo(size.height + pad, 1e-6));
      expect(bounds.width, closeTo(size.width * 0.5 + pad, 0.5));

      // Zero overhang restores exact layout-box bounds without bleed.
      final tightBounds = const EduBoardHandwritingClipper(
        progress: 0.5,
        singleLine: true,
        overhang: 0.0,
      ).getClip(size).getBounds();
      expect(tightBounds.width, closeTo(size.width * 0.5, 0.5));
      expect(tightBounds.height, closeTo(size.height, 0.5));
    });

    test('multi-line overhang bleeds completed lines and final descenders without invading next line', () {
      const size = Size(200, 66); // 3 lines of 22dp.
      const pad = EduBoardHandwritingClipper.defaultOverhang;

      // Mid line 2 (activeLine == 1): line 1 above bleeds right to width + pad,
      // while active line 2 stops cleanly at y = 44 so line 3 ascenders stay hidden.
      final midPath = const EduBoardHandwritingClipper(
        progress: 0.5,
        lineHeight: 22.0,
        singleLine: false,
      ).getClip(size);
      final midBounds = midPath.getBounds();
      expect(midBounds.left, closeTo(-pad, 1e-6));
      expect(midBounds.top, closeTo(-pad, 1e-6));
      expect(midBounds.right, closeTo(size.width + pad, 1e-6));
      expect(midBounds.bottom, closeTo(44.0, 1e-6));
      expect(midPath.contains(const Offset(-2.0, 10.0)), isTrue);
      expect(midPath.contains(const Offset(202.0, 10.0)), isTrue);
      expect(midPath.contains(const Offset(10.0, 45.0)), isFalse);

      // Final line (activeLine == 2): bottom extends to height + pad for cursive descenders.
      final lastLinePath = const EduBoardHandwritingClipper(
        progress: 0.85,
        lineHeight: 22.0,
        singleLine: false,
      ).getClip(size);
      final lastBounds = lastLinePath.getBounds();
      expect(lastBounds.bottom, closeTo(size.height + pad, 1e-6));
      expect(lastLinePath.contains(const Offset(20.0, 68.0)), isTrue);
    });

    testWidgets('chalk surface paints cleanly with zero exceptions', (tester) async {
      for (final progress in [0.25, 0.5, 0.9]) {
        await tester.pumpWidget(
          _host(
            progress: progress,
            showNib: true,
            chalk: true,
            nibColor: const Color(0xFFFFF8E1),
            child: const Text('黑板粉笔书写\n第二行推演'),
          ),
        );
        expect(tester.takeException(), isNull);
        final nibPaints = _findNibPaints(tester);
        expect(nibPaints, hasLength(1));
        expect((nibPaints.single.painter! as EduBoardHandwritingNibPainter).chalk, isTrue);
      }
    });

    test('shouldReclip and shouldRepaint compare fields by value', () {
      const clipBase = EduBoardHandwritingClipper(progress: 0.5, lineHeight: 22.0, singleLine: false);
      const clipSame = EduBoardHandwritingClipper(progress: 0.5, lineHeight: 22.0, singleLine: false);
      expect(clipBase.shouldReclip(clipSame), isFalse);
      expect(
        clipBase.shouldReclip(const EduBoardHandwritingClipper(progress: 0.6, lineHeight: 22.0, singleLine: false)),
        isTrue,
      );
      expect(
        clipBase.shouldReclip(const EduBoardHandwritingClipper(progress: 0.5, lineHeight: 26.0, singleLine: false)),
        isTrue,
      );
      expect(
        clipBase.shouldReclip(const EduBoardHandwritingClipper(progress: 0.5, lineHeight: 22.0, singleLine: true)),
        isTrue,
      );
      expect(
        clipBase.shouldReclip(
          const EduBoardHandwritingClipper(progress: 0.5, lineHeight: 22.0, singleLine: false, overhang: 0.0),
        ),
        isTrue,
      );

      const paintBase = EduBoardHandwritingNibPainter(
        progress: 0.5,
        lineHeight: 22.0,
        singleLine: false,
        color: Color(0xFFE03E2D),
        chalk: false,
      );
      const paintSame = EduBoardHandwritingNibPainter(
        progress: 0.5,
        lineHeight: 22.0,
        singleLine: false,
        color: Color(0xFFE03E2D),
        chalk: false,
      );
      expect(paintBase.shouldRepaint(paintSame), isFalse);
      expect(paintBase.shouldRepaint(const EduBoardHandwritingNibPainter(progress: 0.7)), isTrue);
      expect(paintBase.shouldRepaint(const EduBoardHandwritingNibPainter(progress: 0.5, lineHeight: 24.0)), isTrue);
      expect(paintBase.shouldRepaint(const EduBoardHandwritingNibPainter(progress: 0.5, singleLine: true)), isTrue);
      expect(
        paintBase.shouldRepaint(const EduBoardHandwritingNibPainter(progress: 0.5, color: Color(0xFF1565C0))),
        isTrue,
      );
      expect(paintBase.shouldRepaint(const EduBoardHandwritingNibPainter(progress: 0.5, chalk: true)), isTrue);
    });

    test('nib painter and clipper handle fade zone, chalk, singleLine, and degenerate bounds safely', () {
      for (final chalk in [false, true]) {
        for (final singleLine in [false, true]) {
          for (final progress in [0.0, 0.001, 0.35, 0.82, 0.91, 0.999, 1.0, -0.2, 1.5, double.nan]) {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder);
            EduBoardHandwritingNibPainter(
              progress: progress,
              lineHeight: 22.0,
              singleLine: singleLine,
              chalk: chalk,
            ).paint(canvas, const Size(220, 66));
            recorder.endRecording().dispose();

            EduBoardHandwritingClipper(
              progress: progress,
              lineHeight: 22.0,
              singleLine: singleLine,
            ).getClip(const Size(220, 66));
          }
        }
      }

      final zeroRecorder = ui.PictureRecorder();
      const EduBoardHandwritingNibPainter(progress: 0.5, chalk: true).paint(Canvas(zeroRecorder), Size.zero);
      zeroRecorder.endRecording().dispose();
      expect(const EduBoardHandwritingClipper(progress: 0.5).getClip(Size.zero).getBounds(), Rect.zero);
    });
  });
}
