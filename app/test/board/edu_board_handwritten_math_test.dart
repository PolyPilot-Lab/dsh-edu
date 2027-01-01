import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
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
      r'\int_{0}^{\pi} \sin(\theta)\,d\theta = 2',
      r'\sum_{k=1}^{\infty} \frac{1}{k^2} = \frac{\pi^2}{6}',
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

  testWidgets('sans and italic Greek keep distinct outlines and system bold preserves mathematical weight', (tester) async {
    const box = ValueKey('math-alphabet');
    Future<Uint8List> render(String tex, {bool systemBold = false}) async {
      await tester.pumpWidget(
        _host(
          MediaQuery(
            data: MediaQueryData(boldText: systemBold),
            child: RepaintBoundary(
              key: box,
              child: SizedBox(
                width: 120,
                height: 120,
                child: Center(
                  child: EduBoardHandwrittenMathView(
                    tex,
                    textStyle: const TextStyle(fontSize: 72, color: Colors.black),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final (_, _, rgba) = await _captureRgba(tester, box);
      expect(_countInkPixels(rgba), greaterThan(100), reason: tex);
      return rgba;
    }

    final upright = await render(r'\mathrm{A}');
    final view = find.byType(EduBoardHandwrittenMathView);
    // A pen glyph is stroked only. An outline has a filled interior too.
    expect(view, isNot(paints..path(style: PaintingStyle.fill)));
    final sans = await render(r'\mathsf{A}');
    expect(view, paints..path(style: PaintingStyle.fill));
    expect(_countDifferentPixels(upright, sans), greaterThan(100));

    final delta = await render(r'\mathrm{\Delta}');
    expect(view, isNot(paints..path(style: PaintingStyle.fill)));
    // Italic Greek now uses baseline-sheared handwritten pen strokes while
    // staying visually distinct from upright Greek.
    final italicDelta = await render(r'\mathit{\Delta}');
    expect(view, isNot(paints..path(style: PaintingStyle.fill)));
    expect(_countDifferentPixels(delta, italicDelta), greaterThan(100));

    final boldDelta = await render(r'\mathbf{\Delta}');
    final boldItalicDelta = await render(r'\mathbfit{\Delta}');
    expect(view, isNot(paints..path(style: PaintingStyle.fill)));
    expect(_countDifferentPixels(delta, boldDelta), greaterThan(100));
    expect(_countDifferentPixels(italicDelta, boldItalicDelta), greaterThan(100));
    expect(_countDifferentPixels(boldDelta, boldItalicDelta), greaterThan(100));

    final uprightPi = await render(r'\mathrm{\pi}');
    final italicPi = await render(r'\pi');
    final boldPi = await render(r'\mathbf{\pi}');
    final boldItalicPi = await render(r'\boldsymbol{\pi}');
    expect(view, isNot(paints..path(style: PaintingStyle.fill)));
    expect(_countDifferentPixels(uprightPi, italicPi), greaterThan(80));
    expect(_countDifferentPixels(boldPi, boldItalicPi), greaterThan(80));

    final accessibility = await render(r'\mathrm{A}', systemBold: true);
    final vector = await render(r'\mathbf{A}', systemBold: true);
    final regularInk = _countInkPixels(upright, alphaThreshold: 128);
    final accessibleInk = _countInkPixels(accessibility, alphaThreshold: 128);
    final vectorInk = _countInkPixels(vector, alphaThreshold: 128);
    expect(accessibleInk, greaterThan(regularInk * 1.1));
    expect(vectorInk, greaterThan(accessibleInk * 1.1));
  });

  // Compare actual contours in unit bounds. Bearings, placement and the
  // renderer's horizontal fit can change even when two paths are identical.
  for (final (first, second) in [
    (r'\epsilon', r'\varepsilon'),
    (r'\phi', r'\varphi'),
    (r'\diameter', r'\emptyset'),
  ]) {
    testWidgets('$first and $second have different glyph shapes', (tester) async {
      Future<List<Offset>> outline(String tex) async {
        await tester.pumpWidget(
          _host(EduBoardHandwrittenMathView(tex, textStyle: const TextStyle(fontSize: 72))),
        );
        late ui.Path path;
        expect(
          find.byType(EduBoardHandwrittenMathView),
          paints..something((method, args) {
            if (method != #drawPath) return false;
            path = args.first as ui.Path;
            return true;
          }),
        );
        final bounds = path.getBounds();
        expect(bounds.isEmpty, isFalse, reason: tex);
        final normalized = path.transform(
          (Matrix4.diagonal3Values(100 / bounds.width, 100 / bounds.height, 1)
                ..translateByDouble(-bounds.left, -bounds.top, 0, 1))
              .storage,
        );
        return [
          for (final contour in normalized.computeMetrics())
            for (var i = 0; i < 12; i++) contour.getTangentForOffset(contour.length * i / 12)!.position,
        ];
      }

      final a = await outline(first);
      final b = await outline(second);
      expect(a, isNotEmpty);
      expect(b, isNotEmpty);
      expect(
        a.length != b.length || a.asMap().entries.any((entry) => (entry.value - b[entry.key]).distance > 5),
        isTrue,
        reason: '$first and $second have matching normalized contours',
      );
    });
  }

  testWidgets('expanded STEM symbols and Greek render as handwritten pen strokes without OpenType fill', (
    tester,
  ) async {
    const expressions = <String>[
      r'\forall x \in A \cap B,\ x < y \le z \Rightarrow A \subseteq B \neq \emptyset',
      r'\nabla \cdot \mathbf{E} = \rho,\ \partial \psi \equiv \mu \div \sigma',
      r'\alpha \beta \gamma \delta \epsilon \varepsilon \theta \lambda \mu \pi \rho \sigma \tau \phi \varphi \psi \omega \Phi \Omega',
      r'a \pm b \mp c \sim d \propto e \Leftrightarrow f \perp g \parallel h \angle A \circ B \because x \therefore y',
    ];

    for (final tex in expressions) {
      const box = ValueKey('stem-stroke-box');
      await tester.pumpWidget(
        _host(
          RepaintBoundary(
            key: box,
            child: EduBoardHandwrittenMathView(
              tex,
              displayMode: true,
              textStyle: const TextStyle(fontSize: 22, color: Colors.black),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = find.byType(EduBoardHandwrittenMathView);
      expect(view, isNot(paints..path(style: PaintingStyle.fill)), reason: tex);
      final (_, _, rgba) = await _captureRgba(tester, box);
      expect(_countInkPixels(rgba), greaterThan(120), reason: tex);
    }
  });

  testWidgets('compiled draw list reuses stable output across repaints and invalidates on style or tex changes', (
    tester,
  ) async {
    const box = ValueKey('compile-cache-box');
    Future<Uint8List> pumpFormula({
      required String tex,
      required Color color,
      required bool chalk,
      double fontSize = 22,
    }) async {
      await tester.pumpWidget(
        _host(
          RepaintBoundary(
            key: box,
            child: SizedBox(
              width: 300,
              height: 80,
              child: Center(
                child: EduBoardHandwrittenMathView(
                  tex,
                  displayMode: true,
                  chalk: chalk,
                  textStyle: TextStyle(fontSize: fontSize, color: color),
                ),
              ),
            ),
          ),
          dark: chalk,
        ),
      );
      await tester.pumpAndSettle();
      final (_, _, rgba) = await _captureRgba(tester, box);
      return rgba;
    }

    final first = await pumpFormula(tex: r'\frac{a \pm b}{c}', color: Colors.black, chalk: false);
    final repeated = await pumpFormula(tex: r'\frac{a \pm b}{c}', color: Colors.black, chalk: false);
    expect(_countDifferentPixels(first, repeated), 0);

    final recolored = await pumpFormula(tex: r'\frac{a \pm b}{c}', color: Colors.blue, chalk: false);
    expect(_countDifferentPixels(first, recolored), greaterThan(100));

    final chalked = await pumpFormula(tex: r'\frac{a \pm b}{c}', color: Colors.blue, chalk: true);
    expect(_countDifferentPixels(recolored, chalked), greaterThan(100));

    final resized = await pumpFormula(tex: r'\frac{a \pm b}{c}', color: Colors.blue, chalk: true, fontSize: 28);
    expect(_countDifferentPixels(chalked, resized), greaterThan(150));

    final changedTex = await pumpFormula(tex: r'\nabla \cdot \mathbf{E}', color: Colors.blue, chalk: true, fontSize: 28);
    expect(_countDifferentPixels(resized, changedTex), greaterThan(150));
  });

  testWidgets('screen readers can navigate formula terms and fraction children', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      const tex = r'x^2 + \frac{a}{b}';
      await tester.pumpWidget(_host(const EduBoardHandwrittenMathView(tex)));
      final node = tester.getSemantics(find.byType(EduBoardHandwrittenMathView));
      final labels = <String>[];
      final inner = <String>[];
      node.visitChildren((child) {
        labels.add(child.label);
        if (child.label == 'a over b') {
          child.visitChildren((operand) {
            inner.add(operand.label);
            return true;
          });
        }
        return true;
      });
      expect(labels, ['x squared', 'plus', 'a over b']);
      expect(inner, ['a', 'b']);

      // A custom title replaces only the root. Child speech follows the new
      // language and verbosity even when neither the TeX nor its layout changes.
      const language = SpeechLanguage.french;
      const verbosity = SpeechVerbosity.verbose;
      await tester.pumpWidget(
        _host(
          const EduBoardHandwrittenMathView(
            tex,
            semanticsLabel: '示例公式',
            speechLanguage: language,
            speechVerbosity: verbosity,
          ),
        ),
      );
      final updated = tester.getSemantics(find.byType(EduBoardHandwrittenMathView));
      expect(updated.label, '示例公式');
      labels.clear();
      updated.visitChildren((child) {
        expect(child.rect.isEmpty, isFalse);
        labels.add(child.label);
        return true;
      });
      expect(labels, [
        for (final source in [r'x^2', '+', r'\frac{a}{b}'])
          toSpeech(parseLatex(source), language: language, verbosity: verbosity),
      ]);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('hidden handwriting exposes neither formula nor parts to screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    const boundary = ValueKey('formula-gate');
    Future<List<String>> spoken(double progress) async {
      await tester.pumpWidget(
        _host(
          Semantics(
            key: boundary,
            container: true,
            explicitChildNodes: true,
            child: EduBoardHandwriteReveal(
              singleLine: true,
              progress: progress,
              child: const EduBoardHandwrittenMathView(r'\frac{x}{2}', semanticsLabel: '示例公式'),
            ),
          ),
        ),
      );
      final labels = <String>[];
      bool collect(SemanticsNode node) {
        if (node.label.isNotEmpty) labels.add(node.label);
        node.visitChildren(collect);
        return true;
      }

      collect(tester.getSemantics(find.byKey(boundary)));
      return labels;
    }

    try {
      expect(await spoken(0), isEmpty);
      expect(await spoken(1), ['示例公式', 'x', '2']);
      expect(await spoken(0), isEmpty);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('speech labels follow formula, language, verbosity and explicit overrides', (tester) async {
    final semantics = tester.ensureSemantics();
    const fraction = r'\frac{x}{2}';
    Future<void> check(
      String tex, {
      SpeechLanguage language = SpeechLanguage.english,
      SpeechVerbosity verbosity = SpeechVerbosity.normal,
      String? label,
    }) async {
      await tester.pumpWidget(
        _host(EduBoardHandwrittenMathView(
          tex,
          speechLanguage: language,
          speechVerbosity: verbosity,
          semanticsLabel: label,
        )),
      );
      final expected = label ?? toSpeech(parseLatex(tex), language: language, verbosity: verbosity);
      expect(tester.getSemantics(find.byType(EduBoardHandwrittenMathView)).label, expected);
    }

    try {
      await check(fraction);
      await check(fraction, language: SpeechLanguage.values.last);
      await check(fraction, verbosity: SpeechVerbosity.values.last);
      await check(fraction, label: '二分之 x');
      await check(fraction);
      await check(r'\sqrt{y}');
    } finally {
      semantics.dispose();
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
