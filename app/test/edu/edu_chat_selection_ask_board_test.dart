// EDU AI-reply text-selection quick actions (「追问此处」 / 「白板精讲」):
// - Non-EDU mode and user bubbles never expose EDU selection actions; ordinary
//   「引用」 stays unchanged.
// - In EDU mode, selecting AI reply text offers 「追问此处」 (quote + gentle
//   follow-up without overwriting existing draft) and 「白板精讲」 (quote +
//   `/edu-board` skill badge that legally triggers whiteboard teaching &
//   auto-expand on send).
// - Blank/whitespace selections never trigger invalid actions.

import 'dart:async';

import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_chip.dart';
import 'package:dsh_app/ui/chat/mention/mention_syntax.dart';
import 'package:dsh_app/ui/chat/widgets/message_menu.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_app/ui/chat/widgets/quote_chip.dart';
import 'package:dsh_app/ui/edu/edu_chat_selection_actions.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _streamingStep1Prefix = r'''
老师开始为你拆解：
```dsh-board
{
  "id": "board-selection-stream",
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

void _useTabletView(WidgetTester tester, {Size size = const Size(1280, 818)}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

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
}

Future<void> _pumpShell(
  WidgetTester tester, {
  required ChatHarness harness,
  bool requestIds = false,
}) async {
  mockClipboard(tester);
  await tester.pumpWidget(
    testApp(
      const HomeShell(),
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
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

Future<void> _holdAt(WidgetTester tester, Offset at) async {
  final gesture = await tester.startGesture(at);
  for (var held = Duration.zero; held < kLongPressTimeout * 1.2; held += const Duration(milliseconds: 16)) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    eduBoardSplitClock = DateTime.now;
    eduBoardAutoPromptDuration = const Duration(milliseconds: 3000);
    eduBoardAutoPromptTick = const Duration(milliseconds: 100);
  });

  group('edu_chat_selection_actions pure helpers', () {
    test('blank or whitespace-only selections return null safely', () {
      for (final raw in ['', ' ', '   \n\t\r\n  ']) {
        expect(
          planEduAskSelection(selected: raw, currentDraft: TextEditingValue.empty),
          isNull,
          reason: 'ask "$raw"',
        );
        expect(
          planEduBoardSelection(selected: raw, currentDraft: TextEditingValue.empty),
          isNull,
          reason: 'board "$raw"',
        );
      }
    });

    test('overlong selections reuse normalizeQuote truncation', () {
      final raw = '导' * (maxQuoteLength + 80);
      final askPlan = planEduAskSelection(selected: raw, currentDraft: TextEditingValue.empty)!;
      final boardPlan = planEduBoardSelection(selected: raw, currentDraft: TextEditingValue.empty)!;
      expect(askPlan.quote.runes.length, maxQuoteLength + 1);
      expect(askPlan.quote.endsWith('…'), isTrue);
      expect(boardPlan.quote, askPlan.quote);
    });

    test('planEduAskSelection prefills empty draft and never overwrites existing user text', () {
      final emptyPlan = planEduAskSelection(
        selected: '  函数在闭区间连续  ',
        currentDraft: const TextEditingValue(text: '   '),
      )!;
      expect(emptyPlan.quote, '函数在闭区间连续');
      expect(emptyPlan.skillName, isNull);
      expect(emptyPlan.draftValue.text, kEduAskSelectionPrompt);
      expect(emptyPlan.draftValue.selection, const TextSelection.collapsed(offset: kEduAskSelectionPrompt.length));

      const typed = TextEditingValue(
        text: '为什么不能取开区间端点？',
        selection: TextSelection.collapsed(offset: 5),
      );
      final preserved = planEduAskSelection(selected: '函数在闭区间连续', currentDraft: typed)!;
      expect(preserved.quote, '函数在闭区间连续');
      expect(preserved.draftValue, typed);
    });

    test('planEduBoardSelection attaches /edu-board without overwriting or duplicating', () {
      final emptyPlan = planEduBoardSelection(
        selected: '拉格朗日中值定理',
        currentDraft: TextEditingValue.empty,
      )!;
      expect(emptyPlan.quote, '拉格朗日中值定理');
      expect(emptyPlan.skillName, 'edu-board');
      expect(emptyPlan.draftValue.text, '/edu-board ');
      expect(emptyPlan.draftValue.selection, const TextSelection.collapsed(offset: 11));

      const existing = TextEditingValue(
        text: '为什么这里需要连续？',
        selection: TextSelection.collapsed(offset: 4),
      );
      final prepended = planEduBoardSelection(selected: '拉格朗日中值定理', currentDraft: existing)!;
      expect(prepended.draftValue.text, '/edu-board 为什么这里需要连续？');
      expect(prepended.draftValue.selection, const TextSelection.collapsed(offset: 15));

      const alreadyHasSkill = TextEditingValue(
        text: '/edu-board 帮我举反例',
        selection: TextSelection.collapsed(offset: 16),
      );
      final unchanged = planEduBoardSelection(selected: '拉格朗日中值定理', currentDraft: alreadyHasSkill)!;
      expect(unchanged.draftValue, alreadyHasSkill);

      const trailingSkill = TextEditingValue(
        text: '帮我举反例 /edu-board',
        selection: TextSelection.collapsed(offset: 16),
      );
      expect(
        planEduBoardSelection(selected: '拉格朗日中值定理', currentDraft: trailingSkill)!.draftValue,
        trailingSkill,
      );

      const prefixOnly = TextEditingValue(
        text: '/edu-board-extra 看一下',
        selection: TextSelection.collapsed(offset: 20),
      );
      expect(
        planEduBoardSelection(selected: '拉格朗日中值定理', currentDraft: prefixOnly)!.draftValue.text,
        '/edu-board /edu-board-extra 看一下',
      );
    });
  });

  group('detectEduLearningIntent with quotedText & /edu-board', () {
    test('explicit /edu-board with quoted passage resolves to whiteboard intent', () {
      final bare = detectEduLearningIntent('/edu-board', quotedText: '拉格朗日中值定理表明存在 ξ∈(a,b)');
      expect(bare.kind, EduLearningKind.whiteboard);
      expect(bare.topic, contains('拉格朗日中值定理'));

      final withQuestion = detectEduLearningIntent(
        '/edu-board 为什么必须闭区间连续？',
        quotedText: '拉格朗日中值定理',
      );
      expect(withQuestion.kind, EduLearningKind.whiteboard);
      expect(withQuestion.topic, contains('必须闭区间连续'));

      final trailing = detectEduLearningIntent(
        '这一步换元怎么来的 /edu-board',
        quotedText: '令 u = x^2',
      );
      expect(trailing.kind, EduLearningKind.whiteboard);
    });

    test('bare /edu-board without quote or attachment stays none, and opt-outs win', () {
      expect(detectEduLearningIntent('/edu-board'), EduLearningIntent.none);
      expect(detectEduLearningIntent('/edu-board', quotedText: '  \n\t '), EduLearningIntent.none);
      for (final text in [
        '/edu-board 不用白板',
        '/edu-board 不要使用白板',
        '/edu-board 只给文字答案',
        '/edu-board-extra',
        '/edu-practice',
        '/compact',
      ]) {
        expect(
          detectEduLearningIntent(text, quotedText: '拉格朗日中值定理'),
          EduLearningIntent.none,
          reason: text,
        );
      }
    });
  });

  group('MessageSelection & select-text sheet toolbar', () {
    testWidgets('without EDU callbacks, toolbar shows 引用 only and hides EDU actions', (tester) async {
      final quoted = <String>[];
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: MessageSelection(
                text: 'alpha beta gamma',
                onQuote: quoted.add,
                child: const Text('alpha beta gamma', key: ValueKey('msg')),
              ),
            ),
          ),
        ),
      );
      await _holdAt(tester, tester.getCenter(find.byKey(const ValueKey('msg'))));
      expect(find.text('引用'), findsOneWidget);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);

      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(quoted, ['beta']);
    });

    testWidgets('with EDU callbacks, tapping 追问此处 / 白板精讲 fires callback and closes toolbar', (tester) async {
      final asked = <String>[];
      final boarded = <String>[];
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: MessageSelection(
                text: 'alpha beta gamma',
                onQuote: (_) {},
                onEduAskSelection: asked.add,
                onEduBoardSelection: boarded.add,
                child: const Text('alpha beta gamma', key: ValueKey('msg')),
              ),
            ),
          ),
        ),
      );

      await _holdAt(tester, tester.getCenter(find.byKey(const ValueKey('msg'))));
      expect(find.text('引用'), findsOneWidget);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsOneWidget);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsOneWidget);

      await tester.tap(find.text(MessageSelection.eduAskSelectionLabel));
      await tester.pumpAndSettle();
      expect(asked, ['beta']);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);

      await _holdAt(tester, tester.getCenter(find.byKey(const ValueKey('msg'))));
      await tester.tap(find.text(MessageSelection.eduBoardSelectionLabel));
      await tester.pumpAndSettle();
      expect(boarded, ['beta']);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);
    });

    testWidgets('selecting whitespace-only text never shows or triggers EDU actions', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: MessageSelection(
                text: '     ',
                onQuote: (_) => calls++,
                onEduAskSelection: (_) => calls++,
                onEduBoardSelection: (_) => calls++,
                child: const Text('     ', key: ValueKey('blank')),
              ),
            ),
          ),
        ),
      );
      await _holdAt(tester, tester.getCenter(find.byKey(const ValueKey('blank'))));
      expect(find.text('引用'), findsNothing);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);
      expect(calls, 0);
    });

    testWidgets('showSelectTextSheet exposes EDU actions only when provided', (tester) async {
      final boarded = <String>[];
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showSelectTextSheet(
                    context,
                    '拉格朗日中值定理需要函数闭区间连续',
                    markdown: true,
                    onQuote: (_) {},
                    onEduAskSelection: (_) {},
                    onEduBoardSelection: boarded.add,
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.longPress(find.textContaining('闭区间连续', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('追问此处'), findsOneWidget);
      expect(find.text('白板精讲'), findsOneWidget);
      await tester.tap(find.text('白板精讲'));
      await tester.pumpAndSettle();
      expect(boarded, hasLength(1));
      expect(boarded.single.trim(), isNotEmpty);
      expect(find.byType(SelectionArea), findsNothing);
    });
  });

  group('ChatScreen EDU selection end-to-end', () {
    ChatHarness selectionHarness(String Function() host) => ChatHarness(
      session: 's1',
      extra: [eduHostScopeProvider.overrideWith((ref) => host())],
      states: const {
        's1': ChatState(
          loading: false,
          items: [AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: '')],
        ),
      },
    );

    testWidgets('the board banner masks the full quote before clipping while the prompt keeps it', (tester) async {
      _useTabletView(tester);
      final harness = selectionHarness(() => 'A');
      await _pumpShell(tester, harness: harness);
      tester.widget<MessageSelection>(find.byType(MessageSelection)).onEduBoardSelection!(testKey);
      await pumpFrames(tester, 4);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      expect(withoutAppNotes(harness.controllers['s1']!.sent.single), '> $testKey\n\n/edu-board');
      final topic = _container(tester).read(eduBoardAutoPromptProvider)!.topic;
      expect(topic, '${testKey.substring(0, 8)}${'•' * 10}…');
      expect(find.textContaining('「$topic」'), findsOneWidget);
    });

    testWidgets('the same session ID on another host cannot show or send the old quote', (tester) async {
      _useTabletView(tester);
      var host = 'A';
      final harness = selectionHarness(() => host);
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      final old = tester.widget<MessageSelection>(find.byType(MessageSelection));
      old.onQuote!('passage A');
      container.read(composerQuoteProvider.notifier).set('new', 'new A');
      await pumpFrames(tester, 4);
      final chip = tester.widget<QuoteChip>(find.byType(QuoteChip));
      expect(chip.quote, 'passage A');

      // Repoint the destination without changing the client, profile ID or session.
      host = 'B';
      container.invalidate(eduHostScopeProvider);
      old.onEduBoardSelection!('before rebuild');
      await pumpFrames(tester, 4);
      old.onEduAskSelection!('late sheet');
      old.onQuote!('old quote');
      await pumpFrames(tester, 4);
      expect(container.read(composerQuoteProvider), isEmpty);
      expect(find.byType(QuoteChip), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);

      await tester.enterText(find.byType(TextField).first, 'hello');
      await pumpFrames(tester, 2);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      expect(harness.controllers['s1']!.sent, ['hello']);

      tester.widget<MessageSelection>(find.byType(MessageSelection)).onQuote!('passage B');
      chip.onRemove();
      expect(container.read(composerQuoteProvider), {'s1': 'passage B'});
      host = 'A';
      container.invalidate(eduHostScopeProvider);
      await pumpFrames(tester, 4);
      expect(container.read(composerQuoteProvider), {'s1': 'passage A', 'new': 'new A'});
    });

    testWidgets('a late failed send cannot restore a quote on a repointed host with the same client', (tester) async {
      _useTabletView(tester);
      var host = 'A';
      final harness = selectionHarness(() => host);
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      final chat = harness.controllers['s1']!;
      final result = Completer<bool>();
      chat.sendResult = result.future;
      tester.widget<MessageSelection>(find.byType(MessageSelection)).onEduAskSelection!('passage A');
      await pumpFrames(tester, 4);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      expect(chat.sent.single, '> passage A\n\n$kEduAskSelectionPrompt');

      host = 'B';
      container.invalidate(eduHostScopeProvider);
      result.complete(false);
      await pumpFrames(tester, 4);
      expect(container.read(composerQuoteProvider), isEmpty);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);
    });

    testWidgets('non-EDU mode hides 追问此处 / 白板精讲 on AI replies and keeps 引用 unchanged', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        extra: [eduEditionProvider.overrideWithValue(false)],
        states: {
          's1': const ChatState(
            loading: false,
            items: [
              AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: ''),
            ],
          ),
        },
      );
      await _pumpShell(tester, harness: harness);
      await _holdAt(tester, tester.getCenter(find.textContaining('lagrange', findRichText: true)));

      expect(find.text('引用'), findsOneWidget);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);

      await tester.tap(find.text('引用'));
      await pumpFrames(tester, 4);
      expect(_container(tester).read(composerQuoteProvider)['s1'], 'lagrange');
    });

    testWidgets('EDU mode does not add 追问此处 / 白板精讲 to user bubbles', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': ChatState(
            loading: false,
            items: [
              UserChatItem(
                seq: 1,
                time: DateTime(2027),
                text: 'alpha studentprompt gamma',
                images: const [],
                files: const [],
              ),
            ],
          ),
        },
      );
      await _pumpShell(tester, harness: harness);
      await _holdAt(tester, tester.getCenter(find.textContaining('studentprompt', findRichText: true)));

      expect(find.text('引用'), findsOneWidget);
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);
    });

    testWidgets('EDU mode 追问此处 sets quote chip, prefills gentle prompt, and preserves existing draft', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': const ChatState(
            loading: false,
            items: [
              AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: ''),
            ],
          ),
        },
      );
      await _pumpShell(tester, harness: harness);

      // Empty draft -> fills gentle follow-up prompt + quote chip, focused.
      await _holdAt(tester, tester.getCenter(find.textContaining('lagrange', findRichText: true)));
      expect(find.text(MessageSelection.eduAskSelectionLabel), findsOneWidget);
      await tester.tap(find.text(MessageSelection.eduAskSelectionLabel));
      await pumpFrames(tester, 4);

      expect(find.text(MessageSelection.eduAskSelectionLabel), findsNothing);
      expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, 'lagrange');
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller!.text, kEduAskSelectionPrompt);
      expect(field.focusNode!.hasFocus, isTrue);

      // Sending a quoted follow-up stays in chat without forcing whiteboard prompt.
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      final chat = harness.controllers['s1']!;
      expect(chat.sent.single, '> lagrange\n\n$kEduAskSelectionPrompt');
      expect(chat.sent.single, isNot(contains(eduBoardTeachingNote)));
      expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);

      // Existing draft -> never overwritten!
      const userDraft = '请问为什么开区间端点不参与？';
      await tester.enterText(find.byType(TextField).first, userDraft);
      await pumpFrames(tester, 2);
      await _holdAt(tester, tester.getCenter(find.textContaining('lagrange', findRichText: true)));
      await tester.tap(find.text(MessageSelection.eduAskSelectionLabel));
      await pumpFrames(tester, 4);

      expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, 'lagrange');
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, userDraft);
    });

    testWidgets('EDU mode 白板精讲 sets quote + /edu-board skill and auto-opens whiteboard on send', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': const ChatState(
            loading: false,
            items: [
              AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: ''),
            ],
          ),
        },
      );
      await _pumpShell(tester, harness: harness, requestIds: true);

      await _holdAt(tester, tester.getCenter(find.textContaining('lagrange', findRichText: true)));
      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsOneWidget);
      await tester.tap(find.text(MessageSelection.eduBoardSelectionLabel));
      await pumpFrames(tester, 4);

      expect(find.text(MessageSelection.eduBoardSelectionLabel), findsNothing);
      expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, 'lagrange');
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller!.text, '/edu-board ');
      expect(field.focusNode!.hasFocus, isTrue);
      expect(
        find.byWidgetPredicate((w) => w is MentionChip && w.kind == MentionKind.skill && w.label == 'edu-board'),
        findsOneWidget,
      );

      // Sending immediately with quote + /edu-board legally triggers whiteboard intent & auto-expand!
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      final chat = harness.controllers['s1']!;
      final sent = chat.sent.single;
      expect(withoutAppNotes(sent), '> lagrange\n\n/edu-board');
      expect(sent, contains(eduBoardTeachingNote));
      expect(_container(tester).read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);

      chat.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            const AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: ''),
            UserChatItem(seq: 2, time: DateTime(2027), text: sent, images: const [], files: const [], requestId: 'r1'),
            const AssistantChatItem(
              id: 'd1',
              rowKey: 'm2.0',
              text: _streamingStep1Prefix,
              reasoning: '',
              streaming: true,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.id, 'board-selection-stream');
    });

    testWidgets('EDU mode 白板精讲 preserves existing draft text while prepending /edu-board badge', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': const ChatState(
            loading: false,
            items: [
              AssistantChatItem(id: 'a1', seq: 1, text: 'alpha lagrange gamma', reasoning: ''),
            ],
          ),
        },
      );
      await _pumpShell(tester, harness: harness);

      await tester.enterText(find.byType(TextField).first, '尤其是几何直觉怎么理解？');
      await pumpFrames(tester, 2);

      await _holdAt(tester, tester.getCenter(find.textContaining('lagrange', findRichText: true)));
      await tester.tap(find.text(MessageSelection.eduBoardSelectionLabel));
      await pumpFrames(tester, 4);

      expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, 'lagrange');
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '/edu-board 尤其是几何直觉怎么理解？');
      expect(
        find.byWidgetPredicate((w) => w is MentionChip && w.kind == MentionKind.skill && w.label == 'edu-board'),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);
      final sent = harness.controllers['s1']!.sent.single;
      expect(withoutAppNotes(sent), '> lagrange\n\n/edu-board 尤其是几何直觉怎么理解？');
      expect(sent, contains(eduBoardTeachingNote));
      expect(_container(tester).read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
    });
  });
}
