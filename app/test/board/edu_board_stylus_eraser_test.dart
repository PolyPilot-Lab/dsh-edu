import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/board/edu_stylus_hardware.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _mountBoard(WidgetTester tester, {bool scratchpad = false}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1280, 840);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final doc = parseEduBoard('''
    {
      "id": "stylus-eraser-test",
      "title": "压感橡皮与手写笔测试",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "书写与擦除",
          "body": "测试压感橡皮与手写笔双击切换。"
        }
      ]
    }
  ''')!;

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        theme: buildLightTheme(),
        home: EduBoardPage(
          doc: doc,
          onSubmitInkVision: scratchpad ? (_, _) {} : null,
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget(find.byType(EduBoardCanvas));

void main() {
  testWidgets('desktop board never activates the mobile stylus channel', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = 'dsh/stylus/events';
    var calls = 0;
    messenger.setMockMessageHandler(channel, (_) async {
      calls++;
      return null;
    });
    addTearDown(() => messenger.setMockMessageHandler(channel, null));
    await _mountBoard(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls, 0);
  });

  group('Pressure-sensitive eraser (EduInkController)', () {
    test('eraseRadiusScaleForPressure scales smoothly from 0.45x (light) to 2.4x (firm)', () {
      expect(EduInkController.eraseRadiusScaleForPressure(0.0), closeTo(0.45, 1e-6));
      expect(EduInkController.eraseRadiusScaleForPressure(0.28), closeTo(0.996, 0.01));
      expect(EduInkController.eraseRadiusScaleForPressure(1.0), closeTo(2.40, 1e-6));
      expect(EduInkController.eraseRadiusScaleForPressure(-0.5), closeTo(0.45, 1e-6));
      expect(EduInkController.eraseRadiusScaleForPressure(2.0), closeTo(2.40, 1e-6));
      expect(EduInkController.eraseRadiusScaleForPressure(double.nan), closeTo(0.996, 0.01));
    });

    test('light stylus press erases narrowly while firm press expands radius to wipe nearby strokes', () {
      final ink = EduInkController();
      // Draw two horizontal strokes at y=100 (center) and y=126 (26 world units below).
      expect(ink.begin(const Offset(50, 100), EduBoardTool.bluePen, 1.0), isTrue);
      ink.move(const Offset(150, 100));
      expect(ink.end(), isTrue);

      expect(ink.begin(const Offset(50, 126), EduBoardTool.redPen, 1.0), isTrue);
      ink.move(const Offset(150, 126));
      expect(ink.end(), isTrue);
      expect(ink.strokes, hasLength(2));

      // Light press (p=0.05 -> radius ~8.76 < 26) along y=100 removes ONLY the first stroke.
      expect(ink.begin(const Offset(90, 100), EduBoardTool.eraser, 1.0, pressure: 0.05), isTrue);
      expect(ink.isErasing, isTrue);
      expect(ink.activeEraseRadius, lessThan(10.0));
      ink.move(const Offset(110, 100), pressure: 0.05);
      expect(ink.strokes, hasLength(1));
      expect(ink.strokes.single.kind, EduInkKind.red);

      // Increasing pressure mid-stroke (p=1.0) expands eraser radius above 26 and wipes the second stroke.
      for (var i = 0; i < 6; i++) {
        ink.move(Offset(112 + i * 2.0, 100), pressure: 1.0);
      }
      expect(ink.activeEraseRadius, greaterThan(30.0));
      expect(ink.strokes, isEmpty);
      expect(ink.end(), isTrue);
      expect(ink.isErasing, isFalse);
    });

    test('non-pressure erase keeps exact 16 / zoom default radius', () {
      final ink = EduInkController();
      expect(ink.begin(const Offset(0, 0), EduBoardTool.eraser, 2.0), isTrue);
      expect(ink.activeEraseRadius, closeTo(8.0, 1e-6));
      ink.move(const Offset(10, 0));
      expect(ink.activeEraseRadius, closeTo(8.0, 1e-6));
      ink.cancel();
      expect(ink.isErasing, isFalse);
    });
  });

  group('EduStylusHardware event parsing', () {
    test('maps doubleTap, toggleEraser and squeeze to toggleEraser while respecting iOS ignore', () {
      expect(
        EduStylusHardware.parseEvent({'event': 'doubleTap', 'preferredAction': 'switchEraser'}),
        EduStylusHardwareAction.toggleEraser,
      );
      expect(
        EduStylusHardware.parseEvent({'event': 'doubleTap', 'preferredAction': 'switchPrevious'}),
        EduStylusHardwareAction.toggleEraser,
      );
      expect(
        EduStylusHardware.parseEvent({'event': 'squeeze', 'preferredAction': 'showColorPalette'}),
        EduStylusHardwareAction.toggleEraser,
      );
      expect(
        EduStylusHardware.parseEvent({'event': 'doubleTap', 'preferredAction': 'ignore'}),
        isNull,
      );
      expect(
        EduStylusHardware.parseEvent({'event': 'squeeze', 'preferredAction': 'ignore'}),
        isNull,
      );
      expect(EduStylusHardware.parseEvent('toggleEraser'), EduStylusHardwareAction.toggleEraser);
      expect(EduStylusHardware.parseEvent({'event': 'unknown'}), isNull);
    });
  });

  group('Whiteboard hardware stylus double-tap & inverted-stylus pressure eraser', () {
    testWidgets('Apple Pencil / Android hardware double-tap toggles between pen and eraser cleanly', (tester) async {
      final controller = StreamController<EduStylusHardwareAction>.broadcast();
      EduStylusHardware.debugEventStream = controller.stream;
      addTearDown(() async {
        EduStylusHardware.debugEventStream = null;
        await controller.close();
      });

      await _mountBoard(tester);
      expect(_canvas(tester).tool, EduBoardTool.pan);

      // Hardware double-tap switches directly to eraser.
      controller.add(EduStylusHardwareAction.toggleEraser);
      await tester.pump();
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.eraser);
      expect(find.text('已切至橡皮擦'), findsOneWidget);

      // Second hardware double-tap restores last pen tool (bluePen).
      controller.add(EduStylusHardwareAction.toggleEraser);
      await tester.pump();
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.bluePen);
      expect(find.text('已切回蓝笔'), findsOneWidget);

      // No stray strokes created by hardware events.
      expect(_canvas(tester).ink.strokes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('hover stylus barrel-button double-tap toggles eraser', (tester) async {
      final controller = StreamController<EduStylusHardwareAction>.broadcast();
      EduStylusHardware.debugEventStream = controller.stream;
      addTearDown(() async {
        EduStylusHardware.debugEventStream = null;
        await controller.close();
      });
      await _mountBoard(tester);
      final canvasRect = tester.getRect(find.byType(EduBoardCanvas));
      final p = canvasRect.center + const Offset(220, 0);

      void hover(int buttons, Duration timeStamp) {
        tester.binding.handlePointerEvent(
          PointerHoverEvent(
            timeStamp: timeStamp,
            kind: PointerDeviceKind.stylus,
            position: p,
            buttons: buttons,
          ),
        );
      }

      hover(kPrimaryStylusButton, const Duration(milliseconds: 100));
      hover(0, const Duration(milliseconds: 150));
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.pan);

      hover(kPrimaryStylusButton, const Duration(milliseconds: 260));
      hover(0, const Duration(milliseconds: 300));
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.eraser);

      // Android can also report the same release through the native key channel.
      await tester.pump(const Duration(milliseconds: 40));
      final primary = EduStylusHardware.parseEvent({
        'event': 'doubleTap', 'source': 'android_stylus_key', 'keyCode': 308,
      })!;
      controller.add(primary);
      await tester.pump();
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.eraser);
      await tester.pump(const Duration(milliseconds: 500));

      // Two distinct native gestures must not be throttled.
      controller.add(primary);
      await tester.pump();
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.bluePen);
      controller.add(primary);
      await tester.pump();
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.eraser);

      // Second barrel double-tap returns to pen.
      hover(kSecondaryStylusButton, const Duration(milliseconds: 800));
      hover(0, const Duration(milliseconds: 840));
      hover(kSecondaryStylusButton, const Duration(milliseconds: 980));
      hover(0, const Duration(milliseconds: 1020));
      await tester.pump();
      expect(_canvas(tester).tool, EduBoardTool.bluePen);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('scratchpad pen contact replaces an inverted hover without another hover event', (tester) async {
      await _mountBoard(tester, scratchpad: true);
      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s1')));
      await tester.pumpAndSettle();
      final sheet = find.byKey(EduBoardScratchpad.canvasKey('s1'));
      final center = tester.getCenter(sheet);
      double cursorRadius() {
        final plot = find.descendant(of: sheet, matching: find.byType(CustomPaint)).first;
        final canvas = TestRecordingCanvas();
        tester.widget<CustomPaint>(plot).painter!.paint(canvas, tester.getSize(plot));
        return canvas.invocations.lastWhere((e) => e.invocation.memberName == #drawCircle)
            .invocation.positionalArguments[1] as double;
      }

      tester.binding.handlePointerEvent(PointerHoverEvent(kind: PointerDeviceKind.invertedStylus, position: center));
      await tester.pump();
      expect(cursorRadius(), 16);
      final eraser = await tester.startGesture(center, kind: PointerDeviceKind.invertedStylus);
      await eraser.up();
      await tester.pump();
      final pen = await tester.startGesture(center, kind: PointerDeviceKind.stylus);
      await tester.pump();
      expect(cursorRadius(), lessThan(5));
      await pen.up();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('inverted stylus passes real pressure into eraser radius on canvas and scratchpad', (tester) async {
      await _mountBoard(tester, scratchpad: true);
      final canvasRect = tester.getRect(find.byType(EduBoardCanvas));
      final origin = canvasRect.topLeft + const Offset(820, 260);

      // Draw a stroke on blank canvas with stylus first.
      final draw = await tester.startGesture(origin, kind: PointerDeviceKind.stylus);
      await draw.moveBy(const Offset(80, 0));
      await draw.up();
      await tester.pump();
      expect(_canvas(tester).ink.strokes, hasLength(1));

      // Press invertedStylus with heavy pressure (pressure=1.0) at a distance of 26px from stroke.
      const pointer = 91;
      tester.binding.handlePointerEvent(
        PointerDownEvent(
          pointer: pointer,
          kind: PointerDeviceKind.invertedStylus,
          position: origin + const Offset(40, 26),
          pressure: 1.0,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
      );
      await tester.pump();
      expect(_canvas(tester).ink.isErasing, isTrue);
      expect(_canvas(tester).ink.activeEraseRadius, greaterThan(26.0));
      expect(_canvas(tester).ink.strokes, isEmpty);

      tester.binding.handlePointerEvent(
        PointerUpEvent(
          pointer: pointer,
          kind: PointerDeviceKind.invertedStylus,
          position: origin + const Offset(40, 26),
          pressure: 0.0,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
      );
      await tester.pump();
      expect(_canvas(tester).ink.isErasing, isFalse);

      // Scratchpad also supports invertedStylus pressure erase cleanly.
      final toggle = find.byKey(EduBoardScratchpad.toggleKey('s1'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final sheet = find.byKey(EduBoardScratchpad.canvasKey('s1'));
      final sheetCenter = tester.getCenter(sheet);

      final padDraw = await tester.startGesture(sheetCenter - const Offset(30, 0), kind: PointerDeviceKind.stylus);
      await padDraw.moveBy(const Offset(60, 0));
      await padDraw.up();
      await tester.pump();
      expect(find.text('1 笔'), findsOneWidget);

      const padPointer = 92;
      tester.binding.handlePointerEvent(
        PointerDownEvent(
          pointer: padPointer,
          kind: PointerDeviceKind.invertedStylus,
          position: sheetCenter + const Offset(0, 24),
          pressure: 1.0,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
      );
      tester.binding.handlePointerEvent(
        PointerUpEvent(
          pointer: padPointer,
          kind: PointerDeviceKind.invertedStylus,
          position: sheetCenter + const Offset(0, 24),
          pressure: 0.0,
          pressureMin: 0.0,
          pressureMax: 1.0,
        ),
      );
      await tester.pump();
      expect(find.text('1 笔'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
