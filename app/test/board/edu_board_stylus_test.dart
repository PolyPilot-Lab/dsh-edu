import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/common/stylus_slider.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _openBoard(WidgetTester tester, {bool scratchpad = false, EduBoardDoc? doc}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 920);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        theme: buildLightTheme(),
        home: EduBoardPage(
          doc: doc ?? eduSampleBoard(),
          onSubmitInkVision: scratchpad ? (_, _) {} : null,
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('Use in-memory preferences')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('tool-blue')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('tool-stylus-only')));
  await tester.pumpAndSettle();
  if (doc == null) {
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(_canvas(tester).activeStepId, 's2_integral');
  }
  expect(_canvas(tester).stylusOnly, isTrue);
  expect(_canvas(tester).ink.inputEnabled, isTrue);
}

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget(find.byType(EduBoardCanvas));

Finder _slider(Type lab) => find.descendant(of: find.byType(lab), matching: find.byType(Slider));

void main() {
  testWidgets('focused phone card clears the pen case on either side', (tester) async {
    final doc = parseEduBoard('{"id":"phone","steps":[{"id":"s1","body":"第一步"}]}')!;
    await _openBoard(tester, doc: doc);
    for (final width in [360.0, 320.0]) {
      tester.view.physicalSize = Size(width, 780);
      await tester.pumpAndSettle();
      for (final right in [false, true]) {
        final card = tester.getRect(find.byType(EduBoardCard));
        final dock = tester.getRect(find.byKey(const ValueKey('edu-board-side-pencase')));
        expect(dock.center.dx > width / 2, right);
        expect(card.left, greaterThanOrEqualTo(0));
        expect(card.right, lessThanOrEqualTo(width));
        expect(card.overlaps(dock), isFalse, reason: 'card $card, dock $dock');
        await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('contextual stroke control draws lines and arrows that survive undo and reload', (tester) async {
    final doc = parseEduBoard('{"id":"geometry","steps":[{"id":"s1","body":"画出方向"}]}')!;
    await _openBoard(tester, doc: doc);
    final shape = find.byKey(const ValueKey('ink-stroke-shape'));
    final ink = _canvas(tester).ink;
    for (final next in [EduStrokeShape.line, EduStrokeShape.arrow]) {
      await tester.tap(shape);
      await tester.pumpAndSettle();
      expect(_canvas(tester).strokeShape, next);
      final pen = await tester.startGesture(const Offset(256, 400), kind: PointerDeviceKind.stylus);
      await pen.moveBy(const Offset(50, 45));
      await pen.moveBy(const Offset(50, -45));
      await pen.up();
      await tester.pumpAndSettle();
      final stroke = ink.strokes.last;
      expect(stroke.points.map((p) => p.dy).toSet(), hasLength(1));
      expect(stroke.extras, hasLength(next == EduStrokeShape.arrow ? 2 : 0));
    }
    await tester.tap(find.byKey(const ValueKey('tool-undo')));
    await tester.pumpAndSettle();
    expect(ink.strokes, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('tool-redo')));
    await tester.pumpAndSettle();
    final restored = EduInkController()..loadJson(ink.encodeJson());
    expect(restored.strokes, hasLength(2));
    expect(restored.strokes.last.extras, hasLength(2));
    await tester.tap(shape);
    await tester.pumpAndSettle();
    expect(_canvas(tester).strokeShape, EduStrokeShape.freehand);
  });

  testWidgets('stylus taps can pick, reset and skip a prediction without leaving dots', (tester) async {
    final doc = parseEduBoard('''
      {"id":"prediction","steps":[{"id":"s1","body":"隐藏内容",
       "predict":{"question":"选哪一项？","options":["甲","乙"],"correctIndex":0}}]}
    ''')!;
    await _openBoard(tester, doc: doc);
    Future<void> tap(String key) async {
      final pen = await tester.startGesture(tester.getCenter(find.byKey(ValueKey(key))), kind: PointerDeviceKind.stylus);
      await pen.moveBy(const Offset(2, 1));
      await pen.up();
      await tester.pumpAndSettle();
    }

    final mask = find.byKey(const ValueKey('predict-masked-placeholder'));
    final cancel = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('predict-option-0'))),
      kind: PointerDeviceKind.stylus,
    );
    await cancel.moveBy(const Offset(3, 1));
    await cancel.cancel();
    await tester.pumpAndSettle();
    expect(mask, findsOneWidget);
    await tap('predict-option-0');
    expect(mask, findsNothing);
    await tap('predict-reset');
    expect(mask, findsOneWidget);
    await tap('predict-skip');
    expect(mask, findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_canvas(tester).ink.strokes, isEmpty);
    expect(_canvas(tester).ink.hasActive, isFalse);
  });

  testWidgets('stylus taps integral buttons but a drag starting there writes from the first sample', (tester) async {
    await _openBoard(tester);
    final lab = find.byType(IntegralLabWidget);
    final left = find.descendant(of: lab, matching: find.text('左'));
    final reset = find.descendant(of: lab, matching: find.text('复位'));
    final start = tester.getCenter(left);
    final drag = await tester.startGesture(start, kind: PointerDeviceKind.stylus);
    await drag.moveBy(const Offset(4, 0));
    await drag.moveBy(const Offset(80, 0));
    await drag.up();
    await tester.pumpAndSettle();
    expect(reset, findsNothing);
    final ink = _canvas(tester).ink;
    expect(ink.strokes, hasLength(1));
    final stroke = ink.strokes.single;
    expect(stroke.points.first.dx, closeTo(_canvas(tester).camera.screenToWorld(start).dx, 1));
    Future<void> tap(Finder button) async {
      final pen = await tester.startGesture(tester.getCenter(button), kind: PointerDeviceKind.stylus);
      await pen.up();
      await tester.pumpAndSettle();
    }

    await tap(left);
    expect(reset, findsOneWidget);
    await tap(reset);
    expect(reset, findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(ink.strokes, hasLength(1));
  });

  testWidgets('stylus drags the integral slider without marking the board, then touch still works', (tester) async {
    await _openBoard(tester);
    final slider = _slider(IntegralLabWidget);
    double value() => tester.widget<Slider>(slider).value;
    final initial = value();
    final pen = await tester.startGesture(tester.getCenter(slider), kind: PointerDeviceKind.stylus);
    await tester.pump(kPressTimeout);
    final onDown = value();
    expect(onDown, greaterThan(initial));
    await pen.moveBy(const Offset(25, 0));
    await pen.moveBy(const Offset(45, 0));
    await tester.pump();
    expect(value(), greaterThan(onDown));
    expect(_canvas(tester).ink.hasActive, isFalse);
    await pen.up();
    await tester.pumpAndSettle();
    final adjusted = value();
    await tester.drag(slider, const Offset(-65, 0));
    await tester.pumpAndSettle();
    expect(value(), lessThan(adjusted));
    expect(_canvas(tester).ink.strokes, isEmpty);
  });

  for (final (name, lab) in [
    ('phys-t-slider', {'type': 'rc_circuit', 'r1': 1000, 'c': 2000, 't': 0}),
    ('algo-step-slider', {'type': 'bubble_sort'}),
    ('chem-vb-slider', {'type': 'titration', 'titrantVolumeMl': 0}),
  ]) {
    testWidgets('stylus adjusts $name in tablet handwriting mode without adding ink', (tester) async {
      final doc = parseEduBoardMap({
        'steps': [
          {'body': '观察变化', 'lab': lab},
        ],
      })!;
      await _openBoard(tester, doc: doc);
      final slider = find.byKey(ValueKey(name));
      double value() => tester.widget<Slider>(slider).value;
      expect(value(), 0);
      final pen = await tester.startGesture(tester.getCenter(slider), kind: PointerDeviceKind.stylus);
      await tester.pump(kPressTimeout);
      final onDown = value();
      await pen.moveBy(const Offset(25, 0));
      await pen.moveBy(const Offset(45, 0));
      await tester.pump();
      expect(value(), greaterThan(onDown));
      expect(_canvas(tester).ink.hasActive, isFalse);
      await pen.up();
      await tester.pumpAndSettle();
      expect(_canvas(tester).ink.strokes, isEmpty);
      expect(_canvas(tester).ink.hasPendingTap, isFalse);
    });
  }

  testWidgets('pen annotation on an RC plot does not scrub the time cursor', (tester) async {
    final doc = parseEduBoard('{"steps":[{"body":"电路","lab":{"type":"rc_circuit","t":0}}]}')!;
    await _openBoard(tester, doc: doc);
    final plot = find.byKey(const ValueKey('phys-rc-curve'));
    final pen = await tester.startGesture(tester.getCenter(plot), kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(75, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byKey(const ValueKey('phys-t-slider'))).value, 0);
    expect(_canvas(tester).ink.strokes, hasLength(1));
  });

  testWidgets('stylus writes through a slider and a resting palm cannot change the value', (tester) async {
    await _openBoard(tester);
    final slider = _slider(IntegralLabWidget);
    final center = tester.getCenter(slider);
    final initial = tester.widget<Slider>(slider).value;
    final ink = _canvas(tester).ink;
    final pen = await tester.startGesture(center - const Offset(0, 78), kind: PointerDeviceKind.stylus);
    await pen.moveTo(center);
    await tester.pump();
    final palm = await tester.startGesture(center);
    await palm.moveBy(const Offset(90, 0));
    await tester.pump();
    await palm.up();
    await pen.moveTo(center + const Offset(0, 50));
    await pen.up();
    await tester.pumpAndSettle();
    expect(ink.strokes, hasLength(1));
    expect(ink.strokes.single.points.last.dy - ink.strokes.single.points.first.dy, greaterThan(80));
    expect(tester.widget<Slider>(slider).value, initial);
  });

  testWidgets('a stylus dot on another formula does not select the card', (tester) async {
    await _openBoard(tester);
    final formula = find
        .descendant(of: find.byKey(const ValueKey('board-card-s1_tangent')), matching: find.byType(FittedBox))
        .first;
    final pen = await tester.startGesture(tester.getCenter(formula), kind: PointerDeviceKind.stylus);
    await pen.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(_canvas(tester).ink.strokes, hasLength(1));
    expect(_canvas(tester).activeStepId, 's2_integral');
  });

  testWidgets('a stylus button mask without the mouse primary bit still writes on a graph', (tester) async {
    await _openBoard(tester);
    final slider = _slider(TangentLabWidget);
    final initial = tester.widget<Slider>(slider).value;
    final start = tester.getCenter(slider) - const Offset(0, 105);
    final pen = await tester.startGesture(start, kind: PointerDeviceKind.stylus, buttons: kPrimaryStylusButton);
    await pen.moveBy(const Offset(-74, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(_canvas(tester).ink.strokes, hasLength(1));
    expect(tester.widget<Slider>(slider).value, initial);
  });

  testWidgets('a zoomed-in slider receives stylus hits beyond the unscaled card bounds', (tester) async {
    await _openBoard(tester);
    final slider = _slider(IntegralLabWidget);
    final canvas = _canvas(tester);
    final camera = canvas.cameraListenable!.value;
    canvas.onCameraChanged(camera.zoomAround(tester.getCenter(slider), 1.8));
    await tester.pumpAndSettle();
    final before = tester.widget<Slider>(slider).value;
    final pen = await tester.startGesture(tester.getCenter(slider), kind: PointerDeviceKind.stylus);
    await tester.pump(kPressTimeout);
    final onDown = tester.widget<Slider>(slider).value;
    expect(onDown, greaterThan(before));
    await pen.moveBy(const Offset(42, 0));
    await pen.moveBy(const Offset(56, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, greaterThan(onDown));
    expect(canvas.ink.strokes, isEmpty);
  });

  testWidgets('a pen reporting a barrel button can still drag the division slider', (tester) async {
    await _openBoard(tester);
    final slider = _slider(IntegralLabWidget);
    final before = tester.widget<Slider>(slider).value;
    final pen = await tester.startGesture(
      tester.getCenter(slider),
      kind: PointerDeviceKind.stylus,
      buttons: kPrimaryStylusButton,
    );
    await tester.pump(kPressTimeout);
    final onDown = tester.widget<Slider>(slider).value;
    expect(onDown, greaterThan(before));
    await pen.moveBy(const Offset(75, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, greaterThan(onDown));
    expect(_canvas(tester).ink.strokes, isEmpty);
  });

  testWidgets('a cancelled pen drag releases the control and the graph can be marked', (tester) async {
    await _openBoard(tester);
    final slider = _slider(TangentLabWidget);
    final center = tester.getCenter(slider);
    final drag = await tester.startGesture(center, kind: PointerDeviceKind.stylus);
    await drag.moveBy(const Offset(-62, 0));
    await drag.cancel();
    await tester.pumpAndSettle();
    final before = tester.widget<Slider>(slider).value;
    final pen = await tester.startGesture(center - const Offset(0, 105), kind: PointerDeviceKind.stylus);
    await tester.pump(kPressTimeout);
    expect(tester.widget<Slider>(slider).value, before);
    await pen.moveBy(const Offset(72, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, before);
    expect(_canvas(tester).ink.strokes, hasLength(1));
  });

  testWidgets('embedded live sliders also own the stylus for the whole drag', (tester) async {
    await _openBoard(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
    }
    final slider = find
        .descendant(of: find.byKey(const ValueKey('board-card-s4_curve')), matching: find.byType(Slider))
        .first;
    final before = tester.widget<Slider>(slider).value;
    final drag = await tester.startGesture(tester.getCenter(slider), kind: PointerDeviceKind.stylus);
    await drag.moveBy(const Offset(63, 0));
    await drag.moveBy(const Offset(12, 55));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, greaterThan(before));
    expect(_canvas(tester).ink.strokes, isEmpty);
  });

  testWidgets('slider taps do not count towards the pen double-tap eraser shortcut', (tester) async {
    await _openBoard(tester);
    final center = tester.getCenter(_slider(IntegralLabWidget));
    final tool = _canvas(tester).tool;
    for (var i = 0; i < 2; i++) {
      final tap = await tester.startGesture(center, kind: PointerDeviceKind.stylus);
      await tap.up();
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(_canvas(tester).tool, tool);
    expect(_canvas(tester).ink.hasPendingTap, isFalse);
    expect(_canvas(tester).ink.strokes, isEmpty);
  });

  testWidgets('writing on the embedded scratchpad does not duplicate ink on the board', (tester) async {
    await _openBoard(tester, scratchpad: true);
    final toggle = find.byKey(EduBoardScratchpad.toggleKey('s1_tangent'));
    final tap = await tester.startGesture(tester.getCenter(toggle), kind: PointerDeviceKind.stylus);
    await tap.up();
    await tester.pumpAndSettle();
    final sheet = find.byKey(EduBoardScratchpad.canvasKey('s1_tangent'));
    final drag = await tester.startGesture(tester.getCenter(sheet), kind: PointerDeviceKind.stylus);
    await drag.moveBy(const Offset(48, 0));
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('1 笔'), findsOneWidget);
    expect(_canvas(tester).ink.strokes, isEmpty);
  });

  for (final (min, max) in [(0.0, 1.0), (-5.6, 1.4)]) {
    testWidgets('a barrel-button drag separates overlapping range thumbs at the maximum $max', (tester) async {
      RangeValues? changed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StylusControlScope(
              claim: (_) => true,
              child: StylusSlider(
                child: RangeSlider(
                  min: min,
                  max: max,
                  values: RangeValues(max, max),
                  divisions: 70,
                  onChanged: (v) => changed = v,
                ),
              ),
            ),
          ),
        ),
      );
      final slider = tester.getRect(find.byType(RangeSlider));
      final pen = await tester.startGesture(
        slider.centerRight - const Offset(24, 0),
        kind: PointerDeviceKind.stylus,
        buttons: kPrimaryStylusButton,
      );
      expect(changed, isNull);
      await pen.moveTo(slider.center);
      await pen.up();
      expect(changed?.start, closeTo((min + max) / 2, 1e-10));
      expect(changed?.end, max);
    });
  }

  testWidgets('a barrel-button range drag keeps its thumb, steps and final value before a rebuild', (tester) async {
    RangeValues? changed;
    RangeValues? ended;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StylusControlScope(
            claim: (_) => true,
            child: StylusSlider(
              child: RangeSlider(
                values: const RangeValues(0.2, 0.8),
                divisions: 10,
                onChanged: (v) => changed = v,
                onChangeEnd: (v) => ended = v,
              ),
            ),
          ),
        ),
      ),
    );
    final slider = tester.getRect(find.byType(RangeSlider));
    final pen = await tester.startGesture(
      slider.centerLeft + Offset(slider.width * 0.2, 0),
      kind: PointerDeviceKind.stylus,
      buttons: kStylusContact | kPrimaryStylusButton,
    );
    await pen.moveTo(slider.center);
    await pen.up();
    expect(changed, const RangeValues(0.5, 0.8));
    expect(ended, changed);
  });
}
