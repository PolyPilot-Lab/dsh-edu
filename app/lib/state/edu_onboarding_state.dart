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

/// Injectable preferences writer (defaults to [SharedPreferences.setString]).
typedef EduOnboardingPrefsWriter = Future<bool> Function(String key, String value);

/// Injectable preferences reader (defaults to [SharedPreferences.getString]).
typedef EduOnboardingPrefsReader = Future<String?> Function(String key);

final eduOnboardingPrefsReaderProvider = Provider<EduOnboardingPrefsReader>(
  (ref) => (key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  },
);

final eduOnboardingPrefsWriterProvider = Provider<EduOnboardingPrefsWriter>(
  (ref) => (key, value) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(key, value);
  },
);

/// Loaded onboarding state surfaced to both onboarding flows and Study Desk.
final class EduOnboardingState {
  const EduOnboardingState({
    this.loaded = false,
    this.hasPersistedProfile = false,
    this.profile = const EduOnboardingProfile(),
  });

  final bool loaded;

  /// `true` when an onboarding record already existed in persistent storage or
  /// has been persisted in this session.
  final bool hasPersistedProfile;
  final EduOnboardingProfile profile;

  EduOnboardingState copyWith({
    bool? loaded,
    bool? hasPersistedProfile,
    EduOnboardingProfile? profile,
  }) => EduOnboardingState(
    loaded: loaded ?? this.loaded,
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

  /// Completes once initial SharedPreferences hydration has finished.
  Future<void> get ready => _loading;

  @override
  EduOnboardingState build() {
    _loading = _hydrate();
    return const EduOnboardingState();
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref.read(eduOnboardingPrefsReaderProvider)(prefsKey);
      if (!ref.mounted) return;
      final parsed = raw != null ? EduOnboardingProfile.tryFromJson(raw) : null;
      state = EduOnboardingState(
        loaded: true,
        hasPersistedProfile: parsed != null,
        profile: parsed ?? const EduOnboardingProfile(),
      );
    } catch (_) {
      if (ref.mounted) state = const EduOnboardingState(loaded: true);
    }
  }

  /// Runs [action] strictly after initial hydration and any prior queued
  /// operations, preventing early mutations from overwriting an older profile.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opQueue = _opQueue.then((_) async {
      try {
        await _loading;
        if (!ref.mounted) {
          completer.completeError(StateError('EduOnboardingController disposed'));
          return;
        }
        final result = await action();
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
  /// persistence fails.
  Future<bool> _update(
    EduOnboardingProfile Function(EduOnboardingProfile current) mutate, {
    bool skipIfUnchanged = false,
  }) => _serialized(() async {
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
      hasPersistedProfile: true,
      profile: next,
    );
    return true;
  });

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
  /// (e.g. `'equation'`, `'ink'`, `'derivation'`). Waits for hydration first so
  /// an early sandbox click can never clobber an existing persisted profile.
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

  /// Commits onboarding completion and (only when [skipped] is `false` and
  /// [syncBookshelf] is `true`) materializes every selected subject into
  /// [eduBookshelfProvider].
  ///
  /// Throws [EduOnboardingPersistenceException] and leaves `completed` unset if
  /// either bookshelf synchronization or preference persistence fails, so
  /// callers can surface an honest retry prompt instead of faking success.
  Future<void> completeOnboarding({
    bool skipped = false,
    bool syncBookshelf = true,
    EduOnboardingProfile? profileSnapshot,
  }) => _serialized(() async {
    final base = profileSnapshot ?? state.profile;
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

    // Skipping must leave the student's existing bookshelf & exam dates intact.
    if (!skipped && syncBookshelf) {
      final bookshelf = ref.read(eduBookshelfProvider.notifier);
      final repo = ref.read(eduBookshelfRepoProvider);
      try {
        await bookshelf.ready;
        if (!ref.mounted) {
          throw StateError('EduOnboardingController disposed');
        }
        await applyProfileToBookshelf(
          bookshelf,
          next,
          hasActiveSubject: ref.read(eduBookshelfProvider).activeSubjectId != null,
        );
        // Verify durable disk write directly because EduBookshelfNotifier._commit
        // keeps memory-only fallback when storage is unavailable.
        await repo.save(ref.read(eduBookshelfProvider));
      } catch (error) {
        if (ref.mounted) {
          try {
            await bookshelf.reload();
          } catch (_) {}
        }
        if (error is EduOnboardingPersistenceException) rethrow;
        throw EduOnboardingPersistenceException('同步个人学科书架失败', error);
      }
    }

    await _persistOrThrow(next);
    if (!ref.mounted) return;
    state = state.copyWith(
      loaded: true,
      hasPersistedProfile: true,
      profile: next,
    );
  });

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

final eduOnboardingProvider = NotifierProvider<EduOnboardingController, EduOnboardingState>(
  EduOnboardingController.new,
);
