import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/media_generation.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart' show QuestionOption, UserQuestion, UserQuestionRequest;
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

  @override
  Future<EduBookshelfState> update(
    EduBookshelfState Function(EduBookshelfState current) transform, {
    bool clearIfEmpty = false,
  }) async {
    final next = transform(_state);
    _state = (clearIfEmpty && next.books.isEmpty && next.activeSubjectId == null) ? EduBookshelfState.empty : next;
    return _state;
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

    testWidgets('a held progress capsule cannot open a sheet during save or after leaving the profile step', (
      tester,
    ) async {
      final save = Completer<bool>();
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => save.future),
        ],
      );
      rig.runtime.unpack(0.45);
      await frames(tester, 3);
      final capsule = find.byKey(_capsuleKey);
      final open = tester.widget<GlassSurface>(capsule).onTap!;
      final held = await tester.startGesture(tester.getCenter(capsule));
      await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
      await tester.pump();
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('edu-wizard-skip'))).onPressed, isNull);
      await held.up();
      open();
      await frames(tester, 3);
      expect(find.byKey(const ValueKey('setup-status-sheet')), findsNothing);
      expect(rig.prefs.setupStep, SetupStep.studyProfile);

      save.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      open();
      await frames(tester);
      expect(find.byKey(const ValueKey('setup-status-sheet')), findsNothing);
      expect(rig.prefs.setupStep, SetupStep.connect);
      expect(find.byType(RemoteScreen), findsNothing);
    });

    testWidgets('an open failure sheet cannot switch to a remote host once profile saving starts', (tester) async {
      final save = Completer<bool>();
      final rig = await pumpGate(
        tester,
        prefs: _seenPrefs.copyWith(setupStep: SetupStep.studyProfile),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => save.future),
        ],
      );
      rig.runtime.fail();
      await frames(tester, 3);
      final skip = tester.widget<TextButton>(find.byKey(const ValueKey('edu-wizard-skip'))).onPressed!;
      await tester.tap(find.byKey(_capsuleKey));
      await frames(tester, 6);
      final remote = find.byKey(const ValueKey('setup-use-remote'));
      expect(remote, findsOneWidget);
      skip();
      await tester.pump();
      await tester.tap(remote);
      await frames(tester);
      expect(find.byType(RemoteScreen), findsNothing);
      expect(rig.prefs.setupStep, SetupStep.studyProfile);
      save.complete(false);
      await frames(tester);
      expect(find.byKey(const ValueKey('edu-wizard-save-error')), findsOneWidget);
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
      expect(req?.doc?.steps.first.why, contains(EduTutorStyle.strictClosedBook.directiveZh));
      expect(req?.doc?.steps.any((s) => s.kind.isAssistedReveal), isFalse);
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

      // Subject navigation must leave both the existing draft and the tutor preference intact.
      final composer = find.descendant(of: find.byType(Composer), matching: find.byType(TextField));
      await tester.enterText(composer, '正在整理的笔记');
      await pumpFrames(tester, 2);
      final subjectChip = find.byKey(EduStudyDesk.subjectChipKey(mathBook.id));
      await tester.ensureVisible(subjectChip);
      await pumpFrames(tester, 2);
      await tester.tap(subjectChip);
      await pumpFrames(tester, 4);
      expect(container.read(eduBookshelfFocusSubjectProvider)?.subjectId, mathBook.id);
      expect(container.read(eduBookshelfProvider).activeSubjectId, mathBook.id);
      expect(tester.widget<TextField>(composer).controller?.text, '正在整理的笔记');
      expect(container.read(eduOnboardingProvider).profile.tutorStyle, EduTutorStyle.strictClosedBook);

      // 5a. Self-checked ledger status MUST NOT count for passFirstClosedBook!
      currentLedger = const StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/自评简答题',
            subject: '高等数学',
            title: '自评简答题',
            sessionId: 's1',
            status: StudyItemStatus.selfChecked,
            assisted: false,
            updatedAt: '2027-01-01T14:04:00Z',
          ),
        ],
      );
      bumpStudyLedger(container);
      await pumpFrames(tester, 6);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.passFirstClosedBook)),
      );
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);

      // 5b. Real study ledger independentPass automatically completes passFirstClosedBook (3/3) and hides checklist.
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
      // After checklist finishes 3/3, standalone replay entry MUST remain available on Study Desk!
      expect(find.byKey(const ValueKey('edu-desk-replay-onboarding')), findsOneWidget);
    });

    test('a joke request with 帮我讲 is still casual chat, but a real explanation counts', () {
      expect(eduCountsAsStudySubmission('帮我讲个笑话'), isFalse);
      expect(eduCountsAsStudySubmission('请帮我讲一个笑话吧！'), isFalse);
      expect(eduCountsAsStudySubmission('帮我讲个微积分例题'), isTrue);
    });

    testWidgets('R2: excludes ordinary chat, host questions, media generation & unaccepted drafts from importOrAskQuestion', (
      tester,
    ) async {
      const savedProfile = EduOnboardingProfile(completed: true, skipped: false, subjects: ['高等数学']);
      SharedPreferences.setMockInitialValues({
        EduOnboardingController.prefsKey: jsonEncode(savedProfile.toJson()),
      });
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness(
        session: 's1',
        states: const {'s1': ChatState(loading: false)},
      );
      const imageEntry = MediaEntry(
        namespace: 'media',
        service: MediaService(id: 'svc', label: 'Test'),
        model: MediaModel(id: 'img-1', label: 'Test Image', kind: GenerateKind.image),
      );
      final testMediaCatalog = MediaCatalog(
        entries: const [imageEntry],
        models: {imageEntry.model.id: imageEntry.model},
      );
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
            mediaCatalogProvider.overrideWithValue(testMediaCatalog),
          ],
        ),
      );
      await pumpFrames(tester, 10);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      await container.read(eduOnboardingProvider.notifier).ready;
      await pumpFrames(tester, 4);

      Future<void> sendMessage(String text) async {
        await tester.enterText(find.byType(TextField).first, text);
        await pumpFrames(tester, 2);
        await tester.tap(find.byIcon(AppIcons.send).last);
        await pumpFrames(tester, 6);
      }

      final sessionId = container.read(currentSessionProvider)!;
      final chatCtrl = harness.controllers[sessionId]!;

      // 1. Ordinary chitchat ("你好") and identity question ("你的名字是什么？") -> sent, MUST NOT mark importOrAskQuestion.
      await sendMessage('你好');
      expect(chatCtrl.sent.length, 1);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.importOrAskQuestion)),
      );
      await sendMessage('你的名字是什么？');
      expect(chatCtrl.sent.length, 2);
      await sendMessage('帮我讲个笑话');
      expect(chatCtrl.sent.length, 3);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.importOrAskQuestion)),
      );

      // 2. Host singleQuestion answer -> MUST NOT mark importOrAskQuestion.
      chatCtrl.emit(
        const ChatState(
          loading: false,
          questions: [
            UserQuestionRequest(
              eventId: 'q1',
              sessionId: 's1',
              questions: [
                UserQuestion(
                  id: 'p1',
                  question: '你想先看哪一章？',
                  options: [QuestionOption('第一章', '导数')],
                ),
              ],
            ),
          ],
        ),
      );
      await pumpFrames(tester, 4);
      await sendMessage('第一章');
      expect(chatCtrl.answers, isNotEmpty);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.importOrAskQuestion)),
      );
      chatCtrl.emit(const ChatState(loading: false));
      await pumpFrames(tester, 4);

      // 3. Media generation mode -> actually sent through _send(), MUST NOT mark importOrAskQuestion.
      container
          .read(generateModeProvider.notifier)
          .set(sessionId, GenerateParams(kind: GenerateKind.image, model: imageEntry.ref));
      await pumpFrames(tester, 2);
      await sendMessage('帮我讲解微积分并画一张示意图');
      expect(chatCtrl.sent.length, 4);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.importOrAskQuestion)),
      );
      container.read(generateModeProvider.notifier).set(sessionId, null);
      await pumpFrames(tester, 2);

      // 4. Unaccepted draft left in composer (not sent) -> MUST NOT mark importOrAskQuestion.
      const hintDerivativePrompt =
          '我有一道卡住的题，先帮我只给一步提示，不要直接给完整答案：求 f(x) = x^2 * sin(x) 的导数';
      // Confirm whiteboard recommendation skips this hint-only prompt, while study scoring still counts it!
      expect(detectEduLearningIntent(hintDerivativePrompt).isLearning, isFalse);
      await tester.enterText(find.byType(TextField).first, hintDerivativePrompt);
      await pumpFrames(tester, 4);
      expect(chatCtrl.sent.length, 4);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        isNot(contains(EduFirstDayMilestone.importOrAskQuestion)),
      );

      // 5. Sending Study Desk "只给一步提示" + real derivative problem -> marks importOrAskQuestion!
      await tester.tap(find.byIcon(AppIcons.send).last);
      await pumpFrames(tester, 6);
      expect(chatCtrl.sent.length, 5);
      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.importOrAskQuestion),
      );
    });

    testWidgets('R2: tapping an inline EduBoardBlock card directly marks tryInteractiveBoard', (tester) async {
      const savedProfile = EduOnboardingProfile(completed: true, skipped: false, subjects: ['高等数学']);
      SharedPreferences.setMockInitialValues({
        EduOnboardingController.prefsKey: jsonEncode(savedProfile.toJson()),
      });
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);
      await container.read(eduOnboardingProvider.notifier).ready;

      final starter = eduStarterLessonFor(subject: '高等数学');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
            home: Scaffold(
              body: Center(
                child: EduBoardBlock(
                  source: starter.boardJson,
                  closed: true,
                ),
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester, 6);

      await tester.tap(find.byType(EduBoardBlock));
      await pumpFrames(tester, 6);

      expect(
        container.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.tryInteractiveBoard),
      );
    });

    testWidgets('R2: 320dp standalone Study Desk keeps checklist reachable while compactRail still omits it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      EduFirstDayMilestone? tapped;
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: Scaffold(
            body: EduStudyDesk(
              compactRail: false,
              onboardingProfile: const EduOnboardingProfile(completed: true, skipped: false),
              onTriggerMilestone: (m) => tapped = m,
            ),
          ),
        ),
      );
      await pumpFrames(tester, 8);

      final checklist = find.byKey(const ValueKey('edu-first-day-checklist'));
      expect(checklist, findsOneWidget);
      final item = find.byKey(const ValueKey('edu-checklist-item-tryInteractiveBoard'));
      await tester.ensureVisible(item);
      await pumpFrames(tester, 2);
      await tester.tap(item);
      await pumpFrames(tester, 2);
      expect(tapped, EduFirstDayMilestone.tryInteractiveBoard);
      expect(tester.takeException(), isNull);

      // Split-rail (compactRail: true) still omits checklist.
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          home: const Scaffold(
            body: EduStudyDesk(
              compactRail: true,
              onboardingProfile: EduOnboardingProfile(completed: true, skipped: false),
            ),
          ),
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);
    });

    test('R3: eduDeskPromptWithTutorStyle gates on loaded && completed && !skipped and enforces closedBook no-hint', () {
      const base = '请出一道复测题，不要提示。';
      // Remote user who only interacted with Welcome sandbox (completed=false) must NOT get tutor injection.
      const sandboxOnly = EduOnboardingState(
        loaded: true,
        hasPersistedProfile: true,
        profile: EduOnboardingProfile(
          completed: false,
          skipped: false,
          sandboxInteractions: {'equation'},
          tutorStyle: EduTutorStyle.socratic,
        ),
      );
      expect(eduDeskPromptWithTutorStyle(base, sandboxOnly), base);

      // Unloaded or skipped must NOT inject.
      const unloaded = EduOnboardingState(
        loaded: false,
        hasPersistedProfile: true,
        profile: EduOnboardingProfile(completed: true, skipped: false),
      );
      expect(eduDeskPromptWithTutorStyle(base, unloaded), base);
      const skipped = EduOnboardingState(
        loaded: true,
        hasPersistedProfile: true,
        profile: EduOnboardingProfile(completed: true, skipped: true),
      );
      expect(eduDeskPromptWithTutorStyle(base, skipped), base);

      // Completed Socratic user: normal prompt uses Socratic directive, closedBook puts no-hint FIRST without step hint!
      const completedSocratic = EduOnboardingState(
        loaded: true,
        hasPersistedProfile: true,
        profile: EduOnboardingProfile(
          completed: true,
          skipped: false,
          tutorStyle: EduTutorStyle.socratic,
        ),
      );
      expect(
        eduDeskPromptWithTutorStyle(base, completedSocratic, closedBook: false),
        contains(EduTutorStyle.socratic.directiveZh),
      );
      final closedBookPrompt = eduDeskPromptWithTutorStyle(base, completedSocratic, closedBook: true);
      expect(closedBookPrompt, contains('闭卷禁提示优先'));
      expect(closedBookPrompt, isNot(contains('先只给下一步切入提示')));
    });

    testWidgets('ChatScreen supports dismissing and replaying onboarding (Skip preserves completed & prefs)', (
      tester,
    ) async {
      const savedProfile = EduOnboardingProfile(
        completed: true,
        skipped: false,
        subjects: ['线性代数'],
        tutorStyle: EduTutorStyle.strictClosedBook,
        paperStyle: EduPaperPreference.plain,
      );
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

      // Replay opens EduOnboardingWizard modal route cleanly; browsing + tapping Skip preserves original completed & prefs!
      final replayBtn = find.byKey(const ValueKey('edu-checklist-replay'));
      await tester.ensureVisible(replayBtn);
      await pumpFrames(tester, 2);
      await tester.tap(replayBtn);
      await pumpFrames(tester, 8);
      expect(find.byType(EduOnboardingWizard), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
      await pumpFrames(tester, 4);
      await tester.tap(find.byKey(const ValueKey('edu-wizard-stage-highSchool')));
      await pumpFrames(tester, 4);
      await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
      await pumpFrames(tester, 8);

      expect(find.byType(EduOnboardingWizard), findsNothing);
      final afterReplaySkip = container.read(eduOnboardingProvider).profile;
      expect(afterReplaySkip.completed, isTrue);
      expect(afterReplaySkip.skipped, isFalse);
      expect(afterReplaySkip.subjects, ['线性代数']);
      expect(afterReplaySkip.tutorStyle, EduTutorStyle.strictClosedBook);
      expect(afterReplaySkip.paperStyle, EduPaperPreference.plain);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsOneWidget);

      final dismissBtn = find.byKey(const ValueKey('edu-checklist-dismiss'));
      await tester.ensureVisible(dismissBtn);
      await pumpFrames(tester, 2);
      await tester.tap(dismissBtn);
      await pumpFrames(tester, 6);

      expect(container.read(eduOnboardingProvider).profile.checklistDismissed, isTrue);
      expect(find.byKey(const ValueKey('edu-first-day-checklist')), findsNothing);

      // After dismissing checklist, standalone replay entry stays reachable and reopens replay cleanly!
      final standaloneReplay = find.byKey(const ValueKey('edu-desk-replay-onboarding'));
      expect(standaloneReplay, findsOneWidget);
      await tester.ensureVisible(standaloneReplay);
      await pumpFrames(tester, 2);
      await tester.tap(standaloneReplay);
      await pumpFrames(tester, 8);
      expect(find.byType(EduOnboardingWizard), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-wizard-skip')));
      await pumpFrames(tester, 8);
      expect(find.byType(EduOnboardingWizard), findsNothing);
    });

    for (final change in ['host', 'session', 'none']) {
      testWidgets('replay starter checks the original host and session after save (change: $change)', (tester) async {
        const profile = EduOnboardingProfile(completed: true, voiceLecturingEnabled: false);
        SharedPreferences.setMockInitialValues({EduOnboardingController.prefsKey: jsonEncode(profile.toJson())});
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        mockClipboard(tester);
        final save = Completer<bool>();
        var hostScope = 'original';
        final harness = ChatHarness();
        await tester.pumpWidget(
          testApp(
            const ChatScreen(),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
              eduHostScopeProvider.overrideWith((ref) => hostScope),
              eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
              studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
              eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => save.future),
            ],
          ),
        );
        await pumpFrames(tester, 10);
        final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
        final replay = find.byKey(const ValueKey('edu-checklist-replay'));
        await tester.ensureVisible(replay);
        await pumpFrames(tester, 2);
        await tester.tap(replay);
        await pumpFrames(tester, 6);
        for (var i = 0; i < 3; i++) {
          await tester.tap(find.byKey(const ValueKey('edu-wizard-next')));
          await pumpFrames(tester, 4);
        }
        await tester.tap(find.byKey(const ValueKey('edu-wizard-launch-starter')));
        await tester.pump();
        expect(find.byType(EduOnboardingWizard), findsOneWidget);
        if (change == 'host') {
          // A repointed SSH profile can keep its host ID and selection.
          hostScope = 'repointed';
          container.invalidate(eduHostScopeProvider);
        } else if (change == 'session') {
          container.read(currentSessionProvider.notifier).select('other-session');
        }
        save.complete(true);
        await pumpFrames(tester, 10);
        expect(find.byType(EduOnboardingWizard), findsNothing);
        if (change == 'none') {
          expect(container.read(eduBoardSplitOpenProvider), isTrue);
          expect(container.read(eduBoardSplitRequestProvider)?.doc?.id, profile.recommendedStarterLesson.id);
          expect(container.read(eduBoardSplitRequestProvider)?.autoStartLecture, isFalse);
          return;
        }
        expect(container.read(eduBoardSplitRequestProvider), isNull);
        expect(container.read(eduBoardSplitOpenProvider), isFalse);
        expect(container.read(eduOnboardingProvider).profile.completedMilestones, isEmpty);
      });
    }

    testWidgets('ChatScreen automatically opens pending starter lesson queued from onboarding wizard', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness();
      final starter = eduStarterLessonFor(subject: '线性代数', style: EduTutorStyle.examSprint);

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
      // A second explicit new-chat selection can have the same null session ID.
      container.read(eduPendingStarterLessonProvider.notifier).queue(starter);
      container.read(currentSessionProvider.notifier).select(null);
      await pumpFrames(tester, 3);
      expect(container.read(eduPendingStarterLessonProvider), isNull);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);

      container.read(eduPendingStarterLessonProvider.notifier).queue(starter);
      await pumpFrames(tester, 6);

      expect(container.read(eduPendingStarterLessonProvider), isNull);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      final openedDoc = container.read(eduBoardSplitRequestProvider)?.doc;
      expect(openedDoc?.id, 'starter-linalg-vectors');
      expect(openedDoc?.steps.first.why, contains(EduTutorStyle.examSprint.directiveZh));
      expect(openedDoc?.steps.first.why, contains('闭卷自检环节严格禁提示优先'));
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
