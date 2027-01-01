import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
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

Future<void> _openBoard(WidgetTester tester, {bool scratchpad = false}) async {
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
          doc: eduSampleBoard(),
          onSubmitInkVision: scratchpad ? (_, _) {} : null,
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('Use in-memory preferences')),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('edu-board-tablet-handwrite')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('handwrite-next')));
  await tester.pumpAndSettle();
  expect(_canvas(tester).stylusOnly, isTrue);
  expect(_canvas(tester).ink.inputEnabled, isTrue);
  expect(_canvas(tester).activeStepId, 's2_integral');
}

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget(find.byType(EduBoardCanvas));

Finder _slider(Type lab) => find.descendant(of: find.byType(lab), matching: find.byType(Slider));

void main() {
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
    await pen.moveBy(const Offset(72, 0));
    await pen.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, before);
    expect(_canvas(tester).ink.strokes, hasLength(1));
  });

  testWidgets('embedded live sliders also own the stylus for the whole drag', (tester) async {
    await _openBoard(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('handwrite-next')));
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
