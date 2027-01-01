import 'dart:convert';

import 'package:dsh_app/board/edu_board_beats.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EdgeWordBoundary _b(int offsetMs, int durationMs, String text) =>
    EdgeWordBoundary(offsetMs: offsetMs, durationMs: durationMs, text: text);

EduBoardStep _makeStep({
  String id = 's1',
  String title = '求切线斜率',
  String? formula = r"f'(1) = 2",
  String body = '把 x=1 代入导函数即可得到斜率。',
  String? why = '切点处的导数就是斜率',
  String? say = '我们先复习一下几何意义，然后写出导数公式 f撇1 等于 2，接着把 x 等于 1 代入导函数，因为切点处的导数就是斜率。',
  Map<String, String> blockPhrases = const {},
}) => EduBoardStep(
  id: id,
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.derivation,
  title: title,
  formula: formula,
  body: body,
  why: why,
  say: say,
  blockPhrases: blockPhrases,
);

List<EdgeWordBoundary> _sampleBoundaries() => [
  _b(0, 600, '我们'),
  _b(600, 900, '先复习'),
  _b(1500, 1200, '一下'),
  _b(2700, 1100, '几何意义'),
  _b(3800, 700, '写出'),
  _b(4500, 600, 'f撇1'),
  _b(5100, 400, '等于'),
  _b(5500, 500, '2'),
  _b(6000, 500, '接着'),
  _b(6500, 300, '把'),
  _b(6800, 200, 'x'),
  _b(7000, 200, '等于'),
  _b(7200, 200, '1'),
  _b(7400, 400, '代入'),
  _b(7800, 600, '导函数'),
  _b(8400, 400, '因为'),
  _b(8800, 400, '切点处'),
  _b(9200, 300, '的导数'),
  _b(9500, 500, '就是斜率'),
];

void main() {
  group('EduBoardStep blockPhrases model, encoding, and patch round-trip', () {
    test('parses blockPhrases map, snake_case block_phrases, and beats list with aliases', () {
      final doc = parseEduBoard(
        jsonEncode({
          'id': 'beat-board',
          'title': '节拍锚点测试',
          'steps': [
            {
              'id': 's1',
              'title': '求导',
              'formula': "f'(x)=2x",
              'body': '幂函数求导',
              'why': '指数降一',
              'blockPhrases': {'formula': '求导得到', 'why': '指数降一'},
            },
            {
              'id': 's2',
              'title': '代入',
              'formula': "f'(1)=2",
              'body': '把 x=1 代入',
              'block_phrases': {'latex': 'f撇1等于2', 'prose': '代入'},
            },
            {
              'id': 's3',
              'title': '结论',
              'formula': 'y=2x-1',
              'body': '点斜式方程',
              'why': '切线过切点',
              'beats': [
                {'slot': 'heading', 'phrase': '最后看结论'},
                {'block': 'equation', 'atPhrase': 'y等于2x减1'},
                {'target': 'reason', 'word': '切线过切点'},
              ],
            },
          ],
        }),
      )!;

      expect(doc.steps[0].blockPhrases, {'formula': '求导得到', 'why': '指数降一'});
      expect(doc.steps[1].blockPhrases, {'formula': 'f撇1等于2', 'body': '代入'});
      expect(doc.steps[2].blockPhrases, {
        'title': '最后看结论',
        'formula': 'y等于2x减1',
        'why': '切线过切点',
      });

      // Encode and re-parse preserves all blockPhrases verbatim.
      final encoded = encodeEduBoard(doc);
      final reparsed = parseEduBoard(encoded)!;
      for (var i = 0; i < doc.steps.length; i++) {
        expect(reparsed.steps[i].blockPhrases, doc.steps[i].blockPhrases);
        expect(sameEduBoardStepContent(doc.steps[i], reparsed.steps[i]), isTrue);
      }

      // Changing only blockPhrases changes step content equality.
      final altered = EduBoardStep(
        id: doc.steps[0].id,
        columnIndex: 0,
        order: 0,
        kind: doc.steps[0].kind,
        title: doc.steps[0].title,
        formula: doc.steps[0].formula,
        body: doc.steps[0].body,
        why: doc.steps[0].why,
        blockPhrases: const {'formula': '不同短语'},
      );
      expect(sameEduBoardStepContent(doc.steps[0], altered), isFalse);
    });

    test('omits blockPhrases from encoded JSON when empty for 100% backwards compatibility', () {
      final doc = parseEduBoard(
        '{"id":"legacy","title":"Legacy","steps":[{"id":"s1","title":"T","body":"B"}]}',
      )!;
      expect(doc.steps.single.blockPhrases, isEmpty);
      expect(encodeEduBoard(doc), isNot(contains('blockPhrases')));
    });

    test('applyEduBoardPatches preserves, updates, replaces, and clears blockPhrases', () {
      final base = parseEduBoard(
        jsonEncode({
          'id': 'p1',
          'title': 'Patch',
          'steps': [
            {
              'id': 's1',
              'title': '步骤一',
              'formula': 'x^2',
              'body': '平方',
              'blockPhrases': {'formula': 'x的平方'},
            },
          ],
        }),
      )!;

      final ops = EduBoardPatchOp.parseList([
        {
          'op': 'append_step',
          'step': {
            'id': 's2',
            'title': '步骤二',
            'formula': '2x',
            'body': '导数',
            'beats': {'formula': '得到2x', 'body': '导数'},
          },
        },
        {
          'op': 'update_step',
          'stepId': 's1',
          'patch': {
            'blockPhrases': {'formula': '更新公式锚点'},
          },
        },
        {
          'op': 'branch_from',
          'fromStepId': 's1',
          'branchTitle': '延伸',
          'steps': [
            {
              'id': 'b1',
              'title': '分支步',
              'body': '细节',
              'beats': [
                {'slot': 'body', 'phrase': '讲一下细节'},
              ],
            },
          ],
        },
      ]);

      final patched = applyEduBoardPatches(base, ops).doc;
      expect(patched.steps[0].blockPhrases, {'formula': '更新公式锚点'});
      expect(patched.steps[1].blockPhrases, {'formula': '得到2x', 'body': '导数'});
      expect(patched.steps[2].blockPhrases, {'body': '讲一下细节'});

      // Explicit empty blockPhrases in update_step clears existing anchors.
      final cleared = applyEduBoardPatches(
        patched,
        EduBoardPatchOp.parseList([
          {
            'op': 'update_step',
            'stepId': 's1',
            'patch': {'blockPhrases': <String, String>{}},
          },
        ]),
      ).doc;
      expect(cleared.steps[0].blockPhrases, isEmpty);
      expect(cleared.steps[1].blockPhrases, {'formula': '得到2x', 'body': '导数'});
    });
  });

  group('resolveStepBeatTimeline & resolveBeatRevealProgress', () {
    test('anchors explicit blockPhrases (including LaTeX math) into monotonic windows', () {
      final step = _makeStep(
        blockPhrases: const {
          'formula': r"f'(1) = 2",
          'body': '代入导函数',
          'why': '切点处的导数',
        },
      );
      final timeline = resolveStepBeatTimeline(
        step,
        boundaries: _sampleBoundaries(),
        totalAudioMs: 10000,
      );

      expect(timeline.hasMatchedBeats, isTrue);
      expect(timeline.totalAudioMs, 10000);
      expect(timeline.orderedSlots, [
        EduBoardBeatSlot.title,
        EduBoardBeatSlot.formula,
        EduBoardBeatSlot.body,
        EduBoardBeatSlot.why,
      ]);

      final titleW = timeline.windows[EduBoardBeatSlot.title]!;
      final formulaW = timeline.windows[EduBoardBeatSlot.formula]!;
      final bodyW = timeline.windows[EduBoardBeatSlot.body]!;
      final whyW = timeline.windows[EduBoardBeatSlot.why]!;

      expect(titleW.startRatio, closeTo(0.0, 1e-6));
      expect(titleW.endRatio, closeTo(0.45, 1e-6));
      expect(formulaW.startRatio, closeTo(0.45, 1e-6));
      expect(formulaW.endRatio, closeTo(0.74, 1e-6));
      expect(formulaW.matchedPhrase, isTrue);
      expect(formulaW.anchorMs, 4500);

      expect(bodyW.startRatio, closeTo(0.74, 1e-6));
      expect(bodyW.endRatio, closeTo(0.88, 1e-6));
      expect(bodyW.matchedPhrase, isTrue);
      expect(bodyW.anchorMs, 7400);

      expect(whyW.startRatio, closeTo(0.88, 1e-6));
      expect(whyW.endRatio, closeTo(1.0, 1e-6));
      expect(whyW.matchedPhrase, isTrue);
      expect(whyW.anchorMs, 8800);

      // Before narrator reaches formula (p=0.30 < 0.45), formula progress is 0.0.
      expect(timeline.progressFor(EduBoardBeatSlot.title, 0.30), closeTo(0.30 / 0.45, 1e-6));
      expect(timeline.progressFor(EduBoardBeatSlot.formula, 0.30), 0.0);
      expect(timeline.progressFor(EduBoardBeatSlot.body, 0.30), 0.0);
      expect(timeline.progressFor(EduBoardBeatSlot.why, 0.30), 0.0);

      // Piecewise-monotonic warp holds scalar progress below formula start until p=0.45.
      final defaultFormulaStart = timeline.defaultWindows[EduBoardBeatSlot.formula]!.startRatio;
      final defaultFormulaEnd = timeline.defaultWindows[EduBoardBeatSlot.formula]!.endRatio;
      expect(resolveBeatRevealProgress(0.30, timeline), lessThan(defaultFormulaStart));
      expect(resolveBeatRevealProgress(0.45, timeline), closeTo(defaultFormulaStart, 1e-6));
      expect(resolveBeatRevealProgress(0.74, timeline), closeTo(defaultFormulaEnd, 1e-6));

      // Verify strict monotonicity across [0, 1].
      var prev = -1.0;
      for (var i = 0; i <= 100; i++) {
        final p = i / 100.0;
        final mapped = resolveBeatRevealProgress(p, timeline);
        expect(mapped, greaterThanOrEqualTo(prev));
        expect(mapped, inInclusiveRange(0.0, 1.0));
        prev = mapped;
      }
      expect(resolveBeatRevealProgress(0.0, timeline), 0.0);
      expect(resolveBeatRevealProgress(1.0, timeline), 1.0);
    });

    test('heuristic fallback anchors formula, body, and why when blockPhrases is empty', () {
      final step = _makeStep(blockPhrases: const {});
      final timeline = resolveStepBeatTimeline(
        step,
        boundaries: _sampleBoundaries(),
        totalAudioMs: 10000,
      );

      expect(timeline.hasMatchedBeats, isTrue);
      final formulaW = timeline.windows[EduBoardBeatSlot.formula]!;
      final bodyW = timeline.windows[EduBoardBeatSlot.body]!;
      final whyW = timeline.windows[EduBoardBeatSlot.why]!;

      expect(formulaW.matchedPhrase, isTrue);
      expect(formulaW.startRatio, closeTo(0.45, 1e-6));
      expect(bodyW.matchedPhrase, isTrue);
      expect(bodyW.startRatio, greaterThanOrEqualTo(0.65));
      expect(whyW.matchedPhrase, isTrue);
      expect(whyW.startRatio, closeTo(0.88, 1e-6));
      expect(formulaW.endRatio, closeTo(bodyW.startRatio, 1e-6));
      expect(bodyW.endRatio, closeTo(whyW.startRatio, 1e-6));
    });

    test('heuristic matches LaTeX fractions and spoken math keywords accurately', () {
      final step = _makeStep(
        title: '导数定义',
        formula: r'\frac{dy}{dx} = 2x',
        body: '求导法则给出切线斜率表达式。',
        why: null,
        say: '我们首先回顾导数定义，然后写出 dy除以dx 等于 2x，这就是求导法则给出的斜率表达式。',
      );
      final boundaries = [
        _b(0, 1000, '我们'),
        _b(1000, 1500, '首先回顾'),
        _b(2500, 1500, '导数定义'),
        _b(4000, 1000, '写出'),
        _b(5000, 1000, 'dy除以dx'),
        _b(6000, 500, '等于'),
        _b(6500, 500, '2x'),
        _b(7000, 1000, '这就是'),
        _b(8000, 1000, '求导法则'),
        _b(9000, 1000, '给出的斜率'),
      ];
      final timeline = resolveStepBeatTimeline(step, boundaries: boundaries, totalAudioMs: 10000);
      expect(timeline.hasMatchedBeats, isTrue);
      expect(timeline.windows[EduBoardBeatSlot.formula]!.startRatio, closeTo(0.50, 1e-6));
      expect(timeline.windows[EduBoardBeatSlot.body]!.startRatio, closeTo(0.80, 1e-6));
    });

    test('respects explicit non-canonical spoken order (why before body) without overlap', () {
      final step = _makeStep(
        blockPhrases: const {
          'formula': 'f撇1',
          'why': '切点处的导数',
          'body': '代入导函数',
        },
      );
      final boundaries = [
        _b(0, 2000, '先看题目'),
        _b(2000, 1500, 'f撇1等于2'),
        _b(4000, 2000, '记住切点处的导数就是斜率'),
        _b(7000, 2000, '最后把1代入导函数'),
      ];
      final timeline = resolveStepBeatTimeline(step, boundaries: boundaries, totalAudioMs: 10000);

      expect(timeline.orderedSlots, [
        EduBoardBeatSlot.title,
        EduBoardBeatSlot.formula,
        EduBoardBeatSlot.why,
        EduBoardBeatSlot.body,
      ]);
      final formulaW = timeline.windows[EduBoardBeatSlot.formula]!;
      final whyW = timeline.windows[EduBoardBeatSlot.why]!;
      final bodyW = timeline.windows[EduBoardBeatSlot.body]!;
      expect(formulaW.startRatio, closeTo(0.20, 1e-6));
      expect(whyW.startRatio, greaterThan(formulaW.startRatio));
      expect(bodyW.startRatio, greaterThan(whyW.startRatio));
      expect(formulaW.endRatio, closeTo(whyW.startRatio, 1e-6));
      expect(whyW.endRatio, closeTo(bodyW.startRatio, 1e-6));
      expect(bodyW.endRatio, closeTo(1.0, 1e-6));
    });

    test('returns exact identity when boundaries are empty or nothing matches (offline fallback)', () {
      final step = _makeStep();

      final offline = resolveStepBeatTimeline(step, boundaries: const [], totalAudioMs: 8000);
      expect(offline.hasMatchedBeats, isFalse);
      for (final p in [0.0, 0.12, 0.37, 0.64, 0.91, 1.0]) {
        expect(resolveBeatRevealProgress(p, offline), p);
        expect(resolveBeatRevealProgress(p, null), p);
      }

      final unmatched = resolveStepBeatTimeline(
        step,
        boundaries: [_b(0, 1500, '欢迎'), _b(1500, 2000, '来到课堂'), _b(3500, 1500, '今天加油')],
        totalAudioMs: 5000,
      );
      expect(unmatched.hasMatchedBeats, isFalse);
      for (final p in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        expect(resolveBeatRevealProgress(p, unmatched), p);
      }
    });

    test('late anchors remain lower bounds, even in the last millisecond or before a collision', () {
      final step = _makeStep(
        blockPhrases: const {'formula': '关键公式', 'why': '推导原因', 'body': '结尾答案'},
      );
      final timeline = resolveStepBeatTimeline(
        step,
        boundaries: [
          _b(0, 100, '开头'),
          _b(9800, 100, '关键公式'),
          _b(9950, 20, '推导原因'),
          _b(9999, 1, '结尾答案'),
        ],
        totalAudioMs: 10000,
        followCardOrder: true,
      );
      expect(timeline.orderedSlots, [
        EduBoardBeatSlot.title,
        EduBoardBeatSlot.formula,
        EduBoardBeatSlot.why,
        EduBoardBeatSlot.body,
      ]);
      for (final slot in timeline.orderedSlots.skip(1)) {
        final window = timeline.windows[slot]!;
        final start = window.anchorMs! / 10000;
        expect(window.startRatio, start);
        expect(window.progressAt(start - 0.0001), 0.0);
        expect(window.progressAt(start), 0.0);
        expect(window.progressAt(1.0), 1.0);
      }
      expect(timeline.progressFor(EduBoardBeatSlot.formula, 0.97), 0.0);
      expect(timeline.progressFor(EduBoardBeatSlot.formula, 0.99), closeTo(2 / 3, 1e-6));
    });

    test('card order delays an out-of-order beat instead of exposing a future formula', () {
      final timeline = resolveStepBeatTimeline(
        _makeStep(blockPhrases: const {'formula': '后讲公式', 'why': '先讲原因', 'body': '先讲正文'}),
        boundaries: [_b(100, 100, '先讲正文'), _b(200, 100, '先讲原因'), _b(9800, 200, '后讲公式')],
        followCardOrder: true,
      );
      for (final slot in timeline.orderedSlots.skip(1)) {
        final window = timeline.windows[slot]!;
        expect(window.startRatio, greaterThanOrEqualTo(window.anchorMs! / 10000));
        expect(window.progressAt(0.97), 0.0);
      }
    });

    test('handles leadMs, delayed title beat, and colliding anchors gracefully', () {
      final step = _makeStep(
        blockPhrases: const {
          'title': '开始看题',
          'formula': '关键公式',
          'body': '关键公式',
          'why': '结尾总结',
        },
      );
      final boundaries = [
        _b(0, 1000, '大家好'),
        _b(1500, 1000, '开始看题'),
        _b(9500, 300, '关键公式'),
        _b(9800, 200, '结尾总结'),
      ];
      final timeline = resolveStepBeatTimeline(
        step,
        boundaries: boundaries,
        totalAudioMs: 10000,
        leadMs: -100,
      );
      expect(timeline.hasMatchedBeats, isTrue);
      // Delayed title beat stays in (0, 0.001] before title start so visibility never drops to 0.
      final titleStart = timeline.windows[EduBoardBeatSlot.title]!.startRatio;
      expect(titleStart, closeTo(0.14, 1e-6));
      final preTitle = resolveBeatRevealProgress(0.07, timeline);
      expect(preTitle, greaterThan(0.0));
      expect(preTitle, lessThanOrEqualTo(0.001));

      // All windows remain strictly positive width and partition [titleStart, 1.0].
      var prevEnd = titleStart;
      for (final slot in timeline.orderedSlots) {
        final w = timeline.windows[slot]!;
        expect(w.startRatio, closeTo(prevEnd, 1e-6));
        expect(w.endRatio, greaterThan(w.startRatio));
        prevEnd = w.endRatio;
      }
      expect(prevEnd, closeTo(1.0, 1e-6));
    });
  });

  group('EduBoardCard beat-anchored reveal integration', () {
    Widget hostCard({
      required EduBoardStep step,
      double writeProgress = 1.0,
      ValueNotifier<double>? writeProgressListenable,
      EduBoardBeatTimeline? beatTimeline,
      bool lecturePaused = false,
      bool active = true,
    }) => MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 480,
            child: EduBoardCard(
              step: step,
              active: active,
              lecturePaused: lecturePaused,
              readingPhase: ReadAloudPhase.idle,
              surface: EduBoardSurface.whiteboard,
              writeProgress: writeProgress,
              writeProgressListenable: writeProgressListenable,
              writingActive: writeProgress < 0.999,
              beatTimeline: beatTimeline,
              onSelect: () {},
              onReadStep: () {},
            ),
          ),
        ),
      ),
    );

    testWidgets('holds formula unrevealed until narrator reaches formula beat, then sweeps smoothly', (tester) async {
      // Use \frac so formula renders through EduBoardHandwriteReveal(singleLine: true) for direct inspection.
      final step = _makeStep(
        id: 's-beat-card',
        formula: r'\frac{dy}{dx} = 2x',
        body: '第一行把导数表达式写完整。\n\n第二行再把切点坐标代入得到斜率。',
        why: '切点处的导数就是斜率',
        blockPhrases: const {
          'formula': 'dy除以dx',
          'body': '导数表达式',
          'why': '切点处的导数',
        },
      );
      final boundaries = [
        _b(0, 4500, '先引入几何直觉'),
        _b(4500, 500, '写出'),
        _b(5000, 1200, 'dy除以dx'),
        _b(6200, 800, '等于2x'),
        _b(7000, 1500, '导数表达式写完整'),
        _b(8500, 1500, '切点处的导数就是斜率'),
      ];
      final timeline = resolveStepBeatTimeline(step, boundaries: boundaries, totalAudioMs: 10000);
      final progressNotifier = ValueNotifier<double>(0.30);
      addTearDown(progressNotifier.dispose);

      await tester.pumpWidget(
        hostCard(
          step: step,
          writeProgressListenable: progressNotifier,
          beatTimeline: timeline,
        ),
      );
      await tester.pumpAndSettle();

      List<EduBoardHandwriteReveal> reveals() =>
          tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();

      // The formula reason sits under the formula, before the prose in the widget tree.
      // At p=0.30 (before formula beat at 0.50): title is writing (0.60), formula/body/why stay 0.0!
      var current = reveals();
      expect(current, hasLength(4));
      expect(current[0].progress, closeTo(0.60, 1e-4));
      expect(current[1].singleLine, isTrue);
      expect(current[1].progress, 0.0);
      expect(current[2].progress, 0.0);
      expect(current[3].progress, 0.0);

      // Advance live notifier to p=0.60 (midpoint of formula window [0.50, 0.70]).
      progressNotifier.value = 0.60;
      await tester.pump();
      current = reveals();
      expect(current[0].progress, 1.0);
      expect(current[1].progress, closeTo(0.50, 1e-4));
      expect(current[2].progress, 0.0);
      expect(current[3].progress, 0.0);

      // Advance to p=0.775 (midpoint of body window [0.70, 0.85]): true-line clipping stays active on body.
      progressNotifier.value = 0.775;
      await tester.pump();
      await tester.pump();
      current = reveals();
      expect(current[0].progress, 1.0);
      expect(current[1].progress, 1.0);
      expect(current[2].progress, 0.0);
      expect(current[3].progress, closeTo(0.50, 1e-4));

      final bodyClippers = tester
          .widgetList<ClipPath>(find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath)))
          .map((c) => c.clipper)
          .whereType<EduBoardHandwritingClipper>()
          .toList();
      expect(bodyClippers, isNotEmpty);
      expect(bodyClippers.first.resolvedBands.length, greaterThanOrEqualTo(2));

      // Advance to p=0.925 (midpoint of why window [0.85, 1.00]).
      progressNotifier.value = 0.925;
      await tester.pump();
      current = reveals();
      expect(current[0].progress, 1.0);
      expect(current[1].progress, 1.0);
      expect(current[2].progress, closeTo(0.50, 1e-4));
      expect(current[3].progress, 1.0);
    });

    testWidgets('preserves #87 paused-step placeholder when writeProgress is 0 even with beatTimeline', (tester) async {
      final step = _makeStep(
        formula: 'x=2',
        blockPhrases: const {'formula': 'f撇1'},
      );
      final timeline = resolveStepBeatTimeline(
        step,
        boundaries: _sampleBoundaries(),
        totalAudioMs: 10000,
      );

      await tester.pumpWidget(
        hostCard(
          step: step,
          writeProgress: 0.0,
          lecturePaused: true,
          beatTimeline: timeline,
        ),
      );
      await tester.pump();

      expect(find.text('第 1 步已暂停'), findsOneWidget);
      final visibility = tester.widget<Visibility>(find.byType(Visibility).first);
      expect(visibility.visible, isFalse);
      // Stroke-capable formulas stay mounted to measure geometry, with no
      // ink drawn under the hidden card while paused.
      final strokes = tester.widgetList<EduStrokeFormulaView>(find.byType(EduStrokeFormulaView, skipOffstage: false));
      expect(strokes.single.progress, 0.0);
    });

    testWidgets('falls back identically to default slicing when beatTimeline is null or unmatched', (tester) async {
      final step = _makeStep(
        formula: r'\frac{1}{2}',
        body: '',
        why: null,
      );
      final unmatched = resolveStepBeatTimeline(step, boundaries: const [], totalAudioMs: 5000);
      expect(unmatched.hasMatchedBeats, isFalse);

      await tester.pumpWidget(hostCard(step: step, writeProgress: 0.65, beatTimeline: null));
      await tester.pump();
      final baseline = tester
          .widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal))
          .map((w) => w.progress)
          .toList();

      await tester.pumpWidget(hostCard(step: step, writeProgress: 0.65, beatTimeline: unmatched));
      await tester.pump();
      final withUnmatched = tester
          .widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal))
          .map((w) => w.progress)
          .toList();

      expect(withUnmatched, baseline);
    });
  });
}
