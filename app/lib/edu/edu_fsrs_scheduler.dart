// Pure Dart FSRS-5 spaced-repetition memory scheduler and forgetting radar engine.
// Implements the 19-parameter FSRS-5 power-law forgetting curve (factor = 19/81,
// decay = -0.5, so R(S, S) = 0.9 exact) and bridges with StudyLedgerItem without
// importing lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;

import '../state/study_ledger_state.dart' show StudyItemStatus, StudyLedger, StudyLedgerItem, studyRetestIntervalDays;

/// Default 19-weight vector (`w[0..18]`) for FSRS-5.
const List<double> eduFsrs5DefaultWeights = <double>[
  0.40255, // w[0]: S0(again)
  1.18385, // w[1]: S0(hard)
  3.173, // w[2]: S0(good)
  15.69105, // w[3]: S0(easy)
  7.1949, // w[4]: D0 base
  0.5345, // w[5]: D0 grade scaling
  1.4604, // w[6]: Difficulty delta scaling
  0.0046, // w[7]: Difficulty mean reversion weight
  1.54575, // w[8]: Recall stability exponent base
  0.1192, // w[9]: Recall stability decay exponent on S
  1.01925, // w[10]: Recall stability retrievability scaling
  1.9395, // w[11]: Lapse stability base
  0.11, // w[12]: Lapse stability difficulty exponent
  0.29605, // w[13]: Lapse stability old-stability exponent
  2.2698, // w[14]: Lapse stability retrievability scaling
  0.2315, // w[15]: Hard penalty on recall stability
  2.9898, // w[16]: Easy bonus on recall stability
  0.51655, // w[17]: Same-day short-term stability slope
  0.6621, // w[18]: Same-day short-term stability offset
];

/// Recall quality rating (`G ∈ {1, 2, 3, 4}`) for FSRS-5 reviews.
enum EduFsrsRating {
  again(1, 'again'),
  hard(2, 'hard'),
  good(3, 'good'),
  easy(4, 'easy');

  const EduFsrsRating(this.grade, this.wireValue);

  /// Numeric FSRS grade (`1` = again, `2` = hard, `3` = good, `4` = easy).
  final int grade;

  /// Stable JSON serialization value.
  final String wireValue;

  static EduFsrsRating? tryParse(Object? raw) => switch (raw) {
    'again' || 1 => again,
    'hard' || 2 => hard,
    'good' || 3 => good,
    'easy' || 4 => easy,
    _ => null,
  };
}

/// Immutable memory-state record for one knowledge item or problem.
final class EduFsrsCardState {
  const EduFsrsCardState({
    required this.key,
    required this.subject,
    required this.title,
    required this.stabilityDays,
    required this.difficulty,
    this.reps = 0,
    this.lapses = 0,
    this.lastReviewedAt,
    this.lastRating,
  });

  /// Creates an unreviewed card with default FSRS-5 baseline parameters.
  factory EduFsrsCardState.initial({
    required String key,
    required String subject,
    required String title,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) => EduFsrsCardState(
    key: key,
    subject: subject,
    title: title,
    stabilityDays: 0.0,
    difficulty: scheduler.initialDifficulty(EduFsrsRating.good),
  );

  /// Bridges a DSH-EDU [StudyLedgerItem] into an [EduFsrsCardState],
  /// honoring the anti-self-deception invariant (`assistedOrGap` / `seenAnswer`
  /// / `needsReview` start with low stability while `independentPass` scales
  /// with `reviewStage` and scheduled `nextReviewAt`).
  factory EduFsrsCardState.fromLedgerEntry(
    StudyLedgerItem item, {
    DateTime? fallbackNow,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) {
    final updatedAt = DateTime.tryParse(item.updatedAt)?.toUtc() ?? fallbackNow?.toUtc();
    final stage = item.reviewStage.clamp(0, studyRetestIntervalDays.length - 1);
    final intervalDays = studyRetestIntervalDays[stage];

    // Linking a board or editing metadata also changes updatedAt. The ledger
    // sets a due date from the last actual review and its fixed stage interval.
    final dueAt = DateTime.tryParse(item.nextReviewAt ?? '')?.toUtc();
    final scheduledReview = dueAt?.subtract(Duration(days: intervalDays)) ?? updatedAt;

    // Legacy records can retain a pass label after hints or a reveal.
    final passed = item.status == StudyItemStatus.independentPass || item.status == StudyItemStatus.selfChecked;
    final assistedPass = passed && (item.assisted || item.seenAnswer);
    switch (assistedPass ? StudyItemStatus.assistedOrGap : item.status) {
      case StudyItemStatus.unattempted:
      case StudyItemStatus.missingSource:
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: 0.0,
          difficulty: scheduler.initialDifficulty(EduFsrsRating.good),
        );

      case StudyItemStatus.independentPass:
        final rating = stage >= 2 ? EduFsrsRating.easy : EduFsrsRating.good;
        final baseDifficulty = scheduler.initialDifficulty(rating);
        final difficulty = (baseDifficulty + (item.mistake != null ? 0.6 : 0.0) - stage * 0.35).clamp(
          EduFsrsScheduler.minDifficulty,
          EduFsrsScheduler.maxDifficulty,
        );
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: intervalDays.toDouble(),
          difficulty: difficulty,
          reps: stage + 1,
          lapses: item.mistake != null ? 1 : 0,
          lastReviewedAt: scheduledReview,
          lastRating: rating,
        );

      case StudyItemStatus.selfChecked:
        final difficulty = (scheduler.initialDifficulty(EduFsrsRating.good) + 0.3 - stage * 0.25).clamp(
          EduFsrsScheduler.minDifficulty,
          EduFsrsScheduler.maxDifficulty,
        );
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: intervalDays.toDouble(),
          difficulty: difficulty,
          reps: stage + 1,
          lapses: item.mistake != null ? 1 : 0,
          lastReviewedAt: scheduledReview,
          lastRating: EduFsrsRating.good,
        );

      case StudyItemStatus.assistedOrGap:
        final severe = item.seenAnswer;
        final rating = severe ? EduFsrsRating.again : EduFsrsRating.hard;
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: assistedPass
              ? math.min(intervalDays.toDouble(), scheduler.initialStability(rating))
              : scheduler.initialStability(rating),
          difficulty: scheduler.initialDifficulty(rating),
          reps: 1,
          lapses: 1,
          lastReviewedAt: assistedPass ? scheduledReview : updatedAt,
          lastRating: rating,
        );

      case StudyItemStatus.needsReview:
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: scheduler.initialStability(EduFsrsRating.again),
          difficulty: (scheduler.initialDifficulty(EduFsrsRating.again) + 0.5).clamp(
            EduFsrsScheduler.minDifficulty,
            EduFsrsScheduler.maxDifficulty,
          ),
          reps: math.max(1, stage + 1),
          lapses: math.max(1, item.mistake != null ? 2 : 1),
          lastReviewedAt: updatedAt,
          lastRating: EduFsrsRating.again,
        );

      case StudyItemStatus.viewed:
        return EduFsrsCardState(
          key: item.key,
          subject: item.subject,
          title: item.title,
          stabilityDays: scheduler.initialStability(EduFsrsRating.again),
          difficulty: scheduler.initialDifficulty(EduFsrsRating.hard),
          reps: 1,
          lapses: item.seenAnswer ? 1 : 0,
          lastReviewedAt: updatedAt,
          lastRating: EduFsrsRating.again,
        );
    }
  }

  /// Adapts every entry in [ledger] in ledger order.
  static List<EduFsrsCardState> fromLedger(
    StudyLedger ledger, {
    DateTime? fallbackNow,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) => List.unmodifiable([
    for (final item in ledger.items)
      EduFsrsCardState.fromLedgerEntry(item, fallbackNow: fallbackNow, scheduler: scheduler),
  ]);

  final String key;
  final String subject;
  final String title;

  /// Memory stability `S` in days (time for retrievability to decay from 1.0 to 0.9).
  final double stabilityDays;

  /// Memory difficulty `D` in `[1.0, 10.0]`.
  final double difficulty;

  /// Total review count (`0` for unreviewed cards).
  final int reps;

  /// Number of lapses (`again` ratings).
  final int lapses;

  /// UTC timestamp of the most recent review, or `null` if never reviewed.
  final DateTime? lastReviewedAt;

  /// Rating recorded on the most recent review.
  final EduFsrsRating? lastRating;

  bool get isReviewed => reps > 0 && lastReviewedAt != null && stabilityDays > 0.0;

  /// Elapsed days since [lastReviewedAt] at [now], clamped at `>= 0.0`.
  double elapsedDaysAt(DateTime now) {
    final prev = lastReviewedAt;
    if (prev == null) return 0.0;
    final micros = now.toUtc().difference(prev.toUtc()).inMicroseconds;
    if (micros <= 0) return 0.0;
    return micros / Duration.microsecondsPerDay;
  }

  /// Estimated probability of recall `R(t, S) ∈ [0.0, 1.0]` at [now].
  double retrievabilityAt(DateTime now, {EduFsrsScheduler scheduler = const EduFsrsScheduler()}) {
    if (!isReviewed) return 0.0;
    return scheduler.retrievability(elapsedDays: elapsedDaysAt(now), stabilityDays: stabilityDays);
  }

  /// Hours remaining from [now] until retrievability drops below [threshold].
  /// Returns `0.0` when already at or below [threshold] or not yet reviewed.
  double hoursUntilRetentionBelow(
    double threshold,
    DateTime now, {
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) {
    if (!isReviewed) return 0.0;
    final clampedThreshold = threshold.clamp(0.05, 0.9999);
    final currentR = retrievabilityAt(now, scheduler: scheduler);
    if (currentR <= clampedThreshold) return 0.0;
    final targetDays = scheduler.nextIntervalDays(stabilityDays, desiredRetention: clampedThreshold);
    final remainingDays = targetDays - elapsedDaysAt(now);
    return remainingDays <= 0.0 ? 0.0 : remainingDays * 24.0;
  }

  /// Scheduled next review timestamp for [desiredRetention], or `null` if unreviewed.
  DateTime? nextDueAt({
    double desiredRetention = EduFsrsScheduler.defaultDesiredRetention,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) {
    final prev = lastReviewedAt;
    if (!isReviewed || prev == null) return null;
    final intervalDays = scheduler.nextIntervalDays(stabilityDays, desiredRetention: desiredRetention);
    return prev.toUtc().add(Duration(microseconds: (intervalDays * Duration.microsecondsPerDay).round()));
  }

  EduFsrsCardState copyWith({
    String? key,
    String? subject,
    String? title,
    double? stabilityDays,
    double? difficulty,
    int? reps,
    int? lapses,
    DateTime? lastReviewedAt,
    bool clearLastReviewedAt = false,
    EduFsrsRating? lastRating,
    bool clearLastRating = false,
  }) => EduFsrsCardState(
    key: key ?? this.key,
    subject: subject ?? this.subject,
    title: title ?? this.title,
    stabilityDays: stabilityDays ?? this.stabilityDays,
    difficulty: difficulty ?? this.difficulty,
    reps: reps ?? this.reps,
    lapses: lapses ?? this.lapses,
    lastReviewedAt: clearLastReviewedAt ? null : (lastReviewedAt ?? this.lastReviewedAt),
    lastRating: clearLastRating ? null : (lastRating ?? this.lastRating),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'subject': subject,
    'title': title,
    'stabilityDays': stabilityDays,
    'difficulty': difficulty,
    'reps': reps,
    'lapses': lapses,
    'lastReviewedAt': lastReviewedAt?.toUtc().toIso8601String(),
    'lastRating': lastRating?.wireValue,
  };

  /// Parses [raw] into an [EduFsrsCardState], returning `null` if malformed.
  static EduFsrsCardState? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawKey = raw['key'];
    final rawSubject = raw['subject'];
    final rawTitle = raw['title'];
    final rawStability = raw['stabilityDays'];
    final rawDifficulty = raw['difficulty'];
    if (rawKey is! String || rawKey.trim().isEmpty) return null;
    if (rawSubject is! String || rawTitle is! String) return null;
    if (rawStability is! num || !rawStability.isFinite || rawStability < 0) return null;
    if (rawDifficulty is! num || !rawDifficulty.isFinite) return null;

    final rawReps = raw['reps'];
    final rawLapses = raw['lapses'];
    if (rawReps != null && (rawReps is! num || !rawReps.isFinite || rawReps < 0)) return null;
    if (rawLapses != null && (rawLapses is! num || !rawLapses.isFinite || rawLapses < 0)) return null;

    final rawReviewedAt = raw['lastReviewedAt'];
    DateTime? parsedReviewedAt;
    if (rawReviewedAt != null) {
      if (rawReviewedAt is! String) return null;
      parsedReviewedAt = DateTime.tryParse(rawReviewedAt)?.toUtc();
      if (parsedReviewedAt == null) return null;
    }

    final rawRating = raw['lastRating'];
    EduFsrsRating? parsedRating;
    if (rawRating != null) {
      parsedRating = EduFsrsRating.tryParse(rawRating);
      if (parsedRating == null) return null;
    }

    return EduFsrsCardState(
      key: rawKey.trim(),
      subject: rawSubject.trim().isEmpty ? '未分科' : rawSubject.trim(),
      title: rawTitle.trim().isEmpty ? rawKey.trim() : rawTitle.trim(),
      stabilityDays: rawStability.toDouble().clamp(0.0, EduFsrsScheduler.maxStabilityDays),
      difficulty: rawDifficulty.toDouble().clamp(EduFsrsScheduler.minDifficulty, EduFsrsScheduler.maxDifficulty),
      reps: rawReps is num ? rawReps.floor() : 0,
      lapses: rawLapses is num ? rawLapses.floor() : 0,
      lastReviewedAt: parsedReviewedAt,
      lastRating: parsedRating,
    );
  }

  factory EduFsrsCardState.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduFsrsCardState JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFsrsCardState &&
          other.key == key &&
          other.subject == subject &&
          other.title == title &&
          other.stabilityDays == stabilityDays &&
          other.difficulty == difficulty &&
          other.reps == reps &&
          other.lapses == lapses &&
          other.lastReviewedAt?.toUtc() == lastReviewedAt?.toUtc() &&
          other.lastRating == lastRating;

  @override
  int get hashCode =>
      Object.hash(key, subject, title, stabilityDays, difficulty, reps, lapses, lastReviewedAt?.toUtc(), lastRating);

  @override
  String toString() =>
      'EduFsrsCardState(key: $key, S: ${stabilityDays.toStringAsFixed(2)}d, D: ${difficulty.toStringAsFixed(2)}, reps: $reps, lapses: $lapses)';
}

/// Result of scheduling a single FSRS-5 review event.
final class EduFsrsReviewResult {
  const EduFsrsReviewResult({
    required this.card,
    required this.previousRetrievability,
    required this.elapsedDays,
    required this.isSameDayReview,
    required this.nextIntervalDays,
    required this.nextDueAt,
  });

  final EduFsrsCardState card;
  final double previousRetrievability;
  final double elapsedDays;
  final bool isSameDayReview;
  final double nextIntervalDays;
  final DateTime nextDueAt;
}

/// Prioritized card entry inside [EduFsrsRadarSnapshot].
final class EduFsrsUrgentItem {
  const EduFsrsUrgentItem({
    required this.card,
    required this.retrievability,
    required this.hoursUntilThreshold,
    required this.urgencyScore,
    this.examDaysRemaining,
  });

  final EduFsrsCardState card;
  final double retrievability;
  final double hoursUntilThreshold;
  final double urgencyScore;
  final double? examDaysRemaining;

  /// Editorial Chinese countdown string for the radar card.
  String countdownLabel({double threshold = EduFsrsScheduler.defaultAlertThreshold}) {
    final pct = (threshold * 100).round();
    if (!card.isReviewed) {
      return '待首次闭卷巩固';
    }
    if (hoursUntilThreshold <= 0.0) {
      return '已跌破 $pct%（当前 ${(retrievability * 100).round()}%）';
    }
    if (hoursUntilThreshold < 1.0) {
      return '预计 <1 小时后跌破 $pct%';
    }
    final hours = hoursUntilThreshold.ceil();
    if (hours < 72) {
      return '预计 $hours 小时后跌破 $pct%';
    }
    final days = (hours / 24).ceil();
    return '预计 $days 天后跌破 $pct%';
  }
}

/// Per-subject memory health summary in [EduFsrsRadarSnapshot].
final class EduFsrsSubjectSummary {
  const EduFsrsSubjectSummary({
    required this.subject,
    required this.cardCount,
    required this.weightedRetention,
    required this.averageStabilityDays,
    required this.atRiskCount,
    required this.belowThresholdCount,
    this.examDaysRemaining,
  });

  final String subject;
  final int cardCount;
  final double weightedRetention;
  final double averageStabilityDays;
  final int atRiskCount;
  final int belowThresholdCount;
  final double? examDaysRemaining;
}

/// One point on the 7-day projected retention decay curve (`dayOffset ∈ 0..7`).
final class EduFsrsForecastPoint {
  const EduFsrsForecastPoint({
    required this.dayOffset,
    required this.timestamp,
    required this.projectedRetention,
    required this.belowThresholdCount,
  });

  final int dayOffset;
  final DateTime timestamp;
  final double projectedRetention;
  final int belowThresholdCount;
}

/// Aggregated knowledge health, 7-day decay curve, and prioritized review queue.
final class EduFsrsRadarSnapshot {
  const EduFsrsRadarSnapshot({
    required this.generatedAt,
    required this.desiredRetention,
    required this.alertThreshold,
    required this.overallRetention,
    required this.totalCards,
    required this.stableCards,
    required this.subjects,
    required this.urgentItems,
    required this.reviewQueue,
    required this.forecast7Days,
  });

  final DateTime generatedAt;
  final double desiredRetention;
  final double alertThreshold;
  final double overallRetention;
  final int totalCards;
  final int stableCards;
  final List<EduFsrsSubjectSummary> subjects;
  final List<EduFsrsUrgentItem> urgentItems;
  final List<EduFsrsUrgentItem> reviewQueue;
  final List<EduFsrsForecastPoint> forecast7Days;

  bool get isEmpty => totalCards == 0;

  /// Urgent cards in priority order ready for a quick closed-book micro-retest.
  List<EduFsrsCardState> get urgentCards => List.unmodifiable([for (final item in urgentItems) item.card]);
}

/// FSRS-5 memory stability scheduler and forgetting-radar aggregator.
final class EduFsrsScheduler {
  const EduFsrsScheduler({this.weights = eduFsrs5DefaultWeights});

  /// Constructs a scheduler with custom 19-element FSRS-5 [weights].
  factory EduFsrsScheduler.withWeights(List<double> weights) {
    if (weights.length != 19 || weights.any((w) => !w.isFinite)) {
      throw ArgumentError.value(weights, 'weights', 'FSRS-5 requires exactly 19 finite weights');
    }
    return EduFsrsScheduler(weights: List<double>.unmodifiable(weights));
  }

  /// Power-law forgetting curve constants calibrated so `R(S, S) = 0.9` exact.
  static const double factor = 19.0 / 81.0;
  static const double decay = -0.5;

  static const double defaultDesiredRetention = 0.90;
  static const double defaultAlertThreshold = 0.85;
  static const double minDifficulty = 1.0;
  static const double maxDifficulty = 10.0;
  static const double minStabilityDays = 0.01;
  static const double maxStabilityDays = 36500.0;

  final List<double> weights;

  /// Power-law forgetting curve `R(t, S) = (1 + (19/81) * (t / S)) ^ (-0.5)`.
  double retrievability({required double elapsedDays, required double stabilityDays}) {
    if (elapsedDays <= 0.0) return 1.0;
    if (stabilityDays <= 0.0) return 0.0;
    final base = 1.0 + factor * (elapsedDays / stabilityDays);
    return math.pow(base, decay).toDouble().clamp(0.0, 1.0);
  }

  /// Inverse forgetting curve: days until retrievability reaches [desiredRetention].
  /// Formula: `S / factor * (R^(1 / decay) - 1)`.
  double nextIntervalDays(
    double stabilityDays, {
    double desiredRetention = defaultDesiredRetention,
    double minDays = 0.0,
    double maxDays = maxStabilityDays,
  }) {
    if (stabilityDays <= 0.0) return minDays;
    final clampedR = desiredRetention.clamp(0.05, 0.9999);
    final rawDays = (stabilityDays / factor) * (math.pow(clampedR, 1.0 / decay).toDouble() - 1.0);
    return rawDays.clamp(minDays, maxDays);
  }

  /// Initial stability `S0(G)` for a card's first review.
  double initialStability(EduFsrsRating rating) => weights[rating.grade - 1].clamp(minStabilityDays, maxStabilityDays);

  /// Initial difficulty `D0(G) = w[4] - exp(w[5] * (G - 1)) + 1`, clamped `[1, 10]`.
  double initialDifficulty(EduFsrsRating rating) {
    final raw = weights[4] - math.exp(weights[5] * (rating.grade - 1)) + 1.0;
    return raw.clamp(minDifficulty, maxDifficulty);
  }

  /// Post-review difficulty update with mean reversion toward `D0(easy)`:
  /// `D' = w[7] * D0(easy) + (1 - w[7]) * (D - w[6] * (G - 3))`, clamped `[1, 10]`.
  double nextDifficulty(double currentDifficulty, EduFsrsRating rating) {
    final d0Easy = initialDifficulty(EduFsrsRating.easy);
    final updated = weights[7] * d0Easy + (1.0 - weights[7]) * (currentDifficulty - weights[6] * (rating.grade - 3));
    return updated.clamp(minDifficulty, maxDifficulty);
  }

  /// Same-day short-term stability update: `S' = S * exp(w[17] * (G - 3 + w[18]))`.
  double nextSameDayStability(double stabilityDays, EduFsrsRating rating) {
    final baseS = stabilityDays.clamp(minStabilityDays, maxStabilityDays);
    final nextS = baseS * math.exp(weights[17] * (rating.grade - 3 + weights[18]));
    return nextS.clamp(minStabilityDays, maxStabilityDays);
  }

  /// Long-term recall stability update `S'_r(D, S, R, G)` for `hard`, `good`, `easy`.
  double nextRecallStability({
    required double difficulty,
    required double stabilityDays,
    required double retrievability,
    required EduFsrsRating rating,
  }) {
    final hardPenalty = rating == EduFsrsRating.hard ? weights[15] : 1.0;
    final easyBonus = rating == EduFsrsRating.easy ? weights[16] : 1.0;
    final baseS = stabilityDays.clamp(minStabilityDays, maxStabilityDays);
    final growth =
        math.exp(weights[8]) *
        (11.0 - difficulty) *
        math.pow(baseS, -weights[9]).toDouble() *
        (math.exp(weights[10] * (1.0 - retrievability)) - 1.0) *
        hardPenalty *
        easyBonus;
    return (baseS * (growth + 1.0)).clamp(minStabilityDays, maxStabilityDays);
  }

  /// Post-lapse relearning stability update `S'_f(D, S, R)`, capped at `<= S`.
  double nextLapseStability({
    required double difficulty,
    required double stabilityDays,
    required double retrievability,
  }) {
    final baseS = stabilityDays.clamp(minStabilityDays, maxStabilityDays);
    final raw =
        weights[11] *
        math.pow(difficulty, -weights[12]).toDouble() *
        (math.pow(baseS + 1.0, weights[13]).toDouble() - 1.0) *
        math.exp(weights[14] * (1.0 - retrievability));
    return math.min(raw, baseS).clamp(minStabilityDays, maxStabilityDays);
  }

  /// Applies a single FSRS-5 review at [now] and returns the updated state and schedule.
  EduFsrsReviewResult review(
    EduFsrsCardState card,
    EduFsrsRating rating, {
    required DateTime now,
    double desiredRetention = defaultDesiredRetention,
  }) {
    final utcNow = now.toUtc();
    final isFirstReview = !card.isReviewed;

    late final double elapsedDays;
    late final double prevR;
    late final bool isSameDay;
    late final double newS;
    late final double newD;

    if (isFirstReview) {
      elapsedDays = 0.0;
      prevR = 1.0;
      isSameDay = false;
      newS = initialStability(rating);
      newD = initialDifficulty(rating);
    } else {
      elapsedDays = card.elapsedDaysAt(utcNow);
      prevR = retrievability(elapsedDays: elapsedDays, stabilityDays: card.stabilityDays);
      isSameDay = elapsedDays < 1.0;
      newD = nextDifficulty(card.difficulty, rating);
      if (isSameDay) {
        newS = nextSameDayStability(card.stabilityDays, rating);
      } else if (rating == EduFsrsRating.again) {
        newS = nextLapseStability(
          difficulty: card.difficulty,
          stabilityDays: card.stabilityDays,
          retrievability: prevR,
        );
      } else {
        newS = nextRecallStability(
          difficulty: card.difficulty,
          stabilityDays: card.stabilityDays,
          retrievability: prevR,
          rating: rating,
        );
      }
    }

    final updatedCard = card.copyWith(
      stabilityDays: newS,
      difficulty: newD,
      reps: card.reps + 1,
      lapses: card.lapses + (rating == EduFsrsRating.again ? 1 : 0),
      lastReviewedAt: utcNow,
      lastRating: rating,
    );
    final intervalDays = nextIntervalDays(newS, desiredRetention: desiredRetention);
    final dueAt = utcNow.add(Duration(microseconds: (intervalDays * Duration.microsecondsPerDay).round()));

    return EduFsrsReviewResult(
      card: updatedCard,
      previousRetrievability: prevR,
      elapsedDays: elapsedDays,
      isSameDayReview: isSameDay,
      nextIntervalDays: intervalDays,
      nextDueAt: dueAt,
    );
  }

  /// Previews the outcome of all four FSRS-5 ratings at [now].
  Map<EduFsrsRating, EduFsrsReviewResult> previewRatings(
    EduFsrsCardState card, {
    required DateTime now,
    double desiredRetention = defaultDesiredRetention,
  }) => Map.unmodifiable({
    for (final rating in EduFsrsRating.values)
      rating: review(card, rating, now: now, desiredRetention: desiredRetention),
  });

  /// Builds a complete forgetting-radar snapshot for [cards] at [now].
  EduFsrsRadarSnapshot buildRadar(
    Iterable<EduFsrsCardState> cards, {
    required DateTime now,
    double desiredRetention = defaultDesiredRetention,
    double alertThreshold = defaultAlertThreshold,
    double urgentWindowHours = 48.0,
    DateTime? examDate,
    Map<String, DateTime> subjectExamDates = const <String, DateTime>{},
  }) {
    final utcNow = now.toUtc();
    final cardList = cards.toList(growable: false);
    if (cardList.isEmpty) {
      return EduFsrsRadarSnapshot(
        generatedAt: utcNow,
        desiredRetention: desiredRetention,
        alertThreshold: alertThreshold,
        overallRetention: 0.0,
        totalCards: 0,
        stableCards: 0,
        subjects: const <EduFsrsSubjectSummary>[],
        urgentItems: const <EduFsrsUrgentItem>[],
        reviewQueue: const <EduFsrsUrgentItem>[],
        forecast7Days: List.unmodifiable([
          for (var d = 0; d <= 7; d++)
            EduFsrsForecastPoint(
              dayOffset: d,
              timestamp: utcNow.add(Duration(days: d)),
              projectedRetention: 0.0,
              belowThresholdCount: 0,
            ),
        ]),
      );
    }

    DateTime? effectiveExamFor(String subject) => subjectExamDates[subject] ?? examDate;

    double? daysRemainingFor(DateTime? target) {
      if (target == null) return null;
      final diffMicros = target.toUtc().difference(utcNow).inMicroseconds;
      if (diffMicros < 0) return null;
      return diffMicros / Duration.microsecondsPerDay;
    }

    double overallWeightedSum = 0.0;
    double overallWeightTotal = 0.0;
    var stableCount = 0;

    final subjectGroups = <String, List<EduFsrsUrgentItem>>{};
    final queue = <EduFsrsUrgentItem>[];

    for (final card in cardList) {
      final rNow = card.retrievabilityAt(utcNow, scheduler: this);
      final hoursLeft = card.hoursUntilRetentionBelow(alertThreshold, utcNow, scheduler: this);
      final targetExam = effectiveExamFor(card.subject);
      final examDays = daysRemainingFor(targetExam);

      // Base urgency is (desiredRetention - R(t)), boosted monotonically when an
      // upcoming exam approaches and the card is vulnerable by exam time.
      var examBoost = 0.0;
      if (examDays != null && targetExam != null) {
        final rAtExam = card.retrievabilityAt(targetExam.toUtc(), scheduler: this);
        final examProximity = 1.0 / (1.0 + examDays / 7.0);
        final examRisk = math.max(0.0, desiredRetention - rAtExam);
        examBoost = examProximity * (0.25 + 0.75 * examRisk);
      }

      final urgency = (desiredRetention - rNow) + examBoost;
      final item = EduFsrsUrgentItem(
        card: card,
        retrievability: rNow,
        hoursUntilThreshold: hoursLeft,
        urgencyScore: urgency,
        examDaysRemaining: examDays,
      );
      queue.add(item);
      subjectGroups.putIfAbsent(card.subject, () => <EduFsrsUrgentItem>[]).add(item);

      final weight = card.difficulty.clamp(minDifficulty, maxDifficulty);
      overallWeightedSum += rNow * weight;
      overallWeightTotal += weight;
      if (rNow >= alertThreshold) stableCount++;
    }

    queue.sort((a, b) {
      final byUrgency = b.urgencyScore.compareTo(a.urgencyScore);
      if (byUrgency != 0) return byUrgency;
      final byHours = a.hoursUntilThreshold.compareTo(b.hoursUntilThreshold);
      if (byHours != 0) return byHours;
      final byRetention = a.retrievability.compareTo(b.retrievability);
      if (byRetention != 0) return byRetention;
      return a.card.key.compareTo(b.card.key);
    });

    final urgent = <EduFsrsUrgentItem>[
      for (final item in queue)
        if (item.retrievability < alertThreshold || item.hoursUntilThreshold <= urgentWindowHours) item,
    ];

    final subjects = <EduFsrsSubjectSummary>[];
    for (final entry in subjectGroups.entries) {
      var weightedSum = 0.0;
      var weightTotal = 0.0;
      var stabilitySum = 0.0;
      var atRisk = 0;
      var belowThreshold = 0;
      for (final item in entry.value) {
        final w = item.card.difficulty.clamp(minDifficulty, maxDifficulty);
        weightedSum += item.retrievability * w;
        weightTotal += w;
        stabilitySum += item.card.stabilityDays;
        if (item.retrievability < alertThreshold) {
          belowThreshold++;
          atRisk++;
        } else if (item.hoursUntilThreshold <= urgentWindowHours) {
          atRisk++;
        }
      }
      subjects.add(
        EduFsrsSubjectSummary(
          subject: entry.key,
          cardCount: entry.value.length,
          weightedRetention: weightTotal > 0 ? (weightedSum / weightTotal).clamp(0.0, 1.0) : 0.0,
          averageStabilityDays: stabilitySum / entry.value.length,
          atRiskCount: atRisk,
          belowThresholdCount: belowThreshold,
          examDaysRemaining: daysRemainingFor(effectiveExamFor(entry.key)),
        ),
      );
    }
    subjects.sort((a, b) {
      final byRetention = a.weightedRetention.compareTo(b.weightedRetention);
      if (byRetention != 0) return byRetention;
      return a.subject.compareTo(b.subject);
    });

    final forecast = <EduFsrsForecastPoint>[];
    for (var day = 0; day <= 7; day++) {
      final probeTime = utcNow.add(Duration(days: day));
      var sumWeightedR = 0.0;
      var sumWeights = 0.0;
      var belowCount = 0;
      for (final card in cardList) {
        final r = card.retrievabilityAt(probeTime, scheduler: this);
        final w = card.difficulty.clamp(minDifficulty, maxDifficulty);
        sumWeightedR += r * w;
        sumWeights += w;
        if (r < alertThreshold) belowCount++;
      }
      forecast.add(
        EduFsrsForecastPoint(
          dayOffset: day,
          timestamp: probeTime,
          projectedRetention: sumWeights > 0 ? (sumWeightedR / sumWeights).clamp(0.0, 1.0) : 0.0,
          belowThresholdCount: belowCount,
        ),
      );
    }

    return EduFsrsRadarSnapshot(
      generatedAt: utcNow,
      desiredRetention: desiredRetention,
      alertThreshold: alertThreshold,
      overallRetention: overallWeightTotal > 0 ? (overallWeightedSum / overallWeightTotal).clamp(0.0, 1.0) : 0.0,
      totalCards: cardList.length,
      stableCards: stableCount,
      subjects: List.unmodifiable(subjects),
      urgentItems: List.unmodifiable(urgent),
      reviewQueue: List.unmodifiable(queue),
      forecast7Days: List.unmodifiable(forecast),
    );
  }
}
