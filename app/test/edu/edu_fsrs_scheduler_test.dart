import 'dart:math' as math;

import 'package:dsh_app/edu/edu_fsrs_scheduler.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_memory_radar_card.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

EduFsrsRadarSnapshot _buildSampleRadar(DateTime now) {
  const scheduler = EduFsrsScheduler();
  final cards = <EduFsrsCardState>[
    // Drops below 85% in ~6 hours (S = 1.5d -> target 85% at ~2.456d = 58.94h; elapsed = 53h -> ~6h left).
    EduFsrsCardState(
      key: '高数/中值定理证明-3',
      subject: '高等数学',
      title: '中值定理证明-3',
      stabilityDays: 1.5,
      difficulty: 6.8,
      reps: 2,
      lapses: 1,
      lastReviewedAt: now.subtract(const Duration(hours: 53)),
      lastRating: EduFsrsRating.hard,
    ),
    // Already dropped below 85% (S = 1.2d, elapsed = 72h -> R ≈ 0.79).
    EduFsrsCardState(
      key: '线代/特征值对角化-1',
      subject: '线性代数',
      title: '特征值对角化-1',
      stabilityDays: 1.2,
      difficulty: 7.5,
      reps: 1,
      lapses: 1,
      lastReviewedAt: now.subtract(const Duration(hours: 72)),
      lastRating: EduFsrsRating.again,
    ),
    // Healthy high-stability card (S = 18d, elapsed = 24h -> R ≈ 0.99).
    EduFsrsCardState(
      key: '概率/条件期望-2',
      subject: '概率统计',
      title: '条件期望-2',
      stabilityDays: 18.0,
      difficulty: 3.4,
      reps: 4,
      lapses: 0,
      lastReviewedAt: now.subtract(const Duration(hours: 24)),
      lastRating: EduFsrsRating.easy,
    ),
  ];
  return scheduler.buildRadar(cards, now: now);
}

void main() {
  const scheduler = EduFsrsScheduler();
  final baseTime = DateTime.utc(2027, 1, 10, 9, 0);

  group('EduFsrsScheduler FSRS-5 math invariants', () {
    test('power-law forgetting curve satisfies R(0, S) == 1.0, R(S, S) == 0.9, and monotonic decay', () {
      for (final s in [0.4, 1.5, 3.173, 14.0, 90.0]) {
        expect(scheduler.retrievability(elapsedDays: 0.0, stabilityDays: s), 1.0);
        expect(scheduler.retrievability(elapsedDays: s, stabilityDays: s), closeTo(0.9, 1e-12));

        final r1 = scheduler.retrievability(elapsedDays: s * 0.25, stabilityDays: s);
        final r2 = scheduler.retrievability(elapsedDays: s * 1.0, stabilityDays: s);
        final r3 = scheduler.retrievability(elapsedDays: s * 3.0, stabilityDays: s);
        final r4 = scheduler.retrievability(elapsedDays: s * 10.0, stabilityDays: s);
        expect(r1, greaterThan(r2));
        expect(r2, greaterThan(r3));
        expect(r3, greaterThan(r4));
        expect(r4, greaterThan(0.0));
      }
    });

    test('nextIntervalDays is exact inverse of power-law forgetting curve', () {
      for (final s in [0.5, 3.173, 12.5, 45.0]) {
        expect(scheduler.nextIntervalDays(s, desiredRetention: 0.9), closeTo(s, 1e-10));
        for (final targetR in [0.70, 0.80, 0.85, 0.90, 0.95]) {
          final days = scheduler.nextIntervalDays(s, desiredRetention: targetR);
          final checkR = scheduler.retrievability(elapsedDays: days, stabilityDays: s);
          expect(checkR, closeTo(targetR, 1e-10));
        }
      }
    });

    test('initial stability and initial difficulty order cleanly across ratings', () {
      final sAgain = scheduler.initialStability(EduFsrsRating.again);
      final sHard = scheduler.initialStability(EduFsrsRating.hard);
      final sGood = scheduler.initialStability(EduFsrsRating.good);
      final sEasy = scheduler.initialStability(EduFsrsRating.easy);
      expect(sAgain, lessThan(sHard));
      expect(sHard, lessThan(sGood));
      expect(sGood, lessThan(sEasy));

      final dAgain = scheduler.initialDifficulty(EduFsrsRating.again);
      final dHard = scheduler.initialDifficulty(EduFsrsRating.hard);
      final dGood = scheduler.initialDifficulty(EduFsrsRating.good);
      final dEasy = scheduler.initialDifficulty(EduFsrsRating.easy);
      expect(dAgain, greaterThan(dHard));
      expect(dHard, greaterThan(dGood));
      expect(dGood, greaterThan(dEasy));
      for (final d in [dAgain, dHard, dGood, dEasy]) {
        expect(d, inInclusiveRange(1.0, 10.0));
      }
    });

    test('long-term review: easy > good > hard intervals, and again shrinks stability & raises difficulty', () {
      final initial = EduFsrsCardState.initial(key: '高数/泰勒展开-1', subject: '高等数学', title: '泰勒展开-1');
      final first = scheduler.review(initial, EduFsrsRating.good, now: baseTime);
      expect(first.card.reps, 1);
      expect(first.card.lapses, 0);

      final secondTime = baseTime.add(const Duration(days: 3));
      final previews = scheduler.previewRatings(first.card, now: secondTime);

      final rAgain = previews[EduFsrsRating.again]!;
      final rHard = previews[EduFsrsRating.hard]!;
      final rGood = previews[EduFsrsRating.good]!;
      final rEasy = previews[EduFsrsRating.easy]!;

      expect(rEasy.nextIntervalDays, greaterThan(rGood.nextIntervalDays));
      expect(rGood.nextIntervalDays, greaterThan(rHard.nextIntervalDays));
      expect(rHard.nextIntervalDays, greaterThan(rAgain.nextIntervalDays));

      expect(rAgain.card.stabilityDays, lessThan(first.card.stabilityDays));
      expect(rAgain.card.stabilityDays, lessThanOrEqualTo(first.card.stabilityDays));
      expect(rAgain.card.difficulty, greaterThan(first.card.difficulty));
      expect(rAgain.card.lapses, first.card.lapses + 1);
      expect(rAgain.isSameDayReview, isFalse);

      // Even when raw lapse formula would exceed S (very small S and very low R), S'_f is capped at <= S.
      final cappedLapse = scheduler.nextLapseStability(difficulty: 2.0, stabilityDays: 0.05, retrievability: 0.05);
      expect(cappedLapse, lessThanOrEqualTo(0.05));
    });

    test('same-day short-term review follows S * exp(w[17] * (G - 3 + w[18]))', () {
      final initial = EduFsrsCardState.initial(key: '线代/秩不等式', subject: '线性代数', title: '秩不等式');
      final first = scheduler.review(initial, EduFsrsRating.good, now: baseTime);
      final sameDayTime = baseTime.add(const Duration(hours: 4));

      for (final rating in EduFsrsRating.values) {
        final result = scheduler.review(first.card, rating, now: sameDayTime);
        final expectedS =
            first.card.stabilityDays *
            math.exp(eduFsrs5DefaultWeights[17] * (rating.grade - 3 + eduFsrs5DefaultWeights[18]));
        expect(result.isSameDayReview, isTrue);
        expect(result.card.stabilityDays, closeTo(expectedS, 1e-10));
      }
    });

    test('difficulty mean reversion and clamping stay strictly within [1.0, 10.0]', () {
      var card = scheduler
          .review(
            EduFsrsCardState.initial(key: '概率/大数定律', subject: '概率统计', title: '大数定律'),
            EduFsrsRating.good,
            now: baseTime,
          )
          .card;

      // Exact single-step mean-reversion formula verification on good (G = 3).
      final d0Easy = scheduler.initialDifficulty(EduFsrsRating.easy);
      final expectedGoodD = eduFsrs5DefaultWeights[7] * d0Easy + (1.0 - eduFsrs5DefaultWeights[7]) * card.difficulty;
      expect(scheduler.nextDifficulty(card.difficulty, EduFsrsRating.good), closeTo(expectedGoodD, 1e-12));

      // Repeated again ratings clamp at 10.0.
      var hardCard = card;
      var t = baseTime;
      for (var i = 0; i < 20; i++) {
        t = t.add(const Duration(days: 2));
        hardCard = scheduler.review(hardCard, EduFsrsRating.again, now: t).card;
        expect(hardCard.difficulty, inInclusiveRange(1.0, 10.0));
      }
      expect(hardCard.difficulty, 10.0);

      // Repeated easy ratings clamp at 1.0.
      var easyCard = card;
      t = baseTime;
      for (var i = 0; i < 20; i++) {
        t = t.add(const Duration(days: 5));
        easyCard = scheduler.review(easyCard, EduFsrsRating.easy, now: t).card;
        expect(easyCard.difficulty, inInclusiveRange(1.0, 10.0));
      }
      expect(easyCard.difficulty, 1.0);
    });

    test('hoursUntilRetentionBelow computes exact remaining hours and floors at 0 when below threshold', () {
      final card = EduFsrsCardState(
        key: '高数/定积分换元',
        subject: '高等数学',
        title: '定积分换元',
        stabilityDays: 3.0,
        difficulty: 5.0,
        reps: 1,
        lastReviewedAt: baseTime,
        lastRating: EduFsrsRating.good,
      );

      expect(card.hoursUntilRetentionBelow(0.9, baseTime), closeTo(72.0, 1e-9));
      expect(card.hoursUntilRetentionBelow(0.9, baseTime.add(const Duration(hours: 12))), closeTo(60.0, 1e-9));
      expect(card.hoursUntilRetentionBelow(0.9, baseTime.add(const Duration(days: 4))), 0.0);
      expect(card.nextDueAt(desiredRetention: 0.9), baseTime.add(const Duration(days: 3)));
    });

    test('EduFsrsScheduler.withWeights validates 19 finite weights', () {
      expect(() => EduFsrsScheduler.withWeights(const [1.0, 2.0]), throwsArgumentError);
      expect(() => EduFsrsScheduler.withWeights([double.nan, ...eduFsrs5DefaultWeights.skip(1)]), throwsArgumentError);
      final custom = EduFsrsScheduler.withWeights(eduFsrs5DefaultWeights);
      expect(custom.weights, hasLength(19));
    });
  });

  group('EduFsrsCardState JSON persistence and StudyLedgerItem adapter', () {
    test('JSON round-trip preserves all reviewed and unreviewed card fields', () {
      final reviewed = EduFsrsCardState(
        key: '高数/拉格朗日乘数法',
        subject: '高等数学',
        title: '拉格朗日乘数法',
        stabilityDays: 6.42,
        difficulty: 4.85,
        reps: 3,
        lapses: 1,
        lastReviewedAt: baseTime,
        lastRating: EduFsrsRating.good,
      );
      final roundTrip = EduFsrsCardState.fromJson(reviewed.toJson());
      expect(roundTrip, reviewed);

      final unreviewed = EduFsrsCardState.initial(key: '线代/二次型', subject: '线性代数', title: '二次型');
      expect(EduFsrsCardState.fromJson(unreviewed.toJson()), unreviewed);

      expect(EduFsrsCardState.tryFromJson({'key': ''}), isNull);
      expect(
        EduFsrsCardState.tryFromJson({'key': 'a', 'subject': 's', 'title': 't', 'stabilityDays': -1, 'difficulty': 5}),
        isNull,
      );
      expect(() => EduFsrsCardState.fromJson({'key': 'bad'}), throwsFormatException);
    });

    test('metadata edits before or after a due date do not move the review or change stability', () {
      final due = DateTime.utc(2026, 12, 31);
      for (final status in [StudyItemStatus.independentPass, StudyItemStatus.selfChecked]) {
        for (final updatedAt in ['2026-12-30T23:59:00Z', '2026-12-31T00:00:00Z', '2027-01-01T00:00:00Z', '']) {
          final item = StudyLedgerItem(
            key: '高数/第1题',
            subject: '高数',
            title: '第1题',
            sessionId: 's1',
            status: status,
            assisted: false,
            updatedAt: updatedAt,
            nextReviewAt: '2026-12-31T08:00:00+08:00',
            reviewStage: 3,
          );
          final now = DateTime.utc(2027, 1, 1);
          final card = EduFsrsCardState.fromLedgerEntry(item, fallbackNow: now);
          expect(card.stabilityDays, 14);
          expect(card.lastReviewedAt, DateTime.utc(2026, 12, 17));
          expect(card.nextDueAt(), due);
          expect(card.retrievabilityAt(now), lessThan(0.9));
          expect(card.hoursUntilRetentionBelow(0.9, now), 0);
        }
      }
    });

    test('a pass with help or a revealed answer cannot earn a long easy interval', () {
      for (final status in [StudyItemStatus.independentPass, StudyItemStatus.selfChecked]) {
        for (final revealed in [true, false]) {
          final rating = revealed ? EduFsrsRating.again : EduFsrsRating.hard;
          final card = EduFsrsCardState.fromLedgerEntry(
            StudyLedgerItem(
              key: '高数/混合记录',
              subject: '高数',
              title: '复测',
              sessionId: 's1',
              status: status,
              assisted: !revealed,
              seenAnswer: revealed,
              updatedAt: baseTime.add(const Duration(days: 20)).toIso8601String(),
              nextReviewAt: baseTime.add(const Duration(days: 14)).toIso8601String(),
              reviewStage: 3,
            ),
          );
          expect(card.lastRating, rating);
          expect(card.lastReviewedAt, baseTime);
          expect(card.stabilityDays, scheduler.initialStability(rating));
          expect(card.lapses, 1);
        }
      }
    });

    test('help never extends an existing scheduled review at any stage', () {
      const intervals = [1, 3, 7, 14];
      for (var stage = 0; stage < intervals.length; stage++) {
        final due = baseTime.add(Duration(days: intervals[stage]));
        final card = EduFsrsCardState.fromLedgerEntry(
          StudyLedgerItem(
            key: '数学/第1题',
            subject: '数学',
            title: '复测',
            sessionId: 's1',
            status: StudyItemStatus.independentPass,
            assisted: true,
            updatedAt: due.toIso8601String(),
            nextReviewAt: due.toIso8601String(),
            reviewStage: stage,
          ),
        );
        expect(card.lastRating, EduFsrsRating.hard);
        expect(card.lastReviewedAt, baseTime);
        expect(card.nextDueAt()!.isAfter(due), isFalse);
      }
    });

    test('missing or invalid due dates use the existing review timestamp and stage interval', () {
      for (final nextReviewAt in [null, 'invalid']) {
        final card = EduFsrsCardState.fromLedgerEntry(
          StudyLedgerItem(
            key: '高数/第2题',
            subject: '高数',
            title: '第2题',
            sessionId: 's2',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: baseTime.toIso8601String(),
            nextReviewAt: nextReviewAt,
            reviewStage: 1,
          ),
        );
        expect(card.lastReviewedAt, baseTime);
        expect(card.nextDueAt(), baseTime.add(const Duration(days: 3)));
      }
    });

    test('StudyLedgerItem adapter honors anti-self-deception status and reviewStage progression', () {
      final ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高数/第1题',
            subject: '高数',
            title: '第1题',
            sessionId: 's1',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: baseTime.toIso8601String(),
            nextReviewAt: baseTime.add(const Duration(days: 7)).toIso8601String(),
            reviewStage: 2,
          ),
          StudyLedgerItem(
            key: '高数/第2题',
            subject: '高数',
            title: '第2题',
            sessionId: 's1',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            seenAnswer: true,
            updatedAt: baseTime.toIso8601String(),
          ),
          StudyLedgerItem(
            key: '线代/第4题',
            subject: '线代',
            title: '第4题',
            sessionId: 's2',
            status: StudyItemStatus.needsReview,
            assisted: false,
            mistake: '忘记检验正定性',
            updatedAt: baseTime.toIso8601String(),
          ),
          const StudyLedgerItem(
            key: '概率/第5题',
            subject: '概率',
            title: '第5题',
            sessionId: 's3',
            status: StudyItemStatus.unattempted,
            assisted: false,
            updatedAt: '',
          ),
        ],
      );

      final cards = EduFsrsCardState.fromLedger(ledger);
      expect(cards, hasLength(4));

      final passed = cards[0];
      final assisted = cards[1];
      final needsReview = cards[2];
      final unattempted = cards[3];

      expect(passed.stabilityDays, closeTo(7.0, 1e-9));
      expect(passed.reps, 3);
      expect(passed.lastRating, EduFsrsRating.easy);

      expect(assisted.stabilityDays, closeTo(scheduler.initialStability(EduFsrsRating.again), 1e-9));
      expect(assisted.lapses, 1);
      expect(assisted.difficulty, greaterThan(passed.difficulty));

      expect(needsReview.stabilityDays, closeTo(scheduler.initialStability(EduFsrsRating.again), 1e-9));
      expect(needsReview.lapses, 2);

      expect(unattempted.isReviewed, isFalse);
      expect(unattempted.reps, 0);
    });
  });

  group('EduFsrsRadarSnapshot aggregation & examDate urgency boost', () {
    test('computes per-subject weighted retention, urgent countdowns, and monotonic 7-day decay curve', () {
      final snapshot = _buildSampleRadar(baseTime);

      expect(snapshot.totalCards, 3);
      expect(snapshot.stableCards, 2);
      expect(snapshot.subjects, hasLength(3));
      // Weakest subject sorts first.
      expect(snapshot.subjects.first.subject, '线性代数');
      expect(snapshot.subjects.last.subject, '概率统计');

      // Urgent items include the dropped card and the ~6h countdown card, not the 18d card.
      expect(snapshot.urgentItems, hasLength(2));
      expect(snapshot.urgentItems[0].card.key, '线代/特征值对角化-1');
      expect(snapshot.urgentItems[0].countdownLabel(), contains('已跌破 85%'));
      expect(snapshot.urgentItems[1].card.key, '高数/中值定理证明-3');
      expect(snapshot.urgentItems[1].countdownLabel(), matches(RegExp(r'^预计 \d+ 小时后跌破 85%$')));

      // 7-day forecast has 8 points (0..7) and decays monotonically.
      expect(snapshot.forecast7Days, hasLength(8));
      expect(snapshot.forecast7Days.first.dayOffset, 0);
      expect(snapshot.forecast7Days.last.dayOffset, 7);
      for (var i = 1; i < snapshot.forecast7Days.length; i++) {
        expect(
          snapshot.forecast7Days[i].projectedRetention,
          lessThanOrEqualTo(snapshot.forecast7Days[i - 1].projectedRetention),
        );
        expect(
          snapshot.forecast7Days[i].belowThresholdCount,
          greaterThanOrEqualTo(snapshot.forecast7Days[i - 1].belowThresholdCount),
        );
      }
    });

    test('examDate urgency boost elevates cards in approaching exams ahead of identical cards', () {
      final cardMath = EduFsrsCardState(
        key: '高数/级数收敛',
        subject: '高等数学',
        title: '级数收敛',
        stabilityDays: 3.0,
        difficulty: 5.5,
        reps: 2,
        lastReviewedAt: baseTime.subtract(const Duration(hours: 24)),
        lastRating: EduFsrsRating.good,
      );
      final cardLinear = EduFsrsCardState(
        key: '线代/相似矩阵',
        subject: '线性代数',
        title: '相似矩阵',
        stabilityDays: 3.0,
        difficulty: 5.5,
        reps: 2,
        lastReviewedAt: baseTime.subtract(const Duration(hours: 24)),
        lastRating: EduFsrsRating.good,
      );

      final boosted = scheduler.buildRadar(
        [cardMath, cardLinear],
        now: baseTime,
        subjectExamDates: {
          '线性代数': baseTime.add(const Duration(days: 2)),
          '高等数学': baseTime.add(const Duration(days: 30)),
        },
      );

      expect(boosted.reviewQueue.first.card.key, '线代/相似矩阵');
      expect(boosted.reviewQueue[0].urgencyScore, greaterThan(boosted.reviewQueue[1].urgencyScore));
      expect(boosted.reviewQueue[0].examDaysRemaining, closeTo(2.0, 1e-6));

      // Past exam date produces zero boost.
      final pastExam = scheduler.buildRadar(
        [cardMath],
        now: baseTime,
        examDate: baseTime.subtract(const Duration(days: 1)),
      );
      final noExam = scheduler.buildRadar([cardMath], now: baseTime);
      expect(pastExam.reviewQueue.single.urgencyScore, closeTo(noExam.reviewQueue.single.urgencyScore, 1e-12));
    });
  });

  group('EduMemoryRadarCard widget & responsive layout', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required Size viewport,
      required EduFsrsRadarSnapshot snapshot,
      Brightness brightness = Brightness.light,
      bool usePlainTheme = false,
      double textScale = 1.0,
      ValueChanged<List<EduFsrsCardState>>? onStartMicroRetest,
      ValueChanged<EduFsrsCardState>? onSelectCard,
    }) async {
      _setViewport(tester, viewport);
      final card = EduMemoryRadarCard(
        snapshot: snapshot,
        onStartMicroRetest: onStartMicroRetest,
        onSelectCard: onSelectCard,
      );

      final body = Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: card),
        ),
      );

      if (usePlainTheme) {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: brightness, useMaterial3: true),
            home: Scaffold(body: body),
          ),
        );
      } else {
        await tester.pumpWidget(
          testApp(
            Theme(
              data: applyEduStudioTheme(testTheme(brightness)),
              child: Scaffold(body: body),
            ),
            brightness: brightness,
          ),
        );
      }
      await tester.pumpAndSettle();
    }

    testWidgets('renders cleanly across light, dark, and plain ThemeData fallback at 360px, 768px, and 1280px', (
      tester,
    ) async {
      final snapshot = _buildSampleRadar(baseTime);

      for (final config in [
        (const Size(360, 640), Brightness.light, false, 1.0),
        (const Size(360, 640), Brightness.dark, false, 1.2),
        (const Size(768, 900), Brightness.light, true, 1.0),
        (const Size(1280, 800), Brightness.dark, false, 1.0),
      ]) {
        await pumpCard(
          tester,
          viewport: config.$1,
          snapshot: snapshot,
          brightness: config.$2,
          usePlainTheme: config.$3,
          textScale: config.$4,
        );

        expect(tester.takeException(), isNull);
        expect(find.byKey(EduMemoryRadarCard.cardKey), findsOneWidget);
        expect(find.byKey(EduMemoryRadarCard.retentionRingKey), findsOneWidget);
        expect(find.byKey(EduMemoryRadarCard.sparklineKey), findsOneWidget);
        expect(find.text('90秒闭卷保鲜'), findsOneWidget);
        expect(find.byKey(EduMemoryRadarCard.subjectPillKey('高等数学')), findsOneWidget);
        expect(find.byKey(EduMemoryRadarCard.subjectPillKey('线性代数')), findsOneWidget);
        expect(find.textContaining('跌破 85%'), findsWidgets);
      }
    });

    testWidgets('tapping urgent item and "90秒闭卷保鲜" CTA invoke exact callbacks', (tester) async {
      final snapshot = _buildSampleRadar(baseTime);
      EduFsrsCardState? tappedCard;
      List<EduFsrsCardState>? retestBatch;

      await pumpCard(
        tester,
        viewport: const Size(360, 640),
        snapshot: snapshot,
        onSelectCard: (card) => tappedCard = card,
        onStartMicroRetest: (cards) => retestBatch = cards,
      );

      final urgentFinder = find.byKey(EduMemoryRadarCard.urgentItemKey('高数/中值定理证明-3'));
      await tester.ensureVisible(urgentFinder);
      await tester.tap(urgentFinder);
      await tester.pumpAndSettle();

      expect(tappedCard, isNotNull);
      expect(tappedCard!.key, '高数/中值定理证明-3');

      final ctaFinder = find.byKey(EduMemoryRadarCard.microRetestCtaKey);
      await tester.ensureVisible(ctaFinder);
      await tester.tap(ctaFinder);
      await tester.pumpAndSettle();

      expect(retestBatch, isNotNull);
      expect(retestBatch!.map((c) => c.key).toList(), ['线代/特征值对角化-1', '高数/中值定理证明-3']);

      // Also verify wide desktop layout CTA & item tap callbacks.
      tappedCard = null;
      retestBatch = null;
      await pumpCard(
        tester,
        viewport: const Size(1280, 800),
        snapshot: snapshot,
        onSelectCard: (card) => tappedCard = card,
        onStartMicroRetest: (cards) => retestBatch = cards,
      );
      await tester.tap(find.byKey(EduMemoryRadarCard.urgentItemKey('线代/特征值对角化-1')));
      await tester.pumpAndSettle();
      expect(tappedCard?.key, '线代/特征值对角化-1');

      await tester.tap(find.byKey(EduMemoryRadarCard.microRetestCtaKey));
      await tester.pumpAndSettle();
      expect(retestBatch?.length, 2);
    });

    testWidgets('handles long CJK subject/title strings at ultra-narrow 320px and 360px with 1.3x text scale', (
      tester,
    ) async {
      final stressSnapshot = scheduler.buildRadar([
        EduFsrsCardState(
          key: '高数压轴/拉格朗日中值定理综合证明',
          subject: '高等数学微积分专项强化冲刺',
          title: '拉格朗日中值定理与柯西中值定理综合证明压轴题-第12题',
          stabilityDays: 1.4,
          difficulty: 7.2,
          reps: 2,
          lapses: 1,
          lastReviewedAt: baseTime.subtract(const Duration(hours: 50)),
          lastRating: EduFsrsRating.hard,
        ),
      ], now: baseTime);

      for (final size in [const Size(320, 640), const Size(360, 640)]) {
        await pumpCard(
          tester,
          viewport: size,
          snapshot: stressSnapshot,
          textScale: 1.3,
          onSelectCard: (_) {},
          onStartMicroRetest: (_) {},
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(EduMemoryRadarCard.cardKey), findsOneWidget);
      }
    });

    testWidgets('renders calm empty and all-healthy states without overflow', (tester) async {
      final emptySnapshot = scheduler.buildRadar(const [], now: baseTime);
      await pumpCard(tester, viewport: const Size(360, 640), snapshot: emptySnapshot);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('FSRS-5'), findsOneWidget);

      final healthySnapshot = scheduler.buildRadar([
        EduFsrsCardState(
          key: '高数/格林公式',
          subject: '高等数学',
          title: '格林公式',
          stabilityDays: 30.0,
          difficulty: 3.0,
          reps: 5,
          lastReviewedAt: baseTime.subtract(const Duration(hours: 6)),
          lastRating: EduFsrsRating.easy,
        ),
      ], now: baseTime);
      await pumpCard(tester, viewport: const Size(1280, 800), snapshot: healthySnapshot);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('记忆状态稳固'), findsOneWidget);
    });
  });
}
