import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

final _theme = buildLightTheme();
const _boundary = ValueKey('ink');
const _stroke = ValueKey('edu-stroke-formula-s1');

Widget _host(Widget child, {bool reduced = false}) => MaterialApp(
  theme: _theme,
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Center(
        child: RepaintBoundary(key: _boundary, child: child),
      ),
    ),
  ),
);

Widget _ink(double progress, {bool singleLine = false, bool resting = false}) => EduBoardHandwriteReveal(
  progress: progress,
  singleLine: singleLine,
  restingNib: resting,
  child: const SizedBox(width: 100, height: 44, child: ColoredBox(color: Colors.black)),
);

Widget _card(double progress, {String formula = 'x+1=2', bool resting = false, bool active = true}) => SizedBox(
  width: 440,
  child: EduBoardCard(
    step: EduBoardStep(
      id: 's1',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: 'Solve',
      formula: formula,
    ),
    active: active,
    readingPhase: ReadAloudPhase.idle,
    writeProgress: progress,
    restingNib: resting,
    onSelect: () {},
    onReadStep: () {},
  ),
);

final _nib = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EduBoardHandwritingNibPainter);

void main() {
  for (final single in [false, true]) {
    testWidgets('14px fade is confined to the active strip (singleLine=$single)', (tester) async {
      await tester.pumpWidget(_host(_ink(single ? 0.5 : 0.75, singleLine: single)));
      final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
      await tester.runAsync(() async {
        final image = await box.toImage();
        final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        image.dispose();
        int alpha(int x, int y) => pixels.getUint8((y * 100 + x) * 4 + 3);
        expect(alpha(35, 33), 255);
        expect(alpha(42, 33), closeTo(137, 3));
        expect(alpha(49, 33), lessThan(15));
        expect(alpha(51, 33), 0);
        expect(alpha(42, 11), single ? alpha(42, 33) : 255);
        expect(alpha(90, 11), single ? 0 : 255);
      });
    });
  }

  testWidgets('endpoints and reduced motion never allocate a reveal layer', (tester) async {
    for (final p in [0.0, 0.001, 0.999, 1.0, 0.5]) {
      await tester.pumpWidget(_host(_ink(p), reduced: p == 0.5));
      expect(tester.getSize(find.byKey(_boundary)), const Size(100, 44));
      expect(find.byType(ClipPath), findsNothing);
      expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
      expect(_nib, findsNothing);
    }
  });

  testWidgets('card title and complex formula share the feather, reduced motion bypasses both', (tester) async {
    for (final p in [0.001, 0.999]) {
      await tester.pumpWidget(_host(_card(p, formula: r'\frac{1}{2}')));
      await tester.pumpAndSettle();
      expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
      expect(_nib, findsNothing);
    }
    for (final p in [0.2, 0.65]) {
      await tester.pumpWidget(_host(_card(p, formula: r'\frac{1}{2}')));
      await tester.pumpAndSettle();
      expect(tester.layers.whereType<ShaderMaskLayer>(), hasLength(1));
      expect(_nib, findsOneWidget);
    }
    await tester.pumpWidget(_host(_card(0.65, resting: true), reduced: true));
    expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    expect(find.byKey(_stroke), findsNothing);
    expect(_nib, findsNothing);
  });

  testWidgets('stroke tail dissolves monotonically inside the unchanged typeset box', (tester) async {
    // This card has only a title and a formula, weighted 0.18 and 0.34.
    Future<void> seek(double f) async {
      await tester.pumpWidget(_host(_card((0.18 + 0.34 * f) / 0.52)));
      await tester.pumpAndSettle();
    }

    await seek(0.5);
    final math = find.byWidgetPredicate((w) => w is FittedBox && w.key is GlobalKey);
    final formulaRect = tester.getRect(math);
    final cardRect = tester.getRect(find.byType(EduBoardCard));
    expect(find.byKey(_stroke), findsOneWidget);
    var previous = 1.0;
    for (final t in [0.89, 0.925, 0.97, 1.0]) {
      await seek(t);
      expect(tester.getRect(math), formulaRect);
      expect(tester.getRect(find.byType(EduBoardCard)), cardRect);
      if (t == 1) break;
      final strokes = tester.widget<EduStrokeFormulaView>(find.byKey(_stroke));
      expect(strokes.progress, 1);
      expect(strokes.showNib, isFalse);
      double opacity(Finder child) =>
          tester.widget<Opacity>(find.ancestor(of: child, matching: find.byType(Opacity)).first).opacity;
      final current = opacity(find.byKey(_stroke));
      expect(current, inExclusiveRange(0, previous));
      expect(current + opacity(math), closeTo(1, 0.0001));
      previous = current;
    }
    expect(find.byKey(_stroke), findsNothing);
  });

  testWidgets('parked nib follows the short final line instead of the full paragraph width', (tester) async {
    await tester.pumpWidget(
      _host(
        const EduBoardHandwriteReveal(
          progress: 1,
          restingNib: true,
          child: SizedBox(width: 300, child: Text('A long first line\nx')),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(find.text('A long first line\nx'));
    final end = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 18, extentOffset: 19)).last;
    final painter = tester.widget<CustomPaint>(_nib).painter! as EduBoardHandwritingNibPainter;
    expect(painter.restingTip!.dx, closeTo(end.right, 0.01));
    expect(painter.restingTip!.dy, inInclusiveRange(end.top, end.bottom));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('resting nib pulses in place, stops on reduced motion and belongs to one active section', (tester) async {
    await tester.pumpWidget(_host(_ink(1, resting: true)));
    final painter = tester.widget<CustomPaint>(_nib).painter! as EduBoardHandwritingNibPainter;
    final rect = tester.getRect(_nib);
    expect(painter.progress, 1);
    expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(painter.pulse!.value, closeTo(0.5, 0.01));
    expect(tester.getRect(_nib), rect);
    await tester.pumpWidget(_host(_ink(1, resting: true), reduced: true));
    await tester.pump();
    expect(_nib, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(_host(_card(1, resting: true)));
    expect(_nib, findsOneWidget);
    expect((tester.widget<CustomPaint>(_nib).painter! as EduBoardHandwritingNibPainter).singleLine, isTrue);
    await tester.pumpWidget(_host(_card(1, resting: true, active: false)));
    await tester.pumpAndSettle();
    expect(_nib, findsNothing);
  });
}
