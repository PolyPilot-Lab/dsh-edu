import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/edu/edu_pending_retest.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/edu/edu_native_retest.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Shelf extends EduBookshelfNotifier {
  @override
  EduBookshelfState build() => const EduBookshelfState(
    books: [
      EduSubjectBook(
        id: 'math',
        name: '高数',
        ledgerSubject: '数学',
        updatedAt: '2026-12-30',
        materials: [
          EduMaterialRecord(
            id: 'paper',
            fileName: '练习.csv',
            format: 'csv',
            importedAt: '2026-12-30',
            pages: [EduSourcePageRecord(pageNumber: 1, text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析')],
          ),
        ],
      ),
    ],
  );
}

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

void main() {
  final now = DateTime.utc(2027, 1, 2);
  late File file;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('native-retest-');
    addTearDown(() => dir.deleteSync(recursive: true));
    file = File('${dir.path}/ledger.json');
  });
  StudyLedgerItem saved() => StudyLedger.parse(file.readAsStringSync()).items.single;

  Future<void> tap(WidgetTester tester, Key key) async {
    final target = find.byKey(key);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await pumpFrames(tester);
  }

  Future<ProviderContainer> open(WidgetTester tester, {bool seen = false, bool due = true}) async {
    file.writeAsStringSync(
      jsonEncode({
        'v': 1,
        'items': [
          {
            'key': '数学/练习.csv·第1题',
            'sessionId': 'original',
            'status': due ? 'independent_pass' : 'unattempted',
            if (due) 'nextReviewAt': now.toIso8601String(),
            'updatedAt': '2027-01-01',
            'sourceRef': '参考答案：5',
            'seenAnswer': seen,
          },
        ],
      }),
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduBookshelfDrawerHost(now: now, onClose: () {}),
        ),
        overrides: [
          ...ChatHarness(connected: false, session: 'other').overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduBookshelfProvider.overrideWith(_Shelf.new),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardSnapshotsProvider.overrideWith((_) async => []),
        ],
      ),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
    await tap(tester, const ValueKey('edu-drawer-tab-pending'));
    await tap(tester, const ValueKey('edu-pending-retest-math'));
    return container;
  }

  for (final answer in [null, '4', '5']) {
    testWidgets('verdict $answer survives immediate close without changing the owning chat', (tester) async {
      await open(tester);
      expect(find.text('请计算 2 加 3 的结果？'), findsOneWidget);
      if (answer == null) {
        await tap(tester, EduMicroRetestSheet.revealButtonKey);
      } else {
        await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), answer);
        await tap(tester, EduMicroRetestSheet.submitButtonKey);
      }
      await tester.tap(find.byTooltip('关闭微复测'));
      await pumpFrames(tester);
      expect(saved().sessionId, 'original');
      expect(saved().reviewStage, answer == '5' ? 1 : 0);
      expect(saved().seenAnswer, answer != '5');
      expect(saved().status, answer == '5' ? StudyItemStatus.independentPass : StudyItemStatus.needsReview);
      expect(saved().nextReviewAt, answer == '5' ? '2027-01-05T00:00:00.000Z' : null);
    });
  }

  testWidgets('a subject with only unattempted work opens a native retest without drafting', (tester) async {
    final container = await open(tester, due: false);
    expect(find.byType(EduMicroRetestSheet), findsOneWidget);
    expect(find.text('请计算 2 加 3 的结果？'), findsOneWidget);
    expect(container.read(composeInboxProvider), isEmpty);
    await tester.tap(find.byTooltip('关闭微复测'));
    await pumpFrames(tester);
    expect(find.text('开始本科目复测'), findsOneWidget);
    expect(saved().status, StudyItemStatus.unattempted);
  });

  testWidgets('exposed cards cannot replay the original or insert prompts', (tester) async {
    final container = await open(tester, seen: true);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(find.text('暂无可直接复测的原题'), findsOneWidget);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(saved().seenAnswer, isTrue);
  });

  testWidgets('a switch during lock contention retires feedback and the pending write', (tester) async {
    final container = await open(tester);
    expect(find.textContaining('参考答案：5'), findsNothing);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('busy');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    container.read(currentSessionProvider.notifier).select('next');
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.readAsStringSync(), before);
  });

  testWidgets('a failed write blocks the solution and permits retry', (tester) async {
    await open(tester);
    final before = file.readAsStringSync();
    file.writeAsStringSync('broken');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(find.textContaining('记录未保存'), findsOneWidget);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.readAsStringSync(), 'broken');
    file.writeAsStringSync(before);
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(saved().seenAnswer, isTrue);
  });

  testWidgets('closing while the ledger lock is held cancels a pending reveal', (tester) async {
    await open(tester);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('busy');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    await tester.tap(find.byTooltip('关闭微复测'));
    await pumpFrames(tester);
    lock.deleteSync();
    await pumpFrames(tester);
    expect(file.readAsStringSync(), before);
  });

  group('objective grading, oracle safety, sibling exposure, and multi-item queue', () {
    test('verifyMicroRetestAnswer normalizes lowercase choices, prefixes, and boolean synonyms', () {
      for (final letter in const ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']) {
        final expected = letter.toUpperCase();
        expect(verifyMicroRetestAnswer(expected, letter).isCorrect, isTrue, reason: letter);
        expect(verifyMicroRetestAnswer(expected, '选$letter').isCorrect, isTrue, reason: '选$letter');
        expect(verifyMicroRetestAnswer(expected, '($letter)').isCorrect, isTrue, reason: '($letter)');
        expect(verifyMicroRetestAnswer(expected, '（$expected）').isCorrect, isTrue, reason: '（$expected）');
      }
      expect(verifyMicroRetestAnswer('B', 'a').isCorrect, isFalse);
      // Lowercase Euler constant `e` still evaluates via math equivalence.
      expect(verifyMicroRetestAnswer('e', 'exp(1)').isCorrect, isTrue);
      expect(verifyMicroRetestAnswer('E', 'exp(1)').isCorrect, isFalse);

      for (final truthy in const ['对', '正确', '√', '✓', 'true', 'True', '是', '对。']) {
        expect(verifyMicroRetestAnswer('√', truthy).isCorrect, isTrue, reason: truthy);
        expect(verifyMicroRetestAnswer('正确', truthy).isCorrect, isTrue, reason: truthy);
        expect(verifyMicroRetestAnswer('×', truthy).isCorrect, isFalse, reason: truthy);
      }
      for (final falsy in const ['错', '错误', '×', '✗', 'false', 'False', '否', '错。']) {
        expect(verifyMicroRetestAnswer('×', falsy).isCorrect, isTrue, reason: falsy);
        expect(verifyMicroRetestAnswer('错误', falsy).isCorrect, isTrue, reason: falsy);
        expect(verifyMicroRetestAnswer('√', falsy).isCorrect, isFalse, reason: falsy);
      }

      // Rational equivalence with trailing Chinese period still passes while 5! != 5.
      expect(verifyMicroRetestAnswer('3/8', '37.5%。').isCorrect, isTrue);
      expect(verifyMicroRetestAnswer('5', '5!').isCorrect, isFalse);
    });

    test('eduPendingRetestCards enforces exposure, ambiguity, inline answers, and flash pacing', () {
      const choicePaper = EduMaterialRecord(
        id: 'm1',
        fileName: '选填卷.txt',
        format: 'txt',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '1. 下列哪项等于 4？\nA. 1+1\nB. 2+2\nC. 3+3\nD. 4+4\n答案：B',
          ),
        ],
      );
      const spoiledTablePaper = EduMaterialRecord(
        id: 'm1-spoiled',
        fileName: '表内泄底.csv',
        format: 'csv',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '题目,A,B,答案\n下列正确（答案：B）？,错,对,B',
          ),
        ],
      );
      const duplicatePaper = EduMaterialRecord(
        id: 'm2',
        fileName: '重复卷.txt',
        format: 'txt',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '1. 下列哪项等于 4？\nA. 1+1\nB. 2+2\nC. 3+3\nD. 4+4\n答案：B',
          ),
        ],
      );
      final qChoice = eduQuestionsFromRecord(choicePaper).single;
      final qSpoiled = eduQuestionsFromRecord(spoiledTablePaper).single;
      final key1 = eduLedgerKeyForQuestion(subject: '数学', question: qChoice);
      final keySpoiled = eduLedgerKeyForQuestion(subject: '数学', question: qSpoiled);
      final keyDup = eduLedgerKeyForQuestion(subject: '数学', question: eduQuestionsFromRecord(duplicatePaper).first);

      // Inline parenthesized answer in a CSV prompt column is excluded from retest cards.
      expect(hasParenthesizedInlineAnswer(qSpoiled), isTrue);

      final shelf = EduBookshelfState(
        books: [
          EduSubjectBook(
            id: 'math',
            name: '数学',
            updatedAt: '2026-12-30',
            materials: const [choicePaper, spoiledTablePaper],
          ),
          EduSubjectBook(
            id: 'archived',
            name: '旧数学',
            ledgerSubject: '数学',
            updatedAt: '2026-12-30',
            archived: true,
            materials: const [duplicatePaper],
          ),
        ],
      );

      final item1 = StudyLedgerItem(
        key: key1,
        subject: '数学',
        title: 't1',
        sessionId: 's1',
        status: StudyItemStatus.independentPass,
        assisted: false,
        nextReviewAt: now.toIso8601String(),
        updatedAt: '2027-01-01',
      );
      final itemSpoiled = StudyLedgerItem(
        key: keySpoiled,
        subject: '数学',
        title: 't2',
        sessionId: 's1',
        status: StudyItemStatus.independentPass,
        assisted: false,
        nextReviewAt: now.toIso8601String(),
        updatedAt: '2027-01-01',
      );
      final cleanCards = eduPendingRetestCards(
        bookshelf: shelf,
        ledger: StudyLedger(items: [item1, itemSpoiled]),
        targets: [item1, itemSpoiled],
      );
      expect(cleanCards.keys, [key1]);
      expect(cleanCards[key1]!.card.estimatedSeconds, lessThanOrEqualTo(45));
      expect(cleanCards[key1]!.samePromptKeys, containsAll([key1, keyDup]));

      // Archived exposure for the same stem taints the active copy too.
      final archivedExposed = StudyLedgerItem(
        key: keyDup,
        subject: '数学',
        title: 'dup',
        sessionId: 's0',
        status: StudyItemStatus.viewed,
        assisted: false,
        seenAnswer: true,
        updatedAt: '2027-01-01',
      );
      final taintedCards = eduPendingRetestCards(
        bookshelf: shelf,
        ledger: StudyLedger(items: [item1, archivedExposed]),
        targets: [item1],
      );
      expect(taintedCards, isEmpty);
    });

    testWidgets('native retest accepts lowercase choice, choice prefix, and boolean synonyms', (tester) async {
      const choicePaper = EduMaterialRecord(
        id: 'choice-mat',
        fileName: '选判卷.txt',
        format: 'txt',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text:
                '1. 下列哪项等于 4？\nA. 1+1\nB. 2+2\nC. 3+3\nD. 4+4\n答案：B\n'
                '2. 任意闭区间连续函数必有界，对吗？\n答案：√',
          ),
        ],
      );
      final qs = eduQuestionsFromRecord(choicePaper);
      final choiceKey = eduLedgerKeyForQuestion(subject: '数学', question: qs[0]);
      final boolKey = eduLedgerKeyForQuestion(subject: '数学', question: qs[1]);

      for (final scenario in [
        (key: choiceKey, input: 'b', expectPass: true),
        (key: choiceKey, input: '选b', expectPass: true),
        (key: boolKey, input: '对', expectPass: true),
        (key: boolKey, input: 'true', expectPass: true),
        (key: boolKey, input: '错', expectPass: false),
      ]) {
        file.writeAsStringSync(
          jsonEncode({
            'v': 1,
            'items': [
              {
                'key': scenario.key,
                'sessionId': 'orig',
                'status': 'independent_pass',
                'nextReviewAt': now.toIso8601String(),
                'updatedAt': '2027-01-01',
                'seenAnswer': false,
              },
            ],
          }),
        );
        late WidgetRef capturedRef;
        late BuildContext capturedCtx;
        await tester.pumpWidget(
          KeyedSubtree(
            key: UniqueKey(),
            child: testApp(
              Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  capturedCtx = context;
                  ref.watch(studyLedgerProvider);
                  return const Scaffold(body: Text('host'));
                },
              ),
              overrides: [
                ...ChatHarness(connected: false, session: 'other').overrides,
                studyLedgerFileProvider.overrideWith((_) => file),
                eduBookshelfProvider.overrideWith(
                  () => _FixedShelf(
                    EduBookshelfState(
                      books: [
                        EduSubjectBook(
                          id: 'math',
                          name: '数学',
                          updatedAt: '2026-12-30',
                          materials: const [choicePaper],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await pumpFrames(tester);
        final ledger = await ProviderScope.containerOf(capturedCtx).read(studyLedgerProvider.future);
        final modal = showNativeLedgerRetest(capturedCtx, capturedRef, ledger.items, now: now);
        await pumpFrames(tester);

        await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), scenario.input);
        await tap(tester, EduMicroRetestSheet.submitButtonKey);
        await tester.tap(find.byTooltip('关闭微复测'));
        await pumpFrames(tester);
        await modal;

        final record = saved();
        expect(
          record.status,
          scenario.expectPass ? StudyItemStatus.independentPass : StudyItemStatus.needsReview,
          reason: '${scenario.key} -> ${scenario.input}',
        );
        expect(record.seenAnswer, !scenario.expectPass, reason: '${scenario.key} -> ${scenario.input}');
      }
    });

    testWidgets('invalid formats (out-of-range choice or factorial) reject uniformly without an oracle leak', (
      tester,
    ) async {
      await open(tester);
      final before = file.readAsStringSync();
      // For numeric key `5`, both `5!` and `4!` must be rejected uniformly with
      // the format hint without modifying ledger.json or revealing the answer.
      for (final probe in const ['5!', '4!', '不知道']) {
        await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), probe);
        await tap(tester, EduMicroRetestSheet.submitButtonKey);
        expect(find.textContaining('暂时无法核验'), findsOneWidget, reason: probe);
        expect(find.textContaining('秘密解析'), findsNothing, reason: probe);
        expect(file.readAsStringSync(), before, reason: probe);
      }
      await tester.tap(find.byTooltip('关闭微复测'));
      await pumpFrames(tester);
    });

    testWidgets('failing or revealing propagates seenAnswer to same-prompt sibling ledger keys', (tester) async {
      const mat1 = EduMaterialRecord(
        id: 'p1',
        fileName: '卷一.csv',
        format: 'csv',
        importedAt: '2026-12-30',
        pages: [EduSourcePageRecord(pageNumber: 1, text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析')],
      );
      const mat2 = EduMaterialRecord(
        id: 'p2',
        fileName: '卷二.csv',
        format: 'csv',
        importedAt: '2026-12-30',
        pages: [EduSourcePageRecord(pageNumber: 1, text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析')],
      );
      final key1 = eduLedgerKeyForQuestion(subject: '数学', question: eduQuestionsFromRecord(mat1).single);
      final key2 = eduLedgerKeyForQuestion(subject: '数学', question: eduQuestionsFromRecord(mat2).single);

      file.writeAsStringSync(
        jsonEncode({
          'v': 1,
          'items': [
            {
              'key': key1,
              'sessionId': 's1',
              'status': 'independent_pass',
              'nextReviewAt': now.toIso8601String(),
              'updatedAt': '2027-01-01',
              'seenAnswer': false,
            },
            {
              'key': key2,
              'sessionId': 's2',
              'status': 'unattempted',
              'updatedAt': '2027-01-01',
              'seenAnswer': false,
            },
          ],
        }),
      );

      late WidgetRef capturedRef;
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              capturedCtx = context;
              ref.watch(studyLedgerProvider);
              return const Scaffold(body: Text('host'));
            },
          ),
          overrides: [
            ...ChatHarness(connected: false, session: 'other').overrides,
            studyLedgerFileProvider.overrideWith((_) => file),
            eduBookshelfProvider.overrideWith(
              () => _FixedShelf(
                EduBookshelfState(
                  books: [
                    EduSubjectBook(
                      id: 'math',
                      name: '数学',
                      updatedAt: '2026-12-30',
                      materials: const [mat1, mat2],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      await pumpFrames(tester);
      final container = ProviderScope.containerOf(capturedCtx);
      final ledger = await container.read(studyLedgerProvider.future);
      final modal = showNativeLedgerRetest(capturedCtx, capturedRef, [ledger.items.first], now: now);
      await pumpFrames(tester);

      await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), '4');
      await tap(tester, EduMicroRetestSheet.submitButtonKey);
      await tester.tap(find.byTooltip('关闭微复测'));
      await pumpFrames(tester);
      await modal;

      final after = StudyLedger.parse(file.readAsStringSync());
      final item1 = after.items.firstWhere((e) => e.key == key1);
      final item2 = after.items.firstWhere((e) => e.key == key2);
      expect(item1.seenAnswer, isTrue);
      expect(item1.status, StudyItemStatus.needsReview);
      expect(item2.seenAnswer, isTrue);
      expect(item2.status, StudyItemStatus.viewed);
      expect(item2.canRetestOriginal, isFalse);

      // Direct independent pass on the sibling key is now blocked.
      final blocked = await container.read(studyLedgerWriterProvider).recordIndependentPass(key: key2);
      expect(blocked.blocked, 'assisted_attempt');
    });

    testWidgets('multi-item due queue loads all 3 interleaved cards instead of truncating to 1', (tester) async {
      const mathMat = EduMaterialRecord(
        id: 'm-math',
        fileName: '高数.csv',
        format: 'csv',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '题目,答案\n计算 1 加 1？,2\n计算 3 加 4？,7',
          ),
        ],
      );
      const physMat = EduMaterialRecord(
        id: 'm-phys',
        fileName: '物理.csv',
        format: 'csv',
        importedAt: '2026-12-30',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '题目,答案\n光速约每秒多少万公里？,30',
          ),
        ],
      );
      final mathQs = eduQuestionsFromRecord(mathMat);
      final physQ = eduQuestionsFromRecord(physMat).single;
      final keys = [
        eduLedgerKeyForQuestion(subject: '高数', question: mathQs[0]),
        eduLedgerKeyForQuestion(subject: '高数', question: mathQs[1]),
        eduLedgerKeyForQuestion(subject: '物理', question: physQ),
      ];

      file.writeAsStringSync(
        jsonEncode({
          'v': 1,
          'items': [
            for (var i = 0; i < keys.length; i++)
              {
                'key': keys[i],
                'sessionId': 's$i',
                'status': 'independent_pass',
                'nextReviewAt': now.subtract(Duration(hours: 3 - i)).toIso8601String(),
                'updatedAt': '2027-01-01',
                'seenAnswer': false,
              },
          ],
        }),
      );

      late WidgetRef capturedRef;
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              capturedCtx = context;
              ref.watch(studyLedgerProvider);
              return const Scaffold(body: Text('host'));
            },
          ),
          overrides: [
            ...ChatHarness(connected: false, session: 'other').overrides,
            studyLedgerFileProvider.overrideWith((_) => file),
            eduBookshelfProvider.overrideWith(
              () => _FixedShelf(
                const EduBookshelfState(
                  books: [
                    EduSubjectBook(id: 'math', name: '高数', updatedAt: '2026-12-30', materials: [mathMat]),
                    EduSubjectBook(id: 'phys', name: '物理', updatedAt: '2026-12-30', materials: [physMat]),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      await pumpFrames(tester);
      final ledger = await ProviderScope.containerOf(capturedCtx).read(studyLedgerProvider.future);
      final modal = showNativeLedgerRetest(capturedCtx, capturedRef, ledger.items, now: now);
      await pumpFrames(tester);

      final sheet = tester.widget<EduMicroRetestSheet>(find.byType(EduMicroRetestSheet));
      expect(sheet.items, hasLength(3));
      // Subjects interleave across 高数 -> 物理 -> 高数.
      expect(sheet.items.map((c) => c.subject).toList(), ['高数', '物理', '高数']);

      await tester.tap(find.byTooltip('关闭微复测'));
      await pumpFrames(tester);
      await modal;
    });

    testWidgets('showNativeLedgerRetest still loads cards while studyLedgerProvider is AsyncLoading with previous data', (
      tester,
    ) async {
      file.writeAsStringSync(
        jsonEncode({
          'v': 1,
          'items': [
            {
              'key': '数学/练习.csv·第1题',
              'sessionId': 'original',
              'status': 'independent_pass',
              'nextReviewAt': now.toIso8601String(),
              'updatedAt': '2027-01-01',
              'seenAnswer': false,
            },
          ],
        }),
      );
      final refreshBlocker = Completer<File?>();
      var reads = 0;

      late WidgetRef capturedRef;
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              capturedCtx = context;
              ref.watch(studyLedgerProvider);
              return const Scaffold(body: Text('host'));
            },
          ),
          overrides: [
            ...ChatHarness(connected: false, session: 'other').overrides,
            studyLedgerFileProvider.overrideWith((ref) {
              ref.watch(studyLedgerRevisionProvider);
              reads++;
              return reads == 1 ? Future.value(file) : refreshBlocker.future;
            }),
            eduBookshelfProvider.overrideWith(_Shelf.new),
          ],
        ),
      );
      await pumpFrames(tester);
      final container = ProviderScope.containerOf(capturedCtx);
      final initialLedger = container.read(studyLedgerProvider).value!;
      // Trigger a refresh so studyLedgerProvider enters AsyncLoading while
      // preserving its previous value (.asData is null, .value is non-null).
      bumpStudyLedger(container);
      await tester.pump();
      expect(container.read(studyLedgerProvider).isLoading, isTrue);
      expect(container.read(studyLedgerProvider).asData, isNull);
      expect(container.read(studyLedgerProvider).value, isNotNull);

      final modal = showNativeLedgerRetest(capturedCtx, capturedRef, initialLedger.items, now: now);
      await pumpFrames(tester);

      expect(find.byType(EduMicroRetestSheet), findsOneWidget);
      expect(find.text('暂无可直接复测的原题'), findsNothing);

      await tester.tap(find.byTooltip('关闭微复测'));
      refreshBlocker.complete(file);
      await pumpFrames(tester);
      await modal;
    });
  });
}

class _FixedShelf extends EduBookshelfNotifier {
  _FixedShelf(this._state);

  final EduBookshelfState _state;

  @override
  EduBookshelfState build() => _state;
}
