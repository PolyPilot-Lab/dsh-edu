import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwritten_math.dart';
import 'package:dsh_app/ui/chat/render/markdown_math.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

final _lightTheme = buildLightTheme();
final _darkTheme = buildDarkTheme();

Widget _host(Widget child, {bool dark = false, bool reduced = false}) => MaterialApp(
  theme: dark ? _darkTheme : _lightTheme,
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Center(child: child),
    ),
  ),
);

Future<(int width, int height, Uint8List rgba)> _captureRgba(
  WidgetTester tester,
  Key boundaryKey,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
  late ui.Image image;
  late ByteData bytes;
  await tester.runAsync(() async {
    image = await boundary.toImage();
    bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
  });
  return (image.width, image.height, bytes.buffer.asUint8List());
}

int _countInkPixels(Uint8List rgba, {int alphaThreshold = 20}) {
  var count = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] >= alphaThreshold) count++;
  }
  return count;
}

int _countDifferentPixels(Uint8List a, Uint8List b) {
  if (a.length != b.length) return -1;
  var diff = 0;
  for (var i = 0; i < a.length; i += 4) {
    if (a[i] != b[i] ||
        a[i + 1] != b[i + 1] ||
        a[i + 2] != b[i + 2] ||
        a[i + 3] != b[i + 3]) {
      diff++;
    }
  }
  return diff;
}

void main() {
  testWidgets('renders full LaTeX syntax suite on whiteboard and chalkboard with real ink', (
    tester,
  ) async {
    const formulas = <String>[
      r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
      r'\lim_{n \to \infty} \left(1 + \frac{1}{n}\right)^n = e',
      r'\int_{0}^{\pi} \sin(\theta)\,d\theta = \sum_{k=1}^{\infty} \frac{1}{k^2} = \frac{\pi^2}{6}',
      r'R(\theta) = \begin{pmatrix} \cos\theta & -\sin\theta \\ \sin\theta & \cos\theta \end{pmatrix}\ \text{旋转矩阵}',
      r'f(x) = \begin{cases} \frac{\partial u}{\partial x}, & x \in \mathbb{R}^+ \\ 0, & \forall x \le 0 \end{cases}',
      r'\mathbf{F} = m\vec{a},\quad \hat{e}_1 \cdot \overline{AB} \neq 0 \tag{1}',
    ];

    for (final chalk in [false, true]) {
      final inkColor = chalk ? const Color(0xFFF1F5F0) : const Color(0xFF1C1F26);
      for (var i = 0; i < formulas.length; i++) {
        final key = ValueKey('formula-$chalk-$i');
        await tester.pumpWidget(
          _host(
            RepaintBoundary(
              key: key,
              child: EduBoardHandwrittenMathView(
                formulas[i],
                displayMode: true,
                chalk: chalk,
                textStyle: TextStyle(fontSize: 22, color: inkColor),
              ),
            ),
            dark: chalk,
          ),
        );
        await tester.pumpAndSettle();
        final (w, h, rgba) = await _captureRgba(tester, key);
        expect(w, greaterThan(20), reason: 'formula[$i] chalk=$chalk width');
        expect(h, greaterThan(16), reason: 'formula[$i] chalk=$chalk height');
        expect(
          _countInkPixels(rgba),
          greaterThan(120),
          reason: 'formula[$i] chalk=$chalk should paint visible handwritten ink',
        );
      }
    }
  });

  testWidgets('handwritten renderer visually diverges from stock Math.tex and adds chalk halo', (
    tester,
  ) async {
    const tex = r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}';
    const boxKey = ValueKey('compare-box');

    Future<Uint8List> renderFixed(Widget child) async {
      await tester.pumpWidget(
        _host(
          RepaintBoundary(
            key: boxKey,
            child: SizedBox(width: 320, height: 96, child: Center(child: child)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final (_, _, rgba) = await _captureRgba(tester, boxKey);
      return rgba;
    }

    final stock = await renderFixed(
      const Math.tex(
        tex,
        displayMode: true,
        block: false,
        wrap: false,
        overflow: MathOverflow.visible,
        textStyle: TextStyle(fontSize: 22, color: Colors.black),
      ),
    );
    final whiteboard = await renderFixed(
      const EduBoardHandwrittenMathView(
        tex,
        displayMode: true,
        chalk: false,
        textStyle: TextStyle(fontSize: 22, color: Colors.black),
      ),
    );
    final chalkboard = await renderFixed(
      const EduBoardHandwrittenMathView(
        tex,
        displayMode: true,
        chalk: true,
        textStyle: TextStyle(fontSize: 22, color: Colors.black),
      ),
    );

    expect(_countDifferentPixels(stock, whiteboard), greaterThan(300));
    expect(_countDifferentPixels(whiteboard, chalkboard), greaterThan(150));
    // Chalk halo adds extra semi-transparent edge ink around strokes.
    expect(_countInkPixels(chalkboard, alphaThreshold: 12), greaterThan(_countInkPixels(whiteboard, alphaThreshold: 12)));
  });

  testWidgets('MathFormula scopes handwritten rendering strictly to EduBoardHandwrittenMathScope', (
    tester,
  ) async {
    const style = TextStyle(fontSize: 16, color: Colors.black);

    // Outside board scope (regular chat screen): must stay on stock Math.tex.
    await tester.pumpWidget(
      _host(const MathFormula(tex: r'\frac{a}{b} + \sqrt{x}', style: style, display: true)),
    );
    expect(find.byType(Math), findsOneWidget);
    expect(find.byType(EduBoardHandwrittenMathView), findsNothing);

    // Inside board scope: must use EduBoardHandwrittenMathView with inherited chalk flag.
    await tester.pumpWidget(
      _host(
        const EduBoardHandwrittenMathScope(
          chalk: true,
          child: MathFormula(tex: r'\frac{a}{b} + \sqrt{x}', style: style, display: false),
        ),
        dark: true,
      ),
    );
    expect(find.byType(EduBoardHandwrittenMathView), findsOneWidget);
    expect(find.byType(Math), findsNothing);
    final view = tester.widget<EduBoardHandwrittenMathView>(
      find.byType(EduBoardHandwrittenMathView),
    );
    expect(view.chalk, isTrue);
    expect(view.displayMode, isFalse);
  });

  testWidgets('invalid LaTeX falls back cleanly to MathSource via onError', (tester) async {
    const broken = r'\frac{1}{';
    await tester.pumpWidget(
      _host(
        const EduBoardHandwrittenMathScope(
          chalk: false,
          child: MathFormula(
            tex: broken,
            style: TextStyle(fontSize: 16, color: Colors.black),
            display: true,
          ),
        ),
      ),
    );
    expect(find.byType(MathSource), findsOneWidget);
    expect(find.textContaining(r'\frac{1}{'), findsOneWidget);
  });

  testWidgets('exposes spoken Semantics label and alphabetic MathBaseline for inline alignment', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        _host(
          const Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('令 ', style: TextStyle(fontSize: 16)),
              EduBoardHandwrittenMathView(
                r'\frac{a}{b} + x^2',
                displayMode: false,
                textStyle: TextStyle(fontSize: 19, color: Colors.black),
              ),
              Math.tex(
                r'\frac{a}{b} + x^2',
                displayMode: false,
                block: false,
                wrap: false,
                overflow: MathOverflow.visible,
                textStyle: TextStyle(fontSize: 19, color: Colors.black),
              ),
              Text(' 成立', style: TextStyle(fontSize: 16)),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mathNode = tester.getSemantics(find.byType(EduBoardHandwrittenMathView));
      expect(mathNode.label, isNotEmpty);

      final baselineWidget = tester.widget<MathBaseline>(find.byType(MathBaseline));
      final handRect = tester.getRect(find.byType(EduBoardHandwrittenMathView));
      final stockRect = tester.getRect(find.byType(Math));
      expect(baselineWidget.baseline, greaterThan(8.0));
      expect(baselineWidget.baseline, lessThan(handRect.height));
      // Handwritten view centers symmetrically around stock Math.tex on the shared baseline.
      expect(handRect.center.dy, closeTo(stockRect.center.dy, 1.5));
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'EduBoardCard renders main complex formula, inline and block markdown formulas in handwritten style with stable completion pixels and formula anchor',
    (tester) async {
      const cardBoundary = ValueKey('edu-board-card-handwritten');
      Map<EduCueTarget, Rect> measuredAnchors = const {};

      const step = EduBoardStep(
        id: 'step-complex',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '微积分与线性代数',
        formula: r'\frac{dy}{dx} = \lim_{h \to 0} \frac{f(x+h)-f(x)}{h}',
        body: r'''其中内联公式 $\alpha + \beta = \frac{\pi}{2}$ 与矩阵：

$$\int_{0}^{\pi} \sin(\theta)\,d\theta = 2$$''',
      );

      Widget buildCard({
        required EduBoardSurface surface,
        required double progress,
        bool lecturePaused = false,
        bool reduced = false,
      }) => _host(
        RepaintBoundary(
          key: cardBoundary,
          child: SizedBox(
            width: 460,
            child: EduBoardCard(
              step: step,
              active: true,
              readingPhase: ReadAloudPhase.idle,
              surface: surface,
              writeProgress: progress,
              lecturePaused: lecturePaused,
              onAnchorsMeasured: (anchors) => measuredAnchors = anchors,
              onSelect: () {},
              onReadStep: () {},
            ),
          ),
        ),
        dark: surface == EduBoardSurface.chalkboard,
        reduced: reduced,
      );

      // Whiteboard complete state: main formula + inline + block all use handwritten view.
      await tester.pumpWidget(buildCard(surface: EduBoardSurface.whiteboard, progress: 1.0));
      await tester.pumpAndSettle();

      expect(find.byType(Math), findsNothing);
      final whiteViews = tester
          .widgetList<EduBoardHandwrittenMathView>(find.byType(EduBoardHandwrittenMathView))
          .toList();
      expect(whiteViews.length, 3);
      expect(whiteViews.every((v) => !v.chalk), isTrue);
      expect(measuredAnchors[EduCueTarget.formula], isNotNull);
      expect(measuredAnchors[EduCueTarget.formula]!.width, greaterThan(40));
      expect(measuredAnchors[EduCueTarget.formula]!.height, greaterThan(20));

      final (_, _, pixelsAtDone) = await _captureRgba(tester, cardBoundary);

      // Rebuild / pause / reduced motion must keep pixel-identical completed output.
      await tester.pumpWidget(
        buildCard(
          surface: EduBoardSurface.whiteboard,
          progress: 1.0,
          lecturePaused: true,
        ),
      );
      await tester.pumpAndSettle();
      final (_, _, pixelsAtPause) = await _captureRgba(tester, cardBoundary);
      expect(_countDifferentPixels(pixelsAtDone, pixelsAtPause), 0);

      await tester.pumpWidget(
        buildCard(
          surface: EduBoardSurface.whiteboard,
          progress: 0.4,
          reduced: true,
        ),
      );
      await tester.pumpAndSettle();
      final (_, _, pixelsAtReduced) = await _captureRgba(tester, cardBoundary);
      expect(_countDifferentPixels(pixelsAtDone, pixelsAtReduced), 0);

      // Switching surface to chalkboard propagates chalk=true to all 3 formulas.
      await tester.pumpWidget(buildCard(surface: EduBoardSurface.chalkboard, progress: 1.0));
      await tester.pumpAndSettle();
      final chalkViews = tester
          .widgetList<EduBoardHandwrittenMathView>(find.byType(EduBoardHandwrittenMathView))
          .toList();
      expect(chalkViews.length, 3);
      expect(chalkViews.every((v) => v.chalk), isTrue);
    },
  );
}
