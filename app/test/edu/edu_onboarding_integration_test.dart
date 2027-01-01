import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_launch.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_wizard.dart';
import 'package:dsh_app/ui/onboarding/onboarding_flow.dart';
import 'package:dsh_app/ui/onboarding/welcome_page.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/shell/root_gate.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../onboarding/local_optional_support.dart';
import '../onboarding/parallel_setup_support.dart';
import '../remote/support/fake_ssh.dart';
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

class _InMemoryBookshelfRepo extends EduBookshelfRepository {
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async {
    _state = state;
  }

  @override
  Future<void> clear() async {
    _state = EduBookshelfState.empty;
  }
}

const _seenPrefs = OnboardingPrefs(loaded: true, welcomeSeen: true, officialChannelsSeen: true);
const _capsuleKey = ValueKey('setup-capsule');

void main() {
  setUp(() {
    useSavedHost();
  });

  group('RootGate EDU parallel unpack resume, existing-user safety & remote non-unpack', () {
    test('resumes SetupStep.studyProfile into OnboardingStep.studyProfile in EDU mode only', () {
      expect(
        initialOnboardingStep(
          status: installingStatus,
          hasApiKey: false,
          prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: true,
        ),
        OnboardingStep.studyProfile,
      );
      expect(
        initialOnboardingStep(
          status: missingStatus,
          hasApiKey: true,
          prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: true,
        ),
        OnboardingStep.studyProfile,
      );
      expect(
        initialOnboardingStep(
          status: installingStatus,
          hasApiKey: false,
          prefs: _seenPrefs.copyWith(setupStep: SetupStep.slim),
          eduMode: false,
        ),
        OnboardingStep.slim,
      );
      expect(
        initialOnboardingStep(
          status: installingStatus,
          hasApiKey: false,
          prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
          eduMode: false,
        ),
        OnboardingStep.apiKey,
      );
    });

    testWidgets('RootGate restoring SetupStep.studyProfile keeps _beside=true, shows capsule, and resumes unpack', (
      tester,
    ) async {
      final repo = _InMemoryBookshelfRepo();
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          eduBookshelfRepoProvider.overrideWithValue(repo),
        ],
      );

      expect(find.byType(EduOnboardingWizard), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-wizard-step-goal')), findsOneWidget);
      // Parallel unpack MUST be preserved on resume!
      expect(find.byKey(_capsuleKey), findsOneWidget);
      expect(rig.runtime.calls, ['install']);
      expect(rig.prefs.setupStep, SetupStep.studyProfile);

      rig.runtime.unpack(0.45);
      await frames(tester, 3);
      expect(
        find.descendant(of: find.byKey(_capsuleKey), matching: find.text('运行环境 45%')),
        findsOneWidget,
      );
    });

    testWidgets('existing EDU user with installed runtime & key goes straight home untouched', (tester) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: stoppedStatus),
        prefs: _seenPrefs,
        settings: const AppSettings(loaded: true, apiKey: 'sk-existing-edu-user', autoStartLocal: false),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
        ],
      );

      expect(find.text('home'), findsOneWidget);
      expect(find.byType(OnboardingFlow), findsNothing);
      expect(find.byType(EduOnboardingWizard), findsNothing);
      expect(rig.runtime.calls, isEmpty);
    });

    testWidgets('remote host in EDU mode (localDeclined=true) goes straight home and never triggers local unpack', (
      tester,
    ) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: _seenPrefs.copyWith(localDeclined: true, setupStep: SetupStep.studyProfile),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
        ],
      );

      expect(find.text('home'), findsOneWidget);
      expect(find.byType(OnboardingFlow), findsNothing);
      expect(rig.runtime.calls, isEmpty);
      expect(rig.prefs.setupStep, isNull);
    });

    testWidgets('picking 远程主机 interactively in EDU mode goes straight home with zero local unpack', (tester) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: _seenPrefs,
        overrides: [
          eduEditionProvider.overrideWithValue(true),
        ],
      );

      await tester.tap(find.byKey(const ValueKey('runtime-option-remote')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, '继续'));
      await frames(tester);
      expect(find.byType(RemoteScreen), findsOneWidget);

      final host = find.text('电脑').last;
      await tester.scrollUntilVisible(host, 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(host);
      await frames(tester);

      expect(find.byType(RemoteScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(rig.container.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
      expect(rig.prefs.localDeclined, isTrue);
      expect(rig.runtime.calls, isEmpty);
    });
  });

  group('Real ChatScreen -> EduStudyDesk first-day checklist, milestones, replay & starter board', () {
    testWidgets('existing EDU user without persisted onboarding profile sees Study Desk with NO checklist nag', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 8);

      expect(find.byType(EduStudyDesk), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);
    });

    testWidgets('ChatScreen wires real checklist, starter board launch, material import & ledger pass milestones', (
      tester,
    ) async {
      const savedProfile = EduOnboardingProfile(
        completed: true,
        skipped: false,
        stage: EduStudyStage.postgrad,
        subjects: ['高等数学'],
        tutorStyle: EduTutorStyle.strictClosedBook,
        voiceLecturingEnabled: false,
      );
      SharedPreferences.setMockInitialValues({
        EduOnboardingController.prefsKey: jsonEncode(savedProfile.toJson()),
      });

      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final repo = _InMemoryBookshelfRepo();
      var currentLedger = StudyLedger.empty;
      final harness = ChatHarness();

      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const ChatScreen(),
            ),
          ),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(repo),
            studyLedgerProvider.overrideWith((ref) async {
              ref.watch(studyLedgerRevisionProvider);
              return currentLedger;
            }),
          ],
        ),
      );
      await pumpFrames(tester, 10);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      await container.read(eduOnboardingProvider.notifier).ready;
      await pumpFrames(tester, 6);

      // 1. Checklist is genuinely wired into ChatScreen's EduStudyDesk.
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);
      expect(find.text('首日上手 3 步体验（0/3）'), findsOneWidget);

      // 2. Tapping milestone 1 launches the real starter interactive board honoring voiceLecturingEnabled=false
      //    and completes tryInteractiveBoard.
      final tryBoardItem = find.byKey(const ValueKey('edu-checklist-item-tryInteractiveBoard'));
      await tester.ensureVisible(tryBoardItem);
      await pumpFrames(tester, 2);
      await tester.tap(tryBoardItem);
      await pumpFrames(tester, 6);

      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      final req = container.read(eduBoardSplitRequestProvider);
      expect(req?.doc?.id, 'starter-calculus-tangent');
      expect(req?.autoStartLecture, isFalse);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.tryInteractiveBoard),
      );

      // Close split board to return to Study Desk -> progress now 1/3.
      container.read(eduBoardSplitOpenProvider.notifier).close();
      await pumpFrames(tester, 6);
      expect(find.text('首日上手 3 步体验（1/3）'), findsOneWidget);

      // 3. Real material import onto bookshelf automatically completes importOrAskQuestion (2/3).
      final shelfNotifier = container.read(eduBookshelfProvider.notifier);
      final mathBook = await shelfNotifier.ensureSubject('高等数学');
      await shelfNotifier.addMaterial(
        mathBook.id,
        const EduMaterialRecord(
          id: 'mat-1',
          fileName: '高数期末卷.pdf',
          format: 'pdf',
          importedAt: '2027-01-01T14:00:00Z',
        ),
      );
      await pumpFrames(tester, 6);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.importOrAskQuestion),
      );
      expect(find.text('首日上手 3 步体验（2/3）'), findsOneWidget);

      // 4. Real tutorStyle directive is injected when tapping a subject chip on Study Desk.
      final subjectChip = find.byKey(EduStudyDesk.subjectChipKey(mathBook.id));
      await tester.ensureVisible(subjectChip);
      await pumpFrames(tester, 2);
      await tester.tap(subjectChip);
      await pumpFrames(tester, 4);
      final composerField = tester.widget<TextField>(find.byType(TextField).first);
      expect(composerField.controller?.text ?? '', contains(EduTutorStyle.strictClosedBook.directiveZh));

      // 5. Real study ledger independentPass automatically completes passFirstClosedBook (3/3) and hides checklist.
      currentLedger = const StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/第1题',
            subject: '高等数学',
            title: '第1题',
            sessionId: 's1',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2027-01-01T14:05:00Z',
          ),
        ],
      );
      bumpStudyLedger(container);
      await pumpFrames(tester, 8);

      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.passFirstClosedBook),
      );
      expect(container.read(eduOnboardingProvider).profile.isChecklistAllDone, isTrue);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);
    });

    testWidgets('ChatScreen supports dismissing and replaying onboarding from the Study Desk checklist', (
      tester,
    ) async {
      const savedProfile = EduOnboardingProfile(completed: true, skipped: false, subjects: ['线性代数']);
      SharedPreferences.setMockInitialValues({
        EduOnboardingController.prefsKey: jsonEncode(savedProfile.toJson()),
      });

      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 10);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      await container.read(eduOnboardingProvider.notifier).ready;
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);

      // Replay opens EduOnboardingWizard modal route cleanly.
      final replayBtn = find.byKey(const ValueKey('edu-checklist-replay'));
      await tester.ensureVisible(replayBtn);
      await pumpFrames(tester, 2);
      await tester.tap(replayBtn);
      await pumpFrames(tester, 8);
      expect(find.byType(EduOnboardingWizard), findsOneWidget);

      // Pop back via Navigator so checklist remains active, then verify Dismiss persists.
      Navigator.of(tester.element(find.byType(EduOnboardingWizard))).pop();
      await pumpFrames(tester, 8);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);

      final dismissBtn = find.byKey(const ValueKey('edu-checklist-dismiss'));
      await tester.ensureVisible(dismissBtn);
      await pumpFrames(tester, 2);
      await tester.tap(dismissBtn);
      await pumpFrames(tester, 6);

      expect(container.read(eduOnboardingProvider).profile.checklistDismissed, isTrue);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);
    });

    testWidgets('ChatScreen automatically opens pending starter lesson queued from onboarding wizard', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness();
      final starter = eduStarterLessonFor(subject: '线性代数');

      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: const ChatScreen(),
            ),
          ),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 6);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(eduPendingStarterLessonProvider.notifier).queue(starter);
      await pumpFrames(tester, 6);

      expect(container.read(eduPendingStarterLessonProvider), isNull);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      expect(container.read(eduBoardSplitRequestProvider)?.doc?.id, 'starter-linalg-vectors');
    });
  });

  group('WelcomePage live sandbox & DesktopFirstRun EDU upgrade', () {
    testWidgets('WelcomePage embeds live sandbox on roomy screens with zero overflow', (tester) async {
      SharedPreferences.setMockInitialValues({});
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

    testWidgets('DesktopFirstRun mounts interactive EduOnboardingWizard and queues starter lesson cleanly', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(tester.view.reset);

      final tmpDir = Directory.systemTemp.createTempSync('edu_desktop_first_run_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final container = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          thisComputerProvider.overrideWith(_FakeThisComputer.new),
          eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: () async => tmpDir)),
        ],
      );
      addTearDown(container.dispose);

      var done = false;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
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

      // Step through to Ready and launch starter lesson.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
      }
      await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
      for (var i = 0; i < 120 && !done; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(done, isTrue);
      expect(container.read(eduPendingStarterLessonProvider), isNotNull);
    });
  });
}
