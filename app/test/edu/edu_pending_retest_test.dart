import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/edu/edu_pending_retest.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _key = '数学/练习.csv·第1题';
const _start = ValueKey('edu-pending-micro-retest-cta');
final _now = DateTime.utc(2027, 1, 2);

const _paper = EduMaterialRecord(
  id: 'paper',
  fileName: '练习.csv',
  format: 'csv',
  importedAt: '2026-12-31',
  pages: [
    EduSourcePageRecord(
      pageNumber: 1,
      text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析\n简述什么是集合？,元素组成的整体,秘密要点\n请计算 4 加 5 的结果？,,',
    ),
  ],
);

const _shelf = EduBookshelfState(
  books: [
    EduSubjectBook(id: 'book', name: '高数', ledgerSubject: '数学', updatedAt: '2026-12-31', materials: [_paper]),
    EduSubjectBook(id: 'archived', name: '归档', ledgerSubject: '旧名', updatedAt: '2026-12-31', archived: true),
  ],
);

class _Shelf extends EduBookshelfNotifier {
  _Shelf([this.initial = _shelf]);

  final EduBookshelfState initial;

  @override
  EduBookshelfState build() => initial;

  void replace(EduBookshelfState next) => state = next;
}

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

Map<String, Object> _row({String key = _key, String status = 'unattempted', bool due = false}) => {
  'key': key,
  'sessionId': 'original',
  'status': status,
  'updatedAt': '2027-01-01T00:00:00.000Z',
  'note': '备注泄底',
  'sourceRef': '来源泄底',
  'mistake': '错因泄底',
  if (due) 'nextReviewAt': _now.toIso8601String(),
};

Future<void> _tap(WidgetTester tester, Key key) async {
  final button = find.byKey(key);
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await pumpFrames(tester);
}

Future<void> _submit(WidgetTester tester, String answer) async {
  await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), answer);
  await _tap(tester, EduMicroRetestSheet.submitButtonKey);
}

void main() {
  late Directory temp;
  late File file;
  late StudyLedgerLocalWriter writer;
  late String hostScope;
  setUp(() {
    hostScope = 'original';
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('pending-retest-');
    file = File('${temp.path}/ledger.json');
    writer = StudyLedgerLocalWriter.forFile(resolveFile: () async => file);
  });
  tearDown(() => temp.deleteSync(recursive: true));

  StudyLedger read() => StudyLedger.parse(file.readAsStringSync());

  void seed(List<Map<String, Object>> rows) => file.writeAsStringSync(jsonEncode({'v': 1, 'items': rows}));

  Future<ProviderContainer> open(
    WidgetTester tester,
    List<Map<String, Object>> rows, {
    bool phone = false,
    EduBookshelfState shelf = _shelf,
    String? session = 'current',
    bool useDrawerClock = false,
  }) async {
    if (phone) usePhoneView(tester);
    seed(rows);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduBookshelfDrawerHost(now: useDrawerClock ? null : _now, onClose: () {}),
        ),
        overrides: [
          ...ChatHarness(connected: false, session: session).overrides,
          if (useDrawerClock) drawerClockProvider.overrideWithValue(() => _now),
          studyLedgerFileProvider.overrideWith((_) => file),
          eduHostScopeProvider.overrideWith((_) => hostScope),
          eduBookshelfProvider.overrideWith(() => _Shelf(shelf)),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardSnapshotsProvider.overrideWith((_) async => []),
        ],
      ),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
    await _tap(tester, const ValueKey('edu-drawer-tab-pending'));
    return container;
  }

  test('only unseen objective cards can be checked locally, including a due pass but never a cleared original', () {
    for (final excluded in [
      {..._row(), 'assisted': true},
      {..._row(), 'seenAnswer': true},
      _row(status: 'viewed'),
      _row(status: 'assisted_or_gap'),
      _row(status: 'missing_source'),
      {..._row(status: 'independent_pass', due: true), 'clearedBy': '另一题'},
      _row(key: '数学/练习.csv·第2题'),
      _row(key: '数学/练习.csv·第3题'),
      _row(key: '数学/缺失资料'),
    ]) {
      seed([excluded]);
      final ledger = read();
      final targets = eduRetestTargets(ledger.items, _now);
      expect(targets, hasLength(1));
      expect(eduPendingRetestCards(bookshelf: _shelf, ledger: ledger, targets: targets), isEmpty);
    }
    seed([_row(status: 'independent_pass'), _row(key: '数学/待练'), _row(key: '数学/到期', due: true)]);
    expect(eduRetestTargets(read().items, _now).map((item) => item.key), ['数学/到期', '数学/待练']);
  });

  test('a duplicate stem carries exposure across imports and an archived copy never supplies a card', () {
    final shelf = _shelf.copyWith(
      books: [
        _shelf.books.first,
        _shelf.books.last.copyWith(materials: [_paper]),
      ],
    );
    seed([_row(), _row(key: '旧名/练习.csv·第1题', status: 'viewed')]);
    final ledger = read();
    expect(eduPendingRetestCards(bookshelf: shelf, ledger: ledger, targets: ledger.items), isEmpty);

    // Independent archived-only baseline: even an unattempted item in an
    // archived book must never produce a retest card.
    final archivedOnly = EduBookshelfState(
      books: [_shelf.books.last.copyWith(materials: [_paper])],
    );
    seed([_row(key: '旧名/练习.csv·第1题')]);
    final archivedLedger = read();
    expect(
      eduPendingRetestCards(bookshelf: archivedOnly, ledger: archivedLedger, targets: archivedLedger.items),
      isEmpty,
    );
  });

  test('a choice prompt with a second embedded answer is excluded, and a clean choice uses its letter', () {
    final choices = _paper.copyWith(
      pages: [
        const EduSourcePageRecord(
          pageNumber: 1,
          text: '题目,A,B,答案\n哪项是偶数？（答案：B）,三,四,B\n哪项是奇数？,三,四,A\n哪项是质数？（答案 B）,四,五,B',
        ),
      ],
    );
    final shelf = _shelf.copyWith(
      books: [
        _shelf.books.first.copyWith(materials: [choices]),
      ],
    );
    seed([_row(), _row(key: '数学/练习.csv·第2题'), _row(key: '数学/练习.csv·第3题')]);
    final ledger = read();
    final cards = eduPendingRetestCards(bookshelf: shelf, ledger: ledger, targets: ledger.items);
    expect(cards.values.single.card.expectedAnswer, 'A');
    expect(cards.values.single.card.prompt, startsWith('哪项是奇数'));
  });

  test('choice units are not filled blanks but an explicit answer in an option disqualifies the card', () {
    final choices = _paper.copyWith(
      pages: [
        const EduSourcePageRecord(
          pageNumber: 1,
          text: '题目,A,B,答案\n电压的国际单位是哪项？,安培(A),伏特(V),B\n质数是哪项？,二（答案 A）,四,A',
        ),
      ],
    );
    final shelf = _shelf.copyWith(books: [_shelf.books.first.copyWith(materials: [choices])]);
    seed([_row(), _row(key: '数学/练习.csv·第2题')]);
    final ledger = read();
    final cards = eduPendingRetestCards(bookshelf: shelf, ledger: ledger, targets: ledger.items);
    expect(cards.values.single.card.expectedAnswer, 'B');
    expect(cards.values.single.card.prompt, contains('安培(A)'));
  });

  test('a stale attempt cannot advance a second interval or undo a newer pass', () async {
    seed([_row(status: 'independent_pass', due: true)]);
    final original = read().items.single;
    Future<StudyLedgerWriteResult> record(bool passed) =>
        writer.recordPendingRetest(original: original, passed: passed, isCurrent: () => true, now: _now);
    expect((await record(true)).ok, isTrue);
    expect((await record(true)).blocked, 'stale_retest');
    expect((await record(false)).blocked, 'stale_retest');
    expect(read().items.single.reviewStage, 1);
    expect(read().items.single.seenAnswer, isFalse);
  });

  testWidgets('only due work starts the local sheet, verifies before credit and advances exactly one interval', (
    tester,
  ) async {
    final container = await open(tester, [_row(status: 'independent_pass', due: true)]);
    expect(find.textContaining('1 题到期复测'), findsOneWidget);
    expect(find.textContaining('0 题待练习'), findsNothing);
    await _tap(tester, _start);
    expect(find.text('请计算 2 加 3 的结果？'), findsOneWidget);
    expect(find.textContaining('泄底'), findsNothing);
    expect(find.textContaining('秘密解析'), findsNothing);
    await _submit(tester, '不确定');
    expect(find.textContaining('无法核验'), findsOneWidget);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    expect(container.read(studyLedgerRevisionProvider), 0);
    await _submit(tester, '5');
    expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
    expect(find.textContaining('秘密解析'), findsNothing);
    final saved = read().items.single;
    expect(saved.reviewStage, 1);
    expect(saved.nextReviewAt, '2027-01-05T00:00:00.000Z');
    expect(saved.sessionId, 'original');
    expect(container.read(studyLedgerRevisionProvider), 1);
    await tester.tap(find.byTooltip('关闭微复测'));
    await pumpFrames(tester);
    expect(find.byKey(_start), findsNothing);
  });

  for (final reveal in [true, false]) {
    testWidgets(
      '${reveal ? "reveal" : "wrong answer"} then close before rating persists exposure and prevents replay',
      (tester) async {
        final container = await open(tester, [_row()], phone: true);
        await _tap(tester, _start);
        if (reveal) {
          await _tap(tester, EduMicroRetestSheet.revealButtonKey);
        } else {
          await _submit(tester, '4');
        }
        expect(find.textContaining('秘密解析'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭微复测'));
        await pumpFrames(tester);
        final saved = read().items.single;
        expect(saved.seenAnswer, isTrue);
        expect(saved.status, StudyItemStatus.needsReview);
        expect(saved.nextReviewAt, isNull);
        expect((await writer.recordIndependentPass(key: _key)).blocked, 'assisted_attempt');
        await _tap(tester, _start);
        expect(find.byType(EduMicroRetestSheet), findsNothing);
        expect(container.read(composeInboxProvider).single.text, contains('换结构新题'));
        expect(container.read(studyLedgerRevisionProvider), 1);
      },
    );
  }

  testWidgets('a queued variant expires if the SSH endpoint changes before draft restore', (tester) async {
    final container = await open(tester, [{..._row(), 'assisted': true}]);
    await _tap(tester, _start);
    final ref = tester.element(find.byType(EduBookshelfDrawerHost)) as WidgetRef;
    final origin = container.read(composeInboxProvider).single.origin!;
    expect(origin.isCurrent(ref), isTrue);
    hostScope = 'repointed';
    container.invalidate(eduHostScopeProvider);
    expect(container.read(activeHostProvider), origin.host);
    expect(container.read(currentSessionProvider), origin.sessionId);
    expect(origin.isCurrent(ref), isFalse);
  });

  testWidgets('unmatched and assisted items draft a variant without leaking answers, archive or changing credit', (
    tester,
  ) async {
    final container = await open(tester, [
      _row(key: '旧名/归档题', due: true),
      _row(key: '数学/题名泄底', status: 'self_checked', due: true),
      {..._row(), 'assisted': true},
    ]);
    final before = file.readAsStringSync();
    await _tap(tester, _start);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    final draft = container.read(composeInboxProvider).single;
    expect(draft.origin?.host, HostRef.local);
    expect(draft.origin?.sessionId, isNull);
    expect(draft.origin?.revision, container.read(currentSessionProvider.notifier).selectionRevision);
    expect(draft.text, contains('原序第 2 条'));
    expect(draft.text, contains('换结构新题'));
    expect(draft.text, isNot(contains(RegExp('泄底|秘密|归档题'))));
    expect(container.read(composerInsertProvider), isNull);
    expect(file.readAsStringSync(), before);
  });

  testWidgets('unwritable ledger cannot reveal, score, or advance even after the timer ticks', (tester) async {
    await open(tester, [_row()]);
    await _tap(tester, _start);
    file.writeAsStringSync('broken');
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('记录未保存'), findsOneWidget);
    expect(find.textContaining('秘密解析'), findsNothing);
    await _submit(tester, '5');
    expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsNothing);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    expect(file.readAsStringSync(), 'broken');
  });

  testWidgets('a competing reveal under the ledger lock wins over a stale correct answer', (tester) async {
    await open(tester, [_row()]);
    await _tap(tester, _start);
    final lock = File('${file.path}.lock')..writeAsStringSync('other');
    await _submit(tester, '5');
    expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsNothing);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    seed([
      {..._row(), 'seenAnswer': true},
    ]);
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.textContaining('已变更'), findsOneWidget);
    expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsNothing);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    expect(read().items.single.seenAnswer, isTrue);
  });

  testWidgets('host change while saving rejects the result before mutating the ledger or revealing answers', (
    tester,
  ) async {
    final container = await open(tester, [_row()]);
    await _tap(tester, _start);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('other');
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    container.read(activeHostProvider.notifier).select(const HostRef.relay('another'));
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.readAsStringSync(), before);
    expect(container.read(composeInboxProvider), isEmpty);
  });

  testWidgets('a new session retires an already revealed solution on the modal route', (tester) async {
    final container = await open(tester, [_row()], phone: true);
    await _tap(tester, _start);
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(find.textContaining('秘密解析'), findsOneWidget);
    container.read(currentSessionProvider.notifier).select('other');
    await tester.pump();
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(find.textContaining('复测来源已变更'), findsOneWidget);
  });

  for (final change in ['none', 'session', 'host', 'ssh profile']) {
    testWidgets('tutor follow-up stays bound to the original selection after $change change', (tester) async {
      final container = await open(tester, [_row()]);
      await _tap(tester, _start);
      await _submit(tester, '5');
      expect(read().items.single.status, StudyItemStatus.independentPass);
      expect(read().items.single.nextReviewAt, '2027-01-03T00:00:00.000Z');
      await _tap(tester, EduMicroRetestSheet.nextButtonKey);
      final send = tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.sendToTutorButtonKey)).onPressed!;
      final sessions = container.read(currentSessionProvider.notifier);
      if (change == 'session') {
        sessions.select('other');
        sessions.select('current');
      } else if (change == 'host') {
        container.read(activeHostProvider.notifier).select(const HostRef.relay('another'));
        sessions.select('current');
      }
      if (change == 'ssh profile') {
        hostScope = 'repointed';
        container.invalidate(eduHostScopeProvider);
      }
      send();
      await pumpFrames(tester);
      if (change != 'none') expect(find.byType(EduMicroRetestSheet), findsNothing);
      expect(container.read(composerInsertProvider), isNull);
      expect(container.read(composeInboxProvider), hasLength(change == 'none' ? 1 : 0));
      expect(container.read(currentSessionProvider), change == 'none' ? isNull : 'current');
    });
  }

  group('unified objective grading without correctness oracle', () {
    EduBookshelfState shelfForCsv(String csv) {
      final material = _paper.copyWith(pages: [EduSourcePageRecord(pageNumber: 1, text: csv)]);
      return EduBookshelfState(books: [_shelf.books.first.copyWith(materials: [material])]);
    }

    for (final input in ['a', '选A', '选项a', '（a）', '【 A 】', 'a。']) {
      testWidgets('single-choice accepts valid format "$input" and records independent pass', (tester) async {
        final shelf = shelfForCsv('题目,A,B,答案,解析\n哪项是奇数？,三,四,A,秘密选项解析');
        final container = await open(tester, [_row()], shelf: shelf);
        expect(find.descendant(of: find.byKey(_start), matching: find.textContaining('1 题待练习')), findsOneWidget);
        await _tap(tester, _start);
        // Out-of-range letter is rejected without leaking the answer or writing ledger.
        await _submit(tester, 'D');
        expect(find.text('请填写选项字母。'), findsOneWidget);
        expect(container.read(studyLedgerRevisionProvider), 0);
        await _submit(tester, input);
        expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
        expect(find.textContaining('秘密选项解析'), findsNothing);
        expect(read().items.single.status, StudyItemStatus.independentPass);
      });
    }

    testWidgets('lowercase choice "e" passes on 5-option item without colliding with Euler constant', (tester) async {
      final shelf = shelfForCsv('题目,A,B,C,D,E,答案,解析\n最大质数是哪项？,2,3,5,7,11,E,秘密E解析');
      await open(tester, [_row()], shelf: shelf);
      await _tap(tester, _start);
      await _submit(tester, 'e');
      expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
      expect(read().items.single.status, StudyItemStatus.independentPass);
    });

    for (final wrong in ['b', '选B']) {
      testWidgets('wrong choice "$wrong" persists exposure without math-mismatch prose', (tester) async {
        final shelf = shelfForCsv('题目,A,B,答案,解析\n哪项是奇数？,三,四,A,秘密选项解析');
        await open(tester, [_row()], shelf: shelf);
        await _tap(tester, _start);
        await _submit(tester, wrong);
        expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsNothing);
        expect(find.textContaining('数学表达式不等价'), findsNothing);
        expect(find.textContaining('秘密选项解析'), findsOneWidget);
        final saved = read().items.single;
        expect(saved.seenAnswer, isTrue);
        expect(saved.status, StudyItemStatus.needsReview);
      });
    }

    for (final tc in [
      (expected: '正确', right: '对', wrong: '错'),
      (expected: '正确', right: '√', wrong: '×'),
      (expected: '正确', right: 'true', wrong: 'false'),
      (expected: '正确', right: '是', wrong: '否'),
      (expected: '错误', right: '错', wrong: '对'),
      (expected: '错误', right: '×', wrong: '√'),
      (expected: '错误', right: 'false', wrong: 'true'),
    ]) {
      testWidgets('boolean key "${tc.expected}" accepts synonym "${tc.right}" without oracle', (tester) async {
        final shelf = shelfForCsv('题目,答案,解析\n2 是偶数吗？,${tc.expected},秘密判断解析');
        await open(tester, [_row()], shelf: shelf);
        await _tap(tester, _start);
        await _submit(tester, '不确定');
        expect(find.textContaining('无法核验'), findsOneWidget);
        expect(read().items.single.seenAnswer, isFalse);

        await _submit(tester, tc.right);
        expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
        expect(read().items.single.status, StudyItemStatus.independentPass);
      });

      testWidgets('boolean key "${tc.expected}" records miss with exposure on synonym "${tc.wrong}"', (tester) async {
        final shelf = shelfForCsv('题目,答案,解析\n2 是偶数吗？,${tc.expected},秘密判断解析');
        await open(tester, [_row()], shelf: shelf);
        await _tap(tester, _start);
        await _submit(tester, tc.wrong);
        expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsNothing);
        expect(find.textContaining('秘密判断解析'), findsOneWidget);
        expect(read().items.single.seenAnswer, isTrue);
        expect(read().items.single.status, StudyItemStatus.needsReview);
      });
    }

    testWidgets('numeric answer accepts trailing punctuation and rejects unevaluated expressions', (tester) async {
      final shelf = shelfForCsv('题目,答案,解析\n二分之一写成小数是多少？,0.5,秘密小数解析');
      final container = await open(tester, [_row()], shelf: shelf);
      await _tap(tester, _start);
      await _submit(tester, '1/4+1/4');
      expect(find.textContaining('无法核验'), findsOneWidget);
      expect(container.read(studyLedgerRevisionProvider), 0);
      await _submit(tester, '1/2。');
      expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
      expect(read().items.single.status, StudyItemStatus.independentPass);
    });
  });

  group('cross-key exposure propagation on reveal and wrong answer', () {
    const siblingKey = '物理/练习2.csv·第1题';
    const siblingPaper = EduMaterialRecord(
      id: 'paper2',
      fileName: '练习2.csv',
      format: 'csv',
      importedAt: '2026-12-31',
      pages: [
        EduSourcePageRecord(
          pageNumber: 1,
          text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析',
        ),
      ],
    );
    const siblingBook = EduSubjectBook(
      id: 'book2',
      name: '物理',
      ledgerSubject: '物理',
      updatedAt: '2026-12-31',
      materials: [siblingPaper],
    );
    final duplicateShelf = EduBookshelfState(books: [_shelf.books.first, siblingBook]);

    for (final reveal in [true, false]) {
      for (final siblingSeeded in [true, false]) {
        testWidgets(
          '${reveal ? "reveal" : "wrong answer"} marks ${siblingSeeded ? "existing" : "absent"} sibling key exposed',
          (tester) async {
            final rows = [_row(), if (siblingSeeded) _row(key: siblingKey)];
            await open(tester, rows, shelf: duplicateShelf);
            await _tap(tester, _start);
            if (reveal) {
              await _tap(tester, EduMicroRetestSheet.revealButtonKey);
            } else {
              await _submit(tester, '4');
            }
            expect(find.textContaining('秘密解析'), findsOneWidget);

            final ledger = read();
            final sibling = ledger.findByKey(siblingKey);
            expect(sibling, isNotNull);
            expect(sibling!.seenAnswer, isTrue);
            expect(sibling.status, StudyItemStatus.viewed);
            expect((await writer.recordIndependentPass(key: siblingKey)).blocked, 'assisted_attempt');

            // Even if the first book is removed from the bookshelf, siblingKey remains ineligible.
            const remainingShelf = EduBookshelfState(books: [siblingBook]);
            expect(
              eduPendingRetestCards(
                bookshelf: remainingShelf,
                ledger: ledger,
                targets: eduRetestTargets(ledger.items, _now),
              ),
              isEmpty,
            );
          },
        );
      }
    }
  });

  test('micro-retest queue fits multiple interleaved objective cards within the 3-minute budget', () {
    const mathPaper = EduMaterialRecord(
      id: 'm1',
      fileName: '数练.csv',
      format: 'csv',
      importedAt: '2026-12-31',
      pages: [
        EduSourcePageRecord(
          pageNumber: 1,
          text: '题目,答案\n计算 1 加 1？,2\n计算 2 加 2？,4',
        ),
      ],
    );
    const physPaper = EduMaterialRecord(
      id: 'p1',
      fileName: '物练.csv',
      format: 'csv',
      importedAt: '2026-12-31',
      pages: [
        EduSourcePageRecord(
          pageNumber: 1,
          text: '题目,答案\n计算 3 加 3？,6\n计算 4 加 4？,8',
        ),
      ],
    );
    const multiShelf = EduBookshelfState(
      books: [
        EduSubjectBook(id: 'b-math', name: '数学', ledgerSubject: '数学', updatedAt: '2026-12-31', materials: [mathPaper]),
        EduSubjectBook(id: 'b-phys', name: '物理', ledgerSubject: '物理', updatedAt: '2026-12-31', materials: [physPaper]),
      ],
    );
    seed([
      _row(key: '数学/数练.csv·第1题'),
      _row(key: '数学/数练.csv·第2题'),
      _row(key: '物理/物练.csv·第1题'),
      _row(key: '物理/物练.csv·第2题'),
    ]);
    final ledger = read();
    final cards = eduPendingRetestCards(bookshelf: multiShelf, ledger: ledger, targets: ledger.items);
    expect(cards, hasLength(4));
    final queue = EduMicroRetestQueue.buildQueue([for (final entry in cards.values) entry.card], now: _now);
    expect(queue.length, greaterThan(1));
    expect(queue, hasLength(4));
    for (var i = 1; i < queue.length; i++) {
      expect(queue[i].subject, isNot(queue[i - 1].subject));
    }
  });

  test('recordPendingRetest accepts legacy rows whose normalized fields match StudyLedgerItem.fromJson', () async {
    file.writeAsStringSync(
      jsonEncode({
        'v': 1,
        'items': [
          {
            'key': ' 数学/练习.csv·第1题 ',
            'reviewStage': 4,
            'updatedAt': '2027-01-01T00:00:00.000Z',
          },
        ],
      }),
    );
    final original = read().items.single;
    expect(original.key, _key);
    expect(original.status, StudyItemStatus.unattempted);
    expect(original.reviewStage, 3);

    final res = await writer.recordPendingRetest(
      original: original,
      passed: true,
      samePromptKeys: const {_key},
      isCurrent: () => true,
      now: _now,
    );
    expect(res.ok, isTrue);
    expect(res.blocked, isNull);
    final saved = read().items.single;
    expect(saved.key, _key);
    expect(saved.status, StudyItemStatus.independentPass);
  });

  testWidgets('re-selecting new chat from null retires an open revealed modal', (tester) async {
    final container = await open(tester, [_row()], phone: true, session: null);
    await _tap(tester, _start);
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(find.textContaining('秘密解析'), findsOneWidget);
    // null -> null selection still bumps selectionRevision and must retire the sheet.
    container.read(currentSessionProvider.notifier).select(null);
    await tester.pump();
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(find.textContaining('复测来源已变更'), findsOneWidget);
  });

  testWidgets('mutating bookshelf retires an open revealed modal', (tester) async {
    final container = await open(tester, [_row()], phone: true);
    await _tap(tester, _start);
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(find.textContaining('秘密解析'), findsOneWidget);
    (container.read(eduBookshelfProvider.notifier) as _Shelf).replace(
      _shelf.copyWith(activeSubjectId: 'book'),
    );
    await tester.pump();
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(find.textContaining('复测来源已变更'), findsOneWidget);
  });

  testWidgets('dismissing phone bottom sheet while ledger lock is held aborts the orphaned write', (tester) async {
    final container = await open(tester, [_row()], phone: true);
    await _tap(tester, _start);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('other');
    await _tap(tester, EduMicroRetestSheet.revealButtonKey);
    // Dismiss the bottom sheet while recordPendingRetest is awaiting the lock.
    final sheetContext = tester.element(find.byType(EduMicroRetestSheet));
    Navigator.of(sheetContext).pop();
    await tester.pump();
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(file.readAsStringSync(), before);
    expect(container.read(studyLedgerRevisionProvider), 0);
  });

  testWidgets('drawerClockProvider is honored by recordPendingRetest when widget.now is omitted', (tester) async {
    await open(tester, [_row(status: 'independent_pass', due: true)], useDrawerClock: true);
    await _tap(tester, _start);
    await _submit(tester, '5');
    expect(find.byKey(EduMicroRetestSheet.passBannerKey), findsOneWidget);
    final saved = read().items.single;
    expect(saved.reviewStage, 1);
    expect(saved.nextReviewAt, '2027-01-05T00:00:00.000Z');
  });
}
