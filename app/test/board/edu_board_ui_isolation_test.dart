import 'dart:convert';

import 'package:dsh_app/board/edu_board_beats.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_dialect_genui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_model.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapCard(Widget child) => MaterialApp(
  theme: buildLightTheme(),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(width: 420, child: child),
    ),
  ),
);

String _liveStepperUi({int initial = 2, String label = '系数 k'}) => jsonEncode({
  'v': 2,
  'type': 'stack',
  'title': '互动调节',
  'data': {'k': initial},
  'children': [
    {'type': 'metric', 'label': '当前系数', 'value': {'=': 'k'}},
    {'type': 'stepper', 'label': label, 'bind': 'k', 'min': 0, 'max': 10, 'step': 1},
  ],
});

String _liveQuizUi({String question = '哪一项正确？'}) => jsonEncode({
  'v': 2,
  'type': 'quiz',
  'question': question,
  'options': ['选项A', '选项B'],
  'answer': 0,
});

void main() {
  setUp(resetDshUiLiveMemory);
  tearDown(resetDshUiLiveMemory);

  group('dsh-ui live state isolation on EduBoardCard', () {
    test('eduBoardUiMemoryKey isolates boardId, stepId, and uiJson content deterministically', () {
      final ui1 = _liveStepperUi(initial: 2);
      final ui2 = _liveStepperUi(initial: 7);

      final a1 = eduBoardUiMemoryKey(boardId: 'board_a', stepId: 's1', uiJson: ui1);
      final a1Again = eduBoardUiMemoryKey(boardId: 'board_a', stepId: 's1', uiJson: ui1);
      final b1 = eduBoardUiMemoryKey(boardId: 'board_b', stepId: 's1', uiJson: ui1);
      final a2 = eduBoardUiMemoryKey(boardId: 'board_a', stepId: 's2', uiJson: ui1);
      final a1Patched = eduBoardUiMemoryKey(boardId: 'board_a', stepId: 's1', uiJson: ui2);

      expect(a1, a1Again);
      expect(a1, isNot(b1));
      expect(a1, isNot(a2));
      expect(a1, isNot(a1Patched));
    });

    testWidgets('two boards sharing step id s1 do not leak live input drafts across boards', (tester) async {
      final ui = _liveStepperUi(initial: 2);
      final stepA = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '白板 A',
        body: '调节参数测试隔离',
        uiJson: ui,
      );
      final stepB = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '白板 B',
        body: '另一张白板的同名步骤',
        uiJson: ui,
      );

      Widget buildCard(String boardId, EduBoardStep step) => _wrapCard(
        EduBoardCard(
          step: step,
          boardId: boardId,
          active: true,
          readingPhase: ReadAloudPhase.idle,
          onSelect: () {},
          onReadStep: () {},
        ),
      );

      await tester.pumpWidget(buildCard('board_a', stepA));
      await tester.pumpAndSettle();
      expect(find.text('2'), findsAtLeastNWidgets(1));

      // Increment stepper twice on board A (2 -> 3 -> 4).
      final stepUp = find.byKey(const ValueKey('stepper-up:view.children[1]'));
      expect(stepUp, findsOneWidget);
      await tester.tap(stepUp);
      await tester.pump();
      await tester.tap(stepUp);
      await tester.pumpAndSettle();
      expect(find.text('4'), findsAtLeastNWidgets(1));

      // Switching to board B (same step.id == 's1' and same uiJson) must start clean at initial=2.
      await tester.pumpWidget(buildCard('board_b', stepB));
      await tester.pumpAndSettle();
      expect(find.text('2'), findsAtLeastNWidgets(1));
      expect(find.text('4'), findsNothing);

      // Returning to board A preserves board A's remembered edit (4).
      await tester.pumpWidget(buildCard('board_a', stepA));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsAtLeastNWidgets(1));

      // Patching board A's s1 with a new uiJson resets stale state instead of carrying old drafts.
      final patchedStepA = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '白板 A（已更新）',
        body: '补丁替换后的新组件',
        uiJson: _liveStepperUi(initial: 6),
      );
      await tester.pumpWidget(buildCard('board_a', patchedStepA));
      await tester.pumpAndSettle();
      expect(find.text('6'), findsAtLeastNWidgets(1));
      expect(find.text('4'), findsNothing);
    });

    testWidgets('two boards sharing step id s1 do not leak live quiz picks across boards', (tester) async {
      final ui = _liveQuizUi();
      EduBoardStep makeStep(String title) => EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.check,
        title: title,
        body: '独立测验',
        uiJson: ui,
      );

      Widget buildCard(String boardId, EduBoardStep step) => _wrapCard(
        EduBoardCard(
          step: step,
          boardId: boardId,
          active: true,
          readingPhase: ReadAloudPhase.idle,
          onSelect: () {},
          onReadStep: () {},
        ),
      );

      await tester.pumpWidget(buildCard('board_quiz_a', makeStep('测验 A')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('选项A'));
      await tester.pumpAndSettle();

      // Capture state on board A via quiz widget check button availability / selection,
      // then switch to board B and verify board B has an untouched quiz state.
      final boardAState = tester.state<State>(find.byType(DshUiLiveHost));
      expect(boardAState, isNotNull);

      await tester.pumpWidget(buildCard('board_quiz_b', makeStep('测验 B')));
      await tester.pumpAndSettle();

      final boardBState = tester.state<State>(find.byType(DshUiLiveHost));
      expect(identical(boardAState, boardBState), isFalse);
      // Board B's quiz starts unchecked and unpicked.
      final quizStateB = DshUiQuizState.maybeOf(tester.element(find.text('选项A')));
      expect(quizStateB, isNotNull);
      expect(quizStateB!.picks, isEmpty);
    });
  });

  group('EduPredictChallenge explain alias', () {
    test('tryParse preserves explain key documented in skill prompt', () {
      final spec = EduPredictChallenge.tryParse({
        'question': '导数在极值点处满足什么条件？',
        'options': ['导数为 0', '导数一定大于 0', '函数值为 0'],
        'correctIndex': 0,
        'explain': '费马引理指出可导极值点必为驻点。',
      });

      expect(spec, isNotNull);
      expect(spec!.correctIndex, 0);
      expect(spec.revealExplanation, '费马引理指出可导极值点必为驻点。');
    });

    test('tryParse keeps higher-precedence keys over explain', () {
      final spec = EduPredictChallenge.tryParse({
        'question': 'Q',
        'options': ['A', 'B'],
        'explanation': '优先解析',
        'explain': '回退解析',
      });
      expect(spec!.revealExplanation, '优先解析');
    });
  });

  group('ui / uiJson parsing parity and honesty', () {
    test('parseEduBoard accepts both ui Map and uiJson String just like patch parser', () {
      final uiString = jsonEncode({'type': 'callout', 'text': '注意定义域'});
      final board = parseEduBoard(
        jsonEncode({
          'title': 'UI 统一解析测试',
          'steps': [
            {'id': 's1', 'title': '步骤1', 'body': '正文', 'uiJson': uiString},
            {
              'id': 's2',
              'title': '步骤2',
              'body': '正文',
              'ui': {'type': 'callout', 'text': '对象写法'},
            },
          ],
        }),
      );

      expect(board, isNotNull);
      expect(board!.steps, hasLength(2));
      expect(board.steps[0].uiJson, isNotNull);
      expect(board.steps[1].uiJson, isNotNull);
      expect(board.labCount, 2);
    });

    test('invalid ui payloads are dropped and do not inflate labCount or beat slots', () {
      final board = parseEduBoard(
        jsonEncode({
          'title': '非法 UI 过滤',
          'steps': [
            {'id': 's1', 'title': '空对象', 'body': '有正文', 'ui': <String, Object?>{}},
            {'id': 's2', 'title': '无类型', 'body': '有正文', 'ui': {'foo': 123}},
            {'id': 's3', 'title': '未知组件', 'body': '有正文', 'ui': {'type': 'nonexistent_widget'}},
            {'id': 's4', 'title': '空容器', 'body': '有正文', 'ui': {'type': 'stack', 'children': <Object?>[]}},
            {'id': 's5', 'title': '坏字符串', 'body': '有正文', 'uiJson': '{not-json'},
            {'id': 's6', 'title': '纯非法UI步', 'ui': {'type': 'bogus'}},
          ],
        }),
      );

      expect(board, isNotNull);
      // s6 had no body/formula/lab and invalid ui -> dropped cleanly.
      expect(board!.steps.map((s) => s.id), ['s1', 's2', 's3', 's4', 's5']);
      for (final step in board.steps) {
        expect(step.uiJson, isNull);
      }
      expect(board.labCount, 0);

      // Patch parser enforces the exact same contract.
      final patch = EduBoardPatchOp.parseList({
        'op': 'append_step',
        'step': {'id': 'p1', 'title': '坏补丁', 'ui': {'type': 'nonexistent_widget'}},
      });
      expect(patch, isEmpty);

      // Even manually constructed invalid uiJson steps do not inflate labCount or beat lab slot.
      const badManualStep = EduBoardStep(
        id: 'manual',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '手动坏步骤',
        body: '这是一段正常板书正文内容用于测试节奏分配。',
        uiJson: '{"foo":"bar"}',
      );
      const manualDoc = EduBoardDoc(
        id: 'manual_doc',
        title: '手动文档',
        columns: [EduBoardColumn(id: 'c1', title: '列1', steps: [badManualStep])],
        steps: [badManualStep],
      );
      expect(manualDoc.labCount, 0);
      final timeline = resolveStepBeatTimeline(badManualStep, boundaries: const []);
      expect(timeline.windows.containsKey(EduBoardBeatSlot.lab), isFalse);
    });

    test('parseEduBoardUiJson covers every known dsh-ui chat, plugin, and genui root type', () {
      for (final type in {...dshUiChatComponents, ...dshUiPluginComponents, ...genuiOnlyTypes}) {
        final Map<String, Object?> sample = (type == 'stack' || type == 'row')
            ? {
                'type': type,
                'children': [
                  {'type': 'text', 'text': 'hi'},
                ],
              }
            : {'type': type};
        expect(parseEduBoardUiJson(sample), isNotNull, reason: 'Root type "$type" must be accepted');
      }
      // Rootless genui `{title, items}` is also accepted.
      expect(
        parseEduBoardUiJson({
          'title': '概览',
          'items': [
            {'type': 'stat', 'label': 'A', 'value': '1'},
          ],
        }),
        isNotNull,
      );
    });
  });

  group('DshUiPlot empty-sampled curves', () {
    test('rejects plot whose curves evaluate to no finite samples instead of fabricating [-1, 1]', () {
      final parsed = parseDshUiUncached(
        jsonEncode({
          'v': 2,
          'type': 'plot',
          'x': [-10, -1],
          'fn': 'sqrt(x)',
        }),
      );
      expect(parsed, isA<DshUiInvalid>());
    });

    test('rejects plot with undefined variable across all samples', () {
      final parsed = parseDshUiUncached(
        jsonEncode({
          'v': 2,
          'type': 'plot',
          'x': [0, 10],
          'fn': 'missing_var * x',
        }),
      );
      expect(parsed, isA<DshUiInvalid>());
    });

    test('keeps valid curve while recording issue for empty-sampled sibling curve', () {
      final parsed = parseDshUiUncached(
        jsonEncode({
          'v': 2,
          'type': 'plot',
          'x': [-10, -1],
          'fn': ['x^2', 'sqrt(x)'],
        }),
      );
      expect(parsed, isA<DshUiParsed>());
      final view = (parsed as DshUiParsed).view;
      final plot = view.root as DshUiPlot;
      expect(plot.curves, hasLength(1));
      expect(view.issues.map((i) => i.path), contains('view.fn[1]'));
    });

    test('live card with slider keeps card alive when slider pushes curve out of domain and recovers', () {
      final initial = parseDshUiUncached(
        jsonEncode({
          'v': 2,
          'type': 'stack',
          'data': {'k': 0},
          'children': [
            {'type': 'slider', 'label': '偏移', 'bind': 'k', 'min': 0, 'max': 20, 'step': 1},
            {'type': 'plot', 'x': [0, 10], 'fn': 'sqrt(x - k)'},
          ],
        }),
      );
      expect(initial, isA<DshUiParsed>());
      final live = (initial as DshUiParsed).view.live!;

      // Slider moved to k = 20: plot becomes placeholder instead of empty fake [-1, 1] box,
      // while parent stack + slider remain valid.
      final outOfDomain = parseDshUiLive(live, {'k': 20});
      expect(outOfDomain, isA<DshUiParsed>());
      final childrenOut = ((outOfDomain as DshUiParsed).view.root as DshUiLayout).children;
      expect(childrenOut[1], isA<DshUiPlaceholder>());

      // Moving slider back to k = 4 recovers the live curve cleanly.
      final recovered = parseDshUiLive(live, {'k': 4});
      expect(recovered, isA<DshUiParsed>());
      final childrenBack = ((recovered as DshUiParsed).view.root as DshUiLayout).children;
      expect(childrenBack[1], isA<DshUiPlot>());
      expect((childrenBack[1] as DshUiPlot).curves, hasLength(1));
    });
  });
}
