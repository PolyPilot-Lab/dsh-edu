// Joint cross-subject marginal-ROI water-filling Finals Week time allocator.
// Reuses exact FSRS-5 power-law forgetting math (EduFsrsScheduler) to allocate
// scarce pre-exam study minutes across multiple subjects with distinct exam
// dates, prerequisite dependency closures, and a 20% closed-book self-test reserve.
//
// Zero proximity-floor waste: an already-retained Day-1 topic (R(t_exam) >= 0.92,
// tiny ΔR) yields study time to collapsed high-mark Day-2/Day-5 exams.
// Kept pure Dart (zero lib/ui/ imports) to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;
import 'dart:typed_data';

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
    required this.denseIndex,
    required this.subject,
    required this.topic,
    required this.examDateUtc,
    required this.daysUntilExam,
    required this.lastEligibleDayIndex,
    required this.beforeRetention,
    required this.bestDeltaR,
    required this.alreadyRetained,
  }) : globalKey = '${subject.id}::${topic.id}';

  final int denseIndex;
  final EduAllocatorSubject subject;
  final EduAllocatorTopic topic;
  final DateTime examDateUtc;
  final int daysUntilExam;
  final int lastEligibleDayIndex;
  final double beforeRetention;
  final double bestDeltaR;
  final bool alreadyRetained;
  final String globalKey;

  double get priorityWeight =>
      (topic.repeatSlipEscalated ? eduDefaultRepeatSlipWeight : 1.0) *
      (!topic.verifiedClosedBook ? eduDefaultUnverifiedWeight : 1.0);
}

final class _AllocatorWorkspace {
  _AllocatorWorkspace({
    required int topicCount,
    required int horizonDays,
    required this.topicCost,
    required this.directPrereqIndices,
    required this.sortedDirectPrereqIndices,
    required this.transitiveAncestorIndices,
    required this.allTopics,
  }) : tempRem = Int32List(horizonDays),
       tempScheduledDay = Int32List(topicCount),
       inClosureMark = Int32List(topicCount),
       closurePosByIndex = Int32List(topicCount),
       ancestorsCostInClosure = Int32List(topicCount),
       assignedDayByIndex = Int32List(topicCount),
       visitMark = Int32List(topicCount),
       inStackMark = Int32List(topicCount),
       activeFlag = Uint8List(topicCount),
       trailTopic = Int32List(maxShiftSteps + 1),
       trailFromDay = Int32List(maxShiftSteps + 1),
       trailToDay = Int32List(maxShiftSteps + 1),
       afterRCacheByTopic = List<Float64List?>.filled(topicCount, null);

  static const int maxShiftSteps = 256;

  final Int32List topicCost;
  final List<List<int>> directPrereqIndices;
  final List<List<int>> sortedDirectPrereqIndices;
  final List<List<int>> transitiveAncestorIndices;
  final List<_TopicRuntime> allTopics;

  final Int32List tempRem;
  final Int32List tempScheduledDay;
  final Int32List inClosureMark;
  final Int32List closurePosByIndex;
  final Int32List ancestorsCostInClosure;
  final Int32List assignedDayByIndex;
  final Int32List visitMark;
  final Int32List inStackMark;
  final Uint8List activeFlag;
  final List<int> activeList = <int>[];
  final List<int> ancScratch = <int>[];
  final List<int> ancNonCoveringTmp = <int>[];
  final Int32List trailTopic;
  final Int32List trailFromDay;
  final Int32List trailToDay;
  final Set<String> infeasibleShiftMemo = <String>{};
  final List<Float64List?> afterRCacheByTopic;

  int closureGen = 0;
  int visitGen = 0;
  bool lastSingleMoveOrderCouldDiffer = false;
}

final class _ClusterPlacement {
  const _ClusterPlacement({
    required this.anchor,
    required this.orderedTopics,
    required this.assignedDays,
    required this.afterRetentions,
    required this.shiftedIndices,
    required this.shiftedDays,
    required this.shiftedAfterRetentions,
    required this.totalCost,
    required this.weightedGain,
    required this.rawPointsGain,
    required this.roi,
    required this.scarcityAdjustedRoi,
  });

  final _TopicRuntime anchor;
  final List<_TopicRuntime> orderedTopics;
  final Int32List assignedDays;
  final Float64List afterRetentions;
  final Int32List shiftedIndices;
  final Int32List shiftedDays;
  final Float64List shiftedAfterRetentions;
  final int totalCost;
  final double weightedGain;
  final double rawPointsGain;
  final double roi;
  final double scarcityAdjustedRoi;

  bool get hasShifts => shiftedIndices.isNotEmpty;
}

final Int32List _emptyInt32List = Int32List(0);
final Float64List _emptyFloat64List = Float64List(0);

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
/// - **20% Practice Reserve**: at least [practiceReserveRatio] (clamped to
///   `[0.0, 0.50]` so at least half of daily time remains available for study)
///   of every day's budget is preserved for closed-book self-testing.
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
  final practiceReservePerDay =
      (effectiveDaily * clampedReserve - 1e-9).ceil().clamp(0, effectiveDaily);
  final studyBudgetPerDay = effectiveDaily - practiceReservePerDay;
  final startUtc = startDate.toUtc();
  final startCalendarUtc = DateTime.utc(startDate.year, startDate.month, startDate.day);

  DateTime dayDateForIndex(int dayIndex) => startDate.isUtc
      ? DateTime.utc(startDate.year, startDate.month, startDate.day + dayIndex)
      : DateTime(startDate.year, startDate.month, startDate.day + dayIndex);
  DateTime studyInstantUtc(int dayIndex) => startUtc.add(Duration(days: dayIndex));

  // Deduplicate subject IDs and per-subject topic IDs deterministically so
  // duplicate inputs cannot corrupt remainingCapacity or throw null checks.
  final uniqueSubjects = <EduAllocatorSubject>[];
  final seenSubjectIds = <String>{};
  for (final subject in subjects) {
    if (!seenSubjectIds.add(subject.id)) continue;
    final seenTopicIds = <String>{};
    final dedupTopics = <EduAllocatorTopic>[];
    for (final topic in subject.topics) {
      if (seenTopicIds.add(topic.id)) dedupTopics.add(topic);
    }
    uniqueSubjects.add(
      EduAllocatorSubject(
        id: subject.id,
        name: subject.name,
        examDate: subject.examDate,
        topics: dedupTopics,
      ),
    );
  }

  // Build normalized runtime metadata for every topic across all subjects.
  final subjectDaysUntilExam = <String, int>{};
  final topicsBySubject = <String, Map<String, _TopicRuntime>>{};
  final allTopics = <_TopicRuntime>[];
  var maxEligibleDayIndex = -1;

  for (final subject in uniqueSubjects) {
    final examUtc = subject.examDate.toUtc();
    // Normalize examDate into startDate's timezone frame before extracting
    // calendar dates so mixed local/UTC DateTimes never drift by +-1 day.
    final examAligned = startDate.isUtc ? examUtc : subject.examDate.toLocal();
    final examCalendarUtc = DateTime.utc(examAligned.year, examAligned.month, examAligned.day);
    final rawCalDays = examCalendarUtc.difference(startCalendarUtc).inDays;
    final isUpcoming = examUtc.isAfter(startUtc);
    final calDays = isUpcoming ? rawCalDays : math.min(0, rawCalDays);
    var lastEligible = (isUpcoming && calDays > 0) ? calDays - 1 : -1;
    while (lastEligible >= 0 &&
        (!studyInstantUtc(lastEligible).isBefore(examUtc) ||
            !dayDateForIndex(lastEligible).isBefore(examUtc))) {
      lastEligible--;
    }
    subjectDaysUntilExam[subject.id] = calDays;
    if (lastEligible > maxEligibleDayIndex) {
      maxEligibleDayIndex = lastEligible;
    }

    final map = <String, _TopicRuntime>{};
    for (final topic in subject.topics) {
      final beforeR = _computeBeforeRetention(
        topic: topic,
        examUtc: examUtc,
        scheduler: scheduler,
      );
      // Probe best possible single-review R_after only when an eligible pre-exam
      // day exists; expired/today exams never synthesize a post-deadline review.
      final bestAfterR = lastEligible >= 0
          ? _computeAfterRetention(
              topic: topic,
              subject: subject,
              studyUtc: studyInstantUtc(lastEligible),
              examUtc: examUtc,
              scheduler: scheduler,
            )
          : beforeR;
      final bestDeltaR = math.max(0.0, bestAfterR - beforeR);
      final alreadyRetained = topic.verifiedClosedBook &&
          !topic.repeatSlipEscalated &&
          beforeR >= eduAlreadyRetainedThreshold &&
          bestDeltaR < eduAlreadyRetainedMinDeltaR;

      final rt = _TopicRuntime(
        denseIndex: allTopics.length,
        subject: subject,
        topic: topic,
        examDateUtc: examUtc,
        daysUntilExam: calDays,
        lastEligibleDayIndex: lastEligible,
        beforeRetention: beforeR,
        bestDeltaR: bestDeltaR,
        alreadyRetained: alreadyRetained,
      );
      map[topic.id] = rt;
      allTopics.add(rt);
    }
    topicsBySubject[subject.id] = map;
  }

  final topicCount = allTopics.length;
  final horizonDays = maxEligibleDayIndex >= 0 ? maxEligibleDayIndex + 1 : 0;
  final remainingCapacity = Int32List(horizonDays)..fillRange(0, horizonDays, studyBudgetPerDay);
  final scheduledDayByIndex = Int32List(topicCount)..fillRange(0, topicCount, -1);
  final scheduledAfterRByIndex = Float64List(topicCount)..fillRange(0, topicCount, -1.0);
  final scheduledBlocksByDay = <int, List<EduAllocatedBlock>>{
    for (var d = 0; d < horizonDays; d++) d: <EduAllocatedBlock>[],
  };

  // Precompute static per-topic costs and dependency adjacency lists once so
  // backtracking never re-traverses static prerequisite DAGs or hashes strings.
  final topicCost = Int32List(topicCount);
  final directPrereqIndices = List<List<int>>.filled(topicCount, const <int>[]);
  final sortedDirectPrereqIndices = List<List<int>>.filled(topicCount, const <int>[]);
  for (var idx = 0; idx < topicCount; idx++) {
    final rt = allTopics[idx];
    topicCost[idx] = rt.topic.effectiveCostMinutes;
    if (rt.topic.prerequisites.isEmpty) continue;
    final subjectMap = topicsBySubject[rt.subject.id]!;
    final seen = <int>{};
    final direct = <int>[];
    for (final pid in rt.topic.prerequisites) {
      final prt = subjectMap[pid];
      if (prt == null || prt.alreadyRetained) continue;
      if (seen.add(prt.denseIndex)) {
        direct.add(prt.denseIndex);
      }
    }
    if (direct.isNotEmpty) {
      directPrereqIndices[idx] = direct;
      final sorted = List<int>.of(direct)
        ..sort((a, b) => allTopics[a].topic.id.compareTo(allTopics[b].topic.id));
      sortedDirectPrereqIndices[idx] = sorted;
    }
  }

  // Precompute all transitive non-retained ancestors per topic, pre-sorted by
  // (points asc, id asc) so scheduledAncestorsOnDay needs only a linear scan.
  final transitiveAncestorIndices = List<List<int>>.filled(topicCount, const <int>[]);
  final ancSeenMark = Int32List(topicCount);
  var ancSeenGen = 0;
  final ancStack = <int>[];
  for (var idx = 0; idx < topicCount; idx++) {
    final direct = directPrereqIndices[idx];
    if (direct.isEmpty) continue;
    ancSeenGen++;
    ancSeenMark[idx] = ancSeenGen;
    ancStack.addAll(direct);
    final ancestors = <int>[];
    while (ancStack.isNotEmpty) {
      final pIdx = ancStack.removeLast();
      if (ancSeenMark[pIdx] == ancSeenGen) continue;
      ancSeenMark[pIdx] = ancSeenGen;
      ancestors.add(pIdx);
      final pDirect = directPrereqIndices[pIdx];
      if (pDirect.isNotEmpty) {
        ancStack.addAll(pDirect);
      }
    }
    if (ancestors.isNotEmpty) {
      ancestors.sort((a, b) {
        final byPts = allTopics[a].topic.effectivePoints.compareTo(allTopics[b].topic.effectivePoints);
        if (byPts != 0) return byPts;
        return allTopics[a].topic.id.compareTo(allTopics[b].topic.id);
      });
      transitiveAncestorIndices[idx] = ancestors;
    }
  }

  final workspace = _AllocatorWorkspace(
    topicCount: topicCount,
    horizonDays: horizonDays,
    topicCost: topicCost,
    directPrereqIndices: directPrereqIndices,
    sortedDirectPrereqIndices: sortedDirectPrereqIndices,
    transitiveAncestorIndices: transitiveAncestorIndices,
    allTopics: allTopics,
  );

  double cachedAfterRetention(int topicIdx, int dayIndex) {
    var row = workspace.afterRCacheByTopic[topicIdx];
    if (row == null) {
      row = Float64List(horizonDays)..fillRange(0, horizonDays, -1.0);
      workspace.afterRCacheByTopic[topicIdx] = row;
    }
    final cached = row[dayIndex];
    if (cached >= 0.0) return cached;
    final rt = allTopics[topicIdx];
    final computed = _computeAfterRetention(
      topic: rt.topic,
      subject: rt.subject,
      studyUtc: studyInstantUtc(dayIndex),
      examUtc: rt.examDateUtc,
      scheduler: scheduler,
    );
    row[dayIndex] = computed;
    return computed;
  }

  // Iteratively pick the feasible unscheduled dependency-closed cluster with
  // the highest marginal expected exam-day score retention gain per minute.
  final unschedulableByIndex = Uint8List(topicCount);
  while (horizonDays > 0 && studyBudgetPerDay > 0) {
    // Measure current pre-exam capacity scarcity per subject (urgent remaining
    // demand / remaining capacity before that subject's exam). Used purely as a
    // subtle deadline-protection tie/scarcity weight for high-ROI topics; NEVER
    // creates a floor for zero-ΔR topics because ROI multiplies by ΔR!
    final scarcityBySubject = _computeSubjectScarcity(
      subjects: uniqueSubjects,
      topicsBySubject: topicsBySubject,
      subjectDaysUntilExam: subjectDaysUntilExam,
      remainingCapacity: remainingCapacity,
      scheduledDayByIndex: scheduledDayByIndex,
    );

    _ClusterPlacement? best;
    for (var anchorIdx = 0; anchorIdx < topicCount; anchorIdx++) {
      final anchor = allTopics[anchorIdx];
      if (anchor.alreadyRetained) continue;
      if (anchor.lastEligibleDayIndex < 0) continue;
      if (anchor.topic.effectivePoints <= 0) continue;
      if (scheduledDayByIndex[anchorIdx] >= 0) continue;
      if (unschedulableByIndex[anchorIdx] != 0) continue;

      final closure = _buildUnscheduledClosure(
        anchor: anchor,
        workspace: workspace,
        scheduledDayByIndex: scheduledDayByIndex,
      );
      if (closure.isEmpty) continue;

      _ClusterPlacement? tryPlacement({required bool preferSingleMove}) => _tryPlaceClusterLatestFeasible(
        anchor: anchor,
        closure: closure,
        workspace: workspace,
        remainingCapacity: remainingCapacity,
        scheduledDayByIndex: scheduledDayByIndex,
        scheduledAfterRByIndex: scheduledAfterRByIndex,
        cachedAfterRetention: cachedAfterRetention,
        scarcityFactor: scarcityBySubject[anchor.subject.id] ?? 1.0,
        preferSingleMove: preferSingleMove,
      );

      var placement = tryPlacement(preferSingleMove: true);
      if (workspace.lastSingleMoveOrderCouldDiffer &&
          (placement == null || placement.hasShifts)) {
        // Also try low-cost combination shifts whenever single-move ordering
        // actually differed and single-move failed or shifted existing prereqs,
        // keeping whichever positive-gain plan ranks higher.
        final alt = tryPlacement(preferSingleMove: false);
        if (alt != null && alt.weightedGain > 0) {
          if (placement == null || placement.weightedGain <= 0 || _isBetterPlacement(alt, placement)) {
            placement = alt;
          }
        }
      }
      if (placement == null || placement.weightedGain <= 0) {
        unschedulableByIndex[anchorIdx] = 1;
        continue;
      }
      if (best == null || _isBetterPlacement(placement, best)) {
        best = placement;
      }
    }

    if (best == null) break;

    if (best.hasShifts) {
      unschedulableByIndex.fillRange(0, topicCount, 0);
    } else {
      // Scheduling any topic in a subject can shrink other topics' unscheduled
      // prerequisite closures in that subject, making them newly schedulable.
      final subjectId = best.anchor.subject.id;
      for (final rt in topicsBySubject[subjectId]!.values) {
        unschedulableByIndex[rt.denseIndex] = 0;
      }
    }

    // Atomically relocate any blocking already-scheduled prerequisites that
    // were left-shifted to make room while preserving prerequisite ordering.
    for (var s = 0; s < best.shiftedIndices.length; s++) {
      final sIdx = best.shiftedIndices[s];
      final newDay = best.shiftedDays[s];
      final oldDay = scheduledDayByIndex[sIdx];
      if (oldDay == newDay) continue;

      final rt = allTopics[sIdx];
      final cost = topicCost[sIdx];
      final newAfterR = best.shiftedAfterRetentions[s];

      final oldList = scheduledBlocksByDay[oldDay]!;
      final idx = oldList.indexWhere((b) => b.subjectId == rt.subject.id && b.topicId == rt.topic.id);
      final prevBlock = oldList.removeAt(idx);

      remainingCapacity[oldDay] += cost;
      remainingCapacity[newDay] -= cost;
      scheduledDayByIndex[sIdx] = newDay;
      scheduledAfterRByIndex[sIdx] = newAfterR;

      scheduledBlocksByDay[newDay]!.add(
        _makeAllocatedBlock(
          rt: rt,
          dayIndex: newDay,
          dayDate: dayDateForIndex(newDay),
          afterRetention: newAfterR,
          isPrerequisiteSupport: prevBlock.isPrerequisiteSupport,
        ),
      );
    }

    // Commit newly placed cluster blocks atomically.
    for (var i = 0; i < best.orderedTopics.length; i++) {
      final rt = best.orderedTopics[i];
      final assignedDay = best.assignedDays[i];
      final afterR = best.afterRetentions[i];
      final cost = topicCost[rt.denseIndex];

      remainingCapacity[assignedDay] -= cost;
      scheduledDayByIndex[rt.denseIndex] = assignedDay;
      scheduledAfterRByIndex[rt.denseIndex] = afterR;

      scheduledBlocksByDay[assignedDay]!.add(
        _makeAllocatedBlock(
          rt: rt,
          dayIndex: assignedDay,
          dayDate: dayDateForIndex(assignedDay),
          afterRetention: afterR,
          isPrerequisiteSupport: rt.denseIndex != best.anchor.denseIndex,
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
        date: dayDateForIndex(d),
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

  final sortedSubjects = [...uniqueSubjects]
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

      if (scheduledDayByIndex[rt.denseIndex] >= 0) {
        final afterR = scheduledAfterRByIndex[rt.denseIndex];
        afterPts += pts * afterR;
        allocMins += topic.effectiveCostMinutes;
        scheduledIds.add(topic.id);
      } else if (rt.alreadyRetained) {
        afterPts += pts * rt.beforeRetention;
        retainedIds.add(topic.id);
      } else if (pts <= 0 || (rt.lastEligibleDayIndex >= 0 && rt.bestDeltaR <= 1e-9)) {
        // Zero-point or already-saturated topics cannot benefit from extra budget
        // and must not trigger spurious overload warnings.
        afterPts += pts * rt.beforeRetention;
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

EduAllocatedBlock _makeAllocatedBlock({
  required _TopicRuntime rt,
  required int dayIndex,
  required DateTime dayDate,
  required double afterRetention,
  required bool isPrerequisiteSupport,
}) {
  final cost = rt.topic.effectiveCostMinutes;
  final deltaR = math.max(0.0, afterRetention - rt.beforeRetention);
  final rawGain = rt.topic.effectivePoints * deltaR;
  final weightedRoi = (rawGain * rt.priorityWeight) / cost;
  return EduAllocatedBlock(
    subjectId: rt.subject.id,
    subjectName: rt.subject.name,
    topicId: rt.topic.id,
    topicTitle: rt.topic.title,
    dayIndex: dayIndex,
    dayDate: dayDate,
    examDate: rt.examDateUtc,
    costMinutes: cost,
    points: rt.topic.effectivePoints,
    beforeRetention: rt.beforeRetention,
    afterRetention: afterRetention,
    marginalPointsGain: rawGain,
    roiPointsPerMinute: weightedRoi,
    repeatSlipEscalated: rt.topic.repeatSlipEscalated,
    verifiedClosedBook: rt.topic.verifiedClosedBook,
    isPrerequisiteSupport: isPrerequisiteSupport,
  );
}

double _computeBeforeRetention({
  required EduAllocatorTopic topic,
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
  // Never fabricate a 100% retention boost for an expired or reached deadline.
  if (!examUtc.isAfter(studyUtc)) {
    return _computeBeforeRetention(topic: topic, examUtc: examUtc, scheduler: scheduler);
  }
  final prev = topic.lastReviewedAt?.toUtc();
  // Avoid simulating a review in the past relative to a same-day lastReviewedAt.
  var effectiveStudyUtc = studyUtc;
  if (prev != null && effectiveStudyUtc.isBefore(prev)) {
    if (!prev.isBefore(examUtc)) {
      return _computeBeforeRetention(topic: topic, examUtc: examUtc, scheduler: scheduler);
    }
    effectiveStudyUtc = prev;
  }
  final card = topic.toCardState(subjectId: subject.id, subjectName: subject.name);
  final reviewResult = scheduler.review(card, EduFsrsRating.good, now: effectiveStudyUtc);
  final postStability = reviewResult.card.stabilityDays;
  final microsToExam = examUtc.difference(effectiveStudyUtc).inMicroseconds;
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
  required Int32List remainingCapacity,
  required Int32List scheduledDayByIndex,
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
      if (rt.alreadyRetained || scheduledDayByIndex[rt.denseIndex] >= 0) continue;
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
  required _AllocatorWorkspace workspace,
  required Int32List scheduledDayByIndex,
}) {
  final ordered = <_TopicRuntime>[];
  final gen = ++workspace.visitGen;
  final visitMark = workspace.visitMark;
  final inStackMark = workspace.inStackMark;
  final sortedPrereqs = workspace.sortedDirectPrereqIndices;
  final allTopics = workspace.allTopics;

  void visit(int idx) {
    if (visitMark[idx] == gen || inStackMark[idx] == gen) return;
    inStackMark[idx] = gen;

    final prereqs = sortedPrereqs[idx];
    for (var i = 0; i < prereqs.length; i++) {
      final pIdx = prereqs[i];
      if (scheduledDayByIndex[pIdx] >= 0) continue;
      visit(pIdx);
    }

    inStackMark[idx] = 0;
    if (visitMark[idx] != gen) {
      visitMark[idx] = gen;
      ordered.add(allTopics[idx]);
    }
  }

  visit(anchor.denseIndex);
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
  required _AllocatorWorkspace workspace,
  required Int32List remainingCapacity,
  required Int32List scheduledDayByIndex,
  required Float64List scheduledAfterRByIndex,
  required double Function(int topicIdx, int dayIndex) cachedAfterRetention,
  required double scarcityFactor,
  required bool preferSingleMove,
}) {
  workspace.lastSingleMoveOrderCouldDiffer = false;

  final closureGen = ++workspace.closureGen;
  final inClosureMark = workspace.inClosureMark;
  final closurePosByIndex = workspace.closurePosByIndex;
  final ancestorsCostInClosure = workspace.ancestorsCostInClosure;
  final assignedDayByIndex = workspace.assignedDayByIndex;
  final topicCost = workspace.topicCost;
  final directPrereqIndices = workspace.directPrereqIndices;
  final transitiveAncestorIndices = workspace.transitiveAncestorIndices;
  final allTopics = workspace.allTopics;

  for (var i = 0; i < closure.length; i++) {
    final idx = closure[i].denseIndex;
    inClosureMark[idx] = closureGen;
    closurePosByIndex[idx] = i;
    assignedDayByIndex[idx] = -1;
  }

  // Exact minimum free capacity needed in days 0..d when placing [rt] on day d:
  // sum of costs of [rt] plus all of its transitive ancestors inside [closure]
  // (all of which must be placed on days <= d). For the anchor (closure.last),
  // this equals the entire closure's total cost.
  final visitMark = workspace.visitMark;
  final stack = <int>[];
  for (var i = 0; i < closure.length; i++) {
    final rootIdx = closure[i].denseIndex;
    final vGen = ++workspace.visitGen;
    visitMark[rootIdx] = vGen;
    stack.add(rootIdx);
    var sum = 0;
    while (stack.isNotEmpty) {
      final tidx = stack.removeLast();
      sum += topicCost[tidx];
      final prereqs = directPrereqIndices[tidx];
      for (var p = 0; p < prereqs.length; p++) {
        final pIdx = prereqs[p];
        if (inClosureMark[pIdx] == closureGen && visitMark[pIdx] != vGen) {
          visitMark[pIdx] = vGen;
          stack.add(pIdx);
        }
      }
    }
    ancestorsCostInClosure[rootIdx] = sum;
  }

  // Exact O(d) feasibility pre-check BEFORE copying mutable workspace arrays:
  // left-shifting only redistributes blocks inside 0..anchorMaxDay, so total
  // free capacity in 0..anchorMaxDay cannot increase and must cover the closure.
  final anchorMaxDay = math.min(anchor.lastEligibleDayIndex, remainingCapacity.length - 1);
  if (anchorMaxDay < 0) return null;
  var initialFreeUpToAnchor = 0;
  for (var day = 0; day <= anchorMaxDay; day++) {
    initialFreeUpToAnchor += remainingCapacity[day];
  }
  final totalClosureCost = ancestorsCostInClosure[anchor.denseIndex];
  if (initialFreeUpToAnchor < totalClosureCost) return null;

  final tempRem = workspace.tempRem..setAll(0, remainingCapacity);
  final tempScheduledDay = workspace.tempScheduledDay..setAll(0, scheduledDayByIndex);
  final activeFlag = workspace.activeFlag;
  final activeList = workspace.activeList..clear();
  final ancScratch = workspace.ancScratch..clear();
  final ancNonCoveringTmp = workspace.ancNonCoveringTmp;
  final trailTopic = workspace.trailTopic;
  final trailFromDay = workspace.trailFromDay;
  final trailToDay = workspace.trailToDay;
  final infeasibleShiftMemo = workspace.infeasibleShiftMemo..clear();
  var trailLen = 0;

  // Precompute direct dependents inside this closure so when placing backwards
  // (from anchor toward earliest prereqs), each prereq is bounded <= min day of
  // its dependents in the closure.
  final dependentsInClosure = List<List<int>?>.filled(closure.length, null);
  for (var i = 0; i < closure.length; i++) {
    final rtIdx = closure[i].denseIndex;
    final prereqs = directPrereqIndices[rtIdx];
    for (var p = 0; p < prereqs.length; p++) {
      final pIdx = prereqs[p];
      if (pIdx != rtIdx && inClosureMark[pIdx] == closureGen) {
        final pPos = closurePosByIndex[pIdx];
        (dependentsInClosure[pPos] ??= <int>[]).add(rtIdx);
      }
    }
  }

  // Appends pre-sorted already-scheduled transitive ancestors of [nodeIdx]
  // currently placed on [day] onto [ancScratch] and returns the new length.
  // Pre-sorting transitiveAncestorIndices by (points asc, id asc) avoids both
  // repeated graph traversals and repeated sorts/allocations during backtracking.
  int collectScheduledAncestorsOnDay(int nodeIdx, int day, int shortfall, {required bool excludeActive}) {
    final allAncs = transitiveAncestorIndices[nodeIdx];
    final startLen = ancScratch.length;
    if (allAncs.isEmpty) return startLen;
    if (!preferSingleMove) {
      for (var i = 0; i < allAncs.length; i++) {
        final ancIdx = allAncs[i];
        if (tempScheduledDay[ancIdx] != day) continue;
        if (excludeActive && activeFlag[ancIdx] != 0) continue;
        ancScratch.add(ancIdx);
      }
      return ancScratch.length;
    }
    var coveringCount = 0;
    ancNonCoveringTmp.clear();
    for (var i = 0; i < allAncs.length; i++) {
      final ancIdx = allAncs[i];
      if (tempScheduledDay[ancIdx] != day) continue;
      if (excludeActive && activeFlag[ancIdx] != 0) continue;
      if (topicCost[ancIdx] >= shortfall) {
        ancScratch.add(ancIdx);
        coveringCount++;
      } else {
        ancNonCoveringTmp.add(ancIdx);
      }
    }
    if (coveringCount > 0 && ancNonCoveringTmp.isNotEmpty) {
      workspace.lastSingleMoveOrderCouldDiffer = true;
    }
    if (ancNonCoveringTmp.isNotEmpty) {
      ancScratch.addAll(ancNonCoveringTmp);
    }
    return ancScratch.length;
  }

  int prefixFreeCapacity(int upToDay) {
    var total = 0;
    for (var day = 0; day <= upToDay; day++) {
      total += tempRem[day];
    }
    return total;
  }

  // Memoize proven-infeasible (topicIdx, maxDay, active) shift queries against
  // a strictly monotonic epoch ID (rolled-back epochs are never reused for new
  // mutations) plus a hard recursion budget to guarantee bounded execution even
  // on fragmented overloaded DAGs.
  var stateEpoch = 0;
  var nextEpoch = 1;
  var remainingShiftSteps = _AllocatorWorkspace.maxShiftSteps;

  void rollbackTo(int mark, int savedEpoch) {
    while (trailLen > mark) {
      trailLen--;
      final tIdx = trailTopic[trailLen];
      final fromDay = trailFromDay[trailLen];
      final toDay = trailToDay[trailLen];
      final c = topicCost[tIdx];
      tempRem[toDay] += c;
      tempRem[fromDay] -= c;
      tempScheduledDay[tIdx] = fromDay;
    }
    stateEpoch = savedEpoch;
  }

  String buildMemoKey(int epoch, int topicIdx, int maxDay) {
    if (activeList.isEmpty) return '$epoch|$topicIdx|$maxDay|';
    final sorted = List<int>.of(activeList)..sort();
    return '$epoch|$topicIdx|$maxDay|${sorted.join(',')}';
  }

  // Recursively left-shifts an already-scheduled topic to some day <= [maxDay]
  // without breaking any already-scheduled dependents (moving earlier strictly
  // preserves `day(prereq) <= day(dependent)` for existing dependents) while
  // transitively left-shifting any of its own scheduled prerequisites as needed.
  bool shiftScheduledToAtMost(int topicIdx, int maxDay) {
    final curDay = tempScheduledDay[topicIdx];
    if (curDay < 0) return true;
    if (curDay <= maxDay) return true;
    if (maxDay < 0 || remainingShiftSteps <= 0) return false;
    if (activeFlag[topicIdx] != 0) return false;

    final cost = topicCost[topicIdx];
    // Left-shifting only redistributes blocks inside 0..maxDay, so total free
    // capacity in 0..maxDay must be at least cost.
    if (prefixFreeCapacity(maxDay) < cost) return false;

    final entryEpoch = stateEpoch;
    String? memoKey;
    if (infeasibleShiftMemo.isNotEmpty) {
      memoKey = buildMemoKey(entryEpoch, topicIdx, maxDay);
      if (infeasibleShiftMemo.contains(memoKey)) return false;
    }

    activeFlag[topicIdx] = 1;
    activeList.add(topicIdx);
    remainingShiftSteps--;

    for (var targetDay = maxDay; targetDay >= 0; targetDay--) {
      if (prefixFreeCapacity(targetDay) < cost) break;
      if (remainingShiftSteps <= 0) break;

      final ancStart = ancScratch.length;
      var ancEnd = ancStart;
      var maxRecoverable = tempRem[targetDay];
      if (tempRem[targetDay] < cost) {
        ancEnd = collectScheduledAncestorsOnDay(
          topicIdx,
          targetDay,
          cost - tempRem[targetDay],
          excludeActive: true,
        );
        for (var i = ancStart; i < ancEnd; i++) {
          maxRecoverable += topicCost[ancScratch[i]];
        }
        if (maxRecoverable < cost) {
          ancScratch.length = ancStart;
          continue;
        }
      }

      final trailMark = trailLen;
      final snapEpoch = stateEpoch;

      // If targetDay lacks room, try left-shifting this node's own scheduled
      // ancestors currently occupying targetDay.
      if (ancEnd > ancStart) {
        for (var i = ancStart; i < ancEnd; i++) {
          if (tempRem[targetDay] >= cost || maxRecoverable < cost || remainingShiftSteps <= 0) break;
          final ancIdx = ancScratch[i];
          if (activeFlag[ancIdx] != 0) continue;
          if (!shiftScheduledToAtMost(ancIdx, targetDay - 1)) {
            maxRecoverable -= topicCost[ancIdx];
          }
        }
        ancScratch.length = ancStart;
      }

      if (tempRem[targetDay] < cost) {
        rollbackTo(trailMark, snapEpoch);
        continue;
      }

      // Move topicIdx from curDay -> targetDay.
      tempRem[curDay] += cost;
      tempRem[targetDay] -= cost;
      tempScheduledDay[topicIdx] = targetDay;
      trailTopic[trailLen] = topicIdx;
      trailFromDay[trailLen] = curDay;
      trailToDay[trailLen] = targetDay;
      trailLen++;
      stateEpoch = nextEpoch++;

      // Ensure all direct scheduled prerequisites of topicIdx now sit at <= targetDay.
      var prereqsOk = true;
      final directPrereqs = directPrereqIndices[topicIdx];
      for (var p = 0; p < directPrereqs.length; p++) {
        final pIdx = directPrereqs[p];
        final pDay = tempScheduledDay[pIdx];
        if (pDay >= 0 && pDay > targetDay) {
          if (!shiftScheduledToAtMost(pIdx, targetDay)) {
            prereqsOk = false;
            break;
          }
        }
      }

      if (prereqsOk) {
        activeList.removeLast();
        activeFlag[topicIdx] = 0;
        return true;
      }

      rollbackTo(trailMark, snapEpoch);
    }

    activeList.removeLast();
    activeFlag[topicIdx] = 0;
    if (remainingShiftSteps > 0) {
      infeasibleShiftMemo.add(memoKey ?? buildMemoKey(entryEpoch, topicIdx, maxDay));
    }
    return false;
  }

  for (var i = closure.length - 1; i >= 0; i--) {
    final rt = closure[i];
    final rtIdx = rt.denseIndex;
    final cost = topicCost[rtIdx];
    final requiredPrefixCost = ancestorsCostInClosure[rtIdx];
    var latestAllowed = math.min(rt.lastEligibleDayIndex, tempRem.length - 1);
    final deps = dependentsInClosure[i];
    if (deps != null) {
      for (var j = 0; j < deps.length; j++) {
        final depDay = assignedDayByIndex[deps[j]];
        if (depDay >= 0 && depDay < latestAllowed) {
          latestAllowed = depDay;
        }
      }
    }
    if (latestAllowed < 0 || prefixFreeCapacity(latestAllowed) < requiredPrefixCost) {
      return null;
    }

    var chosenDay = -1;
    for (var d = latestAllowed; d >= 0; d--) {
      if (prefixFreeCapacity(d) < requiredPrefixCost) break;

      final ancStart = ancScratch.length;
      var ancEnd = ancStart;
      var maxRecoverable = tempRem[d];
      if (tempRem[d] < cost) {
        ancEnd = collectScheduledAncestorsOnDay(
          rtIdx,
          d,
          cost - tempRem[d],
          excludeActive: false,
        );
        for (var j = ancStart; j < ancEnd; j++) {
          maxRecoverable += topicCost[ancScratch[j]];
        }
        if (maxRecoverable < cost) {
          ancScratch.length = ancStart;
          continue;
        }
      }

      final trailMark = trailLen;
      final snapEpoch = stateEpoch;

      // If day d is full, try left-shifting blocking scheduled ancestors off day d.
      if (ancEnd > ancStart) {
        for (var j = ancStart; j < ancEnd; j++) {
          if (tempRem[d] >= cost || maxRecoverable < cost || remainingShiftSteps <= 0) break;
          final ancIdx = ancScratch[j];
          if (!shiftScheduledToAtMost(ancIdx, d - 1)) {
            maxRecoverable -= topicCost[ancIdx];
          }
        }
        ancScratch.length = ancStart;
      }

      if (tempRem[d] < cost) {
        rollbackTo(trailMark, snapEpoch);
        continue;
      }

      // Reserve day d for rt, then shift any remaining scheduled prereqs sitting > d.
      tempRem[d] -= cost;
      stateEpoch = nextEpoch++;
      var prereqsOk = true;
      final directPrereqs = directPrereqIndices[rtIdx];
      for (var p = 0; p < directPrereqs.length; p++) {
        final pIdx = directPrereqs[p];
        final pDay = tempScheduledDay[pIdx];
        if (pDay >= 0 && pDay > d) {
          if (!shiftScheduledToAtMost(pIdx, d)) {
            prereqsOk = false;
            break;
          }
        }
      }

      if (prereqsOk) {
        chosenDay = d;
        break;
      }

      tempRem[d] += cost;
      rollbackTo(trailMark, snapEpoch);
    }

    if (chosenDay < 0) return null;
    assignedDayByIndex[rtIdx] = chosenDay;
  }

  final assignedDays = Int32List(closure.length);
  final afterRetentions = Float64List(closure.length);
  var totalCost = 0;
  var rawPointsGain = 0.0;
  var weightedGain = 0.0;

  for (var i = 0; i < closure.length; i++) {
    final rt = closure[i];
    final rtIdx = rt.denseIndex;
    final d = assignedDayByIndex[rtIdx];
    final afterR = cachedAfterRetention(rtIdx, d);
    final deltaR = math.max(0.0, afterR - rt.beforeRetention);
    final ptsGain = rt.topic.effectivePoints * deltaR;

    assignedDays[i] = d;
    afterRetentions[i] = afterR;
    totalCost += topicCost[rtIdx];
    rawPointsGain += ptsGain;
    weightedGain += ptsGain * rt.priorityWeight;
  }

  // Honestly account for the FSRS-5 retention delta of any left-shifted prereqs.
  var shiftedIndices = _emptyInt32List;
  var shiftedDays = _emptyInt32List;
  var shiftedAfterRetentions = _emptyFloat64List;
  if (trailLen > 0) {
    final seenShiftedGen = ++workspace.visitGen;
    var shiftedCount = 0;
    for (var k = 0; k < trailLen; k++) {
      final sIdx = trailTopic[k];
      if (visitMark[sIdx] == seenShiftedGen) continue;
      visitMark[sIdx] = seenShiftedGen;
      if (tempScheduledDay[sIdx] != scheduledDayByIndex[sIdx]) {
        shiftedCount++;
      }
    }
    if (shiftedCount > 0) {
      shiftedIndices = Int32List(shiftedCount);
      shiftedDays = Int32List(shiftedCount);
      shiftedAfterRetentions = Float64List(shiftedCount);
      final emitGen = ++workspace.visitGen;
      var out = 0;
      for (var k = 0; k < trailLen; k++) {
        final sIdx = trailTopic[k];
        if (visitMark[sIdx] == emitGen) continue;
        visitMark[sIdx] = emitGen;
        final newDay = tempScheduledDay[sIdx];
        if (newDay == scheduledDayByIndex[sIdx]) continue;
        final sRt = allTopics[sIdx];
        final oldAfterR = scheduledAfterRByIndex[sIdx];
        final newAfterR = cachedAfterRetention(sIdx, newDay);
        final shiftPtsDelta = sRt.topic.effectivePoints * (newAfterR - oldAfterR);
        shiftedIndices[out] = sIdx;
        shiftedDays[out] = newDay;
        shiftedAfterRetentions[out] = newAfterR;
        out++;
        rawPointsGain += shiftPtsDelta;
        weightedGain += shiftPtsDelta * sRt.priorityWeight;
      }
    }
  }

  if (totalCost <= 0) return null;
  final roi = weightedGain / totalCost;
  return _ClusterPlacement(
    anchor: anchor,
    orderedTopics: closure,
    assignedDays: assignedDays,
    afterRetentions: afterRetentions,
    shiftedIndices: shiftedIndices,
    shiftedDays: shiftedDays,
    shiftedAfterRetentions: shiftedAfterRetentions,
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
