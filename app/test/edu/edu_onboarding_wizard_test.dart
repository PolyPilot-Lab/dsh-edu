import 'dart:async';
import 'dart:io';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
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

  testWidgets('walks all 4 wizard steps, applies theme & board surface, populates bookshelf, and launches starter', (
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
          home: EduOnboardingWizard(
            onComplete: () => completed = true,
            onLaunchStarterLesson: (lesson) => launchedLesson = lesson,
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

    // Step 2: Tutor Style, Dark Theme (live), Chalkboard Paper.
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
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.chalkboard);

    final profile = container.read(eduOnboardingProvider).profile;
    expect(profile.completed, isTrue);
    expect(profile.stage, EduStudyStage.postgrad);
    expect(profile.tutorStyle, EduTutorStyle.strictClosedBook);
    expect(profile.paperStyle, EduPaperPreference.chalkboard);

    final books = container.read(eduBookshelfProvider).books;
    expect(books.map((b) => b.name), containsAll(['高等数学', '线性代数', '概率统计', '控制理论']));
    expect(books.every((b) => b.examDateIso == eduSuggestedExamDateIso(fixedNow, 60)), isTrue);
  });

  testWidgets('locks back navigation and editing while submitting so saved snapshot stays consistent', (tester) async {
    final writeGate = Completer<bool>();
    var completed = false;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => writeGate.future),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            syncBookshelfOnComplete: false,
            onComplete: () => completed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Advance from goal -> feel -> ready.
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-wizard-step-ready')), findsOneWidget);

    // Start finishing; persistence is blocked on writeGate.
    await tester.tap(find.byKey(const ValueKey('edu-wizard-finish')));
    await tester.pump();

    // Back, Skip, and Finish buttons must all be disabled while submitting!
    final backBtn = tester.widget<IconButton>(find.byKey(const ValueKey('edu-wizard-back')));
    final skipBtn = tester.widget<TextButton>(find.byKey(const ValueKey('edu-wizard-skip')));
    final finishBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('edu-wizard-finish')));
    expect(backBtn.onPressed, isNull);
    expect(skipBtn.onPressed, isNull);
    expect(finishBtn.onPressed, isNull);

    // Tapping Back while finishing must NOT navigate away from ready step.
    await tester.tap(find.byKey(const ValueKey('edu-wizard-back')), warnIfMissed: false);
    await tester.pump();
    expect(find.byKey(const ValueKey('edu-wizard-step-ready')), findsOneWidget);
    expect(completed, isFalse);

    // Release persistence -> completion succeeds cleanly.
    writeGate.complete(true);
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(container.read(eduOnboardingProvider).profile.completed, isTrue);
  });

  testWidgets('surfaces honest error banner and retries cleanly when save fails', (tester) async {
    var shouldSucceed = false;
    var completed = false;
    EduOnboardingStarterLesson? launched;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async => shouldSucceed),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            syncBookshelfOnComplete: false,
            onLaunchStarterLesson: (lesson) => launched = lesson,
            onComplete: () => completed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Reach Ready step.
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    // First attempt fails -> must NOT call onComplete or onLaunchStarterLesson!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
    await tester.pumpAndSettle();

    expect(completed, isFalse);
    expect(launched, isNull);
    expect(container.read(eduOnboardingProvider).profile.completed, isFalse);
    expect(find.byKey(const ValueKey('edu-wizard-save-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-wizard-retry')), findsOneWidget);

    // Storage recovers -> tapping Retry succeeds and preserves launchStarter intent!
    shouldSucceed = true;
    await tester.tap(find.byKey(const ValueKey('edu-wizard-retry')));
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(launched, isNotNull);
    expect(container.read(eduOnboardingProvider).profile.completed, isTrue);
  });

  testWidgets('mobile 3-step mode starts directly at study goal and skip preserves existing surface & bookshelf', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(eduBoardActiveSurfaceProvider.notifier).select(EduBoardSurface.whiteboard);

    var done = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            syncBookshelfOnComplete: true,
            onComplete: () => done = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-wizard-step-goal')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    // Skip must keep existing surface and NOT create bookshelf subjects.
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.whiteboard);
    expect(container.read(eduBookshelfProvider).books, isEmpty);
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

  testWidgets('all wizard steps including ready page render with zero overflow at 320x640 @ 2.0x in ZH and EN', (
    tester,
  ) async {
    for (final (locale, dark) in [(const Locale('zh'), false), (const Locale('en'), true)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async => false),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('zh'), Locale('en')],
            theme: withTestFonts(applyEduStudioTheme(dark ? buildDarkTheme() : buildLightTheme())),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: EduOnboardingWizard(
              key: ValueKey('wizard-${locale.languageCode}'),
              includeWelcomeSandbox: true,
              syncBookshelfOnComplete: false,
              onLaunchStarterLesson: (_) {},
              onComplete: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Step welcome overflow locale=$locale');

      // Step 0 -> Step 1 (study goal)
      await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Step goal overflow locale=$locale');

      // Step 1 -> Step 2 (studio feel)
      await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Step feel overflow locale=$locale');

      // Step 2 -> Step 3 (ready completion page)
      await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-wizard-step-ready')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Step ready overflow locale=$locale');

      // Trigger save error banner on narrow ready page and assert zero overflow too!
      await tester.tap(find.byKey(const ValueKey('edu-wizard-finish')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-wizard-save-error')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Ready page with error banner overflow locale=$locale');
    }
  });
}
