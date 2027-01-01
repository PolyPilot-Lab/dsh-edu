import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/board/edu_paper_background.dart';
import 'package:dsh_app/ui/edu/edu_first_day_checklist.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_wizard.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('walks all 4 wizard steps, applies theme live, populates bookshelf, and launches starter lesson', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 860);
    addTearDown(tester.view.reset);

    final tmpDir = Directory.systemTemp.createTempSync('edu_wizard_test_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final fixedNow = DateTime(2027, 1, 1, 22, 0);
    final repo = EduBookshelfRepository(rootDir: () async => tmpDir);

    var completed = false;
    EduOnboardingStarterLesson? launchedLesson;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingClockProvider.overrideWithValue(() => fixedNow),
        eduBookshelfRepoProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          darkTheme: withTestFonts(applyEduStudioTheme(buildDarkTheme())),
          home: Scaffold(
            body: EduOnboardingWizard(
              onComplete: () => completed = true,
              onLaunchStarterLesson: (lesson) => launchedLesson = lesson,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Step 0: Welcome + Live Sandbox.
    expect(find.byKey(const ValueKey('edu-wizard-step-welcome')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    // Step 1: Study Stage, Custom Subject & 60-day Exam Countdown.
    expect(find.byKey(const ValueKey('edu-wizard-step-goal')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-stage-postgrad')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('edu-wizard-custom-subject-field')), '控制理论');
    await tester.tap(find.byKey(const ValueKey('edu-wizard-add-subject-btn')));
    await tester.pumpAndSettle();

    final examChip = find.byKey(const ValueKey('edu-wizard-exam-60'));
    await tester.ensureVisible(examChip);
    await tester.tap(examChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-wizard-exam-readout')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    // Step 2: Tutor Style, Dark Theme (live), Chalkboard Paper & Calm Pace.
    expect(find.byKey(const ValueKey('edu-wizard-step-feel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-tutor-strictClosedBook')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-theme-dark')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).themeMode, ThemeMode.dark);

    final chalkOption = find.byKey(EduPaperStylePicker.optionKey(EduPaperStyle.chalkboard));
    await tester.ensureVisible(chalkOption);
    await tester.tap(chalkOption);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    // Step 3: Forged Summary & Launch Starter Lesson.
    expect(find.byKey(const ValueKey('edu-wizard-step-ready')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-wizard-starter-lesson-card')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
    for (var i = 0; i < 120 && !completed; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(launchedLesson, isNotNull);
    expect(launchedLesson!.subject, '高等数学');

    final profile = container.read(eduOnboardingProvider).profile;
    expect(profile.completed, isTrue);
    expect(profile.stage, EduStudyStage.postgrad);
    expect(profile.tutorStyle, EduTutorStyle.strictClosedBook);
    expect(profile.paperStyle, EduPaperPreference.chalkboard);

    final books = container.read(eduBookshelfProvider).books;
    expect(books.map((b) => b.name), containsAll(['高等数学', '线性代数', '概率统计', '控制理论']));
    expect(books.every((b) => b.examDateIso == eduSuggestedExamDateIso(fixedNow, 60)), isTrue);
  });

  testWidgets('mobile 3-step mode starts directly at study goal and supports fast-track skip', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    var done = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Scaffold(
            body: EduOnboardingWizard(
              includeWelcomeSandbox: false,
              syncBookshelfOnComplete: false,
              onComplete: () => done = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-wizard-step-goal')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pumpAndSettle();
    expect(done, isTrue);
  });

  testWidgets('EduFirstDayChecklist shows progress, fires milestone callbacks, collapses, and dismisses', (
    tester,
  ) async {
    EduFirstDayMilestone? triggered;
    var dismissed = false;
    var replayed = false;

    const profile = EduOnboardingProfile(
      completed: true,
      completedMilestones: {EduFirstDayMilestone.tryInteractiveBoard},
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: EduFirstDayChecklist(
              profile: profile,
              onTriggerMilestone: (m) => triggered = m,
              onDismiss: () => dismissed = true,
              onReplayOnboarding: () => replayed = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('首日上手 3 步体验（1/3）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-checklist-item-importOrAskQuestion')));
    await tester.pump();
    expect(triggered, EduFirstDayMilestone.importOrAskQuestion);

    await tester.tap(find.byKey(const ValueKey('edu-checklist-replay')));
    await tester.pump();
    expect(replayed, isTrue);

    await tester.tap(find.byKey(const ValueKey('edu-checklist-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('edu-checklist-item-importOrAskQuestion')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('edu-checklist-dismiss')));
    await tester.pump();
    expect(dismissed, isTrue);
  });

  testWidgets('wizard renders cleanly with zero overflow on narrow phone and wide desktop dark mode', (tester) async {
    for (final (size, dark) in [(const Size(320, 640), false), (const Size(1440, 900), true)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(dark ? buildDarkTheme() : buildLightTheme())),
            home: Scaffold(
              body: EduOnboardingWizard(
                syncBookshelfOnComplete: false,
                onComplete: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow at $size dark=$dark');
    }
  });
}
