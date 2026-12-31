// Study ledger model, reactive refresh, and client-native atomic writer tests:
// parsing ledger.mjs output (including v2 fields), subject grouping, pending &
// due-retest filters, status badges, 「继续上次」, studyLedgerRevisionProvider,
// and StudyLedgerLocalWriter anti-self-deception invariants.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _doc = '''
{
  "v": 1,
  "items": [
    {"key": "高数/期末卷-T1", "sessionId": "s1", "status": "independent_pass", "assisted": false, "updatedAt": "2026-12-31T10:00:00Z"},
    {"key": "高数/期末卷-T2", "sessionId": "s1", "status": "assisted_or_gap", "assisted": true, "updatedAt": "2026-12-31T10:05:00Z", "note": "链式求导卡步"},
    {"key": "高数/期末卷-T3", "sessionId": "", "status": "viewed", "assisted": false, "updatedAt": "2026-12-31T10:02:00Z"},
    {"key": "商法/第2页-案例1", "sessionId": "s2", "status": "self_checked", "assisted": false, "updatedAt": "2026-12-31T09:00:00Z"},
    {"key": "商法/第4章", "sessionId": "", "status": "missing_source", "assisted": false, "updatedAt": "2026-12-31T10:10:00Z"},
    {"key": "无斜杠题", "sessionId": "", "status": "unattempted", "assisted": false, "updatedAt": "2026-12-30T09:00:00Z"}
  ]
}
''';

class _FixedSession extends CurrentSessionController {
  @override
  String? build() => 's1';
}

void main() {
  test('parses items, groups subjects in first-seen order and keeps ledger order', () {
    final ledger = StudyLedger.parse(_doc);
    expect(ledger.items, hasLength(6));
    expect(ledger.subjects.map((s) => s.name), ['高数', '商法', '未分科']);
    expect(ledger.subjects[0].items.map((i) => i.title), ['期末卷-T1', '期末卷-T2', '期末卷-T3']);
    expect(ledger.subjects[1].items.map((i) => i.title), ['第2页-案例1', '第4章']);
    expect(ledger.items.first.label, '高数·期末卷-T1');
    expect(ledger.items.last.label, '无斜杠题');
    expect(ledger.items[1].note, '链式求导卡步');
    expect(ledger.items[1].sessionId, 's1');
    expect(ledger.items[2].sessionId, '');
  });

  test('pending matches ledger.mjs: independent_pass and self_checked are done', () {
    final ledger = StudyLedger.parse(_doc);
    expect(ledger.pendingCount, 4);
    expect(ledger.subjects[0].pendingCount, 2); // T2 assisted_or_gap + T3 viewed
    expect(ledger.subjects[1].pendingCount, 1); // 第4章 missing_source
    expect(ledger.subjects[2].pendingCount, 1); // 无斜杠题 unattempted
    expect(ledger.pendingItems.map((i) => i.key), [
      '高数/期末卷-T2',
      '高数/期末卷-T3',
      '商法/第4章',
      '无斜杠题',
    ]);
  });

  test('status badges use the five minimal marks', () {
    expect(StudyItemStatus.unattempted.badge, '○ 未做');
    expect(StudyItemStatus.viewed.badge, '◐ 受助或有漏');
    expect(StudyItemStatus.assistedOrGap.badge, '◐ 受助或有漏');
    expect(StudyItemStatus.needsReview.badge, '◐ 受助或有漏');
    expect(StudyItemStatus.independentPass.badge, '✓ 独立过');
    expect(StudyItemStatus.missingSource.badge, '？ 缺资料');
    expect(StudyItemStatus.selfChecked.badge, '已自核');
    expect(StudyItemStatus.independentPass.pending, isFalse);
    expect(StudyItemStatus.selfChecked.pending, isFalse);
    expect(StudyItemStatus.missingSource.pending, isTrue);
  });

  test('resume item prefers the latest pending item, else the latest overall', () {
    final ledger = StudyLedger.parse(_doc);
    // 商法/第4章 is the newest pending item (10:10) even though 高数/T2 is 10:05.
    expect(ledger.resumeItem?.key, '商法/第4章');

    final done = StudyLedger.parse('''
{"v":1,"items":[
  {"key":"高数/1","sessionId":"","status":"independent_pass","assisted":false,"updatedAt":"2026-12-31T08:00:00Z"},
  {"key":"高数/2","sessionId":"","status":"self_checked","assisted":false,"updatedAt":"2026-12-31T09:00:00Z"}
]}''');
    expect(done.resumeItem?.key, '高数/2');
    expect(StudyLedger.empty.resumeItem, isNull);
  });

  test('missing, malformed or wrong-version ledger degrades to empty', () {
    expect(StudyLedger.parse(null).isEmpty, isTrue);
    expect(StudyLedger.parse('').isEmpty, isTrue);
    expect(StudyLedger.parse('not json').isEmpty, isTrue);
    expect(StudyLedger.parse('{"v":2,"items":[]}').isEmpty, isTrue);
    expect(StudyLedger.parse('{"v":1,"items":{}}').isEmpty, isTrue);
    // Bad entries are skipped; valid neighbours stay.
    final mixed = StudyLedger.parse('''
{"v":1,"items":[null, {"key":"  "}, {"key":"高数/3","status":"weird","updatedAt":"t"}]}''');
    expect(mixed.items, hasLength(1));
    expect(mixed.items.single.status, StudyItemStatus.unattempted);
    expect(mixed.items.single.updatedAt, 't');
  });

  test('resume prompt names the question and its status', () {
    final item = StudyLedger.parse(_doc).items[1];
    final prompt = studyResumePrompt(item);
    expect(prompt, contains('高数/期末卷-T2'));
    expect(prompt, contains('◐ 受助或有漏'));
  });

  test('parses v2 optional fields and computes dueRetestItems accurately', () {
    const v2Doc = '''
{
  "v": 1,
  "items": [
    {
      "key": "高数/导数-T1",
      "sessionId": "s1",
      "status": "independent_pass",
      "assisted": false,
      "updatedAt": "2026-12-28T10:00:00Z",
      "sourceRef": "同济高数P82-例3",
      "boardId": "calc_tangent_1",
      "mistake": "漏乘内层导数",
      "reviewStage": 1,
      "nextReviewAt": "2026-12-31T10:00:00Z"
    },
    {
      "key": "高数/积分-T2",
      "sessionId": "s1",
      "status": "independent_pass",
      "assisted": false,
      "updatedAt": "2026-12-30T10:00:00Z",
      "reviewStage": 2,
      "nextReviewAt": "2027-01-06T10:00:00Z"
    },
    {
      "key": "线代/矩阵-T3",
      "sessionId": "s2",
      "status": "independent_pass",
      "assisted": false,
      "updatedAt": "2026-12-29T10:00:00Z",
      "reviewStage": 0,
      "nextReviewAt": "2026-12-30T10:00:00Z"
    },
    {
      "key": "概率/贝叶斯-T4",
      "sessionId": "s2",
      "status": "independent_pass",
      "assisted": false,
      "updatedAt": "2026-12-29T10:00:00Z",
      "nextReviewAt": "not-a-timestamp"
    }
  ]
}
''';
    final ledger = StudyLedger.parse(v2Doc);
    final t1 = ledger.findByKey('高数/导数-T1')!;
    expect(t1.sourceRef, '同济高数P82-例3');
    expect(t1.boardId, 'calc_tangent_1');
    expect(t1.mistake, '漏乘内层导数');
    expect(t1.reviewStage, 1);
    expect(t1.nextReviewAt, '2026-12-31T10:00:00Z');

    final exactNow = DateTime.utc(2026, 12, 31, 10, 0, 0);
    expect(t1.isDueForRetest(exactNow), isTrue); // exact boundary <= now
    expect(t1.isDueForRetest(DateTime.utc(2026, 12, 31, 9, 59, 59)), isFalse);
    expect(ledger.findByKey('高数/积分-T2')!.isDueForRetest(exactNow), isFalse);
    expect(ledger.findByKey('线代/矩阵-T3')!.isDueForRetest(exactNow), isTrue);
    expect(ledger.findByKey('概率/贝叶斯-T4')!.isDueForRetest(exactNow), isFalse);

    expect(ledger.dueRetestCount(exactNow), 2);
    expect(ledger.dueRetestItems(exactNow).map((i) => i.key), ['高数/导数-T1', '线代/矩阵-T3']);
  });

  group('reactive revision & StudyLedgerLocalWriter', () {
    late Directory rootDir;
    late GuestFs guestFs;
    late ProviderContainer container;

    setUp(() {
      rootDir = Directory.systemTemp.createTempSync('dsh-edu-ledger-dart-');
      guestFs = GuestFs(rootDir);
      container = ProviderContainer(
        overrides: [
          guestFsProvider.overrideWith((ref) async => guestFs),
          currentSessionProvider.overrideWith(_FixedSession.new),
        ],
      );
    });

    tearDown(() {
      container.dispose();
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    test('studyLedgerRevisionProvider refreshes studyLedgerProvider on bumpStudyLedger', () async {
      final initial = await container.read(studyLedgerProvider.future);
      expect(initial.isEmpty, isTrue);

      // Write externally (simulating ledger.mjs writing to disk).
      final ledgerFile = guestFs.file('${GuestFs.dshHome}/dsh-edu/ledger.json');
      ledgerFile.parent.createSync(recursive: true);
      ledgerFile.writeAsStringSync(
        jsonEncode({
          'v': 1,
          'items': [
            {
              'key': '高数/外写-T1',
              'sessionId': 's1',
              'status': 'independent_pass',
              'assisted': false,
              'updatedAt': '2026-12-31T10:00:00Z',
              'reviewStage': 0,
              'nextReviewAt': '2027-01-01T10:00:00Z',
            },
          ],
        }),
      );

      expect(container.read(studyLedgerRevisionProvider), 0);
      bumpStudyLedger(container);
      expect(container.read(studyLedgerRevisionProvider), 1);

      final refreshed = await container.read(studyLedgerProvider.future);
      expect(refreshed.items, hasLength(1));
      expect(refreshed.items.single.key, '高数/外写-T1');
      expect(refreshed.items.single.status, StudyItemStatus.independentPass);
    });

    test('enforces anti-self-deception invariant identically to ledger.mjs and writes atomically', () async {
      final t0 = DateTime.utc(2026, 12, 31, 10, 0, 0);

      // 1. Assist blocks direct independent_pass on the same key without mutating disk.
      final assistRes = await recordLocalAssist(
        container,
        key: '高数/期末卷-T2',
        sessionId: 's1',
        sourceRef: '期末卷P2',
        boardId: 'board_t2',
        mistake: '链式求导漏乘内层导数',
        note: '卡在第二步',
        now: t0,
      );
      expect(assistRes.ok, isTrue);
      expect(assistRes.item?.status, StudyItemStatus.assistedOrGap);
      expect(assistRes.item?.assisted, isTrue);
      expect(assistRes.item?.sourceRef, '期末卷P2');
      expect(assistRes.item?.boardId, 'board_t2');
      expect(assistRes.item?.mistake, '链式求导漏乘内层导数');

      final revAfterAssist = container.read(studyLedgerRevisionProvider);
      expect(revAfterAssist, 1);

      final blocked = await recordLocalIndependentPass(
        container,
        key: '高数/期末卷-T2',
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(blocked.ok, isFalse);
      expect(blocked.blocked, 'assisted_attempt');
      expect(blocked.item?.status, StudyItemStatus.assistedOrGap);
      // Blocked write must NOT bump revision or alter persisted state.
      expect(container.read(studyLedgerRevisionProvider), revAfterAssist);

      // 2. View also blocks direct independent_pass on the same key.
      final viewRes = await recordLocalView(
        container,
        key: '高数/期末卷-T3',
        source: '原卷P3',
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(viewRes.ok, isTrue);
      expect(viewRes.item?.status, StudyItemStatus.viewed);

      final blockedView = await recordLocalIndependentPass(
        container,
        key: '高数/期末卷-T3',
        now: t0.add(const Duration(minutes: 3)),
      );
      expect(blockedView.ok, isFalse);
      expect(blockedView.blocked, 'assisted_attempt');

      // 3. Same-key variantOf is rejected.
      final sameKey = await recordLocalIndependentPass(
        container,
        key: '高数/期末卷-T4',
        variantOf: '高数/期末卷-T4',
        now: t0.add(const Duration(minutes: 4)),
      );
      expect(sameKey.ok, isFalse);
      expect(sameKey.blocked, 'same_key_variant');

      // 4. Passing an unseen variant clears BOTH the variant and the original pending item
      //    and schedules nextReviewAt = +1 day at reviewStage 0.
      final passTime = t0.add(const Duration(minutes: 5));
      final variantPass = await recordLocalIndependentPass(
        container,
        key: '高数/期末卷-T2-变式1',
        variantOf: '高数/期末卷-T2',
        structure: '指数复合求导',
        now: passTime,
      );
      expect(variantPass.ok, isTrue);
      expect(variantPass.item?.status, StudyItemStatus.independentPass);
      expect(variantPass.item?.reviewStage, 0);
      expect(
        DateTime.parse(variantPass.item!.nextReviewAt!),
        passTime.add(const Duration(days: 1)),
      );

      final liveLedger = await container.read(studyLedgerProvider.future);
      final origT2 = liveLedger.findByKey('高数/期末卷-T2')!;
      expect(origT2.status, StudyItemStatus.independentPass);
      expect(origT2.assisted, isFalse);
      expect(origT2.clearedBy, '高数/期末卷-T2-变式1');
      expect(origT2.reviewStage, 0);
      expect(DateTime.parse(origT2.nextReviewAt!), passTime.add(const Duration(days: 1)));
      // Mistake/board/sourceRef metadata from earlier attempt stays preserved.
      expect(origT2.sourceRef, '期末卷P2');
      expect(origT2.boardId, 'board_t2');
      expect(origT2.mistake, '链式求导漏乘内层导数');

      // 5. Verify no leftover .tmp or .lock files exist beside ledger.json.
      final ledgerDir = guestFs.dir('${GuestFs.dshHome}/dsh-edu');
      final names = ledgerDir.listSync().map((e) => e.uri.pathSegments.last).toList();
      expect(names, ['ledger.json']);
    });

    test('supports selfCheck, linkBoard, needsReview, and spaced retest transitions', () async {
      final writer = container.read(studyLedgerWriterProvider);
      final day0 = DateTime.utc(2026, 12, 31, 10, 0, 0);

      // Unassisted essay self-check -> self_checked; assisted essay stays assisted_or_gap.
      final essayOk = await recordLocalSelfCheck(container, key: '商法/案例1', ok: true, now: day0);
      expect(essayOk.ok, isTrue);
      expect(essayOk.item?.status, StudyItemStatus.selfChecked);

      await recordLocalAssist(container, key: '商法/案例2', now: day0);
      final essayAssisted = await recordLocalSelfCheck(container, key: '商法/案例2', ok: true, now: day0);
      expect(essayAssisted.ok, isTrue);
      expect(essayAssisted.item?.status, StudyItemStatus.assistedOrGap);

      // linkBoard attaches boardId without altering existing status or assisted flag.
      final linked = await writer.linkBoard(key: '商法/案例2', boardId: 'law_case_2', now: day0);
      expect(linked.ok, isTrue);
      expect(linked.item?.boardId, 'law_case_2');
      expect(linked.item?.status, StudyItemStatus.assistedOrGap);
      expect(linked.item?.assisted, isTrue);

      // Independent pass -> spaced retest progression 1d -> 3d -> 7d -> 14d -> fail reset.
      final p0 = await writer.recordIndependentPass(key: '线代/特征值-T1', now: day0);
      expect(p0.ok, isTrue);
      expect(p0.item?.reviewStage, 0);
      expect(DateTime.parse(p0.item!.nextReviewAt!), day0.add(const Duration(days: 1)));

      final day1 = day0.add(const Duration(days: 1));
      final r1 = await writer.recordRetest(key: '线代/特征值-T1', passed: true, now: day1);
      expect(r1.ok, isTrue);
      expect(r1.item?.reviewStage, 1);
      expect(DateTime.parse(r1.item!.nextReviewAt!), day1.add(const Duration(days: 3)));

      final day4 = day1.add(const Duration(days: 3));
      final r2 = await writer.recordRetest(key: '线代/特征值-T1', passed: true, now: day4);
      expect(r2.ok, isTrue);
      expect(r2.item?.reviewStage, 2);
      expect(DateTime.parse(r2.item!.nextReviewAt!), day4.add(const Duration(days: 7)));

      final day11 = day4.add(const Duration(days: 7));
      final r3 = await writer.recordRetest(key: '线代/特征值-T1', passed: true, now: day11);
      expect(r3.ok, isTrue);
      expect(r3.item?.reviewStage, 3);
      expect(DateTime.parse(r3.item!.nextReviewAt!), day11.add(const Duration(days: 14)));

      final failRes = await writer.recordRetest(
        key: '线代/特征值-T1',
        passed: false,
        mistake: '特征多项式符号错',
        now: day11.add(const Duration(days: 14)),
      );
      expect(failRes.ok, isTrue);
      expect(failRes.item?.status, StudyItemStatus.needsReview);
      expect(failRes.item?.reviewStage, 0);
      expect(failRes.item?.nextReviewAt, isNull);
      expect(failRes.item?.mistake, '特征多项式符号错');

      // Retest pass on needs_review is blocked.
      final blockedRetest = await writer.recordRetest(
        key: '线代/特征值-T1',
        passed: true,
        now: day11.add(const Duration(days: 15)),
      );
      expect(blockedRetest.ok, isFalse);
      expect(blockedRetest.blocked, 'not_independent_pass');

      // recordNeedsReview clears schedule on an existing independent_pass item.
      await writer.recordIndependentPass(key: '概率/分布-T1', now: day0);
      final nr = await writer.recordNeedsReview(key: '概率/分布-T1', mistake: '边界区间漏等号', now: day1);
      expect(nr.ok, isTrue);
      expect(nr.item?.status, StudyItemStatus.needsReview);
      expect(nr.item?.reviewStage, 0);
      expect(nr.item?.nextReviewAt, isNull);
      expect(nr.item?.mistake, '边界区间漏等号');
    });

    test('P1-3: variant pass clears assisted/viewed flags even when original was already independent_pass', () async {
      final writer = container.read(studyLedgerWriterProvider);
      final t0 = DateTime.utc(2026, 12, 31, 10, 0, 0);

      // 1. independent_pass followed by assist -> retest is blocked until variant passes.
      await writer.recordIndependentPass(key: '高数/微积分-T1', now: t0);
      final assisted = await writer.recordAssist(key: '高数/微积分-T1', now: t0.add(const Duration(minutes: 1)));
      expect(assisted.item?.status, StudyItemStatus.independentPass);
      expect(assisted.item?.assisted, isTrue);

      final blockedRetest = await writer.recordRetest(
        key: '高数/微积分-T1',
        passed: true,
        now: t0.add(const Duration(days: 1)),
      );
      expect(blockedRetest.ok, isFalse);
      expect(blockedRetest.blocked, 'assisted_attempt');

      final variantTime = t0.add(const Duration(days: 1, minutes: 5));
      final variantPass = await writer.recordIndependentPass(
        key: '高数/微积分-T1-变式1',
        variantOf: '高数/微积分-T1',
        now: variantTime,
      );
      expect(variantPass.ok, isTrue);

      final ledgerAfterAssistClear = await container.read(studyLedgerProvider.future);
      final cleared1 = ledgerAfterAssistClear.findByKey('高数/微积分-T1')!;
      expect(cleared1.status, StudyItemStatus.independentPass);
      expect(cleared1.assisted, isFalse);
      expect(cleared1.seenAnswer, isFalse);
      expect(cleared1.clearedBy, '高数/微积分-T1-变式1');
      expect(cleared1.reviewStage, 0);
      expect(cleared1.nextReviewAt, '2027-01-02T10:05:00.000Z');

      final unblockedRetest = await writer.recordRetest(
        key: '高数/微积分-T1',
        passed: true,
        now: variantTime.add(const Duration(days: 1)),
      );
      expect(unblockedRetest.ok, isTrue);
      expect(unblockedRetest.item?.reviewStage, 1);

      // 2. independent_pass followed by view -> also cleared cleanly by variant.
      await writer.recordIndependentPass(key: '高数/微积分-T2', now: t0);
      final viewed = await writer.recordView(key: '高数/微积分-T2', now: t0.add(const Duration(minutes: 1)));
      expect(viewed.item?.status, StudyItemStatus.independentPass);
      expect(viewed.item?.seenAnswer, isTrue);

      final blockedViewRetest = await writer.recordRetest(
        key: '高数/微积分-T2',
        passed: true,
        now: t0.add(const Duration(days: 1)),
      );
      expect(blockedViewRetest.ok, isFalse);
      expect(blockedViewRetest.blocked, 'assisted_attempt');

      await writer.recordIndependentPass(
        key: '高数/微积分-T2-变式1',
        variantOf: '高数/微积分-T2',
        now: variantTime,
      );
      final ledgerAfterViewClear = await container.read(studyLedgerProvider.future);
      final cleared2 = ledgerAfterViewClear.findByKey('高数/微积分-T2')!;
      expect(cleared2.seenAnswer, isFalse);
      expect(cleared2.assisted, isFalse);
      expect(cleared2.clearedBy, '高数/微积分-T2-变式1');

      final unblockedViewRetest = await writer.recordRetest(
        key: '高数/微积分-T2',
        passed: true,
        now: variantTime.add(const Duration(days: 1)),
      );
      expect(unblockedViewRetest.ok, isTrue);
    });

    test('P1-4: lock uses random token, never unlinks foreign lock, and fails fast on non-EEXIST', () async {
      final ledgerFile = guestFs.file('${GuestFs.dshHome}/dsh-edu/ledger.json');
      final lockFile = File('${ledgerFile.path}.lock');

      // 1. Verify lock contains random pid:hex token and finally refuses to delete a foreign token.
      String? observedToken;
      final tokenWriter = StudyLedgerLocalWriter.forFs(
        guestFs,
        onChanged: () {
          observedToken = lockFile.readAsStringSync().trim();
          // Simulate another process reclaiming the lock with its own token before finally runs.
          lockFile.writeAsStringSync('99999:deadbeefcafebabe\n', flush: true);
        },
      );
      final res = await tokenWriter.recordAssist(
        key: '高数/锁测试-T1',
        now: DateTime.utc(2026, 12, 31, 10, 0, 0),
      );
      expect(res.ok, isTrue);
      expect(observedToken, matches(RegExp(r'^\d+:[0-9a-f]{16}$')));
      expect(lockFile.existsSync(), isTrue);
      expect(lockFile.readAsStringSync().trim(), '99999:deadbeefcafebabe');

      // 2. Stale lock (>10s old) is reclaimed and cleaned up normally.
      lockFile.setLastModifiedSync(DateTime.now().subtract(const Duration(seconds: 20)));
      final normalWriter = StudyLedgerLocalWriter.forFs(guestFs);
      final afterStale = await normalWriter.recordAssist(
        key: '高数/锁测试-T2',
        now: DateTime.utc(2026, 12, 31, 10, 1, 0),
      );
      expect(afterStale.ok, isTrue);
      expect(lockFile.existsSync(), isFalse);

      // 3. Non-EEXIST error (EACCES on read-only directory) fails fast without spinning 2s.
      if (!Platform.isWindows) {
        final ledgerDir = ledgerFile.parent;
        Process.runSync('chmod', ['0555', ledgerDir.path]);
        try {
          final sw = Stopwatch()..start();
          final denied = await normalWriter.recordAssist(
            key: '高数/权限测试-T3',
            now: DateTime.utc(2026, 12, 31, 10, 2, 0),
          );
          sw.stop();
          // Skip assertion only when running as root (where chmod 0555 still allows writes).
          if (!denied.ok) {
            expect(denied.error, startsWith('ledger_lock_failed:'));
            expect(sw.elapsedMilliseconds, lessThan(500));
          }
        } finally {
          Process.runSync('chmod', ['0755', ledgerDir.path]);
        }
      }
    });

    test('P2-4: formats UTC millisecond ISO (.123Z) matching ledger.mjs and compares via DateTime.tryParse', () async {
      final writer = container.read(studyLedgerWriterProvider);
      final precise = DateTime.utc(2026, 12, 31, 10, 0, 0, 123, 789).toLocal();
      final passed = await writer.recordIndependentPass(key: '高数/时间-T1', now: precise);
      expect(passed.ok, isTrue);
      expect(passed.item?.updatedAt, '2026-12-31T10:00:00.123Z');
      expect(passed.item?.nextReviewAt, '2027-01-01T10:00:00.123Z');

      // resumeItem uses DateTime.tryParse rather than lexicographic string order
      // (where 'Z' > '.' and '+08:00' wall-clock > UTC would pick the wrong item).
      final mixedIso = StudyLedger.parse('''
{
  "v": 1,
  "items": [
    {"key": "高数/A", "sessionId": "", "status": "needs_review", "assisted": false, "updatedAt": "2026-12-31T10:00:00Z"},
    {"key": "高数/B", "sessionId": "", "status": "needs_review", "assisted": false, "updatedAt": "2026-12-31T10:00:00.500Z"},
    {"key": "高数/C", "sessionId": "", "status": "needs_review", "assisted": false, "updatedAt": "2026-12-31T18:00:00+08:00"}
  ]
}
''');
      expect(mixedIso.resumeItem?.key, '高数/B');

      // isDueForRetest parses timezone offsets accurately.
      final tzItem = StudyLedger.parse('''
{
  "v": 1,
  "items": [
    {"key": "高数/时区", "sessionId": "", "status": "independent_pass", "assisted": false, "updatedAt": "2026-12-30T10:00:00.000Z", "nextReviewAt": "2026-12-31T18:00:00+08:00"}
  ]
}
''').items.single;
      expect(tzItem.isDueForRetest(DateTime.utc(2026, 12, 31, 9, 59, 59)), isFalse);
      expect(tzItem.isDueForRetest(DateTime.utc(2026, 12, 31, 10, 0, 0)), isTrue);
    });
  });
}
