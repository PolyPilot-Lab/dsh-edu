// Offline atomic disk store for persisted FSRS-5 memory records, repeat-slip
// escalation tracking, and anti-self-deception review guardrails.
// Kept pure Dart (zero lib/ui/ imports) to obey test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:path_provider/path_provider.dart' show getApplicationSupportDirectory;

import 'edu_bookshelf_store.dart' show EduPersistenceQueue;
import 'edu_fsrs_scheduler.dart';

/// Current persisted schema version for [EduFsrsStoreSnapshot].
const int eduFsrsStoreSchemaVersion = 1;

/// Consecutive/accumulated wrong count that escalates a concept to repeat-slip.
const int eduFsrsRepeatSlipThreshold = 2;

/// Number of distinct fresh variants that must pass independently (zero assist,
/// zero peek) to clear a repeat-slip escalation.
const int eduFsrsRepeatSlipClearVariants = 2;

final _isoDatePrefixRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:$|[T ])');

/// Learning surface that generated a persisted FSRS-5 review event.
enum EduFsrsSourceKind {
  closedBook('closed_book', '闭卷练习'),
  microRetest('micro_retest', '90秒保鲜'),
  mockExam('mock_exam', '模考卷'),
  feynman('feynman', '费曼讲题');

  const EduFsrsSourceKind(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static EduFsrsSourceKind? tryParse(Object? raw) {
    if (raw is EduFsrsSourceKind) return raw;
    if (raw is! String) return null;
    final token = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireValue == token || value.name.toLowerCase() == token) {
        return value;
      }
    }
    return null;
  }
}

/// Persisted FSRS-5 state and repeat-slip audit record for a single concept or item.
final class EduFsrsRecord {
  EduFsrsRecord({
    required this.key,
    required this.subject,
    required this.title,
    required this.stability,
    required this.difficulty,
    this.reps = 0,
    this.lapses = 0,
    this.lastReviewedAt,
    this.lastRating,
    Map<String, int> mistakeCounts = const {},
    this.recentWrongs = 0,
    List<String> settledFreshQuestionIds = const [],
    this.repeatSlipEscalated = false,
    this.sourceKind = EduFsrsSourceKind.closedBook,
    this.everAssisted = false,
    this.lastReviewWasAssisted = false,
    this.independentPassCount = 0,
  }) : mistakeCounts = Map<String, int>.unmodifiable(
         Map<String, int>.fromEntries(
           mistakeCounts.entries.where((e) => e.key.trim().isNotEmpty && e.value > 0),
         ),
       ),
       settledFreshQuestionIds = List<String>.unmodifiable(
         _sanitizeFreshIds(settledFreshQuestionIds, itemKey: key),
       );

  /// Creates an unreviewed record with default FSRS-5 baseline difficulty.
  factory EduFsrsRecord.initial({
    required String key,
    required String subject,
    required String title,
    EduFsrsSourceKind sourceKind = EduFsrsSourceKind.closedBook,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) => EduFsrsRecord(
    key: key.trim(),
    subject: subject.trim().isEmpty ? '未分科' : subject.trim(),
    title: title.trim().isEmpty ? key.trim() : title.trim(),
    stability: 0.0,
    difficulty: scheduler.initialDifficulty(EduFsrsRating.good),
    sourceKind: sourceKind,
  );

  /// Creates a record seeded from an existing [EduFsrsCardState].
  factory EduFsrsRecord.fromCardState(
    EduFsrsCardState card, {
    EduFsrsSourceKind sourceKind = EduFsrsSourceKind.closedBook,
    bool everAssisted = false,
    bool lastReviewWasAssisted = false,
    int independentPassCount = 0,
  }) => EduFsrsRecord(
    key: card.key,
    subject: card.subject,
    title: card.title,
    stability: card.stabilityDays,
    difficulty: card.difficulty,
    reps: card.reps,
    lapses: card.lapses,
    lastReviewedAt: card.lastReviewedAt,
    lastRating: card.lastRating,
    sourceKind: sourceKind,
    everAssisted: everAssisted,
    lastReviewWasAssisted: lastReviewWasAssisted,
    independentPassCount: independentPassCount,
  );

  final String key;
  final String subject;
  final String title;

  /// FSRS-5 memory stability `S` in days (`R(S, S) = 0.9`).
  final double stability;

  /// FSRS-5 memory difficulty `D ∈ [1.0, 10.0]`.
  final double difficulty;

  final int reps;
  final int lapses;
  final DateTime? lastReviewedAt;
  final EduFsrsRating? lastRating;

  /// Cumulative mistake counts grouped by taxonomy key or diagnostic tag.
  final Map<String, int> mistakeCounts;

  /// Recent misses/lapses contributing toward repeat-slip escalation.
  final int recentWrongs;

  /// Distinct fresh variant question IDs passed independently without assist or
  /// peek while settling a repeat-slip escalation.
  final List<String> settledFreshQuestionIds;

  /// True once `recentWrongs >= 2`, cleared only after 2 distinct fresh
  /// variants pass independently without assist or peek.
  final bool repeatSlipEscalated;

  final EduFsrsSourceKind sourceKind;

  /// True if any historical review of this item involved hint/assist or peeking.
  final bool everAssisted;

  /// True when the latest recorded review used hint/assist or peeking.
  final bool lastReviewWasAssisted;

  /// Total unassisted, non-peeked passing reviews recorded for this item.
  final int independentPassCount;

  bool get isReviewed => reps > 0 && lastReviewedAt != null && stability > 0.0;

  /// Honest closed-book pass check: never true while escalated, lapsed, or
  /// when the latest attempt relied on assist/peek.
  bool get isCurrentlyIndependentPass =>
      !repeatSlipEscalated &&
      !lastReviewWasAssisted &&
      independentPassCount > 0 &&
      lastRating != null &&
      lastRating != EduFsrsRating.again;

  /// Honest non-mastery check: item was only touched via assist/peek with zero
  /// independent closed-book passes (and is not currently lapsed/escalated).
  bool get isViewedOrAssistedOnly =>
      !repeatSlipEscalated &&
      independentPassCount == 0 &&
      lastRating != EduFsrsRating.again &&
      (everAssisted || lastReviewWasAssisted);

  /// Distinct fresh variants still needed to clear repeat-slip escalation.
  int get remainingFreshVariantsToClear =>
      repeatSlipEscalated ? math.max(0, eduFsrsRepeatSlipClearVariants - settledFreshQuestionIds.length) : 0;

  int get totalMistakes => mistakeCounts.values.fold<int>(0, (sum, count) => sum + count);

  EduFsrsCardState toCardState({String? subjectOverride}) => EduFsrsCardState(
    key: key,
    subject: (subjectOverride != null && subjectOverride.trim().isNotEmpty) ? subjectOverride.trim() : subject,
    title: title,
    stabilityDays: stability,
    difficulty: difficulty,
    reps: reps,
    lapses: lapses,
    lastReviewedAt: lastReviewedAt,
    lastRating: lastRating,
  );

  /// Applies one review event with FSRS-5 scheduling, anti-self-deception
  /// rating cap (`assisted`/`peeked` -> max `hard`), and cross-lesson
  /// repeat-slip escalation / 2-fresh-variant clearance rules.
  EduFsrsRecordReviewOutcome applyReview({
    required EduFsrsRating rating,
    required DateTime now,
    EduFsrsSourceKind? sourceKind,
    bool assisted = false,
    bool peeked = false,
    String? freshQuestionId,
    String? mistakeTag,
    double desiredRetention = EduFsrsScheduler.defaultDesiredRetention,
    EduFsrsScheduler scheduler = const EduFsrsScheduler(),
  }) {
    final wasAssisted = assisted || peeked;
    final cleanFreshId = freshQuestionId?.trim() ?? '';
    final isDistinctFreshVariant = cleanFreshId.isNotEmpty && cleanFreshId != key.trim();
    final blockedSameKeyAfterAssist =
        !wasAssisted &&
        rating != EduFsrsRating.again &&
        (lastReviewWasAssisted || (everAssisted && independentPassCount == 0)) &&
        !isDistinctFreshVariant;
    final effectiveRating =
        ((wasAssisted || blockedSameKeyAfterAssist) &&
                (rating == EduFsrsRating.good || rating == EduFsrsRating.easy))
            ? EduFsrsRating.hard
            : rating;
    final safeDesiredRetention = desiredRetention.isFinite
        ? desiredRetention
        : EduFsrsScheduler.defaultDesiredRetention;

    final reviewResult = scheduler.review(
      toCardState(),
      effectiveRating,
      now: now,
      desiredRetention: safeDesiredRetention,
    );

    final nextMistakes = Map<String, int>.of(mistakeCounts);
    final cleanTag = mistakeTag?.trim() ?? '';
    if (cleanTag.isNotEmpty) {
      nextMistakes[cleanTag] = (nextMistakes[cleanTag] ?? 0) + 1;
    }

    late final int nextRecentWrongs;
    late final bool nextEscalated;
    late final List<String> nextSettled;
    late final int nextIndependentPasses;
    late final bool nextLastReviewWasAssisted;

    if (effectiveRating == EduFsrsRating.again) {
      nextRecentWrongs = recentWrongs + 1;
      nextEscalated = repeatSlipEscalated || nextRecentWrongs >= eduFsrsRepeatSlipThreshold;
      // A wrong attempt resets the consecutive independent fresh-variant streak.
      nextSettled = const <String>[];
      nextIndependentPasses = independentPassCount;
      nextLastReviewWasAssisted = wasAssisted;
    } else if (wasAssisted || blockedSameKeyAfterAssist) {
      // Assisted/peeked attempts (and same-key retries after an assisted/viewed
      // attempt without a structurally distinct fresh variant) never earn
      // independent-pass or fresh-variant credit.
      nextRecentWrongs = recentWrongs;
      nextEscalated = repeatSlipEscalated;
      nextSettled = settledFreshQuestionIds;
      nextIndependentPasses = independentPassCount;
      nextLastReviewWasAssisted = true;
    } else {
      nextIndependentPasses = independentPassCount + 1;
      nextLastReviewWasAssisted = false;
      if (repeatSlipEscalated) {
        final updatedSettled = <String>[
          ...settledFreshQuestionIds,
          if (isDistinctFreshVariant && !settledFreshQuestionIds.contains(cleanFreshId)) cleanFreshId,
        ];
        nextSettled = updatedSettled;
        if (updatedSettled.length >= eduFsrsRepeatSlipClearVariants) {
          nextEscalated = false;
          nextRecentWrongs = 0;
        } else {
          nextEscalated = true;
          nextRecentWrongs = recentWrongs;
        }
      } else {
        nextEscalated = false;
        nextSettled = settledFreshQuestionIds;
        // A clean unassisted good/easy pass resets a single isolated prior slip.
        nextRecentWrongs =
            (effectiveRating == EduFsrsRating.good || effectiveRating == EduFsrsRating.easy) ? 0 : recentWrongs;
      }
    }

    final updatedRecord = EduFsrsRecord(
      key: key,
      subject: subject,
      title: title,
      stability: reviewResult.card.stabilityDays,
      difficulty: reviewResult.card.difficulty,
      reps: reviewResult.card.reps,
      lapses: reviewResult.card.lapses,
      lastReviewedAt: reviewResult.card.lastReviewedAt,
      lastRating: reviewResult.card.lastRating,
      mistakeCounts: nextMistakes,
      recentWrongs: nextRecentWrongs,
      settledFreshQuestionIds: nextSettled,
      repeatSlipEscalated: nextEscalated,
      sourceKind: sourceKind ?? this.sourceKind,
      everAssisted: everAssisted || wasAssisted,
      lastReviewWasAssisted: nextLastReviewWasAssisted,
      independentPassCount: nextIndependentPasses,
    );

    return EduFsrsRecordReviewOutcome(
      record: updatedRecord,
      review: reviewResult,
      effectiveRating: effectiveRating,
      ratingWasCapped: effectiveRating != rating,
      triggeredEscalation: !repeatSlipEscalated && nextEscalated,
      clearedEscalation: repeatSlipEscalated && !nextEscalated,
    );
  }

  EduFsrsRecord copyWith({
    String? key,
    String? subject,
    String? title,
    double? stability,
    double? difficulty,
    int? reps,
    int? lapses,
    DateTime? lastReviewedAt,
    bool clearLastReviewedAt = false,
    EduFsrsRating? lastRating,
    bool clearLastRating = false,
    Map<String, int>? mistakeCounts,
    int? recentWrongs,
    List<String>? settledFreshQuestionIds,
    bool? repeatSlipEscalated,
    EduFsrsSourceKind? sourceKind,
    bool? everAssisted,
    bool? lastReviewWasAssisted,
    int? independentPassCount,
  }) => EduFsrsRecord(
    key: key ?? this.key,
    subject: subject ?? this.subject,
    title: title ?? this.title,
    stability: stability ?? this.stability,
    difficulty: difficulty ?? this.difficulty,
    reps: reps ?? this.reps,
    lapses: lapses ?? this.lapses,
    lastReviewedAt: clearLastReviewedAt ? null : (lastReviewedAt ?? this.lastReviewedAt),
    lastRating: clearLastRating ? null : (lastRating ?? this.lastRating),
    mistakeCounts: mistakeCounts ?? this.mistakeCounts,
    recentWrongs: recentWrongs ?? this.recentWrongs,
    settledFreshQuestionIds: settledFreshQuestionIds ?? this.settledFreshQuestionIds,
    repeatSlipEscalated: repeatSlipEscalated ?? this.repeatSlipEscalated,
    sourceKind: sourceKind ?? this.sourceKind,
    everAssisted: everAssisted ?? this.everAssisted,
    lastReviewWasAssisted: lastReviewWasAssisted ?? this.lastReviewWasAssisted,
    independentPassCount: independentPassCount ?? this.independentPassCount,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'subject': subject,
    'title': title,
    'stability': stability,
    'difficulty': difficulty,
    'reps': reps,
    'lapses': lapses,
    if (lastReviewedAt != null) 'lastReviewedAt': lastReviewedAt!.toUtc().toIso8601String(),
    if (lastRating != null) 'lastRating': lastRating!.wireValue,
    if (mistakeCounts.isNotEmpty) 'mistakeCounts': mistakeCounts,
    'recentWrongs': recentWrongs,
    if (settledFreshQuestionIds.isNotEmpty) 'settledFreshQuestionIds': settledFreshQuestionIds,
    'repeatSlipEscalated': repeatSlipEscalated,
    'sourceKind': sourceKind.wireValue,
    'everAssisted': everAssisted,
    'lastReviewWasAssisted': lastReviewWasAssisted,
    'independentPassCount': independentPassCount,
  };

  /// Parses [raw] into an [EduFsrsRecord], returning `null` if malformed.
  static EduFsrsRecord? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawKey = raw['key'];
    final rawSubject = raw['subject'];
    final rawTitle = raw['title'];
    final rawStability = raw['stability'] ?? raw['stabilityDays'];
    final rawDifficulty = raw['difficulty'];
    if (rawKey is! String || rawKey.trim().isEmpty) return null;
    if (rawSubject is! String || rawTitle is! String) return null;
    if (rawStability is! num || !rawStability.isFinite || rawStability < 0) return null;
    if (rawDifficulty is! num || !rawDifficulty.isFinite) return null;

    final reps = _parseNonNegInt(raw['reps'], defaultValue: 0);
    final lapses = _parseNonNegInt(raw['lapses'], defaultValue: 0);
    final recentWrongs = _parseNonNegInt(raw['recentWrongs'], defaultValue: 0);
    final independentPassCount = _parseNonNegInt(raw['independentPassCount'], defaultValue: 0);
    if (reps == null || lapses == null || recentWrongs == null || independentPassCount == null) {
      return null;
    }

    final rawReviewedAt = raw['lastReviewedAt'];
    DateTime? lastReviewedAt;
    if (rawReviewedAt != null) {
      if (rawReviewedAt is! String) return null;
      lastReviewedAt = DateTime.tryParse(rawReviewedAt)?.toUtc();
      if (lastReviewedAt == null) return null;
    }

    final rawRating = raw['lastRating'];
    EduFsrsRating? lastRating;
    if (rawRating != null) {
      lastRating = EduFsrsRating.tryParse(rawRating);
      if (lastRating == null) return null;
    }

    final mistakes = <String, int>{};
    if (raw['mistakeCounts'] case final Map rawMistakes) {
      for (final entry in rawMistakes.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && k.trim().isNotEmpty && v is num && v.isFinite && v.floor() > 0) {
          mistakes[k.trim()] = v.floor();
        }
      }
    }

    final settled = <String>[];
    if (raw['settledFreshQuestionIds'] case final List rawSettled) {
      for (final entry in rawSettled) {
        if (entry is String) settled.add(entry);
      }
    }

    final cleanKey = rawKey.trim();
    final sourceKind = EduFsrsSourceKind.tryParse(raw['sourceKind']) ?? EduFsrsSourceKind.closedBook;
    final everAssisted = raw['everAssisted'] == true;
    final lastReviewWasAssisted = raw['lastReviewWasAssisted'] == true;

    return EduFsrsRecord(
      key: cleanKey,
      subject: rawSubject.trim().isEmpty ? '未分科' : rawSubject.trim(),
      title: rawTitle.trim().isEmpty ? cleanKey : rawTitle.trim(),
      stability: rawStability.toDouble().clamp(0.0, EduFsrsScheduler.maxStabilityDays),
      difficulty: rawDifficulty.toDouble().clamp(EduFsrsScheduler.minDifficulty, EduFsrsScheduler.maxDifficulty),
      reps: reps,
      lapses: lapses,
      lastReviewedAt: lastReviewedAt,
      lastRating: lastRating,
      mistakeCounts: mistakes,
      recentWrongs: recentWrongs,
      settledFreshQuestionIds: settled,
      repeatSlipEscalated: raw['repeatSlipEscalated'] == true,
      sourceKind: sourceKind,
      everAssisted: everAssisted || lastReviewWasAssisted,
      lastReviewWasAssisted: lastReviewWasAssisted,
      independentPassCount: independentPassCount,
    );
  }

  factory EduFsrsRecord.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduFsrsRecord JSON');
    }
    return parsed;
  }

  static List<String> _sanitizeFreshIds(List<String> raw, {required String itemKey}) {
    final trimmedKey = itemKey.trim();
    final out = <String>[];
    final seen = <String>{};
    for (final id in raw) {
      final clean = id.trim();
      if (clean.isEmpty || clean == trimmedKey) continue;
      if (seen.add(clean)) out.add(clean);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFsrsRecord &&
          other.key == key &&
          other.subject == subject &&
          other.title == title &&
          other.stability == stability &&
          other.difficulty == difficulty &&
          other.reps == reps &&
          other.lapses == lapses &&
          other.lastReviewedAt?.toUtc() == lastReviewedAt?.toUtc() &&
          other.lastRating == lastRating &&
          _mapEquals(other.mistakeCounts, mistakeCounts) &&
          other.recentWrongs == recentWrongs &&
          _listEquals(other.settledFreshQuestionIds, settledFreshQuestionIds) &&
          other.repeatSlipEscalated == repeatSlipEscalated &&
          other.sourceKind == sourceKind &&
          other.everAssisted == everAssisted &&
          other.lastReviewWasAssisted == lastReviewWasAssisted &&
          other.independentPassCount == independentPassCount;

  @override
  int get hashCode => Object.hash(
    key,
    subject,
    title,
    stability,
    difficulty,
    reps,
    lapses,
    lastReviewedAt?.toUtc(),
    lastRating,
    Object.hashAllUnordered(mistakeCounts.entries.map((e) => Object.hash(e.key, e.value))),
    recentWrongs,
    Object.hashAll(settledFreshQuestionIds),
    repeatSlipEscalated,
    sourceKind,
    everAssisted,
    lastReviewWasAssisted,
    independentPassCount,
  );

  @override
  String toString() =>
      'EduFsrsRecord(key: $key, S: ${stability.toStringAsFixed(2)}d, D: ${difficulty.toStringAsFixed(2)}, '
      'reps: $reps, lapses: $lapses, escalated: $repeatSlipEscalated, '
      'settled: ${settledFreshQuestionIds.length}/$eduFsrsRepeatSlipClearVariants)';
}

/// Outcome of applying one review event to an [EduFsrsRecord].
final class EduFsrsRecordReviewOutcome {
  const EduFsrsRecordReviewOutcome({
    required this.record,
    required this.review,
    required this.effectiveRating,
    required this.ratingWasCapped,
    required this.triggeredEscalation,
    required this.clearedEscalation,
  });

  final EduFsrsRecord record;
  final EduFsrsReviewResult review;
  final EduFsrsRating effectiveRating;
  final bool ratingWasCapped;
  final bool triggeredEscalation;
  final bool clearedEscalation;
}

/// Immutable root snapshot persisted by [EduFsrsStore] (`v: 1`).
final class EduFsrsStoreSnapshot {
  EduFsrsStoreSnapshot({Map<String, EduFsrsRecord> records = const {}})
    : records = Map<String, EduFsrsRecord>.unmodifiable(records);

  static const int schemaVersion = eduFsrsStoreSchemaVersion;
  static final EduFsrsStoreSnapshot empty = EduFsrsStoreSnapshot();

  final Map<String, EduFsrsRecord> records;

  bool get isEmpty => records.isEmpty;
  bool get isNotEmpty => records.isNotEmpty;
  int get length => records.length;

  EduFsrsRecord? recordByKey(String key) => records[key.trim()];

  EduFsrsStoreSnapshot upsert(EduFsrsRecord record) =>
      EduFsrsStoreSnapshot(records: {...records, record.key: record});

  EduFsrsStoreSnapshot remove(String key) {
    final trimmed = key.trim();
    if (!records.containsKey(trimmed)) return this;
    final next = Map<String, EduFsrsRecord>.of(records)..remove(trimmed);
    return EduFsrsStoreSnapshot(records: next);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'v': schemaVersion,
    'records': [
      for (final key in (records.keys.toList()..sort())) records[key]!.toJson(),
    ],
  };

  String toJsonString() => jsonEncode(toJson());

  /// Deserializes a `v: 1` snapshot; corrupt payloads degrade cleanly to [empty]
  /// while preserving valid entries when only individual rows are damaged.
  factory EduFsrsStoreSnapshot.fromJson(Object? raw) {
    if (raw is! Map) return empty;
    if (raw['v'] != schemaVersion) return empty;
    final rawRecords = raw['records'];
    if (rawRecords is! List) return empty;

    final parsed = <String, EduFsrsRecord>{};
    for (final entry in rawRecords) {
      final record = EduFsrsRecord.tryFromJson(entry);
      if (record != null) {
        parsed[record.key] = record;
      }
    }
    return parsed.isEmpty ? empty : EduFsrsStoreSnapshot(records: parsed);
  }

  static EduFsrsStoreSnapshot parse(String? source) {
    if (source == null || source.trim().isEmpty) return empty;
    try {
      return EduFsrsStoreSnapshot.fromJson(jsonDecode(source));
    } on FormatException {
      return empty;
    } on Object {
      return empty;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFsrsStoreSnapshot && _mapEquals(other.records, records);

  @override
  int get hashCode =>
      Object.hashAllUnordered(records.entries.map((e) => Object.hash(e.key, e.value)));

  @override
  String toString() => 'EduFsrsStoreSnapshot(records: ${records.length})';
}

/// Factory returning the root directory where FSRS persistence files live.
typedef EduFsrsRootDirProvider = Future<Directory> Function();

/// Default on-device storage root: `<ApplicationSupportDirectory>/edu_fsrs/`.
Future<Directory> defaultEduFsrsRootDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}edu_fsrs');
}

/// Per-canonical-file serialization queue and monotonic disk revision state.
final class _FsrsScopeFile {
  final io = EduPersistenceQueue();
  int revision = 0;
  int writeSequence = 0;
}

/// Host-scoped, serialized, atomic temp-file-and-rename JSON store for FSRS-5
/// memory records.
class EduFsrsStore {
  EduFsrsStore({
    EduFsrsRootDirProvider? rootDir,
    this.fileName = defaultFileName,
  }) : _rootDir = rootDir ?? defaultEduFsrsRootDir;

  static const String defaultFileName = 'fsrs_records.json';

  final EduFsrsRootDirProvider _rootDir;
  final String fileName;

  // Shared across store instances targeting the same canonical file path so
  // rebuilt ProviderContainers cannot race writes on the same host file.
  static final Map<String, _FsrsScopeFile> _files = {};
  // Reserve the turn before resolving the root, including across store instances.
  static final _requests = <(String, String), EduPersistenceQueue>{};

  /// Maps any arbitrary host scope identifier to a collision-resistant,
  /// path-safe directory token.
  static String sanitizeScope(String rawScope) =>
      sha256.convert(utf8.encode(rawScope)).toString();

  /// Resolves the canonical JSON file for [hostScope].
  Future<File> storageFile(String hostScope) async {
    final dir = await _rootDir();
    final safeScope = sanitizeScope(hostScope);
    return File('${dir.path}${Platform.pathSeparator}$safeScope${Platform.pathSeparator}$fileName');
  }

  /// Loads persisted FSRS records for [hostScope]. Missing or malformed files
  /// degrade cleanly to [EduFsrsStoreSnapshot.empty].
  Future<EduFsrsStoreSnapshot> load(String hostScope) async =>
      (await loadWithRevision(hostScope)).snapshot;

  /// Loads persisted FSRS records alongside the monotonic per-file disk
  /// revision counter for stale-load detection.
  Future<({EduFsrsStoreSnapshot snapshot, int revision})> loadWithRevision(String hostScope) =>
      _runSerialized(hostScope, (file, fileState) async {
        final snapshot = await _readFromDisk(file);
        return (snapshot: snapshot, revision: fileState.revision);
      });

  /// Atomically persists [snapshot] for [hostScope] via sibling temp file +
  /// flush + rename. Returns the updated monotonic disk revision.
  Future<int> save(String hostScope, EduFsrsStoreSnapshot snapshot) =>
      _runSerialized(hostScope, (file, fileState) async {
        await _writeToDisk(file, snapshot, fileState);
        return fileState.revision;
      });

  /// Atomically reads, transforms, and persists [hostScope]'s FSRS snapshot in
  /// a single [EduPersistenceQueue] turn so concurrent updates never clobber
  /// each other.
  Future<({EduFsrsStoreSnapshot snapshot, int revision})> update(
    String hostScope,
    EduFsrsStoreSnapshot Function(EduFsrsStoreSnapshot current) transform,
  ) => _runSerialized(hostScope, (file, fileState) async {
    final current = await _readFromDisk(file);
    final next = transform(current);
    if (next != current) {
      await _writeToDisk(file, next, fileState);
    }
    return (snapshot: next, revision: fileState.revision);
  });

  /// Deletes the persisted FSRS file for [hostScope] if present.
  Future<int> clear(String hostScope) => _runSerialized(hostScope, (file, fileState) async {
    try {
      await file.delete();
      fileState.revision++;
    } on PathNotFoundException {
      // Already absent.
    }
    return fileState.revision;
  });

  Future<T> _runSerialized<T>(
    String hostScope,
    Future<T> Function(File target, _FsrsScopeFile fileState) action,
  ) {
    final requests = _requests.putIfAbsent((hostScope, fileName), EduPersistenceQueue.new);
    return requests.run(() async {
      final target = await storageFile(hostScope);
      final canonical = target.absolute.uri.normalizePath().toFilePath();
      final fileState = _files.putIfAbsent(canonical, _FsrsScopeFile.new);
      return fileState.io.run(() => action(target, fileState));
    });
  }

  Future<EduFsrsStoreSnapshot> _readFromDisk(File file) async {
    try {
      return EduFsrsStoreSnapshot.parse(utf8.decode(await file.readAsBytes()));
    } on PathNotFoundException {
      return EduFsrsStoreSnapshot.empty;
    } on FormatException {
      return EduFsrsStoreSnapshot.empty;
    }
  }

  Future<void> _writeToDisk(
    File target,
    EduFsrsStoreSnapshot snapshot,
    _FsrsScopeFile fileState,
  ) async {
    await target.parent.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final seq = ++fileState.writeSequence;
    final temp = File('${target.path}.tmp.$stamp.$seq');
    final encoded = snapshot.toJsonString();
    try {
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(target.path);
      fileState.revision++;
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } on FileSystemException {
        // Best-effort cleanup of failed temp artifact.
      }
      rethrow;
    }
  }
}

/// Whole calendar days from [now] until [rawIso] (`0` today, negative if past),
/// rejecting impossible dates like Feb 30. Mirrors `EduSubjectBook.daysUntilExam`.
int? calendarDaysUntilExam(String? rawIso, DateTime now) {
  final examDayUtc = _parseCalendarDateUtc(rawIso);
  if (examDayUtc == null) return null;
  final todayUtc = DateTime.utc(now.year, now.month, now.day);
  return examDayUtc.difference(todayUtc).inDays;
}

/// Converts an exam date string (`yyyy-MM-dd` or full ISO-8601 timestamp) into
/// a UTC instant for `R(t_exam)` evaluation relative to [now].
///
/// Date-only exam strings (`yyyy-MM-dd`) preserve exact calendar-day distance
/// (`days >= 0 -> nowUtc + days`), preventing same-day or timezone off-by-one
/// drift from treating exam day as already passed.
DateTime? parseEduExamDateInstantUtc(String? rawIso, {required DateTime now}) {
  if (rawIso == null) return null;
  final trimmed = rawIso.trim();
  if (trimmed.isEmpty) return null;
  final examDayUtc = _parseCalendarDateUtc(trimmed);
  if (examDayUtc == null) return null;

  // Full timestamp with explicit time component: preserve exact UTC instant.
  if (trimmed.contains('T') || trimmed.contains(' ')) {
    return DateTime.tryParse(trimmed)?.toUtc();
  }

  final todayUtc = DateTime.utc(now.year, now.month, now.day);
  final days = examDayUtc.difference(todayUtc).inDays;
  if (days < 0) return examDayUtc;
  return now.toUtc().add(Duration(days: days));
}

/// Computes the recommended next closed-book review timestamp for [card],
/// compressing the FSRS-5 interval before [examDate] whenever projected exam
/// retention `R(t_exam)` would otherwise fall below [desiredRetention].
DateTime? recommendedReviewBeforeExam(
  EduFsrsCardState card, {
  required DateTime now,
  DateTime? examDate,
  double desiredRetention = EduFsrsScheduler.defaultDesiredRetention,
  EduFsrsScheduler scheduler = const EduFsrsScheduler(),
}) {
  final utcNow = now.toUtc();
  if (!card.isReviewed) return utcNow;
  final safeDesiredRetention = desiredRetention.isFinite
      ? desiredRetention
      : EduFsrsScheduler.defaultDesiredRetention;
  final normalDue = card.nextDueAt(desiredRetention: safeDesiredRetention, scheduler: scheduler);
  if (normalDue == null || examDate == null) return normalDue;

  final utcExam = examDate.toUtc();
  if (!utcExam.isAfter(utcNow)) return normalDue;

  final rAtExam = card.retrievabilityAt(utcExam, scheduler: scheduler);
  if (rAtExam >= safeDesiredRetention) return normalDue;

  // Compress so at least one pre-exam reinforcement lands before the exam
  // when normal scheduling would leave R(t_exam) below target.
  final remainingMicros = utcExam.difference(utcNow).inMicroseconds;
  final preExamTarget = utcNow.add(Duration(microseconds: (remainingMicros * 0.5).round()));
  return normalDue.isBefore(preExamTarget) ? normalDue : preExamTarget;
}

DateTime? _parseCalendarDateUtc(String? rawIso) {
  if (rawIso == null) return null;
  final trimmed = rawIso.trim();
  if (trimmed.isEmpty) return null;
  final match = _isoDatePrefixRe.firstMatch(trimmed);
  if (match == null) return null;
  if (DateTime.tryParse(trimmed) == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final candidate = DateTime.utc(year, month, day);
  if (candidate.year != year || candidate.month != month || candidate.day != day) {
    return null;
  }
  return candidate;
}

int? _parseNonNegInt(Object? raw, {required int defaultValue}) {
  if (raw == null) return defaultValue;
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
    final i = raw.toInt();
    return i >= 0 ? i : null;
  }
  return null;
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
