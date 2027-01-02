import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/common/edge_fade.dart';
import 'package:dsh_app/ui/edu/edu_sprint_setup_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
