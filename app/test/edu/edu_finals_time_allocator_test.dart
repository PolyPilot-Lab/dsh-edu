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
      // Collapsed demand = 240 + 180 + 300 = 720m; already-retained Exam 1 (135m) receives 0m.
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

    test('beats an independent 0.25 proximity-floor baseline on a tight-budget OOD asymmetric 4-exam bottleneck', () {
      // Tight budget: 150m/day -> 120m study/day (600m total across 5 days).
      // 4 exams:
      // - Exam 1 (Day 1): 2 already-retained verified topics (S=28d, 60m each -> 120m proximity-floor trap).
      // - Exam 2 (Day 2): 4 collapsed high-mark topics (25 pts, 60m each = 240m -> needs ALL of Day 0 & Day 1).
      // - Exam 3 (Day 4): 2 collapsed topics (25 pts, 60m each = 120m).
      // - Exam 4 (Day 5): 4 collapsed topics (20 pts, 60m each = 240m).
      // Total collapsed demand = 240 + 120 + 240 = 600m = EXACT 5-day capacity.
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
        id: 'day4_collapsed',
        name: '崩盘概率',
        examDate: start.add(const Duration(days: 4)),
        topics: [
          for (var i = 1; i <= 2; i++)
            EduAllocatorTopic(
              id: 'd4_$i',
              title: '核心概率-$i',
              points: 25,
              stabilityDays: 0.0,
              costMinutes: 60,
            ),
        ],
      );
      final exam4 = EduAllocatorSubject(
        id: 'day5_collapsed',
        name: '崩盘物理',
        examDate: start.add(const Duration(days: 5)),
        topics: [
          for (var i = 1; i <= 4; i++)
            EduAllocatorTopic(
              id: 'd5_$i',
              title: '核心物理-$i',
              points: 20,
              stabilityDays: 0.0,
              costMinutes: 60,
            ),
        ],
      );
      final subjects = [exam1, exam2, exam3, exam4];
      const scheduler = EduFsrsScheduler();

      // Independent FSRS-5 evaluator computing exact expected retained points
      // for any day-assignment map (subjectId::topicId -> dayIndex).
      double evaluateSchedulePoints(Map<String, int> assignedDayByKey) {
        var total = 0.0;
        for (final subj in subjects) {
          final examUtc = subj.examDate.toUtc();
          for (final topic in subj.topics) {
            final key = '${subj.id}::${topic.id}';
            final dayIdx = assignedDayByKey[key];
            final double retention;
            if (dayIdx != null) {
              final studyUtc = start.add(Duration(days: dayIdx));
              final post = scheduler.review(
                topic.toCardState(subjectId: subj.id, subjectName: subj.name),
                EduFsrsRating.good,
                now: studyUtc,
              );
              final daysToExam = examUtc.difference(studyUtc).inMicroseconds / Duration.microsecondsPerDay;
              retention = scheduler.retrievability(
                elapsedDays: daysToExam,
                stabilityDays: post.card.stabilityDays,
              );
            } else if (topic.stabilityDays > 0 && topic.lastReviewedAt != null) {
              final elapsed = examUtc.difference(topic.lastReviewedAt!.toUtc()).inMicroseconds /
                  Duration.microsecondsPerDay;
              retention = scheduler.retrievability(
                elapsedDays: elapsed,
                stabilityDays: topic.stabilityDays,
              );
            } else {
              retention = 0.0;
            }
            total += topic.points * retention;
          }
        }
        return total;
      }

      // Independent 0.25 proximity-floor baseline scheduler:
      // Reserves at least 25% of total multi-day study budget (0.25 * 600m = 150m,
      // capped by Day-0 capacity 120m) on Day 0 for tomorrow's exam (daysUntilExam <= 1),
      // then greedily places remaining topics in earliest-deadline / points-per-min order
      // onto their latest feasible day < examDate.
      final baselineRem = List<int>.filled(5, 120);
      final baselineDayByKey = <String, int>{};
      final baselineMinutesBySubj = <String, int>{for (final s in subjects) s.id: 0};
      final baselineScheduledBySubj = <String, int>{for (final s in subjects) s.id: 0};
      final proximityFloorMinutes = (5 * 120 * 0.25).ceil(); // 150m floor

      // Step 1: Enforce proximity floor on Day 0 for Day-1 exam.
      var floorSpent = 0;
      for (final topic in exam1.topics) {
        if (floorSpent >= proximityFloorMinutes) break;
        if (baselineRem[0] >= topic.costMinutes) {
          baselineRem[0] -= topic.costMinutes;
          floorSpent += topic.costMinutes;
          baselineDayByKey['${exam1.id}::${topic.id}'] = 0;
          baselineMinutesBySubj[exam1.id] = baselineMinutesBySubj[exam1.id]! + topic.costMinutes;
          baselineScheduledBySubj[exam1.id] = baselineScheduledBySubj[exam1.id]! + 1;
        }
      }

      // Step 2: Earliest-deadline-first greedy placement for remaining topics.
      final remainingSubjects = [exam2, exam3, exam4];
      for (final subj in remainingSubjects) {
        final daysUntil = subj.examDate.difference(start).inDays;
        final sortedTopics = [...subj.topics]
          ..sort((a, b) => (b.points / b.costMinutes).compareTo(a.points / a.costMinutes));
        for (final topic in sortedTopics) {
          for (var d = daysUntil - 1; d >= 0; d--) {
            if (baselineRem[d] >= topic.costMinutes) {
              baselineRem[d] -= topic.costMinutes;
              baselineDayByKey['${subj.id}::${topic.id}'] = d;
              baselineMinutesBySubj[subj.id] = baselineMinutesBySubj[subj.id]! + topic.costMinutes;
              baselineScheduledBySubj[subj.id] = baselineScheduledBySubj[subj.id]! + 1;
              break;
            }
          }
        }
      }
      final baselineExpectedPoints = evaluateSchedulePoints(baselineDayByKey);

      final roiPlan = allocateFinalsWeekBudget(
        subjects: subjects,
        dailyMinutes: 150, // 120m study/day -> 600m total study = EXACT sum of collapsed Day-2/4/5 demand.
        startDate: start,
      );

      // Verify independent evaluator agrees with roiPlan's reported score.
      final roiAssigned = <String, int>{
        for (final day in roiPlan.days)
          for (final block in day.blocks) '${block.subjectId}::${block.topicId}': day.dayIndex,
      };
      expect(roiPlan.afterExpectedRetainedPoints, closeTo(evaluateSchedulePoints(roiAssigned), 1e-6));

      // Verify the baseline genuinely spent Day 0 on the proximity floor and dropped 2 Day-2 topics.
      expect(baselineMinutesBySubj['day1_safe'], 120);
      expect(baselineScheduledBySubj['day2_collapsed'], 2);

      // Marginal-ROI allocator wastes 0m on Day-1 safe exam and rescues ALL 10 collapsed topics across 4 exams.
      expect(roiPlan.subjectById('day1_safe')!.allocatedMinutes, 0);
      expect(roiPlan.subjectById('day2_collapsed')!.scheduledTopicIds, hasLength(4));
      expect(roiPlan.subjectById('day4_collapsed')!.scheduledTopicIds, hasLength(2));
      expect(roiPlan.subjectById('day5_collapsed')!.scheduledTopicIds, hasLength(4));
      expect(roiPlan.isOverloaded, isFalse);

      // Genuine independent baseline superiority margin (> 40 retained points saved!).
      expect(roiPlan.afterExpectedRetainedPoints, greaterThan(baselineExpectedPoints + 40.0));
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

    test('bounds backtracking cleanly on overloaded 30-day chains and fragmented 7-day 8h DAGs', () {
      // 1. 30-day linear prerequisite chain where Day 0 is blocked by another subject.
      final day0Blocker = EduAllocatorSubject(
        id: 'blocker',
        name: '首日科目',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          EduAllocatorTopic(id: 'b0', title: '占满Day0', points: 100, stabilityDays: 0, costMinutes: 60),
        ],
      );
      final chainTopics = <EduAllocatorTopic>[
        for (var i = 1; i <= 30; i++)
          EduAllocatorTopic(
            id: 't$i',
            title: '长链-$i',
            points: (35 - i).toDouble(),
            stabilityDays: 0,
            costMinutes: 60,
            prerequisites: i == 1 ? const [] : ['t${i - 1}'],
          ),
      ];
      final swChain = Stopwatch()..start();
      final chainPlan = allocateFinalsWeekBudget(
        subjects: [
          day0Blocker,
          EduAllocatorSubject(
            id: 'long_chain',
            name: '长链科目',
            examDate: start.add(const Duration(days: 30)),
            topics: chainTopics,
          ),
        ],
        dailyMinutes: 75, // 60m study/day -> 30 slots total, 31 topics -> overloaded!
        startDate: start,
      );
      swChain.stop();
      expect(swChain.elapsedMilliseconds, lessThan(500));
      expect(chainPlan.isOverloaded, isTrue);

      // 2. Fragmented 7-day 8h/day (384m study/day) DAG where every day has 12m free
      // (total prefixFree = 72m >= 60m) yet no single day fits a 60m dependent,
      // defeating prefix-sum pruning alone and exercising memoization + step budget.
      final fragTopics = <EduAllocatorTopic>[];
      for (var d = 1; d <= 6; d++) {
        for (var k = 0; k < 6; k++) {
          final id = 'd${d}_k$k';
          fragTopics.add(
            EduAllocatorTopic(
              id: id,
              title: id,
              points: (50 - d * 3 - k).toDouble(),
              stabilityDays: 0,
              costMinutes: 62, // 6 * 62 = 372m per day -> 12m fragmented gap per day!
              prerequisites: d == 1 ? const [] : [for (var p = 0; p < 6; p++) 'd${d - 1}_k$p'],
            ),
          );
        }
      }
      fragTopics.add(
        EduAllocatorTopic(
          id: 'cap',
          title: '综合压轴',
          points: 10,
          stabilityDays: 0,
          costMinutes: 60,
          prerequisites: [for (var p = 0; p < 6; p++) 'd6_k$p'],
        ),
      );
      final day0FragBlocker = EduAllocatorSubject(
        id: 'frag_b0',
        name: '首日压轴',
        examDate: start.add(const Duration(days: 1)),
        topics: [
          EduAllocatorTopic(id: 'fb0', title: '占372m', points: 200, stabilityDays: 0, costMinutes: 372),
        ],
      );
      final swFrag = Stopwatch()..start();
      final fragPlan = allocateFinalsWeekBudget(
        subjects: [
          day0FragBlocker,
          EduAllocatorSubject(
            id: 'frag_dag',
            name: '碎片DAG',
            examDate: start.add(const Duration(days: 7)),
            topics: fragTopics,
          ),
        ],
        dailyMinutes: 480, // 384m study/day
        startDate: start,
      );
      swFrag.stop();
      expect(swFrag.elapsedMilliseconds, lessThan(500));
      expect(fragPlan.isOverloaded, isTrue);

      // 3. Independent sibling prerequisites (fork DAG: P1=30m, P2=40m -> A=20m at 50m/day x 2d):
      // exact ancestor-cost pruning must NOT falsely prune placing P2 on Day 0 while P1 fits on Day 1!
      final forkPlan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'fork',
            name: '分支前置',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 'P1', title: '分支1', points: 2, stabilityDays: 0, costMinutes: 30),
              EduAllocatorTopic(id: 'P2', title: '分支2', points: 2, stabilityDays: 0, costMinutes: 40),
              EduAllocatorTopic(
                id: 'A',
                title: '汇合大题',
                points: 50,
                stabilityDays: 0,
                costMinutes: 20,
                prerequisites: const ['P1', 'P2'],
              ),
            ],
          ),
        ],
        dailyMinutes: 63, // 50m study + 13m (20%) reserve
        startDate: start,
      );
      expect(forkPlan.dailyStudyBudgetMinutes, 50);
      expect(forkPlan.isOverloaded, isFalse);
      expect(forkPlan.subjectById('fork')!.scheduledTopicIds, unorderedEquals(['P1', 'P2', 'A']));
    });

    test('handles mixed local/UTC dates, enforces examUtc > startUtc, and avoids same-day past-review drops', () {
      // Construct an already-expired exam whose instant is 2h BEFORE startDate,
      // testing both (local startDate, UTC examDate) and (UTC startDate, local examDate).
      final localStart = DateTime(2027, 1, 10, 20, 0);
      final expiredUtcExam = localStart.toUtc().subtract(const Duration(hours: 2));
      final utcStart = DateTime.utc(2027, 1, 10, 20, 0);
      final expiredLocalExam = utcStart.toLocal().subtract(const Duration(hours: 2));

      for (final pair in [(localStart, expiredUtcExam), (utcStart, expiredLocalExam)]) {
        final plan = allocateFinalsWeekBudget(
          subjects: [
            EduAllocatorSubject(
              id: 'expired',
              name: '已过期科目',
              examDate: pair.$2,
              topics: [
                EduAllocatorTopic(id: 'e1', title: '已过考点', points: 30, stabilityDays: 0, costMinutes: 30),
              ],
            ),
          ],
          dailyMinutes: 240,
          startDate: pair.$1,
        );
        expect(plan.days, isEmpty);
        final summary = plan.subjectById('expired')!;
        expect(summary.allocatedMinutes, 0);
        expect(summary.scheduledTopicIds, isEmpty);
        expect(summary.deferredTopicIds, ['e1']);
        expect(summary.afterExpectedRetainedPoints, 0.0);
        expect(plan.isOverloaded, isTrue);
      }

      // Upcoming exam across mixed local/UTC DateTimes must schedule strictly before examUtc.
      final upcomingUtcExam = localStart.toUtc().add(const Duration(days: 2));
      final mixedUpcoming = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'mixed_ok',
            name: '跨时区科目',
            examDate: upcomingUtcExam,
            topics: [
              EduAllocatorTopic(id: 'm1', title: '考点1', points: 25, stabilityDays: 0, costMinutes: 40),
            ],
          ),
        ],
        dailyMinutes: 240,
        startDate: localStart,
      );
      expect(mixedUpcoming.isOverloaded, isFalse);
      final scheduledBlocks = [for (final d in mixedUpcoming.days) ...d.blocks];
      expect(scheduledBlocks, hasLength(1));
      expect(scheduledBlocks.single.dayDate.isBefore(scheduledBlocks.single.examDate), isTrue);
      expect(scheduledBlocks.single.afterRetention, lessThan(1.0));

      // Same-day lastReviewedAt later than midnight startDate must never reduce retention below beforeRetention.
      final midnightStart = DateTime.utc(2027, 1, 10);
      final sameDayPlan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'same_day',
            name: '当日复盘',
            examDate: DateTime.utc(2027, 1, 11, 9, 0),
            topics: [
              EduAllocatorTopic(
                id: 'r1',
                title: '刚复习过',
                points: 20,
                stabilityDays: 2.0,
                lastReviewedAt: DateTime.utc(2027, 1, 10, 14, 0),
                costMinutes: 30,
              ),
            ],
          ),
        ],
        dailyMinutes: 120,
        startDate: midnightStart,
      );
      expect(
        sameDayPlan.afterExpectedRetainedPoints,
        greaterThanOrEqualTo(sameDayPlan.beforeExpectedRetainedPoints),
      );
    });

    test('retries preferSingleMove: false on null/suboptimal shifts and clears stale unschedulableKeys', () {
      // Case 1: preferSingleMove: true shifts sufficient ancestor A (60m) to Day 1 leaving
      // insufficient room for unscheduled prereq P (25m) -> returns null; fallback
      // preferSingleMove: false shifts B1 (20m) + B2 (20m) so BOTH P and C fit with 0m deferred!
      final plan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'early0',
            name: '首日考',
            examDate: start.add(const Duration(days: 1)),
            topics: [
              EduAllocatorTopic(id: 'Z0', title: 'Z0', points: 100, stabilityDays: 0, costMinutes: 80),
            ],
          ),
          EduAllocatorSubject(
            id: 'early1',
            name: '次日考',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 'Z1', title: 'Z1', points: 50, stabilityDays: 0, costMinutes: 35),
            ],
          ),
          EduAllocatorSubject(
            id: 'main',
            name: '主科',
            examDate: start.add(const Duration(days: 3)),
            topics: [
              EduAllocatorTopic(id: 'A', title: 'A', points: 60, stabilityDays: 0, costMinutes: 60),
              EduAllocatorTopic(id: 'B1', title: 'B1', points: 19, stabilityDays: 0, costMinutes: 20),
              EduAllocatorTopic(id: 'B2', title: 'B2', points: 19, stabilityDays: 0, costMinutes: 20),
              EduAllocatorTopic(id: 'P', title: 'P', points: 5, stabilityDays: 0, costMinutes: 25),
              EduAllocatorTopic(
                id: 'C',
                title: 'C',
                points: 20,
                stabilityDays: 0,
                costMinutes: 40,
                prerequisites: const ['P', 'A', 'B1', 'B2'],
              ),
            ],
          ),
        ],
        dailyMinutes: 125, // 100m study + 25m (20%) reserve
        startDate: start,
      );

      expect(plan.isOverloaded, isFalse);
      expect(plan.subjectById('main')!.deferredTopicIds, isEmpty);
      final dayByTopic = <String, int>{
        for (final d in plan.days)
          for (final b in d.blocks)
            if (b.subjectId == 'main') b.topicId: d.dayIndex,
      };
      expect(dayByTopic.keys, unorderedEquals(['A', 'B1', 'B2', 'P', 'C']));
      for (final prereq in ['P', 'A', 'B1', 'B2']) {
        expect(dayByTopic[prereq]!, lessThanOrEqualTo(dayByTopic['C']!));
      }

      // Case 2: preferSingleMove: true yields small positive net gain by moving expensive A (80 pts),
      // while preferSingleMove: false moves cheap B1+B2 (5 pts each) for much higher net retention!
      final roiCompare = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'opt',
            name: '优选组合',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 'A', title: 'A', points: 80, stabilityDays: 0, costMinutes: 60),
              EduAllocatorTopic(id: 'B1', title: 'B1', points: 5, stabilityDays: 0, costMinutes: 20),
              EduAllocatorTopic(id: 'B2', title: 'B2', points: 5, stabilityDays: 0, costMinutes: 20),
              EduAllocatorTopic(
                id: 'C',
                title: 'C',
                points: 10,
                stabilityDays: 0,
                costMinutes: 40,
                prerequisites: const ['A', 'B1', 'B2'],
              ),
            ],
          ),
        ],
        dailyMinutes: 125, // 100m study/day
        startDate: start,
      );
      expect(roiCompare.isOverloaded, isFalse);
      expect(roiCompare.days.first.blocks.map((b) => b.topicId), unorderedEquals(['B1', 'B2']));
      expect(roiCompare.days.last.blocks.map((b) => b.topicId), unorderedEquals(['A', 'C']));
    });

    test('handles zero-point topics, duplicate IDs, exact 0.30 reserve split, and unverified retention guards', () {
      // Zero-point topic must not trigger spurious overload warning when budget is ample.
      final zeroPtsPlan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'zp',
            name: '含零分项',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 'real', title: '正分考点', points: 20, stabilityDays: 0, costMinutes: 30),
              EduAllocatorTopic(id: 'zero', title: '零分说明', points: 0, stabilityDays: 0, costMinutes: 30),
            ],
          ),
        ],
        dailyMinutes: 120,
        startDate: start,
      );
      expect(zeroPtsPlan.isOverloaded, isFalse);
      expect(zeroPtsPlan.overloadWarnings, isEmpty);

      // Duplicate subject IDs and duplicate topic IDs must neither crash nor corrupt capacity.
      final dupPlan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'dup',
            name: '重复科1',
            examDate: start.add(const Duration(days: 2)),
            topics: [
              EduAllocatorTopic(id: 't1', title: '第一版', points: 20, stabilityDays: 0, costMinutes: 30),
              EduAllocatorTopic(id: 't1', title: '重复版', points: 40, stabilityDays: 0, costMinutes: 60),
            ],
          ),
          EduAllocatorSubject(
            id: 'dup',
            name: '重复科2',
            examDate: start.add(const Duration(days: 3)),
            topics: [
              EduAllocatorTopic(id: 't2', title: '第二科考点', points: 20, stabilityDays: 0, costMinutes: 30),
            ],
          ),
        ],
        dailyMinutes: 100,
        practiceReserveRatio: 0.30, // Exact 30% -> 70m study + 30m reserve (no IEEE-754 off-by-1).
        startDate: start,
      );
      expect(dupPlan.dailyStudyBudgetMinutes, 70);
      expect(dupPlan.dailyPracticeReserveMinutes, 30);
      expect(dupPlan.subjects, hasLength(1));
      for (final day in dupPlan.days) {
        expect(day.allocatedStudyMinutes, lessThanOrEqualTo(day.studyBudgetMinutes));
      }

      // High-retention unverified or repeat-slip topics are NOT marked alreadyRetained.
      final guardPlan = allocateFinalsWeekBudget(
        subjects: [
          EduAllocatorSubject(
            id: 'guard',
            name: '核验守卫',
            examDate: start.add(const Duration(days: 1)),
            topics: [
              EduAllocatorTopic(
                id: 'unverified',
                title: '未闭卷核验',
                points: 20,
                stabilityDays: 28.0,
                lastReviewedAt: start,
                costMinutes: 30,
                verifiedClosedBook: false,
              ),
              EduAllocatorTopic(
                id: 'slip',
                title: '反复错升级',
                points: 20,
                stabilityDays: 28.0,
                lastReviewedAt: start,
                costMinutes: 30,
                verifiedClosedBook: true,
                repeatSlipEscalated: true,
              ),
            ],
          ),
        ],
        dailyMinutes: 120,
        startDate: start,
      );
      expect(guardPlan.subjectById('guard')!.alreadyRetainedTopicIds, isEmpty);
      expect(guardPlan.subjectById('guard')!.scheduledTopicIds, unorderedEquals(['unverified', 'slip']));
    });
  });
}
