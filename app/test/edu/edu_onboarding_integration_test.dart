import 'dart:io';

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_wizard.dart';
import 'package:dsh_app/ui/onboarding/onboarding_flow.dart';
import 'package:dsh_app/ui/onboarding/welcome_page.dart';
import 'package:dsh_app/ui/shell/root_gate.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

class _FakeThisComputer extends ThisComputerController {
  @override
  ThisComputer build() => const ThisComputer(phase: ThisComputerPhase.ready);
  @override
  Future<void> retry() async {}
  @override
  Future<void> pair() async {}
  @override
  Future<void> cancelPairing() async {}
  @override
  Future<void> join(String link) async {}
  @override
  Future<void> rename(String name) async {}
  @override
  Future<void> remove(String deviceId) async {}
}

class _FakeRuntime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() => const LocalRuntimeState(
    loaded: true,
    status: RuntimeStatus(phase: RuntimePhase.installing, bundledVersion: 'r5'),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Mobile/tablet EDU unpack-time studio forging routing', () {
    const fresh = OnboardingPrefs(loaded: true, welcomeSeen: true, officialChannelsSeen: true);
    const installing = RuntimeStatus(phase: RuntimePhase.installing, bundledVersion: 'r5');
    const missing = RuntimeStatus(phase: RuntimePhase.notInstalled, bundledVersion: 'r5');

    test('resumes SetupStep.studyProfile into OnboardingStep.studyProfile in EDU mode', () {
      expect(
        initialOnboardingStep(
          status: installing,
          hasApiKey: false,
          prefs: fresh.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: true,
        ),
        OnboardingStep.studyProfile,
      );
      expect(
        initialOnboardingStep(
          status: missing,
          hasApiKey: true,
          prefs: fresh.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: true,
        ),
        OnboardingStep.studyProfile,
      );
    });

    test('non-EDU mode skips studyProfile and preserves upstream onboarding flow', () {
      expect(
        initialOnboardingStep(
          status: installing,
          hasApiKey: false,
          prefs: fresh.copyWith(setupStep: SetupStep.slim),
          eduMode: false,
        ),
        OnboardingStep.slim,
      );
      expect(
        initialOnboardingStep(
          status: installing,
          hasApiKey: false,
          prefs: fresh.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: false,
        ),
        OnboardingStep.apiKey,
      );
    });

    testWidgets('OnboardingFlow renders EduOnboardingWizard during studyProfile step', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);

      final tmpDir = Directory.systemTemp.createTempSync('edu_onboard_flow_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      var studyDone = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduEditionProvider.overrideWithValue(true),
            localRuntimeProvider.overrideWith(_FakeRuntime.new),
            eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tmpDir)),
          ],
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: OnboardingFlow(
              step: OnboardingStep.studyProfile,
              beside: true,
              chooseRuntime: true,
              onWelcomeDone: () {},
              onOfficialChannelsDone: () {},
              onRuntimeDone: () {},
              onKeyDone: () {},
              onStudyProfileDone: () => studyDone = true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(EduOnboardingWizard), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-wizard-step-goal')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
      for (var i = 0; i < 120 && !studyDone; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(studyDone, isTrue);
    });
  });

  group('WelcomePage live sandbox & DesktopFirstRun EDU upgrade', () {
    testWidgets('WelcomePage embeds live sandbox on roomy screens with zero overflow', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 860);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(true)],
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: WelcomePage(onStart: () {}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byKey(const ValueKey('edu-welcome-highlights')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-onboarding-sandbox')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DesktopFirstRun mounts interactive EduOnboardingWizard in EDU mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(tester.view.reset);

      final tmpDir = Directory.systemTemp.createTempSync('edu_desktop_first_run_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      var done = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduEditionProvider.overrideWithValue(true),
            thisComputerProvider.overrideWith(_FakeThisComputer.new),
            eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tmpDir)),
          ],
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: Scaffold(body: DesktopFirstRun(onDone: () => done = true)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('edu-desktop-first-run')), findsOneWidget);
      expect(find.byType(EduOnboardingWizard), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-onboarding-sandbox')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
      for (var i = 0; i < 120 && !done; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(done, isTrue);
    });
  });

  group('EduStudyDesk progressive first-day checklist integration', () {
    testWidgets('renders checklist when active and hides it in compactRail', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 900);
      addTearDown(tester.view.reset);

      EduFirstDayMilestone? tapped;
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Scaffold(
            body: EduStudyDesk(
              onboardingProfile: const EduOnboardingProfile(completed: true),
              onTriggerMilestone: (m) => tapped = m,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);
      final item = find.byKey(const ValueKey('edu-checklist-item-passFirstClosedBook'));
      await tester.ensureVisible(item);
      await tester.pump();
      await tester.tap(item);
      await tester.pump();
      expect(tapped, EduFirstDayMilestone.passFirstClosedBook);

      // Compact rail mode omits the checklist to preserve split-rail calmness.
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: const Scaffold(
            body: EduStudyDesk(
              compactRail: true,
              onboardingProfile: EduOnboardingProfile(completed: true),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);
    });
  });
}
