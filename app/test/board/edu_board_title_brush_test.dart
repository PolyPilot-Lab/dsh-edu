import 'dart:ui' as ui;

import 'package:dsh_app/ui/board/edu_board_title_brush.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EduBoardTitleBrushPainter _findPainter(WidgetTester tester) {
  final paints = tester
      .widgetList<CustomPaint>(find.descendant(of: find.byType(EduBoardTitleBrush), matching: find.byType(CustomPaint)))
      .where((w) => w.painter is EduBoardTitleBrushPainter)
      .toList();
  expect(paints, hasLength(1));
  return paints.single.painter! as EduBoardTitleBrushPainter;
}

Widget _host({
  required double progress,
  Color color = const Color(0xFFFFE57F),
  bool chalk = false,
  bool disableAnimations = false,
}) {
  Widget body = Center(
    child: EduBoardTitleBrush(
      progress: progress,
      color: color,
      chalk: chalk,
      child: const Text('标题', style: TextStyle(fontSize: 18)),
    ),
  );
  if (disableAnimations) {
    body = MediaQuery(data: const MediaQueryData(disableAnimations: true), child: body);
  }
  return MaterialApp(home: Scaffold(body: body));
}

void main() {
  group('EduBoardTitleBrush', () {
    testWidgets('progress 0 keeps child size/position identical to progress 1 and passes progress 0 to painter', (
      tester,
    ) async {
      await tester.pumpWidget(_host(progress: 0.0));
      expect(find.text('标题'), findsOneWidget);
      final painterAtZero = _findPainter(tester);
      expect(painterAtZero.progress, 0.0);
      final rectAtZero = tester.getRect(find.text('标题'));
      final brushRectAtZero = tester.getRect(find.byType(EduBoardTitleBrush));

      await tester.pumpWidget(_host(progress: 1.0));
      expect(find.text('标题'), findsOneWidget);
      final painterAtOne = _findPainter(tester);
      expect(painterAtOne.progress, 1.0);
      final rectAtOne = tester.getRect(find.text('标题'));
      final brushRectAtOne = tester.getRect(find.byType(EduBoardTitleBrush));

      expect(rectAtZero, rectAtOne);
      expect(brushRectAtZero, brushRectAtOne);
      expect(brushRectAtZero.size, rectAtZero.size);
    });

    testWidgets('progress 0.5 and 1.0 render visible title without errors for marker and chalk surfaces', (
      tester,
    ) async {
      for (final chalk in [false, true]) {
        for (final progress in [0.5, 1.0]) {
          await tester.pumpWidget(_host(progress: progress, chalk: chalk));
          expect(find.text('标题'), findsOneWidget);
          final painter = _findPainter(tester);
          expect(painter.progress, closeTo(progress, 1e-6));
          expect(painter.chalk, chalk);
        }
      }
    });

    testWidgets('disableAnimations resolves painter to full static brush', (tester) async {
      await tester.pumpWidget(_host(progress: 0.2, disableAnimations: true));
      expect(find.text('标题'), findsOneWidget);
      final painter = _findPainter(tester);
      expect(painter.progress, 1.0);

      await tester.pumpWidget(_host(progress: 0.0, disableAnimations: true));
      expect(find.text('标题'), findsOneWidget);
      expect(_findPainter(tester).progress, 1.0);
    });

    test('shouldRepaint compares progress, color, and chalk', () {
      const base = EduBoardTitleBrushPainter(progress: 0.5, color: Color(0xFFFFE57F), chalk: false);
      const same = EduBoardTitleBrushPainter(progress: 0.5, color: Color(0xFFFFE57F), chalk: false);
      const diffProgress = EduBoardTitleBrushPainter(progress: 0.8, color: Color(0xFFFFE57F), chalk: false);
      const diffColor = EduBoardTitleBrushPainter(progress: 0.5, color: Color(0xFFD1C4E9), chalk: false);
      const diffChalk = EduBoardTitleBrushPainter(progress: 0.5, color: Color(0xFFFFE57F), chalk: true);

      expect(base.shouldRepaint(same), isFalse);
      expect(base.shouldRepaint(diffProgress), isTrue);
      expect(base.shouldRepaint(diffColor), isTrue);
      expect(base.shouldRepaint(diffChalk), isTrue);
    });

    test('painter.paint handles 0, 0.4, 1.0, chalk, and degenerate bounds via PictureRecorder', () {
      for (final chalk in [false, true]) {
        for (final progress in [0.0, 0.4, 1.0, -0.2, 1.5, double.nan]) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          EduBoardTitleBrushPainter(
            progress: progress,
            color: const Color(0xFFFFE57F),
            chalk: chalk,
          ).paint(canvas, const Size(160, 24));
          final picture = recorder.endRecording();
          picture.dispose();
        }
      }

      // Zero-size canvas must also be a safe no-op.
      final zeroRecorder = ui.PictureRecorder();
      const EduBoardTitleBrushPainter(progress: 1.0, color: Color(0xFFFFE57F)).paint(Canvas(zeroRecorder), Size.zero);
      zeroRecorder.endRecording().dispose();
    });

    test('chalk surface uses slimmer bottom-third highlight band than light board wash', () {
      const size = Size(160, 24);
      const lightPainter = EduBoardTitleBrushPainter(progress: 1.0, color: Color(0xFFFFD95A), chalk: false);
      const chalkPainter = EduBoardTitleBrushPainter(progress: 1.0, color: Color(0xFFFCD34D), chalk: true);

      final lightBounds = lightPainter.primaryPathFor(size, 1.0).getBounds();
      final chalkBounds = chalkPainter.primaryPathFor(size, 1.0).getBounds();

      expect(chalkBounds.top, greaterThan(size.height * 0.48));
      expect(chalkBounds.top, greaterThan(lightBounds.top + size.height * 0.25));
      expect(chalkBounds.height, lessThan(lightBounds.height * 0.65));
      expect(chalkBounds.bottom, greaterThan(size.height * 0.88));
    });
  });
}
