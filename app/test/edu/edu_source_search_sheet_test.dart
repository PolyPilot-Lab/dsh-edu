import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_mastery_tier.dart';
import 'package:dsh_app/edu/edu_pending_retest.dart';
import 'package:dsh_app/edu/edu_source_redaction.dart';
import 'package:dsh_app/edu/edu_source_search.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_native_retest.dart';
import 'package:dsh_app/ui/edu/edu_source_search_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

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

      // Page 1 mentions 拉格朗日中值定理 in its visible prompt; Page 2 is parsed as
      // a definition card whose body is masked, so filename alone must not match Page 2.
      final hits = searchEduBookshelfSources(shelf, query: '拉格朗日');
      expect(hits, hasLength(1));
      expect(hits.single.book.id, 'math');
      expect(hits.single.pageNumber, 1);
      expect(hits.single.excerpt, contains('拉格朗日中值定理'));
      expect(hits.single.excerpt, isNot(contains('SecretAnswerToken998')));

      // Searching for masked answer text returns zero matches!
      final leaked = searchEduBookshelfSources(shelf, query: 'SecretAnswerToken998');
      expect(leaked, isEmpty);

      // Subject filtering isolates matches cleanly.
      final aiOnly = searchEduBookshelfSources(shelf, query: '扩散模型', subjectId: 'ai');
      expect(aiOnly, hasLength(1));
      expect(aiOnly.single.pageLabel, 'P.14');
      expect(aiOnly.single.pageNumber, 14);
      expect(searchEduBookshelfSources(shelf, query: '扩散模型', subjectId: 'math'), isEmpty);
    });

    test('standalone 答案 and numbered/section answer headers stay masked across blank lines and pages', () {
      final book = _sampleBookshelf().books.first;
      for (final header in const [
        '答案',
        '【答案】',
        '## 答案',
        '参考答案：(1) A',
        '参考答案：（1）x=2',
        '参考答案：第1题 A',
        '参考答案：1-5 ABCDE',
        '参考答案：一、选择题',
        '参考答案：A B C D',
        'Answer Key: (1) A',
      ]) {
        // Blank-line continuation on the same page.
        final samePageMaterial = book.materials.first.copyWith(
          pages: [
            EduSourcePageRecord(pageNumber: 1, text: '复习提纲\n$header\n\n(2) BlankSecretToken'),
          ],
        );
        final samePageView = redactMaterialPages(samePageMaterial.pages, const []);
        expect(samePageView.safePageText, isNot(contains('BlankSecretToken')), reason: header);
        final samePageShelf = EduBookshelfState(books: [book.copyWith(materials: [samePageMaterial])]);
        expect(searchEduBookshelfSources(samePageShelf, query: 'BlankSecretToken'), isEmpty, reason: header);

        // Multi-page continuation across page break.
        final multiPageMaterial = book.materials.first.copyWith(
          pages: [
            EduSourcePageRecord(pageNumber: 1, text: '复习提纲\n$header'),
            const EduSourcePageRecord(pageNumber: 2, text: '(2) PageBreakSecretToken'),
            const EduSourcePageRecord(pageNumber: 3, text: '2. 下一道题如何求导？'),
          ],
        );
        final multiPageView = redactMaterialPages(multiPageMaterial.pages, const []);
        expect(multiPageView.safePageText, isNot(contains('PageBreakSecretToken')), reason: header);
        expect(multiPageView.safePageText, contains('如何求导'), reason: header);
        final multiPageShelf = EduBookshelfState(books: [book.copyWith(materials: [multiPageMaterial])]);
        expect(searchEduBookshelfSources(multiPageShelf, query: 'PageBreakSecretToken'), isEmpty, reason: header);
        expect(searchEduBookshelfSources(multiPageShelf, query: '如何求导').single.pageNumber, 3, reason: header);
      }
    });

    test('inline answer blocks do not leak across blank lines or answer-page breaks', () {
      final book = _sampleBookshelf().books.first;
      // Blank-line separated multi-paragraph inline solution.
      const blankInlinePages = [
        EduSourcePageRecord(pageNumber: 1, text: '1. 求极限？\n解析：先做代换 u = x\n\n第二步得到 BlankInlineSecret'),
      ];
      final blankView = redactMaterialPages(blankInlinePages, const []);
      expect(blankView.safePageText, isNot(contains('BlankInlineSecret')));

      // Pure reference-answer page continuing onto Page 2 without a section header.
      const pureAnswerPages = [
        EduSourcePageRecord(pageNumber: 1, text: '解答：第一步 x = 1'),
        EduSourcePageRecord(pageNumber: 2, text: 'UnheadedPage2Secret'),
      ];
      final pureView = redactMaterialPages(pureAnswerPages, const []);
      expect(pureView.safePageText, isNot(contains('UnheadedPage2Secret')));

      // Mixed page ending in an inline solution followed by continuation step on Page 2.
      final continuationMat = book.materials.first.copyWith(
        pages: const [
          EduSourcePageRecord(pageNumber: 1, text: '1. 求极限？\n解析：先做代换 u = x'),
          EduSourcePageRecord(pageNumber: 2, text: '第二步得到 Page2StepSecret'),
        ],
      );
      final contShelf = EduBookshelfState(books: [book.copyWith(materials: [continuationMat])]);
      expect(searchEduBookshelfSources(contShelf, query: 'Page2StepSecret'), isEmpty);
    });

    test('CSV table prompts and non-split pages strip colon-less and bare parenthesized answers', () {
      final book = _sampleBookshelf().books.first;
      final csvMat = book.materials.first.copyWith(
        fileName: '选择题表.csv',
        format: 'csv',
        pages: const [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '题目,答案\n下列正确（答案：SecretInlineB）？,B\n另一题（ B ）？,B',
          ),
        ],
      );
      final csvQuestions = eduQuestionsFromRecord(csvMat);
      final csvView = redactMaterialPages(csvMat.pages, csvQuestions);
      expect(csvView.safePageText, isNot(contains('SecretInlineB')));
      expect(csvView.safePageText, isNot(contains('（ B ）')));
      final csvShelf = EduBookshelfState(books: [book.copyWith(materials: [csvMat])]);
      expect(searchEduBookshelfSources(csvShelf, query: 'SecretInlineB'), isEmpty);

      final rawMat = book.materials.first.copyWith(
        pages: const [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '计算题（答案 SecretSpaceAns）和 (ans SecretEng42)\n下列正确（ C ）？',
          ),
        ],
      );
      final rawView = redactMaterialPages(rawMat.pages, const []);
      expect(rawView.safePageText, isNot(contains('SecretSpaceAns')));
      expect(rawView.safePageText, isNot(contains('SecretEng42')));
      expect(rawView.safePageText, isNot(contains('（ C ）')));
      expect(rawView.maskedAnswer, contains('SecretSpaceAns'));
      expect(rawView.maskedAnswer, contains('SecretEng42'));
      final rawShelf = EduBookshelfState(books: [book.copyWith(materials: [rawMat])]);
      expect(searchEduBookshelfSources(rawShelf, query: 'SecretSpaceAns'), isEmpty);
      expect(searchEduBookshelfSources(rawShelf, query: 'SecretEng42'), isEmpty);
    });

    test('mixed lecture+question PDFs index non-question lecture pages while keeping answers hidden', () {
      final book = _sampleBookshelf().books.first;
      final mixedMat = book.materials.first.copyWith(
        fileName: '微积分讲义与习题.pdf',
        pages: const [
          EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '柯西中值定理适用于两个函数在闭区间连续且可导。'),
          EduSourcePageRecord(pageNumber: 2, label: 'P.2', text: '1. 计算 2+3？\n参考答案：SecretFive999'),
        ],
      );
      final shelf = EduBookshelfState(books: [book.copyWith(materials: [mixedMat])]);
      final lectureHits = searchEduBookshelfSources(shelf, query: '柯西中值定理');
      expect(lectureHits, hasLength(1));
      expect(lectureHits.single.pageNumber, 1);
      final questionHits = searchEduBookshelfSources(shelf, query: '2+3');
      expect(questionHits, hasLength(1));
      expect(questionHits.single.pageNumber, 2);
      expect(searchEduBookshelfSources(shelf, query: 'SecretFive999'), isEmpty);
    });

    test('rewritten page labels (第 N 页 / 工作表) remain searchable with resolved pageNumber', () {
      final book = _sampleBookshelf().books.first;
      final pageHeaderMat = book.materials.first.copyWith(
        id: 'm-header',
        fileName: '真题.txt',
        pages: const [
          EduSourcePageRecord(pageNumber: 1, text: '--- 第 1 页 ---\n1. 求极限的常用方法？\n答案：洛必达'),
        ],
      );
      final sheetMat = book.materials.first.copyWith(
        id: 'm-sheet',
        fileName: '题库.xlsx',
        format: 'xlsx',
        pages: const [
          EduSourcePageRecord(pageNumber: 1, text: '工作表 · Sheet1\n题目,答案\n请计算矩阵特征值？,SecretEigen7'),
        ],
      );
      final shelf = EduBookshelfState(books: [book.copyWith(materials: [pageHeaderMat, sheetMat])]);
      final headerHits = searchEduBookshelfSources(shelf, query: '求极限');
      expect(headerHits, hasLength(1));
      expect(headerHits.single.pageNumber, 1);
      expect(headerHits.single.pageLabel, '第 1 页');

      final sheetHits = searchEduBookshelfSources(shelf, query: '特征值');
      expect(sheetHits, hasLength(1));
      expect(sheetHits.single.pageLabel, '工作表 · Sheet1');
      expect(sheetHits.single.pageNumber, 1);
      expect(searchEduBookshelfSources(shelf, query: 'SecretEigen7'), isEmpty);
    });

    test('subject/title metadata query does not flood the 40-hit cap from one 50-page PDF', () {
      final book = _sampleBookshelf().books.first;
      final fiftyPagePdf = book.materials.first.copyWith(
        id: 'big-pdf',
        fileName: '高等数学讲义合集.pdf',
        pages: [
          for (var i = 1; i <= 50; i++)
            EduSourcePageRecord(pageNumber: i, label: 'P.$i', text: '第 $i 节微积分例题与推导'),
        ],
      );
      final secondFile = book.materials.first.copyWith(
        id: 'second-pdf',
        fileName: '补充笔记.pdf',
        pages: const [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '考前重点公式整理')],
      );
      final shelf = EduBookshelfState(books: [book.copyWith(materials: [fiftyPagePdf, secondFile])]);
      final hits = searchEduBookshelfSources(shelf, query: '高等数学');
      expect(hits, hasLength(2));
      expect({for (final h in hits) h.material.id}, {'big-pdf', 'second-pdf'});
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

    testWidgets('showEduMaterialSourceViewer jumps to targetPageNumber and blocks cross-host recordView', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('source-viewer-host-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final hostAFile = File('${dir.path}/ledger-a.json');
      final hostBFile = File('${dir.path}/ledger-b.json');

      const hostA = HostRef.local;
      const hostB = HostRef.ssh('remote-b');
      final book = _sampleBookshelf().books.first;
      final multiPage = book.materials.first.copyWith(
        fileName: '三页讲义.pdf',
        pages: const [
          EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '第一页导论内容'),
          EduSourcePageRecord(pageNumber: 2, label: 'P.2', text: '第二页过渡内容'),
          EduSourcePageRecord(pageNumber: 3, label: 'P.3', text: '第三页目标定理证明\n参考答案：SecretTargetAns'),
        ],
      );

      late WidgetRef capturedRef;
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              capturedCtx = context;
              return const Scaffold(body: Text('host'));
            },
          ),
          overrides: [
            ...ChatHarness(connected: false).overrides,
            activeHostProvider.overrideWith(() => _MutableHost(hostA)),
            studyLedgerFileProvider.overrideWith((ref) {
              return ref.watch(activeHostProvider) == hostA ? hostAFile : hostBFile;
            }),
          ],
        ),
      );
      await pumpFrames(tester);

      final future = showEduMaterialSourceViewer(
        capturedCtx,
        capturedRef,
        book,
        multiPage,
        highlightQuery: '目标定理',
        targetPageNumber: 3,
        targetPageLabel: 'P.3',
      );
      await pumpFrames(tester);

      // Viewer focuses Page 3 directly instead of showing Page 1.
      expect(find.textContaining('P.3'), findsWidgets);
      expect(find.textContaining('第三页目标定理证明'), findsOneWidget);
      expect(find.textContaining('第一页导论内容'), findsNothing);
      expect(find.textContaining('SecretTargetAns'), findsNothing);

      // Switching hosts before revealing blocks writing into Host B's ledger.
      final container = ProviderScope.containerOf(capturedCtx);
      (container.read(activeHostProvider.notifier) as _MutableHost).setHost(hostB);
      await pumpFrames(tester);

      final revealBtn = find.text('查看原卷参考答案（记为已看）');
      await tester.ensureVisible(revealBtn);
      await tester.tap(revealBtn);
      await pumpFrames(tester);

      expect(hostBFile.existsSync(), isFalse);
      expect(find.textContaining('SecretTargetAns'), findsNothing);

      Navigator.of(capturedCtx).pop();
      await pumpFrames(tester);
      await future;
    });

    testWidgets('EduSourceSearchSheet handles 320x640 phone + 280dp keyboard + 1.3x scale without overflow', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildDarkTheme().copyWith(
            bottomSheetTheme: const BottomSheetThemeData(showDragHandle: true),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: const Size(320, 640),
              viewInsets: const EdgeInsets.only(bottom: 280),
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const Scaffold(body: Text('phone-host')),
        ),
      );
      await tester.pumpAndSettle();

      final ctx = tester.element(find.text('phone-host'));
      final sheetFuture = showEduSourceSearchSheet(
        ctx,
        bookshelf: _sampleBookshelf(),
        onImportMaterial: () {},
        onOpenHit: (_, _) async {},
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('edu-source-search-sheet')), findsOneWidget);
      final padding = tester.widget<AnimatedPadding>(
        find.ancestor(of: find.byType(EduSourceSearchSheet), matching: find.byType(AnimatedPadding)).first,
      );
      expect(padding.padding, const EdgeInsets.only(bottom: 280));
      // showDragHandle: false suppresses Material 3's extra drag handle.
      expect(find.bySemanticsLabel('Drag Handle'), findsNothing);

      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();
      await sheetFuture;
    });

    testWidgets('EduBookshelfFocusSubjectNotifier consumes once across phone drawer remount and clears on host switch', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const hostA = HostRef.local;
      const hostB = HostRef.ssh('remote-b');
      final showDrawer = ValueNotifier<bool>(false);
      addTearDown(showDrawer.dispose);

      await tester.pumpWidget(
        testApp(
          ValueListenableBuilder<bool>(
            valueListenable: showDrawer,
            builder: (_, open, _) => Scaffold(
              body: open ? EduBookshelfDrawerHost(onClose: () {}) : const Text('closed'),
            ),
          ),
          overrides: [
            ...ChatHarness(connected: false).overrides,
            activeHostProvider.overrideWith(() => _MutableHost(hostA)),
            eduBookshelfProvider.overrideWith(_TwoBookShelf.new),
            studyLedgerProvider.overrideWith((_) async => StudyLedger.empty),
            workspacesProvider.overrideWith(_EmptyWorkspaces.new),
            eduBoardSnapshotsProvider.overrideWith((_) async => []),
          ],
        ),
      );
      await pumpFrames(tester);

      final container = ProviderScope.containerOf(tester.element(find.text('closed')));
      container.read(eduBookshelfFocusSubjectProvider.notifier).focus('ai');

      // First drawer open consumes the one-shot focus and expands only 'ai'.
      showDrawer.value = true;
      await pumpFrames(tester);
      expect(container.read(eduBookshelfFocusSubjectProvider)?.consumed, isTrue);
      expect(find.text('第4章-生成式人工智能.pdf'), findsOneWidget);

      // Closing and reopening the phone drawer must NOT re-force 'ai' over default activeSubjectId ('math').
      showDrawer.value = false;
      await pumpFrames(tester);
      showDrawer.value = true;
      await pumpFrames(tester);
      expect(find.text('第3章-拉格朗日中值定理.pdf'), findsOneWidget);

      // Switching hosts clears the focus provider completely.
      (container.read(activeHostProvider.notifier) as _MutableHost).setHost(hostB);
      await pumpFrames(tester);
      expect(container.read(eduBookshelfFocusSubjectProvider), isNull);
    });
  });
}

class _MutableHost extends ActiveHostController {
  _MutableHost(this._initial);

  final HostRef _initial;

  @override
  HostRef build() => _initial;

  void setHost(HostRef next) => state = next;
}

class _TwoBookShelf extends EduBookshelfNotifier {
  @override
  EduBookshelfState build() => _sampleBookshelf().copyWith(activeSubjectId: 'math');
}

class _EmptyWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}
