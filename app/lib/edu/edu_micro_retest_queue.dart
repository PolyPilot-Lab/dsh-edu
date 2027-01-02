// Pure-Dart 3-Minute Daily Closed-Book Micro-Retest Queue & 5-Class Cognitive
// Mistake Taxonomy Engine for DSH-EDU.
//
// Zero Flutter or lib/ui/ imports so this engine satisfies
// test/arch/import_direction_test.dart and runs identically in headless tests,
// isolates, and study desk surfaces.

import 'dart:convert';
import 'dart:math' as math;

import '../board/edu_math_expr.dart' show EduMathVerifier;

/// Current JSON schema version for persisted micro-retest logs.
const int eduMicroRetestSchemaVersion = 1;

/// Default sprint duration for a zero-friction daily recall session.
const Duration eduDefaultMicroRetestBudget = Duration(minutes: 3);

/// Five-class cognitive mistake taxonomy used to diagnose root causes on missed
/// or revealed micro-retest items and synthesize anti-pitfall tutor prompts.
enum EduMistakeCategory {
  conceptConfusion(
    wireValue: 'concept_confusion',
    label: '概念混淆',
    shortLabel: '概念混淆',
    diagnosticHint: '定理前提、公式适用范围或相似概念发生串用，动笔前先用一句话确认适用边界。',
    tutorWarningFragment: '高频出现概念混淆（定理条件/公式适用范围辨析不清），讲解时请先对比易混概念的成立前提与反例，再出换结构变式检验。',
  ),
  signOrArithmetic(
    wireValue: 'sign_or_arithmetic',
    label: '符号与计算失误',
    shortLabel: '符号计算',
    diagnosticHint: '正负号翻转、移项变号、系数漏乘或通分约分跳步，关键变形建议单独落笔并用特值验算。',
    tutorWarningFragment: '容易发生符号与计算失误（移项变号/展开系数跳步），请强制要求拆步写出中间符号，并在收尾做代值快速验算。',
  ),
  domainOrBoundary(
    wireValue: 'domain_or_boundary',
    label: '定义域与边界遗漏',
    shortLabel: '边界遗漏',
    diagnosticHint: '忽略分母非零、对数真数大于零、开闭区间端点、增根或参数分类讨论边界。',
    tutorWarningFragment: '经常遗漏定义域与边界条件（分母/真数/端点/增根/参数分讨），请先引导我圈出所有隐含约束再求解，并在结尾逐项核验边界。',
  ),
  entryStuck(
    wireValue: 'entry_stuck',
    label: '解题切入点卡壳',
    shortLabel: '切入点卡壳',
    diagnosticHint: '看答案觉得顺但独立读题时起不了第一步，需要强化题干特征到第一步构造的触发信号。',
    tutorWarningFragment: '存在解题切入点卡壳（看懂解答但独立第一步起不来），请只给最小触发信号与第一步切入提示，不要直接给完整解答，随后立即闭卷换结构检验。',
  ),
  misreadCondition(
    wireValue: 'misread_condition',
    label: '审题漏条件',
    shortLabel: '审题漏条件',
    diagnosticHint: '漏看题干限定词（如非负、整数、单位、逆命题、最值方向或隐含几何/物理条件）。',
    tutorWarningFragment: '容易审题漏条件（遗漏限定词/隐含前提/单位），请先让我用要点清单复述已知与所求目标，确认无遗漏后再进入推导。',
  );

  const EduMistakeCategory({
    required this.wireValue,
    required this.label,
    required this.shortLabel,
    required this.diagnosticHint,
    required this.tutorWarningFragment,
  });

  /// Stable snake_case identifier for JSON logs and cross-surface storage.
  final String wireValue;

  /// Full Chinese taxonomy label.
  final String label;

  /// Compact Chinese label for tactile chips on narrow viewports.
  final String shortLabel;

  /// Short diagnostic hint shown immediately after tagging the mistake.
  final String diagnosticHint;

  /// Targeted warning fragment injected into AI tutor prescriptions.
  final String tutorWarningFragment;

  /// Parses [raw] by [wireValue], enum [name], [label], or [shortLabel].
  static EduMistakeCategory? tryParse(Object? raw) {
    if (raw is EduMistakeCategory) return raw;
    if (raw is! String) return null;
    final token = raw.trim();
    if (token.isEmpty) return null;
    final lower = token.toLowerCase();
    for (final value in EduMistakeCategory.values) {
      if (value.wireValue == lower ||
          value.name.toLowerCase() == lower ||
          value.label == token ||
          value.shortLabel == token) {
        return value;
      }
    }
    return null;
  }

  /// Parses [raw] or returns [fallback] if unrecognized.
  static EduMistakeCategory parse(Object? raw, {EduMistakeCategory fallback = EduMistakeCategory.conceptConfusion}) =>
      tryParse(raw) ?? fallback;
}

/// Student recall confidence rating captured at the end of each flash card.
enum EduRecallRating {
  again(wireValue: 'again', label: '再练', nextIntervalDays: 1, independentMasteryDelta: 0.02, missMasteryDelta: -0.10),
  hard(wireValue: 'hard', label: '勉强', nextIntervalDays: 2, independentMasteryDelta: 0.07, missMasteryDelta: -0.05),
  solid(wireValue: 'solid', label: '稳固', nextIntervalDays: 5, independentMasteryDelta: 0.14, missMasteryDelta: -0.02),
  instant(
    wireValue: 'instant',
    label: '秒杀',
    nextIntervalDays: 10,
    independentMasteryDelta: 0.22,
    missMasteryDelta: -0.02,
  );

  const EduRecallRating({
    required this.wireValue,
    required this.label,
    required this.nextIntervalDays,
    required this.independentMasteryDelta,
    required this.missMasteryDelta,
  });

  final String wireValue;
  final String label;
  final int nextIntervalDays;
  final double independentMasteryDelta;
  final double missMasteryDelta;

  static EduRecallRating? tryParse(Object? raw) {
    if (raw is EduRecallRating) return raw;
    if (raw is! String) return null;
    final token = raw.trim();
    final lower = token.toLowerCase();
    for (final value in EduRecallRating.values) {
      if (value.wireValue == lower || value.name.toLowerCase() == lower || value.label == token) {
        return value;
      }
    }
    return null;
  }
}

/// Honest outcome classification for a single micro-retest attempt.
enum EduRetestOutcome {
  independentPass('independent_pass', '独立过关'),
  revealedMiss('revealed_miss', '查看解析（提示）'),
  incorrectAttempt('incorrect_attempt', '作答偏差'),
  selfReviewMiss('self_review_miss', '自核需巩固'),
  skipped('skipped', '暂跳过');

  const EduRetestOutcome(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static EduRetestOutcome? tryParse(Object? raw) {
    if (raw is EduRetestOutcome) return raw;
    if (raw is! String) return null;
    final lower = raw.trim().toLowerCase();
    for (final value in EduRetestOutcome.values) {
      if (value.wireValue == lower || value.name.toLowerCase() == lower) {
        return value;
      }
    }
    return null;
  }
}

/// How a local answer verification verdict was produced.
enum EduAnswerMatchMethod { empty, mathEquivalence, normalizedText, manualSelfCheck }

/// Result of checking a student's closed-book answer locally.
final class EduAnswerVerification {
  const EduAnswerVerification({
    required this.isCorrect,
    required this.method,
    required this.detail,
    this.exactRational = false,
  });

  /// `true` if verified correct, `false` if verified wrong, or `null` when
  /// the item has no machine-checkable [EduMicroRetestItem.expectedAnswer].
  final bool? isCorrect;
  final EduAnswerMatchMethod method;
  final String detail;
  final bool exactRational;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduAnswerVerification &&
          other.isCorrect == isCorrect &&
          other.method == method &&
          other.detail == detail &&
          other.exactRational == exactRational;

  @override
  int get hashCode => Object.hash(isCorrect, method, detail, exactRational);

  @override
  String toString() =>
      'EduAnswerVerification(isCorrect: $isCorrect, method: $method, exactRational: $exactRational, detail: $detail)';
}

/// Result emitted by [EduMicroRetestSession.submitAnswer].
final class EduRetestCheckOutcome {
  const EduRetestCheckOutcome({
    required this.verification,
    required this.outcome,
    required this.independentPass,
    required this.blockedByReveal,
    required this.requiresMistakeTag,
  });

  final EduAnswerVerification verification;
  final EduRetestOutcome outcome;
  final bool independentPass;

  /// `true` when the answer matched but [independentPass] was blocked by the
  /// anti-self-deception invariant because the student already revealed the solution.
  final bool blockedByReveal;
  final bool requiresMistakeTag;
}

/// Candidate item eligible for a 3-minute daily micro-retest flash queue.
final class EduMicroRetestItem {
  EduMicroRetestItem({
    required this.id,
    required this.subject,
    required this.prompt,
    this.topic = '',
    this.formulaPreview,
    this.expectedAnswer,
    List<String> acceptedAliases = const [],
    this.solutionSteps = '',
    this.sourceRef,
    int estimatedSeconds = 30,
    this.dueAt,
    this.lastReviewedAt,
    int pastAttempts = 0,
    int pastMistakes = 0,
    Map<EduMistakeCategory, int> pastMistakeCounts = const {},
    double masteryScore = 0.35,
  }) : acceptedAliases = List<String>.unmodifiable(acceptedAliases),
       estimatedSeconds = estimatedSeconds.clamp(10, 180),
       pastAttempts = math.max(0, pastAttempts),
       pastMistakes = math.max(0, pastMistakes),
       pastMistakeCounts = Map<EduMistakeCategory, int>.unmodifiable(
         Map<EduMistakeCategory, int>.fromEntries(pastMistakeCounts.entries.where((e) => e.value > 0)),
       ),
       masteryScore = masteryScore.isFinite ? masteryScore.clamp(0.0, 1.0) : 0.35;

  final String id;
  final String subject;
  final String topic;
  final String prompt;
  final String? formulaPreview;
  final String? expectedAnswer;
  final List<String> acceptedAliases;
  final String solutionSteps;
  final String? sourceRef;
  final int estimatedSeconds;
  final DateTime? dueAt;
  final DateTime? lastReviewedAt;
  final int pastAttempts;
  final int pastMistakes;
  final Map<EduMistakeCategory, int> pastMistakeCounts;
  final double masteryScore;

  bool get hasReference => expectedAnswer != null || solutionSteps.trim().isNotEmpty;

  /// Canonical subject key for interleaving and focus matching.
  String get normalizedSubject => _normalizeKeyText(subject);

  /// Canonical stem fingerprint for deduplicating repeated questions across
  /// papers or imported batches.
  String get normalizedStemKey {
    final stem = _normalizeStemFingerprint(prompt);
    final formula = _normalizeStemFingerprint(formulaPreview ?? '');
    return formula.isEmpty ? stem : '$stem|$formula';
  }

  /// Ratio of historical misses to historical attempts in `[0.0, 1.0]`.
  double get mistakeDensity {
    final recordedMistakes = math.max(pastMistakes, pastMistakeCounts.values.fold<int>(0, (sum, count) => sum + count));
    if (recordedMistakes <= 0) return 0.0;
    if (pastAttempts <= 0) return 1.0;
    return (recordedMistakes / pastAttempts).clamp(0.0, 1.0);
  }

  /// Total historical mistakes (taking the higher of [pastMistakes] and the sum
  /// of [pastMistakeCounts]).
  int get effectivePastMistakes =>
      math.max(pastMistakes, pastMistakeCounts.values.fold<int>(0, (sum, count) => sum + count));

  /// Whether this item is already overdue relative to [now].
  bool isOverdueAt(DateTime now) {
    final due = dueAt;
    if (due == null) return false;
    return !due.toUtc().isAfter(now.toUtc());
  }

  /// Deterministic priority score combining overdue urgency, historical mistake
  /// density, mastery gap, and optional [focusSubject] preference.
  double urgencyScore(DateTime now, {String? focusSubject}) {
    final utcNow = now.toUtc();
    var score = 0.0;

    // 1. Overdue urgency (dominant driver for spaced-repetition rescue).
    final due = dueAt?.toUtc();
    if (due == null) {
      score += 24.0;
    } else {
      final overdueHours = utcNow.difference(due).inMinutes / 60.0;
      if (overdueHours >= 0) {
        // Immediate overdue jump + diminishing curve for multi-day backlog.
        score += 46.0 + math.min(overdueHours, 24.0) * 1.1 + math.log(1.0 + math.max(0.0, overdueHours - 24.0)) * 7.5;
      } else {
        // Not yet due: smoothly taper priority based on how soon it comes due.
        final hoursUntilDue = -overdueHours;
        score += math.max(0.0, 22.0 - math.min(hoursUntilDue, 72.0) * 0.28);
      }
    }

    // 2. Historical mistake density and raw miss count.
    score += mistakeDensity * 36.0;
    score += math.min(effectivePastMistakes, 6) * 4.5;

    // 3. Mastery gap (lower mastery needs reinforcement sooner).
    score += (1.0 - masteryScore) * 18.0;

    // 4. Optional focus subject prioritization.
    final normalizedFocus = focusSubject == null ? '' : _normalizeKeyText(focusSubject);
    if (normalizedFocus.isNotEmpty && normalizedSubject == normalizedFocus) {
      score += 40.0;
    }

    return score;
  }

  EduMicroRetestItem copyWith({
    String? id,
    String? subject,
    String? topic,
    String? prompt,
    String? formulaPreview,
    String? expectedAnswer,
    List<String>? acceptedAliases,
    String? solutionSteps,
    String? sourceRef,
    int? estimatedSeconds,
    DateTime? dueAt,
    DateTime? lastReviewedAt,
    int? pastAttempts,
    int? pastMistakes,
    Map<EduMistakeCategory, int>? pastMistakeCounts,
    double? masteryScore,
  }) => EduMicroRetestItem(
    id: id ?? this.id,
    subject: subject ?? this.subject,
    topic: topic ?? this.topic,
    prompt: prompt ?? this.prompt,
    formulaPreview: formulaPreview ?? this.formulaPreview,
    expectedAnswer: expectedAnswer ?? this.expectedAnswer,
    acceptedAliases: acceptedAliases ?? this.acceptedAliases,
    solutionSteps: solutionSteps ?? this.solutionSteps,
    sourceRef: sourceRef ?? this.sourceRef,
    estimatedSeconds: estimatedSeconds ?? this.estimatedSeconds,
    dueAt: dueAt ?? this.dueAt,
    lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
    pastAttempts: pastAttempts ?? this.pastAttempts,
    pastMistakes: pastMistakes ?? this.pastMistakes,
    pastMistakeCounts: pastMistakeCounts ?? this.pastMistakeCounts,
    masteryScore: masteryScore ?? this.masteryScore,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'subject': subject,
    'topic': topic,
    'prompt': prompt,
    if (formulaPreview != null) 'formulaPreview': formulaPreview,
    if (expectedAnswer != null) 'expectedAnswer': expectedAnswer,
    if (acceptedAliases.isNotEmpty) 'acceptedAliases': acceptedAliases,
    if (solutionSteps.isNotEmpty) 'solutionSteps': solutionSteps,
    if (sourceRef != null) 'sourceRef': sourceRef,
    'estimatedSeconds': estimatedSeconds,
    if (dueAt != null) 'dueAt': dueAt!.toUtc().toIso8601String(),
    if (lastReviewedAt != null) 'lastReviewedAt': lastReviewedAt!.toUtc().toIso8601String(),
    'pastAttempts': pastAttempts,
    'pastMistakes': pastMistakes,
    if (pastMistakeCounts.isNotEmpty)
      'pastMistakeCounts': {for (final entry in pastMistakeCounts.entries) entry.key.wireValue: entry.value},
    'masteryScore': double.parse(masteryScore.toStringAsFixed(4)),
  };

  static EduMicroRetestItem? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _nonEmptyString(raw['id']);
    final subject = _nonEmptyString(raw['subject']);
    final prompt = _nonEmptyString(raw['prompt']);
    if (id == null || subject == null || prompt == null) return null;

    final rawAliases = raw['acceptedAliases'];
    final aliases = <String>[
      if (rawAliases is List)
        for (final entry in rawAliases)
          if (entry is String && entry.trim().isNotEmpty) entry.trim(),
    ];

    final rawMistakes = raw['pastMistakeCounts'];
    final mistakeCounts = <EduMistakeCategory, int>{};
    if (rawMistakes is Map) {
      for (final entry in rawMistakes.entries) {
        final category = EduMistakeCategory.tryParse(entry.key);
        final count = _parseNonNegativeInt(entry.value);
        if (category != null && count != null && count > 0) {
          mistakeCounts[category] = count;
        }
      }
    }

    final rawMastery = raw['masteryScore'];
    final mastery = rawMastery is num && rawMastery.isFinite ? rawMastery.toDouble() : 0.35;

    return EduMicroRetestItem(
      id: id,
      subject: subject,
      topic: raw['topic'] is String ? (raw['topic'] as String).trim() : '',
      prompt: prompt,
      formulaPreview: _nonEmptyString(raw['formulaPreview']),
      expectedAnswer: _nonEmptyString(raw['expectedAnswer']),
      acceptedAliases: aliases,
      solutionSteps: raw['solutionSteps'] is String ? (raw['solutionSteps'] as String).trim() : '',
      sourceRef: _nonEmptyString(raw['sourceRef']),
      estimatedSeconds: _parseNonNegativeInt(raw['estimatedSeconds']) ?? 30,
      dueAt: _parseUtcDateTime(raw['dueAt']),
      lastReviewedAt: _parseUtcDateTime(raw['lastReviewedAt']),
      pastAttempts: _parseNonNegativeInt(raw['pastAttempts']) ?? 0,
      pastMistakes: _parseNonNegativeInt(raw['pastMistakes']) ?? 0,
      pastMistakeCounts: mistakeCounts,
      masteryScore: mastery,
    );
  }

  factory EduMicroRetestItem.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMicroRetestItem JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMicroRetestItem &&
          other.id == id &&
          other.subject == subject &&
          other.topic == topic &&
          other.prompt == prompt &&
          other.formulaPreview == formulaPreview &&
          other.expectedAnswer == expectedAnswer &&
          _listEquals(other.acceptedAliases, acceptedAliases) &&
          other.solutionSteps == solutionSteps &&
          other.sourceRef == sourceRef &&
          other.estimatedSeconds == estimatedSeconds &&
          other.dueAt == dueAt &&
          other.lastReviewedAt == lastReviewedAt &&
          other.pastAttempts == pastAttempts &&
          other.pastMistakes == pastMistakes &&
          _mapEquals(other.pastMistakeCounts, pastMistakeCounts) &&
          (other.masteryScore - masteryScore).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(
    id,
    subject,
    topic,
    prompt,
    formulaPreview,
    expectedAnswer,
    Object.hashAll(acceptedAliases),
    solutionSteps,
    sourceRef,
    estimatedSeconds,
    dueAt,
    lastReviewedAt,
    pastAttempts,
    pastMistakes,
    Object.hashAllUnordered(pastMistakeCounts.entries.map((e) => Object.hash(e.key, e.value))),
    masteryScore.toStringAsFixed(4),
  );
}

/// Immutable record of one completed micro-retest card attempt.
final class EduMicroRetestAttempt {
  EduMicroRetestAttempt({
    required this.itemId,
    required this.subject,
    required this.prompt,
    required this.outcome,
    required this.revealedAnswer,
    required this.recallRating,
    required DateTime attemptedAt,
    this.topic = '',
    this.studentAnswer = '',
    this.expectedAnswer,
    this.mistakeCategory,
    int elapsedSeconds = 0,
    double masteryBefore = 0.35,
    double masteryAfter = 0.35,
    this.note,
  }) : elapsedSeconds = math.max(0, elapsedSeconds),
       masteryBefore = masteryBefore.isFinite ? masteryBefore.clamp(0.0, 1.0) : 0.35,
       masteryAfter = masteryAfter.isFinite ? masteryAfter.clamp(0.0, 1.0) : 0.35,
       attemptedAt = attemptedAt.toUtc() {
    if (revealedAnswer && outcome == EduRetestOutcome.independentPass) {
      throw ArgumentError('Anti-self-deception invariant violated: revealed item cannot record independentPass.');
    }
  }

  final String itemId;
  final String subject;
  final String topic;
  final String prompt;
  final String studentAnswer;
  final String? expectedAnswer;
  final EduRetestOutcome outcome;
  final bool revealedAnswer;
  final EduMistakeCategory? mistakeCategory;
  final EduRecallRating recallRating;
  final int elapsedSeconds;
  final double masteryBefore;
  final double masteryAfter;
  final DateTime attemptedAt;
  final String? note;

  /// True strictly when the student passed closed-book without revealing the
  /// solution.
  bool get independentPass => outcome == EduRetestOutcome.independentPass && !revealedAnswer;

  /// True when this attempt represents a miss or revealed-hint lapse.
  bool get isMiss =>
      outcome == EduRetestOutcome.revealedMiss ||
      outcome == EduRetestOutcome.incorrectAttempt ||
      outcome == EduRetestOutcome.selfReviewMiss;

  double get masteryDelta => masteryAfter - masteryBefore;

  Map<String, Object?> toJson() => {
    'itemId': itemId,
    'subject': subject,
    'topic': topic,
    'prompt': prompt,
    'studentAnswer': studentAnswer,
    if (expectedAnswer != null) 'expectedAnswer': expectedAnswer,
    'outcome': outcome.wireValue,
    'revealedAnswer': revealedAnswer,
    if (mistakeCategory != null) 'mistakeCategory': mistakeCategory!.wireValue,
    'recallRating': recallRating.wireValue,
    'elapsedSeconds': elapsedSeconds,
    'masteryBefore': double.parse(masteryBefore.toStringAsFixed(4)),
    'masteryAfter': double.parse(masteryAfter.toStringAsFixed(4)),
    'attemptedAt': attemptedAt.toUtc().toIso8601String(),
    if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
  };

  /// Parses [raw] into an [EduMicroRetestAttempt].
  ///
  /// Enforces the anti-self-deception invariant even on tampered JSON payloads:
  /// if `revealedAnswer == true` and `outcome == 'independent_pass'`, it safely
  /// downgrades the outcome to [EduRetestOutcome.revealedMiss].
  static EduMicroRetestAttempt? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final itemId = _nonEmptyString(raw['itemId']);
    final subject = _nonEmptyString(raw['subject']);
    final prompt = _nonEmptyString(raw['prompt']);
    final parsedOutcome = EduRetestOutcome.tryParse(raw['outcome']);
    final rating = EduRecallRating.tryParse(raw['recallRating']);
    final attemptedAt = _parseUtcDateTime(raw['attemptedAt']);
    if (itemId == null || subject == null || prompt == null || parsedOutcome == null || rating == null) {
      return null;
    }

    final revealed = raw['revealedAnswer'] == true;
    final safeOutcome = (revealed && parsedOutcome == EduRetestOutcome.independentPass)
        ? EduRetestOutcome.revealedMiss
        : parsedOutcome;

    final rawBefore = raw['masteryBefore'];
    final rawAfter = raw['masteryAfter'];

    return EduMicroRetestAttempt(
      itemId: itemId,
      subject: subject,
      topic: raw['topic'] is String ? (raw['topic'] as String).trim() : '',
      prompt: prompt,
      studentAnswer: raw['studentAnswer'] is String ? raw['studentAnswer'] as String : '',
      expectedAnswer: _nonEmptyString(raw['expectedAnswer']),
      outcome: safeOutcome,
      revealedAnswer: revealed,
      mistakeCategory: EduMistakeCategory.tryParse(raw['mistakeCategory']),
      recallRating: rating,
      elapsedSeconds: _parseNonNegativeInt(raw['elapsedSeconds']) ?? 0,
      masteryBefore: rawBefore is num && rawBefore.isFinite ? rawBefore.toDouble() : 0.35,
      masteryAfter: rawAfter is num && rawAfter.isFinite ? rawAfter.toDouble() : 0.35,
      attemptedAt: attemptedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      note: _nonEmptyString(raw['note']),
    );
  }

  factory EduMicroRetestAttempt.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMicroRetestAttempt JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMicroRetestAttempt &&
          other.itemId == itemId &&
          other.subject == subject &&
          other.topic == topic &&
          other.prompt == prompt &&
          other.studentAnswer == studentAnswer &&
          other.expectedAnswer == expectedAnswer &&
          other.outcome == outcome &&
          other.revealedAnswer == revealedAnswer &&
          other.mistakeCategory == mistakeCategory &&
          other.recallRating == recallRating &&
          other.elapsedSeconds == elapsedSeconds &&
          (other.masteryBefore - masteryBefore).abs() < 1e-6 &&
          (other.masteryAfter - masteryAfter).abs() < 1e-6 &&
          other.attemptedAt == attemptedAt &&
          other.note == note;

  @override
  int get hashCode => Object.hash(
    itemId,
    subject,
    topic,
    prompt,
    studentAnswer,
    expectedAnswer,
    outcome,
    revealedAnswer,
    mistakeCategory,
    recallRating,
    elapsedSeconds,
    masteryBefore.toStringAsFixed(4),
    masteryAfter.toStringAsFixed(4),
    attemptedAt,
    note,
  );
}

/// Aggregated cognitive mistake profile across one or more micro-retest runs.
final class EduMistakeProfile {
  EduMistakeProfile({
    Map<EduMistakeCategory, int> countsByCategory = const {},
    Map<String, Map<EduMistakeCategory, int>> countsBySubject = const {},
  }) : countsByCategory = Map<EduMistakeCategory, int>.unmodifiable({
         for (final cat in EduMistakeCategory.values) cat: math.max(0, countsByCategory[cat] ?? 0),
       }),
       countsBySubject = Map<String, Map<EduMistakeCategory, int>>.unmodifiable({
         for (final entry in countsBySubject.entries)
           if (entry.key.trim().isNotEmpty)
             entry.key.trim(): Map<EduMistakeCategory, int>.unmodifiable({
               for (final inner in entry.value.entries)
                 if (inner.value > 0) inner.key: inner.value,
             }),
       });

  factory EduMistakeProfile.fromAttempts(Iterable<EduMicroRetestAttempt> attempts) {
    final byCategory = <EduMistakeCategory, int>{for (final cat in EduMistakeCategory.values) cat: 0};
    final bySubject = <String, Map<EduMistakeCategory, int>>{};

    for (final attempt in attempts) {
      final category = attempt.mistakeCategory;
      if (category == null) continue;
      byCategory[category] = (byCategory[category] ?? 0) + 1;
      final subject = attempt.subject.trim();
      if (subject.isNotEmpty) {
        final subjectMap = bySubject.putIfAbsent(subject, () => <EduMistakeCategory, int>{});
        subjectMap[category] = (subjectMap[category] ?? 0) + 1;
      }
    }

    return EduMistakeProfile(countsByCategory: byCategory, countsBySubject: bySubject);
  }

  final Map<EduMistakeCategory, int> countsByCategory;
  final Map<String, Map<EduMistakeCategory, int>> countsBySubject;

  int get totalMistakes => countsByCategory.values.fold<int>(0, (sum, count) => sum + count);

  int countFor(EduMistakeCategory category) => countsByCategory[category] ?? 0;

  double shareOf(EduMistakeCategory category) {
    final total = totalMistakes;
    if (total <= 0) return 0.0;
    return countFor(category) / total;
  }

  /// Highest-frequency mistake category, or `null` when zero mistakes exist.
  EduMistakeCategory? get dominantCategory {
    EduMistakeCategory? best;
    var bestCount = 0;
    for (final category in EduMistakeCategory.values) {
      final count = countFor(category);
      if (count > bestCount) {
        bestCount = count;
        best = category;
      }
    }
    return best;
  }

  /// Non-zero categories sorted descending by count (ties broken by enum order).
  List<MapEntry<EduMistakeCategory, int>> get rankedCategories {
    final list = countsByCategory.entries.where((e) => e.value > 0).toList();
    list.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : a.key.index.compareTo(b.key.index);
    });
    return List<MapEntry<EduMistakeCategory, int>>.unmodifiable(list);
  }

  /// Merges [other] into a new immutable profile.
  EduMistakeProfile merge(EduMistakeProfile other) {
    final mergedCategories = <EduMistakeCategory, int>{
      for (final cat in EduMistakeCategory.values) cat: countFor(cat) + other.countFor(cat),
    };
    final mergedSubjects = <String, Map<EduMistakeCategory, int>>{};
    void absorb(Map<String, Map<EduMistakeCategory, int>> source) {
      for (final entry in source.entries) {
        final target = mergedSubjects.putIfAbsent(entry.key, () => <EduMistakeCategory, int>{});
        for (final inner in entry.value.entries) {
          target[inner.key] = (target[inner.key] ?? 0) + inner.value;
        }
      }
    }

    absorb(countsBySubject);
    absorb(other.countsBySubject);
    return EduMistakeProfile(countsByCategory: mergedCategories, countsBySubject: mergedSubjects);
  }

  Map<String, Object?> toJson() => {
    'countsByCategory': {for (final cat in EduMistakeCategory.values) cat.wireValue: countFor(cat)},
    'countsBySubject': {
      for (final entry in countsBySubject.entries)
        entry.key: {for (final inner in entry.value.entries) inner.key.wireValue: inner.value},
    },
  };

  static EduMistakeProfile? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawCats = raw['countsByCategory'];
    if (rawCats is! Map) return null;
    final cats = <EduMistakeCategory, int>{};
    for (final entry in rawCats.entries) {
      final cat = EduMistakeCategory.tryParse(entry.key);
      final count = _parseNonNegativeInt(entry.value);
      if (cat != null && count != null) {
        cats[cat] = count;
      }
    }
    final subjects = <String, Map<EduMistakeCategory, int>>{};
    final rawSubjects = raw['countsBySubject'];
    if (rawSubjects is Map) {
      for (final entry in rawSubjects.entries) {
        if (entry.key is! String || entry.value is! Map) continue;
        final subjectName = (entry.key as String).trim();
        if (subjectName.isEmpty) continue;
        final innerMap = <EduMistakeCategory, int>{};
        for (final inner in (entry.value as Map).entries) {
          final cat = EduMistakeCategory.tryParse(inner.key);
          final count = _parseNonNegativeInt(inner.value);
          if (cat != null && count != null && count > 0) {
            innerMap[cat] = count;
          }
        }
        if (innerMap.isNotEmpty) {
          subjects[subjectName] = innerMap;
        }
      }
    }
    return EduMistakeProfile(countsByCategory: cats, countsBySubject: subjects);
  }

  factory EduMistakeProfile.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMistakeProfile JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduMistakeProfile) return false;
    if (!_mapEquals(countsByCategory, other.countsByCategory)) return false;
    if (countsBySubject.length != other.countsBySubject.length) return false;
    for (final entry in countsBySubject.entries) {
      final otherInner = other.countsBySubject[entry.key];
      if (otherInner == null || !_mapEquals(entry.value, otherInner)) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(EduMistakeCategory.values.map((c) => Object.hash(c, countFor(c)))),
    Object.hashAllUnordered(
      countsBySubject.entries.map(
        (e) => Object.hash(e.key, Object.hashAllUnordered(e.value.entries.map((i) => Object.hash(i.key, i.value)))),
      ),
    ),
  );
}

/// End-of-sprint summary, mistake breakdown, weak-point heatmap, and AI tutor
/// prescription generator.
final class EduMicroRetestSummary {
  EduMicroRetestSummary({
    required List<EduMicroRetestAttempt> attempts,
    required this.totalQueuedItems,
    required this.totalElapsedSeconds,
    EduMistakeProfile? mistakeProfile,
    Map<String, int>? weakPointHeatmap,
  }) : attempts = List<EduMicroRetestAttempt>.unmodifiable(attempts),
       mistakeProfile = mistakeProfile ?? EduMistakeProfile.fromAttempts(attempts),
       weakPointHeatmap = Map<String, int>.unmodifiable(weakPointHeatmap ?? _buildWeakPointHeatmap(attempts));

  final List<EduMicroRetestAttempt> attempts;
  final int totalQueuedItems;
  final int totalElapsedSeconds;
  final EduMistakeProfile mistakeProfile;

  /// Weak-point miss counts keyed by `<科目> · <知识点>` (or `<科目>` when
  /// topic is empty), sorted descending by miss count.
  final Map<String, int> weakPointHeatmap;

  int get completedCount => attempts.length;

  int get independentPassCount => attempts.where((a) => a.independentPass).length;

  int get revealedCount => attempts.where((a) => a.revealedAnswer).length;

  int get missedCount => attempts.where((a) => a.isMiss).length;

  int get skippedCount => attempts.where((a) => a.outcome == EduRetestOutcome.skipped).length;

  /// Honest closed-book pass rate over completed items in `[0.0, 1.0]`.
  double get independentPassRate => completedCount == 0 ? 0.0 : independentPassCount / completedCount;

  /// Mean mastery change across completed attempts.
  double get masteryDelta {
    if (attempts.isEmpty) return 0.0;
    final total = attempts.fold<double>(0.0, (sum, a) => sum + a.masteryDelta);
    return total / attempts.length;
  }

  /// Most frequent cognitive mistake category in this sprint, if any.
  EduMistakeCategory? get dominantMistakeCategory => mistakeProfile.dominantCategory;

  /// Synthesizes a compact, actionable anti-pitfall prescription prompt ready
  /// to hand off to the DSH-EDU AI tutor.
  String buildTargetedTutorPrompt({String? studentGoal}) {
    final passPct = (independentPassRate * 100).round();
    final elapsedText = formatMicroRetestClock(totalElapsedSeconds);
    final goal = studentGoal?.trim();
    final buf = StringBuffer();

    buf.writeln('【3 分钟微复测复盘 · AI 导师定向特训请求】');
    buf.writeln(
      '本轮成绩：独立过关 $independentPassCount / $completedCount 题（$passPct%），'
      '查看解析提示 $revealedCount 题，用时 $elapsedText。',
    );
    if (goal != null && goal.isNotEmpty) {
      buf.writeln('本次目标：$goal');
    }

    final dominant = dominantMistakeCategory;
    if (dominant == null && missedCount == 0) {
      final subjects = attempts.map((a) => a.subject.trim()).where((s) => s.isNotEmpty).toSet().join('、');
      buf.writeln(
        '本轮零错因全部独立过关${subjects.isEmpty ? '' : '（涉及：$subjects）'}。'
        '请出一道跨知识点综合的换结构进阶变式，先闭卷让我写第一步切入思路再检验。',
      );
      return buf.toString().trim();
    }

    final ranked = mistakeProfile.rankedCategories;
    if (ranked.isNotEmpty) {
      final breakdown = ranked.map((e) => '${e.key.label}×${e.value}').join('、');
      buf.writeln('错因画像：$breakdown。');
    }
    if (dominant != null) {
      buf.writeln('首要防踩坑指令（${dominant.label}）：${dominant.tutorWarningFragment}');
    }

    if (weakPointHeatmap.isNotEmpty) {
      final topWeak = weakPointHeatmap.entries.take(3).map((e) => '${e.key}(${e.value}次)').join('、');
      buf.writeln('薄弱热区：$topWeak。');
    }

    final missedAttempts = attempts.where((a) => a.isMiss).take(4).toList();
    if (missedAttempts.isNotEmpty) {
      buf.writeln('需定向补漏题目：');
      for (var i = 0; i < missedAttempts.length; i++) {
        final a = missedAttempts[i];
        final tag = a.mistakeCategory?.label ?? a.outcome.label;
        final topicPart = a.topic.trim().isEmpty ? '' : '·${a.topic.trim()}';
        final snippet = _clipOneLine(a.prompt, 48);
        buf.writeln('${i + 1}. [${a.subject}$topicPart | $tag] $snippet');
      }
    }

    buf.write('请严格按“先诊错因 → 只给最小一步提示 → 换结构闭卷变式检验”的节奏带我补漏，不要直接剧透完整解答。');
    return buf.toString().trim();
  }

  Map<String, Object?> toJson() => {
    'totalQueuedItems': totalQueuedItems,
    'totalElapsedSeconds': totalElapsedSeconds,
    'attempts': [for (final a in attempts) a.toJson()],
    'mistakeProfile': mistakeProfile.toJson(),
    'weakPointHeatmap': weakPointHeatmap,
  };

  static EduMicroRetestSummary? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawAttempts = raw['attempts'];
    if (rawAttempts is! List) return null;
    final attempts = <EduMicroRetestAttempt>[];
    for (final entry in rawAttempts) {
      final parsed = EduMicroRetestAttempt.tryFromJson(entry);
      if (parsed == null) return null;
      attempts.add(parsed);
    }
    final totalQueued = _parseNonNegativeInt(raw['totalQueuedItems']) ?? attempts.length;
    final totalElapsed = _parseNonNegativeInt(raw['totalElapsedSeconds']) ?? 0;
    final profile = EduMistakeProfile.tryFromJson(raw['mistakeProfile']);
    Map<String, int>? heatmap;
    final rawHeatmap = raw['weakPointHeatmap'];
    if (rawHeatmap is Map) {
      heatmap = <String, int>{};
      for (final entry in rawHeatmap.entries) {
        if (entry.key is! String) continue;
        final count = _parseNonNegativeInt(entry.value);
        if (count != null && count > 0) {
          heatmap[entry.key as String] = count;
        }
      }
    }
    return EduMicroRetestSummary(
      attempts: attempts,
      totalQueuedItems: totalQueued,
      totalElapsedSeconds: totalElapsed,
      mistakeProfile: profile,
      weakPointHeatmap: heatmap,
    );
  }

  factory EduMicroRetestSummary.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMicroRetestSummary JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMicroRetestSummary &&
          other.totalQueuedItems == totalQueuedItems &&
          other.totalElapsedSeconds == totalElapsedSeconds &&
          _listEquals(other.attempts, attempts) &&
          other.mistakeProfile == mistakeProfile &&
          _mapEquals(other.weakPointHeatmap, weakPointHeatmap);

  @override
  int get hashCode => Object.hash(
    totalQueuedItems,
    totalElapsedSeconds,
    Object.hashAll(attempts),
    mistakeProfile,
    Object.hashAllUnordered(weakPointHeatmap.entries.map((e) => Object.hash(e.key, e.value))),
  );
}

/// Persisted log envelope for micro-retest attempts and cumulative mistake
/// profiles across study sessions.
final class EduMicroRetestLog {
  EduMicroRetestLog({
    this.schemaVersion = eduMicroRetestSchemaVersion,
    required List<EduMicroRetestAttempt> attempts,
    required DateTime updatedAt,
  }) : attempts = List<EduMicroRetestAttempt>.unmodifiable(attempts),
       updatedAt = updatedAt.toUtc();

  final int schemaVersion;
  final List<EduMicroRetestAttempt> attempts;
  final DateTime updatedAt;

  EduMistakeProfile get profile => EduMistakeProfile.fromAttempts(attempts);

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'attempts': [for (final a in attempts) a.toJson()],
  };

  String toJsonString() => jsonEncode(toJson());

  static EduMicroRetestLog? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawAttempts = raw['attempts'];
    if (rawAttempts is! List) return null;
    final parsedAttempts = <EduMicroRetestAttempt>[];
    for (final item in rawAttempts) {
      final parsed = EduMicroRetestAttempt.tryFromJson(item);
      if (parsed != null) {
        parsedAttempts.add(parsed);
      }
    }
    return EduMicroRetestLog(
      schemaVersion: _parseNonNegativeInt(raw['schemaVersion']) ?? eduMicroRetestSchemaVersion,
      attempts: parsedAttempts,
      updatedAt: _parseUtcDateTime(raw['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  static EduMicroRetestLog? tryFromJsonString(String raw) {
    try {
      return tryFromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  factory EduMicroRetestLog.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMicroRetestLog JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMicroRetestLog &&
          other.schemaVersion == schemaVersion &&
          other.updatedAt == updatedAt &&
          _listEquals(other.attempts, attempts);

  @override
  int get hashCode => Object.hash(schemaVersion, updatedAt, Object.hashAll(attempts));
}

/// Queue builder implementing urgency scoring, duplicate-stem removal,
/// time-budget capping, and desirable-difficulty subject interleaving.
abstract final class EduMicroRetestQueue {
  /// Builds an ordered, time-boxed micro-retest flash queue from [items].
  ///
  /// - Deduplicates identical or whitespace/punctuation-variant stems, keeping
  ///   the highest-priority candidate.
  /// - Prioritizes by overdue urgency, past mistake density, mastery gap, and
  ///   optional [focusSubject].
  /// - Interleaves subjects so adjacent cards avoid repeating the same subject
  ///   whenever another subject has an eligible item within [timeBudget].
  /// - Enforces both [maxItems] and `sum(estimatedSeconds) <= timeBudget.inSeconds`.
  static List<EduMicroRetestItem> buildQueue(
    List<EduMicroRetestItem> items, {
    int maxItems = 6,
    Duration timeBudget = eduDefaultMicroRetestBudget,
    String? focusSubject,
    DateTime? now,
  }) {
    if (items.isEmpty || maxItems <= 0 || timeBudget.inSeconds <= 0) {
      return const <EduMicroRetestItem>[];
    }

    final clock = (now ?? DateTime.now()).toUtc();
    final budgetSeconds = timeBudget.inSeconds;

    // 1. Score and deduplicate by normalized stem key (and id).
    final bestByStem = <String, _ScoredCandidate>{};
    final seenIds = <String>{};
    for (final item in items) {
      final trimmedId = item.id.trim();
      final stemKey = item.normalizedStemKey;
      if (trimmedId.isEmpty || stemKey.isEmpty) continue;
      if (!seenIds.add(trimmedId)) continue;

      final candidate = _ScoredCandidate(
        item: item,
        score: item.urgencyScore(clock, focusSubject: focusSubject),
      );
      final existing = bestByStem[stemKey];
      if (existing == null || _compareCandidates(candidate, existing) < 0) {
        bestByStem[stemKey] = candidate;
      }
    }

    if (bestByStem.isEmpty) return const <EduMicroRetestItem>[];

    // 2. Group into subject queues sorted by descending urgency.
    final pool = bestByStem.values.toList()..sort(_compareCandidates);

    // 3. Greedy interleaved selection respecting timeBudget and maxItems.
    final selected = <EduMicroRetestItem>[];
    var remainingSeconds = budgetSeconds;
    String? lastSubject;

    while (selected.length < maxItems && pool.isNotEmpty) {
      final fittingIndices = <int>[];
      for (var i = 0; i < pool.length; i++) {
        if (pool[i].item.estimatedSeconds <= remainingSeconds) {
          fittingIndices.add(i);
        }
      }
      if (fittingIndices.isEmpty) break;

      // Prefer highest-urgency fitting item from a DIFFERENT subject than lastSubject.
      int? chosenIndex;
      if (lastSubject != null) {
        for (final idx in fittingIndices) {
          if (pool[idx].item.normalizedSubject != lastSubject) {
            chosenIndex = idx;
            break;
          }
        }
      }
      chosenIndex ??= fittingIndices.first;

      final chosen = pool.removeAt(chosenIndex);
      selected.add(chosen.item);
      remainingSeconds -= chosen.item.estimatedSeconds;
      lastSubject = chosen.item.normalizedSubject;
    }

    return List<EduMicroRetestItem>.unmodifiable(selected);
  }
}

/// Top-level convenience alias for [EduMicroRetestQueue.buildQueue].
List<EduMicroRetestItem> buildQueue(
  List<EduMicroRetestItem> items, {
  int maxItems = 6,
  Duration timeBudget = eduDefaultMicroRetestBudget,
  String? focusSubject,
  DateTime? now,
}) => EduMicroRetestQueue.buildQueue(
  items,
  maxItems: maxItems,
  timeBudget: timeBudget,
  focusSubject: focusSubject,
  now: now,
);

final RegExp _kExpectedChoiceKeyRe = RegExp(r'^[A-H]$');
final RegExp _kStudentChoiceInputRe = RegExp(
  r'^(?:选(?:项|择)?\s*)?[（(【\[]?\s*([A-H])\s*[）)】\]]?$',
  caseSensitive: false,
);
final RegExp _kAnswerPrefixRe = RegExp(r'^(?:答案?|ans(?:wer)?)\s*[:：]\s*', caseSensitive: false);
final RegExp _kChoiceOrBoolTrailingPuncRe = RegExp(r'[。．.!！]+$');
final RegExp _kTruthTrueRe = RegExp(r'^(?:正确|对|√|✓|true|是)$', caseSensitive: false);
final RegExp _kTruthFalseRe = RegExp(r'^(?:错误|错|×|✗|false|否)$', caseSensitive: false);

// Restrict choice-key detection to uppercase single letters `A`–`H` so
// lowercase math constants such as Euler's `e` continue using EduMathVerifier.
String? _parseExpectedChoiceKey(String candidate) {
  final cleaned = _toHalfWidth(candidate).trim().replaceFirst(_kChoiceOrBoolTrailingPuncRe, '').trim();
  return _kExpectedChoiceKeyRe.hasMatch(cleaned) ? cleaned : null;
}

String? _parseStudentChoiceKey(String rawStudent) {
  var cleaned = _toHalfWidth(rawStudent).trim();
  cleaned = cleaned.replaceFirst(_kAnswerPrefixRe, '');
  cleaned = cleaned.replaceFirst(_kChoiceOrBoolTrailingPuncRe, '').trim();
  final match = _kStudentChoiceInputRe.firstMatch(cleaned);
  return match?.group(1)?.toUpperCase();
}

bool? _parseTruthAnswer(String input) {
  var cleaned = _toHalfWidth(input).trim();
  cleaned = cleaned.replaceFirst(_kAnswerPrefixRe, '');
  cleaned = cleaned.replaceFirst(_kChoiceOrBoolTrailingPuncRe, '').trim();
  if (_kTruthTrueRe.hasMatch(cleaned)) return true;
  if (_kTruthFalseRe.hasMatch(cleaned)) return false;
  return null;
}

/// Verifies [studentAnswer] against [expectedAnswer] (and optional
/// [acceptedAliases]) locally using objective choice/boolean normalization,
/// [EduMathVerifier.checkEquivalence], and normalized text fallback.
EduAnswerVerification verifyMicroRetestAnswer(
  String? expectedAnswer,
  String studentAnswer, {
  List<String> acceptedAliases = const [],
}) {
  final rawStudent = studentAnswer.trim();
  if (rawStudent.isEmpty) {
    return const EduAnswerVerification(isCorrect: false, method: EduAnswerMatchMethod.empty, detail: '尚未输入作答内容');
  }

  final candidates = <String>[
    if (expectedAnswer != null && expectedAnswer.trim().isNotEmpty) expectedAnswer.trim(),
    for (final alias in acceptedAliases)
      if (alias.trim().isNotEmpty) alias.trim(),
  ];

  if (candidates.isEmpty) {
    return const EduAnswerVerification(
      isCorrect: null,
      method: EduAnswerMatchMethod.manualSelfCheck,
      detail: '开放题型无唯一数值答案，请对照参考要点自核',
    );
  }

  var sawMathMismatch = false;

  for (final candidate in candidates) {
    final expectedChoice = _parseExpectedChoiceKey(candidate);
    if (expectedChoice != null) {
      final givenChoice = _parseStudentChoiceKey(rawStudent);
      if (givenChoice != null && givenChoice == expectedChoice) {
        return const EduAnswerVerification(
          isCorrect: true,
          method: EduAnswerMatchMethod.normalizedText,
          detail: '选项匹配通过',
        );
      }
      continue;
    }

    final expectedBool = _parseTruthAnswer(candidate);
    if (expectedBool != null) {
      final givenBool = _parseTruthAnswer(rawStudent);
      if (givenBool != null && givenBool == expectedBool) {
        return const EduAnswerVerification(
          isCorrect: true,
          method: EduAnswerMatchMethod.normalizedText,
          detail: '判断结果匹配通过',
        );
      }
      continue;
    }

    final normMathExp = _preprocessMathInput(candidate);
    var normMathAct = _preprocessMathInput(rawStudent);

    // If expected has no '=' and student wrote e.g. 'x = 2' or '答：2', extract rhs.
    if (!normMathExp.contains('=')) {
      final stripped = _stripSingleVariableAssignment(normMathAct);
      if (stripped != null) {
        normMathAct = stripped;
      }
    }

    final mathCheck = EduMathVerifier.checkEquivalence(normMathExp, normMathAct);
    if (mathCheck.equivalent == true) {
      return EduAnswerVerification(
        isCorrect: true,
        method: EduAnswerMatchMethod.mathEquivalence,
        detail: mathCheck.exactRational ? '精确数值等价匹配' : '数学代数等价验证通过',
        exactRational: mathCheck.exactRational,
      );
    }
    if (mathCheck.equivalent == false) {
      sawMathMismatch = true;
      continue;
    }

    // Fallback: normalized text comparison for non-mathematical items.
    if (_normalizePlainAnswer(candidate) == _normalizePlainAnswer(rawStudent)) {
      return const EduAnswerVerification(
        isCorrect: true,
        method: EduAnswerMatchMethod.normalizedText,
        detail: '规范化文本匹配通过',
      );
    }
  }

  if (sawMathMismatch) {
    // The verifier's diagnostic can contain the expected value, including a private alias.
    return const EduAnswerVerification(
      isCorrect: false,
      method: EduAnswerMatchMethod.mathEquivalence,
      detail: '数学表达式不等价',
    );
  }

  return const EduAnswerVerification(isCorrect: false, method: EduAnswerMatchMethod.normalizedText, detail: '与参考答案不一致');
}

/// Optional authoritative grader overriding [verifyMicroRetestAnswer] for a session.
typedef EduMicroRetestVerifier = EduAnswerVerification Function(EduMicroRetestItem item, String studentAnswer);

/// Pure-Dart state machine driving one 3-minute closed-book micro-retest run.
///
/// Enforces two strict learning invariants:
/// 1. **Anti-Self-Deception**: once feedback or [revealAnswer] exposes the current
///    item, that item can never record [EduRetestOutcome.independentPass], even
///    if the student subsequently enters the exact right answer.
/// 2. **Mandatory Root-Cause Tagging**: missed or revealed items require one of
///    the 5 [EduMistakeCategory] tags before [commitCurrentItem] can advance.
final class EduMicroRetestSession {
  /// Pass [previousRun] only when rebuilding the queue in the same conversation.
  /// Only exposure follows a card across runs, never its answer, rating or score.
  EduMicroRetestSession({
    required List<EduMicroRetestItem> queue,
    this.timeBudget = eduDefaultMicroRetestBudget,
    DateTime? startedAt,
    EduMicroRetestSession? previousRun,
    this.verifyAnswer,
  }) : queue = List<EduMicroRetestItem>.unmodifiable(queue),
       startedAt = (startedAt ?? DateTime.now()).toUtc(),
       _revealedItemIds = {...?previousRun?._revealedItemIds},
       _revealedStemKeys = {...?previousRun?._revealedStemKeys} {
    _resetCurrentCard();
  }

  /// Convenience factory that builds the interleaved, time-boxed queue from
  /// [pool] and immediately starts a session.
  factory EduMicroRetestSession.fromPool(
    List<EduMicroRetestItem> pool, {
    int maxItems = 6,
    Duration timeBudget = eduDefaultMicroRetestBudget,
    String? focusSubject,
    DateTime? now,
    EduMicroRetestVerifier? verifyAnswer,
  }) {
    final clock = (now ?? DateTime.now()).toUtc();
    return EduMicroRetestSession(
      queue: EduMicroRetestQueue.buildQueue(
        pool,
        maxItems: maxItems,
        timeBudget: timeBudget,
        focusSubject: focusSubject,
        now: clock,
      ),
      timeBudget: timeBudget,
      startedAt: clock,
      verifyAnswer: verifyAnswer,
    );
  }

  final List<EduMicroRetestItem> queue;
  final Duration timeBudget;
  final DateTime startedAt;

  final List<EduMicroRetestAttempt> _attempts = <EduMicroRetestAttempt>[];
  int _currentIndex = 0;

  final Set<String> _revealedItemIds;
  final Set<String> _revealedStemKeys;
  final EduMicroRetestVerifier? verifyAnswer;
  bool _currentAnswerRevealed = false;
  String _currentSubmittedAnswer = '';
  EduAnswerVerification? _currentVerification;
  EduRetestOutcome? _currentPendingOutcome;
  EduMistakeCategory? _selectedMistakeCategory;
  EduRecallRating? _selectedRecallRating;

  List<EduMicroRetestAttempt> get attempts => List<EduMicroRetestAttempt>.unmodifiable(_attempts);

  int get totalItems => queue.length;

  int get currentIndex => _currentIndex;

  /// 1-based display number (`1..totalItems`, or `0` when empty).
  int get displayIndex => queue.isEmpty ? 0 : math.min(_currentIndex + 1, queue.length);

  bool get isCompleted => queue.isEmpty || _currentIndex >= queue.length;

  bool get isLastItem => !isCompleted && _currentIndex == queue.length - 1;

  EduMicroRetestItem? get currentItem => isCompleted ? null : queue[_currentIndex];

  bool get currentAnswerRevealed => _currentAnswerRevealed;

  String get currentSubmittedAnswer => _currentSubmittedAnswer;

  EduAnswerVerification? get currentVerification => _currentVerification;

  EduRetestOutcome? get currentPendingOutcome => _currentPendingOutcome;

  EduMistakeCategory? get selectedMistakeCategory => _selectedMistakeCategory;

  EduRecallRating? get selectedRecallRating => _selectedRecallRating;

  bool get hasSubmittedOrRevealed => _currentPendingOutcome != null;

  bool get isCurrentIndependentPass =>
      _currentPendingOutcome == EduRetestOutcome.independentPass && !currentAnswerRevealed;

  bool get requiresMistakeTag =>
      _currentPendingOutcome != null &&
      _currentPendingOutcome != EduRetestOutcome.independentPass &&
      _currentPendingOutcome != EduRetestOutcome.skipped;

  bool get canCommitCurrent =>
      !isCompleted && _currentPendingOutcome != null && (!requiresMistakeTag || _selectedMistakeCategory != null);

  int get totalElapsedSeconds => _attempts.fold<int>(0, (sum, a) => sum + a.elapsedSeconds);

  /// Evaluates [studentAnswer] for [item] using the session's authoritative
  /// grader without mutating session state.
  EduAnswerVerification evaluateAnswer(EduMicroRetestItem item, String studentAnswer) =>
      verifyAnswer?.call(item, studentAnswer) ??
      verifyMicroRetestAnswer(item.expectedAnswer, studentAnswer, acceptedAliases: item.acceptedAliases);

  /// Submits [studentAnswer] for local verification on the current item.
  ///
  /// If feedback or [revealAnswer] already exposed the solution, even an
  /// exact/equivalent match resolves
  /// to [EduRetestOutcome.revealedMiss] with `independentPass == false`.
  EduRetestCheckOutcome submitAnswer(String studentAnswer) {
    final item = currentItem;
    if (item == null) {
      throw StateError('No active micro-retest item to submit.');
    }

    _currentSubmittedAnswer = studentAnswer.trim();
    final verification = evaluateAnswer(item, _currentSubmittedAnswer);
    _currentVerification = verification;

    if (currentAnswerRevealed) {
      _currentPendingOutcome = EduRetestOutcome.revealedMiss;
      _selectedRecallRating ??= EduRecallRating.hard;
      return EduRetestCheckOutcome(
        verification: verification,
        outcome: EduRetestOutcome.revealedMiss,
        independentPass: false,
        blockedByReveal: verification.isCorrect == true,
        requiresMistakeTag: true,
      );
    }

    if (verification.isCorrect == true) {
      _currentPendingOutcome = EduRetestOutcome.independentPass;
      _selectedMistakeCategory = null;
      _selectedRecallRating ??= EduRecallRating.solid;
      return EduRetestCheckOutcome(
        verification: verification,
        outcome: EduRetestOutcome.independentPass,
        independentPass: true,
        blockedByReveal: false,
        requiresMistakeTag: false,
      );
    }

    // Feedback ends the independent attempt even when the only answer key
    // is a hidden alias. A correct retry is guided practice.
    if (item.hasReference || item.acceptedAliases.any((alias) => alias.trim().isNotEmpty)) {
      _rememberReveal(item);
    }
    if (verification.isCorrect == false) {
      _currentPendingOutcome = EduRetestOutcome.incorrectAttempt;
      _selectedRecallRating ??= EduRecallRating.again;
      return EduRetestCheckOutcome(
        verification: verification,
        outcome: EduRetestOutcome.incorrectAttempt,
        independentPass: false,
        blockedByReveal: false,
        requiresMistakeTag: true,
      );
    }

    // Open-ended item with no expectedAnswer: reveal solution for honest self-review
    // and require mistake tagging unless the student explicitly confirms recall.
    _currentPendingOutcome = EduRetestOutcome.selfReviewMiss;
    _selectedRecallRating ??= EduRecallRating.hard;
    return EduRetestCheckOutcome(
      verification: verification,
      outcome: EduRetestOutcome.selfReviewMiss,
      independentPass: false,
      blockedByReveal: false,
      requiresMistakeTag: true,
    );
  }

  /// Irreversibly reveals the current item's answer/solution and locks out
  /// [EduRetestOutcome.independentPass] for this card.
  void revealAnswer() {
    if (isCompleted) {
      throw StateError('No active micro-retest item to reveal.');
    }
    _rememberReveal(currentItem!);
    if (_currentPendingOutcome == null || _currentPendingOutcome == EduRetestOutcome.independentPass) {
      _currentPendingOutcome = EduRetestOutcome.revealedMiss;
    }
    _selectedRecallRating ??= EduRecallRating.again;
  }

  /// Selects the root-cause mistake category for the current missed/revealed card.
  void selectMistakeCategory(EduMistakeCategory category) {
    if (isCompleted) {
      throw StateError('No active micro-retest item to tag.');
    }
    _selectedMistakeCategory = category;
  }

  /// Selects the confidence/recall rating (`再练` / `勉强` / `稳固` / `秒杀`).
  void selectRecallRating(EduRecallRating rating) {
    if (isCompleted) {
      throw StateError('No active micro-retest item to rate.');
    }
    _selectedRecallRating = rating;
  }

  /// Commits the current card's attempt and advances to the next card.
  ///
  /// Throws [StateError] if the card has not been checked/revealed yet, if a
  /// revealed card somehow attempted `independentPass`, or if a missed/revealed
  /// card has no [EduMistakeCategory] selected.
  EduMicroRetestAttempt commitCurrentItem({int elapsedSeconds = 0, String? note, DateTime? now}) {
    final item = currentItem;
    if (item == null) {
      throw StateError('Cannot commit: session is already completed.');
    }
    final outcome = _currentPendingOutcome;
    if (outcome == null) {
      throw StateError('Cannot commit before submitting an answer or revealing the solution.');
    }
    if (currentAnswerRevealed && outcome == EduRetestOutcome.independentPass) {
      throw StateError('Anti-self-deception invariant: revealed items cannot commit independentPass.');
    }
    if (requiresMistakeTag && _selectedMistakeCategory == null) {
      throw StateError('A cognitive mistake category is required before advancing on a missed or revealed item.');
    }

    final rating =
        _selectedRecallRating ??
        (outcome == EduRetestOutcome.independentPass ? EduRecallRating.solid : EduRecallRating.again);
    final masteryBefore = item.masteryScore;
    final delta = outcome == EduRetestOutcome.independentPass
        ? rating.independentMasteryDelta
        : rating.missMasteryDelta;
    final masteryAfter = (masteryBefore + delta).clamp(0.0, 1.0);

    final attempt = EduMicroRetestAttempt(
      itemId: item.id,
      subject: item.subject,
      topic: item.topic,
      prompt: item.prompt,
      studentAnswer: _currentSubmittedAnswer,
      expectedAnswer: item.expectedAnswer,
      outcome: outcome,
      revealedAnswer: currentAnswerRevealed,
      mistakeCategory: outcome == EduRetestOutcome.independentPass ? null : _selectedMistakeCategory,
      recallRating: rating,
      elapsedSeconds: math.max(0, elapsedSeconds),
      masteryBefore: masteryBefore,
      masteryAfter: masteryAfter,
      attemptedAt: (now ?? DateTime.now()).toUtc(),
      note: note,
    );

    _attempts.add(attempt);
    _advanceToNext();
    return attempt;
  }

  /// Skips the current card without claiming mastery.
  EduMicroRetestAttempt skipCurrentItem({int elapsedSeconds = 0, DateTime? now}) {
    final item = currentItem;
    if (item == null) {
      throw StateError('Cannot skip: session is already completed.');
    }
    final attempt = EduMicroRetestAttempt(
      itemId: item.id,
      subject: item.subject,
      topic: item.topic,
      prompt: item.prompt,
      studentAnswer: _currentSubmittedAnswer,
      expectedAnswer: item.expectedAnswer,
      outcome: EduRetestOutcome.skipped,
      revealedAnswer: currentAnswerRevealed,
      mistakeCategory: _selectedMistakeCategory,
      recallRating: EduRecallRating.again,
      elapsedSeconds: math.max(0, elapsedSeconds),
      masteryBefore: item.masteryScore,
      masteryAfter: item.masteryScore,
      attemptedAt: (now ?? DateTime.now()).toUtc(),
    );
    _attempts.add(attempt);
    _advanceToNext();
    return attempt;
  }

  /// Builds the summary report from all recorded attempts so far.
  EduMicroRetestSummary buildSummary({int? overrideElapsedSeconds}) => EduMicroRetestSummary(
    attempts: _attempts,
    totalQueuedItems: queue.length,
    totalElapsedSeconds: math.max(0, overrideElapsedSeconds ?? totalElapsedSeconds),
  );

  void _advanceToNext() {
    _currentIndex += 1;
    _resetCurrentCard();
  }

  void _rememberReveal(EduMicroRetestItem item) {
    _currentAnswerRevealed = true;
    final id = item.id.trim();
    final stem = item.normalizedStemKey;
    if (id.isNotEmpty) _revealedItemIds.add(id);
    if (stem.isNotEmpty) _revealedStemKeys.add(stem);
  }

  void _resetCurrentCard() {
    final item = currentItem;
    _currentAnswerRevealed = false;
    if (item != null &&
        (_revealedItemIds.contains(item.id.trim()) || _revealedStemKeys.contains(item.normalizedStemKey))) {
      // A different import can win deduplication after scores change.
      // The replacement now shows feedback too, so remember both its keys.
      _rememberReveal(item);
    }
    final revealed = currentAnswerRevealed;
    _currentSubmittedAnswer = '';
    _currentVerification = null;
    _currentPendingOutcome = revealed ? EduRetestOutcome.revealedMiss : null;
    _selectedMistakeCategory = null;
    _selectedRecallRating = revealed ? EduRecallRating.again : null;
  }
}

/// Formats seconds as tabular `MM:SS` (e.g. `02:45`).
String formatMicroRetestClock(int seconds) {
  final clamped = math.max(0, seconds);
  final mins = clamped ~/ 60;
  final secs = clamped % 60;
  return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

// ---------------------------------------------------------------------------
// Private helpers
// ---------------------------------------------------------------------------

final class _ScoredCandidate {
  const _ScoredCandidate({required this.item, required this.score});

  final EduMicroRetestItem item;
  final double score;
}

int _compareCandidates(_ScoredCandidate a, _ScoredCandidate b) {
  final scoreCmp = b.score.compareTo(a.score);
  if (scoreCmp != 0) return scoreCmp;
  final mistakeCmp = b.item.effectivePastMistakes.compareTo(a.item.effectivePastMistakes);
  if (mistakeCmp != 0) return mistakeCmp;
  final dueA = a.item.dueAt?.toUtc();
  final dueB = b.item.dueAt?.toUtc();
  if (dueA != null && dueB != null) {
    final dueCmp = dueA.compareTo(dueB);
    if (dueCmp != 0) return dueCmp;
  } else if (dueA != null) {
    return -1;
  } else if (dueB != null) {
    return 1;
  }
  return a.item.id.compareTo(b.item.id);
}

Map<String, int> _buildWeakPointHeatmap(List<EduMicroRetestAttempt> attempts) {
  final counts = <String, int>{};
  for (final attempt in attempts) {
    if (!attempt.isMiss) continue;
    final subject = attempt.subject.trim();
    final topic = attempt.topic.trim();
    final key = topic.isEmpty ? subject : '$subject · $topic';
    if (key.isEmpty) continue;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final sorted = counts.entries.toList()
    ..sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
  return {for (final entry in sorted) entry.key: entry.value};
}

String _toHalfWidth(String input) {
  final buf = StringBuffer();
  for (final unit in input.codeUnits) {
    if (unit == 0x3000) {
      buf.writeCharCode(0x20);
    } else if (unit >= 0xFF01 && unit <= 0xFF5E) {
      buf.writeCharCode(unit - 0xFEE0);
    } else {
      buf.writeCharCode(unit);
    }
  }
  return buf.toString();
}

String _stripOuterMathDelimiters(String input) {
  var s = input.trim();
  if (s.startsWith(r'$$') && s.endsWith(r'$$') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  } else if (s.startsWith(r'$') && s.endsWith(r'$') && s.length > 2) {
    s = s.substring(1, s.length - 1).trim();
  } else if (s.startsWith(r'\(') && s.endsWith(r'\)') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  } else if (s.startsWith(r'\[') && s.endsWith(r'\]') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  }
  return s;
}

String _preprocessMathInput(String input) {
  var s = _stripOuterMathDelimiters(_toHalfWidth(input));
  s = s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll('×', '*')
      .replaceAll('·', '*')
      .replaceAll('⋅', '*')
      .replaceAll('÷', '/')
      .replaceAll('²', '^2')
      .replaceAll('³', '^3')
      .replaceAll('⁴', '^4');
  // Strip benign Chinese answer prefixes like "答：" or "答案:" and trailing
  // Chinese sentence periods while leaving `!` intact for factorials (`5!`).
  s = s.replaceFirst(_kAnswerPrefixRe, '').replaceFirst(RegExp(r'。+$'), '');
  return s.trim();
}

String? _stripSingleVariableAssignment(String input) {
  final match = RegExp(r'^[a-zA-Z]\s*=\s*(.+)$').firstMatch(input.trim());
  if (match == null) return null;
  final rhs = match.group(1)?.trim();
  if (rhs == null || rhs.isEmpty || rhs.contains('=')) return null;
  return rhs;
}

String _normalizePlainAnswer(String input) {
  var s = _stripOuterMathDelimiters(_toHalfWidth(input)).toLowerCase();
  s = s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll(RegExp(r'[\s\u3000]+'), '')
      // A trailing ! can be a factorial when the math parser abstains.
      .replaceAll(RegExp(r'[。．\.，,；;？?：:]+$'), '');
  return s;
}

String _normalizeKeyText(String input) => _toHalfWidth(input).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String _normalizeStemFingerprint(String input) {
  var s = _toHalfWidth(input).toLowerCase();
  s = s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll(RegExp(r'[\s\u3000]+'), '')
      // Internal separators distinguish coordinates, ratios and intervals.
      // Keep exclamation marks even at the end: they may denote factorials.
      .replaceAll(RegExp(r'[。，,；;：:？?、.]+$'), '');
  return s;
}

String _clipOneLine(String text, int maxChars) {
  final single = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (single.length <= maxChars) return single;
  return '${single.substring(0, maxChars).trimRight()}…';
}

String? _nonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  return s.isEmpty ? null : s;
}

int? _parseNonNegativeInt(Object? raw) {
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num && raw.isFinite && raw >= 0) return raw.round();
  if (raw is String) {
    final parsed = int.tryParse(raw.trim());
    return parsed != null && parsed >= 0 ? parsed : null;
  }
  return null;
}

DateTime? _parseUtcDateTime(Object? raw) {
  if (raw is! String) return null;
  return DateTime.tryParse(raw.trim())?.toUtc();
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}
