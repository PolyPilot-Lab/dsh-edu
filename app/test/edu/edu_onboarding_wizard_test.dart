import 'dart:async';
import 'dart:convert';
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

class _SlowThemeSettingsController extends SettingsController {
  _SlowThemeSettingsController({this.initialThemeMode = ThemeMode.light});

  final ThemeMode initialThemeMode;
  Completer<void>? nextSetThemeGate;
  final recordedThemes = <ThemeMode>[];

  @override
  AppSettings build() => AppSettings(loaded: true, themeMode: initialThemeMode);

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    recordedThemes.add(mode);
    final gate = nextSetThemeGate;
    if (gate != null) {
      nextSetThemeGate = null;
      await gate.future;
    }
    state = state.copyWith(themeMode: mode);
  }
}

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
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('edu-wizard-finish'))).onPressed, isNull);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('edu-wizard-back'))).onPressed, isNull);
  });

  testWidgets('successful Skip keeps the outgoing wizard locked through a late pointer up', (tester) async {
    var writes = 0;
    var completions = 0;
    // The switcher keys its transitions by child key. Keep the outgoing
    // wizard mounted until the fade completes so stale callbacks are exercised.
    const destination = ValueKey('after-skip');
    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async {
          writes++;
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: StatefulBuilder(
            builder: (context, update) => AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: completions == 0
                  ? EduOnboardingWizard(includeWelcomeSandbox: false, onComplete: () => update(() => completions++))
                  : const SizedBox.shrink(key: destination),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chip = find.byKey(const ValueKey('edu-wizard-subject-线性代数'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    final tap = tester.widget<InkWell>(find.descendant(of: chip, matching: find.byType(InkWell))).onTap!;
    final skip = find.byKey(const ValueKey('edu-wizard-skip'));
    final skipAgain = tester.widget<TextButton>(skip).onPressed!;
    final held = await tester.startGesture(tester.getCenter(chip));
    await tester.tap(skip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(completions, 1);
    expect(find.byKey(destination), findsOneWidget);
    expect(tester.widget<TextButton>(skip).onPressed, isNull);
    final saved = container.read(eduOnboardingProvider).profile;
    expect(saved.skipped, isTrue);

    await held.up();
    tap();
    skipAgain();
    await tester.pumpAndSettle();
    expect(completions, 1);
    expect(find.byType(EduOnboardingWizard), findsNothing);
    expect(writes, 1);
    expect(container.read(eduOnboardingProvider).profile, saved);
  });

  testWidgets('failed voice opt-out blocks a queued starter launch and Retry saves the requested value first', (
    tester,
  ) async {
    final firstWrite = Completer<bool>();
    final writes = <EduOnboardingProfile>[];
    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
          writes.add(EduOnboardingProfile.tryFromJson(value)!);
          if (writes.length == 1) return firstWrite.future;
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);
    var completions = 0;
    final voiceAtLaunch = <bool>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            syncBookshelfOnComplete: false,
            onComplete: () => completions++,
            onLaunchStarterLesson: (_) {
              voiceAtLaunch.add(container.read(eduOnboardingProvider).profile.voiceLecturingEnabled);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('edu-wizard-next'));
    await tester.tap(next);
    await tester.pumpAndSettle();
    final voice = find.byKey(const ValueKey('edu-wizard-voice-switch'));
    await tester.ensureVisible(voice);
    await tester.pumpAndSettle();
    await tester.tap(voice);
    await tester.pumpAndSettle();
    expect(writes.single.voiceLecturingEnabled, isFalse);
    await tester.tap(next);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
    await tester.pump();
    firstWrite.complete(false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-wizard-save-error')), findsOneWidget);
    expect(completions, 0);
    expect(voiceAtLaunch, isEmpty);
    expect(writes, hasLength(1));
    expect(container.read(eduOnboardingProvider).profile.completed, isFalse);

    await tester.tap(find.byKey(const ValueKey('edu-wizard-retry')));
    await tester.pumpAndSettle();
    expect(writes.map((p) => p.completed), [false, false, true]);
    expect(writes.every((p) => !p.voiceLecturingEnabled), isTrue);
    expect(voiceAtLaunch, [false]);
    expect(completions, 1);
  });

  testWidgets('R1: blocked subject toggle + immediate launch uses committed queued profile for starter & surface', (
    tester,
  ) async {
    final firstEditGate = Completer<bool>();
    var writeCalls = 0;
    EduOnboardingStarterLesson? launchedLesson;
    var completed = false;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
          writeCalls++;
          if (writeCalls == 1) {
            final ok = await firstEditGate.future;
            if (!ok) return false;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        }),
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
            onLaunchStarterLesson: (lesson) => launchedLesson = lesson,
            onComplete: () => completed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Advance to ready step while subjects are still default (['高等数学', ...]).
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    // Queue a blocked subject + paper edit in the controller, then immediately launch starter lesson!
    final editFuture = container.read(eduOnboardingProvider.notifier).setSubjects(['线性代数']);
    final paperFuture = container.read(eduOnboardingProvider.notifier).setPaperStyle(EduPaperPreference.chalkboard);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
    await tester.pump();

    // Release the blocked first edit; completeOnboarding must wait for both queued edits and use committed values!
    firstEditGate.complete(true);
    await editFuture;
    await paperFuture;
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(launchedLesson?.id, 'starter-linalg-vectors');
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.chalkboard);
    expect(container.read(eduOnboardingProvider).profile.subjects, ['线性代数']);
  });

  testWidgets('R1: slow save locks PopScope, keyboard focus, and statusFooter actions', (tester) async {
    final writeGate = Completer<bool>();
    var footerTapped = 0;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => writeGate.future),
      ],
    );
    addTearDown(container.dispose);

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navKey,
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('open-replay'),
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (routeCtx) => EduOnboardingWizard(
                        includeWelcomeSandbox: false,
                        isReplay: true,
                        syncBookshelfOnComplete: false,
                        statusFooter: TextButton(
                          key: const ValueKey('wizard-footer-action'),
                          onPressed: () => footerTapped++,
                          child: const Text('Footer Action'),
                        ),
                        onComplete: () => Navigator.of(routeCtx).pop(),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('open-replay')));
    await tester.pumpAndSettle();

    // Focus custom subject text field, then step to Ready and start slow save.
    final customField = find.byKey(const ValueKey('edu-wizard-custom-subject-field'));
    await tester.ensureVisible(customField);
    await tester.pumpAndSettle();
    await tester.tap(customField);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    final footer = find.byKey(const ValueKey('wizard-footer-action'));
    final held = await tester.startGesture(tester.getCenter(footer));
    await tester.tap(find.byKey(const ValueKey('edu-wizard-finish')));
    await tester.pump();
    await held.up();
    await tester.pump();
    expect(footerTapped, 0);

    // PopScope must block popping the replayed wizard route mid-save (both maybePop & system back).
    await navKey.currentState!.maybePop();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(EduOnboardingWizard), findsOneWidget);

    // Status footer button must be absorbed/locked mid-save.
    await tester.tap(find.byKey(const ValueKey('wizard-footer-action')), warnIfMissed: false);
    await tester.pump();
    expect(footerTapped, 0);

    // Keyboard focus must be released (no active EditableText focus).
    expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText, isFalse);

    // Release save -> closes route cleanly.
    writeGate.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(EduOnboardingWizard), findsNothing);
  });

  testWidgets('R1: custom subject save failure preserves input and retries cleanly', (tester) async {
    var allowSave = false;
    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
          if (!allowSave) return false;
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        }),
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
            onComplete: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fieldFinder = find.byKey(const ValueKey('edu-wizard-custom-subject-field'));
    final addBtnFinder = find.byKey(const ValueKey('edu-wizard-add-subject-btn'));
    await tester.ensureVisible(fieldFinder);
    await tester.pumpAndSettle();
    await tester.enterText(fieldFinder, '量子光学');
    await tester.ensureVisible(addBtnFinder);
    await tester.pumpAndSettle();
    await tester.tap(addBtnFinder);
    await tester.pumpAndSettle();

    // Save failed -> text MUST be preserved in input, error & retry button shown!
    expect(tester.widget<TextField>(fieldFinder).controller?.text, '量子光学');
    expect(find.byKey(const ValueKey('edu-wizard-subject-error')), findsOneWidget);
    final retryFinder = find.byKey(const ValueKey('edu-wizard-subject-retry'));
    expect(retryFinder, findsOneWidget);
    expect(container.read(eduOnboardingProvider).profile.subjects, isNot(contains('量子光学')));

    // Storage recovers -> tapping Retry adds the subject and clears the input & error!
    allowSave = true;
    await tester.ensureVisible(retryFinder);
    await tester.pumpAndSettle();
    await tester.tap(retryFinder);
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(fieldFinder).controller?.text, isEmpty);
    expect(find.byKey(const ValueKey('edu-wizard-subject-error')), findsNothing);
    expect(container.read(eduOnboardingProvider).profile.subjects, contains('量子光学'));
  });

  testWidgets('replay mode Skip preserves original completed=true and prior preferences', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ctrl = container.read(eduOnboardingProvider.notifier);
    await ctrl.ready;
    await ctrl.setSubjects(['自动控制原理']);
    await ctrl.setTutorStyle(EduTutorStyle.strictClosedBook);
    await ctrl.setPaperStyle(EduPaperPreference.plain);
    await ctrl.completeOnboarding(syncBookshelf: false);

    var closed = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            isReplay: true,
            syncBookshelfOnComplete: false,
            onComplete: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Mutate stage during replay browsing, then tap Skip -> original completed & prefs restored!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-stage-highSchool')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    final restored = container.read(eduOnboardingProvider).profile;
    expect(restored.completed, isTrue);
    expect(restored.skipped, isFalse);
    expect(restored.subjects, ['自动控制原理']);
    expect(restored.tutorStyle, EduTutorStyle.strictClosedBook);
    expect(restored.paperStyle, EduPaperPreference.plain);
  });

  testWidgets('replay Skip waits for in-flight first edit & slow theme write, restoring both via queue', (
    tester,
  ) async {
    const prior = EduOnboardingProfile(
      completed: true,
      skipped: false,
      subjects: ['自动控制原理'],
      tutorStyle: EduTutorStyle.strictClosedBook,
      paperStyle: EduPaperPreference.plain,
      updatedAtIso: '2027-01-01T00:00:00.000Z',
    );
    SharedPreferences.setMockInitialValues({
      EduOnboardingController.prefsKey: jsonEncode(prior.toJson()),
    });

    final slowEditGate = Completer<bool>();
    final slowThemeGate = Completer<void>();
    var writeCalls = 0;
    late _SlowThemeSettingsController slowSettings;

    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => slowSettings = _SlowThemeSettingsController(initialThemeMode: ThemeMode.light)),
        eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
          writeCalls++;
          if (writeCalls == 1) {
            if (!await slowEditGate.future) return false;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(eduOnboardingProvider.notifier).ready;

    var closed = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            isReplay: true,
            syncBookshelfOnComplete: false,
            onComplete: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Advance to Studio Feel, trigger a slow first profile edit AND slow Dark theme write,
    // then immediately tap Skip while state.profile STILL equals prior!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    slowSettings.nextSetThemeGate = slowThemeGate;
    await tester.tap(find.byKey(const ValueKey('edu-wizard-tutor-examSprint')));
    await tester.pump();
    final darkChip = find.byKey(const ValueKey('edu-wizard-theme-dark'));
    await tester.ensureVisible(darkChip);
    await tester.tap(darkChip);
    await tester.pump();

    // Profile & theme have NOT mutated in state yet because both writes are still in flight.
    expect(container.read(eduOnboardingProvider).profile, prior);
    expect(container.read(settingsProvider).themeMode, ThemeMode.light);

    // Tapping Skip MUST NOT exit early; it must wait for both queued writes and restore prior!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pump();
    expect(closed, isFalse);

    slowEditGate.complete(true);
    await tester.pump();
    // Still waiting on slow theme write before closing!
    expect(closed, isFalse);

    slowThemeGate.complete();
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(container.read(eduOnboardingProvider).profile, prior);
    expect(container.read(settingsProvider).themeMode, ThemeMode.light);
    expect(slowSettings.recordedThemes, [ThemeMode.dark, ThemeMode.light]);
    final prefs = await SharedPreferences.getInstance();
    expect(EduOnboardingProfile.tryFromJson(prefs.getString(EduOnboardingController.prefsKey)), prior);
  });

  testWidgets('replay system back runs queued restore and awaits theme write before popping route', (tester) async {
    const prior = EduOnboardingProfile(
      completed: true,
      skipped: false,
      subjects: ['线性代数'],
      tutorStyle: EduTutorStyle.strictClosedBook,
      updatedAtIso: '2027-01-01T00:00:00.000Z',
    );
    SharedPreferences.setMockInitialValues({
      EduOnboardingController.prefsKey: jsonEncode(prior.toJson()),
    });

    final slowEditGate = Completer<bool>();
    final slowThemeGate = Completer<void>();
    var writeCalls = 0;
    late _SlowThemeSettingsController slowSettings;

    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(() => slowSettings = _SlowThemeSettingsController(initialThemeMode: ThemeMode.light)),
        eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
          writeCalls++;
          if (writeCalls == 1) {
            if (!await slowEditGate.future) return false;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(eduOnboardingProvider.notifier).ready;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('open-replay-back'),
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (routeCtx) => EduOnboardingWizard(
                        includeWelcomeSandbox: false,
                        isReplay: true,
                        syncBookshelfOnComplete: false,
                        onComplete: () => Navigator.of(routeCtx).pop(),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('open-replay-back')));
    await tester.pumpAndSettle();
    expect(find.byType(EduOnboardingWizard), findsOneWidget);

    // Go to Studio Feel, trigger slow profile + theme edits, then trigger system back!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
    await tester.pumpAndSettle();

    slowSettings.nextSetThemeGate = slowThemeGate;
    await tester.tap(find.byKey(const ValueKey('edu-wizard-tutor-examSprint')));
    await tester.pump();
    final darkChip = find.byKey(const ValueKey('edu-wizard-theme-dark'));
    await tester.ensureVisible(darkChip);
    await tester.tap(darkChip);
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    // Route MUST stay mounted while queued profile restore & theme write are pending!
    expect(find.byType(EduOnboardingWizard), findsOneWidget);

    slowEditGate.complete(true);
    await tester.pump();
    expect(find.byType(EduOnboardingWizard), findsOneWidget);

    slowThemeGate.complete();
    await tester.pumpAndSettle();

    expect(find.byType(EduOnboardingWizard), findsNothing);
    expect(container.read(eduOnboardingProvider).profile, prior);
    expect(container.read(settingsProvider).themeMode, ThemeMode.light);
    expect(slowSettings.recordedThemes, [ThemeMode.dark, ThemeMode.light]);
  });

  testWidgets('cross-moment gesture: pointer down on subject -> system back blocks restore -> pointer up never queues toggleSubject', (
    tester,
  ) async {
    const prior = EduOnboardingProfile(
      completed: true,
      skipped: false,
      subjects: ['高等数学'],
      tutorStyle: EduTutorStyle.strictClosedBook,
      updatedAtIso: '2027-01-01T00:00:00.000Z',
    );
    SharedPreferences.setMockInitialValues({
      EduOnboardingController.prefsKey: jsonEncode(prior.toJson()),
    });

    final restoreWriteStarted = Completer<void>();
    final restoreWriteGate = Completer<bool>();
    var writeCalls = 0;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
          writeCalls++;
          if (writeCalls == 2) {
            restoreWriteStarted.complete();
            if (!await restoreWriteGate.future) return false;
          }
          final prefs = await SharedPreferences.getInstance();
          return prefs.setString(key, value);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(eduOnboardingProvider.notifier).ready;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('open-replay-cross-gesture'),
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (routeCtx) => EduOnboardingWizard(
                        includeWelcomeSandbox: false,
                        isReplay: true,
                        syncBookshelfOnComplete: false,
                        onComplete: () => Navigator.of(routeCtx).pop(),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('open-replay-cross-gesture')));
    await tester.pumpAndSettle();

    // First make one normal edit (write #1) so restoreProfile actually performs write #2 and blocks on restoreWriteGate.
    await tester.tap(find.byKey(const ValueKey('edu-wizard-subject-大学物理')));
    await tester.pumpAndSettle();
    expect(writeCalls, 1);

    // Hold pointer DOWN on another subject chip ('线性代数') BEFORE triggering system back!
    final subjectChip = find.byKey(const ValueKey('edu-wizard-subject-线性代数'));
    await tester.ensureVisible(subjectChip);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(subjectChip));
    await tester.pump();

    // Trigger system back while finger is still held down -> _finishing becomes true & restoreProfile blocks on write #2.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await restoreWriteStarted.future;
    expect(find.byType(EduOnboardingWizard), findsOneWidget);

    // Lift pointer UP while restoreProfile is still blocked (bypasses AbsorbPointer -> hits synchronous _busy guard!).
    await gesture.up();
    await tester.pump();

    // Release restoreProfile -> route pops and NO write #3 (toggleSubject) was ever queued!
    restoreWriteGate.complete(true);
    await tester.pumpAndSettle();

    expect(find.byType(EduOnboardingWizard), findsNothing);
    expect(writeCalls, 2);
    expect(container.read(eduOnboardingProvider).profile, prior);
    final prefs = await SharedPreferences.getInstance();
    expect(EduOnboardingProfile.tryFromJson(prefs.getString(EduOnboardingController.prefsKey)), prior);
  });

  testWidgets('initial read failure blocks replay editing, avoids default snapshot, and unlocks after retry', (
    tester,
  ) async {
    const saved = EduOnboardingProfile(
      completed: true,
      skipped: false,
      subjects: ['信号与系统'],
      tutorStyle: EduTutorStyle.strictClosedBook,
      updatedAtIso: '2027-01-01T00:00:00.000Z',
    );
    final savedJson = jsonEncode(saved.toJson());
    var failRead = true;
    var writeCalls = 0;
    String? lastWritten = savedJson;

    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsReaderProvider.overrideWithValue((_) async {
          if (failRead) throw StateError('transient read failure');
          return lastWritten;
        }),
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
          writeCalls++;
          lastWritten = value;
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);

    var closed = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            includeWelcomeSandbox: false,
            isReplay: true,
            syncBookshelfOnComplete: false,
            onComplete: () => closed = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Hydrate failed -> error banner + retry shown, Next disabled, editing absorbed, zero writes!
    expect(find.byKey(const ValueKey('edu-wizard-hydrate-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-wizard-hydrate-retry')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-stage-highSchool')), warnIfMissed: false);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(writeCalls, 0);
    expect(find.byKey(const ValueKey('edu-wizard-stage-highSchool')), findsOneWidget);

    // Retry succeeds -> real saved profile loads, becomes replay baseline, and unlocks editing!
    failRead = false;
    await tester.tap(find.byKey(const ValueKey('edu-wizard-hydrate-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-wizard-hydrate-error')), findsNothing);
    expect(container.read(eduOnboardingProvider).profile, saved);

    // Edit stage, then Skip -> restores real ['信号与系统'] profile (NEVER default profile)!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-stage-highSchool')));
    await tester.pumpAndSettle();
    expect(container.read(eduOnboardingProvider).profile.stage, EduStudyStage.highSchool);

    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(container.read(eduOnboardingProvider).profile, saved);
    expect(EduOnboardingProfile.tryFromJson(lastWritten), saved);

    // Also verify cancelling replay directly while hydrateFailed performs ZERO writes to storage!
    failRead = true;
    var writeCalls2 = 0;
    final container2 = ProviderContainer(
      overrides: [
        eduOnboardingPrefsReaderProvider.overrideWithValue((_) async => throw StateError('still failing')),
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async {
          writeCalls2++;
          return true;
        }),
      ],
    );
    addTearDown(container2.dispose);

    var closed2 = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container2,
        child: MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: EduOnboardingWizard(
            key: const ValueKey('wizard-hydrate-failed-cancel'),
            includeWelcomeSandbox: false,
            isReplay: true,
            syncBookshelfOnComplete: false,
            onComplete: () => closed2 = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
    await tester.pumpAndSettle();
    expect(closed2, isTrue);
    expect(writeCalls2, 0);
  });

  testWidgets('_addingSubject blocks Next, Skip & system back so failed custom subject keeps draft & error visible', (
    tester,
  ) async {
    final addGate = Completer<bool>();
    final container = ProviderContainer(
      overrides: [
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => addGate.future),
      ],
    );
    addTearDown(container.dispose);

    var completed = false;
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

    final fieldFinder = find.byKey(const ValueKey('edu-wizard-custom-subject-field'));
    final addBtnFinder = find.byKey(const ValueKey('edu-wizard-add-subject-btn'));
    await tester.ensureVisible(fieldFinder);
    await tester.pumpAndSettle();
    await tester.enterText(fieldFinder, '数值分析');
    await tester.ensureVisible(addBtnFinder);
    await tester.pumpAndSettle();
    await tester.tap(addBtnFinder);
    await tester.pump();

    // While custom subject write is in flight, Next, Skip, and system back MUST all be blocked!
    await tester.tap(find.byKey(const ValueKey('edu-wizard-next')), warnIfMissed: false);
    await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')), warnIfMissed: false);
    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(completed, isFalse);
    expect(find.byKey(const ValueKey('edu-wizard-custom-subject-field')), findsOneWidget);

    // Save fails -> student stays on Study Goal with draft preserved and inline error + Retry shown!
    addGate.complete(false);
    await tester.pumpAndSettle();

    expect(completed, isFalse);
    expect(find.byKey(const ValueKey('edu-wizard-custom-subject-field')), findsOneWidget);
    expect(tester.widget<TextField>(fieldFinder).controller?.text, '数值分析');
    expect(find.byKey(const ValueKey('edu-wizard-subject-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-wizard-subject-retry')), findsOneWidget);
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
