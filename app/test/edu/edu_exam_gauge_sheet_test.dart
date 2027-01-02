import 'package:dsh_app/edu/edu_exam_plan.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/ui/edu/edu_exam_gauge_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

List<EduParsedQuestion> _sampleExamQuestions() => const [
  EduParsedQuestion(
    id: 'q-limit-1',
    numberLabel: '1',
    stem: '计算极限 lim(x->0) sin(x)/x',
    maskedAnswer: 'SECRET_ANSWER_1',
    maskedExplanation: 'SECRET_EXPLANATION_1',
    hint: '先识别 0/0 未定型',
    sourceFile: '2024真题.pdf',
    pageLabel: '第 1 页',
    topic: '函数极限',
    difficulty: 2,
    points: 10,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'q-limit-2',
    numberLabel: '2',
    stem: '计算极限 lim(x->0) (e^x-1)/x',
    maskedAnswer: 'SECRET_ANSWER_2',
    sourceFile: '2025真题.pdf',
    pageLabel: '第 1 页',
    topic: '函数极限',
    difficulty: 2,
    points: 10,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'q-deriv-1',
    numberLabel: '3',
    stem: '用导数定义求 f(x)=x^2 在 x=1 处导数',
    maskedAnswer: 'SECRET_ANSWER_3',
    sourceFile: '2024真题.pdf',
    pageLabel: '第 2 页',
    topic: '导数定义',
    difficulty: 2,
    points: 12,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'q-deriv-2',
    numberLabel: '4',
    stem: '讨论分段函数在 x=0 处的可导性',
    maskedAnswer: 'SECRET_ANSWER_4',
    sourceFile: '2025真题.pdf',
    pageLabel: '第 2 页',
    topic: '导数定义',
    difficulty: 2,
    points: 12,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'q-series-1',
    numberLabel: '5',
    stem: '判断正项级数 ∑1/n^2 的敛散性',
    maskedAnswer: 'SECRET_ANSWER_5',
    sourceFile: '2025真题.pdf',
    pageLabel: '第 3 页',
    topic: '级数敛散',
    difficulty: 3,
    points: 15,
    answerStatus: EduAnswerStatus.verified,
  ),
];

void main() {
  setUpAll(loadTestFonts);

  testWidgets('3-step flow: high-freq filter, manual move, prereq auto-skip, chip override, 80/20 route & milestones', (
    tester,
  ) async {
    EduExamPlanResult? completedResult;
    final questions = _sampleExamQuestions();
    final piles = countTopicPilesFromQuestions(questions);
    final limitPileId = piles.piles.firstWhere((p) => p.topic == '函数极限').id;
    final derivPileId = piles.piles.firstWhere((p) => p.topic == '导数定义').id;
    final seriesPileId = piles.piles.firstWhere((p) => p.topic == '级数敛散').id;

    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduExamGaugeSheet(
            subjectName: '高等数学',
            questions: questions,
            initialBudgetMinutes: 30,
            examDateIso: '2027-01-05',
            now: DateTime.utc(2027, 1, 2),
            prerequisitesByTopic: const {
              '导数定义': ['函数极限'],
            },
            onCompleted: (res) => completedResult = res,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // --- Step 1: 往年考点摞 ---
    expect(find.text('次数由导入真题实际统计，不押题'), findsOneWidget);
    expect(find.byKey(ValueKey('edu-pile-card-$limitPileId')), findsOneWidget);
    expect(find.byKey(ValueKey('edu-pile-card-$derivPileId')), findsOneWidget);
    expect(find.byKey(ValueKey('edu-pile-card-$seriesPileId')), findsOneWidget);

    // 1-tap 只留高频 (>1 次) hides 1-occurrence 级数敛散.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-high-freq-filter')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('edu-pile-card-$seriesPileId')), findsNothing);
    expect(find.byKey(ValueKey('edu-pile-card-$limitPileId')), findsOneWidget);

    // Toggle back to all piles, expand 级数敛散, verify spoiler-free stem, and move q-series-1 -> 导数定义.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-high-freq-filter')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(ValueKey('edu-pile-expand-$seriesPileId')));
    await tester.tap(find.byKey(ValueKey('edu-pile-expand-$seriesPileId')));
    await tester.pumpAndSettle();
    expect(find.textContaining('SECRET_ANSWER'), findsNothing);
    expect(find.textContaining('SECRET_EXPLANATION'), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('edu-pile-move-q-series-1')));
    await tester.tap(find.byKey(const ValueKey('edu-pile-move-q-series-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-move-target-导数定义')));
    await tester.pumpAndSettle();

    // 级数敛散 is dropped now that its sole question moved into 导数定义 (now 3 次).
    expect(find.byKey(ValueKey('edu-pile-card-$seriesPileId')), findsNothing);
    expect(find.text('3 次'), findsOneWidget);

    // --- Step 2: 15 秒第一步摸底 ---
    await tester.ensureVisible(find.byKey(const ValueKey('edu-gauge-to-step-2')));
    await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-2')));
    await tester.pumpAndSettle();

    // Prerequisite `函数极限` is asked first!
    expect(find.byKey(const ValueKey('edu-gauge-active-card')), findsOneWidget);
    expect(find.textContaining('看到「函数极限」这类题，第一步做什么？'), findsOneWidget);

    // Toggle non-leaking first-step hint.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-hint-toggle')));
    await tester.pumpAndSettle();
    expect(find.textContaining('0/0 未定型'), findsOneWidget);
    expect(find.textContaining('SECRET_ANSWER'), findsNothing);

    // Answer `忘光了 12m` on prerequisite `函数极限` -> auto-skips dependent `导数定义`!
    await tester.tap(find.byKey(const ValueKey('edu-gauge-choice-lost')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-gauge-autoskip-banner')), findsOneWidget);
    expect(find.textContaining('忘光了(前置跳过)'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-gauge-active-card')), findsNothing);

    // Tap `导数定义` summary chip to manually reclassify it to `有点忘`.
    await tester.ensureVisible(find.byKey(ValueKey('edu-gauge-chip-$derivPileId')));
    await tester.tap(find.byKey(ValueKey('edu-gauge-chip-$derivPileId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-reclassify-rusty')));
    await tester.pumpAndSettle();
    expect(find.textContaining('导数定义 · 有点忘'), findsOneWidget);

    // --- Step 3: 提分路线图 ---
    await tester.ensureVisible(find.byKey(const ValueKey('edu-gauge-to-step-3')));
    await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-3')));
    await tester.pumpAndSettle();

    // Verifies 80/20 budget split (30m -> 24m review + 6m self-test), milestones, and sections.
    expect(find.byKey(const ValueKey('edu-route-budget-bar')), findsOneWidget);
    expect(find.textContaining('闭卷自测保留 6 分钟'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-milestones')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-included-section')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-deferred-section')), findsOneWidget);

    // Toggle zeroBaseMode (lost 12m -> 18m): 18 + 6 = 24m fits both, verify toggle responds cleanly.
    await tester.ensureVisible(find.byKey(const ValueKey('edu-route-zerobase-toggle')));
    await tester.tap(find.byKey(const ValueKey('edu-route-zerobase-toggle')));
    await tester.pumpAndSettle();

    // Confirm CTA returns EduExamPlanResult with prioritized blocks & questions.
    await tester.ensureVisible(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
    await tester.tap(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
    await tester.pumpAndSettle();

    expect(completedResult, isNotNull);
    expect(completedResult!.zeroBaseMode, isTrue);
    expect(completedResult!.route.reviewBudgetMinutes, 24);
    expect(completedResult!.route.selfTestReserveMinutes, 6);
    expect(completedResult!.route.includedBlocks.map((b) => b.topic).toList(), ['函数极限', '导数定义']);
    expect(completedResult!.prioritizedQuestionIds, containsAll(['q-limit-1', 'q-deriv-1', 'q-series-1']));
  });

  testWidgets('stays overflow-free across narrow/wide widths, dark/light themes, and 1.3x text scale on all 3 steps', (
    tester,
  ) async {
    final questions = _sampleExamQuestions();
    for (final brightness in Brightness.values) {
      for (final width in [320.0, 390.0, 720.0]) {
        await tester.binding.setSurfaceSize(Size(width, 760));
        await tester.pumpWidget(
          MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            darkTheme: withTestFonts(buildDarkTheme()),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: EduExamGaugeSheet(
                subjectName: '高等数学期末冲刺超长科目名称测试',
                questions: questions,
                examDateIso: '2027-01-06',
                now: DateTime.utc(2027, 1, 2),
                onCompleted: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Step 1 overflow at w=$width $brightness');

        await tester.tap(find.byKey(const ValueKey('edu-gauge-step-tab-1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Step 2 overflow at w=$width $brightness');

        await tester.tap(find.byKey(const ValueKey('edu-gauge-step-tab-2')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Step 3 overflow at w=$width $brightness');
      }
    }
    await tester.binding.setSurfaceSize(null);
  });
}
