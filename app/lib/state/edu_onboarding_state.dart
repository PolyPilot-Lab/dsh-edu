// Riverpod persistence & bookshelf synchronization controller for DSH-EDU's
// personalized onboarding profile and first-day progress checklist.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../edu/edu_bookshelf_model.dart';
import '../edu/edu_bookshelf_store.dart';
import '../edu/edu_onboarding_profile.dart';

/// Raised when onboarding persistence or bookshelf synchronization fails so
/// callers never report fake completion.
final class EduOnboardingPersistenceException implements Exception {
  const EduOnboardingPersistenceException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => cause == null
      ? 'EduOnboardingPersistenceException: $message'
      : 'EduOnboardingPersistenceException: $message ($cause)';
}

/// Injectable preferences writer (defaults to [SharedPreferences.setString]
/// with legacy-cache rollback on `false` or exception).
typedef EduOnboardingPrefsWriter = Future<bool> Function(String key, String value);

/// Injectable preferences reader (defaults to [SharedPreferences.getString]).
typedef EduOnboardingPrefsReader = Future<String?> Function(String key);

/// Repairs `SharedPreferences` 2.5.x's in-memory `_preferenceCache`, which is
/// mutated optimistically *before* the platform channel resolves `setValue`.
///
/// Without this rollback, a failed `setValue` (`false` or exception) leaves the
/// singleton cache poisoned with unpersisted data (e.g. `completed: true`) that
/// subsequent [ProviderContainer] rebuilds would mistakenly read back.
Future<void> _rollbackLegacyPrefsCache(
  SharedPreferences prefs,
  String key, {
  required bool hadPrevious,
  required Object? previousValue,
}) async {
  try {
    await prefs.reload();
    return;
  } catch (_) {
    // Platform reload failed too; repair the local cache entry directly while
    // keeping the original write failure signal intact.
  }
  try {
    if (!hadPrevious) {
      await prefs.remove(key);
    } else if (previousValue is String) {
      await prefs.setString(key, previousValue);
    } else if (previousValue is bool) {
      await prefs.setBool(key, previousValue);
    } else if (previousValue is int) {
      await prefs.setInt(key, previousValue);
    } else if (previousValue is double) {
      await prefs.setDouble(key, previousValue);
    } else if (previousValue is List<String>) {
      await prefs.setStringList(key, previousValue);
    } else {
      await prefs.remove(key);
    }
  } catch (_) {
    // Never mask the original write failure signal (`false` or exception).
  }
}

final eduOnboardingPrefsReaderProvider = Provider<EduOnboardingPrefsReader>(
  (ref) => (key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  },
);

final eduOnboardingPrefsWriterProvider = Provider<EduOnboardingPrefsWriter>(
  (ref) => (key, value) async {
    final prefs = await SharedPreferences.getInstance();
    final hadPrevious = prefs.containsKey(key);
    final previousValue = hadPrevious ? prefs.get(key) : null;
    try {
      final ok = await prefs.setString(key, value);
      if (ok) return true;
      await _rollbackLegacyPrefsCache(
        prefs,
        key,
        hadPrevious: hadPrevious,
        previousValue: previousValue,
      );
      return false;
    } catch (_) {
      await _rollbackLegacyPrefsCache(
        prefs,
        key,
        hadPrevious: hadPrevious,
        previousValue: previousValue,
      );
      rethrow;
    }
  },
);

/// Loaded onboarding state surfaced to both onboarding flows and Study Desk.
final class EduOnboardingState {
  const EduOnboardingState({
    this.loaded = false,
    this.hydrateFailed = false,
    this.hasPersistedProfile = false,
    this.profile = const EduOnboardingProfile(),
  });

  final bool loaded;

  /// `true` when the latest storage read threw an error. While `true`, writes
  /// are blocked until a retry read succeeds so an unread existing profile can
  /// never be overwritten with defaults.
  final bool hydrateFailed;

  /// `true` when an onboarding record already existed in persistent storage or
  /// has been persisted in this session.
  final bool hasPersistedProfile;
  final EduOnboardingProfile profile;

  EduOnboardingState copyWith({
    bool? loaded,
    bool? hydrateFailed,
    bool? hasPersistedProfile,
    EduOnboardingProfile? profile,
  }) => EduOnboardingState(
    loaded: loaded ?? this.loaded,
    hydrateFailed: hydrateFailed ?? this.hydrateFailed,
    hasPersistedProfile: hasPersistedProfile ?? this.hasPersistedProfile,
    profile: profile ?? this.profile,
  );
}

/// Injectable clock for deterministic onboarding timestamps in tests.
final eduOnboardingClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class EduOnboardingController extends Notifier<EduOnboardingState> {
  static const prefsKey = 'edu_onboarding_profile_v1';

  Future<void> _loading = Future.value();
  Future<void> _opQueue = Future.value();
  bool _hydratedFromStorage = false;
  bool _initialHydrating = false;

  /// Completes once initial SharedPreferences hydration has finished.
  Future<void> get ready => _loading;

  @override
  EduOnboardingState build() {
    _hydratedFromStorage = false;
    _initialHydrating = true;
    _loading = _hydrate().whenComplete(() => _initialHydrating = false);
    return const EduOnboardingState();
  }

  Future<bool> _hydrate() async {
    try {
      final raw = await ref.read(eduOnboardingPrefsReaderProvider)(prefsKey);
      if (!ref.mounted) return false;
      final parsed = raw != null ? EduOnboardingProfile.tryFromJson(raw) : null;
      _hydratedFromStorage = true;
      state = EduOnboardingState(
        loaded: true,
        hydrateFailed: false,
        hasPersistedProfile: parsed != null,
        profile: parsed ?? const EduOnboardingProfile(),
      );
      return true;
    } catch (_) {
      _hydratedFromStorage = false;
      if (ref.mounted) {
        state = state.copyWith(loaded: true, hydrateFailed: true);
      }
      return false;
    }
  }

  /// Explicitly retries reading the persisted profile after a transient read
  /// error. Returns `true` once storage hydration has succeeded.
  Future<bool> retryHydrate() {
    final completer = Completer<bool>();
    _opQueue = _opQueue.then((_) async {
      try {
        await _loading;
        if (!ref.mounted) {
          completer.complete(false);
          return;
        }
        if (_hydratedFromStorage) {
          completer.complete(true);
          return;
        }
        completer.complete(await _hydrate());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  /// Runs a write operation strictly after initial hydration and any prior
  /// queued operations.
  ///
  /// - If initial hydration failed while this write was already queued, the
  ///   write is blocked immediately (never overwriting an unread old profile).
  /// - On subsequent calls after a failed read, hydration is retried first; if
  ///   reading still fails, the write remains blocked. Once retry succeeds, the
  ///   mutation executes cleanly on top of the loaded profile.
  Future<T> _serializedWrite<T>(
    Future<T> Function(bool hydratedBeforeCall) action, {
    required T Function() onHydrateBlocked,
  }) {
    final queuedDuringInitialHydrate = _initialHydrating && !_hydratedFromStorage;
    final completer = Completer<T>();
    _opQueue = _opQueue.then((_) async {
      try {
        await _loading;
        if (!ref.mounted) {
          completer.completeError(StateError('EduOnboardingController disposed'));
          return;
        }
        final wasHydrated = _hydratedFromStorage;
        if (!wasHydrated) {
          if (queuedDuringInitialHydrate) {
            completer.complete(onHydrateBlocked());
            return;
          }
          final recovered = await _hydrate();
          if (!ref.mounted) {
            completer.completeError(StateError('EduOnboardingController disposed'));
            return;
          }
          if (!recovered) {
            completer.complete(onHydrateBlocked());
            return;
          }
        }
        final result = await action(wasHydrated);
        completer.complete(result);
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<void> _persistOrThrow(EduOnboardingProfile profile) async {
    final payload = jsonEncode(profile.toJson());
    final writer = ref.read(eduOnboardingPrefsWriterProvider);
    final bool ok;
    try {
      ok = await writer(prefsKey, payload);
    } catch (error) {
      throw EduOnboardingPersistenceException('保存学习档案失败', error);
    }
    if (!ok) {
      throw const EduOnboardingPersistenceException('保存学习档案失败：持久化返回 false');
    }
  }

  /// Mutates and persists the hydrated profile. Returns `true` when written
  /// cleanly to storage, or `false` (leaving in-memory state unchanged) if
  /// hydration failed or persistence failed.
  Future<bool> _update(
    EduOnboardingProfile Function(EduOnboardingProfile current) mutate, {
    bool skipIfUnchanged = false,
  }) => _serializedWrite(
    (_) async {
      final current = state.profile;
      final candidate = mutate(current);
      if (skipIfUnchanged && candidate == current) {
        return true;
      }
      final nowIso = ref.read(eduOnboardingClockProvider)().toUtc().toIso8601String();
      final next = candidate.copyWith(updatedAtIso: nowIso);
      try {
        await _persistOrThrow(next);
      } on Object {
        return false;
      }
      if (!ref.mounted) return false;
      state = state.copyWith(
        loaded: true,
        hydrateFailed: false,
        hasPersistedProfile: true,
        profile: next,
      );
      return true;
    },
    onHydrateBlocked: () => false,
  );

  /// Selects a study stage and optionally refreshes the default subject shelf.
  Future<bool> setStage(EduStudyStage stage, {bool applyDefaultSubjects = true}) => _update(
    (p) => p.copyWith(
      stage: stage,
      subjects: applyDefaultSubjects ? stage.defaultSubjects : null,
    ),
  );

  /// Toggles [subject] in the student's selected subject list.
  Future<bool> toggleSubject(String subject) => _update((p) {
    final display = normalizeEduSubjectDisplayName(subject);
    if (display.isEmpty) return p;
    final key = normalizeEduSubjectName(display);
    final exists = p.subjects.any((s) => normalizeEduSubjectName(s) == key);
    if (exists) {
      final remaining = p.subjects.where((s) => normalizeEduSubjectName(s) != key).toList();
      return p.copyWith(subjects: remaining);
    }
    return p.copyWith(subjects: [...p.subjects, display]);
  });

  /// Adds a custom subject name if non-empty and not already selected.
  Future<bool> addCustomSubject(String subject) => _update((p) {
    final display = normalizeEduSubjectDisplayName(subject);
    if (display.isEmpty) return p;
    return p.copyWith(subjects: [...p.subjects, display]);
  });

  /// Replaces the full subject selection.
  Future<bool> setSubjects(List<String> subjects) => _update((p) => p.copyWith(subjects: subjects));

  /// Sets or clears the student's upcoming exam goal and countdown date.
  Future<bool> setExamGoal({String? label, String? examDateIso, bool clear = false}) => _update(
    (p) => clear
        ? p.copyWith(clearExamLabel: true, clearExamDate: true)
        : p.copyWith(
            examLabel: label,
            clearExamLabel: label != null && label.trim().isEmpty,
            examDateIso: examDateIso,
            clearExamDate: examDateIso == null,
          ),
  );

  Future<bool> setTutorStyle(EduTutorStyle style) => _update((p) => p.copyWith(tutorStyle: style));

  Future<bool> setPaperStyle(EduPaperPreference paper) => _update((p) => p.copyWith(paperStyle: paper));

  Future<bool> setWritingPace(EduWritingPace pace) => _update((p) => p.copyWith(writingPace: pace));

  Future<bool> setVoiceLecturing(bool enabled) => _update((p) => p.copyWith(voiceLecturingEnabled: enabled));

  Future<bool> setAmbientAudio(bool enabled) => _update((p) => p.copyWith(ambientAudioEnabled: enabled));

  /// Records that the student tried one of the live onboarding sandbox toys
  /// (e.g. `'equation'`, `'ink'`, `'derivation'`). Waits for hydration first and
  /// blocks writing if hydration failed so an existing persisted profile can
  /// never be overwritten with defaults.
  Future<bool> recordSandboxInteraction(String toyId) => _update(
    (p) {
      final trimmed = toyId.trim();
      if (trimmed.isEmpty || p.sandboxInteractions.contains(trimmed)) return p;
      final nextMilestones = {...p.completedMilestones, EduFirstDayMilestone.tryInteractiveBoard};
      return p.copyWith(
        sandboxInteractions: {...p.sandboxInteractions, trimmed},
        completedMilestones: nextMilestones,
      );
    },
    skipIfUnchanged: true,
  );

  /// Marks a day-one exploration milestone complete.
  Future<bool> completeMilestone(EduFirstDayMilestone milestone) => _update(
    (p) {
      if (p.completedMilestones.contains(milestone)) return p;
      return p.copyWith(completedMilestones: {...p.completedMilestones, milestone});
    },
    skipIfUnchanged: true,
  );

  /// Hides the day-one checklist strip without losing profile preferences.
  Future<bool> dismissChecklist() => _update(
    (p) => p.copyWith(checklistDismissed: true),
    skipIfUnchanged: true,
  );

  /// Commits onboarding completion from the latest serialized profile inside
  /// the controller queue, and (only when [skipped] is `false` and
  /// [syncBookshelf] is `true`) materializes every selected subject into
  /// [eduBookshelfProvider].
  ///
  /// Returns the exact committed [EduOnboardingProfile] so callers can drive
  /// downstream surface sync and starter lesson launch from the committed
  /// snapshot without out-of-queue races.
  ///
  /// Throws [EduOnboardingPersistenceException] and rolls back any bookshelf
  /// writes performed during this call if preference persistence fails, so a
  /// subsequent Skip leaves zero side effects.
  Future<EduOnboardingProfile> completeOnboarding({
    bool skipped = false,
    bool syncBookshelf = true,
  }) => _serializedWrite(
    (_) async {
      final base = state.profile;
      final nowIso = ref.read(eduOnboardingClockProvider)().toUtc().toIso8601String();
      final next = skipped
          ? base.copyWith(
              completed: true,
              skipped: true,
              updatedAtIso: nowIso,
            )
          : base.copyWith(
              completed: true,
              skipped: false,
              subjects: base.subjects.isEmpty ? base.stage.defaultSubjects : base.subjects,
              updatedAtIso: nowIso,
            );

      EduBookshelfNotifier? bookshelf;
      EduBookshelfRepository? repo;
      _BookshelfSyncJournal? journal;

      // Skipping must leave the student's existing bookshelf & exam dates intact.
      if (!skipped && syncBookshelf) {
        final shelf = ref.read(eduBookshelfProvider.notifier);
        final shelfRepo = ref.read(eduBookshelfRepoProvider);
        bookshelf = shelf;
        repo = shelfRepo;
        try {
          await shelf.ready;
          if (!ref.mounted) {
            throw StateError('EduOnboardingController disposed');
          }
          final prior = ref.read(eduBookshelfProvider);
          final syncJournal = _BookshelfSyncJournal(
            beforeWasEmpty: prior.books.isEmpty && prior.activeSubjectId == null,
            priorActiveSubjectId: prior.activeSubjectId,
          );
          journal = syncJournal;
          await _syncProfileToBookshelfWithJournal(
            shelf: shelf,
            readState: () => ref.read(eduBookshelfProvider),
            isMounted: () => ref.mounted,
            profile: next,
            journal: syncJournal,
          );
          if (!ref.mounted) {
            throw StateError('EduOnboardingController disposed');
          }
          // Verify durable disk write directly because EduBookshelfNotifier._commit
          // keeps memory-only fallback when storage is unavailable.
          await shelfRepo.save(ref.read(eduBookshelfProvider));
        } catch (error) {
          if (journal != null && journal.hasChanges) {
            await _rollbackBookshelf(shelf, shelfRepo, journal);
          } else if (ref.mounted && error is! EduBookshelfReadException) {
            try {
              await shelf.reload();
            } catch (_) {}
          }
          if (error is EduOnboardingPersistenceException) rethrow;
          if (error is EduBookshelfReadException) {
            throw EduOnboardingPersistenceException('书架暂时无法读取，请稍后重试', error);
          }
          throw EduOnboardingPersistenceException('同步个人学科书架失败', error);
        }
      }

      try {
        await _persistOrThrow(next);
      } catch (_) {
        if (journal != null && journal.hasChanges && repo != null) {
          // Always roll back disk using the captured repository even if the
          // ProviderContainer was disposed while awaiting preference storage.
          await _rollbackBookshelf(bookshelf, repo, journal);
        }
        rethrow;
      }

      if (!ref.mounted) return next;
      state = state.copyWith(
        loaded: true,
        hydrateFailed: false,
        hasPersistedProfile: true,
        profile: next,
      );
      return next;
    },
    onHydrateBlocked: () => throw const EduOnboardingPersistenceException('读取既有学习档案失败，请重试后再保存'),
  );

  Future<void> _rollbackBookshelf(
    EduBookshelfNotifier? bookshelf,
    EduBookshelfRepository repo,
    _BookshelfSyncJournal journal,
  ) async {
    try {
      // Execute read -> surgical undo -> write within a single serialized
      // repository queue slot. When the notifier is still mounted, hold its
      // `_loading` barrier synchronously via `updateAtomic` so any concurrent
      // `addMaterial` waits for the reverted state instead of writing back
      // stale pre-rollback books/exam dates; when disposed, run `repo.update`
      // directly on the captured repository.
      if (ref.mounted && bookshelf != null) {
        await bookshelf.updateAtomic(
          journal.undoOn,
          clearIfEmpty: journal.beforeWasEmpty,
        );
      } else {
        await repo.update(
          journal.undoOn,
          clearIfEmpty: journal.beforeWasEmpty,
        );
      }
    } catch (_) {
      // Best-effort disk rollback before reloading truth from storage.
      try {
        if (ref.mounted && bookshelf != null) await bookshelf.reload();
      } catch (_) {}
    }
  }

  /// Restores a previously saved [snapshot] strictly inside the serialized
  /// operation queue (so any queued edits finish before restoration runs).
  ///
  /// Preserves [snapshot] verbatim, including its original `updatedAtIso`.
  Future<bool> restoreProfile(EduOnboardingProfile snapshot) => _serializedWrite(
    (_) async {
      if (state.hasPersistedProfile && state.profile == snapshot) {
        return true;
      }
      try {
        await _persistOrThrow(snapshot);
      } on Object {
        return false;
      }
      if (!ref.mounted) return false;
      state = state.copyWith(
        loaded: true,
        hydrateFailed: false,
        hasPersistedProfile: true,
        profile: snapshot,
      );
      return true;
    },
    onHydrateBlocked: () => false,
  );

  /// Re-opens onboarding for replay while preserving the student's existing profile.
  Future<bool> replayOnboarding() => _update(
    (p) => p.copyWith(
      completed: false,
      skipped: false,
      checklistDismissed: false,
    ),
  );
}

/// Materializes all subjects and exam date from [profile] into [bookshelf]
/// idempotently, activating the primary subject when none is active yet.
///
/// Skipping onboarding (`profile.skipped == true`) is always a no-op so an
/// existing bookshelf and its exam dates are never altered.
Future<void> applyProfileToBookshelf(
  EduBookshelfNotifier bookshelf,
  EduOnboardingProfile profile, {
  bool hasActiveSubject = false,
}) async {
  if (profile.skipped) return;
  await bookshelf.ready;
  final subjects = profile.subjects.isEmpty ? profile.stage.defaultSubjects : profile.subjects;
  EduSubjectBook? primaryBook;
  for (final name in subjects) {
    final book = await bookshelf.ensureSubject(name, examDateIso: profile.examDateIso);
    primaryBook ??= book;
  }
  if (primaryBook != null && !hasActiveSubject) {
    await bookshelf.setActiveSubject(primaryBook.id);
  }
}

final class _ExamDateEditRecord {
  const _ExamDateEditRecord({
    required this.priorExamDate,
    required this.priorUpdatedAt,
    required this.appliedExamDate,
    required this.appliedUpdatedAt,
  });

  final String? priorExamDate;
  final String priorUpdatedAt;
  final String? appliedExamDate;
  final String appliedUpdatedAt;
}

/// Surgical delta journal recording only the exact bookshelf mutations made by
/// one `completeOnboarding` sync so rollback never wipes concurrent writes
/// (e.g. `addMaterial`, new subjects, or independent exam-date edits).
final class _BookshelfSyncJournal {
  _BookshelfSyncJournal({
    required this.beforeWasEmpty,
    required this.priorActiveSubjectId,
  });

  final bool beforeWasEmpty;
  final String? priorActiveSubjectId;
  String? appliedActiveSubjectId;
  final Map<String, EduSubjectBook> createdBooks = <String, EduSubjectBook>{};
  final Map<String, _ExamDateEditRecord> examDateEdits = <String, _ExamDateEditRecord>{};

  bool get hasChanges =>
      createdBooks.isNotEmpty || examDateEdits.isNotEmpty || appliedActiveSubjectId != null;

  EduBookshelfState undoOn(EduBookshelfState latest) {
    final revertedBooks = <EduSubjectBook>[];
    for (final book in latest.books) {
      final created = createdBooks[book.id];
      if (created != null) {
        final modifiedConcurrently =
            book.materials.isNotEmpty ||
            book.boardIds.isNotEmpty ||
            book.archived != created.archived ||
            book.name != created.name ||
            book.examDateIso != created.examDateIso;
        if (!modifiedConcurrently) {
          // Purely created by this onboarding sync with no concurrent user data -> undo creation.
          continue;
        }
        // User concurrently added materials or edited this book -> preserve the book and all user data,
        // undoing only an untouched onboarding-supplied examDateIso if present.
        if (created.examDateIso != null && book.examDateIso == created.examDateIso) {
          revertedBooks.add(book.copyWith(clearExamDate: true));
        } else {
          revertedBooks.add(book);
        }
        continue;
      }

      final edit = examDateEdits[book.id];
      if (edit != null) {
        if (book.examDateIso == edit.appliedExamDate) {
          revertedBooks.add(
            book.copyWith(
              examDateIso: edit.priorExamDate,
              clearExamDate: edit.priorExamDate == null,
              updatedAt: book.updatedAt == edit.appliedUpdatedAt ? edit.priorUpdatedAt : book.updatedAt,
            ),
          );
        } else {
          // Concurrent caller changed examDateIso independently -> preserve it.
          revertedBooks.add(book);
        }
        continue;
      }

      revertedBooks.add(book);
    }

    var nextActive = latest.activeSubjectId;
    if (appliedActiveSubjectId != null && nextActive == appliedActiveSubjectId) {
      nextActive = priorActiveSubjectId;
    }
    if (nextActive != null && !revertedBooks.any((b) => b.id == nextActive)) {
      if (priorActiveSubjectId != null && revertedBooks.any((b) => b.id == priorActiveSubjectId)) {
        nextActive = priorActiveSubjectId;
      } else {
        nextActive = revertedBooks.where((b) => !b.archived).firstOrNull?.id;
      }
    }

    return EduBookshelfState(
      books: List.unmodifiable(revertedBooks),
      activeSubjectId: nextActive,
    );
  }
}

Future<void> _syncProfileToBookshelfWithJournal({
  required EduBookshelfNotifier shelf,
  required EduBookshelfState Function() readState,
  required bool Function() isMounted,
  required EduOnboardingProfile profile,
  required _BookshelfSyncJournal journal,
}) async {
  if (profile.skipped) return;
  await shelf.ready;
  if (!isMounted()) throw StateError('EduOnboardingController disposed');
  final subjects = profile.subjects.isEmpty ? profile.stage.defaultSubjects : profile.subjects;
  EduSubjectBook? primaryBook;
  for (final name in subjects) {
    if (!isMounted()) throw StateError('EduOnboardingController disposed');
    final cleanName = normalizeEduSubjectDisplayName(name);
    if (cleanName.isEmpty) continue;
    final stateBefore = readState();
    final preExisting = stateBefore.bookByName(cleanName);
    final book = await shelf.ensureSubject(cleanName, examDateIso: profile.examDateIso);
    primaryBook ??= book;
    if (preExisting == null) {
      journal.createdBooks.putIfAbsent(book.id, () => book);
      if (journal.priorActiveSubjectId == null && journal.appliedActiveSubjectId == null) {
        journal.appliedActiveSubjectId = book.id;
      }
    } else if (preExisting.examDateIso != book.examDateIso) {
      journal.examDateEdits.putIfAbsent(
        book.id,
        () => _ExamDateEditRecord(
          priorExamDate: preExisting.examDateIso,
          priorUpdatedAt: preExisting.updatedAt,
          appliedExamDate: book.examDateIso,
          appliedUpdatedAt: book.updatedAt,
        ),
      );
    }
  }
  if (!isMounted()) throw StateError('EduOnboardingController disposed');
  if (primaryBook != null && journal.priorActiveSubjectId == null) {
    await shelf.setActiveSubject(primaryBook.id);
    journal.appliedActiveSubjectId = primaryBook.id;
  }
}

final eduOnboardingProvider = NotifierProvider<EduOnboardingController, EduOnboardingState>(
  EduOnboardingController.new,
);
