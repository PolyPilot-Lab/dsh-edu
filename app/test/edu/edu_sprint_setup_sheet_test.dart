import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_sprint_setup_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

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

      // Exact 6 tiers present; old 15/60 and 3-min micro-retest absent.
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

      expect(find.text('人工智能 · 考前复习'), findsOneWidget);

      // Switch to 高数 / 线代 and verify planned counts update.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-math')));
      await tester.pumpAndSettle();
      expect(find.text('高数 / 线代 · 考前复习'), findsOneWidget);
      expect(find.textContaining('4 天后考'), findsOneWidget);

      // Tap each of the 6 real duration tiers and confirm real minute values.
      for (final expectedMinutes in const [30, 120, 360, 1440, 2880, 10080]) {
        final key = ValueKey('edu-sprint-duration-$expectedMinutes');
        await tester.ensureVisible(find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pump();
      }
      expect(choices.map((c) => c.minutes).toList(), [30, 120, 360, 1440, 2880, 10080]);
      expect(choices.every((c) => c.subject?.id == 'subj-math'), isTrue);

      // Switch to 0-question subject and verify clear empty-state notice + selectable duration.
      await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-subj-empty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-sprint-empty-notice')), findsOneWidget);
      expect(find.textContaining('「大学物理」暂无已拆出题目'), findsOneWidget);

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
      expect(find.byKey(const ValueKey('edu-sprint-empty-notice')), findsOneWidget);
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
        }
      }
      await tester.binding.setSurfaceSize(null);
    });
  });
}
