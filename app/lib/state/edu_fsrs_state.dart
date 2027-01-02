// Reactive Riverpod state engine wiring persisted FSRS-5 records (EduFsrsStore),
// on-device study ledger entries (studyLedgerProvider), and bookshelf exam dates
// (eduBookshelfProvider) into a deadline-aware multi-subject Exam Readiness Engine.
//
// Kept free of lib/ui/ imports to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../edu/edu_bookshelf_model.dart';
import '../edu/edu_bookshelf_store.dart' show eduBookshelfProvider;
import '../edu/edu_fsrs_scheduler.dart';
import '../edu/edu_fsrs_store.dart';
import 'edu_host_scope.dart' show eduHostScopeOf, eduHostScopeProvider;
import 'hosts_state.dart' show HostRef;
import 'study_ledger_state.dart';

/// Persisted FSRS-5 disk store provider; overridable in tests.
final eduFsrsStoreProvider = Provider<EduFsrsStore>((ref) => EduFsrsStore());

/// Clock source for FSRS-5 readiness calculations; overridable in tests.
final eduFsrsClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// FSRS-5 scheduler provider; overridable in tests.
final eduFsrsSchedulerProvider = Provider<EduFsrsScheduler>((ref) => const EduFsrsScheduler());

/// Optional host-scoped remote study ledger feed (e.g. synced from an SSH/Relay
/// host). Defaults to `null` so remote hosts never read the local device's
/// [studyLedgerProvider] unless an explicit remote-host feed is bound.
final eduFsrsRemoteLedgerProvider = Provider.family<AsyncValue<StudyLedger>?, String>((ref, hostScope) => null);

/// Honest mastery bucket for one tracked concept/item.
enum _ItemMasteryBucket { independentPass, viewedOnly, needsConsolidation }

/// Per-subject Finals Week readiness summary combining FSRS-5 `R(t_exam)`
/// projection, honest closed-book vs viewed-only counts, and repeat-slip alerts.
final class EduSubjectFinalsReadiness {
  const EduSubjectFinalsReadiness({
    required this.subjectId,
    required this.subjectName,
    required this.accentIndex,
    required this.examDateIso,
    required this.daysUntilExam,
    required this.examInstantUtc,
    required this.currentRetention,
    required this.avgExamRetention,
    required this.totalItems,
    required this.viewedOnlyCount,
    required this.independentPassCount,
    required this.needsConsolidationCount,
    required this.escalatedSlips,
    required this.radar,
    this.examInstantHasPassed = false,
  });

  /// Owning [EduSubjectBook.id], or `null` for ledger/FSRS-only subjects.
  final String? subjectId;
  final String subjectName;
  final int? accentIndex;
  final String? examDateIso;

  /// Whole calendar days until exam (`0` today, `< 0` past, `null` unset).
  final int? daysUntilExam;
  final DateTime? examInstantUtc;
  final bool examInstantHasPassed;

  /// Difficulty-weighted current retention `R(now)` in `[0.0, 1.0]`.
  final double currentRetention;

  /// Difficulty-weighted projected retention `R(t_exam)` in `[0.0, 1.0]`, or
  /// `null` when no upcoming/today exam date is set or the subject has 0 items.
  final double? avgExamRetention;

  final int totalItems;
  final int viewedOnlyCount;
  final int independentPassCount;
  final int needsConsolidationCount;
  final List<EduFsrsRecord> escalatedSlips;
  final EduFsrsRadarSnapshot radar;

  bool get hasUpcomingExam => daysUntilExam != null && daysUntilExam! >= 0 && !examInstantHasPassed;
  bool get isExamPast => (daysUntilExam != null && daysUntilExam! < 0) || examInstantHasPassed;
  int get escalatedCount => escalatedSlips.length;
}

/// Multi-subject Finals Week readiness snapshot sorted by nearest exam date.
final class EduFinalsReadinessSnapshot {
  const EduFinalsReadinessSnapshot({
    required this.generatedAt,
    required this.radar,
    required this.subjects,
    required this.totalItems,
    required this.viewedOnlyCount,
    required this.independentPassCount,
    required this.needsConsolidationCount,
    required this.avgCurrentRetention,
    required this.avgExamRetention,
    required this.escalatedSlips,
  });

  final DateTime generatedAt;
  final EduFsrsRadarSnapshot radar;
  final List<EduSubjectFinalsReadiness> subjects;
  final int totalItems;
  final int viewedOnlyCount;
  final int independentPassCount;
  final int needsConsolidationCount;

  /// Difficulty-weighted `R(now)` across all tracked items.
  final double avgCurrentRetention;

  /// Difficulty-weighted `R(t_exam)` across tracked items with an upcoming/today
  /// exam date, or `null` when no dated exam items exist (never fabricated).
  final double? avgExamRetention;

  final List<EduFsrsRecord> escalatedSlips;

  bool get isEmpty => subjects.isEmpty && totalItems == 0;
  int get escalatedCount => escalatedSlips.length;
}

/// Immutable state exposed by [eduFsrsStateProvider].
final class EduFsrsState {
  const EduFsrsState({
    required this.hostScope,
    required this.loaded,
    required this.epoch,
    required this.records,
    required this.subjectExamDates,
    required this.overallReadiness,
  });

  final String hostScope;
  final bool loaded;

  /// Monotonic mutation/scope epoch preventing stale async loads from clobbering state.
  final int epoch;

  final Map<String, EduFsrsRecord> records;

  /// Subject name (and pre-rename ledger alias) -> UTC exam instant.
  final Map<String, DateTime> subjectExamDates;

  final EduFinalsReadinessSnapshot overallReadiness;

  int get totalTrackedCount => overallReadiness.totalItems;
  int get viewedOnlyCount => overallReadiness.viewedOnlyCount;
  int get independentPassCount => overallReadiness.independentPassCount;
  int get needsConsolidationCount => overallReadiness.needsConsolidationCount;
  double get avgCurrentRetention => overallReadiness.avgCurrentRetention;
  double? get avgExamRetention => overallReadiness.avgExamRetention;
  int get escalatedCount => overallReadiness.escalatedCount;
  List<EduFsrsRecord> get escalatedSlips => overallReadiness.escalatedSlips;

  EduFsrsRecord? recordByKey(String key) => records[key.trim()];
}

final class _MergedItem {
  const _MergedItem({
    required this.key,
    required this.canonicalSubject,
    required this.card,
    required this.bucket,
    this.record,
  });

  final String key;
  final String canonicalSubject;
  final EduFsrsCardState card;
  final _ItemMasteryBucket bucket;
  final EduFsrsRecord? record;
}

final class _SubjectSpec {
  const _SubjectSpec({
    required this.subjectId,
    required this.displayName,
    required this.matchNorms,
    required this.accentIndex,
    required this.examDateIso,
    required this.daysUntilExam,
    required this.examInstantUtc,
  });

  final String? subjectId;
  final String displayName;
  final Set<String> matchNorms;
  final int? accentIndex;
  final String? examDateIso;
  final int? daysUntilExam;
  final DateTime? examInstantUtc;
}

// studyLedgerProvider reads one device file, never the active remote host.
final _localLedgerScopes = {
  eduHostScopeOf(HostRef.local, null),
  eduHostScopeOf(HostRef.thisComputer, null),
};

/// Queued writes keep their own scope's ledger even after a host switch.
final class _ScopeLedger {
  _ScopeLedger(this.value);

  StudyLedger? value;
}

/// Riverpod notifier orchestrating persisted FSRS-5 scheduling, cross-lesson
/// repeat-slip escalation, study-ledger syncing, and bookshelf exam deadlines.
class EduFsrsNotifier extends Notifier<EduFsrsState> {
  String _activeScope = '';
  int _epoch = 0;
  int _scopeEpoch = 0;
  int _appliedDiskRevision = -1;
  EduFsrsStoreSnapshot _records = EduFsrsStoreSnapshot.empty;
  _ScopeLedger? _ledger;
  EduBookshelfState _bookshelf = EduBookshelfState.empty;
  Future<void> _initialLoad = Future<void>.value();

  /// Completes once the active host scope's initial disk load has settled.
  Future<void> get ready => _initialLoad;

  EduFsrsStore get _store => ref.read(eduFsrsStoreProvider);
  EduFsrsScheduler get _scheduler => ref.read(eduFsrsSchedulerProvider);
  DateTime _now() => ref.read(eduFsrsClockProvider)();

  @override
  EduFsrsState build() {
    final hostScope = ref.watch(eduHostScopeProvider);
    final store = ref.watch(eduFsrsStoreProvider);
    final loadEpoch = _scopeEpoch = ++_epoch;
    _activeScope = hostScope;
    _appliedDiskRevision = -1;
    _records = EduFsrsStoreSnapshot.empty;
    final isLocalScope = _localLedgerScopes.contains(hostScope);
    final initialRemoteLedger = isLocalScope ? null : ref.read(eduFsrsRemoteLedgerProvider(hostScope));
    final ledger = _ledger = isLocalScope
        ? _ScopeLedger(ref.read(studyLedgerProvider).asData?.value)
        : (initialRemoteLedger != null ? _ScopeLedger(initialRemoteLedger.asData?.value) : null);
    _bookshelf = ref.read(eduBookshelfProvider);

    if (isLocalScope && ledger != null) {
      ref.listen<AsyncValue<StudyLedger>>(studyLedgerProvider, (_, next) {
        if (!ref.mounted || _scopeEpoch != loadEpoch) return;
        final value = next.asData?.value;
        if (value == null || identical(value, ledger.value)) return;
        ledger.value = value;
        state = _computeState(hostScope: hostScope, loaded: state.loaded, epoch: _epoch);
      });
    } else if (!isLocalScope) {
      ref.listen<AsyncValue<StudyLedger>?>(eduFsrsRemoteLedgerProvider(hostScope), (_, next) {
        if (!ref.mounted || _scopeEpoch != loadEpoch) return;
        final value = next?.asData?.value;
        if (value == null) return;
        final target = _ledger ??= _ScopeLedger(null);
        if (identical(value, target.value)) return;
        target.value = value;
        state = _computeState(hostScope: hostScope, loaded: state.loaded, epoch: _epoch);
      });
    }

    ref.listen<EduBookshelfState>(eduBookshelfProvider, (_, next) {
      if (!ref.mounted || _scopeEpoch != loadEpoch || next == _bookshelf) return;
      _bookshelf = next;
      state = _computeState(hostScope: hostScope, loaded: state.loaded, epoch: _epoch);
    });

    _initialLoad = _loadScope(store, hostScope, loadEpoch);
    unawaited(_initialLoad);

    return _computeState(hostScope: hostScope, loaded: false, epoch: loadEpoch);
  }

  Future<void> _loadScope(EduFsrsStore store, String hostScope, int loadEpoch) async {
    EduFsrsStoreSnapshot loaded;
    try {
      loaded = await store.load(hostScope);
    } catch (_) {
      // Headless tests without path_provider stay in-memory.
      loaded = EduFsrsStoreSnapshot.empty;
    }
    // Only a committed mutation supersedes this scope's initial snapshot.
    if (!ref.mounted || _scopeEpoch != loadEpoch || _appliedDiskRevision >= 0) return;
    _records = loaded;
    state = _computeState(hostScope: hostScope, loaded: true, epoch: _epoch);
  }

  /// Records a single FSRS-5 review event atomically on disk and refreshes state.
  ///
  /// Enforces anti-self-deception (`assisted`/`peeked` capped at `hard`, never
  /// counting toward `settledFreshQuestionIds`) and repeat-slip escalation.
  Future<EduFsrsRecordReviewOutcome> recordReview({
    required String key,
    required String subject,
    required String title,
    required EduFsrsRating rating,
    EduFsrsSourceKind sourceKind = EduFsrsSourceKind.closedBook,
    bool assisted = false,
    bool peeked = false,
    String? freshQuestionId,
    String? mistakeTag,
    double desiredRetention = EduFsrsScheduler.defaultDesiredRetention,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) {
      throw ArgumentError.value(key, 'key', 'FSRS item key must not be empty');
    }
    final cleanSubject = normalizeEduSubjectDisplayName(subject);
    final resolvedSubject = cleanSubject.isEmpty ? '未分科' : cleanSubject;
    final cleanTitle = title.trim().isEmpty ? trimmedKey : title.trim();

    final hostScope = _activeScope;
    final scopeEpoch = _scopeEpoch;
    final scopeLedger = _ledger;
    final submittedLedger = scopeLedger?.value;
    ++_epoch;
    final effectiveNow = (now ?? _now()).toUtc();
    final scheduler = _scheduler;
    final store = _store;

    late EduFsrsRecordReviewOutcome outcome;
    final persisted = await store.update(hostScope, (current) {
      final ledgerItem = (submittedLedger ?? scopeLedger?.value)?.findByKey(trimmedKey);
      final diskExisting = current.recordByKey(trimmedKey);
      final existing = diskExisting != null
          ? _reconcileRecordWithLaterLedgerDowngrade(
              record: diskExisting,
              ledgerItem: ledgerItem,
              now: effectiveNow,
              scheduler: scheduler,
            )
          : _seedRecordFromLedgerIfPresent(
              // Use a late initial load without blocking this turn or a queued clear.
              ledgerItem: ledgerItem,
              key: trimmedKey,
              subject: resolvedSubject,
              title: cleanTitle,
              sourceKind: sourceKind,
              now: effectiveNow,
              scheduler: scheduler,
            );
      final normalizedExisting = existing.copyWith(
        subject: resolvedSubject,
        title: cleanTitle,
      );
      outcome = normalizedExisting.applyReview(
        rating: rating,
        now: effectiveNow,
        sourceKind: sourceKind,
        assisted: assisted,
        peeked: peeked,
        freshQuestionId: freshQuestionId,
        mistakeTag: mistakeTag,
        desiredRetention: desiredRetention,
        scheduler: scheduler,
      );
      return current.upsert(outcome.record);
    });

    if (ref.mounted && _scopeEpoch == scopeEpoch && persisted.revision >= _appliedDiskRevision) {
      _appliedDiskRevision = persisted.revision;
      _records = persisted.snapshot;
      state = _computeState(
        hostScope: hostScope,
        loaded: true,
        epoch: _epoch,
      );
    }
    return outcome;
  }

  /// Records a Feynman reverse teach-back diagnostic gap as an FSRS-5 lapse
  /// (`EduFsrsRating.again`, `sourceKind: feynman`), feeding directly into
  /// repeat-slip escalation and exam-deadline priority.
  Future<EduFsrsRecordReviewOutcome> recordFeynmanGap({
    required String key,
    required String subject,
    required String title,
    String? gapFlag,
    bool peekedReference = false,
    DateTime? now,
  }) => recordReview(
    key: key,
    subject: subject,
    title: title,
    rating: EduFsrsRating.again,
    sourceKind: EduFsrsSourceKind.feynman,
    peeked: peekedReference,
    mistakeTag: (gapFlag != null && gapFlag.trim().isNotEmpty) ? gapFlag.trim() : 'feynman_gap',
    now: now,
  );

  /// Records a mock-exam item outcome into FSRS-5.
  ///
  /// Assisted or peeked correct answers are capped at `EduFsrsRating.hard` and
  /// never earn independent-pass or fresh-variant credit.
  Future<EduFsrsRecordReviewOutcome> recordMockItemOutcome({
    required String key,
    required String subject,
    required String title,
    required bool correct,
    bool assisted = false,
    bool peeked = false,
    bool confident = false,
    String? freshQuestionId,
    String? mistakeTag,
    DateTime? now,
  }) {
    final EduFsrsRating rating;
    if (!correct) {
      rating = EduFsrsRating.again;
    } else if (assisted || peeked) {
      rating = EduFsrsRating.hard;
    } else {
      rating = confident ? EduFsrsRating.easy : EduFsrsRating.good;
    }
    return recordReview(
      key: key,
      subject: subject,
      title: title,
      rating: rating,
      sourceKind: EduFsrsSourceKind.mockExam,
      assisted: assisted,
      peeked: peeked,
      freshQuestionId: freshQuestionId,
      mistakeTag: correct ? null : (mistakeTag ?? 'mock_exam_miss'),
      now: now,
    );
  }

  /// Clears all persisted FSRS-5 records for the active host scope.
  Future<void> clearCurrentScope() async {
    final hostScope = _activeScope;
    final scopeEpoch = _scopeEpoch;
    ++_epoch;
    final rev = await _store.clear(hostScope);
    if (ref.mounted && _scopeEpoch == scopeEpoch && rev >= _appliedDiskRevision) {
      _appliedDiskRevision = rev;
      _records = EduFsrsStoreSnapshot.empty;
      state = _computeState(hostScope: hostScope, loaded: true, epoch: _epoch);
    }
  }

  /// Builds an exam-deadline-aware FSRS-5 radar for one subject matched by
  /// [EduSubjectBook.id], display name, or pre-rename ledger subject alias.
  EduFsrsRadarSnapshot radarForSubject(String subjectId, {DateTime? now}) {
    final effectiveNow = now ?? _now();
    final scheduler = _scheduler;
    final spec = _resolveSingleSubjectSpec(subjectId, effectiveNow);
    final merged = _mergeItems(
      now: effectiveNow,
      scheduler: scheduler,
      includeArchivedNorm: spec.matchNorms,
    );
    final matchingCards = <EduFsrsCardState>[
      for (final item in merged)
        if (spec.matchNorms.contains(normalizeEduSubjectName(item.canonicalSubject)) ||
            (item.record != null && spec.matchNorms.contains(normalizeEduSubjectName(item.record!.subject))))
          item.card,
    ];
    return scheduler.buildRadar(
      matchingCards,
      now: effectiveNow,
      examDate: spec.examInstantUtc,
    );
  }

  /// Returns the complete multi-subject Finals Week readiness dashboard sorted
  /// by nearest upcoming exam date.
  EduFinalsReadinessSnapshot overallFinalsRadar({DateTime? now}) =>
      _buildFinalsReadiness(now ?? _now(), _scheduler);

  /// Lists escalated repeat-slip concepts (`repeatSlipEscalated == true`),
  /// optionally filtered to [subjectId] (book ID, subject name, or alias).
  List<EduFsrsRecord> escalatedRepeatSlips({String? subjectId, DateTime? now}) {
    final effectiveNow = now ?? _now();
    final scheduler = _scheduler;
    final Set<String>? filterNorms = subjectId == null || subjectId.trim().isEmpty
        ? null
        : _resolveSingleSubjectSpec(subjectId, effectiveNow).matchNorms;

    final archivedNorms = _archivedSubjectNorms();
    final slips = <EduFsrsRecord>[];
    for (final record in _records.records.values) {
      if (!record.repeatSlipEscalated) continue;
      final norm = normalizeEduSubjectName(record.subject);
      if (filterNorms != null) {
        final canonicalNorm = normalizeEduSubjectName(_canonicalSubjectName(record.subject));
        if (!filterNorms.contains(norm) && !filterNorms.contains(canonicalNorm)) {
          continue;
        }
      } else if (archivedNorms.contains(norm)) {
        continue;
      }
      slips.add(record);
    }

    slips.sort((a, b) {
      final byWrongs = b.recentWrongs.compareTo(a.recentWrongs);
      if (byWrongs != 0) return byWrongs;
      final byRemaining = b.remainingFreshVariantsToClear.compareTo(a.remainingFreshVariantsToClear);
      if (byRemaining != 0) return byRemaining;
      final rA = a.toCardState().retrievabilityAt(effectiveNow, scheduler: scheduler);
      final rB = b.toCardState().retrievabilityAt(effectiveNow, scheduler: scheduler);
      final byR = rA.compareTo(rB);
      if (byR != 0) return byR;
      return a.key.compareTo(b.key);
    });
    return List<EduFsrsRecord>.unmodifiable(slips);
  }

  /// Returns a map of `itemKey -> forgettingRisk ∈ [0.0, 1.0]`, evaluated as
  /// `1 - R(t_exam)` when the item's subject has an upcoming/today exam date,
  /// or `1 - R(now)` otherwise.
  Map<String, double> forgettingRiskMap({String? subjectId, DateTime? now}) {
    final effectiveNow = now ?? _now();
    final scheduler = _scheduler;
    final examDates = _buildSubjectExamDates(effectiveNow);
    final Set<String>? filterNorms = subjectId == null || subjectId.trim().isEmpty
        ? null
        : _resolveSingleSubjectSpec(subjectId, effectiveNow).matchNorms;

    final merged = _mergeItems(
      now: effectiveNow,
      scheduler: scheduler,
      includeArchivedNorm: filterNorms,
    );
    final risk = <String, double>{};
    for (final item in merged) {
      if (filterNorms != null && !filterNorms.contains(normalizeEduSubjectName(item.canonicalSubject))) {
        continue;
      }
      final examInstant = examDates[item.canonicalSubject];
      final hasUpcomingExam = examInstant != null && !examInstant.isBefore(effectiveNow.toUtc());
      final probe = hasUpcomingExam ? examInstant : effectiveNow.toUtc();
      final r = item.card.retrievabilityAt(probe, scheduler: scheduler);
      risk[item.key] = (1.0 - r).clamp(0.0, 1.0);
    }
    return Map<String, double>.unmodifiable(risk);
  }

  EduFsrsState _computeState({
    required String hostScope,
    required bool loaded,
    required int epoch,
  }) {
    final effectiveNow = _now();
    final scheduler = _scheduler;
    final examDates = _buildSubjectExamDates(effectiveNow);
    final readiness = _buildFinalsReadiness(effectiveNow, scheduler);
    return EduFsrsState(
      hostScope: hostScope,
      loaded: loaded,
      epoch: epoch,
      records: _records.records,
      subjectExamDates: examDates,
      overallReadiness: readiness,
    );
  }

  static EduFsrsRecord _seedRecordFromLedgerIfPresent({
    required StudyLedgerItem? ledgerItem,
    required String key,
    required String subject,
    required String title,
    required EduFsrsSourceKind sourceKind,
    required DateTime now,
    required EduFsrsScheduler scheduler,
  }) {
    if (ledgerItem == null) {
      return EduFsrsRecord.initial(
        key: key,
        subject: subject,
        title: title,
        sourceKind: sourceKind,
        scheduler: scheduler,
      );
    }
    final card = EduFsrsCardState.fromLedgerEntry(ledgerItem, fallbackNow: now, scheduler: scheduler);
    final wasAssisted = _isLedgerAssistedOrViewed(ledgerItem);
    final passed = _bucketForLedgerOnly(ledgerItem) == _ItemMasteryBucket.independentPass;
    return EduFsrsRecord.fromCardState(
      card.copyWith(subject: subject, title: title),
      sourceKind: sourceKind,
      everAssisted: wasAssisted,
      lastReviewWasAssisted: wasAssisted,
      independentPassCount: passed ? 1 : 0,
    );
  }

  static bool _isLedgerAssistedOrViewed(StudyLedgerItem item) =>
      item.assisted ||
      item.seenAnswer ||
      item.status == StudyItemStatus.viewed ||
      item.status == StudyItemStatus.assistedOrGap;

  static EduFsrsRecord _reconcileRecordWithLaterLedgerDowngrade({
    required EduFsrsRecord record,
    required StudyLedgerItem? ledgerItem,
    required DateTime now,
    required EduFsrsScheduler scheduler,
  }) {
    if (!_didLedgerDowngradeAfterRecord(ledgerItem, record)) return record;
    final l = ledgerItem!;
    final ledgerCard = EduFsrsCardState.fromLedgerEntry(l, fallbackNow: now, scheduler: scheduler);
    final assistedOrViewed = _isLedgerAssistedOrViewed(l);
    return record.copyWith(
      stability: math.min(record.stability, ledgerCard.stabilityDays),
      difficulty: math.max(record.difficulty, ledgerCard.difficulty),
      lapses: math.max(record.lapses, ledgerCard.lapses),
      everAssisted: record.everAssisted || assistedOrViewed,
      lastReviewWasAssisted: assistedOrViewed ? true : record.lastReviewWasAssisted,
    );
  }

  Set<String> _archivedSubjectNorms() => {
    for (final book in _bookshelf.archivedBooks) ...[
      book.normalizedName,
      if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
    ],
  }..removeWhere((n) => n.isEmpty);

  String _canonicalSubjectName(String rawSubject) {
    final trimmed = normalizeEduSubjectDisplayName(rawSubject);
    if (trimmed.isEmpty) return '未分科';
    final book = _bookshelf.bookByNameOrLedgerSubject(trimmed);
    return book?.name ?? trimmed;
  }

  Map<String, DateTime> _buildSubjectExamDates(DateTime now) {
    final out = <String, DateTime>{};
    for (final book in _bookshelf.activeBooks) {
      final instant = parseEduExamDateInstantUtc(book.examDateIso, now: now);
      if (instant == null) continue;
      out[book.name] = instant;
      if (book.ledgerSubject != null && book.effectiveLedgerSubject != book.name) {
        out[book.effectiveLedgerSubject] = instant;
      }
    }
    return Map<String, DateTime>.unmodifiable(out);
  }

  _SubjectSpec _resolveSingleSubjectSpec(String subjectId, DateTime now) {
    final trimmed = subjectId.trim();
    final book = _bookshelf.bookById(trimmed) ?? _bookshelf.bookByNameOrLedgerSubject(trimmed);
    if (book != null) {
      final norms = <String>{
        book.normalizedName,
        normalizeEduSubjectName(book.effectiveLedgerSubject),
      }..removeWhere((n) => n.isEmpty);
      return _SubjectSpec(
        subjectId: book.id,
        displayName: book.name,
        matchNorms: norms,
        accentIndex: book.accentIndex,
        examDateIso: book.examDateIso,
        daysUntilExam: calendarDaysUntilExam(book.examDateIso, now),
        examInstantUtc: parseEduExamDateInstantUtc(book.examDateIso, now: now),
      );
    }
    final display = normalizeEduSubjectDisplayName(trimmed);
    final norm = normalizeEduSubjectName(trimmed);
    return _SubjectSpec(
      subjectId: null,
      displayName: display.isEmpty ? '未分科' : display,
      matchNorms: {if (norm.isNotEmpty) norm},
      accentIndex: null,
      examDateIso: null,
      daysUntilExam: null,
      examInstantUtc: null,
    );
  }

  List<_MergedItem> _mergeItems({
    required DateTime now,
    required EduFsrsScheduler scheduler,
    Set<String>? includeArchivedNorm,
  }) {
    final archivedNorms = _archivedSubjectNorms();
    final ledgerByKey = <String, StudyLedgerItem>{
      for (final item in _ledger?.value?.items ?? const <StudyLedgerItem>[]) item.key: item,
    };
    final allKeys = <String>{
      ..._records.records.keys,
      ...ledgerByKey.keys,
    };

    final out = <_MergedItem>[];
    for (final key in allKeys) {
      final record = _records.records[key];
      final ledgerItem = ledgerByKey[key];
      final rawSubject = record?.subject ?? ledgerItem?.subject ?? '未分科';
      final rawNorm = normalizeEduSubjectName(rawSubject);
      final canonical = _canonicalSubjectName(rawSubject);
      final canonicalNorm = normalizeEduSubjectName(canonical);

      final isArchived = archivedNorms.contains(rawNorm) || archivedNorms.contains(canonicalNorm);
      final explicitlyIncluded = includeArchivedNorm != null &&
          (includeArchivedNorm.contains(rawNorm) || includeArchivedNorm.contains(canonicalNorm));
      if (isArchived && !explicitlyIncluded) continue;

      if (record != null) {
        final ledgerDowngradedLater = _didLedgerDowngradeAfterRecord(ledgerItem, record);
        final _ItemMasteryBucket bucket;
        if (record.repeatSlipEscalated || record.lastRating == EduFsrsRating.again) {
          bucket = _ItemMasteryBucket.needsConsolidation;
        } else if (ledgerDowngradedLater) {
          final l = ledgerItem!;
          bucket = (l.status == StudyItemStatus.needsReview || record.independentPassCount > 0)
              ? _ItemMasteryBucket.needsConsolidation
              : _ItemMasteryBucket.viewedOnly;
        } else if (record.isCurrentlyIndependentPass) {
          bucket = _ItemMasteryBucket.independentPass;
        } else if (record.isViewedOrAssistedOnly) {
          bucket = _ItemMasteryBucket.viewedOnly;
        } else {
          bucket = _ItemMasteryBucket.needsConsolidation;
        }
        var card = record.toCardState(subjectOverride: canonical);
        if (ledgerDowngradedLater) {
          final ledgerCard = EduFsrsCardState.fromLedgerEntry(
            ledgerItem!,
            fallbackNow: now,
            scheduler: scheduler,
          ).copyWith(subject: canonical);
          card = card.copyWith(
            stabilityDays: math.min(card.stabilityDays, ledgerCard.stabilityDays),
            difficulty: math.max(card.difficulty, ledgerCard.difficulty),
            lapses: math.max(card.lapses, ledgerCard.lapses),
            lastReviewedAt: ledgerCard.lastReviewedAt ?? card.lastReviewedAt,
            lastRating: ledgerCard.lastRating ?? card.lastRating,
          );
        }
        out.add(
          _MergedItem(
            key: key,
            canonicalSubject: canonical,
            card: card,
            bucket: bucket,
            record: record,
          ),
        );
      } else if (ledgerItem != null) {
        final card = EduFsrsCardState.fromLedgerEntry(ledgerItem, fallbackNow: now, scheduler: scheduler)
            .copyWith(subject: canonical);
        final bucket = _bucketForLedgerOnly(ledgerItem);
        out.add(
          _MergedItem(
            key: key,
            canonicalSubject: canonical,
            card: card,
            bucket: bucket,
          ),
        );
      }
    }
    return out;
  }

  static bool _didLedgerDowngradeAfterRecord(StudyLedgerItem? ledgerItem, EduFsrsRecord record) {
    if (ledgerItem == null) return false;
    final ledgerDowngrade = ledgerItem.assisted ||
        ledgerItem.seenAnswer ||
        ledgerItem.status == StudyItemStatus.viewed ||
        ledgerItem.status == StudyItemStatus.assistedOrGap ||
        ledgerItem.status == StudyItemStatus.needsReview;
    if (!ledgerDowngrade) return false;
    final ledgerTime = DateTime.tryParse(ledgerItem.updatedAt)?.toUtc();
    final recordTime = record.lastReviewedAt?.toUtc();
    if (ledgerTime == null || recordTime == null) return false;
    return ledgerTime.isAfter(recordTime);
  }

  static _ItemMasteryBucket _bucketForLedgerOnly(StudyLedgerItem item) {
    final wasAssistedOrSeen = item.assisted || item.seenAnswer;
    if (item.status == StudyItemStatus.independentPass && !wasAssistedOrSeen) {
      return _ItemMasteryBucket.independentPass;
    }
    if (item.status == StudyItemStatus.viewed ||
        item.status == StudyItemStatus.assistedOrGap ||
        wasAssistedOrSeen) {
      return _ItemMasteryBucket.viewedOnly;
    }
    return _ItemMasteryBucket.needsConsolidation;
  }

  EduFinalsReadinessSnapshot _buildFinalsReadiness(DateTime now, EduFsrsScheduler scheduler) {
    final utcNow = now.toUtc();
    final examDates = _buildSubjectExamDates(now);
    final merged = _mergeItems(now: now, scheduler: scheduler);

    // Group items by canonical subject display name.
    final itemsBySubject = <String, List<_MergedItem>>{};
    for (final item in merged) {
      itemsBySubject.putIfAbsent(item.canonicalSubject, () => <_MergedItem>[]).add(item);
    }

    // Collect every active bookshelf course PLUS any non-archived ledger/FSRS-only subject.
    final specs = <String, _SubjectSpec>{};
    for (final book in _bookshelf.activeBooks) {
      final norms = <String>{
        book.normalizedName,
        normalizeEduSubjectName(book.effectiveLedgerSubject),
      }..removeWhere((n) => n.isEmpty);
      specs[book.name] = _SubjectSpec(
        subjectId: book.id,
        displayName: book.name,
        matchNorms: norms,
        accentIndex: book.accentIndex,
        examDateIso: book.examDateIso,
        daysUntilExam: calendarDaysUntilExam(book.examDateIso, now),
        examInstantUtc: parseEduExamDateInstantUtc(book.examDateIso, now: now),
      );
    }
    for (final subjectName in itemsBySubject.keys) {
      specs.putIfAbsent(
        subjectName,
        () => _SubjectSpec(
          subjectId: null,
          displayName: subjectName,
          matchNorms: {normalizeEduSubjectName(subjectName)},
          accentIndex: null,
          examDateIso: null,
          daysUntilExam: null,
          examInstantUtc: null,
        ),
      );
    }

    final subjectSummaries = <EduSubjectFinalsReadiness>[];
    var totalViewed = 0;
    var totalIndependent = 0;
    var totalNeedsConsolidation = 0;
    var overallExamWeightedSum = 0.0;
    var overallExamWeightTotal = 0.0;
    final allEscalated = <EduFsrsRecord>[];

    for (final spec in specs.values) {
      final subjectItems = itemsBySubject[spec.displayName] ?? const <_MergedItem>[];
      final cards = [for (final item in subjectItems) item.card];
      final subjectRadar = scheduler.buildRadar(
        cards,
        now: now,
        examDate: spec.examInstantUtc,
      );

      var viewed = 0;
      var independent = 0;
      var consolidation = 0;
      final subjectEscalated = <EduFsrsRecord>[];
      var examWeightedSum = 0.0;
      var examWeightTotal = 0.0;
      final examInstantHasPassed = spec.examInstantUtc != null && spec.examInstantUtc!.isBefore(utcNow);
      final hasUpcomingExam =
          spec.daysUntilExam != null && spec.daysUntilExam! >= 0 && spec.examInstantUtc != null && !examInstantHasPassed;

      for (final item in subjectItems) {
        switch (item.bucket) {
          case _ItemMasteryBucket.independentPass:
            independent++;
          case _ItemMasteryBucket.viewedOnly:
            viewed++;
          case _ItemMasteryBucket.needsConsolidation:
            consolidation++;
        }
        if (item.record != null && item.record!.repeatSlipEscalated) {
          subjectEscalated.add(item.record!);
        }
        if (hasUpcomingExam) {
          final w = item.card.difficulty.clamp(EduFsrsScheduler.minDifficulty, EduFsrsScheduler.maxDifficulty);
          final rExam = item.card.retrievabilityAt(spec.examInstantUtc!, scheduler: scheduler);
          examWeightedSum += rExam * w;
          examWeightTotal += w;
          overallExamWeightedSum += rExam * w;
          overallExamWeightTotal += w;
        }
      }

      subjectEscalated.sort((a, b) {
        final byWrongs = b.recentWrongs.compareTo(a.recentWrongs);
        if (byWrongs != 0) return byWrongs;
        return a.key.compareTo(b.key);
      });

      totalViewed += viewed;
      totalIndependent += independent;
      totalNeedsConsolidation += consolidation;
      allEscalated.addAll(subjectEscalated);

      final subjectExamRetention =
          (hasUpcomingExam && examWeightTotal > 0) ? (examWeightedSum / examWeightTotal).clamp(0.0, 1.0) : null;

      subjectSummaries.add(
        EduSubjectFinalsReadiness(
          subjectId: spec.subjectId,
          subjectName: spec.displayName,
          accentIndex: spec.accentIndex,
          examDateIso: spec.examDateIso,
          daysUntilExam: spec.daysUntilExam,
          examInstantUtc: spec.examInstantUtc,
          examInstantHasPassed: examInstantHasPassed,
          currentRetention: subjectRadar.overallRetention,
          avgExamRetention: subjectExamRetention,
          totalItems: subjectItems.length,
          viewedOnlyCount: viewed,
          independentPassCount: independent,
          needsConsolidationCount: consolidation,
          escalatedSlips: List<EduFsrsRecord>.unmodifiable(subjectEscalated),
          radar: subjectRadar,
        ),
      );
    }

    // Sort strictly: upcoming exams nearest-first -> undated subjects (most
    // urgent / lowest retention first) -> past exams last.
    subjectSummaries.sort((a, b) {
      int rankOf(EduSubjectFinalsReadiness s) {
        if (s.hasUpcomingExam) return 0;
        if (!s.isExamPast) return 1;
        return 2;
      }

      final byRank = rankOf(a).compareTo(rankOf(b));
      if (byRank != 0) return byRank;
      if (a.hasUpcomingExam && b.hasUpcomingExam) {
        final byDays = a.daysUntilExam!.compareTo(b.daysUntilExam!);
        if (byDays != 0) return byDays;
      }
      if (a.escalatedCount != b.escalatedCount) {
        return b.escalatedCount.compareTo(a.escalatedCount);
      }
      final byRetention = (a.avgExamRetention ?? a.currentRetention)
          .compareTo(b.avgExamRetention ?? b.currentRetention);
      if (byRetention != 0) return byRetention;
      return a.subjectName.compareTo(b.subjectName);
    });

    allEscalated.sort((a, b) {
      final byWrongs = b.recentWrongs.compareTo(a.recentWrongs);
      if (byWrongs != 0) return byWrongs;
      final rA = a.toCardState().retrievabilityAt(now, scheduler: scheduler);
      final rB = b.toCardState().retrievabilityAt(now, scheduler: scheduler);
      final byR = rA.compareTo(rB);
      if (byR != 0) return byR;
      return a.key.compareTo(b.key);
    });

    final overallRadar = scheduler.buildRadar(
      [for (final item in merged) item.card],
      now: now,
      subjectExamDates: examDates,
    );

    final overallExamRetention = overallExamWeightTotal > 0
        ? (overallExamWeightedSum / overallExamWeightTotal).clamp(0.0, 1.0)
        : null;

    return EduFinalsReadinessSnapshot(
      generatedAt: utcNow,
      radar: overallRadar,
      subjects: List<EduSubjectFinalsReadiness>.unmodifiable(subjectSummaries),
      totalItems: merged.length,
      viewedOnlyCount: totalViewed,
      independentPassCount: totalIndependent,
      needsConsolidationCount: totalNeedsConsolidation,
      avgCurrentRetention: overallRadar.overallRetention,
      avgExamRetention: overallExamRetention,
      escalatedSlips: List<EduFsrsRecord>.unmodifiable(allEscalated),
    );
  }
}

/// Primary Riverpod provider for the persisted FSRS-5 Exam Readiness Engine.
final eduFsrsStateProvider = NotifierProvider<EduFsrsNotifier, EduFsrsState>(
  EduFsrsNotifier.new,
);
