// Verifies single-lesson optional mastery tier (EduMasteryTier):
// - Pure-Dart note generation & guardrails (depth/starting-point only; never
//   spoils answers or bypasses masked-attempt / hint-gating / ledger rules;
//   null leaves outgoing prompt byte-for-byte unchanged).
// - Zero per-subject or SharedPreferences persistence (strictly single-lesson).
// - Intake sheet compact 3-pill selector (toggle/cancel, hidden in createSubject
//   and quickReference).
// - Real send-pipeline injection across raw photo attachments, raw scanned PDFs,
//   masked text papers, whiteboard `/edu-board` auto-expand intent preservation,
//   quick-reference suppression, draft chip removal, session isolation, and
//   post-send cleanup / failed-send restore.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_mastery_tier.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/edu/edu_mastery_tier_selector.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_source_search_sheet.dart';
import 'package:dsh_app/ui/edu/edu_sprint_setup_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

// Minimal valid 1x1 PNG bytes so inlineImageType() recognizes it as a real image.
final Uint8List _samplePng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

// Scanned PDF header with no extractable text (bypasses buildIntakePrompt).
final Uint8List _scannedPdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n%scanned-binary-pages\n%%EOF'));

const _streamingStep1Prefix = r'''
老师开始为你拆解：
```dsh-board
{
  "id": "board-tier-stream",
  "title": "拉格朗日中值定理",
  "subject": "高数",
  "columns": [
    {
      "id": "c1",
      "title": "几何直觉",
      "steps": [
        {
          "id": "s1",
          "kind": "concept",
          "title": "切线平行于割线",
          "body": "必存在一点使瞬时变化率等于平均变化率。",
          "formula": "f'(c)=\\frac{f(b)-f(a)}{b-a}"
        },
        {
          "id": "s2",
          "title": "构造辅助函数
''';

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedLayoutPrefs extends LayoutPrefsController {
  @override
  LayoutPrefs build() => const LayoutPrefs(sidebarOpen: false, panelOpen: false, loaded: true);

  @override
  Future<void> setPanelOpen(bool open) async => state = state.copyWith(panelOpen: open);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);

  @override
  Future<void> togglePanel() => setPanelOpen(!state.panelOpen);
}

class _RequestChat extends FakeChatController {
  _RequestChat(super.sessionId, super.initial);

  bool sendNowFailsUnknown = false;

  @override
  Future<bool> send(
    String text, {
    List<DraftAttachment> attachments = const [],
    SendMode mode = SendMode.now,
    bool verbatim = false,
    String? originalRequestId,
    Future<bool> Function(String requestId)? beforeDeliver,
    bool Function()? deliveryAllowed,
  }) async {
    if (beforeDeliver != null) await beforeDeliver('r${sent.length + 1}');
    return super.send(text, attachments: attachments, mode: mode);
  }

  @override
  Future<List<PendingPrompt>> sendNow(PendingPrompt prompt) async {
    sentNow.add(prompt.requestId);
    if (!sendNowFailsUnknown) return const [];
    state = state.copyWith(
      pending: [
        for (final p in state.pending)
          if (p.requestId != prompt.requestId) p,
      ],
    );
    return [prompt];
  }
}

void _useTabletView(WidgetTester tester, {Size size = const Size(1280, 818)}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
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
    EduBookshelfTransform transform, {
    bool clearIfEmpty = false,
  }) async {
    final next = transform(_state);
    _state = (clearIfEmpty && next.books.isEmpty && next.activeSubjectId == null) ? EduBookshelfState.empty : next;
    return _state;
  }
}

Future<void> _pumpShell(
  WidgetTester tester, {
  required ChatHarness harness,
  bool requestIds = false,
  StudyLedger ledger = StudyLedger.empty,
}) async {
  mockClipboard(tester);
  await tester.pumpWidget(
    testApp(
      const HomeShell(),
      overrides: [
        eduEditionProvider.overrideWithValue(true),
        eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
        studyLedgerProvider.overrideWith((ref) async => ledger),
        workspacesProvider.overrideWith(_FakeWorkspaces.new),
        layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
        for (final override in harness.overrides)
          if (!requestIds || override.origin != chatProvider) override,
        if (requestIds)
          chatProvider.overrideWith2(
            (id) => harness.controllers[id] = _RequestChat(id, harness.states[id] ?? const ChatState(loading: false)),
          ),
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

Widget _wrapSheetApp(Widget home, {ThemeData? theme}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: theme ?? buildLightTheme(),
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('pure Dart EduMasteryTier model & note composition', () {
    test('all 3 tiers provide pacing/starting-point guidance without answer spoilers or guardrail bypasses', () {
      final zeroNote = buildEduMasteryTierNote(EduMasteryTier.zeroBase);
      final partialNote = buildEduMasteryTierNote(EduMasteryTier.partial);
      final sprintNote = buildEduMasteryTierNote(EduMasteryTier.sprint);

      expect(zeroNote, contains('零基础'));
      expect(zeroNote, contains('直觉'));
      expect(partialNote, contains('懂概念'));
      expect(partialNote, contains('例题'));
      expect(sprintNote, contains('考前速通'));
      expect(sprintNote, contains('易错'));
      expect(sprintNote, contains('压轴'));

      for (final note in [zeroNote, partialNote, sprintNote]) {
        expect(note, contains('仅调整讲解深度'));
        expect(note, contains('严禁直接剧透'));
        expect(note, contains('遮答案独立试做'));
        expect(note, contains('提示授权'));
        expect(note, contains('学习账本'));
        // Never instructs bypassing guardrails or leaking answers.
        expect(note, isNot(contains('直接公布答案')));
        expect(note, isNot(contains('跳过试做')));
        expect(note, isNot(contains('忽略遮答案')));
        expect(note, isNot(contains('</dsh-note>')));
      }
    });

    test('null masteryTier keeps outgoing prompt byte-for-byte identical to main', () {
      expect(composeEduOutgoingMessage('/edu-practice', masteryTier: null), '/edu-practice');
      expect(
        composeEduOutgoingMessage('/edu-board', boardTeachingNote: eduBoardTeachingNote, masteryTier: null),
        '/edu-board\n${appNote(eduBoardTeachingNote)}',
      );
      expect(
        composeEduOutgoingMessage('普通提问', masteryTier: null),
        '普通提问',
      );
    });

    test('quick-reference prompts never inject masteryTier note and withoutAppNotes stays clean', () {
      expect(isEduQuickReferencePrompt('/edu-source'), isTrue);
      expect(isEduQuickReferencePrompt('/edu-source 第3页'), isTrue);
      expect(isEduQuickReferencePrompt('  【原页速查】科目：高数'), isTrue);
      expect(isEduQuickReferencePrompt('/edu-source-other'), isFalse);
      expect(isEduQuickReferencePrompt('/edu-board'), isFalse);
      expect(isEduQuickReferencePrompt('/edu-practice'), isFalse);

      expect(
        composeEduOutgoingMessage('/edu-source', masteryTier: EduMasteryTier.zeroBase),
        '/edu-source',
      );
      expect(
        composeEduOutgoingMessage('【原页速查】科目：高数', masteryTier: EduMasteryTier.sprint),
        '【原页速查】科目：高数',
      );

      final combined = composeEduOutgoingMessage(
        '/edu-board',
        boardTeachingNote: eduBoardTeachingNote,
        masteryTier: EduMasteryTier.zeroBase,
      );
      expect(withoutAppNotes(combined), '/edu-board');
      expect(withoutTitleNotes(combined), '/edu-board');
      expect(withAppNotesOf(combined, '换个问题'), startsWith('换个问题\n<dsh-note>'));
      expect(withAppNotesOf(combined, '换个问题'), contains(buildEduMasteryTierNote(EduMasteryTier.zeroBase)));
      expect(withAppNotesOf(combined, '换个问题'), contains('dsh-board'));
      // Empty text + attachment-only send still strips cleanly.
      final attachmentOnly = composeEduOutgoingMessage('', masteryTier: EduMasteryTier.partial);
      expect(withoutAppNotes(attachmentOnly), '');
      expect(attachmentOnly, contains(buildEduMasteryTierNote(EduMasteryTier.partial)));
    });

    test('eduIntakeModeSupportsMasteryTier allows only practiceMasked and whiteboardLecture', () {
      expect(eduIntakeModeSupportsMasteryTier(EduIntakeMode.practiceMasked), isTrue);
      expect(eduIntakeModeSupportsMasteryTier(EduIntakeMode.whiteboardLecture), isTrue);
      expect(eduIntakeModeSupportsMasteryTier(EduIntakeMode.quickReference), isFalse);
      expect(eduIntakeModeSupportsMasteryTier(EduIntakeMode.createSubjectOnly), isFalse);
    });

    test('DraftStore scopes masteryTier by host identity in memory and never persists it to SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(draftStoreProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.read(draftStoreProvider.notifier).save(
        's1',
        '/edu-practice ',
        const [],
        masteryTierHostScope: 'host-a',
        masteryTier: EduMasteryTier.sprint,
      );
      expect(container.read(draftStoreProvider).drafts['s1']?.masteryTierFor('host-a'), EduMasteryTier.sprint);
      expect(container.read(draftStoreProvider).drafts['s1']?.masteryTierFor('host-b'), isNull);

      container.read(draftStoreProvider.notifier).save(
        's1',
        '/edu-practice ',
        const [],
        masteryTierHostScope: 'host-b',
        masteryTier: EduMasteryTier.zeroBase,
      );
      expect(container.read(draftStoreProvider).drafts['s1']?.masteryTierFor('host-a'), EduMasteryTier.sprint);
      expect(container.read(draftStoreProvider).drafts['s1']?.masteryTierFor('host-b'), EduMasteryTier.zeroBase);

      await container.read(draftStoreProvider.notifier).flush();
      final prefs = await SharedPreferences.getInstance();
      final savedRaw = prefs.getString(DraftStore.preferenceKey) ?? '';
      expect(savedRaw, contains('/edu-practice '));
      expect(savedRaw, isNot(contains('sprint')));
      expect(savedRaw, isNot(contains('masteryTier')));
      expect(savedRaw, isNot(contains('考前速通')));
    });

    test('extractEduMasteryTierFromPrompt and withEduAppNotesOf handle recovery and /edu-source filtering', () {
      final practicePrompt = composeEduOutgoingMessage(
        '/edu-practice',
        masteryTier: EduMasteryTier.zeroBase,
      );
      final boardPrompt = composeEduOutgoingMessage(
        '/edu-board',
        boardTeachingNote: eduBoardTeachingNote,
        masteryTier: EduMasteryTier.sprint,
      );
      final personaPrompt = '${appNote('人设设定')}\n$practicePrompt';

      expect(extractEduMasteryTierFromPrompt(practicePrompt), EduMasteryTier.zeroBase);
      expect(extractEduMasteryTierFromPrompt(boardPrompt), EduMasteryTier.sprint);
      expect(extractEduMasteryTierFromPrompt(personaPrompt), EduMasteryTier.zeroBase);
      // Plain user prose outside <dsh-note> must never trigger extraction.
      expect(extractEduMasteryTierFromPrompt(buildEduMasteryTierNote(EduMasteryTier.zeroBase)), isNull);

      // Retaining the material keeps its tier, except for quick reference.
      final withFile = withEduAppNotesOf(practicePrompt, '看附件', hasAttachments: true);
      expect(extractEduMasteryTierFromPrompt(withFile), EduMasteryTier.zeroBase);
      expect(withEduAppNotesOf(practicePrompt, '/edu-source', hasAttachments: true), '/edu-source');

      // Normal edit keeps mastery tier note.
      final normalRetry = withEduAppNotesOf(practicePrompt, '/edu-practice 换一题');
      expect(normalRetry, contains(buildEduMasteryTierNote(EduMasteryTier.zeroBase)));
      expect(withoutAppNotes(normalRetry), '/edu-practice 换一题');

      // Editing into /edu-source or 【原页速查】 strips mastery tier note completely.
      expect(withEduAppNotesOf(practicePrompt, '/edu-source 第3页'), '/edu-source 第3页');
      expect(withEduAppNotesOf(practicePrompt, '【原页速查】科目：高数'), '【原页速查】科目：高数');

      const quotedSource = '> 原题\n> 补充\n\n/edu-source 第3页';
      expect(withEduAppNotesOf(practicePrompt, quotedSource), quotedSource);
      expect(composeEduOutgoingMessage(quotedSource, masteryTier: EduMasteryTier.sprint), quotedSource);
      const quotedPractice = '> /edu-source 第3页\n\n/edu-practice';
      expect(extractEduMasteryTierFromPrompt(withEduAppNotesOf(practicePrompt, quotedPractice)),
          EduMasteryTier.zeroBase);

      // Non-mastery notes (e.g. persona or board note) survive when stripping mastery tier on /edu-source.
      final personaToSource = withEduAppNotesOf(personaPrompt, '/edu-source');
      expect(personaToSource, '${appNote('人设设定')}\n/edu-source');
      expect(personaToSource, isNot(contains('本课节奏偏好')));

      final boardToSource = withEduAppNotesOf(boardPrompt, '/edu-source 第2页');
      expect(withoutAppNotes(boardToSource), '/edu-source 第2页');
      expect(boardToSource, contains('dsh-board'));
      expect(boardToSource, isNot(contains('本课节奏偏好')));
    });

    test('board intent detection stays intact when /edu-board carries photo attachment before note injection', () {
      final intent = detectEduLearningIntent(
        '/edu-board',
        hasAttachments: true,
        attachmentNames: const ['photo_q1.png'],
      );
      expect(intent.kind, EduLearningKind.whiteboard);
      expect(intent.topic, 'photo_q1');
    });
  });

  group('EduMaterialIntakeSheet & EduMasteryTierSelector UI', () {
    testWidgets('importMaterial shows 3 toggleable pills, supports cancel back to null, and drops tier on quickReference', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      EduIntakeResult? result;
      await tester.pumpWidget(
        _wrapSheetApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    onPickPhoto: () async => (name: 'exam_q1.png', bytes: _samplePng),
                  );
                },
                child: const Text('导入资料'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('导入资料'));
      await tester.pumpAndSettle();

      // Mastery tier stays hidden until input is attached (progressive disclosure).
      expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsNothing);

      // Attach a photo first, then verify 3 toggleable pacing pills appear.
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照或选图'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsOneWidget);
      expect(find.text('零基础'), findsOneWidget);
      expect(find.text('懂概念'), findsOneWidget);
      expect(find.text('考前速通'), findsOneWidget);

      // Select then tap again to cancel back to unselected.
      await tester.ensureVisible(find.byKey(const ValueKey('edu_mastery_tier_zeroBase')));
      await tester.tap(find.byKey(const ValueKey('edu_mastery_tier_zeroBase')));
      await tester.pumpAndSettle();
      expect(find.textContaining('从直觉讲起'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_mastery_tier_zeroBase')));
      await tester.pumpAndSettle();
      expect(find.textContaining('从直觉讲起'), findsNothing);

      // Re-select zeroBase, then tap 查原页: quickReference must drop masteryTier.
      await tester.tap(find.byKey(const ValueKey('edu_mastery_tier_zeroBase')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查原页'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.mode, EduIntakeMode.quickReference);
      expect(result!.masteryTier, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('createSubject intent hides mastery tier selector and never emits masteryTier', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      EduIntakeResult? result;
      await tester.pumpWidget(
        _wrapSheetApp(
          theme: buildDarkTheme(),
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    intent: EduIntakeIntent.createSubject,
                    onPickFile: () async => (name: '期末卷.pdf', bytes: _scannedPdf),
                  );
                },
                child: const Text('新建科目'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('新建科目'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsNothing);
      expect(find.text('零基础'), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '高等数学');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsNothing);

      await tester.tap(find.text('开始试做'));
      await tester.pumpAndSettle();
      expect(result!.mode, EduIntakeMode.practiceMasked);
      expect(result!.masteryTier, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduMasteryTierSelector hides completely when visible is false (quickReference)', (tester) async {
      await tester.pumpWidget(
        _wrapSheetApp(
          Scaffold(
            body: EduMasteryTierSelector(
              selected: EduMasteryTier.zeroBase,
              onChanged: (_) {},
              visible: eduIntakeModeSupportsMasteryTier(EduIntakeMode.quickReference),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsNothing);
      expect(find.text('零基础'), findsNothing);
    });
  });

  group('full send-pipeline integration across all intake paths', () {
    testWidgets('photo + zeroBase + whiteboardLecture injects note, preserves image & auto-expands board, then clears', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent-photo');
      await _pumpShell(tester, harness: harness, requestIds: true);

      const intake = EduIntakeResult(
        subject: '高数',
        sourceName: 'photo_q1.png',
        rawText: '',
        imageBytes: null,
        imageName: 'photo_q1.png',
        mode: EduIntakeMode.whiteboardLecture,
        masteryTier: EduMasteryTier.zeroBase,
      );
      final photoResult = intake.copyWith(imageBytes: _samplePng);
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: photoResult.sourceName,
        bytes: photoResult.imageBytes,
        rawText: photoResult.rawText,
      );
      final request = buildEduIntakeRequest(
        photoResult,
        analyzed,
        origin: _captureOrigin(tester),
        subject: '高数',
        savedMaterial: null,
      )!;

      expect(request.skill, kEduBoardSkillName);
      expect(request.masteryTier, EduMasteryTier.zeroBase);
      expect(request.attachments.single.bytes, _samplePng);

      _container(tester).read(composeInboxProvider.notifier).push(request);
      await pumpFrames(tester, 10);

      // Composer displays removable mastery tier chip.
      final chip = find.byKey(const ValueKey('edu_composer_mastery_tier_chip'));
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.textContaining('零基础')), findsOneWidget);

      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent-photo']!;
      expect(chat.sent, hasLength(1));
      expect(chat.sentAttachments.single.single.name, 'photo_q1.png');
      expect(chat.sentAttachments.single.single.bytes, _samplePng);

      final sent = chat.sent.single;
      expect(withoutAppNotes(sent), '/edu-board');
      expect(sent, contains(eduBoardTeachingNote.trimRight()));
      expect(sent, contains(buildEduMasteryTierNote(EduMasteryTier.zeroBase)));
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

      // Stream step 1 of the board reply: auto-expand must still trigger cleanly.
      chat.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            UserChatItem(seq: 1, time: DateTime(2027), text: sent, images: const [], files: const [], requestId: 'r1'),
            const AssistantChatItem(
              id: 'd1',
              rowKey: 'm1.0',
              text: _streamingStep1Prefix,
              reasoning: '',
              streaming: true,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.id, 'board-tier-stream');

      // Re-open the chat rail if #105 auto-hid it alongside the opened board.
      final railToggle = find.byKey(const ValueKey('edu-board-toggle-rail'));
      if (railToggle.evaluate().isNotEmpty) {
        await tester.tap(railToggle);
        await pumpFrames(tester, 8);
      }

      // Next turn in the same conversation must NOT inherit the cleared tier.
      final field = find.byType(TextField).first;
      await tester.enterText(field, '下一道题怎么看？');
      await pumpFrames(tester, 2);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      expect(chat.sent, hasLength(2));
      expect(chat.sent.last, isNot(contains('本课节奏偏好')));
      expect(chat.sent.last, isNot(contains('零基础')));
    });

    testWidgets('scanned PDF (no extracted text) + practiceMasked + sprint injects tier note and preserves raw PDF', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent-pdf');
      await _pumpShell(tester, harness: harness);

      final pdfResult = EduIntakeResult(
        subject: '概率论',
        sourceName: '期末扫描卷.pdf',
        rawText: '',
        imageBytes: _scannedPdf,
        imageName: '期末扫描卷.pdf',
        mode: EduIntakeMode.practiceMasked,
        masteryTier: EduMasteryTier.sprint,
      );
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: pdfResult.sourceName,
        bytes: pdfResult.imageBytes,
        rawText: pdfResult.rawText,
      );
      expect(analyzed.hasText, isFalse);

      final request = buildEduIntakeRequest(
        pdfResult,
        analyzed,
        origin: _captureOrigin(tester),
        subject: '概率论',
        savedMaterial: null,
      )!;
      expect(request.attachments.single.name, '期末扫描卷.pdf');
      expect(request.attachments.single.bytes, _scannedPdf);

      _container(tester).read(composeInboxProvider.notifier).push(request);
      await pumpFrames(tester, 10);
      final chip = find.byKey(const ValueKey('edu_composer_mastery_tier_chip'));
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.textContaining('考前速通')), findsOneWidget);

      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent-pdf']!;
      expect(chat.sent, hasLength(1));
      expect(chat.sentAttachments.single.single.bytes, _scannedPdf);
      expect(withoutAppNotes(chat.sent.single), '/edu-practice');
      expect(chat.sent.single, contains(buildEduMasteryTierNote(EduMasteryTier.sprint)));
      // Practice mode must not attach whiteboard lecture note.
      expect(chat.sent.single, isNot(contains('dsh-board')));
    });

    testWidgets('text exam with answer key + practiceMasked + sprint preserves masking and injects tier note', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent-masked');
      await _pumpShell(tester, harness: harness);

      final rawPaper = Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) sin(x)/x。\n参考答案：绝密答案1'));
      final paperResult = EduIntakeResult(
        subject: '高数',
        sourceName: '高数真题.txt',
        rawText: '1. 求极限 lim(x->0) sin(x)/x。\n参考答案：绝密答案1',
        imageBytes: rawPaper,
        imageName: '高数真题.txt',
        mode: EduIntakeMode.practiceMasked,
        masteryTier: EduMasteryTier.sprint,
      );
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: paperResult.sourceName,
        bytes: paperResult.imageBytes,
        rawText: paperResult.rawText,
      );
      final request = buildEduIntakeRequest(
        paperResult,
        analyzed,
        origin: _captureOrigin(tester),
        subject: '高数',
        savedMaterial: null,
      )!;

      _container(tester).read(composeInboxProvider.notifier).push(request);
      await pumpFrames(tester, 10);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent-masked']!;
      final uploadedText = utf8.decode(chat.sentAttachments.single.single.bytes);
      expect(uploadedText, contains('sin(x)/x'));
      expect(uploadedText, isNot(contains('绝密答案1')));
      expect(withoutAppNotes(chat.sent.single), '/edu-practice');
      expect(chat.sent.single, contains(buildEduMasteryTierNote(EduMasteryTier.sprint)));
      expect(chat.sent.single, contains('严禁直接剧透'));
    });

    testWidgets('quickReference never shows tier chip and never injects mastery tier note', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent-source');
      await _pumpShell(tester, harness: harness);

      // Even if a buggy caller passes masteryTier alongside quickReference, both
      // buildEduIntakeRequest and ChatScreen must drop it.
      final quickRefResult = EduIntakeResult(
        subject: '高数',
        sourceName: '讲义.pdf',
        rawText: '',
        imageBytes: _scannedPdf,
        imageName: '讲义.pdf',
        mode: EduIntakeMode.quickReference,
        masteryTier: EduMasteryTier.zeroBase,
      );
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: quickRefResult.sourceName,
        bytes: quickRefResult.imageBytes,
        rawText: '',
      );
      final request = buildEduIntakeRequest(
        quickRefResult,
        analyzed,
        origin: _captureOrigin(tester),
        subject: '高数',
        savedMaterial: null,
      )!;
      expect(request.skill, kEduSourceSkillName);
      expect(request.masteryTier, isNull);

      // Also verify direct ComposeRequest with skill: edu-source and non-null tier is scrubbed.
      _container(tester).read(composeInboxProvider.notifier).push(
        ComposeRequest(
          skill: kEduSourceSkillName,
          attachments: request.attachments,
          masteryTier: EduMasteryTier.zeroBase,
        ),
      );
      await pumpFrames(tester, 10);

      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent-source']!;
      expect(chat.sent.single, '/edu-source');
      expect(chat.sent.single, isNot(contains('<dsh-note>')));
      expect(chat.sent.single, isNot(contains('本课节奏偏好')));
    });

    testWidgets('unselected masteryTier matches baseline behavior with no chip and no tier note', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent-default');
      await _pumpShell(tester, harness: harness);

      final photoResult = EduIntakeResult(
        subject: '高数',
        sourceName: 'plain.png',
        rawText: '',
        imageBytes: _samplePng,
        imageName: 'plain.png',
        mode: EduIntakeMode.whiteboardLecture,
      );
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: photoResult.sourceName,
        bytes: photoResult.imageBytes,
        rawText: '',
      );
      final request = buildEduIntakeRequest(
        photoResult,
        analyzed,
        origin: _captureOrigin(tester),
        subject: '高数',
        savedMaterial: null,
      )!;
      expect(request.masteryTier, isNull);

      _container(tester).read(composeInboxProvider.notifier).push(request);
      await pumpFrames(tester, 10);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent-default']!;
      expect(chat.sent.single, '/edu-board\n${appNote(eduBoardTeachingNote)}');
    });

    testWidgets('dismissing chip cancels injection, switching sessions isolates draft tier, and failed send restores tier', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        created: 'sent-cancel',
        states: {
          's1': const ChatState(loading: false),
        },
      );
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);

      final file = DraftAttachment.sniff('notes.pdf', _scannedPdf);
      container.read(composeInboxProvider.notifier).push(
        ComposeRequest(
          skill: kEduPracticeSkillName,
          attachments: [file],
          masteryTier: EduMasteryTier.partial,
        ),
      );
      await pumpFrames(tester, 10);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);

      // Switch to session s1: s1 must not see new chat's mastery tier.
      container.read(currentSessionProvider.notifier).select('s1');
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

      await tester.enterText(find.byType(TextField).first, '你好');
      await pumpFrames(tester, 2);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      expect(harness.controllers['s1']!.sent.single, '你好');

      // Switch back to new chat: draft tier is restored.
      container.read(currentSessionProvider.notifier).select(null);
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);

      // Tap × on the mastery tier chip: chip disappears and sending omits tier note.
      await tester.tap(find.byKey(const ValueKey('edu_composer_mastery_tier_clear')));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      expect(harness.controllers['sent-cancel']!.sent.single, '/edu-practice');
      expect(harness.controllers['sent-cancel']!.sent.single, isNot(contains('本课节奏偏好')));

      // Verify failed send restores mastery tier to draft on s1.
      container.read(currentSessionProvider.notifier).select(null);
      await pumpFrames(tester, 4);
      container.read(draftStoreProvider.notifier).save(
        's1',
        '/edu-practice ',
        [file],
        masteryTierHostScope: container.read(eduHostScopeProvider),
        masteryTier: EduMasteryTier.zeroBase,
      );
      container.read(currentSessionProvider.notifier).select('s1');
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);

      final s1Chat = harness.controllers['s1']!;
      s1Chat.sendResult = Future.value(false);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      // Failed send gives back the draft + mastery tier chip.
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);
      s1Chat.sendResult = Future.value(true);

      // Switching the draft text to quickReference (/edu-source) hides chip and suppresses injection.
      await tester.enterText(find.byType(TextField).first, '/edu-source ');
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      expect(s1Chat.sent.last, '/edu-source');
      expect(s1Chat.sent.last, isNot(contains('本课节奏偏好')));
    });

    testWidgets('withdrawing across a round trip between chats does not reactivate hints', (tester) async {
      _useTabletView(tester);
      final queued = PendingPrompt(
        requestId: 'hint',
        text: composeEduOutgoingMessage('先想一步', stepHintOnly: true),
        time: DateTime(2027),
        mode: SendMode.steer,
        inboxId: 'inbox',
        slot: InboxSlot.nextTurn,
      );
      final harness = ChatHarness(session: 's1', states: {
        's1': ChatState(loading: false, pending: [queued]),
        's2': const ChatState(loading: false),
      });
      await _pumpShell(tester, harness: harness);
      final sessions = _container(tester).read(currentSessionProvider.notifier);
      tester.widget<ChatList>(find.byType(ChatList)).onWithdraw!(queued);
      expect(harness.controllers['s1']!.withdrawn, ['hint']);
      sessions.select('s2');
      sessions.select('s1');
      await pumpFrames(tester);
      expect(find.byType(EduStepHintDraftChip), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '先想一步');
    });

    test('withEduAppNotesOf strips eduStepHintOnlyNote when edited into quick-reference mode', () {
      final original = composeEduOutgoingMessage('求导', stepHintOnly: true);
      expect(hasEduStepHintOnlyNote(original), isTrue);
      final editedQuickRef = withEduAppNotesOf(original, '/edu-source 定义');
      expect(hasEduStepHintOnlyNote(editedQuickRef), isFalse);
      expect(withoutAppNotes(editedQuickRef), '/edu-source 定义');

      final editedBracketQuickRef = withEduAppNotesOf(original, '【原页速查】罗尔定理');
      expect(hasEduStepHintOnlyNote(editedBracketQuickRef), isFalse);

      // Unrelated non-quick-reference edit retains the step-hint note.
      final editedNormal = withEduAppNotesOf(original, '换成求积分');
      expect(hasEduStepHintOnlyNote(editedNormal), isTrue);
    });

    testWidgets('a failed send restores the hint chip only for the original draft', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent');
      await _pumpShell(tester, harness: harness);
      final hint = find.byKey(EduStudyDesk.starterHintKey);
      await tester.ensureVisible(hint);
      await tester.tap(hint);
      await pumpFrames(tester);
      final chip = find.byType(EduStepHintDraftChip);
      expect(chip, findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '你好');
      await pumpFrames(tester);
      final container = _container(tester);
      container.read(chatProvider('sent').notifier);
      final chat = harness.controllers['sent']!..sendResult = Future.value(false);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester);
      expect(chat.sent.single, contains('<dsh-note>'));
      expect(chat.sent.single, contains(eduStepHintOnlyNote));
      expect(chip, findsOneWidget);
      chat.sendResult = Future.value(true);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester);
      expect(chat.sent, [chat.sent.first, chat.sent.first]);
      expect(chip, findsNothing);

      // Negative case: if the user switches chats before an in-flight failed
      // send settles, the stale send must NOT reactivate the hint chip.
      final slowFail = Completer<bool>();
      container.read(currentSessionProvider.notifier).select(null);
      await pumpFrames(tester);
      await tester.ensureVisible(hint);
      await tester.tap(hint);
      await pumpFrames(tester);
      expect(chip, findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '第二题');
      await pumpFrames(tester);
      chat.sendResult = slowFail.future;
      await tester.tap(find.byIcon(AppIcons.send).first);
      await tester.pump();
      // Switch away to a new chat before the send fails.
      container.read(currentSessionProvider.notifier).select('other');
      await pumpFrames(tester);
      slowFail.complete(false);
      await pumpFrames(tester);
      expect(chip, findsNothing);
    });

    testWidgets('split-screen EDU starters and resume use native actions without replacing the draft', (tester) async {
      _useTabletView(tester);
      const item = StudyLedgerItem(
        key: '高数/期末卷-3',
        subject: '高数',
        title: '期末卷-3',
        sessionId: '',
        status: StudyItemStatus.assistedOrGap,
        assisted: true,
        updatedAt: '2027-01-01T10:00:00Z',
      );
      final harness = ChatHarness();
      await _pumpShell(
        tester,
        harness: harness,
        ledger: const StudyLedger(items: [item]),
      );
      final container = _container(tester);
      // Force split-screen active with visible chat rail so ChatScreen renders ChatEmptyState.
      container.read(eduBoardSplitOpenProvider.notifier).open();
      container.read(eduBoardChatRailCollapsedProvider.notifier).set(false);
      await pumpFrames(tester);

      final composer = find.byType(TextField).first;
      await tester.enterText(composer, '未发出的草稿');
      await pumpFrames(tester);
      for (final (label, sheet) in [('查找讲义原文', EduSourceSearchSheet), ('考前复习', EduSprintSetupSheet)]) {
        await tester.tap(find.text(label));
        await pumpFrames(tester);
        expect(find.byType(sheet), findsOneWidget);
        Navigator.of(tester.element(find.byType(sheet))).pop();
        await pumpFrames(tester);
        expect(tester.widget<TextField>(composer).controller!.text, '未发出的草稿');
        expect(container.read(composerInsertProvider), isNull);
      }

      await tester.tap(find.text('解题提示'));
      await pumpFrames(tester);
      expect(find.byType(EduStepHintDraftChip), findsOneWidget);
      expect(tester.widget<TextField>(composer).controller!.text, '未发出的草稿');
      expect(container.read(composerInsertProvider), isNull);

      // Tapping 「继续上次」 opens native flow instead of pushing a resume prompt into composerInsertProvider.
      await tester.tap(find.byKey(const ValueKey('edu-resume-last')));
      await pumpFrames(tester);
      expect(container.read(composerInsertProvider), isNull);
      expect(find.text('暂无可直接复测的原题'), findsOneWidget);
    });

    testWidgets(
      'queued sendNow unknown outcome and withdraw restore masteryTier and hints for identical retries',
      (tester) async {
        _useTabletView(tester);
        final file = DraftAttachment.sniff('notes.pdf', _scannedPdf);
        final queuedZero = PendingPrompt(
          requestId: 'req-sendnow-1',
          text: composeEduOutgoingMessage('/edu-practice', masteryTier: EduMasteryTier.zeroBase, stepHintOnly: true),
          time: DateTime(2027),
          mode: SendMode.steer,
          attachments: [file],
          inboxId: 'inb-1',
          slot: InboxSlot.nextTurn,
        );
        final queuedSprint = PendingPrompt(
          requestId: 'req-withdraw-1',
          text: composeEduOutgoingMessage('/edu-practice', masteryTier: EduMasteryTier.sprint, stepHintOnly: true),
          time: DateTime(2027),
          mode: SendMode.steer,
          attachments: [file],
          inboxId: 'inb-2',
          slot: InboxSlot.nextTurn,
        );
        final harness = ChatHarness(
          session: 's1',
          states: {
            's1': ChatState(
              loading: false,
              running: true,
              pending: [queuedZero, queuedSprint],
            ),
          },
        );
        await _pumpShell(tester, harness: harness, requestIds: true);
        final chat = harness.controllers['s1']! as _RequestChat;
        chat.sendNowFailsUnknown = true;

        // 1. Trigger 「立即发送」 with unknown outcome: _giveBackLost must restore masteryTier
        // so retrying reproduces the exact outgoing prompt body for request-ID reuse.
        tester.widget<ChatList>(find.byType(ChatList)).onSendNow!(queuedZero);
        await pumpFrames(tester, 6);

        final chip = find.byKey(const ValueKey('edu_composer_mastery_tier_chip'));
        expect(chip, findsOneWidget);
        expect(find.descendant(of: chip, matching: find.textContaining('零基础')), findsOneWidget);

        await tester.tap(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester, 4);
        expect(chat.sent, hasLength(1));
        expect(chat.sent.single, queuedZero.text);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

        // 2. Trigger 「撤回」 on queuedSprint: _withdraw must restore masteryTier too.
        tester.widget<ChatList>(find.byType(ChatList)).onWithdraw!(queuedSprint);
        await pumpFrames(tester, 6);
        // Let the brief withdrawal SnackBar clear before tapping the bottom send button.
        await tester.pump(const Duration(seconds: 4));
        await pumpFrames(tester, 4);

        expect(chip, findsOneWidget);
        expect(find.descendant(of: chip, matching: find.textContaining('考前速通')), findsOneWidget);

        await tester.tap(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester, 4);
        expect(chat.sent, hasLength(2));
        expect(chat.sent.last, queuedSprint.text);
      },
    );

    for (final edit in ['/edu-source 第3页', '帮我推荐一家餐厅', '> /edu-board\n\n你好']) {
      testWidgets('failed lesson edited into $edit discards the old tier', (tester) async {
        _useTabletView(tester);
        final failedPrompt = PendingPrompt(
          requestId: 'req-failed-1',
          text: composeEduOutgoingMessage('/edu-practice', masteryTier: EduMasteryTier.sprint),
          time: DateTime(2027),
          mode: SendMode.now,
          failureSeq: 1,
        );
        final harness = ChatHarness(
          session: 's1',
          states: {
            's1': ChatState(
              loading: false,
              pending: [failedPrompt],
            ),
          },
        );
        await _pumpShell(tester, harness: harness);
        final chat = harness.controllers['s1']!;

        await tester.tap(find.text('编辑后重发'));
        await pumpFrames(tester, 6);

        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(TextFormField)),
          edit,
        );
        await tester.tap(find.descendant(of: dialog, matching: find.text('发送')));
        await pumpFrames(tester, 6);

        expect(chat.sent, hasLength(1));
        expect(chat.sent.single, edit);
        expect(chat.sent.single, isNot(contains('<dsh-note>')));
        expect(chat.sent.single, isNot(contains('本课节奏偏好')));
      });
    }

    for (final (removeFileFirst, replacement) in [
      (true, ''),
      (false, ''),
      (false, '帮我推荐一家餐厅'),
    ]) {
      final message = replacement.isEmpty ? '你好' : replacement;
      testWidgets('discarded intake does not pace $message (remove file first: $removeFileFirst)', (tester) async {
        _useTabletView(tester);
        final harness = ChatHarness(created: 'ordinary');
        await _pumpShell(tester, harness: harness);
        final container = _container(tester);
        final file = DraftAttachment.sniff('notes.pdf', _scannedPdf);
        container.read(composeInboxProvider.notifier).push(
          ComposeRequest(
            skill: kEduPracticeSkillName,
            attachments: [file],
            masteryTier: EduMasteryTier.sprint,
          ),
        );
        await pumpFrames(tester, 8);
        final chip = find.byKey(const ValueKey('edu_composer_mastery_tier_chip'));
        final field = find.byType(TextField).first;
        void removeFile() => tester.widget<ComposerTray>(find.byType(ComposerTray)).onRemove(file);

        if (removeFileFirst) {
          removeFile();
        } else {
          await tester.enterText(field, replacement);
        }
        await pumpFrames(tester, 5);
        expect(chip, findsOneWidget, reason: 'The skill or the material is still present.');
        if (!removeFileFirst) {
          removeFile();
          await pumpFrames(tester, 3);
          if (replacement.isEmpty) expect(container.read(draftStoreProvider).drafts['new'], isNull);
        }
        if (replacement.isEmpty) await tester.enterText(field, message);
        await pumpFrames(tester, 5);
        final draft = container.read(draftStoreProvider).drafts['new']!;
        expect(draft.text, message);
        expect(draft.attachments, isEmpty);
        expect(draft.masteryTierFor(container.read(eduHostScopeProvider)), isNull);
        expect(chip, findsNothing);
        await tester.tap(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester, 5);
        expect(harness.controllers['ordinary']!.sent.single, message);
      });
    }

    for (final withdraw in [true, false]) {
      testWidgets('foreign tier alone does not block recovery after switching chat (withdraw: $withdraw)', (tester) async {
        _useTabletView(tester);
        final queued = PendingPrompt(
          requestId: 'queued',
          text: '你好',
          time: DateTime(2027),
          mode: SendMode.steer,
          inboxId: 'inbox',
          slot: InboxSlot.nextTurn,
        );
        final harness = ChatHarness(
          states: {
            's1': ChatState(loading: false, pending: [if (withdraw) queued]),
            's2': const ChatState(loading: false),
          },
        );
        await _pumpShell(tester, harness: harness);
        final container = _container(tester);
        final scopeA = container.read(eduHostScopeProvider);
        container.read(draftStoreProvider.notifier).save(
          's1',
          '/edu-practice ',
          const [],
          masteryTierHostScope: scopeA,
          masteryTier: EduMasteryTier.partial,
        );
        container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
        await pumpFrames(tester, 4);
        final scopeB = container.read(eduHostScopeProvider);
        expect(scopeB, isNot(scopeA));
        final sessions = container.read(currentSessionProvider.notifier);
        sessions.select('s1');
        await pumpFrames(tester, 6);
        final chat = harness.controllers['s1']!;
        final field = find.byType(TextField).first;
        if (withdraw) {
          await tester.enterText(field, '');
          await pumpFrames(tester, 2);
          tester.widget<ChatList>(find.byType(ChatList)).onWithdraw!(queued);
          expect(chat.withdrawn, ['queued']);
          sessions.select('s2');
        } else {
          final result = Completer<bool>();
          chat.sendResult = result.future;
          await tester.enterText(field, queued.text);
          await pumpFrames(tester, 2);
          await tester.tap(find.byIcon(AppIcons.send).first);
          await pumpFrames(tester, 3);
          expect(chat.sent.single, queued.text);
          sessions.select('s2');
          result.complete(false);
        }
        await pumpFrames(tester, 5);
        final recovered = container.read(draftStoreProvider).drafts['s1']!;
        expect(recovered.text, queued.text);
        expect(recovered.masteryTierFor(scopeA), EduMasteryTier.partial);
        expect(recovered.masteryTierFor(scopeB), isNull);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      });
    }

    testWidgets(
      'switching active host clears and isolates unsent draft masteryTier on new and same-ID sessions',
      (tester) async {
        _useTabletView(tester);
        final harness = ChatHarness(
          created: 'host-sent',
          states: {
            's1': const ChatState(loading: false),
          },
        );
        await _pumpShell(tester, harness: harness);
        final container = _container(tester);
        final hostA = container.read(activeHostProvider);
        const hostB = HostRef.ssh('ssh-host-b');

        final file = DraftAttachment.sniff('notes.pdf', _scannedPdf);
        container.read(composeInboxProvider.notifier).push(
          ComposeRequest(
            skill: kEduPracticeSkillName,
            attachments: [file],
            masteryTier: EduMasteryTier.zeroBase,
          ),
        );
        await pumpFrames(tester, 10);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);

        // Switch from Host A to Host B on 'new': Host A's mastery tier must disappear immediately.
        container.read(activeHostProvider.notifier).select(hostB);
        await pumpFrames(tester, 6);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

        // Sending on Host B must NOT carry Host A's mastery tier.
        await tester.tap(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester, 4);
        expect(harness.controllers['host-sent']!.sent.single, '/edu-practice');
        expect(harness.controllers['host-sent']!.sent.single, isNot(contains('本课节奏偏好')));

        // Also test same session ID ('s1') across hosts: Host A's tier on 's1' must not leak to Host B.
        container.read(activeHostProvider.notifier).select(hostA);
        await pumpFrames(tester, 6);
        final scopeA = container.read(eduHostScopeProvider);
        container.read(draftStoreProvider.notifier).save(
          's1',
          '/edu-practice ',
          [file],
          masteryTierHostScope: scopeA,
          masteryTier: EduMasteryTier.partial,
        );
        container.read(currentSessionProvider.notifier).select('s1');
        await pumpFrames(tester, 6);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);

        // Switch to Host B and open its same-ID session 's1': Host A's tier must not appear.
        container.read(activeHostProvider.notifier).select(hostB);
        await pumpFrames(tester, 4);
        container.read(currentSessionProvider.notifier).select('s1');
        await pumpFrames(tester, 6);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsNothing);

        // Switch back to Host A and open 's1': Host A's unsent tier is still preserved.
        container.read(activeHostProvider.notifier).select(hostA);
        await pumpFrames(tester, 4);
        container.read(currentSessionProvider.notifier).select('s1');
        await pumpFrames(tester, 6);
        expect(find.byKey(const ValueKey('edu_composer_mastery_tier_chip')), findsOneWidget);
      },
    );
  });
}

ComposeOrigin _captureOrigin(WidgetTester tester) {
  final ctx = tester.element(find.byType(ChatScreen, skipOffstage: false));
  // Helper widget isn't needed: capture through ProviderScope + ConsumerState isn't public,
  // so use a one-shot Consumer to grab WidgetRef cleanly.
  late ComposeOrigin captured;
  // Since ComposeOrigin only checks activeHost + currentSession + revision, grab via ref:
  final state = (ctx as StatefulElement).state as ConsumerState;
  captured = ComposeOrigin.capture(state.ref);
  return captured;
}
