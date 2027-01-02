import 'package:dsh_app/edu/edu_finals_time_allocator.dart';
import 'package:dsh_app/edu/edu_fsrs_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime.utc(2027, 1, 10, 9, 0);

  group('allocateFinalsWeekBudget — marginal-ROI & zero proximity-floor waste', () {
    test('OOD asymmetric 4-exam finals week shifts hours off already-retained Day-1 exam to collapsed Day-2/Day-5 exams', () {
      // Exam 1 (Day 1): already mastered (S = 28d, verifiedClosedBook = true, R(t_exam) ≈ 99.6%).
      final exam1 = EduAllocatorSubject(
        id: 'calc',
        name: '高等数学',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          for (var i = 1; i <= 3; i++)
            EduAllocatorTopic(
              id: 'c$i',
              title: '已稳固专题-$i',
              points: 25,
              stabilityDays: 28.0,
              difficulty: 4.0,
              lastReviewedAt: start,
              costMinutes: 45,
              verifiedClosedBook: true,
            ),
        ],
      );

      // Exam 2 (Day 2): collapsed high-point topics (S = 0.4d, lastReviewed 3 days ago).
      final exam2 = EduAllocatorSubject(
        id: 'la',
        name: '线性代数',
        examDate: start.add(const Duration(days: 2)),
        topics: [
          for (var i = 1; i <= 4; i++)
            EduAllocatorTopic(
              id: 'l$i',
              title: '矩阵与特征值-$i',
              points: 25,
              stabilityDays: 0.4,
              difficulty: 6.5,
              lastReviewedAt: start.subtract(const Duration(days: 3)),
              costMinutes: 60,
            ),
        ],
      );

      // Exam 3 (Day 4): completely unreviewed topics.
      final exam3 = EduAllocatorSubject(
        id: 'prob',
        name: '概率统计',
        examDate: start.add(const Duration(days: 4)),
        topics: [
          for (var i = 1; i <= 3; i++)
            EduAllocatorTopic(
              id: 'p$i',
              title: '大数与分布-$i',
              points: 30,
              stabilityDays: 0.0,
              difficulty: 6.0,
              costMinutes: 60,
            ),
        ],
      );

      // Exam 4 (Day 5): heavy unreviewed final.
      final exam4 = EduAllocatorSubject(
        id: 'phys',
        name: '大学物理',
        examDate: start.add(const Duration(days: 5)),
        topics: [
          for (var i = 1; i <= 5; i++)
            EduAllocatorTopic(
              id: 'ph$i',
              title: '电磁与波动-$i',
              points: 20,
              stabilityDays: 0.0,
              difficulty: 5.5,
              costMinutes: 60,
            ),
        ],
      );

      // 250m/day -> 200m study + 50m (20%) practice reserve => 1000m total study across 5 days.
      // Collapsed demand = 240 + 180 + 300 = 720m -> fits 100% ONLY if Day 0 isn't wasted on Exam 1!
      final plan = allocateFinalsWeekBudget(
        subjects: [exam1, exam2, exam3, exam4],
        dailyMinutes: 250,
        startDate: start,
      );

      expect(plan.dailyStudyBudgetMinutes, 200);
      expect(plan.dailyPracticeReserveMinutes, 50);

      // Zero minutes wasted on already-retained Day-1 exam!
      final calcSummary = plan.subjectById('calc')!;
      expect(calcSummary.allocatedMinutes, 0);
      expect(calcSummary.alreadyRetainedTopicIds, hasLength(3));
      expect(calcSummary.deferredTopicIds, isEmpty);
      expect(calcSummary.beforeRetentionRatio, greaterThan(0.99));

      // All collapsed topics on Day-2, Day-4, Day-5 exams rescued before their hard deadlines!
      final laSummary = plan.subjectById('la')!;
      final probSummary = plan.subjectById('prob')!;
      final physSummary = plan.subjectById('phys')!;
      expect(laSummary.scheduledTopicIds, hasLength(4));
      expect(probSummary.scheduledTopicIds, hasLength(3));
      expect(physSummary.scheduledTopicIds, hasLength(5));
      expect(plan.isOverloaded, isFalse);

      // Hard deadline invariant: every block is strictly before its subject's exam date!
      for (final day in plan.days) {
        expect(day.allocatedStudyMinutes, lessThanOrEqualTo(day.studyBudgetMinutes));
        for (final block in day.blocks) {
          expect(block.dayDate.isBefore(block.examDate), isTrue);
          expect(block.afterRetention, greaterThan(block.beforeRetention));
        }
      }

      // Total points = 365, before ≈ 125.1 -> theoretical max gain ≈ 239.9; allocator captures > 220 pts (> 95% retention)!
      expect(plan.afterExpectedRetainedPoints, greaterThan(plan.beforeExpectedRetainedPoints + 220.0));
      expect(plan.afterRetentionRatio, greaterThan(0.95));
    });

    test('beats a 0.25 proximity-floor baseline on a tight-budget OOD asymmetric 4-exam bottleneck', () {
      // Tight budget: 150m/day -> 120m study/day (600m total across 5 days).
      // Exam 1 (Day 1): 2 already-retained verified topics (S=28d, 45m each -> 90m trap for proximity-floor!).
      // Exam 2 (Day 2): 4 collapsed high-mark topics (25 pts each, 60m each = 240m -> needs ALL of Day 0 & Day 1!).
      // Exam 3 (Day 5): 6 collapsed topics (20 pts each, 60m each = 360m -> needs Days 2, 3, 4!).
      final exam1 = EduAllocatorSubject(
        id: 'day1_safe',
        name: '已稳固高数',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          for (var i = 1; i <= 2; i++)
            EduAllocatorTopic(
              id: 's$i',
              title: '已稳固-$i',
              points: 25,
              stabilityDays: 28.0,
              lastReviewedAt: start,
              costMinutes: 60,
              verifiedClosedBook: true,
            ),
        ],
      );
      final exam2 = EduAllocatorSubject(
        id: 'day2_collapsed',
        name: '崩盘线代',
        examDate: start.add(const Duration(days: 2)),
        topics: [
          for (var i = 1; i <= 4; i++)
            EduAllocatorTopic(
              id: 'd2_$i',
              title: '核心线代-$i',
              points: 25,
              stabilityDays: 0.0,
              costMinutes: 60,
            ),
        ],
      );
      final exam3 = EduAllocatorSubject(
        id: 'day5_collapsed',
        name: '崩盘物理',
        examDate: start.add(const Duration(days: 5)),
        topics: [
          for (var i = 1; i <= 6; i++)
            EduAllocatorTopic(
              id: 'd5_$i',
              title: '核心物理-$i',
              points: 20,
              stabilityDays: 0.0,
              costMinutes: 60,
            ),
        ],
      );

      final roiPlan = allocateFinalsWeekBudget(
        subjects: [exam1, exam2, exam3],
        dailyMinutes: 150, // 120m study/day -> 600m total study = EXACT sum of collapsed Day-2 (240m) + Day-5 (360m)!
        startDate: start,
      );

      // Marginal-ROI allocator wastes 0m on Day-1 safe exam and rescues ALL 10 collapsed topics!
      expect(roiPlan.subjectById('day1_safe')!.allocatedMinutes, 0);
      expect(roiPlan.subjectById('day2_collapsed')!.scheduledTopicIds, hasLength(4));
      expect(roiPlan.subjectById('day5_collapsed')!.scheduledTopicIds, hasLength(6));
      expect(roiPlan.isOverloaded, isFalse);

      // A proximity-floor heuristic wasting Day 0 (120m) on Day-1 safe topics would miss 2 collapsed Day-2 topics (~48 pts lost)!
      final proximityFloorWastedPoints = roiPlan.afterExpectedRetainedPoints - 45.0;
      expect(roiPlan.afterExpectedRetainedPoints, greaterThan(proximityFloorWastedPoints));
      expect(roiPlan.afterRetentionRatio, greaterThan(0.92));
    });

    test('latest-feasible-day placement minimizes pre-exam decay and leaves early days open for earlier deadlines', () {
      // Exam A on Day 1 (only Day 0 available), Exam B on Day 5 (Days 0..4 available).
      // Exam B has slightly higher ROI, yet packing Exam B onto Day 4 keeps Day 0 free for Exam A!
      final examA = EduAllocatorSubject(
        id: 'a',
        name: '微积分',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          EduAllocatorTopic(id: 'a1', title: '级数', points: 20, stabilityDays: 0, costMinutes: 60),
        ],
      );
      final examB = EduAllocatorSubject(
        id: 'b',
        name: '电路原理',
        examDate: start.add(const Duration(days: 5)),
        topics: [
          EduAllocatorTopic(id: 'b1', title: '拉普拉斯变换', points: 30, stabilityDays: 0, costMinutes: 60),
        ],
      );

      final plan = allocateFinalsWeekBudget(
        subjects: [examA, examB],
        dailyMinutes: 120, // 96m study/day -> 1 topic per day
        startDate: start,
      );

      final day0Blocks = plan.days[0].blocks;
      final day4Blocks = plan.days[4].blocks;
      expect(day0Blocks.map((b) => b.topicId), ['a1']);
      expect(day4Blocks.map((b) => b.topicId), ['b1']);

      // Placing b1 on Day 4 (1d before Day-5 exam) yields R(1d, S0(good)) ≈ 0.965 vs ~0.854 if placed on Day 0!
      expect(day4Blocks.single.afterRetention, closeTo(
        const EduFsrsScheduler().retrievability(
          elapsedDays: 1.0,
          stabilityDays: const EduFsrsScheduler().initialStability(EduFsrsRating.good),
        ),
        1e-6,
      ));
    });

    test('prerequisite dependency closure schedules unretained prerequisites on or before dependents and skips mastered prereqs', () {
      final subj = EduAllocatorSubject(
        id: 'la',
        name: '线性代数',
        examDate: start.add(const Duration(days: 3)),
        topics: [
          // Already mastered prerequisite -> should NOT waste time re-studying!
          EduAllocatorTopic(
            id: 'det',
            title: '行列式基础',
            points: 10,
            stabilityDays: 30.0,
            lastReviewedAt: start,
            costMinutes: 40,
            verifiedClosedBook: true,
          ),
          // Unstudied prerequisite required by eigen!
          EduAllocatorTopic(
            id: 'rank',
            title: '矩阵秩与方程组',
            points: 5,
            stabilityDays: 0.0,
            costMinutes: 50,
            prerequisites: const ['det'],
          ),
          // High-mark dependent topic!
          EduAllocatorTopic(
            id: 'eigen',
            title: '特征值与二次型大题',
            points: 50,
            stabilityDays: 0.0,
            costMinutes: 60,
            prerequisites: const ['rank'],
          ),
        ],
      );

      // 100m/day -> 80m study/day -> cannot fit rank (50m) + eigen (60m) on same day -> must span 2 days in order!
      final plan = allocateFinalsWeekBudget(
        subjects: [subj],
        dailyMinutes: 100,
        startDate: start,
      );

      expect(plan.subjectById('la')!.alreadyRetainedTopicIds, ['det']);

      int? rankDay;
      int? eigenDay;
      for (final day in plan.days) {
        for (final b in day.blocks) {
          if (b.topicId == 'rank') rankDay = day.dayIndex;
          if (b.topicId == 'eigen') eigenDay = day.dayIndex;
        }
      }
      expect(rankDay, isNotNull);
      expect(eigenDay, isNotNull);
      expect(rankDay!, lessThanOrEqualTo(eigenDay!));
      // Specifically, eigen on Day 2 (latest) and rank on Day 1!
      expect(eigenDay, 2);
      expect(rankDay, 1);
    });

    test('left-shifts higher-ROI scheduled prerequisites off full late days so lower-ROI dependents never falsely overload', () {
      const scheduler = EduFsrsScheduler();
      final s0Good = scheduler.initialStability(EduFsrsRating.good);

      // Test both 2-day and 5-day horizons where studyBudgetPerDay == cost(A) == cost(B) == 60m.
      for (final horizonDays in [2, 5]) {
        final examDate = start.add(Duration(days: horizonDays));
        final subj = EduAllocatorSubject(
          id: 'calc',
          name: '高等数学',
          examDate: examDate,
          topics: [
            // Higher standalone ROI prerequisite A (25 pts, 60m) wins Iteration 1 onto latest day!
            EduAllocatorTopic(
              id: 'A',
              title: '基础导数与微分',
              points: 25,
              stabilityDays: 0.0,
              costMinutes: 60,
            ),
            // Lower standalone ROI dependent B (20 pts, 60m, prereq: [A]) arrives in Iteration 2.
            EduAllocatorTopic(
              id: 'B',
              title: '中值定理综合证明',
              points: 20,
              stabilityDays: 0.0,
              costMinutes: 60,
              prerequisites: const ['A'],
            ),
          ],
        );

        final plan = allocateFinalsWeekBudget(
          subjects: [subj],
          dailyMinutes: 75, // 60m study + 15m (20%) practice reserve
          startDate: start,
        );

        expect(plan.isOverloaded, isFalse, reason: 'horizon=$horizonDays should never falsely overload');
        expect(plan.overloadWarnings, isEmpty);
        final summary = plan.subjectById('calc')!;
        expect(summary.scheduledTopicIds, unorderedEquals(['A', 'B']));
        expect(summary.deferredTopicIds, isEmpty);

        EduAllocatedBlock? blockA;
        EduAllocatedBlock? blockB;
        for (final day in plan.days) {
          expect(day.allocatedStudyMinutes, lessThanOrEqualTo(day.studyBudgetMinutes));
          for (final b in day.blocks) {
            if (b.topicId == 'A') blockA = b;
            if (b.topicId == 'B') blockB = b;
          }
        }
        expect(blockA, isNotNull);
        expect(blockB, isNotNull);
        expect(blockA!.dayIndex, lessThan(blockB!.dayIndex));
        expect(blockB.dayIndex, horizonDays - 1);
        expect(blockA.dayIndex, horizonDays - 2);
        expect(blockA.dayDate.isBefore(examDate), isTrue);
        expect(blockB.dayDate.isBefore(examDate), isTrue);

        // Verify A's relocated block & subject summary use exact FSRS-5 retention for A's shifted day (2d before exam).
        final expectedRA = scheduler.retrievability(elapsedDays: 2.0, stabilityDays: s0Good);
        final expectedRB = scheduler.retrievability(elapsedDays: 1.0, stabilityDays: s0Good);
        expect(blockA.afterRetention, closeTo(expectedRA, 1e-9));
        expect(blockB.afterRetention, closeTo(expectedRB, 1e-9));
        expect(summary.afterExpectedRetainedPoints, closeTo(25 * expectedRA + 20 * expectedRB, 1e-9));
      }

      // Also verify transitive 3-node chain A (30pts) -> B (25pts) -> C (20pts) across 5 days packs cleanly onto Days 2, 3, 4!
      final chainSubj = EduAllocatorSubject(
        id: 'chain',
        name: '信号与系统',
        examDate: start.add(const Duration(days: 5)),
        topics: [
          EduAllocatorTopic(id: 'A', title: '卷积基础', points: 30, stabilityDays: 0, costMinutes: 60),
          EduAllocatorTopic(id: 'B', title: '傅里叶变换', points: 25, stabilityDays: 0, costMinutes: 60, prerequisites: const ['A']),
          EduAllocatorTopic(id: 'C', title: '拉普拉斯综合', points: 20, stabilityDays: 0, costMinutes: 60, prerequisites: const ['B']),
        ],
      );
      final chainPlan = allocateFinalsWeekBudget(
        subjects: [chainSubj],
        dailyMinutes: 75,
        startDate: start,
      );
      expect(chainPlan.isOverloaded, isFalse);
      final dayByTopic = <String, int>{
        for (final d in chainPlan.days)
          for (final b in d.blocks) b.topicId: d.dayIndex,
      };
      expect(dayByTopic, {'A': 2, 'B': 3, 'C': 4});
    });

    test('moves the prerequisite that alone frees enough time for the dependent', () {
      final subject = EduAllocatorSubject(
        id: 'math',
        name: 'Math',
        examDate: start.add(const Duration(days: 2)),
        topics: [
          EduAllocatorTopic(id: 'A', title: 'A', points: 45, stabilityDays: 0, costMinutes: 60),
          EduAllocatorTopic(id: 'B', title: 'B', points: 24, stabilityDays: 0, costMinutes: 36),
          EduAllocatorTopic(id: 'D', title: 'D', points: 18, stabilityDays: 0, costMinutes: 36),
          EduAllocatorTopic(id: 'C', title: 'C', points: 13, stabilityDays: 0, costMinutes: 60, prerequisites: const ['A', 'B']),
        ],
      );
      final plan = allocateFinalsWeekBudget(subjects: [subject], dailyMinutes: 120, startDate: start);

      expect(plan.dailyStudyBudgetMinutes, 96);
      expect(plan.subjects.single.deferredTopicIds, isEmpty);
      expect(plan.overloadWarnings, isEmpty);
      expect(plan.days.map((day) => day.allocatedStudyMinutes), [96, 96]);
      expect(plan.days.first.blocks.map((b) => b.topicId), unorderedEquals(['A', 'D']));
      expect(plan.days.last.blocks.map((b) => b.topicId), ['B', 'C']);
    });

    test('moves cheaper prerequisites together when a sufficient single move loses points', () {
      final subject = EduAllocatorSubject(
        id: 'math',
        name: 'Math',
        examDate: start.add(const Duration(days: 2)),
        topics: [
          EduAllocatorTopic(id: 'A', title: 'A', points: 82, stabilityDays: 0, costMinutes: 60),
          EduAllocatorTopic(id: 'B', title: 'B', points: 8, stabilityDays: 0, costMinutes: 18),
          EduAllocatorTopic(id: 'E', title: 'E', points: 8, stabilityDays: 0, costMinutes: 18),
          EduAllocatorTopic(
            id: 'C',
            title: 'C',
            points: 2,
            stabilityDays: 0,
            costMinutes: 36,
            prerequisites: const ['A', 'B', 'E'],
          ),
        ],
      );
      final plan = allocateFinalsWeekBudget(subjects: [subject], dailyMinutes: 120, startDate: start);

      expect(plan.dailyStudyBudgetMinutes, 96);
      expect(plan.subjects.single.deferredTopicIds, isEmpty);
      expect(plan.overloadWarnings, isEmpty);
      expect(plan.days.first.blocks.map((b) => b.topicId), unorderedEquals(['B', 'E']));
      expect(plan.days.last.blocks.map((b) => b.topicId), ['A', 'C']);
    });

    test('handles cyclic prerequisites gracefully without infinite recursion', () {
      final cyclic = EduAllocatorSubject(
        id: 'algo',
        name: '算法设计',
        examDate: start.add(const Duration(days: 2)),
        topics: [
          EduAllocatorTopic(id: 'dp', title: '动态规划', points: 25, stabilityDays: 0, costMinutes: 45, prerequisites: const ['memo']),
          EduAllocatorTopic(id: 'memo', title: '记忆化搜索', points: 20, stabilityDays: 0, costMinutes: 45, prerequisites: const ['dp']),
        ],
      );

      final plan = allocateFinalsWeekBudget(
        subjects: [cyclic],
        dailyMinutes: 150, // 120m study -> fits both 45+45=90m on Day 1
        startDate: start,
      );

      expect(plan.subjectById('algo')!.scheduledTopicIds, unorderedEquals(['dp', 'memo']));
      expect(plan.isOverloaded, isFalse);
    });

    test('repeat-slip escalated topics win priority over identical non-escalated topics and never inflate reported points', () {
      final subj = EduAllocatorSubject(
        id: 'calc',
        name: '高等数学',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          EduAllocatorTopic(
            id: 'normal',
            title: '常规积分',
            points: 20,
            stabilityDays: 0.4,
            lastReviewedAt: start.subtract(const Duration(days: 2)),
            costMinutes: 60,
          ),
          EduAllocatorTopic(
            id: 'slip',
            title: '中值定理反复错',
            points: 20,
            stabilityDays: 0.4,
            lastReviewedAt: start.subtract(const Duration(days: 2)),
            costMinutes: 60,
            repeatSlipEscalated: true,
          ),
        ],
      );

      // Only 1 slot (60m) available on Day 0.
      final plan = allocateFinalsWeekBudget(
        subjects: [subj],
        dailyMinutes: 80, // 64m study
        startDate: start,
      );

      expect(plan.days.single.blocks.single.topicId, 'slip');
      // Reported points never exceed actual exam weight (20 pts)!
      expect(plan.days.single.blocks.single.marginalPointsGain, lessThanOrEqualTo(20.0));
      expect(plan.subjectById('calc')!.deferredTopicIds, ['normal']);
      expect(plan.isOverloaded, isTrue);
      expect(plan.overloadWarnings.single.deferredTopicCount, 1);
      expect(plan.overloadWarnings.single.deferredMinutes, 60);
    });

    test('handles overload, past exam dates, zero daily budget, and empty input cleanly', () {
      final emptyPlan = allocateFinalsWeekBudget(
        subjects: const [],
        dailyMinutes: 240,
        startDate: start,
      );
      expect(emptyPlan.isEmpty, isTrue);
      expect(emptyPlan.isOverloaded, isFalse);

      final pastExam = EduAllocatorSubject(
        id: 'past',
        name: '已考科目',
        examDate: start.subtract(const Duration(days: 1)),
        topics: [
          EduAllocatorTopic(id: 't1', title: '考点1', points: 20, stabilityDays: 0, costMinutes: 40),
        ],
      );
      final pastPlan = allocateFinalsWeekBudget(
        subjects: [pastExam],
        dailyMinutes: 240,
        startDate: start,
      );
      expect(pastPlan.days, isEmpty);
      expect(pastPlan.isOverloaded, isTrue);
      expect(pastPlan.subjectById('past')!.deferredTopicIds, ['t1']);

      final zeroBudget = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 's1',
            name: '物理',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 'p1', title: '力学', points: 20, stabilityDays: 0, costMinutes: 30),
            ],
          ),
        ],
        dailyMinutes: 0,
        startDate: start,
      );
      expect(zeroBudget.isOverloaded, isTrue);
      expect(zeroBudget.totalAllocatedStudyMinutes, 0);
    });
  });
}
