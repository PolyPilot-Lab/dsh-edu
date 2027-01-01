// Launch coordination helpers between DSH-EDU onboarding flows
// (RootGate / OnboardingFlow / DesktopFirstRun) and ChatScreen / EduStudyDesk.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_onboarding_profile.dart';
import '../../state/edu_onboarding_state.dart';

/// Returns `true` only when the student actually completed (and did not skip)
/// onboarding and still has unfinished day-one checklist items.
///
/// Existing users upgrading without a persisted onboarding record
/// (`hasPersistedProfile == false`) and users who tapped Skip are never nagged.
bool eduShouldShowDeskFirstDayChecklist(EduOnboardingState state) =>
    state.loaded &&
    state.hasPersistedProfile &&
    state.profile.completed &&
    !state.profile.skipped &&
    state.profile.shouldShowFirstDayChecklist;

/// Whether real study actions in `ChatScreen` should advance onboarding
/// day-one milestones for [state].
bool eduShouldTrackOnboardingMilestones(EduOnboardingState state) =>
    state.loaded &&
    state.hasPersistedProfile &&
    state.profile.completed &&
    !state.profile.skipped &&
    !state.profile.isChecklistAllDone;

/// Appends the student's chosen [EduTutorStyle] directive to a Study Desk prompt
/// only when a non-skipped onboarding profile has been saved.
String eduDeskPromptWithTutorStyle(String basePrompt, EduOnboardingState onboardingState) {
  if (!onboardingState.hasPersistedProfile || onboardingState.profile.skipped) {
    return basePrompt;
  }
  final directive = onboardingState.profile.tutorStyle.directiveZh;
  if (basePrompt.contains(directive)) return basePrompt;
  return '$basePrompt\n\n$directive';
}

/// Holds a one-shot starter lesson requested from [EduOnboardingWizard] so
/// [ChatScreen] opens that interactive whiteboard as soon as the desk mounts.
class EduPendingStarterLessonController extends Notifier<EduOnboardingStarterLesson?> {
  @override
  EduOnboardingStarterLesson? build() => null;

  void queue(EduOnboardingStarterLesson lesson) => state = lesson;

  EduOnboardingStarterLesson? take() {
    final current = state;
    if (current != null) state = null;
    return current;
  }
}

final eduPendingStarterLessonProvider =
    NotifierProvider<EduPendingStarterLessonController, EduOnboardingStarterLesson?>(
      EduPendingStarterLessonController.new,
    );
