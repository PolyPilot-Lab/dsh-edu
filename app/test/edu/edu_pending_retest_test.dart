import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_pending_retest.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/composer_insert.dart';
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
  @override
  EduBookshelfState build() => _shelf;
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

  Future<ProviderContainer> open(WidgetTester tester, List<Map<String, Object>> rows, {bool phone = false}) async {
    if (phone) usePhoneView(tester);
    seed(rows);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduBookshelfDrawerHost(now: _now, onClose: () {}),
        ),
        overrides: [
          ...ChatHarness(connected: false, session: 'current').overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduHostScopeProvider.overrideWith((_) => hostScope),
          eduBookshelfProvider.overrideWith(_Shelf.new),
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
    expect(find.textContaining('0 题待独立过'), findsNothing);
    await _tap(tester, _start);
    expect(find.text('请计算 2 加 3 的结果？'), findsOneWidget);
    expect(find.textContaining('泄底'), findsNothing);
    expect(find.textContaining('秘密解析'), findsNothing);
    await _submit(tester, '不确定');
    expect(find.textContaining('无法核验'), findsOneWidget);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    expect(container.read(studyLedgerRevisionProvider), 0);
    await _submit(tester, '5');
    expect(find.textContaining('独立过关 ·'), findsOneWidget);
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
    expect(find.textContaining('独立过关 ·'), findsNothing);
    expect(find.byKey(EduMicroRetestSheet.nextButtonKey), findsNothing);
    expect(file.readAsStringSync(), 'broken');
  });

  testWidgets('a competing reveal under the ledger lock wins over a stale correct answer', (tester) async {
    await open(tester, [_row()]);
    await _tap(tester, _start);
    final lock = File('${file.path}.lock')..writeAsStringSync('other');
    await _submit(tester, '5');
    expect(find.textContaining('独立过关 ·'), findsNothing);
    seed([
      {..._row(), 'seenAnswer': true},
    ]);
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.textContaining('已变更'), findsOneWidget);
    expect(find.textContaining('独立过关 ·'), findsNothing);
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
}
