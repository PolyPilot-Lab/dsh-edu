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
/// ONLY when onboarding is hydrated, completed, and not skipped (so remote users
/// who merely tried the Welcome sandbox are never opted into tutor injection).
///
/// When [closedBook] is `true`, closed-book no-hint guardrails strictly take
/// priority over step-by-step hint phrasing (such as Socratic hints).
String eduDeskPromptWithTutorStyle(
  String basePrompt,
  EduOnboardingState onboardingState, {
  bool closedBook = false,
}) {
  if (!onboardingState.loaded ||
      !onboardingState.hasPersistedProfile ||
      !onboardingState.profile.completed ||
      onboardingState.profile.skipped) {
    return basePrompt;
  }
  if (closedBook) {
    final closedBookDirective =
        '闭卷禁提示优先：严格禁止先给任何提示或泄底；须待学生独立作答提交后，再按「${onboardingState.profile.tutorStyle.labelZh}」风格点评复盘。';
    if (basePrompt.contains(closedBookDirective)) return basePrompt;
    return '$basePrompt\n\n$closedBookDirective';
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
