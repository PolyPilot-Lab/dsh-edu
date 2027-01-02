import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_fsrs_scheduler.dart';
import 'package:dsh_app/edu/edu_fsrs_store.dart';
import 'package:dsh_app/state/edu_fsrs_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledFsrsStore extends EduFsrsStore {
  _ControlledFsrsStore({required super.rootDir});

  final Map<String, Completer<EduFsrsStoreSnapshot>> pendingLoads = {};
  bool failNextUpdate = false;
  int loadCalls = 0;
  int updateCalls = 0;

  @override
  Future<EduFsrsStoreSnapshot> load(String hostScope) async {
    loadCalls++;
    final gate = pendingLoads.remove(hostScope);
    if (gate != null) {
      return gate.future;
    }
    return super.load(hostScope);
  }

  @override
  Future<({EduFsrsStoreSnapshot snapshot, int revision})> update(
    String hostScope,
    EduFsrsStoreSnapshot Function(EduFsrsStoreSnapshot current) transform,
  ) async {
    updateCalls++;
    if (failNextUpdate) {
      failNextUpdate = false;
      throw const FileSystemException('simulated disk write failure');
    }
    return super.update(hostScope, transform);
  }
}

class _TestHostScopeNotifier extends Notifier<String> {
  _TestHostScopeNotifier(this._initial);
  final String _initial;

  @override
  String build() => _initial;

  void switchTo(String next) => state = next;
}

void main() {
  final baseTime = DateTime.utc(2027, 1, 10, 9, 0);

  group('EduFsrsRecord JSON & repeat-slip / anti-self-deception invariants', () {
    test('JSON round-trip preserves all fields and degrades gracefully on malformed input', () {
      final record = EduFsrsRecord(
        key: '高数/中值定理-1',
        subject: '高等数学',
        title: '中值定理-1',
        stability: 4.25,
        difficulty: 6.4,
        reps: 3,
        lapses: 2,
        lastReviewedAt: baseTime,
        lastRating: EduFsrsRating.hard,
        mistakeCounts: const {'domain_or_boundary': 2, 'feynman_gap': 1},
        recentWrongs: 2,
        settledFreshQuestionIds: const ['v1', '高数/中值定理-1', 'v1', '  '],
        repeatSlipEscalated: true,
        sourceKind: EduFsrsSourceKind.feynman,
        everAssisted: true,
        lastReviewWasAssisted: false,
        independentPassCount: 1,
      );

      // Sanitizes same-key, blank, and duplicate fresh IDs.
      expect(record.settledFreshQuestionIds, const ['v1']);
      expect(record.remainingFreshVariantsToClear, 1);
      expect(record.totalMistakes, 3);

      final snapshot = EduFsrsStoreSnapshot(records: {record.key: record});
      final roundTrip = EduFsrsStoreSnapshot.parse(snapshot.toJsonString());
      expect(roundTrip, snapshot);
      expect(roundTrip.recordByKey(record.key), record);

      expect(EduFsrsStoreSnapshot.parse(null), EduFsrsStoreSnapshot.empty);
      expect(EduFsrsStoreSnapshot.parse(''), EduFsrsStoreSnapshot.empty);
      expect(EduFsrsStoreSnapshot.parse('{corrupt'), EduFsrsStoreSnapshot.empty);
      expect(EduFsrsStoreSnapshot.fromJson({'v': 99, 'records': []}), EduFsrsStoreSnapshot.empty);

      // Valid v:1 envelope keeps valid rows and drops damaged rows.
      final partial = EduFsrsStoreSnapshot.fromJson({
        'v': 1,
        'records': [
          {'key': '', 'subject': 'x', 'title': 't', 'stability': 1, 'difficulty': 5},
          {'key': 'bad/neg', 'subject': 'x', 'title': 't', 'stability': -2, 'difficulty': 5},
          record.toJson(),
        ],
      });
      expect(partial.length, 1);
      expect(partial.recordByKey(record.key), record);
    });

    test('repeat-slip escalates at recentWrongs >= 2 and clears only after 2 distinct fresh variants independently', () {
      var rec = EduFsrsRecord.initial(
        key: '线代/特征值对角化',
        subject: '线性代数',
        title: '特征值对角化',
      );

      // 1st wrong: not escalated yet.
      final r1 = rec.applyReview(
        rating: EduFsrsRating.again,
        now: baseTime,
        sourceKind: EduFsrsSourceKind.closedBook,
        mistakeTag: 'concept_confusion',
      );
      rec = r1.record;
      expect(rec.recentWrongs, 1);
      expect(rec.repeatSlipEscalated, isFalse);
      expect(r1.triggeredEscalation, isFalse);
      expect(rec.mistakeCounts['concept_confusion'], 1);

      // 2nd wrong: escalates!
      final r2 = rec.applyReview(
        rating: EduFsrsRating.again,
        now: baseTime.add(const Duration(days: 1)),
        sourceKind: EduFsrsSourceKind.mockExam,
        mistakeTag: 'concept_confusion',
      );
      rec = r2.record;
      expect(rec.recentWrongs, 2);
      expect(rec.repeatSlipEscalated, isTrue);
      expect(r2.triggeredEscalation, isTrue);
      expect(rec.remainingFreshVariantsToClear, 2);
      expect(rec.isCurrentlyIndependentPass, isFalse);

      // Re-passing the SAME original problem (null or key itself) cannot clear escalation.
      final sameOrigNull = rec.applyReview(
        rating: EduFsrsRating.easy,
        now: baseTime.add(const Duration(days: 2)),
      );
      rec = sameOrigNull.record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, isEmpty);

      final sameOrigKey = rec.applyReview(
        rating: EduFsrsRating.easy,
        now: baseTime.add(const Duration(days: 3)),
        freshQuestionId: rec.key,
      );
      rec = sameOrigKey.record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, isEmpty);

      // 1st distinct fresh variant passed independently.
      final fresh1 = rec.applyReview(
        rating: EduFsrsRating.good,
        now: baseTime.add(const Duration(days: 4)),
        freshQuestionId: '线代/特征值变式-A',
      );
      rec = fresh1.record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, const ['线代/特征值变式-A']);
      expect(rec.remainingFreshVariantsToClear, 1);

      // Re-passing the SAME fresh variant 'A' does NOT count twice!
      final fresh1Dup = rec.applyReview(
        rating: EduFsrsRating.easy,
        now: baseTime.add(const Duration(days: 5)),
        freshQuestionId: '线代/特征值变式-A',
      );
      rec = fresh1Dup.record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, const ['线代/特征值变式-A']);

      // A lapse breaks the consecutive fresh-variant streak!
      final relapse = rec.applyReview(
        rating: EduFsrsRating.again,
        now: baseTime.add(const Duration(days: 6)),
        freshQuestionId: '线代/特征值变式-B',
      );
      rec = relapse.record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, isEmpty);
      expect(rec.recentWrongs, 3);

      // Now pass 2 consecutive distinct fresh variants independently -> clears escalation!
      rec = rec
          .applyReview(
            rating: EduFsrsRating.good,
            now: baseTime.add(const Duration(days: 7)),
            freshQuestionId: '线代/特征值变式-C',
          )
          .record;
      expect(rec.repeatSlipEscalated, isTrue);
      expect(rec.settledFreshQuestionIds, const ['线代/特征值变式-C']);

      final cleared = rec.applyReview(
        rating: EduFsrsRating.good,
        now: baseTime.add(const Duration(days: 8)),
        freshQuestionId: '线代/特征值变式-D',
      );
      rec = cleared.record;
      expect(cleared.clearedEscalation, isTrue);
      expect(rec.repeatSlipEscalated, isFalse);
      expect(rec.recentWrongs, 0);
      expect(rec.settledFreshQuestionIds, const ['线代/特征值变式-C', '线代/特征值变式-D']);
      expect(rec.isCurrentlyIndependentPass, isTrue);
    });

    test('anti-self-deception: assisted/peeked reviews cap rating at hard and never earn fresh-variant credit', () {
      var rec = EduFsrsRecord.initial(
        key: '高数/分部积分',
        subject: '高等数学',
        title: '分部积分',
      );

      // Assisted review claiming easy -> capped at hard, zero independent pass.
      final assistedEasy = rec.applyReview(
        rating: EduFsrsRating.easy,
        now: baseTime,
        assisted: true,
        freshQuestionId: '高数/分部积分-v1',
      );
      expect(assistedEasy.effectiveRating, EduFsrsRating.hard);
      expect(assistedEasy.ratingWasCapped, isTrue);
      expect(assistedEasy.record.lastRating, EduFsrsRating.hard);
      expect(assistedEasy.record.everAssisted, isTrue);
      expect(assistedEasy.record.lastReviewWasAssisted, isTrue);
      expect(assistedEasy.record.independentPassCount, 0);
      expect(assistedEasy.record.isCurrentlyIndependentPass, isFalse);
      expect(assistedEasy.record.isViewedOrAssistedOnly, isTrue);

      // Escalate with 2 wrongs, pass 1 fresh variant cleanly, then attempt 2nd variant while peeking.
      rec = assistedEasy.record
          .applyReview(rating: EduFsrsRating.again, now: baseTime.add(const Duration(days: 1)))
          .record
          .applyReview(rating: EduFsrsRating.again, now: baseTime.add(const Duration(days: 2)))
          .record;
      expect(rec.repeatSlipEscalated, isTrue);

      rec = rec
          .applyReview(
            rating: EduFsrsRating.good,
            now: baseTime.add(const Duration(days: 3)),
            freshQuestionId: '高数/分部积分-v1',
          )
          .record;
      expect(rec.settledFreshQuestionIds, const ['高数/分部积分-v1']);

      final peekedPass = rec.applyReview(
        rating: EduFsrsRating.good,
        now: baseTime.add(const Duration(days: 4)),
        peeked: true,
        freshQuestionId: '高数/分部积分-v2',
      );
      expect(peekedPass.effectiveRating, EduFsrsRating.hard);
      expect(peekedPass.ratingWasCapped, isTrue);
      expect(peekedPass.record.repeatSlipEscalated, isTrue);
      expect(peekedPass.record.settledFreshQuestionIds, const ['高数/分部积分-v1']);
      expect(peekedPass.record.isCurrentlyIndependentPass, isFalse);

      // Assisted + again stays again (never upgraded to hard).
      final assistedAgain = peekedPass.record.applyReview(
        rating: EduFsrsRating.again,
        now: baseTime.add(const Duration(days: 5)),
        assisted: true,
      );
      expect(assistedAgain.effectiveRating, EduFsrsRating.again);
      expect(assistedAgain.ratingWasCapped, isFalse);

      // Anti-self-deception: retrying the SAME key unassisted right after an
      // assisted/peeked attempt cannot promote to independentPass without a
      // structurally distinct fresh variant.
      final freshAssisted = EduFsrsRecord.initial(
        key: '高数/洛必达法则',
        subject: '高等数学',
        title: '洛必达法则',
      ).applyReview(rating: EduFsrsRating.good, now: baseTime, peeked: true).record;
      expect(freshAssisted.independentPassCount, 0);
      expect(freshAssisted.isViewedOrAssistedOnly, isTrue);

      final sameKeyRetry = freshAssisted.applyReview(
        rating: EduFsrsRating.easy,
        now: baseTime.add(const Duration(hours: 2)),
      );
      expect(sameKeyRetry.effectiveRating, EduFsrsRating.hard);
      expect(sameKeyRetry.record.independentPassCount, 0);
      expect(sameKeyRetry.record.isCurrentlyIndependentPass, isFalse);
      expect(sameKeyRetry.record.isViewedOrAssistedOnly, isTrue);

      // Passing a distinct fresh variant independently DOES earn independentPass.
      final freshVariantPass = sameKeyRetry.record.applyReview(
        rating: EduFsrsRating.good,
        now: baseTime.add(const Duration(days: 1)),
        freshQuestionId: '高数/洛必达法则-v1',
      );
      expect(freshVariantPass.effectiveRating, EduFsrsRating.good);
      expect(freshVariantPass.record.independentPassCount, 1);
      expect(freshVariantPass.record.isCurrentlyIndependentPass, isTrue);
    });
  });

  group('EduFsrsStore disk atomicity, queue serialization & host isolation', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('edu_fsrs_store_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('atomic write leaves no temp files, persists across store instances, and isolates host scopes', () async {
      final store1 = EduFsrsStore(rootDir: () async => tempDir);
      final recA = EduFsrsRecord.initial(key: '高数/极限-1', subject: '高等数学', title: '极限-1')
          .applyReview(rating: EduFsrsRating.good, now: baseTime)
          .record;
      final recB = EduFsrsRecord.initial(key: '物理/动量-1', subject: '大学物理', title: '动量-1')
          .applyReview(rating: EduFsrsRating.hard, now: baseTime)
          .record;

      const scopeA = 'local:default';
      const scopeB = 'ssh://../tricky/scope 大学主机';

      await store1.save(scopeA, EduFsrsStoreSnapshot(records: {recA.key: recA}));
      await store1.save(scopeB, EduFsrsStoreSnapshot(records: {recB.key: recB}));

      // Verify zero stray .tmp.* files anywhere under tempDir.
      final allFiles = tempDir.listSync(recursive: true).whereType<File>().toList();
      expect(allFiles.where((f) => f.path.contains('.tmp.')), isEmpty);
      expect(allFiles, hasLength(2));

      // Fresh store instance reloads exact isolated data.
      final store2 = EduFsrsStore(rootDir: () async => tempDir);
      final loadedA = await store2.load(scopeA);
      final loadedB = await store2.load(scopeB);
      expect(loadedA.records.keys, const ['高数/极限-1']);
      expect(loadedA.recordByKey('高数/极限-1'), recA);
      expect(loadedB.records.keys, const ['物理/动量-1']);
      expect(loadedB.recordByKey('物理/动量-1'), recB);

      // Clearing scopeA leaves scopeB untouched.
      await store2.clear(scopeA);
      expect((await store2.load(scopeA)).isEmpty, isTrue);
      expect((await store2.load(scopeB)).recordByKey('物理/动量-1'), recB);
    });

    test('a delayed root lookup cannot reorder an update past a clear by another store', () async {
      final root = Completer<Directory>();
      final slow = EduFsrsStore(rootDir: () => root.future);
      final fast = EduFsrsStore(rootDir: () async => tempDir);
      final record = EduFsrsRecord.initial(key: 'math/q', subject: 'math', title: 'q');
      final update = slow.update('A', (current) => current.upsert(record));
      final clear = fast.clear('A');

      // Let the fast lookup drain while A is blocked. Other hosts must still make progress.
      await fast.load('B');
      root.complete(tempDir);
      final written = await update;
      expect(await clear, greaterThan(written.revision));
      expect((await fast.load('A')).records, isEmpty);
    });

    test('concurrent updates serialize through EduPersistenceQueue without lost writes', () async {
      final storeA = EduFsrsStore(rootDir: () async => tempDir);
      final storeB = EduFsrsStore(rootDir: () async => tempDir);
      const scope = 'host-concurrent';

      await Future.wait([
        for (var i = 0; i < 20; i++)
          (i.isEven ? storeA : storeB).update(scope, (current) {
            final rec = EduFsrsRecord.initial(
              key: '高数/题$i',
              subject: '高等数学',
              title: '题$i',
            ).applyReview(rating: EduFsrsRating.good, now: baseTime.add(Duration(minutes: i))).record;
            return current.upsert(rec);
          }),
      ]);

      final finalSnapshot = await storeA.load(scope);
      expect(finalSnapshot.length, 20);
      for (var i = 0; i < 20; i++) {
        expect(finalSnapshot.recordByKey('高数/题$i'), isNotNull);
      }
    });
  });

  group('Exam-date parsing & pre-exam interval compression', () {
    test('calendarDaysUntilExam & parseEduExamDateInstantUtc handle today, future, past, and invalid dates', () {
      final midday = DateTime.utc(2027, 1, 10, 15, 30);
      expect(calendarDaysUntilExam('2027-01-10', midday), 0);
      expect(calendarDaysUntilExam('2027-01-13', midday), 3);
      expect(calendarDaysUntilExam('2027-01-08', midday), -2);
      expect(calendarDaysUntilExam('2027-02-30', midday), isNull);
      expect(calendarDaysUntilExam('not-a-date', midday), isNull);

      // Same-day exam is NOT treated as past even at 15:30.
      final todayInstant = parseEduExamDateInstantUtc('2027-01-10', now: midday);
      expect(todayInstant, midday);

      // 3 days out gives exact 3-day horizon from now.
      final threeDaysInstant = parseEduExamDateInstantUtc('2027-01-13', now: midday);
      expect(threeDaysInstant, midday.add(const Duration(days: 3)));
    });

    test('recommendedReviewBeforeExam compresses review when R(t_exam) falls below desiredRetention', () {
      final card = EduFsrsCardState(
        key: '高数/泰勒展开',
        subject: '高等数学',
        title: '泰勒展开',
        stabilityDays: 3.0,
        difficulty: 5.0,
        reps: 2,
        lastReviewedAt: baseTime,
        lastRating: EduFsrsRating.good,
      );

      // Normal due at R=0.9 is baseTime + 3d.
      // Exam is 4 days away -> R(t_exam) < 0.90 -> compressed to <= halfway (baseTime + 2d).
      final examIn4Days = baseTime.add(const Duration(days: 4));
      final compressed = recommendedReviewBeforeExam(card, now: baseTime, examDate: examIn4Days);
      expect(compressed, isNotNull);
      expect(compressed!.isBefore(card.nextDueAt()!), isTrue);
      expect(compressed, baseTime.add(const Duration(days: 2)));

      // Exam is 2 days away -> R(2d, S=3d) > 0.90 -> no compression needed.
      final examIn2Days = baseTime.add(const Duration(days: 2));
      final uncompressed = recommendedReviewBeforeExam(card, now: baseTime, examDate: examIn2Days);
      expect(uncompressed, card.nextDueAt());
    });
  });

  group('eduFsrsStateProvider integration, race safety & multi-subject readiness', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('edu_fsrs_state_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final local = eduHostScopeOf(HostRef.local, null);
    final remote = eduHostScopeOf(const HostRef.relay('other'), null);
    final scope = NotifierProvider<_TestHostScopeNotifier, String>(() => _TestHostScopeNotifier(local));

    Future<ProviderContainer> start(
      EduFsrsStore store, {
      StudyItemStatus? status,
      Future<void>? initialLedgerGate,
    }) async {
      // Production has one device file, not a ledger per active host.
      final file = File('${tempDir.path}/ledger.json');
      await file.writeAsString(jsonEncode({
        'v': 1,
        'items': [
          if (status != null)
            {
              'key': 'math/q',
              'status': status.wireValue,
              'updatedAt': baseTime.subtract(const Duration(days: 1)).toIso8601String(),
            },
        ],
      }));
      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWith((ref) => ref.watch(scope)),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tempDir)),
          studyLedgerFileProvider.overrideWith((ref) async {
            await initialLedgerGate;
            return file;
          }),
        ],
      );
      addTearDown(container.dispose);
      container.listen(studyLedgerProvider, (_, _) {});
      container.listen(eduFsrsStateProvider, (_, _) {});
      await container.read(eduBookshelfProvider.notifier).ready;
      if (initialLedgerGate == null) await container.read(studyLedgerProvider.future);
      return container;
    }

    for (final status in [StudyItemStatus.viewed, StudyItemStatus.independentPass]) {
      test('queued review seeds $status loaded after submission but before the write', () async {
        final ledger = Completer<void>();
        final root = Completer<Directory>();
        final store = _ControlledFsrsStore(rootDir: () => root.future);
        store.pendingLoads[local] = Completer<EduFsrsStoreSnapshot>()..complete(EduFsrsStoreSnapshot.empty);
        final container = await start(store, status: status, initialLedgerGate: ledger.future);
        final notifier = container.read(eduFsrsStateProvider.notifier);
        await notifier.ready;
        expect(container.read(studyLedgerProvider).isLoading, isTrue);
        final write = notifier.recordFeynmanGap(key: 'math/q', subject: 'math', title: 'q');
        ledger.complete();
        await container.read(studyLedgerProvider.future);
        if (status == StudyItemStatus.independentPass) {
          container.read(scope.notifier).switchTo(remote);
          expect(container.read(eduFsrsStateProvider).hostScope, remote);
          expect(container.read(eduFsrsStateProvider).totalTrackedCount, 0);
        }
        root.complete(tempDir);
        await write;
        await notifier.ready;

        final saved = (await store.load(local)).recordByKey('math/q')!;
        expect(saved.everAssisted, status == StudyItemStatus.viewed);
        expect(saved.independentPassCount, status == StudyItemStatus.independentPass ? 1 : 0);
      });
    }

    test('an unresolved ledger does not block a review or let it overtake a later clear', () async {
      final ledger = Completer<void>();
      final store = EduFsrsStore(rootDir: () async => tempDir);
      final container = await start(store, initialLedgerGate: ledger.future);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;
      final write = notifier.recordFeynmanGap(key: 'math/q', subject: 'math', title: 'q');
      final clear = notifier.clearCurrentScope();
      await (write, clear).wait.timeout(const Duration(seconds: 5));
      ledger.complete();
      await container.read(studyLedgerProvider.future);
      expect((await store.load(local)).records, isEmpty);
      expect(container.read(eduFsrsStateProvider).records, isEmpty);
    });

    test('self-checks need consolidation and grant no independent credit when seeding a review', () async {
      final store = EduFsrsStore(rootDir: () async => tempDir);
      final container = await start(store, status: StudyItemStatus.selfChecked);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;
      final before = container.read(eduFsrsStateProvider);
      await notifier.recordFeynmanGap(key: 'math/q', subject: 'math', title: 'q');
      final saved = (await store.load(local)).recordByKey('math/q')!;
      expect([before.independentPassCount, before.needsConsolidationCount, saved.independentPassCount], [0, 1, 0]);
    });

    for (final status in [StudyItemStatus.independentPass, StudyItemStatus.viewed]) {
      test('remote readiness and queued review ignore local $status for the same key', () async {
        final ledger = status == StudyItemStatus.viewed ? Completer<void>() : null;
        final root = Completer<Directory>();
        final store = _ControlledFsrsStore(rootDir: () => root.future);
        for (final host in [local, remote]) {
          store.pendingLoads[host] = Completer<EduFsrsStoreSnapshot>()..complete(EduFsrsStoreSnapshot.empty);
        }
        final container = await start(store, status: status, initialLedgerGate: ledger?.future);
        final notifier = container.read(eduFsrsStateProvider.notifier);
        await notifier.ready;
        container.read(scope.notifier).switchTo(remote);
        expect(container.read(eduFsrsStateProvider).hostScope, remote);
        await notifier.ready;
        final write = notifier.recordFeynmanGap(key: 'math/q', subject: 'math', title: 'q');
        ledger?.complete();
        expect((await container.read(studyLedgerProvider.future)).items.single.status, status);
        final remoteCount = container.read(eduFsrsStateProvider).totalTrackedCount;
        container.read(scope.notifier).switchTo(local);
        expect(container.read(eduFsrsStateProvider).hostScope, local);
        root.complete(tempDir);
        await write;
        await notifier.ready;
        final saved = (await store.load(remote)).recordByKey('math/q')!;
        expect(saved.independentPassCount, 0);
        expect(saved.everAssisted, isFalse);
        expect(remoteCount, 0);
        expect(container.read(eduFsrsStateProvider).totalTrackedCount, 1);
        expect(container.read(eduFsrsStateProvider).records, isEmpty);
        expect((await store.load(local)).records, isEmpty);
      });
    }

    test('a failed first write does not invalidate the pending initial snapshot', () async {
      final store = _ControlledFsrsStore(rootDir: () async => tempDir);
      final load = store.pendingLoads[local] = Completer<EduFsrsStoreSnapshot>();
      final container = await start(store);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      store.failNextUpdate = true;
      await expectLater(
        notifier.recordFeynmanGap(key: 'math/q', subject: 'math', title: 'q'),
        throwsA(isA<FileSystemException>()),
      );
      final existing = EduFsrsRecord.initial(key: 'math/old', subject: 'math', title: 'old');
      load.complete(EduFsrsStoreSnapshot.empty.upsert(existing));
      await notifier.ready;
      final state = container.read(eduFsrsStateProvider);
      expect(state.loaded, isTrue);
      expect(state.records, {existing.key: existing});
    });

    test('stale async load never clobbers newer mutation or switched host scope', () async {
      final fsrsDir = Directory('${tempDir.path}/fsrs');
      final shelfDir = Directory('${tempDir.path}/shelf');
      final store = _ControlledFsrsStore(rootDir: () async => fsrsDir);
      final staleLoadGate = Completer<EduFsrsStoreSnapshot>();
      store.pendingLoads['scope-A'] = staleLoadGate;

      final scopeProvider = NotifierProvider<_TestHostScopeNotifier, String>(
        () => _TestHostScopeNotifier('scope-A'),
      );

      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWith((ref) => ref.watch(scopeProvider)),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => shelfDir)),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      );
      addTearDown(container.dispose);

      // Keep provider alive and trigger initial load (currently paused on staleLoadGate).
      final sub = container.listen(eduFsrsStateProvider, (_, _) {});
      addTearDown(sub.close);
      expect(container.read(eduFsrsStateProvider).loaded, isFalse);

      // Perform a newer mutation BEFORE the initial disk load resolves.
      await container.read(eduFsrsStateProvider.notifier).recordReview(
            key: '高数/新复测题',
            subject: '高等数学',
            title: '新复测题',
            rating: EduFsrsRating.good,
          );
      expect(container.read(eduFsrsStateProvider).recordByKey('高数/新复测题'), isNotNull);

      // Now resolve the stale load with an outdated record -> MUST be dropped!
      final staleRecord = EduFsrsRecord.initial(key: '高数/旧缓存题', subject: '高等数学', title: '旧缓存题');
      staleLoadGate.complete(EduFsrsStoreSnapshot(records: {staleRecord.key: staleRecord}));
      await Future<void>.delayed(Duration.zero);

      final afterStale = container.read(eduFsrsStateProvider);
      expect(afterStale.recordByKey('高数/新复测题'), isNotNull);
      expect(afterStale.recordByKey('高数/旧缓存题'), isNull);

      // Host scope switch isolation: pause scope-B load, switch to scope-C, resolve scope-B late.
      final scopeBGate = Completer<EduFsrsStoreSnapshot>();
      store.pendingLoads['scope-B'] = scopeBGate;
      container.read(scopeProvider.notifier).switchTo('scope-B');
      expect(container.read(eduFsrsStateProvider).hostScope, 'scope-B');
      expect(container.read(eduFsrsStateProvider).records, isEmpty);

      container.read(scopeProvider.notifier).switchTo('scope-C');
      expect(container.read(eduFsrsStateProvider).hostScope, 'scope-C');

      scopeBGate.complete(EduFsrsStoreSnapshot(records: {staleRecord.key: staleRecord}));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduFsrsStateProvider).hostScope, 'scope-C');
      expect(container.read(eduFsrsStateProvider).records, isEmpty);
    });

    test('concurrent mutation where second write fails preserves first durable write', () async {
      final fsrsDir = Directory('${tempDir.path}/fsrs');
      final shelfDir = Directory('${tempDir.path}/shelf');
      final store = _ControlledFsrsStore(rootDir: () async => fsrsDir);

      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWithValue('scope-fail'),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => shelfDir)),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(eduFsrsStateProvider, (_, _) {});
      addTearDown(sub.close);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;

      await notifier.recordReview(
        key: '高数/稳固题',
        subject: '高等数学',
        title: '稳固题',
        rating: EduFsrsRating.good,
      );
      store.failNextUpdate = true;

      await expectLater(
        notifier.recordReview(
          key: '高数/失败写入题',
          subject: '高等数学',
          title: '失败写入题',
          rating: EduFsrsRating.again,
        ),
        throwsA(isA<FileSystemException>()),
      );

      final st = container.read(eduFsrsStateProvider);
      expect(st.recordByKey('高数/稳固题'), isNotNull);
      expect(st.recordByKey('高数/失败写入题'), isNull);
    });

    test('syncs FSRS store + studyLedgerProvider + eduBookshelfProvider examDateIso with honest counts & sorting',
        () async {
      final fsrsDir = Directory('${tempDir.path}/fsrs');
      final shelfDir = Directory('${tempDir.path}/shelf');
      final store = EduFsrsStore(rootDir: () async => fsrsDir);
      final shelfRepo = EduBookshelfRepository(rootDir: () async => shelfDir);

      // Seed bookshelf with 3 subjects:
      // - 线性代数: exam in 2 days (nearest!)
      // - 高等数学 (renamed from ledger alias '高数'): exam in 10 days
      // - 概率统计: no exam date yet
      // - 物理实验: archived (excluded from overall finals dashboard)
      await shelfRepo.save(
        EduBookshelfState(
          books: [
            EduSubjectBook(
              id: 'subj_math',
              name: '高等数学',
              ledgerSubject: '高数',
              accentIndex: 0,
              examDateIso: '2027-01-20',
              updatedAt: baseTime.toIso8601String(),
            ),
            EduSubjectBook(
              id: 'subj_la',
              name: '线性代数',
              accentIndex: 1,
              examDateIso: '2027-01-12',
              updatedAt: baseTime.toIso8601String(),
            ),
            EduSubjectBook(
              id: 'subj_prob',
              name: '概率统计',
              accentIndex: 2,
              updatedAt: baseTime.toIso8601String(),
            ),
            EduSubjectBook(
              id: 'subj_arch',
              name: '物理实验',
              accentIndex: 3,
              examDateIso: '2027-01-11',
              updatedAt: baseTime.toIso8601String(),
              archived: true,
            ),
          ],
          activeSubjectId: 'subj_math',
        ),
      );

      final ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高数/账本仅看过题',
            subject: '高数',
            title: '账本仅看过题',
            sessionId: 's1',
            status: StudyItemStatus.viewed,
            assisted: false,
            seenAnswer: true,
            updatedAt: baseTime.toIso8601String(),
          ),
          StudyLedgerItem(
            key: '高数/账本独立过题',
            subject: '高数',
            title: '账本独立过题',
            sessionId: 's1',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: baseTime.subtract(const Duration(days: 1)).toIso8601String(),
            nextReviewAt: baseTime.add(const Duration(days: 6)).toIso8601String(),
            reviewStage: 2,
          ),
          StudyLedgerItem(
            key: '物理实验/归档题',
            subject: '物理实验',
            title: '归档题',
            sessionId: 's9',
            status: StudyItemStatus.viewed,
            assisted: false,
            updatedAt: baseTime.toIso8601String(),
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWithValue(eduHostScopeOf(HostRef.thisComputer, null)),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(shelfRepo),
          studyLedgerProvider.overrideWith((ref) async => ledger),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(eduFsrsStateProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(eduBookshelfProvider.notifier).ready;
      await container.read(studyLedgerProvider.future);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;

      // Cross-lesson escalation: mock miss + Feynman gap on the same concept -> repeatSlipEscalated!
      await notifier.recordMockItemOutcome(
        key: '线代/正交对角化',
        subject: '线性代数',
        title: '正交对角化',
        correct: false,
        mistakeTag: 'domain_or_boundary',
        now: baseTime.subtract(const Duration(days: 1)),
      );
      final feynmanOut = await notifier.recordFeynmanGap(
        key: '线代/正交对角化',
        subject: '线性代数',
        title: '正交对角化',
        gapFlag: 'missingBoundary',
        peekedReference: true,
        now: baseTime,
      );
      expect(feynmanOut.triggeredEscalation, isTrue);
      expect(feynmanOut.record.sourceKind, EduFsrsSourceKind.feynman);
      expect(feynmanOut.record.mistakeCounts['domain_or_boundary'], 1);
      expect(feynmanOut.record.mistakeCounts['missingBoundary'], 1);

      // Assisted mock correct on 概率统计 -> capped at hard, counted in viewedOnly (NOT independentPass!).
      final assistedMock = await notifier.recordMockItemOutcome(
        key: '概率/贝叶斯公式',
        subject: '概率统计',
        title: '贝叶斯公式',
        correct: true,
        assisted: true,
        now: baseTime.subtract(const Duration(days: 2)),
      );
      expect(assistedMock.effectiveRating, EduFsrsRating.hard);
      expect(assistedMock.record.isCurrentlyIndependentPass, isFalse);

      // Unassisted confident mock correct on 线性代数.
      final cleanMock = await notifier.recordMockItemOutcome(
        key: '线代/秩不等式',
        subject: '线性代数',
        title: '秩不等式',
        correct: true,
        confident: true,
        now: baseTime.subtract(const Duration(days: 1)),
      );
      expect(cleanMock.effectiveRating, EduFsrsRating.easy);
      expect(cleanMock.record.isCurrentlyIndependentPass, isTrue);

      final st = container.read(eduFsrsStateProvider);
      final readiness = notifier.overallFinalsRadar();

      // Backdated reviews never rewind live dashboard clock behind eduFsrsClockProvider.
      expect(st.overallReadiness.generatedAt, baseTime);
      expect(st.avgExamRetention, readiness.avgExamRetention);

      // Archived subject excluded from overall finals list.
      expect(readiness.subjects.map((s) => s.subjectName).toList(), ['线性代数', '高等数学', '概率统计']);

      // Honest separation across all active items:
      // independentPass: 线代/秩不等式, 高数/账本独立过题 -> 2
      // viewedOnly: 高数/账本仅看过题, 概率/贝叶斯公式 (assisted only!) -> 2
      // needsConsolidation: 线代/正交对角化 (escalated lapse) -> 1
      expect(st.independentPassCount, 2);
      expect(st.viewedOnlyCount, 2);
      expect(st.needsConsolidationCount, 1);
      expect(st.totalTrackedCount, 5);
      expect(st.escalatedCount, 1);

      // Exam retention R(t_exam) is present for dated subjects, strictly null for undated subject.
      final la = readiness.subjects[0];
      final mathSubj = readiness.subjects[1];
      final prob = readiness.subjects[2];
      expect(la.daysUntilExam, 2);
      expect(la.avgExamRetention, isNotNull);
      expect(la.avgExamRetention!, lessThan(la.currentRetention));
      expect(mathSubj.daysUntilExam, 10);
      expect(mathSubj.avgExamRetention, isNotNull);
      expect(prob.daysUntilExam, isNull);
      expect(prob.avgExamRetention, isNull);
      expect(st.avgExamRetention, isNotNull);

      // radarForSubject resolves by book ID, display name, AND legacy ledger alias!
      final byId = notifier.radarForSubject('subj_math');
      final byName = notifier.radarForSubject('高等数学');
      final byAlias = notifier.radarForSubject('高数');
      expect(byId.totalCards, 2);
      expect(byName.totalCards, 2);
      expect(byAlias.totalCards, 2);
      expect(byId.subjects.single.examDaysRemaining, closeTo(10.0, 1e-6));

      // escalatedRepeatSlips filterable by book ID or subject name.
      expect(notifier.escalatedRepeatSlips().map((r) => r.key), ['线代/正交对角化']);
      expect(notifier.escalatedRepeatSlips(subjectId: 'subj_la').map((r) => r.key), ['线代/正交对角化']);
      expect(notifier.escalatedRepeatSlips(subjectId: 'subj_math'), isEmpty);

      // forgettingRiskMap uses R(t_exam) when dated: setting an exam date on 概率统计 raises projected risk!
      final riskBeforeExam = notifier.forgettingRiskMap(subjectId: 'subj_prob')['概率/贝叶斯公式']!;
      await container.read(eduBookshelfProvider.notifier).setExamDate('subj_prob', '2027-01-24');
      final riskWithExam = notifier.forgettingRiskMap(subjectId: 'subj_prob')['概率/贝叶斯公式']!;
      expect(riskWithExam, greaterThan(riskBeforeExam));

      // Independent mathematical FSRS-5 R(t_exam) oracle verification for 线性代数 (2 days out).
      final laRecords = [
        st.recordByKey('线代/正交对角化')!.toCardState(subjectOverride: '线性代数'),
        st.recordByKey('线代/秩不等式')!.toCardState(subjectOverride: '线性代数'),
      ];
      final examInstantLa = baseTime.add(const Duration(days: 2));
      var expectedWeighted = 0.0;
      var expectedWeightSum = 0.0;
      for (final card in laRecords) {
        final dtDays = examInstantLa.difference(card.lastReviewedAt!).inMicroseconds / Duration.microsecondsPerDay;
        final expectedR = math.pow(1.0 + (19.0 / 81.0) * dtDays / card.stabilityDays, -0.5).toDouble();
        expectedWeighted += expectedR * card.difficulty;
        expectedWeightSum += card.difficulty;
      }
      expect(la.avgExamRetention!, closeTo(expectedWeighted / expectedWeightSum, 1e-9));
    });

    test('reconciles later ledger downgrades (assisted_or_gap/needs_review/viewed/seenAnswer) without false mastery or inflated stability', () async {
      for (final scenario in [
        (name: 'assisted_or_gap', status: StudyItemStatus.assistedOrGap, assisted: true, seenAnswer: false),
        (name: 'needs_review', status: StudyItemStatus.needsReview, assisted: false, seenAnswer: false),
        (name: 'viewed', status: StudyItemStatus.viewed, assisted: false, seenAnswer: false),
        (name: 'seenAnswer', status: StudyItemStatus.independentPass, assisted: false, seenAnswer: true),
      ]) {
        final subDir = Directory('${tempDir.path}/downgrade_${scenario.name}');
        final store = EduFsrsStore(rootDir: () async => subDir);
        final shelfRepo = EduBookshelfRepository(rootDir: () async => Directory('${subDir.path}_shelf'));
        await shelfRepo.save(
          EduBookshelfState(
            books: [
              EduSubjectBook(
                id: 'subj_calc',
                name: '高数',
                examDateIso: '2027-01-15',
                updatedAt: baseTime.toIso8601String(),
              ),
            ],
          ),
        );

        final ledgerState = NotifierProvider<_TestLedgerNotifier, StudyLedger>(
          () => _TestLedgerNotifier(StudyLedger.empty),
        );
        final container = ProviderContainer(
          overrides: [
            eduHostScopeProvider.overrideWithValue(local),
            eduFsrsStoreProvider.overrideWithValue(store),
            eduFsrsClockProvider.overrideWithValue(() => baseTime),
            eduBookshelfRepoProvider.overrideWithValue(shelfRepo),
            studyLedgerProvider.overrideWith((ref) async => ref.watch(ledgerState)),
          ],
        );
        addTearDown(container.dispose);

        container.listen(eduFsrsStateProvider, (_, _) {});
        await container.read(eduBookshelfProvider.notifier).ready;
        await container.read(studyLedgerProvider.future);
        final notifier = container.read(eduFsrsStateProvider.notifier);
        await notifier.ready;

        // First earn a clean independent pass in FSRS with high stability (easy at T - 2d).
        await notifier.recordReview(
          key: '高数/泰勒展开',
          subject: '高数',
          title: '泰勒展开',
          rating: EduFsrsRating.easy,
          now: baseTime.subtract(const Duration(days: 2)),
        );
        final before = container.read(eduFsrsStateProvider);
        expect(before.independentPassCount, 1, reason: scenario.name);
        final beforeRisk = notifier.forgettingRiskMap()['高数/泰勒展开']!;

        // Later (T - 1d > T - 2d), ledger records a downgrade on the same key.
        container.read(ledgerState.notifier).setLedger(
          StudyLedger(
            items: [
              StudyLedgerItem(
                key: '高数/泰勒展开',
                subject: '高数',
                title: '泰勒展开',
                sessionId: 's1',
                status: scenario.status,
                assisted: scenario.assisted,
                seenAnswer: scenario.seenAnswer,
                updatedAt: baseTime.subtract(const Duration(days: 1)).toIso8601String(),
              ),
            ],
          ),
        );
        await container.read(studyLedgerProvider.future);
        await Future<void>.delayed(Duration.zero);

        final after = container.read(eduFsrsStateProvider);
        expect(after.independentPassCount, 0, reason: '${scenario.name} must never report false mastery');
        expect(after.needsConsolidationCount, 1, reason: '${scenario.name} must move previously passed item to needsConsolidation');
        final afterRisk = notifier.forgettingRiskMap()['高数/泰勒展开']!;
        expect(afterRisk, greaterThan(beforeRisk), reason: '${scenario.name} must downgrade FSRS stability/retention');

        // For viewed/assisted/seenAnswer downgrades, an unassisted same-key review cannot immediately reclaim independentPass.
        if (scenario.status != StudyItemStatus.needsReview) {
          await notifier.recordReview(
            key: '高数/泰勒展开',
            subject: '高数',
            title: '泰勒展开',
            rating: EduFsrsRating.good,
            now: baseTime,
          );
          final afterRetry = container.read(eduFsrsStateProvider);
          expect(afterRetry.recordByKey('高数/泰勒展开')!.isCurrentlyIndependentPass, isFalse, reason: scenario.name);
        }
      }
    });

    test('assistedOrGap ledger seeding preserves everAssisted and escalated/lapsed records are never downgraded to viewedOnly', () async {
      final store = EduFsrsStore(rootDir: () async => Directory('${tempDir.path}/order'));
      final ledgerState = NotifierProvider<_TestLedgerNotifier, StudyLedger>(
        () => _TestLedgerNotifier(
          StudyLedger(
            items: [
              StudyLedgerItem(
                key: '高数/级数判别',
                subject: '高数',
                title: '级数判别',
                sessionId: 's1',
                status: StudyItemStatus.assistedOrGap,
                assisted: false,
                seenAnswer: false,
                updatedAt: baseTime.subtract(const Duration(days: 3)).toIso8601String(),
              ),
            ],
          ),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWithValue(local),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tempDir)),
          studyLedgerProvider.overrideWith((ref) async => ref.watch(ledgerState)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(eduFsrsStateProvider, (_, _) {});
      await container.read(eduBookshelfProvider.notifier).ready;
      await container.read(studyLedgerProvider.future);
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;

      // 1st + 2nd lapse on assistedOrGap-seeded item -> preserves everAssisted AND escalates repeat-slip.
      await notifier.recordFeynmanGap(
        key: '高数/级数判别',
        subject: '高数',
        title: '级数判别',
        now: baseTime.subtract(const Duration(days: 2)),
      );
      final escalated = await notifier.recordFeynmanGap(
        key: '高数/级数判别',
        subject: '高数',
        title: '级数判别',
        now: baseTime.subtract(const Duration(days: 1)),
      );
      expect(escalated.record.everAssisted, isTrue);
      expect(escalated.record.repeatSlipEscalated, isTrue);

      // Later (T > T - 1d), student opens the answer in chat -> ledger marks viewed + seenAnswer.
      container.read(ledgerState.notifier).setLedger(
        StudyLedger(
          items: [
            StudyLedgerItem(
              key: '高数/级数判别',
              subject: '高数',
              title: '级数判别',
              sessionId: 's2',
              status: StudyItemStatus.viewed,
              assisted: false,
              seenAnswer: true,
              updatedAt: baseTime.toIso8601String(),
            ),
          ],
        ),
      );
      await container.read(studyLedgerProvider.future);
      await Future<void>.delayed(Duration.zero);

      final st = container.read(eduFsrsStateProvider);
      expect(st.escalatedCount, 1);
      expect(st.needsConsolidationCount, 1);
      expect(st.viewedOnlyCount, 0);
      expect(st.independentPassCount, 0);
    });

    test('same-day past full-timestamp exam is treated as past across readiness, radar, and forgettingRiskMap', () async {
      final afternoon = DateTime.utc(2027, 1, 10, 15, 0);
      final store = EduFsrsStore(rootDir: () async => Directory('${tempDir.path}/past_exam'));
      final shelfRepo = EduBookshelfRepository(rootDir: () async => Directory('${tempDir.path}/past_shelf'));
      await shelfRepo.save(
        EduBookshelfState(
          books: [
            EduSubjectBook(
              id: 'subj_morning',
              name: '早场高数',
              examDateIso: '2027-01-10T09:00:00Z',
              updatedAt: afternoon.toIso8601String(),
            ),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWithValue(local),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => afternoon),
          eduBookshelfRepoProvider.overrideWithValue(shelfRepo),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      );
      addTearDown(container.dispose);

      container.listen(eduFsrsStateProvider, (_, _) {});
      await container.read(eduBookshelfProvider.notifier).ready;
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;

      // Reviewed at 12:00 (after the 09:00 exam!): must NOT clamp negative elapsed time to R(t_exam) = 1.0.
      await notifier.recordReview(
        key: '早场高数/微积分',
        subject: '早场高数',
        title: '微积分',
        rating: EduFsrsRating.good,
        now: DateTime.utc(2027, 1, 10, 12, 0),
      );

      final readiness = notifier.overallFinalsRadar();
      final subj = readiness.subjects.single;
      expect(subj.isExamPast, isTrue);
      expect(subj.hasUpcomingExam, isFalse);
      expect(subj.avgExamRetention, isNull);
      expect(readiness.avgExamRetention, isNull);
      expect(notifier.radarForSubject('subj_morning').subjects.single.examDaysRemaining, isNull);
      final expectedRiskNow = 1.0 - container.read(eduFsrsStateProvider).recordByKey('早场高数/微积分')!.toCardState().retrievabilityAt(afternoon);
      expect(notifier.forgettingRiskMap()['早场高数/微积分']!, closeTo(expectedRiskNow, 1e-9));
    });

    test('remote-mode host-scoped ledger feed syncs downgrades for that remote scope without leaking local ledger', () async {
      final store = EduFsrsStore(rootDir: () async => Directory('${tempDir.path}/remote_sync'));
      final remoteA = eduHostScopeOf(const HostRef.relay('host-a'), null);
      final remoteB = eduHostScopeOf(const HostRef.relay('host-b'), null);
      final activeScope = NotifierProvider<_TestHostScopeNotifier, String>(() => _TestHostScopeNotifier(remoteA));
      final remoteALedger = NotifierProvider<_TestLedgerNotifier, StudyLedger>(
        () => _TestLedgerNotifier(StudyLedger.empty),
      );

      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWith((ref) => ref.watch(activeScope)),
          eduFsrsStoreProvider.overrideWithValue(store),
          eduFsrsClockProvider.overrideWithValue(() => baseTime),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tempDir)),
          studyLedgerProvider.overrideWith(
            (ref) async => StudyLedger(
              items: [
                StudyLedgerItem(
                  key: '本地/私有题',
                  subject: '本地',
                  title: '私有题',
                  sessionId: 'local-1',
                  status: StudyItemStatus.independentPass,
                  assisted: false,
                  updatedAt: baseTime.toIso8601String(),
                ),
              ],
            ),
          ),
          eduFsrsRemoteLedgerProvider.overrideWith((ref, scopeArg) {
            if (scopeArg == remoteA) return AsyncData(ref.watch(remoteALedger));
            return null;
          }),
        ],
      );
      addTearDown(container.dispose);

      container.listen(eduFsrsStateProvider, (_, _) {});
      final notifier = container.read(eduFsrsStateProvider.notifier);
      await notifier.ready;

      // Remote A never sees local studyLedgerProvider items.
      expect(container.read(eduFsrsStateProvider).totalTrackedCount, 0);

      // Pass item on remote A, then remote A ledger records seenAnswer downgrade.
      await notifier.recordReview(
        key: '远端/矩阵分解',
        subject: '线代',
        title: '矩阵分解',
        rating: EduFsrsRating.easy,
        now: baseTime.subtract(const Duration(days: 2)),
      );
      expect(container.read(eduFsrsStateProvider).independentPassCount, 1);

      container.read(remoteALedger.notifier).setLedger(
        StudyLedger(
          items: [
            StudyLedgerItem(
              key: '远端/矩阵分解',
              subject: '线代',
              title: '矩阵分解',
              sessionId: 'rem-1',
              status: StudyItemStatus.viewed,
              assisted: false,
              seenAnswer: true,
              updatedAt: baseTime.subtract(const Duration(days: 1)).toIso8601String(),
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduFsrsStateProvider).independentPassCount, 0);
      expect(container.read(eduFsrsStateProvider).needsConsolidationCount, 1);

      // Switching to remote B isolates from both remote A and local ledgers.
      container.read(activeScope.notifier).switchTo(remoteB);
      await container.read(eduFsrsStateProvider.notifier).ready;
      expect(container.read(eduFsrsStateProvider).totalTrackedCount, 0);
    });
  });
}

class _TestLedgerNotifier extends Notifier<StudyLedger> {
  _TestLedgerNotifier(this._initial);
  final StudyLedger _initial;

  @override
  StudyLedger build() => _initial;

  void setLedger(StudyLedger next) => state = next;
}
