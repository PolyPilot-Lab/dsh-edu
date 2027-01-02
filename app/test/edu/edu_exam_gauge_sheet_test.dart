import 'package:dsh_app/edu/edu_bookshelf_model.dart';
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
    expect(find.text('复习攻坚 18/24 分钟'), findsOneWidget);
    expect(find.textContaining('闭卷自测保留 6 分钟'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-milestones')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-included-section')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-route-deferred-section')), findsOneWidget);

    // Toggle zeroBaseMode (lost 12m -> 18m): 12+6=18m increases to 18+6=24m and updates UI & route.
    await tester.ensureVisible(find.byKey(const ValueKey('edu-route-zerobase-toggle')));
    await tester.tap(find.byKey(const ValueKey('edu-route-zerobase-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('复习攻坚 24/24 分钟'), findsOneWidget);

    // Confirm CTA returns EduExamPlanResult with prioritized blocks & questions.
    await tester.ensureVisible(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
    await tester.tap(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
    await tester.pumpAndSettle();

    expect(completedResult, isNotNull);
    expect(completedResult!.zeroBaseMode, isTrue);
    expect(completedResult!.route.reviewBudgetMinutes, 24);
    expect(completedResult!.route.usedReviewMinutes, 24);
    expect(completedResult!.route.selfTestReserveMinutes, 6);
    expect(completedResult!.route.includedBlocks.map((b) => b.topic).toList(), ['函数极限', '导数定义']);
    expect(completedResult!.prioritizedQuestionIds, containsAll(['q-limit-1', 'q-deriv-1', 'q-series-1']));
  });

  testWidgets('falls back to questions when materials have no parsed questions', (tester) async {
    EduExamPlanResult? completed;
    final unparsedMaterial = EduMaterialRecord(
      id: 'mat-scan',
      fileName: '扫描讲义.pdf',
      format: 'pdf',
      importedAt: '2027-01-01',
      pages: const [EduSourcePageRecord(pageNumber: 1, text: '这是一页未拆题的讲义目录')],
    );
    final pendingQuestions = [_sampleExamQuestions().first];

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduExamGaugeSheet(
            subjectName: '高等数学',
            materials: [unparsedMaterial],
            questions: pendingQuestions,
            onCompleted: (r) => completed = r,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('函数极限'), findsOneWidget);
    final nextBtn = find.byKey(const ValueKey('edu-gauge-to-step-2'));
    expect(tester.widget<FilledButton>(nextBtn).onPressed, isNotNull);
    await tester.ensureVisible(nextBtn);
    await tester.tap(nextBtn);
    await tester.pumpAndSettle();
    final toStep3 = find.byKey(const ValueKey('edu-gauge-to-step-3'));
    await tester.ensureVisible(toStep3);
    await tester.tap(toStep3);
    await tester.pumpAndSettle();
    final confirmCta = find.byKey(const ValueKey('edu-route-start-sprint-cta'));
    await tester.ensureVisible(confirmCta);
    await tester.tap(confirmCta);
    await tester.pumpAndSettle();
    expect(completed?.prioritizedQuestionIds, ['q-limit-1']);
  });

  testWidgets('high-freq filter disables empty step tabs, preserves gauge answers, and never leaks topic_ hash IDs', (
    tester,
  ) async {
    final uniqueQuestions = [
      _sampleExamQuestions()[0],
      _sampleExamQuestions()[2],
    ];
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduExamGaugeSheet(
            subjectName: '高等数学',
            questions: uniqueQuestions,
            prerequisitesByTopic: const {
              '导数定义': ['函数极限'],
            },
            onCompleted: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Gauge `函数极限` as kept in Step 2, then return to Step 1.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-gauge-choice-kept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-gauge-step-tab-0')));
    await tester.pumpAndSettle();

    // Enable high-freq filter (0 piles > 1): Step 2/3 tabs stay blocked.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-high-freq-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-gauge-step-tab-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-gauge-high-freq-filter')), findsOneWidget);

    // Disable filter and return to Step 2: prior answer for `函数极限` is preserved.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-high-freq-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('函数极限 · 还记得'), findsOneWidget);

    // Move sole question out of prerequisite `函数极限` into `导数定义` via keyboard submit;
    // verifies safe TextEditingController disposal during exit animation AND no `topic_` hash leak.
    await tester.tap(find.byKey(const ValueKey('edu-gauge-step-tab-0')));
    await tester.pumpAndSettle();
    final limitId = countTopicPilesFromQuestions(uniqueQuestions).piles.firstWhere((p) => p.topic == '函数极限').id;
    await tester.tap(find.byKey(ValueKey('edu-pile-expand-$limitId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-pile-move-q-limit-1')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('edu-move-custom-topic-field')), '导数定义');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('topic_'), findsNothing);
  });

  test('EduExamPlanResult.forDuration collapses single-session tiers to 1 day and preserves risk & slip weights', () {
    final questions = [
      for (var i = 1; i <= 4; i++)
        EduParsedQuestion(
          id: 'q$i',
          numberLabel: '$i',
          stem: '题目 $i',
          maskedAnswer: '$i',
          sourceFile: '2025.pdf',
          pageLabel: 'p.$i',
          topic: 'Topic$i',
          difficulty: 2,
          points: 10,
          answerStatus: EduAnswerStatus.verified,
        ),
    ];
    final piles = countTopicPilesFromQuestions(questions);
    final blocks = [
      for (final b in buildGaugeBlocksFromPiles(piles)) b.copyWith(status: EduGaugeStatus.lost),
    ];
    // Initial route created with durationTierMinutes: null -> multi-day milestones.
    final initialRoute = planDeadlineCramRoute(
      blocks: blocks,
      totalBudgetMinutes: 120,
      examDateIso: '2027-01-07',
      now: DateTime.utc(2027, 1, 2),
      forgettingRiskByTopic: const {'Topic4': 1.0},
      repeatSlipTopics: const {'Topic4'},
    );
    expect(initialRoute.milestones.length, greaterThan(1));

    final result = EduExamPlanResult(
      topicPiles: piles,
      blocks: blocks,
      route: initialRoute,
      selectedBudgetMinutes: 120,
      zeroBaseMode: false,
      forgettingRiskByTopic: const {'Topic4': 1.0},
      repeatSlipTopics: const {'Topic4'},
    );

    // Matching single-session budget (120m) still collapses multi-day milestones to 1 day.
    final twoHour = result.forDuration(120, now: DateTime.utc(2027, 1, 2));
    expect(twoHour.route.milestones, hasLength(1));
    expect(twoHour.route.milestones.single.label, '今日冲刺');

    // Tight 30m budget (24m review -> fits 2 of 4 12m blocks) keeps Topic4 boosted by risk + repeatSlip.
    final halfHour = result.forDuration(30, now: DateTime.utc(2027, 1, 2));
    expect(halfHour.route.milestones, hasLength(1));
    expect(halfHour.route.includedBlocks.map((b) => b.topic), contains('Topic4'));
    final topic4Id = blocks.firstWhere((b) => b.topic == 'Topic4').id;
    final topic1Id = blocks.firstWhere((b) => b.topic == 'Topic1').id;
    expect(halfHour.route.roiByBlockId[topic4Id]!, greaterThan(halfHour.route.roiByBlockId[topic1Id]!));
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
