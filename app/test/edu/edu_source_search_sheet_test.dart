import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_mastery_tier.dart';
import 'package:dsh_app/edu/edu_pending_retest.dart';
import 'package:dsh_app/edu/edu_source_search.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_source_search_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EduBookshelfState _sampleBookshelf() => const EduBookshelfState(
  books: [
    EduSubjectBook(
      id: 'math',
      name: '高等数学',
      accentIndex: 0,
      updatedAt: '2026-09-10T00:00:00.000Z',
      materials: [
        EduMaterialRecord(
          id: 'mat-1',
          fileName: '第3章-拉格朗日中值定理.pdf',
          format: 'pdf',
          importedAt: '2026-09-10T00:00:00.000Z',
          pages: [
            EduSourcePageRecord(
              pageNumber: 1,
              label: 'P.1',
              text: '拉格朗日中值定理：若函数 f(x) 在闭区间 [a,b] 上连续，在开区间 (a,b) 内可导。\n参考答案：SecretAnswerToken998',
            ),
            EduSourcePageRecord(
              pageNumber: 2,
              label: 'P.2',
              text: '罗尔定理是拉格朗日中值定理的特例，满足 f(a)=f(b)。',
            ),
          ],
        ),
      ],
    ),
    EduSubjectBook(
      id: 'ai',
      name: '人工智能',
      accentIndex: 1,
      updatedAt: '2026-09-12T00:00:00.000Z',
      materials: [
        EduMaterialRecord(
          id: 'mat-2',
          fileName: '第4章-生成式人工智能.pdf',
          format: 'pdf',
          importedAt: '2026-09-12T00:00:00.000Z',
          pages: [
            EduSourcePageRecord(
              pageNumber: 14,
              label: 'P.14',
              text: '扩散模型通过前向加噪和反向去噪逐步生成样本。',
            ),
          ],
        ),
      ],
    ),
  ],
);

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: buildDarkTheme(),
  home: Scaffold(body: child),
);

void main() {
  group('Offline source search & answer redaction', () {
    test('a numbered answer key can start on the heading line and continue across pages', () {
      final book = _sampleBookshelf().books.first;
      final material = book.materials.first.copyWith(pages: const [
        EduSourcePageRecord(pageNumber: 1, text: '参考答案：1. A'),
        EduSourcePageRecord(pageNumber: 2, text: '2. HiddenContinuationToken'),
      ]);
      final shelf = EduBookshelfState(books: [book.copyWith(materials: [material])]);
      expect(searchEduBookshelfSources(shelf, query: 'HiddenContinuationToken'), isEmpty);
      expect(searchEduBookshelfSources(shelf).single.excerpt, isNot(contains('HiddenContinuationToken')));
    });

    test('answer sections stay masked on continuation pages, including metadata hits', () {
      final book = _sampleBookshelf().books.first;
      final material = book.materials.first.copyWith(pages: const [
        EduSourcePageRecord(pageNumber: 1, text: '复习提纲\n参考答案'),
        EduSourcePageRecord(pageNumber: 2, text: 'HiddenContinuationToken'),
        EduSourcePageRecord(pageNumber: 3, text: '2. 下一道题如何求导？'),
      ]);
      final shelf = EduBookshelfState(books: [book.copyWith(materials: [material])]);
      expect(searchEduBookshelfSources(shelf, query: 'HiddenContinuationToken'), isEmpty);
      final hits = searchEduBookshelfSources(shelf, query: '高等数学');
      expect(hits.any((hit) => hit.excerpt.contains('HiddenContinuationToken')), isFalse);
      expect(searchEduBookshelfSources(shelf, query: '如何求导').single.pageNumber, 3);
    });

    test('resume does not substitute another subject or a partial filename', () {
      final shelf = _sampleBookshelf();
      for (final source in ['第4章-生成式人工智能.pdf', '中值定理.pdf']) {
        final item = StudyLedgerItem.fromJson({'key': '高等数学/复习', 'source': source})!;
        expect(findMatchingMaterialForLedgerItem(shelf, item), isNull);
      }
    });

    test('searches redacted pages offline and never matches or leaks masked answers', () {
      final shelf = _sampleBookshelf();

      final hits = searchEduBookshelfSources(shelf, query: '拉格朗日');
      expect(hits, hasLength(2));
      expect(hits.first.book.id, 'math');
      expect(hits.first.excerpt, contains('拉格朗日中值定理'));
      expect(hits.first.excerpt, isNot(contains('SecretAnswerToken998')));

      // Searching for masked answer text returns zero matches!
      final leaked = searchEduBookshelfSources(shelf, query: 'SecretAnswerToken998');
      expect(leaked, isEmpty);

      // Subject filtering isolates matches cleanly.
      final aiOnly = searchEduBookshelfSources(shelf, query: '扩散模型', subjectId: 'ai');
      expect(aiOnly, hasLength(1));
      expect(aiOnly.single.pageLabel, 'P.14');
      expect(searchEduBookshelfSources(shelf, query: '扩散模型', subjectId: 'math'), isEmpty);
    });

    test('resume can locate the original without reusing an assisted question as a closed-book card', () {
      final shelf = _sampleBookshelf();
      final item = StudyLedgerItem(
        key: '人工智能/第4章-生成式人工智能.pdf·第1题',
        subject: '人工智能',
        title: '第4章-生成式人工智能.pdf·第1题',
        sessionId: '',
        status: StudyItemStatus.assistedOrGap,
        assisted: true,
        source: '第4章-生成式人工智能.pdf',
        sourceRef: 'P.14',
        updatedAt: '2026-09-12T00:00:00.000Z',
      );
      final matched = findMatchingMaterialForLedgerItem(shelf, item);
      expect(matched, isNotNull);
      expect(matched!.book.id, 'ai');
      expect(matched.material.id, 'mat-2');

      final cards = eduPendingRetestCards(ledger: StudyLedger(items: [item]), targets: [item], bookshelf: shelf);
      expect(cards, isEmpty);
    });

    test('composeEduOutgoingMessage keeps stepHintOnly in model-only <dsh-note>', () {
      final composed = composeEduOutgoingMessage('这道不定积分怎么换元？', stepHintOnly: true);
      expect(hasEduStepHintOnlyNote(composed), isTrue);
      expect(withoutAppNotes(composed), '这道不定积分怎么换元？');
    });
  });

  group('EduSourceSearchSheet & EduStudyDesk native zero-prompt wiring', () {
    testWidgets('a ledger-only subject expands on the first drawer build', (tester) async {
      final item = StudyLedgerItem.fromJson({'key': '数学/练习题'})!;
      final chips = buildEduDeskSubjectsForTest(EduBookshelfState.empty, StudyLedger(items: [item]), DateTime(2027));
      expect(chips.single.id, 'ledger-数学');
      await tester.pumpWidget(_wrap(EduBookshelfDrawerBody(
        subjects: [EduDrawerSubjectGroup(id: 'ledger-数学', name: '数学', ledgerItems: [item])],
        chatsFallback: const SizedBox.shrink(),
        initialExpandedSubjectIds: const {},
        focusedSubjectId: chips.single.id,
        focusedSubjectSeq: 1,
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-ledger-item-数学/练习题')), findsOneWidget);
    });

    testWidgets('opening a result removes the search route before showing the viewer', (tester) async {
      await tester.pumpWidget(_wrap(const Text('desk')));
      final context = tester.element(find.text('desk'));
      final search = showEduSourceSearchSheet(
        context,
        bookshelf: _sampleBookshelf(),
        onImportMaterial: () {},
        onOpenHit: (_, _) => showDialog<void>(context: context, builder: (_) => const Dialog(child: Text('viewer'))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-source-hit-0')));
      await tester.pumpAndSettle();
      expect(find.text('viewer'), findsOneWidget);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(find.byType(EduSourceSearchSheet), findsNothing);
      await search;
    });

    testWidgets('EduSourceSearchSheet filters offline and invokes onOpenHit without any chat prompt', (tester) async {
      EduSourceSearchHit? openedHit;
      String? openedQuery;

      await tester.pumpWidget(
        _wrap(
          EduSourceSearchSheet(
            bookshelf: _sampleBookshelf(),
            onClose: () {},
            onImportMaterial: () {},
            onOpenHit: (hit, query) async {
              openedHit = hit;
              openedQuery = query;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Empty query shows recent imported materials immediately.
      expect(find.text('第3章-拉格朗日中值定理.pdf'), findsOneWidget);
      expect(find.text('第4章-生成式人工智能.pdf'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('edu-source-search-input')), '扩散模型');
      await tester.pumpAndSettle();
      expect(find.text('第4章-生成式人工智能.pdf'), findsOneWidget);
      expect(find.text('第3章-拉格朗日中值定理.pdf'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-source-hit-0')));
      await tester.pumpAndSettle();
      expect(openedHit?.material.id, 'mat-2');
      expect(openedQuery, '扩散模型');
    });

    testWidgets('EduSourceSearchSheet empty state surfaces direct 导入资料 action', (tester) async {
      var imported = 0;
      await tester.pumpWidget(
        _wrap(
          EduSourceSearchSheet(
            bookshelf: EduBookshelfState.empty,
            onClose: () {},
            onImportMaterial: () => imported++,
            onOpenHit: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('书架里还没有讲义或试卷'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-source-search-import')));
      await tester.pumpAndSettle();
      expect(imported, 1);
    });

    testWidgets('EduStudyDesk routes 解题提示 / 查找讲义原文 / 考前复习 to native callbacks with zero prompt dumps', (
      tester,
    ) async {
      var hintToggles = 0;
      var sourceOpens = 0;
      var sprintOpens = 0;
      var promptDumps = 0;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1024, 768), disableAnimations: true),
          child: _wrap(
            EduStudyDesk(
              connected: true,
              subjects: const [EduDeskSubjectChip(id: 'math', name: '数学', materialCount: 1)],
              onToggleStepHint: () => hintToggles++,
              onSearchSource: () => sourceOpens++,
              onStartSprint: () => sprintOpens++,
              onQuickPrompt: (_) => promptDumps++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EduStudyDesk.starterHintKey));
      await tester.tap(find.byKey(EduStudyDesk.starterSourceKey));
      await tester.tap(find.byKey(EduStudyDesk.starterSprintKey));
      await tester.pumpAndSettle();

      expect(hintToggles, 1);
      expect(sourceOpens, 1);
      expect(sprintOpens, 1);
      expect(promptDumps, 0);
    });
  });
}
