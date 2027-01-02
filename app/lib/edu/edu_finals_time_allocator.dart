// Joint cross-subject marginal-ROI water-filling Finals Week time allocator.
// Reuses exact FSRS-5 power-law forgetting math (EduFsrsScheduler) to allocate
// scarce pre-exam study minutes across multiple subjects with distinct exam
// dates, prerequisite dependency closures, and a 20% closed-book self-test reserve.
//
// Zero proximity-floor waste: an already-retained Day-1 topic (R(t_exam) >= 0.92,
// tiny ΔR) yields study time to collapsed high-mark Day-2/Day-5 exams.
// Kept pure Dart (zero lib/ui/ imports) to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;

import 'edu_fsrs_scheduler.dart';

/// Default fraction of daily study time reserved for closed-book self-testing.
const double eduDefaultPracticeReserveRatio = 0.20;

/// Retention floor above which a closed-book verified, non-escalated topic with
/// negligible marginal gain (`< eduAlreadyRetainedMinDeltaR`) is skipped so
/// scarce finals hours are never wasted on already-mastered material.
const double eduAlreadyRetainedThreshold = 0.92;
const double eduAlreadyRetainedMinDeltaR = 0.015;

/// Priority multiplier applied to escalated repeat-slips during ROI ranking.
/// Reported `beforeExpectedRetainedPoints` and `afterExpectedRetainedPoints`
/// always stay un-inflated exact `points * R(t_exam)`.
const double eduDefaultRepeatSlipWeight = 1.25;

/// Gentle tie/priority factor for unverified (viewed/assisted-only) topics.
const double eduDefaultUnverifiedWeight = 1.08;

/// One schedulable topic inside an [EduAllocatorSubject].
final class EduAllocatorTopic {
  EduAllocatorTopic({
    required this.id,
    required this.title,
    required this.points,
    required this.stabilityDays,
    this.difficulty = 5.0,
    this.lastReviewedAt,
    required this.costMinutes,
    List<String> prerequisites = const [],
    this.repeatSlipEscalated = false,
    this.verifiedClosedBook = false,
  }) : prerequisites = List<String>.unmodifiable(
         [
           for (final p in prerequisites)
             if (p.trim().isNotEmpty) p.trim(),
         ],
       );

  final String id;
  final String title;

  /// Relative exam mark weight (must be finite; non-positive values clamp to 0).
  final double points;

  /// Current FSRS-5 memory stability `S` in days (`0` if unstudied).
  final double stabilityDays;

  /// Current FSRS-5 difficulty `D ∈ [1.0, 10.0]`.
  final double difficulty;

  /// UTC timestamp of most recent review, or `null` if unreviewed.
  final DateTime? lastReviewedAt;

  /// Estimated focused review cost in minutes (`>= 1`).
  final int costMinutes;

  /// IDs of prerequisite topics within the same subject.
  final List<String> prerequisites;

  /// True if the concept is escalated as a cross-lesson repeat slip.
  final bool repeatSlipEscalated;

  /// True only if the student has passed this topic independently closed-book.
  final bool verifiedClosedBook;

  double get effectivePoints => (points.isFinite && points > 0) ? points : 0.0;
  double get effectiveStability => (stabilityDays.isFinite && stabilityDays > 0)
      ? stabilityDays.clamp(0.0, EduFsrsScheduler.maxStabilityDays)
      : 0.0;
  double get effectiveDifficulty => difficulty.isFinite
      ? difficulty.clamp(EduFsrsScheduler.minDifficulty, EduFsrsScheduler.maxDifficulty)
      : 5.0;
  int get effectiveCostMinutes => costMinutes < 1 ? 1 : costMinutes;

  EduFsrsCardState toCardState({required String subjectId, required String subjectName}) => EduFsrsCardState(
    key: '$subjectId/$id',
    subject: subjectName,
    title: title,
    stabilityDays: effectiveStability,
    difficulty: effectiveDifficulty,
    reps: (effectiveStability > 0 && lastReviewedAt != null) ? 1 : 0,
    lapses: repeatSlipEscalated ? 2 : 0,
    lastReviewedAt: lastReviewedAt?.toUtc(),
    lastRating: (effectiveStability > 0 && lastReviewedAt != null) ? EduFsrsRating.good : null,
  );
}

/// One exam subject participating in joint cross-subject Finals Week allocation.
final class EduAllocatorSubject {
  EduAllocatorSubject({
    required this.id,
    required this.name,
    required this.examDate,
    required List<EduAllocatorTopic> topics,
  }) : topics = List<EduAllocatorTopic>.unmodifiable(topics);

  final String id;
  final String name;
  final DateTime examDate;
  final List<EduAllocatorTopic> topics;
}

/// One scheduled study block assigned to a specific pre-exam day.
final class EduAllocatedBlock {
  const EduAllocatedBlock({
    required this.subjectId,
    required this.subjectName,
    required this.topicId,
    required this.topicTitle,
    required this.dayIndex,
    required this.dayDate,
    required this.examDate,
    required this.costMinutes,
    required this.points,
    required this.beforeRetention,
    required this.afterRetention,
    required this.marginalPointsGain,
    required this.roiPointsPerMinute,
    required this.repeatSlipEscalated,
    required this.verifiedClosedBook,
    required this.isPrerequisiteSupport,
  });

  final String subjectId;
  final String subjectName;
  final String topicId;
  final String topicTitle;
  final int dayIndex;
  final DateTime dayDate;
  final DateTime examDate;
  final int costMinutes;
  final double points;

  /// Exact FSRS-5 `R_before(t_exam)` without this review.
  final double beforeRetention;

  /// Exact FSRS-5 `R_after(t_exam)` after reviewing on [dayDate].
  final double afterRetention;

  /// Un-inflated `points * max(0, afterRetention - beforeRetention)`.
  final double marginalPointsGain;

  /// Weighted marginal ROI used during selection (`points * ΔR * weight / cost`).
  final double roiPointsPerMinute;

  final bool repeatSlipEscalated;
  final bool verifiedClosedBook;

  /// True when pulled in primarily to unlock a higher-ROI dependent topic.
  final bool isPrerequisiteSupport;
}

/// Cross-subject schedule for a single day inside [EduFinalsAllocationPlan].
final class EduAllocatedDay {
  EduAllocatedDay({
    required this.dayIndex,
    required this.date,
    required this.totalBudgetMinutes,
    required this.studyBudgetMinutes,
    required this.practiceReserveMinutes,
    required List<EduAllocatedBlock> blocks,
  }) : blocks = List<EduAllocatedBlock>.unmodifiable(blocks);

  final int dayIndex;
  final DateTime date;
  final int totalBudgetMinutes;
  final int studyBudgetMinutes;
  final int practiceReserveMinutes;
  final List<EduAllocatedBlock> blocks;

  int get allocatedStudyMinutes => blocks.fold<int>(0, (sum, b) => sum + b.costMinutes);
  int get unusedStudyMinutes => math.max(0, studyBudgetMinutes - allocatedStudyMinutes);
  bool get isEmpty => blocks.isEmpty;
}

/// Per-subject allocation summary and honest FSRS-5 expected retention delta.
final class EduSubjectAllocationSummary {
  EduSubjectAllocationSummary({
    required this.subjectId,
    required this.subjectName,
    required this.examDate,
    required this.daysUntilExam,
    required this.totalPoints,
    required this.beforeExpectedRetainedPoints,
    required this.afterExpectedRetainedPoints,
    required this.allocatedMinutes,
    required List<String> scheduledTopicIds,
    required List<String> alreadyRetainedTopicIds,
    required List<String> deferredTopicIds,
    required this.deferredMinutes,
  }) : scheduledTopicIds = List<String>.unmodifiable(scheduledTopicIds),
       alreadyRetainedTopicIds = List<String>.unmodifiable(alreadyRetainedTopicIds),
       deferredTopicIds = List<String>.unmodifiable(deferredTopicIds);

  final String subjectId;
  final String subjectName;
  final DateTime examDate;
  final int daysUntilExam;
  final double totalPoints;
  final double beforeExpectedRetainedPoints;
  final double afterExpectedRetainedPoints;
  final int allocatedMinutes;
  final List<String> scheduledTopicIds;
  final List<String> alreadyRetainedTopicIds;
  final List<String> deferredTopicIds;
  final int deferredMinutes;

  bool get isOverloaded => deferredTopicIds.isNotEmpty;
  double get marginalGainPoints => math.max(0.0, afterExpectedRetainedPoints - beforeExpectedRetainedPoints);
  double get beforeRetentionRatio => totalPoints > 0 ? (beforeExpectedRetainedPoints / totalPoints).clamp(0.0, 1.0) : 0.0;
  double get afterRetentionRatio => totalPoints > 0 ? (afterExpectedRetainedPoints / totalPoints).clamp(0.0, 1.0) : 0.0;
}

/// Explicit overload warning surfaced when pre-exam demand exceeds capacity.
final class EduAllocatorWarning {
  const EduAllocatorWarning({
    required this.subjectId,
    required this.subjectName,
    required this.deferredTopicCount,
    required this.deferredMinutes,
    required this.daysUntilExam,
    required this.message,
  });

  final String subjectId;
  final String subjectName;
  final int deferredTopicCount;
  final int deferredMinutes;
  final int daysUntilExam;
  final String message;
}

/// Complete multi-subject Finals Week allocation output.
final class EduFinalsAllocationPlan {
  EduFinalsAllocationPlan({
    required this.startDate,
    required this.dailyMinutes,
    required this.practiceReserveRatio,
    required this.dailyStudyBudgetMinutes,
    required this.dailyPracticeReserveMinutes,
    required List<EduAllocatedDay> days,
    required List<EduSubjectAllocationSummary> subjects,
    required List<EduAllocatorWarning> overloadWarnings,
  }) : days = List<EduAllocatedDay>.unmodifiable(days),
       subjects = List<EduSubjectAllocationSummary>.unmodifiable(subjects),
       overloadWarnings = List<EduAllocatorWarning>.unmodifiable(overloadWarnings);

  final DateTime startDate;
  final int dailyMinutes;
  final double practiceReserveRatio;
  final int dailyStudyBudgetMinutes;
  final int dailyPracticeReserveMinutes;
  final List<EduAllocatedDay> days;
  final List<EduSubjectAllocationSummary> subjects;
  final List<EduAllocatorWarning> overloadWarnings;

  bool get isOverloaded => overloadWarnings.isNotEmpty;
  bool get isEmpty => subjects.every((s) => s.totalPoints <= 0 && s.scheduledTopicIds.isEmpty && s.deferredTopicIds.isEmpty);

  int get totalAllocatedStudyMinutes => days.fold<int>(0, (sum, d) => sum + d.allocatedStudyMinutes);
  int get totalStudyCapacityMinutes => days.fold<int>(0, (sum, d) => sum + d.studyBudgetMinutes);
  int get totalPracticeReserveMinutes => days.fold<int>(0, (sum, d) => sum + d.practiceReserveMinutes);
  double get totalPoints => subjects.fold<double>(0.0, (sum, s) => sum + s.totalPoints);
  double get beforeExpectedRetainedPoints =>
      subjects.fold<double>(0.0, (sum, s) => sum + s.beforeExpectedRetainedPoints);
  double get afterExpectedRetainedPoints =>
      subjects.fold<double>(0.0, (sum, s) => sum + s.afterExpectedRetainedPoints);
  double get marginalGainPoints => math.max(0.0, afterExpectedRetainedPoints - beforeExpectedRetainedPoints);
  double get beforeRetentionRatio => totalPoints > 0 ? (beforeExpectedRetainedPoints / totalPoints).clamp(0.0, 1.0) : 0.0;
  double get afterRetentionRatio => totalPoints > 0 ? (afterExpectedRetainedPoints / totalPoints).clamp(0.0, 1.0) : 0.0;

  EduSubjectAllocationSummary? subjectById(String subjectId) {
    for (final s in subjects) {
      if (s.subjectId == subjectId) return s;
    }
    return null;
  }
}

final class _TopicRuntime {
  _TopicRuntime({
    required this.subject,
    required this.topic,
    required this.examDateUtc,
    required this.daysUntilExam,
    required this.lastEligibleDayIndex,
    required this.beforeRetention,
    required this.alreadyRetained,
  });

  final EduAllocatorSubject subject;
  final EduAllocatorTopic topic;
  final DateTime examDateUtc;
  final int daysUntilExam;
  final int lastEligibleDayIndex;
  final double beforeRetention;
  final bool alreadyRetained;

  String get globalKey => '${subject.id}::${topic.id}';
  double get priorityWeight =>
      (topic.repeatSlipEscalated ? eduDefaultRepeatSlipWeight : 1.0) *
      (!topic.verifiedClosedBook ? eduDefaultUnverifiedWeight : 1.0);
}

final class _ClusterPlacement {
  const _ClusterPlacement({
    required this.anchor,
    required this.orderedTopics,
    required this.dayByGlobalKey,
    required this.afterRetentionByGlobalKey,
    required this.shiftedDayByGlobalKey,
    required this.shiftedAfterRetentionByGlobalKey,
    required this.totalCost,
    required this.weightedGain,
    required this.rawPointsGain,
    required this.roi,
    required this.scarcityAdjustedRoi,
  });

  final _TopicRuntime anchor;
  final List<_TopicRuntime> orderedTopics;
  final Map<String, int> dayByGlobalKey;
  final Map<String, double> afterRetentionByGlobalKey;
  final Map<String, int> shiftedDayByGlobalKey;
  final Map<String, double> shiftedAfterRetentionByGlobalKey;
  final int totalCost;
  final double weightedGain;
  final double rawPointsGain;
  final double roi;
  final double scarcityAdjustedRoi;
}

/// Allocates scarce pre-exam study minutes across multiple subjects using joint
/// marginal-ROI water-filling under exact FSRS-5 power-law forgetting physics.
///
/// Key invariants:
/// - **Hard Exam Deadlines**: topics for subject `s` are scheduled strictly
///   before `s.examDate` (days `0 .. daysUntilExam - 1`).
/// - **Zero Proximity-Floor Waste**: already-retained verified topics
///   (`R_before(t_exam) >= 0.92`, negligible `ΔR`) are skipped instead of
///   consuming Day-0 budget needed by collapsed Day-2/Day-5 exams.
/// - **Latest-Feasible Pre-Deadline Placement**: packing selected dependency
///   closures into the latest feasible days `< examDate` simultaneously leaves
///   early days free for tighter-deadline exams AND minimizes pre-exam decay
///   (`t_exam - t_study`), raising `R_after(t_exam)`.
/// - **20% Practice Reserve**: at least [practiceReserveRatio] of every day's
///   budget is preserved for closed-book self-testing.
/// - **Prerequisite Dependency Closure**: cycle-safe topological closure ensures
///   every required unretained prerequisite is scheduled on or before its
///   dependent topic.
EduFinalsAllocationPlan allocateFinalsWeekBudget({
  required List<EduAllocatorSubject> subjects,
  required int dailyMinutes,
  required DateTime startDate,
  double practiceReserveRatio = eduDefaultPracticeReserveRatio,
  EduFsrsScheduler scheduler = const EduFsrsScheduler(),
}) {
  final effectiveDaily = dailyMinutes < 0 ? 0 : dailyMinutes;
  final clampedReserve = practiceReserveRatio.isFinite ? practiceReserveRatio.clamp(0.0, 0.50) : eduDefaultPracticeReserveRatio;
  final studyBudgetPerDay = (effectiveDaily * (1.0 - clampedReserve)).floor();
  final practiceReservePerDay = effectiveDaily - studyBudgetPerDay;
  final startUtc = startDate.toUtc();
  final startCalendarUtc = DateTime.utc(startDate.year, startDate.month, startDate.day);

  DateTime dayDateUtc(int dayIndex) => startCalendarUtc.add(Duration(days: dayIndex));
  DateTime studyInstantUtc(int dayIndex) => startUtc.add(Duration(days: dayIndex));

  // Build normalized runtime metadata for every topic across all subjects.
  final subjectDaysUntilExam = <String, int>{};
  final topicsBySubject = <String, Map<String, _TopicRuntime>>{};
  final allTopics = <_TopicRuntime>[];
  var maxEligibleDayIndex = -1;

  for (final subject in subjects) {
    final examUtc = subject.examDate.toUtc();
    final examCalendarUtc = DateTime.utc(subject.examDate.year, subject.examDate.month, subject.examDate.day);
    final calDays = examCalendarUtc.difference(startCalendarUtc).inDays;
    final lastEligible = calDays > 0 ? calDays - 1 : -1;
    subjectDaysUntilExam[subject.id] = calDays;
    if (lastEligible > maxEligibleDayIndex) {
      maxEligibleDayIndex = lastEligible;
    }

    final map = <String, _TopicRuntime>{};
    for (final topic in subject.topics) {
      final beforeR = _computeBeforeRetention(
        topic: topic,
        subject: subject,
        examUtc: examUtc,
        scheduler: scheduler,
      );
      // Probe best possible single-review R_after on the day right before exam.
      final bestProbeTime = lastEligible >= 0 ? studyInstantUtc(lastEligible) : startUtc;
      final bestAfterR = _computeAfterRetention(
        topic: topic,
        subject: subject,
        studyUtc: bestProbeTime,
        examUtc: examUtc,
        scheduler: scheduler,
      );
      final bestDeltaR = math.max(0.0, bestAfterR - beforeR);
      final alreadyRetained = topic.verifiedClosedBook &&
          !topic.repeatSlipEscalated &&
          beforeR >= eduAlreadyRetainedThreshold &&
          bestDeltaR < eduAlreadyRetainedMinDeltaR;

      final rt = _TopicRuntime(
        subject: subject,
        topic: topic,
        examDateUtc: examUtc,
        daysUntilExam: calDays,
        lastEligibleDayIndex: lastEligible,
        beforeRetention: beforeR,
        alreadyRetained: alreadyRetained,
      );
      map[topic.id] = rt;
      allTopics.add(rt);
    }
    topicsBySubject[subject.id] = map;
  }

  final runtimeByGlobalKey = <String, _TopicRuntime>{
    for (final rt in allTopics) rt.globalKey: rt,
  };
  final horizonDays = maxEligibleDayIndex >= 0 ? maxEligibleDayIndex + 1 : 0;
  final remainingCapacity = List<int>.filled(horizonDays, studyBudgetPerDay);
  final scheduledDayByKey = <String, int>{};
  final scheduledAfterRByKey = <String, double>{};
  final scheduledBlocksByDay = <int, List<EduAllocatedBlock>>{
    for (var d = 0; d < horizonDays; d++) d: <EduAllocatedBlock>[],
  };

  // Iteratively pick the feasible unscheduled dependency-closed cluster with
  // the highest marginal expected exam-day score retention gain per minute.
  final unschedulableKeys = <String>{};
  while (horizonDays > 0 && studyBudgetPerDay > 0) {
    // Measure current pre-exam capacity scarcity per subject (urgent remaining
    // demand / remaining capacity before that subject's exam). Used purely as a
    // subtle deadline-protection tie/scarcity weight for high-ROI topics; NEVER
    // creates a floor for zero-ΔR topics because ROI multiplies by ΔR!
    final scarcityBySubject = _computeSubjectScarcity(
      subjects: subjects,
      topicsBySubject: topicsBySubject,
      subjectDaysUntilExam: subjectDaysUntilExam,
      remainingCapacity: remainingCapacity,
      scheduledKeys: scheduledDayByKey.keys.toSet(),
    );

    _ClusterPlacement? best;
    for (final anchor in allTopics) {
      if (anchor.alreadyRetained) continue;
      if (anchor.lastEligibleDayIndex < 0) continue;
      if (scheduledDayByKey.containsKey(anchor.globalKey)) continue;
      if (unschedulableKeys.contains(anchor.globalKey)) continue;

      final subjectTopics = topicsBySubject[anchor.subject.id]!;
      final closure = _buildUnscheduledClosure(
        anchor: anchor,
        subjectTopics: subjectTopics,
        scheduledKeys: scheduledDayByKey.keys.toSet(),
      );
      if (closure.isEmpty) continue;

      _ClusterPlacement? tryPlacement({required bool preferSingleMove}) => _tryPlaceClusterLatestFeasible(
        anchor: anchor,
        closure: closure,
        subjectTopics: subjectTopics,
        runtimeByGlobalKey: runtimeByGlobalKey,
        remainingCapacity: remainingCapacity,
        scheduledDayByKey: scheduledDayByKey,
        scheduledAfterRByKey: scheduledAfterRByKey,
        studyInstantUtc: studyInstantUtc,
        scheduler: scheduler,
        scarcityFactor: scarcityBySubject[anchor.subject.id] ?? 1.0,
        preferSingleMove: preferSingleMove,
      );

      var placement = tryPlacement(preferSingleMove: true);
      if (placement != null && placement.weightedGain <= 0 && placement.shiftedDayByGlobalKey.isNotEmpty) {
        // Retry from the original schedule: several cheaper shifts may lose less retention.
        placement = tryPlacement(preferSingleMove: false);
      }
      if (placement == null || placement.weightedGain <= 0) {
        unschedulableKeys.add(anchor.globalKey);
        continue;
      }
      if (best == null || _isBetterPlacement(placement, best)) {
        best = placement;
      }
    }

    if (best == null) break;

    if (best.shiftedDayByGlobalKey.isNotEmpty) {
      unschedulableKeys.clear();
    }

    // Atomically relocate any blocking already-scheduled prerequisites that
    // were left-shifted to make room while preserving prerequisite ordering.
    for (final entry in best.shiftedDayByGlobalKey.entries) {
      final globalKey = entry.key;
      final newDay = entry.value;
      final oldDay = scheduledDayByKey[globalKey]!;
      if (oldDay == newDay) continue;

      final rt = runtimeByGlobalKey[globalKey]!;
      final cost = rt.topic.effectiveCostMinutes;
      final newAfterR = best.shiftedAfterRetentionByGlobalKey[globalKey]!;
      final deltaR = math.max(0.0, newAfterR - rt.beforeRetention);
      final rawGain = rt.topic.effectivePoints * deltaR;
      final weightedRoi = (rawGain * rt.priorityWeight) / cost;

      final oldList = scheduledBlocksByDay[oldDay]!;
      final idx = oldList.indexWhere((b) => b.subjectId == rt.subject.id && b.topicId == rt.topic.id);
      final prevBlock = oldList.removeAt(idx);

      remainingCapacity[oldDay] += cost;
      remainingCapacity[newDay] -= cost;
      scheduledDayByKey[globalKey] = newDay;
      scheduledAfterRByKey[globalKey] = newAfterR;

      scheduledBlocksByDay[newDay]!.add(
        EduAllocatedBlock(
          subjectId: rt.subject.id,
          subjectName: rt.subject.name,
          topicId: rt.topic.id,
          topicTitle: rt.topic.title,
          dayIndex: newDay,
          dayDate: dayDateUtc(newDay),
          examDate: rt.examDateUtc,
          costMinutes: cost,
          points: rt.topic.effectivePoints,
          beforeRetention: rt.beforeRetention,
          afterRetention: newAfterR,
          marginalPointsGain: rawGain,
          roiPointsPerMinute: weightedRoi,
          repeatSlipEscalated: rt.topic.repeatSlipEscalated,
          verifiedClosedBook: rt.topic.verifiedClosedBook,
          isPrerequisiteSupport: prevBlock.isPrerequisiteSupport,
        ),
      );
    }

    // Commit newly placed cluster blocks atomically.
    for (final rt in best.orderedTopics) {
      final assignedDay = best.dayByGlobalKey[rt.globalKey]!;
      final afterR = best.afterRetentionByGlobalKey[rt.globalKey]!;
      final cost = rt.topic.effectiveCostMinutes;
      final deltaR = math.max(0.0, afterR - rt.beforeRetention);
      final rawGain = rt.topic.effectivePoints * deltaR;
      final weightedRoi = (rawGain * rt.priorityWeight) / cost;

      remainingCapacity[assignedDay] -= cost;
      scheduledDayByKey[rt.globalKey] = assignedDay;
      scheduledAfterRByKey[rt.globalKey] = afterR;

      scheduledBlocksByDay[assignedDay]!.add(
        EduAllocatedBlock(
          subjectId: rt.subject.id,
          subjectName: rt.subject.name,
          topicId: rt.topic.id,
          topicTitle: rt.topic.title,
          dayIndex: assignedDay,
          dayDate: dayDateUtc(assignedDay),
          examDate: rt.examDateUtc,
          costMinutes: cost,
          points: rt.topic.effectivePoints,
          beforeRetention: rt.beforeRetention,
          afterRetention: afterR,
          marginalPointsGain: rawGain,
          roiPointsPerMinute: weightedRoi,
          repeatSlipEscalated: rt.topic.repeatSlipEscalated,
          verifiedClosedBook: rt.topic.verifiedClosedBook,
          isPrerequisiteSupport: rt.globalKey != best.anchor.globalKey,
        ),
      );
    }
  }

  // Order blocks inside each day: earliest exam first, preserving prerequisite
  // order within each subject!
  final days = <EduAllocatedDay>[];
  for (var d = 0; d < horizonDays; d++) {
    final blocks = _orderDayBlocksTopologically(
      blocks: scheduledBlocksByDay[d]!,
      topicsBySubject: topicsBySubject,
      subjectDaysUntilExam: subjectDaysUntilExam,
    );
    days.add(
      EduAllocatedDay(
        dayIndex: d,
        date: dayDateUtc(d),
        totalBudgetMinutes: effectiveDaily,
        studyBudgetMinutes: studyBudgetPerDay,
        practiceReserveMinutes: practiceReservePerDay,
        blocks: blocks,
      ),
    );
  }

  // Build per-subject summaries and honest overload warnings.
  final summaries = <EduSubjectAllocationSummary>[];
  final warnings = <EduAllocatorWarning>[];

  final sortedSubjects = [...subjects]
    ..sort((a, b) {
      final dA = subjectDaysUntilExam[a.id] ?? 0;
      final dB = subjectDaysUntilExam[b.id] ?? 0;
      final aUp = dA > 0;
      final bUp = dB > 0;
      if (aUp != bUp) return aUp ? -1 : 1;
      final byDays = dA.compareTo(dB);
      if (byDays != 0) return byDays;
      return a.name.compareTo(b.name);
    });

  for (final subject in sortedSubjects) {
    final map = topicsBySubject[subject.id]!;
    final daysUntil = subjectDaysUntilExam[subject.id] ?? 0;
    var totalPts = 0.0;
    var beforePts = 0.0;
    var afterPts = 0.0;
    var allocMins = 0;
    var deferredMins = 0;
    final scheduledIds = <String>[];
    final retainedIds = <String>[];
    final deferredIds = <String>[];

    for (final topic in subject.topics) {
      final rt = map[topic.id]!;
      final pts = topic.effectivePoints;
      totalPts += pts;
      beforePts += pts * rt.beforeRetention;

      if (scheduledAfterRByKey.containsKey(rt.globalKey)) {
        final afterR = scheduledAfterRByKey[rt.globalKey]!;
        afterPts += pts * afterR;
        allocMins += topic.effectiveCostMinutes;
        scheduledIds.add(topic.id);
      } else if (rt.alreadyRetained) {
        afterPts += pts * rt.beforeRetention;
        retainedIds.add(topic.id);
      } else {
        afterPts += pts * rt.beforeRetention;
        deferredIds.add(topic.id);
        deferredMins += topic.effectiveCostMinutes;
      }
    }

    final summary = EduSubjectAllocationSummary(
      subjectId: subject.id,
      subjectName: subject.name,
      examDate: subject.examDate.toUtc(),
      daysUntilExam: daysUntil,
      totalPoints: totalPts,
      beforeExpectedRetainedPoints: beforePts,
      afterExpectedRetainedPoints: afterPts,
      allocatedMinutes: allocMins,
      scheduledTopicIds: scheduledIds,
      alreadyRetainedTopicIds: retainedIds,
      deferredTopicIds: deferredIds,
      deferredMinutes: deferredMins,
    );
    summaries.add(summary);

    if (deferredIds.isNotEmpty) {
      final message = daysUntil <= 0
          ? '「${subject.name}」考期已到或已过，尚有 ${deferredIds.length} 个考点（$deferredMins 分钟）无法排入考前计划'
          : '「${subject.name}」考前 $daysUntil 天时间缺口 $deferredMins 分钟（${deferredIds.length} 个考点延后），建议提高每日预算或先攻高权重考点';
      warnings.add(
        EduAllocatorWarning(
          subjectId: subject.id,
          subjectName: subject.name,
          deferredTopicCount: deferredIds.length,
          deferredMinutes: deferredMins,
          daysUntilExam: daysUntil,
          message: message,
        ),
      );
    }
  }

  return EduFinalsAllocationPlan(
    startDate: startUtc,
    dailyMinutes: effectiveDaily,
    practiceReserveRatio: clampedReserve,
    dailyStudyBudgetMinutes: studyBudgetPerDay,
    dailyPracticeReserveMinutes: practiceReservePerDay,
    days: days,
    subjects: summaries,
    overloadWarnings: warnings,
  );
}

double _computeBeforeRetention({
  required EduAllocatorTopic topic,
  required EduAllocatorSubject subject,
  required DateTime examUtc,
  required EduFsrsScheduler scheduler,
}) {
  final s = topic.effectiveStability;
  final prev = topic.lastReviewedAt?.toUtc();
  if (s <= 0.0 || prev == null) return 0.0;
  final micros = examUtc.difference(prev).inMicroseconds;
  final elapsedDays = micros <= 0 ? 0.0 : micros / Duration.microsecondsPerDay;
  return scheduler.retrievability(elapsedDays: elapsedDays, stabilityDays: s);
}

double _computeAfterRetention({
  required EduAllocatorTopic topic,
  required EduAllocatorSubject subject,
  required DateTime studyUtc,
  required DateTime examUtc,
  required EduFsrsScheduler scheduler,
}) {
  final card = topic.toCardState(subjectId: subject.id, subjectName: subject.name);
  final reviewResult = scheduler.review(card, EduFsrsRating.good, now: studyUtc);
  final postStability = reviewResult.card.stabilityDays;
  final microsToExam = examUtc.difference(studyUtc).inMicroseconds;
  final daysToExam = microsToExam <= 0 ? 0.0 : microsToExam / Duration.microsecondsPerDay;
  return scheduler.retrievability(elapsedDays: daysToExam, stabilityDays: postStability);
}

/// Computes a bounded deadline-scarcity factor `∈ [1.0, 1.35]` for each subject
/// based on unscheduled urgent demand relative to remaining pre-deadline capacity.
/// Because ROI multiplies by `ΔR`, zero-gain retained topics stay ~0 regardless.
Map<String, double> _computeSubjectScarcity({
  required List<EduAllocatorSubject> subjects,
  required Map<String, Map<String, _TopicRuntime>> topicsBySubject,
  required Map<String, int> subjectDaysUntilExam,
  required List<int> remainingCapacity,
  required Set<String> scheduledKeys,
}) {
  final out = <String, double>{};
  for (final subject in subjects) {
    final daysUntil = subjectDaysUntilExam[subject.id] ?? 0;
    if (daysUntil <= 0) {
      out[subject.id] = 1.0;
      continue;
    }
    var avail = 0;
    final limit = math.min(daysUntil, remainingCapacity.length);
    for (var d = 0; d < limit; d++) {
      avail += remainingCapacity[d];
    }
    var demand = 0;
    for (final rt in topicsBySubject[subject.id]!.values) {
      if (rt.alreadyRetained || scheduledKeys.contains(rt.globalKey)) continue;
      demand += rt.topic.effectiveCostMinutes;
    }
    if (avail <= 0 || demand <= 0) {
      out[subject.id] = 1.0;
      continue;
    }
    final pressure = (demand / avail).clamp(0.0, 2.0);
    // Gentle boost up to +35% when pre-exam slots are saturated, letting
    // earlier-deadline high-gain topics claim scarce slots before later-exam
    // subjects spill back into them.
    out[subject.id] = 1.0 + 0.175 * pressure;
  }
  return out;
}

/// Builds a cycle-safe, topologically ordered dependency closure of unscheduled,
/// non-retained prerequisites ending with [anchor].
List<_TopicRuntime> _buildUnscheduledClosure({
  required _TopicRuntime anchor,
  required Map<String, _TopicRuntime> subjectTopics,
  required Set<String> scheduledKeys,
}) {
  final ordered = <_TopicRuntime>[];
  final visited = <String>{};
  final inStack = <String>{};

  void visit(_TopicRuntime node) {
    if (visited.contains(node.topic.id)) return;
    if (inStack.contains(node.topic.id)) return; // Cycle-safe break.
    inStack.add(node.topic.id);

    // Deterministic prerequisite visitation order.
    final prereqIds = [...node.topic.prerequisites]..sort();
    for (final prereqId in prereqIds) {
      final prereq = subjectTopics[prereqId];
      if (prereq == null) continue;
      if (prereq.alreadyRetained || scheduledKeys.contains(prereq.globalKey)) continue;
      visit(prereq);
    }

    inStack.remove(node.topic.id);
    if (visited.add(node.topic.id)) {
      ordered.add(node);
    }
  }

  visit(anchor);
  return ordered;
}

/// Attempts to place every topic in [closure] into the latest feasible days
/// strictly before the subject's exam while respecting prerequisite order
/// (`day(prereq) <= day(dependent)`).
///
/// When already-scheduled prerequisites occupy full late days and would lock
/// out a dependent topic while earlier days sit idle, this left-shifts those
/// blocking prerequisites (and transitively any of their own scheduled
/// prerequisites) to earlier free days and deducts their exact FSRS-5 retention
/// change from the candidate's net marginal gain.
_ClusterPlacement? _tryPlaceClusterLatestFeasible({
  required _TopicRuntime anchor,
  required List<_TopicRuntime> closure,
  required Map<String, _TopicRuntime> subjectTopics,
  required Map<String, _TopicRuntime> runtimeByGlobalKey,
  required List<int> remainingCapacity,
  required Map<String, int> scheduledDayByKey,
  required Map<String, double> scheduledAfterRByKey,
  required DateTime Function(int dayIndex) studyInstantUtc,
  required EduFsrsScheduler scheduler,
  required double scarcityFactor,
  required bool preferSingleMove,
}) {
  var tempRem = List<int>.of(remainingCapacity);
  var tempScheduledDay = Map<String, int>.of(scheduledDayByKey);
  var shiftedKeys = <String>{};
  final closureIds = {for (final rt in closure) rt.topic.id};

  // Precompute direct dependents inside this closure so when placing backwards
  // (from anchor toward earliest prereqs), each prereq is bounded <= min day of
  // its dependents in the closure.
  final dependentsInClosure = <String, List<String>>{
    for (final rt in closure) rt.topic.id: <String>[],
  };
  for (final rt in closure) {
    for (final prereqId in rt.topic.prerequisites) {
      if (closureIds.contains(prereqId) && prereqId != rt.topic.id) {
        dependentsInClosure[prereqId]!.add(rt.topic.id);
      }
    }
  }

  // Collects all already-scheduled ancestor prerequisites of [node] within the
  // same subject (cycle-safe) so blocking prereqs sitting on full days can be
  // left-shifted out of the way.
  List<_TopicRuntime> scheduledAncestorsOnDay(_TopicRuntime node, int day) {
    final result = <_TopicRuntime>[];
    final seen = <String>{node.topic.id};
    final queue = <String>[...node.topic.prerequisites];
    while (queue.isNotEmpty) {
      final pid = queue.removeLast();
      if (!seen.add(pid)) continue;
      final prt = subjectTopics[pid];
      if (prt == null) continue;
      if (tempScheduledDay[prt.globalKey] == day) {
        result.add(prt);
      }
      queue.addAll(prt.topic.prerequisites);
    }
    // A smaller move can consume the only earlier slot that fits a sufficient one.
    final shortfall = node.topic.effectiveCostMinutes - tempRem[day];
    result.sort((a, b) {
      final aCovers = a.topic.effectiveCostMinutes >= shortfall;
      final bCovers = b.topic.effectiveCostMinutes >= shortfall;
      if (preferSingleMove && aCovers != bCovers) return aCovers ? -1 : 1;
      final byPts = a.topic.effectivePoints.compareTo(b.topic.effectivePoints);
      if (byPts != 0) return byPts;
      return a.topic.id.compareTo(b.topic.id);
    });
    return result;
  }

  // Recursively left-shifts an already-scheduled topic to some day <= [maxDay]
  // without breaking any already-scheduled dependents (moving earlier strictly
  // preserves `day(prereq) <= day(dependent)` for existing dependents) while
  // transitively left-shifting any of its own scheduled prerequisites as needed.
  bool shiftScheduledToAtMost(String globalKey, int maxDay, Set<String> active) {
    final curDay = tempScheduledDay[globalKey];
    if (curDay == null) return true;
    if (curDay <= maxDay) return true;
    if (maxDay < 0 || !active.add(globalKey)) return false;

    final rt = runtimeByGlobalKey[globalKey]!;
    final cost = rt.topic.effectiveCostMinutes;

    for (var targetDay = maxDay; targetDay >= 0; targetDay--) {
      final snapRem = List<int>.of(tempRem);
      final snapSched = Map<String, int>.of(tempScheduledDay);
      final snapShifted = Set<String>.of(shiftedKeys);

      // If targetDay lacks room, try left-shifting this node's own scheduled
      // ancestors currently occupying targetDay.
      if (tempRem[targetDay] < cost) {
        for (final anc in scheduledAncestorsOnDay(rt, targetDay)) {
          if (tempRem[targetDay] >= cost) break;
          if (active.contains(anc.globalKey)) continue;
          shiftScheduledToAtMost(anc.globalKey, targetDay - 1, active);
        }
      }

      if (tempRem[targetDay] < cost) {
        tempRem = snapRem;
        tempScheduledDay = snapSched;
        shiftedKeys = snapShifted;
        continue;
      }

      // Move rt from curDay -> targetDay.
      tempRem[curDay] += cost;
      tempRem[targetDay] -= cost;
      tempScheduledDay[globalKey] = targetDay;
      shiftedKeys.add(globalKey);

      // Ensure all direct scheduled prerequisites of rt now sit at <= targetDay.
      var prereqsOk = true;
      for (final prereqId in rt.topic.prerequisites) {
        final prt = subjectTopics[prereqId];
        if (prt == null) continue;
        final pDay = tempScheduledDay[prt.globalKey];
        if (pDay != null && pDay > targetDay) {
          if (!shiftScheduledToAtMost(prt.globalKey, targetDay, active)) {
            prereqsOk = false;
            break;
          }
        }
      }

      if (prereqsOk) {
        active.remove(globalKey);
        return true;
      }

      tempRem = snapRem;
      tempScheduledDay = snapSched;
      shiftedKeys = snapShifted;
    }

    active.remove(globalKey);
    return false;
  }

  final assignedDayByTopicId = <String, int>{};
  for (var i = closure.length - 1; i >= 0; i--) {
    final rt = closure[i];
    final cost = rt.topic.effectiveCostMinutes;
    var latestAllowed = math.min(rt.lastEligibleDayIndex, tempRem.length - 1);
    for (final depId in dependentsInClosure[rt.topic.id]!) {
      final depDay = assignedDayByTopicId[depId];
      if (depDay != null && depDay < latestAllowed) {
        latestAllowed = depDay;
      }
    }
    if (latestAllowed < 0) return null;

    var chosenDay = -1;
    for (var d = latestAllowed; d >= 0; d--) {
      final snapRem = List<int>.of(tempRem);
      final snapSched = Map<String, int>.of(tempScheduledDay);
      final snapShifted = Set<String>.of(shiftedKeys);

      // If day d is full, try left-shifting blocking scheduled ancestors off day d.
      if (tempRem[d] < cost) {
        for (final anc in scheduledAncestorsOnDay(rt, d)) {
          if (tempRem[d] >= cost) break;
          shiftScheduledToAtMost(anc.globalKey, d - 1, <String>{});
        }
      }

      if (tempRem[d] < cost) {
        tempRem = snapRem;
        tempScheduledDay = snapSched;
        shiftedKeys = snapShifted;
        continue;
      }

      // Reserve day d for rt, then shift any remaining scheduled prereqs sitting > d.
      tempRem[d] -= cost;
      var prereqsOk = true;
      for (final prereqId in rt.topic.prerequisites) {
        final prt = subjectTopics[prereqId];
        if (prt == null) continue;
        final pDay = tempScheduledDay[prt.globalKey];
        if (pDay != null && pDay > d) {
          if (!shiftScheduledToAtMost(prt.globalKey, d, <String>{})) {
            prereqsOk = false;
            break;
          }
        }
      }

      if (prereqsOk) {
        chosenDay = d;
        break;
      }

      tempRem = snapRem;
      tempScheduledDay = snapSched;
      shiftedKeys = snapShifted;
    }

    if (chosenDay < 0) return null;
    assignedDayByTopicId[rt.topic.id] = chosenDay;
  }

  final dayByGlobalKey = <String, int>{};
  final afterRByGlobalKey = <String, double>{};
  final shiftedDayByGlobalKey = <String, int>{};
  final shiftedAfterRByGlobalKey = <String, double>{};
  var totalCost = 0;
  var rawPointsGain = 0.0;
  var weightedGain = 0.0;

  for (final rt in closure) {
    final d = assignedDayByTopicId[rt.topic.id]!;
    final afterR = _computeAfterRetention(
      topic: rt.topic,
      subject: rt.subject,
      studyUtc: studyInstantUtc(d),
      examUtc: rt.examDateUtc,
      scheduler: scheduler,
    );
    final deltaR = math.max(0.0, afterR - rt.beforeRetention);
    final ptsGain = rt.topic.effectivePoints * deltaR;

    dayByGlobalKey[rt.globalKey] = d;
    afterRByGlobalKey[rt.globalKey] = afterR;
    totalCost += rt.topic.effectiveCostMinutes;
    rawPointsGain += ptsGain;
    weightedGain += ptsGain * rt.priorityWeight;
  }

  // Honestly account for the FSRS-5 retention delta of any left-shifted prereqs.
  for (final sKey in shiftedKeys) {
    final origDay = scheduledDayByKey[sKey]!;
    final newDay = tempScheduledDay[sKey]!;
    if (newDay == origDay) continue;
    final sRt = runtimeByGlobalKey[sKey]!;
    final oldAfterR = scheduledAfterRByKey[sKey]!;
    final newAfterR = _computeAfterRetention(
      topic: sRt.topic,
      subject: sRt.subject,
      studyUtc: studyInstantUtc(newDay),
      examUtc: sRt.examDateUtc,
      scheduler: scheduler,
    );
    final shiftPtsDelta = sRt.topic.effectivePoints * (newAfterR - oldAfterR);
    shiftedDayByGlobalKey[sKey] = newDay;
    shiftedAfterRByGlobalKey[sKey] = newAfterR;
    rawPointsGain += shiftPtsDelta;
    weightedGain += shiftPtsDelta * sRt.priorityWeight;
  }

  if (totalCost <= 0) return null;
  final roi = weightedGain / totalCost;
  return _ClusterPlacement(
    anchor: anchor,
    orderedTopics: closure,
    dayByGlobalKey: dayByGlobalKey,
    afterRetentionByGlobalKey: afterRByGlobalKey,
    shiftedDayByGlobalKey: shiftedDayByGlobalKey,
    shiftedAfterRetentionByGlobalKey: shiftedAfterRByGlobalKey,
    totalCost: totalCost,
    weightedGain: weightedGain,
    rawPointsGain: rawPointsGain,
    roi: roi,
    scarcityAdjustedRoi: roi * scarcityFactor,
  );
}

bool _isBetterPlacement(_ClusterPlacement candidate, _ClusterPlacement currentBest) {
  const eps = 1e-9;
  final diff = candidate.scarcityAdjustedRoi - currentBest.scarcityAdjustedRoi;
  if (diff.abs() > eps) return diff > 0;
  final roiDiff = candidate.roi - currentBest.roi;
  if (roiDiff.abs() > eps) return roiDiff > 0;
  // Tie-break: tighter exam deadline -> escalated slip -> higher absolute gain -> deterministic key.
  final byDeadline = candidate.anchor.daysUntilExam.compareTo(currentBest.anchor.daysUntilExam);
  if (byDeadline != 0) return byDeadline < 0;
  if (candidate.anchor.topic.repeatSlipEscalated != currentBest.anchor.topic.repeatSlipEscalated) {
    return candidate.anchor.topic.repeatSlipEscalated;
  }
  final gainDiff = candidate.rawPointsGain - currentBest.rawPointsGain;
  if (gainDiff.abs() > eps) return gainDiff > 0;
  return candidate.anchor.globalKey.compareTo(currentBest.anchor.globalKey) < 0;
}

List<EduAllocatedBlock> _orderDayBlocksTopologically({
  required List<EduAllocatedBlock> blocks,
  required Map<String, Map<String, _TopicRuntime>> topicsBySubject,
  required Map<String, int> subjectDaysUntilExam,
}) {
  if (blocks.length <= 1) return blocks;
  final bySubject = <String, List<EduAllocatedBlock>>{};
  for (final b in blocks) {
    bySubject.putIfAbsent(b.subjectId, () => <EduAllocatedBlock>[]).add(b);
  }

  final subjectOrder = bySubject.keys.toList()
    ..sort((a, b) {
      final byDays = (subjectDaysUntilExam[a] ?? 0).compareTo(subjectDaysUntilExam[b] ?? 0);
      if (byDays != 0) return byDays;
      return a.compareTo(b);
    });

  final result = <EduAllocatedBlock>[];
  for (final subjectId in subjectOrder) {
    final subjBlocks = bySubject[subjectId]!;
    final byTopicId = {for (final b in subjBlocks) b.topicId: b};
    final runtimeMap = topicsBySubject[subjectId] ?? const <String, _TopicRuntime>{};
    final visited = <String>{};
    final inStack = <String>{};

    void emit(String topicId) {
      if (visited.contains(topicId) || inStack.contains(topicId)) return;
      final block = byTopicId[topicId];
      if (block == null) return;
      inStack.add(topicId);
      final prereqs = runtimeMap[topicId]?.topic.prerequisites ?? const <String>[];
      for (final p in prereqs) {
        if (byTopicId.containsKey(p)) emit(p);
      }
      inStack.remove(topicId);
      if (visited.add(topicId)) result.add(block);
    }

    final sortedIds = byTopicId.keys.toList()
      ..sort((a, b) {
        final bA = byTopicId[a]!;
        final bB = byTopicId[b]!;
        final byRoi = bB.roiPointsPerMinute.compareTo(bA.roiPointsPerMinute);
        if (byRoi != 0) return byRoi;
        return a.compareTo(b);
      });
    for (final id in sortedIds) {
      emit(id);
    }
  }
  return result;
}
