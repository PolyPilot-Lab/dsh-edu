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

/// Loaded onboarding state surfaced to both onboarding flows and Study Desk.
final class EduOnboardingState {
  const EduOnboardingState({
    this.loaded = false,
    this.profile = const EduOnboardingProfile(),
  });

  final bool loaded;
  final EduOnboardingProfile profile;

  EduOnboardingState copyWith({
    bool? loaded,
    EduOnboardingProfile? profile,
  }) => EduOnboardingState(
    loaded: loaded ?? this.loaded,
    profile: profile ?? this.profile,
  );
}

/// Injectable clock for deterministic onboarding timestamps in tests.
final eduOnboardingClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class EduOnboardingController extends Notifier<EduOnboardingState> {
  static const prefsKey = 'edu_onboarding_profile_v1';

  Future<void> _loading = Future.value();
  Future<void> _saveQueue = Future.value();

  /// Completes once initial SharedPreferences hydration has finished.
  Future<void> get ready => _loading;

  @override
  EduOnboardingState build() {
    _loading = _hydrate();
    return const EduOnboardingState();
  }

  Future<void> _hydrate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final raw = prefs.getString(prefsKey);
      final parsed = raw != null ? EduOnboardingProfile.tryFromJson(raw) : null;
      state = EduOnboardingState(
        loaded: true,
        profile: parsed ?? const EduOnboardingProfile(),
      );
    } catch (_) {
      if (ref.mounted) state = const EduOnboardingState(loaded: true);
    }
  }

  Future<void> _update(EduOnboardingProfile Function(EduOnboardingProfile current) mutate) async {
    final nowIso = ref.read(eduOnboardingClockProvider)().toUtc().toIso8601String();
    final next = mutate(state.profile).copyWith(updatedAtIso: nowIso);
    state = state.copyWith(loaded: true, profile: next);
    final payload = jsonEncode(next.toJson());
    _saveQueue = _saveQueue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(prefsKey, payload);
      } catch (_) {}
    });
    await _saveQueue;
  }

  /// Selects a study stage and optionally refreshes the default subject shelf.
  Future<void> setStage(EduStudyStage stage, {bool applyDefaultSubjects = true}) => _update(
    (p) => p.copyWith(
      stage: stage,
      subjects: applyDefaultSubjects ? stage.defaultSubjects : null,
    ),
  );

  /// Toggles [subject] in the student's selected subject list.
  Future<void> toggleSubject(String subject) => _update((p) {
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
  Future<void> addCustomSubject(String subject) => _update((p) {
    final display = normalizeEduSubjectDisplayName(subject);
    if (display.isEmpty) return p;
    return p.copyWith(subjects: [...p.subjects, display]);
  });

  /// Replaces the full subject selection.
  Future<void> setSubjects(List<String> subjects) => _update((p) => p.copyWith(subjects: subjects));

  /// Sets or clears the student's upcoming exam goal and countdown date.
  Future<void> setExamGoal({String? label, String? examDateIso, bool clear = false}) => _update(
    (p) => clear
        ? p.copyWith(clearExamLabel: true, clearExamDate: true)
        : p.copyWith(
            examLabel: label,
            clearExamLabel: label != null && label.trim().isEmpty,
            examDateIso: examDateIso,
            clearExamDate: examDateIso == null,
          ),
  );

  Future<void> setTutorStyle(EduTutorStyle style) => _update((p) => p.copyWith(tutorStyle: style));

  Future<void> setPaperStyle(EduPaperPreference paper) => _update((p) => p.copyWith(paperStyle: paper));

  Future<void> setWritingPace(EduWritingPace pace) => _update((p) => p.copyWith(writingPace: pace));

  Future<void> setVoiceLecturing(bool enabled) => _update((p) => p.copyWith(voiceLecturingEnabled: enabled));

  Future<void> setAmbientAudio(bool enabled) => _update((p) => p.copyWith(ambientAudioEnabled: enabled));

  /// Records that the student tried one of the live onboarding sandbox toys
  /// (e.g. `'equation'`, `'ink'`, `'derivation'`).
  Future<void> recordSandboxInteraction(String toyId) => _update((p) {
    final trimmed = toyId.trim();
    if (trimmed.isEmpty || p.sandboxInteractions.contains(trimmed)) return p;
    final nextMilestones = {...p.completedMilestones, EduFirstDayMilestone.tryInteractiveBoard};
    return p.copyWith(
      sandboxInteractions: {...p.sandboxInteractions, trimmed},
      completedMilestones: nextMilestones,
    );
  });

  /// Marks a day-one exploration milestone complete.
  Future<void> completeMilestone(EduFirstDayMilestone milestone) => _update((p) {
    if (p.completedMilestones.contains(milestone)) return p;
    return p.copyWith(completedMilestones: {...p.completedMilestones, milestone});
  });

  /// Hides the day-one checklist strip without losing profile preferences.
  Future<void> dismissChecklist() => _update((p) => p.copyWith(checklistDismissed: true));

  /// Commits onboarding completion and optionally materializes every selected
  /// subject (with exam countdown date) inside [eduBookshelfProvider].
  Future<void> completeOnboarding({
    bool skipped = false,
    bool syncBookshelf = true,
  }) async {
    await _update(
      (p) => p.copyWith(
        completed: true,
        skipped: skipped,
        subjects: p.subjects.isEmpty ? p.stage.defaultSubjects : p.subjects,
      ),
    );
    if (!syncBookshelf || !ref.mounted) return;
    final bookshelf = ref.read(eduBookshelfProvider.notifier);
    await bookshelf.ready;
    if (!ref.mounted) return;
    await applyProfileToBookshelf(
      bookshelf,
      state.profile,
      hasActiveSubject: ref.read(eduBookshelfProvider).activeSubjectId != null,
    );
  }

  /// Re-opens onboarding for replay while preserving the student's existing profile.
  Future<void> replayOnboarding() => _update(
    (p) => p.copyWith(
      completed: false,
      skipped: false,
      checklistDismissed: false,
    ),
  );
}

/// Materializes all subjects and exam date from [profile] into [bookshelf]
/// idempotently, activating the primary subject when none is active yet.
Future<void> applyProfileToBookshelf(
  EduBookshelfNotifier bookshelf,
  EduOnboardingProfile profile, {
  bool hasActiveSubject = false,
}) async {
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
