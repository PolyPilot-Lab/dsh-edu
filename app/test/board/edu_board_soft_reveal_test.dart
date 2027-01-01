import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_handwritten_math.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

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

Widget _card(
  double progress, {
  String formula = 'x+1=2',
  String body = '',
  bool resting = false,
  bool active = true,
  bool writingActive = false,
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  ValueChanged<Map<EduCueTarget, Rect>>? onAnchorsMeasured,
}) => SizedBox(
  width: 440,
  child: EduBoardCard(
    step: EduBoardStep(
      id: 's1',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: 'Solve',
      formula: formula,
      body: body,
    ),
    active: active,
    surface: surface,
    readingPhase: ReadAloudPhase.idle,
    writeProgress: progress,
    writingActive: writingActive,
    restingNib: resting,
    onAnchorsMeasured: onAnchorsMeasured,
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

  testWidgets('screen readers cannot announce a stroke formula before it starts', (tester) async {
    await tester.pumpWidget(_host(_card(0.2)));
    expect(tester.widget<EduStrokeFormulaView>(find.byKey(_stroke)).progress, 0);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'x\+1=2')), findsNothing);
    await tester.pumpWidget(_host(_card(1)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'x\+1=2')), findsOneWidget);
    await tester.pumpWidget(_host(_card(0.2)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'x\+1=2')), findsNothing);
  });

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
    expect(find.byKey(_stroke), findsOneWidget);
    final reducedStrokes = tester.widget<EduStrokeFormulaView>(find.byKey(_stroke));
    expect(reducedStrokes.progress, 1.0);
    expect(reducedStrokes.showNib, isFalse);
    expect(find.byType(Math), findsNothing);
    expect(_nib, findsNothing);
  });

  testWidgets(
    'stroke formula keeps identical handwritten strokes after completion, rebuild, pause, skip, and reduced motion',
    (tester) async {
      const demoFormula = r"f(x) = x^2, \quad f'(1) = 2, \quad y = 2x - 1";
      // Include a body so we can inspect the exact moment formulaProgress reaches 1.0
      // while the card itself is still actively writing (revealRunning == true).
      const body = '代入切点横坐标求得切线斜率并整理出最终切线方程。';
      const titleW = 0.18;
      const formulaW = 0.34;
      final bodyW = (body.runes.length / 22.0).clamp(0.36, 3.20);
      final totalW = titleW + formulaW + bodyW;

      Future<void> pumpAt(
        double wp, {
        bool writingActive = true,
        bool active = true,
        bool reduced = false,
      }) async {
        await tester.pumpWidget(
          _host(
            _card(
              wp,
              formula: demoFormula,
              body: body,
              surface: EduBoardSurface.chalkboard,
              writingActive: writingActive,
              active: active,
            ),
            reduced: reduced,
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<List<int>> captureFormulaPixels() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
        final boundaryOrigin = tester.getTopLeft(find.byKey(_boundary));
        final formulaRect = tester.getRect(find.byKey(_stroke)).shift(-boundaryOrigin);
        late final List<int> slice;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final width = image.width;
          final height = image.height;
          final x0 = formulaRect.left.floor().clamp(0, width - 1);
          final y0 = formulaRect.top.floor().clamp(0, height - 1);
          final x1 = formulaRect.right.ceil().clamp(x0 + 1, width);
          final y1 = formulaRect.bottom.ceil().clamp(y0 + 1, height);
          final out = <int>[];
          for (var y = y0; y < y1; y++) {
            for (var x = x0; x < x1; x++) {
              final off = (y * width + x) * 4;
              out
                ..add(raw.getUint8(off))
                ..add(raw.getUint8(off + 1))
                ..add(raw.getUint8(off + 2))
                ..add(raw.getUint8(off + 3));
            }
          }
          image.dispose();
          slice = out;
        });
        return slice;
      }

      final formulaStart = titleW / totalW;
      final formulaSpan = formulaW / totalW;
      await pumpAt(formulaStart + formulaSpan * 0.5);

      final formulaBoxFinder = find.byWidgetPredicate((w) => w is FittedBox && w.key is GlobalKey);
      final formulaRect = tester.getRect(formulaBoxFinder);
      final cardRect = tester.getRect(find.byType(EduBoardCard));
      expect(find.byKey(_stroke), findsOneWidget);
      expect(find.byType(Math), findsNothing);

      // Stroke progress advances linearly through the full formula slice (no 85% fade-out).
      for (final f in [0.5, 0.89, 0.95]) {
        await pumpAt(formulaStart + formulaSpan * f);
        expect(tester.getRect(formulaBoxFinder), formulaRect);
        expect(tester.getRect(find.byType(EduBoardCard)), cardRect);
        expect(find.byType(Math), findsNothing);
        final strokes = tester.widget<EduStrokeFormulaView>(find.byKey(_stroke));
        expect(strokes.progress, closeTo(f, 0.01));
        expect(strokes.showNib, isTrue);
      }

      // 1. Exact instant formula finishes while card is still writing (body starts next).
      await pumpAt(formulaStart + formulaSpan + 0.002);
      expect(tester.getRect(formulaBoxFinder), formulaRect);
      expect(tester.getRect(find.byType(EduBoardCard)), cardRect);
      expect(find.byType(Math), findsNothing);
      final justDone = tester.widget<EduStrokeFormulaView>(find.byKey(_stroke));
      expect(justDone.progress, 1.0);
      expect(justDone.showNib, isFalse);
      final justDonePixels = await captureFormulaPixels();
      // Sanity check: formula pixels contain non-empty chalk strokes.
      expect(justDonePixels.toSet().length, greaterThan(4));

      // 2. Card fully finished (progress == 1.0), 3. paused, 4. rebuilt/revisited, 5. reduced motion:
      // all must stay on EduStrokeFormulaView with ZERO pixel diff against the just-finished strokes.
      final settledChecks = <({String label, double wp, bool writingActive, bool active, bool reduced})>[
        (label: 'settled', wp: 1.0, writingActive: false, active: true, reduced: false),
        (label: 'revisited-inactive', wp: 1.0, writingActive: false, active: false, reduced: false),
        (label: 'rebuilt-active', wp: 1.0, writingActive: false, active: true, reduced: false),
        (label: 'reduced-motion', wp: 0.4, writingActive: true, active: true, reduced: true),
      ];
      for (final check in settledChecks) {
        await pumpAt(
          check.wp,
          writingActive: check.writingActive,
          active: check.active,
          reduced: check.reduced,
        );
        expect(find.byKey(_stroke), findsOneWidget, reason: check.label);
        expect(find.byType(Math), findsNothing, reason: check.label);
        final rectNow = tester.getRect(formulaBoxFinder);
        if (check.active) {
          expect(rectNow, formulaRect, reason: check.label);
        } else {
          // Inactive cards narrow the left accent bar by 1dp (0.5dp horizontal shift), keeping exact size.
          expect(rectNow.size, formulaRect.size, reason: check.label);
          expect(rectNow.top, formulaRect.top, reason: check.label);
        }
        expect(tester.getRect(find.byType(EduBoardCard)), cardRect, reason: check.label);
        final strokes = tester.widget<EduStrokeFormulaView>(find.byKey(_stroke));
        expect(strokes.progress, 1.0, reason: check.label);
        expect(strokes.showNib, isFalse, reason: check.label);
        if (check.active) {
          final pixels = await captureFormulaPixels();
          expect(pixels, equals(justDonePixels), reason: '${check.label} pixels must match finished stroke identically');
        }
      }
    },
  );

  testWidgets('stroke formula preserves semantics and anchor measurement while complex TeX keeps its full layout', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      Map<EduCueTarget, Rect>? strokeAnchors;
      await tester.pumpWidget(
        _host(
          _card(
            1.0,
            formula: r'f(x) = x^2',
            onAnchorsMeasured: (anchors) => strokeAnchors = anchors,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_stroke), findsOneWidget);
      expect(find.byType(Math), findsNothing);
      expect(find.bySemanticsLabel('f(x) = x²'), findsOneWidget);
      expect(strokeAnchors?[EduCueTarget.formula], isNotNull);
      expect(strokeAnchors![EduCueTarget.formula]!.width, greaterThan(20));
      expect(strokeAnchors![EduCueTarget.formula]!.height, greaterThan(15));

      Map<EduCueTarget, Rect>? texAnchors;
      await tester.pumpWidget(
        _host(
          _card(
            1.0,
            formula: r'\frac{dy}{dx} = 2x',
            onAnchorsMeasured: (anchors) => texAnchors = anchors,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_stroke), findsNothing);
      final fullFormula = find.byType(EduBoardHandwrittenMathView);
      expect(fullFormula, findsOneWidget);
      expect(tester.widget<EduBoardHandwrittenMathView>(fullFormula).tex, r'\frac{dy}{dx} = 2x');
      expect(tester.getSemantics(fullFormula).label, isNotEmpty);
      expect(texAnchors?[EduCueTarget.formula], isNotNull);
      expect(texAnchors![EduCueTarget.formula]!.width, greaterThan(20));
    } finally {
      semantics.dispose();
    }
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
