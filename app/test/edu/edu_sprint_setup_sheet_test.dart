import 'dart:async';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_plan.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/edu_exam_plan_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/common/edge_fade.dart';
import 'package:dsh_app/ui/edu/edu_exam_gauge_sheet.dart';
import 'package:dsh_app/ui/edu/edu_sprint_setup_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/edu_exam_plan_store.dart';
import '../support/test_fonts.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

EduMaterialRecord _makeMaterial({
  required String id,
  required String fileName,
  required String prefix,
  required int count,
}) {
  final pageText = StringBuffer();
  for (var i = 1; i <= count; i++) {
    pageText
      ..writeln('$i. $prefix 第 $i 题：请计算函数极限与导数（5 分）')
      ..writeln();
  }
  return EduMaterialRecord(
    id: id,
    fileName: fileName,
    format: 'pdf',
    importedAt: '2026-12-30T08:00:00Z',
    pages: [
      EduSourcePageRecord(pageNumber: 1, label: '第 1 页', text: pageText.toString()),
    ],
    questionCount: count,
  );
}

List<EduParsedQuestion> _sampleQuestions(String prefix, int count) => [
  for (var i = 1; i <= count; i++)
    EduParsedQuestion(
      id: '$prefix-q$i',
      numberLabel: '$i',
      stem: '$prefix 第 $i 题：请计算函数极限与导数',
      maskedAnswer: '$i',
      maskedExplanation: '秘密解析步骤 $i',
      sourceFile: '$prefix.pdf',
      pageLabel: '第 $i 页',
      topic: '核心考点 $i',
      difficulty: (i % 3) + 1,
      answerStatus: EduAnswerStatus.verified,
    ),
];

void main() {
  setUpAll(loadTestFonts);

  group('formatEduReviewDurationLabel & buildEduReviewFallbackPrompt', () {
    test('formats all 6 real review durations naturally and writes formal fallback prompts', () {
      expect(kEduExamReviewDurations.map((d) => d.minutes).toList(), [30, 120, 360, 1440, 2880, 10080]);
      expect(kEduExamReviewDurations.map((d) => d.label).toList(), ['30 分钟', '2 小时', '6 小时', '1 天', '2 天', '1 周']);
      expect(formatEduReviewDurationLabel(30), '30 分钟');
      expect(formatEduReviewDurationLabel(120), '2 小时');
      expect(formatEduReviewDurationLabel(360), '6 小时');
      expect(formatEduReviewDurationLabel(1440), '1 天');
      expect(formatEduReviewDurationLabel(2880), '2 天');
      expect(formatEduReviewDurationLabel(10080), '1 周');

      final weekPrompt = buildEduReviewFallbackPrompt(subjectName: '高等数学', minutes: 10080);
      expect(weekPrompt, contains('考前复习'));
      expect(weekPrompt, contains('科目：高等数学'));
      expect(weekPrompt, contains('1 周'));
      expect(weekPrompt, contains('分阶段推进'));
      expect(weekPrompt, isNot(contains('时间盒')));
      expect(weekPrompt, isNot(contains('我想')));

      final halfHourNoSubject = buildEduReviewFallbackPrompt(minutes: 30);
      expect(halfHourNoSubject, contains('30 分钟'));
      expect(halfHourNoSubject, isNot(contains('时间盒')));
    });
  });

  group('buildEduSprintSubjectOptions', () {
    test('includes active subjects with and without questions, excludes archived, and triages weak/passed items', () {
      final bookshelf = EduBookshelfState(
        activeSubjectId: 'subj-math',
        books: [
          EduSubjectBook(
            id: 'subj-ai',
            name: '人工智能',
            updatedAt: '2026-12-31T08:00:00Z',
            materials: [_makeMaterial(id: 'm-ai', fileName: 'ai.pdf', prefix: 'ai', count: 10)],
          ),
          EduSubjectBook(
            id: 'subj-math',
            name: '高等数学',
            examDateIso: '2027-01-05',
            updatedAt: '2026-12-31T09:00:00Z',
            materials: [_makeMaterial(id: 'm-math', fileName: 'math.pdf', prefix: 'math', count: 12)],
          ),
          const EduSubjectBook(
            id: 'subj-empty',
            name: '大学物理',
            updatedAt: '2026-12-31T09:30:00Z',
          ),
          EduSubjectBook(
            id: 'subj-archived',
            name: '旧政治',
            archived: true,
            updatedAt: '2026-12-01T08:00:00Z',
            materials: [_makeMaterial(id: 'm-arch', fileName: 'arch.pdf', prefix: 'arch', count: 4)],
          ),
        ],
      );

      final ledger = StudyLedger(
        items: [
          const StudyLedgerItem(
            key: '高等数学/math.pdf·第1题',
            subject: '高等数学',
            title: 'math.pdf·第1题',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-31T10:00:00Z',
            nextReviewAt: '2027-01-01T00:00:00Z',
          ),
          const StudyLedgerItem(
            key: '高等数学/math.pdf·第2题·v1',
            subject: '高等数学',
            title: 'math.pdf·第2题·v1',
            sessionId: '',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2026-12-31T10:05:00Z',
            variantOf: '高等数学/math.pdf·第2题',
          ),
          const StudyLedgerItem(
            key: '线性代数/矩阵秩证明',
            subject: '线性代数',
            title: '矩阵秩证明',
            sessionId: '',
            status: StudyItemStatus.needsReview,
            assisted: true,
            updatedAt: '2026-12-31T10:10:00Z',
          ),
          const StudyLedgerItem(
            key: '旧政治/第1题',
            subject: '旧政治',
            title: '第1题',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-01T10:10:00Z',
          ),
        ],
      );

      final now = DateTime.utc(2027, 1, 2);
      final options = buildEduSprintSubjectOptions(bookshelf: bookshelf, ledger: ledger, now: now);

      // Active subject with questions comes first; 0-question subject stays selectable; archived excluded.
      expect(options.map((o) => o.displayName).toList(), ['高等数学', '人工智能', '线性代数', '大学物理']);
      final mathOpt = options.first;
      expect(mathOpt.daysUntilExam, 3);
      expect(mathOpt.pendingCount, 1);
      expect(mathOpt.dueRetestCount, 1);
      expect(mathOpt.questions, hasLength(12));
      expect(mathOpt.weakQuestionIds, contains(mathOpt.questions[0].id));
      expect(mathOpt.passedQuestionIds, contains(mathOpt.questions[1].id));
      expect(mathOpt.plannedQuestionCount(30), greaterThan(0));
      expect(mathOpt.plannedWeakCount(30), 1);

      final emptyOpt = options.last;
      expect(emptyOpt.hasQuestions, isFalse);
      expect(emptyOpt.plannedQuestionCount(30), 0);
    });
  });

  group('EduSprintSetupSheet widget', () {
    final options = [
      EduSprintSubjectOption(
        id: 'subj-ai',
        displayName: '人工智能',
        ledgerSubject: '人工智能',
        questions: _sampleQuestions('ai', 6),
        weakQuestionIds: const {'ai-q1'},
        pendingCount: 1,
        dueRetestCount: 1,
      ),
      EduSprintSubjectOption(
        id: 'subj-math',
        displayName: '高数 / 线代',
        ledgerSubject: '高数 / 线代',
        questions: _sampleQuestions('math', 30),
        weakQuestionIds: const {'math-q1', 'math-q2'},
        pendingCount: 2,
        daysUntilExam: 4,
      ),
      const EduSprintSubjectOption(
        id: 'subj-empty',
        displayName: '大学物理',
        ledgerSubject: '大学物理',
        questions: [],
      ),
    ];

    testWidgets('shows exact 6 duration tiers, switches subjects including 0-question subject, and returns real minutes', (
      tester,
    ) async {
      final choices = <EduSprintSetupChoice>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          home: Scaffold(
            body: EduSprintSetupSheet(
              options: options,
              initialSubjectId: 'subj-ai',
              onSelected: choices.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exact 6 tiers present; old 15/60, 3-min micro-retest, and verbose filler prose absent.
      expect(find.text('30 分钟'), findsOneWidget);
      expect(find.text('2 小时'), findsOneWidget);
      expect(find.text('6 小时'), findsOneWidget);
      expect(find.text('1 天'), findsOneWidget);
      expect(find.text('2 天'), findsOneWidget);
      expect(find.text('1 周'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-sprint-duration-15')), findsNothing);
      expect(find.byKey(const ValueKey('edu-sprint-duration-60')), findsNothing);
      expect(find.textContaining('3 分钟'), findsNothing);
      expect(find.textContaining('时间盒'), findsNothing);
      expect(find.text('选择复习时长或复习周期'), findsNothing);
      expect(find.text('周期'), findsNothing);
      expect(find.text('复习周期'), findsNothing);
      expect(find.textContaining('说明：'), findsNothing);
      expect(find.textContaining('遮答案逐题练习'), findsNothing);
      expect(find.textContaining('单次集中练习'), findsNothing);
      expect(find.textContaining('覆盖重点章节'), findsNothing);
      expect(find.textContaining('间隔复测'), findsNothing);
      expect(find.byIcon(AppIcons.commandTimeout), findsNothing);
      expect(find.byType(HorizontalEdgeFade), findsOneWidget);

      expect(find.text('人工智能 · 考前复习'), findsOneWidget);
      expect(find.text('6 题 · 待练 1 · 到期 1'), findsOneWidget);

      // Subject pills display concise badges without legacy phrasing.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('edu-sprint-subject-subj-ai')),
          matching: find.text('待练 1'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('edu-sprint-subject-subj-math')),
          matching: find.text('待练 2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('edu-sprint-subject-subj-empty')),
          matching: find.text('0 题'),
        ),
        findsOneWidget,
      );
      expect(find.text('暂无题'), findsNothing);
      expect(find.textContaining('待过'), findsNothing);

      // Duration cards display concise planned count labels without legacy verbose tags.
      final ai120 = options[0].plannedQuestionCount(120);
      final math120 = options[1].plannedQuestionCount(120);
      expect(math120, greaterThan(ai120));
      final card120 = find.byKey(const ValueKey('edu-sprint-duration-120'));
      expect(find.descendant(of: card120, matching: find.text('$ai120 题')), findsOneWidget);
      expect(find.textContaining('安排 '), findsNothing);
      expect(find.textContaining('薄弱'), findsNothing);

      // All 6 duration cards share identical height in the with-questions state.
      final withQHeights = [
        for (final preset in kEduExamReviewDurations)
          tester.getSize(find.byKey(ValueKey('edu-sprint-duration-${preset.minutes}'))).height,
      ];
      expect(withQHeights.toSet(), hasLength(1));

      // Switch to 高数 / 线代 and verify planned counts update.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-math')));
      await tester.pumpAndSettle();
      expect(find.text('高数 / 线代 · 考前复习'), findsOneWidget);
      expect(find.textContaining('4 天后考'), findsOneWidget);
      expect(find.descendant(of: card120, matching: find.text('$math120 题')), findsOneWidget);

      // Tap each of the 6 real duration tiers and confirm real minute values.
      for (final expectedMinutes in const [30, 120, 360, 1440, 2880, 10080]) {
        final key = ValueKey('edu-sprint-duration-$expectedMinutes');
        await tester.ensureVisible(find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pump();
      }
      expect(choices.map((c) => c.minutes).toList(), [30, 120, 360, 1440, 2880, 10080]);
      expect(choices.every((c) => c.subject?.id == 'subj-math'), isTrue);

      // Switch to 0-question subject and verify concise single-line empty guidance without callout repetition.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-empty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-sprint-empty-notice')), findsNothing);
      expect(find.text('暂无题目，选时长直接开始'), findsOneWidget);
      expect(find.text('复习周期'), findsNothing);
      expect(find.text('暂无题'), findsNothing);
      for (final preset in kEduExamReviewDurations) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('edu-sprint-duration-${preset.minutes}')),
            matching: find.textContaining('题'),
          ),
          findsNothing,
        );
      }

      // All 6 duration cards also share identical height in the 0-question state (no row-2 gap).
      final emptyHeights = [
        for (final preset in kEduExamReviewDurations)
          tester.getSize(find.byKey(ValueKey('edu-sprint-duration-${preset.minutes}'))).height,
      ];
      expect(emptyHeights.toSet(), hasLength(1));

      await tester.ensureVisible(find.byKey(const ValueKey('edu-sprint-duration-10080')));
      await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-10080')));
      await tester.pump();
      expect(choices.last.subject?.id, 'subj-empty');
      expect(choices.last.minutes, 10080);
    });

    testWidgets('handles completely empty bookshelf cleanly and stays overflow-free across widths & text scales', (
      tester,
    ) async {
      EduSprintSetupChoice? emptyChoice;
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          home: Scaffold(
            body: EduSprintSetupSheet(
              options: const [],
              onSelected: (c) => emptyChoice = c,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('考前复习'), findsOneWidget);
      expect(find.text('暂无题库，选时长直接开始'), findsOneWidget);
      expect(find.text('复习周期'), findsNothing);
      expect(find.byKey(const ValueKey('edu-sprint-empty-notice')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-120')));
      await tester.pump();
      expect(emptyChoice?.subject, isNull);
      expect(emptyChoice?.minutes, 120);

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
                body: EduSprintSetupSheet(
                  options: options,
                  onSelected: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow at width=$width brightness=$brightness');
          if (width == 390.0) {
            final twoColHeights = [
              for (final preset in kEduExamReviewDurations)
                tester.getSize(find.byKey(ValueKey('edu-sprint-duration-${preset.minutes}'))).height,
            ];
            expect(twoColHeights.toSet(), hasLength(1));
          }
        }
      }
      await tester.binding.setSurfaceSize(const Size(320, 760));
      EduSprintSetupChoice? narrowChoice;
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          home: Scaffold(
            body: EduSprintSetupSheet(
              options: options,
              initialSubjectId: 'subj-ai',
              onSelected: (c) => narrowChoice = c,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final trailingPill = find.byKey(const ValueKey('edu-sprint-subject-subj-empty'));
      await tester.ensureVisible(trailingPill);
      await tester.pumpAndSettle();
      await tester.tap(trailingPill);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-30')));
      await tester.pump();
      expect(narrowChoice?.subject?.id, 'subj-empty');
      expect(narrowChoice?.minutes, 30);
      await tester.binding.setSurfaceSize(null);
    });

    Future<ProviderContainer> mountPlanner(WidgetTester tester, TestExamPlanStore store, List<EduSprintSetupChoice> choices) async {
      final container = ProviderContainer(overrides: [
        eduExamPlanStoreProvider.overrideWithValue(store),
        eduHostScopeProvider.overrideWithValue('A'),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          home: Scaffold(body: EduSprintSetupSheet(options: [options.first], onSelected: choices.add)),
        ),
      ));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('cold open awaits the saved gauge, preserves progress and replans each duration from the full subject', (tester) async {
      final gate = Completer<void>();
      final store = TestExamPlanStore()..loadGate = gate;
      final option = options.first;
      final piles = countTopicPilesFromQuestions(option.questions);
      final blocks = [
        for (final block in buildGaugeBlocksFromPiles(piles)) block.copyWith(status: EduGaugeStatus.rusty),
      ];
      store.seedPlan(
        'A',
        EduExamPlan(
          subjectId: option.id,
          subjectName: option.displayName,
          topicPiles: piles,
          blocks: blocks,
          completedBlockIds: {blocks.first.id},
          route: planDeadlineCramRoute(blocks: blocks, totalBudgetMinutes: 30),
          planRevision: 7,
          updatedAt: '2027-01-02T00:00:00Z',
        ),
      );
      final choices = <EduSprintSetupChoice>[];
      await mountPlanner(tester, store, choices);
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      expect(find.byType(EduExamGaugeSheet), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<EduExamGaugeSheet>(find.byType(EduExamGaugeSheet)).initialBudgetMinutes, 30);
      await _tap(tester, 'edu-gauge-to-step-2');
      expect(find.text('已摸底 6 / 6 个考点'), findsOneWidget);
      await _tap(tester, 'edu-gauge-to-step-3');
      await _tap(tester, 'edu-route-start-sprint-cta');
      expect(store.plansFor('A')[option.id]!.completedBlockIds, {blocks.first.id});
      expect(store.plansFor('A')[option.id]!.planRevision, 8);
      expect(store.plansFor('A')[option.id]!.route!.includedBlocks, hasLength(4));
      for (final (minutes, count, budget) in [(120, 6, 120), (30, 4, 30), (2880, 6, 480)]) {
        final card = find.byKey(ValueKey('edu-sprint-duration-$minutes'));
        expect(find.descendant(of: card, matching: find.text('$count 题')), findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('复习 ${budget * 4 ~/ 5} 分钟 · 自测 ${budget ~/ 5} 分钟')),
          findsOneWidget,
        );
        await _tap(tester, 'edu-sprint-duration-$minutes');
        final choice = choices.last;
        expect(choice.subject!.questions, hasLength(count));
        expect(choice.examPlan!.selectedBudgetMinutes, budget);
        expect(choice.examPlan!.route, store.plansFor('A')[option.id]!.route);
        expect(choice.examPlan!.route.selfTestReserveMinutes, budget ~/ 5);
      }
      expect(choices.last.examPlan!.route.milestones, hasLength(2));
    });

    testWidgets('failed gauge and duration saves keep the last committed route until retry', (tester) async {
      final store = TestExamPlanStore()..failNextWrite = true;
      final choices = <EduSprintSetupChoice>[];
      final container = await mountPlanner(tester, store, choices);
      EduExamPlan? current() => container.read(eduExamPlanProvider).planFor(options.first.id);
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      await _tap(tester, 'edu-gauge-to-step-2');
      await _tap(tester, 'edu-gauge-to-step-3');
      await _tap(tester, 'edu-route-start-sprint-cta');
      expect(find.text('路线保存失败'), findsOneWidget);
      expect(current(), isNull);
      expect(store.plansFor('A'), isEmpty);
      expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      final seed = current()!;
      expect(seed.planRevision, 1);
      expect(seed.route!.totalBudgetMinutes, 120);
      expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsOneWidget);

      store.failNextWrite = true;
      await _tap(tester, 'edu-sprint-duration-30');
      expect(find.text('路线保存失败'), findsOneWidget);
      expect(choices, isEmpty);
      expect(current(), same(seed));
      expect(store.plansFor('A').values.single, seed);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(current()!.planRevision, 2);
      expect(current()!.route!.totalBudgetMinutes, 30);
      expect(choices.single.examPlan!.route, store.plansFor('A').values.single.route);
      expect(store.writes, ['A', 'A', 'A', 'A']);
    });

    testWidgets('retry cannot apply a failed draft after a session change', (tester) async {
      final store = TestExamPlanStore()..failNextWrite = true;
      final container = await mountPlanner(tester, store, []);
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      await _tap(tester, 'edu-gauge-to-step-2');
      await _tap(tester, 'edu-gauge-to-step-3');
      await _tap(tester, 'edu-route-start-sprint-cta');
      container.read(currentSessionProvider.notifier).select(null);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(store.writes, ['A']);
      expect(store.plansFor('A'), isEmpty);
      expect(container.read(eduExamPlanProvider).plansBySubject, isEmpty);
      expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsNothing);
    });

    for (final change in ['host', 'session', 'revision']) {
      testWidgets('gauge confirmation expires after a $change change', (tester) async {
        final store = TestExamPlanStore();
        final container = await mountPlanner(tester, store, []);
        await _tap(tester, 'edu-sprint-gauge-entry-strip');
        await _tap(tester, 'edu-gauge-to-step-2');
        await _tap(tester, 'edu-gauge-to-step-3');
        if (change == 'host') {
          container.updateOverrides([
            eduExamPlanStoreProvider.overrideWithValue(store),
            eduHostScopeProvider.overrideWithValue('B'),
          ]);
        } else if (change == 'session') {
          container.read(currentSessionProvider.notifier).select(null);
        } else {
          await container.read(eduExamPlanProvider.notifier).initializeFromQuestions(
            subjectId: options.first.id,
            subjectName: 'newer',
            questions: options.first.questions,
          );
          store.writes.clear();
        }
        await _tap(tester, 'edu-route-start-sprint-cta');
        expect(store.writes, isEmpty);
        expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsNothing);
      });
    }

    testWidgets('all topics out disables confirmation and does not silently restore questions', (tester) async {
      final store = TestExamPlanStore();
      await mountPlanner(tester, store, []);
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      await _tap(tester, 'edu-gauge-to-step-2');
      for (final _ in options.first.questions) {
        await _tap(tester, 'edu-gauge-choice-out');
      }
      await _tap(tester, 'edu-gauge-to-step-3');
      final cta = find.byKey(const ValueKey('edu-route-start-sprint-cta'));
      expect(tester.widget<FilledButton>(cta).onPressed, isNull);
      expect(find.textContaining('全部考点已标为'), findsOneWidget);
      expect(store.writes, isEmpty);
    });

    test('route queue stays in confirmed order, spends at most 80% and never backfills an empty route', () {
      final questions = _sampleQuestions('route', 20);
      final option = EduSprintSubjectOption(id: 'test', displayName: 'test', ledgerSubject: 'test', questions: questions);
      final piles = countTopicPilesFromQuestions(questions);
      final block = buildGaugeBlocksFromPiles(piles).first.copyWith(questionIds: [for (final q in questions.reversed) q.id]);
      EduExamPlanResult plan(EduGaugeBlock b) => EduExamPlanResult(
        topicPiles: piles,
        blocks: [b],
        route: planDeadlineCramRoute(blocks: [b], totalBudgetMinutes: 30),
        selectedBudgetMinutes: 30,
        zeroBaseMode: false,
      );
      expect(option.applyExamPlan(plan(block.copyWith(status: EduGaugeStatus.out))).questions, isEmpty);
      expect(option.applyExamPlan(plan(block.copyWith(questionIds: ['unknown']))).questions, isEmpty);
      final applied = option.applyExamPlan(plan(block));
      final preview = applied.planQueue(30);
      expect(preview, questions.reversed.take(preview.length));
      final cost = preview.fold<int>(0, (s, q) => s + estimateQuestionMinutes(q));
      expect(cost, inInclusiveRange(21, 24));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(eduSprintControllerProvider.notifier);
      ctrl.start(
        subject: 'test',
        allQuestions: questions,
        assistedOrWrongIds: {questions.first.id},
        passedIds: {questions.last.id},
        minutes: 30,
        examRoute: applied.examRoute,
      );
      ctrl.tickSecond();
      expect(ctrl.activeSprint!.queue, preview);
      expect(ctrl.activeSprint!.selfTestReserveMinutes, 6);
      expect(ctrl.activeSprint!.remainingSeconds, 1799);

      // Starting a new sprint with an empty route ends the previously active sprint.
      ctrl.start(
        subject: 'test',
        allQuestions: questions,
        minutes: 30,
        examRoute: plan(block.copyWith(status: EduGaugeStatus.out)).route,
      );
      expect(ctrl.activeSprint, isNull);
    });

    testWidgets('external revision conflict notifies learner and restores selectable duration cards', (tester) async {
      final store = TestExamPlanStore();
      final choices = <EduSprintSetupChoice>[];
      final container = await mountPlanner(tester, store, choices);

      // Apply an initial route (rev 1).
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      await _tap(tester, 'edu-gauge-to-step-2');
      await _tap(tester, 'edu-gauge-to-step-3');
      await _tap(tester, 'edu-route-start-sprint-cta');
      expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsOneWidget);

      // External update bumps the on-disk plan to rev 2 (without touching local sheet state).
      final existing = store.plansFor('A')[options.first.id]!;
      store.seedPlan('A', existing.copyWith(planRevision: existing.planRevision + 1));

      // Tapping a different duration card hits disk revision conflict -> shows notice & clears stale applied plan.
      await _tap(tester, 'edu-sprint-duration-30');
      expect(find.text('复习计划已更新'), findsOneWidget);
      expect(choices, isEmpty);
      await _tap(tester, 'edu-sprint-plan-notice-ok');
      expect(find.byKey(const ValueKey('edu-sprint-gauge-reset')), findsNothing);

      // Duration cards are immediately usable again instead of bricked.
      await _tap(tester, 'edu-sprint-duration-30');
      expect(choices, hasLength(1));
      expect(choices.single.minutes, 30);

      // Also verify in-memory provider revision drift recovers cleanly.
      choices.clear();
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      await _tap(tester, 'edu-gauge-to-step-2');
      await _tap(tester, 'edu-gauge-to-step-3');
      await _tap(tester, 'edu-route-start-sprint-cta');
      await container.read(eduExamPlanProvider.notifier).initializeFromQuestions(
        subjectId: options.first.id,
        subjectName: options.first.displayName,
        questions: options.first.questions,
      );
      await _tap(tester, 'edu-sprint-duration-120');
      expect(find.text('复习计划已更新'), findsOneWidget);
      await _tap(tester, 'edu-sprint-plan-notice-ok');
      await _tap(tester, 'edu-sprint-duration-120');
      expect(choices, hasLength(1));
      expect(choices.single.minutes, 120);
    });

    testWidgets('unparsed materials with pending ledger questions still populate entry strip and gauge sheet', (
      tester,
    ) async {
      final unparsedMaterial = EduMaterialRecord(
        id: 'mat-notes',
        fileName: '课堂讲义扫描.pdf',
        format: 'pdf',
        importedAt: '2027-01-01',
        pages: const [EduSourcePageRecord(pageNumber: 1, text: '未拆题扫描页')],
      );
      final pendingOption = EduSprintSubjectOption(
        id: 'subj-unparsed',
        displayName: '概率论',
        ledgerSubject: '概率论',
        questions: [_sampleQuestions('prob', 1).first],
        materials: [unparsedMaterial],
      );

      final store = TestExamPlanStore();
      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduHostScopeProvider.overrideWithValue('A'),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            home: Scaffold(body: EduSprintSetupSheet(options: [pendingOption], onSelected: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 个考点 · 1 份卷'), findsOneWidget);
      await _tap(tester, 'edu-sprint-gauge-entry-strip');
      expect(find.text('暂无可归类的真题考点。'), findsNothing);
      final nextBtn = find.byKey(const ValueKey('edu-gauge-to-step-2'));
      expect(tester.widget<FilledButton>(nextBtn).onPressed, isNotNull);
    });

    testWidgets('shows topic-pile & 15s gauge entry strip only for subjects with questions, applies route to preview & persists plan', (
      tester,
    ) async {
      final store = TestExamPlanStore();

      final groupedQuestions = [
        for (var i = 1; i <= 4; i++)
          EduParsedQuestion(
            id: 'calc-lim-$i',
            numberLabel: '$i',
            stem: '求函数极限第 $i 题',
            maskedAnswer: '$i',
            sourceFile: i.isOdd ? '2024真题.pdf' : '2025真题.pdf',
            pageLabel: '第 $i 页',
            topic: '函数极限',
            difficulty: 2,
            points: 10,
            answerStatus: EduAnswerStatus.verified,
          ),
        for (var i = 5; i <= 8; i++)
          EduParsedQuestion(
            id: 'calc-ser-$i',
            numberLabel: '$i',
            stem: '判别级数敛散第 $i 题',
            maskedAnswer: '$i',
            sourceFile: '2025真题.pdf',
            pageLabel: '第 $i 页',
            topic: '级数敛散',
            difficulty: 2,
            points: 10,
            answerStatus: EduAnswerStatus.verified,
          ),
      ];

      final sheetOptions = [
        EduSprintSubjectOption(
          id: 'subj-calc',
          displayName: '微积分',
          ledgerSubject: '微积分',
          questions: groupedQuestions,
          examDateIso: '2027-01-06',
        ),
        const EduSprintSubjectOption(
          id: 'subj-empty',
          displayName: '大学物理',
          ledgerSubject: '大学物理',
          questions: [],
        ),
      ];

      final choices = <EduSprintSetupChoice>[];
      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2)),
          eduHostScopeProvider.overrideWithValue('setup-sheet-scope'),
        ],
      );
      addTearDown(container.dispose);

      await tester.binding.setSurfaceSize(const Size(430, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            home: Scaffold(
              body: EduSprintSetupSheet(
                options: sheetOptions,
                initialSubjectId: 'subj-calc',
                onSelected: choices.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Strip appears for subject with questions and reports exact topic & paper counts.
      expect(find.byKey(const ValueKey('edu-sprint-gauge-entry-strip')), findsOneWidget);
      expect(find.text('往年考点摞 & 15秒摸底排路线'), findsOneWidget);
      expect(find.text('2 个考点 · 2 份卷'), findsOneWidget);

      // Switch to 0-question subject -> strip is hidden cleanly.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-empty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-sprint-gauge-entry-strip')), findsNothing);

      // Switch back to 微积分 and open EduExamGaugeSheet via the entry strip.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-calc')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-sprint-gauge-entry-strip')));
      await tester.pumpAndSettle();

      // Step 1 -> Step 2 -> mark first topic `忘光了`, second topic `不考`, Step 3 -> confirm CTA.
      expect(find.text('次数由导入真题实际统计，不押题'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('edu-gauge-to-step-2')));
      await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-2')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-gauge-choice-lost')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-gauge-choice-out')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('edu-gauge-to-step-3')));
      await tester.tap(find.byKey(const ValueKey('edu-gauge-to-step-3')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
      await tester.tap(find.byKey(const ValueKey('edu-route-start-sprint-cta')));
      await tester.pumpAndSettle();

      // Back in EduSprintSetupSheet: badge updates, preview narrows to 4 prioritized questions, plan persisted!
      expect(find.text('已排路线 · 优先 1 考点（4 题）'), findsOneWidget);
      expect(find.textContaining('当前路线 120 分钟 · 4 题'), findsOneWidget);
      expect(store.writes, ['setup-sheet-scope']);
      expect(container.read(eduExamPlanProvider).planFor('subj-calc')?.route?.includedBlocks, hasLength(1));

      await tester.ensureVisible(find.byKey(const ValueKey('edu-sprint-duration-120')));
      await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-120')));
      await tester.pump();
      expect(choices.last.minutes, 120);
      expect(choices.last.subject?.questions, hasLength(4));
      expect(choices.last.examPlan, isNotNull);

      // Reset restores original 8 questions.
      await tester.ensureVisible(find.byKey(const ValueKey('edu-sprint-gauge-reset')));
      await tester.tap(find.byKey(const ValueKey('edu-sprint-gauge-reset')));
      await tester.pumpAndSettle();
      expect(find.text('2 个考点 · 2 份卷'), findsOneWidget);
      expect(find.textContaining('当前路线'), findsNothing);
      expect(find.textContaining('分钟 · 自测'), findsNothing);
      await _tap(tester, 'edu-sprint-duration-120');
      expect(choices.last.examPlan, isNull);
      expect(choices.last.subject!.questions, groupedQuestions);
    });

    testWidgets('selected subject pill badge meets WCAG AA contrast (>= 4.5:1) across light paper and dark themes', (
      tester,
    ) async {
      ThemeData paperOverlay({
        required Color paperBg,
        required Color paperAccent,
        required Color primary,
        required Color onPrimaryContainer,
      }) {
        final base = applyEduStudioTheme(buildLightTheme());
        final card = Color.lerp(paperBg, Colors.white, 0.39)!;
        final container = Color.lerp(card, paperAccent, 0.17)!;
        return base.copyWith(
          colorScheme: base.colorScheme.copyWith(
            primary: primary,
            primaryContainer: container,
            onPrimaryContainer: onPrimaryContainer,
          ),
        );
      }

      final themes = <(String, ThemeData)>[
        ('eduStudioLight', applyEduStudioTheme(buildLightTheme())),
        ('eduStudioDark', applyEduStudioTheme(buildDarkTheme())),
        ('paperPackLight', buildLightTheme(themePack: ThemePack.paper)),
        for (final accent in AppAccent.presets) ('light-${accent.id}', buildLightTheme(accent: accent)),
        for (final accent in AppAccent.presets) ('dark-${accent.id}', buildDarkTheme(accent: accent)),
        // Light desk paper container/ink pairs where primary-on-primaryContainer drops below 4.5:1.
        (
          'paper-amber',
          paperOverlay(
            paperBg: const Color(0xFFF2E5BC),
            paperAccent: const Color(0xFFAF3A03),
            primary: const Color(0xFFAF3A03),
            onPrimaryContainer: const Color(0xFF662A0C),
          ),
        ),
        (
          'paper-lilac',
          paperOverlay(
            paperBg: const Color(0xFFF2E9E1),
            paperAccent: const Color(0xFF907AA9),
            primary: const Color(0xFF76568F),
            onPrimaryContainer: const Color(0xFF513465),
          ),
        ),
        (
          'paper-blue',
          paperOverlay(
            paperBg: const Color(0xFFE6E9EF),
            paperAccent: const Color(0xFF7287FD),
            primary: const Color(0xFF475FC7),
            onPrimaryContainer: const Color(0xFF293B7C),
          ),
        ),
        (
          'paper-olive',
          paperOverlay(
            paperBg: const Color(0xFFEFEBD4),
            paperAccent: const Color(0xFF8DA101),
            primary: const Color(0xFF5B700E),
            onPrimaryContainer: const Color(0xFF3A4910),
          ),
        ),
      ];

      for (final (label, theme) in themes) {
        await tester.pumpWidget(
          MaterialApp(
            theme: withTestFonts(theme),
            home: Scaffold(
              body: EduSprintSetupSheet(
                options: options,
                initialSubjectId: 'subj-ai',
                onSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final selectedPill = find.byKey(const ValueKey('edu-sprint-subject-subj-ai'));
        final pillMaterial = tester.widget<Material>(
          find.ancestor(of: selectedPill, matching: find.byType(Material)).first,
        );
        final titleText = tester.widget<Text>(
          find.descendant(of: selectedPill, matching: find.text('人工智能')),
        );
        final badgeText = tester.widget<Text>(
          find.descendant(of: selectedPill, matching: find.text('待练 1')),
        );

        final fill = pillMaterial.color!;
        final titleColor = titleText.style!.color!;
        final badgeColor = badgeText.style!.color!;

        expect(fill, theme.colorScheme.primaryContainer, reason: label);
        expect(
          contrastRatio(titleColor, fill),
          greaterThanOrEqualTo(4.5),
          reason: '$label selected pill title contrast',
        );
        expect(
          contrastRatio(badgeColor, fill),
          greaterThanOrEqualTo(4.5),
          reason: '$label selected pill badge contrast',
        );
        expect(titleColor, theme.colorScheme.onPrimaryContainer, reason: label);
        expect(badgeColor, theme.colorScheme.onPrimaryContainer, reason: label);
      }
    });

    testWidgets('320dp x 1.3x preserves full header subtitle with exam countdown without ellipsis truncation', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final denseOptions = [
        EduSprintSubjectOption(
          id: 'subj-dense',
          displayName: '高等数学',
          ledgerSubject: '高等数学',
          questions: _sampleQuestions('dense', 128),
          weakQuestionIds: const {'dense-q1'},
          pendingCount: 42,
          dueRetestCount: 15,
          daysUntilExam: 12,
        ),
        options.last,
      ];

      await tester.binding.setSurfaceSize(const Size(320, 760));
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: EduSprintSetupSheet(
              options: denseOptions,
              initialSubjectId: 'subj-dense',
              onSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      const expectedSubtitle = '128 题 · 待练 42 · 到期 15 · 12 天后考';
      final subtitleFinder = find.text(expectedSubtitle);
      expect(subtitleFinder, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: subtitleFinder, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);

      final subtitleRect = tester.getRect(subtitleFinder);
      final closeRect = tester.getRect(find.byTooltip('关闭'));
      expect(subtitleRect.left, greaterThanOrEqualTo(0));
      expect(subtitleRect.right, lessThanOrEqualTo(closeRect.left + 0.01));

      // Empty-state guidance also renders completely without truncation at 320dp x 1.3x.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-empty')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      const emptySubtitle = '暂无题目，选时长直接开始';
      final emptyFinder = find.text(emptySubtitle);
      expect(emptyFinder, findsOneWidget);
      final emptyParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: emptyFinder, matching: find.byType(RichText)),
      );
      expect(emptyParagraph.didExceedMaxLines, isFalse);

      // Empty-bookshelf guidance stays untruncated even at 1.5x accessibility text scale on 320dp.
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildDarkTheme())),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: EduSprintSetupSheet(
              options: const [],
              onSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      const emptyBookshelfSubtitle = '暂无题库，选时长直接开始';
      final emptyBookshelfFinder = find.text(emptyBookshelfSubtitle);
      expect(emptyBookshelfFinder, findsOneWidget);
      final emptyBookshelfParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: emptyBookshelfFinder, matching: find.byType(RichText)),
      );
      expect(emptyBookshelfParagraph.didExceedMaxLines, isFalse);
    });
  });
}
