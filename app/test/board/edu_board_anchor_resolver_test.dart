// Compare actual teacher strokes with the unpadded regions used by the lasso.
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_lasso.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _source = EduBoardStep(
  id: 's',
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.derivation,
  title: 'Slope',
  formula: r'\frac{dy}{dx}',
  body: 'Differentiate.',
  lab: EduLabTangent(coefficient: 1, power: 2, at: 1),
);
const _dest = EduBoardStep(
  id: 'd',
  columnIndex: 1,
  order: 1,
  kind: EduStepKind.result,
  title: 'Result',
  formula: '2x',
  body: 'Evaluate.',
);
const _doc = EduBoardDoc(
  id: 'anchors',
  title: 'Slope',
  columns: [
    EduBoardColumn(id: 'a', title: 'A', steps: [_source]),
    EduBoardColumn(id: 'b', title: 'B', steps: [_dest]),
  ],
  steps: [_source, _dest],
);
const _card = Rect.fromLTWH(40, 80, 260, 280);
const _otherCard = Rect.fromLTWH(442, 38, 280, 330);
const _local = {
  EduCueTarget.title: Rect.fromLTWH(23, 11, 168, 23),
  EduCueTarget.formula: Rect.fromLTWH(45, 82, 119, 43),
  EduCueTarget.body: Rect.fromLTWH(26, 130, 198, 42),
  EduCueTarget.lab: Rect.fromLTWH(31, 185, 190, 75),
};
final _anchors = {
  's': _local,
  'd': {for (final e in _local.entries) e.key: e.value.shift(const Offset(23, 16))},
};

EduBoardLayout _layout([Rect card = _card]) => EduBoardLayout(
  columns: const [],
  steps: {
    's': EduPlacedStep(step: _source, visualColumn: 0, rect: card),
    'd': const EduPlacedStep(step: _dest, visualColumn: 1, rect: _otherCard),
  },
  bounds: card.expandToInclude(_otherCard),
);

void main() {
  const formulaCard = Rect.fromLTWH(40, 80, 380, 120);
  const labelAnchors = {
    EduCueTarget.title: Rect.fromLTWH(96, 9, 272, 22),
    EduCueTarget.formula: Rect.fromLTWH(142, 43, 64, 40),
  };
  EduBoardLayout single(EduBoardStep step, Rect rect) => EduBoardLayout(
    columns: const [],
    steps: {step.id: EduPlacedStep(step: step, visualColumn: 0, rect: rect)},
    bounds: rect,
  );

  for (final body in ['', 'Evaluate.']) {
    test('loop around a right aligned equation tag selects its measured formula (body=$body)', () {
      final step = EduBoardStep(
        id: 's',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: 'Slope',
        formula: '2x',
        tag: '(1.1)',
        body: body,
      );
      final layout = single(step, formulaCard);
      const anchors = {'s': labelAnchors};
      final hit = hitTestLassoRegion(
        points: superellipseLoop(const Rect.fromLTWH(368, 131, 40, 28), pad: 0),
        layout: layout,
        stepAnchors: anchors,
      )!;
      expect(hit.target, EduCueTarget.formula);
      expect(resolveCueTargetWorldRect('s', hit.target, layout, anchors), const Rect.fromLTWH(182, 123, 64, 40));
    });
  }

  test('a locked prediction never infers a formula below the measured heading', () {
    const step = EduBoardStep(
      id: 's',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: 'Slope',
      formula: '2x',
      predict: EduPredictChallenge(question: 'Slope?', options: ['2x', 'x']),
    );
    const card = Rect.fromLTWH(0, 0, 380, 300);
    final layout = single(step, card);
    final points = superellipseLoop(const Rect.fromLTWH(150, 43, 80, 24), pad: 0);
    const anchors = {
      's': {EduCueTarget.title: Rect.fromLTWH(96, 9, 272, 22)},
    };
    final hit = hitTestLassoRegion(points: points, layout: layout, stepAnchors: anchors)!;
    expect(hit.target, EduCueTarget.card);
    expect(resolveCueTargetWorldRect('s', hit.target, layout, anchors), card);
    const measured = {'s': labelAnchors};
    final unlocked = <String>{'s'};
    EduLassoRegionHit select(List<Offset> stroke) =>
        hitTestLassoRegion(points: stroke, layout: layout, stepAnchors: measured, unlockedPredictStepIds: unlocked)!;
    expect(select(points).target, EduCueTarget.formula);
    expect(select(points).worldRect, labelAnchors[EduCueTarget.formula]);
    unlocked.clear();
    for (final stroke in [
      points,
      const [Offset(180, 62)],
      const [Offset(150, 82), Offset(210, 82)],
    ]) {
      expect(select(stroke).target, EduCueTarget.card);
      expect(select(stroke).worldRect, card);
    }
    expect(select(const [Offset(180, 20)]).target, EduCueTarget.title);
  });

  testWidgets('a stale unlock cannot select an unmounted prediction answer on viewport re-entry', (tester) async {
    const step = EduBoardStep(
      id: 's',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: 'Slope',
      formula: '2x',
      predict: EduPredictChallenge(question: 'Slope?', options: ['2x', 'x']),
    );
    const doc = EduBoardDoc(
      id: 'prediction',
      title: 'Lesson',
      steps: [step],
      columns: [
        EduBoardColumn(id: 'c', title: 'Slope', steps: [step]),
      ],
    );
    final layout = single(step, const Rect.fromLTWH(40, 80, 380, 300));
    final anchors = <String, Map<EduCueTarget, Rect>>{};
    final unlocked = <String>{};
    final camera = ValueNotifier(const EduBoardCamera());
    addTearDown(camera.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: EduBoardCanvas(
            doc: doc,
            layout: layout,
            camera: camera.value,
            cameraListenable: camera,
            tool: EduBoardTool.pan,
            ink: EduInkController(),
            inkVersion: 0,
            activeStepId: null,
            circledStepIds: const {},
            cardBuilder: (_, s, active) => EduBoardCard(
              step: s,
              active: active,
              readingPhase: ReadAloudPhase.idle,
              onSelect: () {},
              onReadStep: () {},
              onAnchorsMeasured: (rects) => anchors[s.id] = rects,
              onPredictUnlockedChanged: (open) => open ? unlocked.add(s.id) : unlocked.remove(s.id),
            ),
            onCameraChanged: (_) {},
            onUserMoved: () {},
            onInkChanged: () {},
            onInkCommitted: () {},
            onCardMeasured: (_, _) {},
            onLassoHits: (_) {},
            onViewportChanged: (_) {},
            stepAnchors: anchors,
            unlockedPredictStepIds: unlocked,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final skip = find.byKey(const ValueKey('predict-skip'));
    await tester.tap(skip);
    await tester.pumpAndSettle();
    expect(anchors['s']![EduCueTarget.formula], isNotNull);
    camera.value = const EduBoardCamera(x: -2000);
    await tester.pumpAndSettle();
    expect(find.byType(EduBoardCard), findsNothing);
    camera.value = const EduBoardCamera();
    await tester.pumpAndSettle();
    expect(skip, findsOneWidget);
    expect(anchors['s']![EduCueTarget.formula], isNull);
    expect(unlocked, contains('s'));
    final hit = hitTestLassoRegion(
      points: superellipseLoop(const Rect.fromLTWH(190, 123, 80, 24), pad: 0),
      layout: layout,
      stepAnchors: anchors,
      unlockedPredictStepIds: unlocked,
    );
    expect(hit?.target, EduCueTarget.card);
    expect(hit?.worldRect, layout.steps['s']!.rect);
  });

  test('measured local regions win, while empty and non-finite measurements use the same fallback', () {
    final layout = _layout();
    for (final target in _local.keys) {
      Rect resolve(Rect local) =>
          resolveEduCueTargetRect(cardRect: _card, step: _source, target: target, measuredAnchors: {target: local});
      final world = _local[target]!.shift(_card.topLeft);
      expect(resolve(_local[target]!), world);
      expect(resolveCueTargetWorldRect('s', target, layout, _anchors), world);
      expect(hitTestLassoRegion(points: [world.center], layout: layout, stepAnchors: _anchors)?.worldRect, world);
      final fallback = resolveCueTargetWorldRect('s', target, layout, const {});
      for (final invalid in const [
        Rect.zero,
        Rect.fromLTWH(12, 8, 0, 10),
        Rect.fromLTWH(12, 8, 10, 0),
        Rect.fromLTWH(12, 8, -5, 10),
        Rect.fromLTWH(12, 8, 10, -5),
        Rect.fromLTRB(double.nan, 0, 20, 20),
        Rect.fromLTRB(0, 0, double.infinity, 20),
        Rect.fromLTRB(0, double.negativeInfinity, 20, 20),
      ]) {
        expect(resolve(invalid), fallback, reason: '$target $invalid');
      }
    }
    expect(resolveCueTargetWorldRect('s', EduCueTarget.card, layout, _anchors), _card);
    expect(resolveCueTargetWorldRect('absent', EduCueTarget.formula, layout, _anchors), isNull);
  });

  test('sub-region estimates stay strictly inside narrow, short and tall cards', () {
    for (final card in const [
      Rect.fromLTWH(-20, 8, 0.5, 400),
      Rect.fromLTWH(34, -25, 380, 0.5),
      Rect.fromLTWH(80, 40, 12, 16),
      Rect.fromLTWH(34, -25, 380, 1500),
    ]) {
      for (final step in [_source, _dest]) {
        for (final target in _local.keys) {
          final rect = resolveEduCueTargetRect(cardRect: card, step: step, target: target);
          expect(rect.isFinite && !rect.isEmpty, isTrue, reason: '$target $rect');
          expect(card.contains(rect.topLeft) && card.contains(rect.bottomRight), isTrue);
          expect(rect.left, greaterThan(card.left));
          expect(rect.top, greaterThan(card.top));
        }
      }
    }
  });

  test('tall math reserves more room before the body, missing math falls back near the heading', () {
    Rect estimate(String? formula, [EduCueTarget target = EduCueTarget.formula]) => resolveEduCueTargetRect(
      cardRect: _card,
      step: EduBoardStep(id: 's', columnIndex: 0, order: 0, kind: EduStepKind.problem, title: 'Q', formula: formula),
      target: target,
    );
    final regular = estimate('2x');
    expect(regular, const Rect.fromLTWH(56, 122, 228, 38));
    expect(estimate(null), estimate('  '));
    expect(estimate(null).center.dy, lessThan(regular.top));
    for (final math in [r'\frac{a}{b}', r'\dfrac{1}{2}', r'\int x', r'\sum_i', r'\prod_i', r'a\\b', r'\begin{cases}']) {
      final tall = estimate(math);
      expect(tall.top, regular.top);
      expect(tall.height, greaterThan(regular.height), reason: math);
      expect(estimate(math, EduCueTarget.body).top, greaterThan(tall.bottom));
    }
  });

  test('unmeasured loops follow scaled bands and ignore non-finite anchors', () {
    final layout = _layout(const Rect.fromLTWH(40, 80, 260, 112));
    for (final target in _local.keys) {
      final center = resolveCueTargetWorldRect('s', target, layout, const {})!.center;
      final hit = hitTestLassoRegion(
        points: superellipseLoop(Rect.fromCenter(center: center, width: 64, height: 20)),
        layout: layout,
        stepAnchors: const {
          's': {EduCueTarget.body: Rect.fromLTRB(0, 0, double.infinity, 112)},
        },
      );
      expect(hit?.target, target);
    }
  });

  testWidgets('underline and both link ends follow the lasso regions with only explicit highlight padding', (
    tester,
  ) async {
    final layout = _layout();
    for (final target in EduCueTarget.values) {
      final toTarget = EduCueTarget.values[(target.index + 1) % EduCueTarget.values.length];
      final cues = _cues(target, toTarget);
      final invalid = {
        's': {target: Rect.zero},
        'd': {toTarget: const Rect.fromLTRB(20, 50, double.infinity, 100)},
      };
      for (final anchors in [_anchors, invalid, const <String, Map<EduCueTarget, Rect>>{}]) {
        final painter = await _overlay(tester, layout, cues, anchors);
        final canvas = _CueCanvas();
        painter.paint(canvas, const Size(800, 600));
        final source = resolveCueTargetWorldRect('s', target, layout, anchors)!;
        final dest = resolveCueTargetWorldRect('d', toTarget, layout, anchors)!;
        final highlight = switch (target) {
          EduCueTarget.card => source.inflate(5),
          EduCueTarget.formula when anchors == _anchors => Rect.fromLTRB(
            source.left - 10,
            source.top - 3,
            source.right + 10,
            source.bottom + 3,
          ),
          _ => source,
        };
        final end = toTarget == EduCueTarget.card ? dest.inflate(4) : dest;
        final underline = canvas.underlines.first.computeMetrics().first;
        final dash = canvas.links.first.computeMetrics().first;
        final head = canvas.links.last.computeMetrics().first;
        expect(
          underline.getTangentForOffset(0)!.position,
          offsetMoreOrLessEquals(highlight.bottomLeft + const Offset(8, 3)),
        );
        expect(dash.getTangentForOffset(0)!.position, offsetMoreOrLessEquals(highlight.centerRight));
        // The arrow tip is the join between two equal-length wings.
        expect(
          head.getTangentForOffset(head.length / 2)!.position,
          offsetMoreOrLessEquals(end.centerLeft, epsilon: 0.01),
        );
      }
    }
  });

  testWidgets('same step count repaints a moved or resized card, but skips equal geometry', (tester) async {
    final cues = _cues(EduCueTarget.formula, EduCueTarget.lab);
    Future<CustomPainter> paint(Rect card) => _overlay(tester, _layout(card), cues, _anchors);
    final original = await paint(_card);
    expect((await paint(_card)).shouldRepaint(original), isFalse);
    expect((await _overlay(tester, _layout(), cues, const {})).shouldRepaint(original), isTrue);
    expect((await paint(_card.shift(const Offset(23, 12)))).shouldRepaint(original), isTrue);
    expect((await paint(Rect.fromLTWH(_card.left, _card.top, _card.width, 330))).shouldRepaint(original), isTrue);
  });
}

List<EduTeacherCueState> _cues(EduCueTarget target, EduCueTarget toTarget) => [
  for (final cue in [
    EduBoardCue(id: 'u', kind: EduCueKind.underline, stepId: 's', target: target),
    EduBoardCue(
      id: 'l',
      kind: EduCueKind.link,
      stepId: 's',
      target: target,
      toStepId: 'd',
      toTarget: toTarget,
      color: 'blue',
    ),
  ])
    EduTeacherCueState(cue: cue, resolvedStepId: 's', opacity: 1, progress: 1),
];

class _CueCanvas extends TestRecordingCanvas {
  final underlines = <Path>[];
  final links = <Path>[];

  @override
  void drawPath(Path path, Paint paint) {
    (paint.color.r > paint.color.b ? underlines : links).add(path);
  }
}

Future<CustomPainter> _overlay(
  WidgetTester tester,
  EduBoardLayout layout,
  List<EduTeacherCueState> cues,
  Map<String, Map<EduCueTarget, Rect>> anchors,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: EduBoardCanvas(
        doc: _doc,
        layout: layout,
        camera: const EduBoardCamera(),
        tool: EduBoardTool.pan,
        ink: EduInkController(),
        inkVersion: 0,
        activeStepId: null,
        circledStepIds: const {},
        cardBuilder: (_, _, _) => const SizedBox(height: 280),
        teacherCues: cues,
        stepAnchors: anchors,
        onCameraChanged: (_) {},
        onUserMoved: () {},
        onInkChanged: () {},
        onInkCommitted: () {},
        onCardMeasured: (_, _) {},
        onLassoHits: (_) {},
        onViewportChanged: (_) {},
      ),
    ),
  );
  // The cue overlay is the top layer of the canvas stack.
  final paints = find.descendant(of: find.byType(EduBoardCanvas), matching: find.byType(CustomPaint));
  return tester.widget<CustomPaint>(paints.last).painter!;
}
