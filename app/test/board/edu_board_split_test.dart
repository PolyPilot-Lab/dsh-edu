import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/board/edu_home_blank_board_card.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/quote_chip.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../chat/support/pending_notice_harness.dart' show PendingNoticeClient;

const _boardFence = r'''
```dsh-board
{
  "title": "导数切线精讲",
  "subject": "高数",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "求导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "求切线斜率",
          "body": "求 $f(x)=x^2$ 在 $x=1$ 处的斜率。",
          "formula": "f'(x)=2x"
        },
        {
          "id": "s2",
          "kind": "hint",
          "title": "代入求值",
          "body": "把 $x=1$ 代入导函数。",
          "formula": "f'(1)=2"
        }
      ]
    }
  ]
}
```
''';

const _olderBoardFence = r'''
```dsh-board
{
  "id": "board-quadratic",
  "title": "二次函数顶点精讲",
  "subject": "代数",
  "reveal": "step",
  "columns": [
    {
      "id": "q1",
      "title": "配方求顶点",
      "steps": [
        {
          "id": "qs1",
          "kind": "problem",
          "title": "配方法求顶点",
          "body": "把 $y=x^2-2x-3$ 化成顶点式。",
          "formula": "y=(x-1)^2-4"
        },
        {
          "id": "qs2",
          "kind": "concept",
          "title": "读取顶点与零点",
          "body": "顶点为 $(1,-4)$，令 $y=0$ 得 $x=-1,3$。",
          "formula": "x_1=-1,\\;x_2=3"
        }
      ]
    }
  ]
}
```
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
  LayoutPrefs build() => const LayoutPrefs(sidebarOpen: true, panelOpen: true, loaded: true);

  @override
  Future<void> setPanelOpen(bool open) async => state = state.copyWith(panelOpen: open);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);

  @override
  Future<void> togglePanel() => setPanelOpen(!state.panelOpen);
}

Future<void> _pumpShell(
  WidgetTester tester, {
  required ChatHarness harness,
  Brightness brightness = Brightness.light,
}) async {
  mockClipboard(tester);
  await tester.pumpWidget(
    testApp(
      const HomeShell(),
      brightness: brightness,
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        workspacesProvider.overrideWith(_FakeWorkspaces.new),
        layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
        ...harness.overrides,
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

class _RecordingArchive extends EduBoardArchive {
  final writes = <EduBoardSnapshot>[];

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async => null;

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot document, {bool liveUpdate = false}) async {
    writes.add(document);
    return null;
  }
}

SessionSnapshotEvent _boardSnapshot(String title) => SessionSnapshotEvent.fromJson('s1', {
  'header': {'id': 's1'},
  'cursor': 0,
  'records': [
    {
      'type': 'event',
      'event': {
        'seq': 0,
        'time': 1792700000000,
        'type': 'assistant/message',
        'data': {
          'turn': 1,
          'step': 1,
          'message': {
            'id': 'reply',
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': _olderBoardFence.replaceFirst('二次函数顶点精讲', title)},
            ],
          },
        },
      },
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    eduBoardSplitClock = DateTime.now;
    SharedPreferences.setMockInitialValues({
      // Simulate a tablet user whose left session sidebar and detail panel are open.
      LayoutPrefsController.sidebarKey: true,
      LayoutPrefsController.panelKey: true,
    });
  });

  tearDown(() {
    eduBoardSplitClock = DateTime.now;
  });

  testWidgets('a board opened before the next host snapshot cannot auto-save the old chat', (tester) async {
    _useTabletView(tester);
    final a = PendingNoticeClient();
    final b = PendingNoticeClient();
    addTearDown(a.events.close);
    addTearDown(b.events.close);
    final first = _RecordingArchive();
    final second = _RecordingArchive();
    final harness = ChatHarness(session: 's1');
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          for (final override in harness.overrides)
            if (override.origin != activeConnectionProvider && override.origin != chatProvider) override,
          hostLinkProvider.overrideWith((ref, host) => null),
          activeConnectionProvider.overrideWith((ref) {
            final host = ref.watch(activeHostProvider);
            return AsyncData(
              HostConnection(client: host.isLocal ? a : b, isLocal: host.isLocal, kind: host.kind, hostId: host.id),
            );
          }),
          eduBoardArchiveProvider.overrideWith((ref) => ref.watch(activeHostProvider).isLocal ? first : second),
        ],
      ),
    );
    final container = _container(tester);
    a.events.add(_boardSnapshot('Private A'));
    await pumpFrames(tester);
    final header = find.byKey(const ValueKey('chat-edu-board'));
    await tester.tap(header);
    await pumpFrames(tester);
    expect(first.writes.single.title, 'Private A');
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester);

    container.read(activeHostProvider.notifier).select(const HostRef.relay('B'));
    container.read(currentSessionProvider.notifier).select('s1');
    await pumpFrames(tester);
    b.events.add(const SessionStatusEvent('s1', true));
    await pumpFrames(tester);
    expect(container.read(chatProvider('s1')).controlReady, isFalse);
    await tester.tap(header);
    await pumpFrames(tester);
    expect(second.writes, isEmpty);
    expect(find.text('Private A'), findsNothing);
    expect(container.read(chatProvider('s1')).items, isEmpty);
    b.events.add(_boardSnapshot('Current B'));
    await pumpFrames(tester);
    expect(second.writes.single.title, 'Current B');
    expect(second.writes.single.sessionId, 's1');
    expect(tester.takeException(), isNull);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    final modeName = brightness == Brightness.dark ? 'dark' : 'light';

    testWidgets('1280x818 $modeName quoting a step reveals the hidden chat rail and focuses the existing draft', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': ChatState(
            loading: false,
            items: [
              AssistantChatItem(
                id: 'a1',
                text: '看这题白板：\n$_boardFence',
                reasoning: '',
                streaming: false,
                seq: 1,
              ),
            ],
          ),
        },
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2026, 12, 31, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness, brightness: brightness);
      expect(tester.takeException(), isNull);

      // Preserve composer draft across opening and closing the split whiteboard.
      final composerField = find.byType(TextField).first;
      await tester.enterText(composerField, '草稿保留测试');
      tester.widget<TextField>(composerField).focusNode!.unfocus();
      await pumpFrames(tester, 2);

      // Open split whiteboard from header pill -> right chat rail auto-hides to full board width.
      await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
      await pumpFrames(tester, 16);

      expect(tester.takeException(), isNull);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
      expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
      expect(_container(tester).read(eduBoardChatRailHintProvider), isTrue);
      expect(tester.getSize(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0, 1));
      expect(tester.widget<TextField>(composerField).focusNode!.hasFocus, isFalse);
      expect(find.byType(EduBoardPage), findsOneWidget);

      expect(find.text('求切线斜率'), findsOneWidget);
      // The card action now opens a direct follow-up. Exercise the separate
      // quote path without dispatching a prompt or modifying the draft.
      tester.widget<EduBoardPage>(find.byType(EduBoardPage)).onQuote!('白板第 1 步：求切线斜率');
      await pumpFrames(tester, 8);

      final boardRect = tester.getRect(find.byKey(const ValueKey('edu-board-split-slot')));
      final chatRect = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
      final pageRect = tester.getRect(find.byType(EduBoardPage));

      // No left session sidebar or rail crowding the board; saved pref untouched.
      expect(boardRect.left, 0.0);
      expect(pageRect.left, 0.0);
      expect(_container(tester).read(layoutPrefsProvider).sidebarOpen, isTrue);
      // Board sits on LEFT (~70% = 896dp), live chat sits on RIGHT (~30% = 384dp).
      expect(boardRect.width, closeTo(896.0, 1.0));
      expect(chatRect.width, closeTo(384.0, 1.0));
      expect(boardRect.right, lessThanOrEqualTo(chatRect.left + 0.01));
      expect(chatRect.right, closeTo(1280.0, 1.0));

      expect(tester.takeException(), isNull);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
      expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isFalse);
      expect(_container(tester).read(eduBoardChatRailHintProvider), isFalse);
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(tester.widget<TextField>(composerField).controller!.text, '草稿保留测试');
      expect(tester.widget<TextField>(composerField).focusNode!.hasFocus, isTrue);
      expect(_container(tester).read(composerQuoteProvider)['s1'], contains('白板第 1 步'));
      expect(find.byType(QuoteChip), findsOneWidget);
      expect(harness.controllers['s1']!.sent, isEmpty);

      // Closing from board top button keeps the untouched composer draft and restores full width.
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);

      expect(tester.takeException(), isNull);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byType(EduBoardPage), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '草稿保留测试');
      expect(_container(tester).read(composerQuoteProvider)['s1'], contains('白板第 1 步'));
    });

    testWidgets('1280x818 $modeName empty chat renders EduBoardHeroTile and expands via hero & 开始讲解 with zero intermediate overflow', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness();
      await _pumpShell(tester, harness: harness, brightness: brightness);
      expect(tester.takeException(), isNull);

      expect(find.byKey(const ValueKey('edu-board-hero-tile')), findsOneWidget);
      expect(find.byType(EduBoardHeroTile), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-hero-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-hero-start-lecture')), findsOneWidget);
      expect(find.text('交互白板教程'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-hero-skip-tutorial')), findsOneWidget);

      // 1. Tap 展开白板 and verify smooth intermediate animation frames have zero overflow.
      await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
      var sawIntermediateWidth = false;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        final w = tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width;
        if (w > 10.0 && w < 892.0) {
          sawIntermediateWidth = true;
        }
      }
      expect(sawIntermediateWidth, isTrue);

      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
      expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(find.textContaining('教程示例'), findsOneWidget);
      expect(find.text('交互白板教程'), findsOneWidget);

      // Expand right chat rail to verify 70/30 layout without overflow.
      await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
      await pumpFrames(tester, 8);
      final boardRect = tester.getRect(find.byKey(const ValueKey('edu-board-split-slot')));
      final chatRect = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
      expect(boardRect.left, 0.0);
      expect(boardRect.width, closeTo(896.0, 1.0));
      expect(chatRect.width, closeTo(384.0, 1.0));
      expect(boardRect.right, lessThanOrEqualTo(chatRect.left + 0.01));

      // Close back to home across intermediate reverse frames with zero overflow.
      // After experiencing the first-time tutorial, home transitions to the blank whiteboard.
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      }
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byKey(EduHomeBlankBoardCard.cardKey), findsOneWidget);
      expect(find.text('今天想学点什么？'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-hero-tile')), findsNothing);

      // 2. Fresh first visit: tap 开始讲解 CTA -> opens full-width board (rail auto-hidden) with autoStartLecture enabled.
      SharedPreferences.setMockInitialValues({'edu_board.chat_rail_hint_seen.v1': true});
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await _pumpShell(tester, harness: ChatHarness(), brightness: brightness);
      expect(find.byKey(const ValueKey('edu-board-hero-tile')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-hero-start-lecture')));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      }
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
      expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
      expect(_container(tester).read(eduBoardSplitRequestProvider)?.autoStartLecture, isTrue);
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(find.text('暂停讲解'), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));
      expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

      // Cleanly close so lecture auto-advance timer is cancelled before teardown.
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 8);
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduHomeBlankBoardCard.cardKey), findsOneWidget);
    });
  }

  testWidgets('submitting scratchpad ink reveals the hidden rail with a focused, unsent PNG draft', (tester) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [AssistantChatItem(id: 'a1', text: _boardFence, reasoning: '', streaming: false, seq: 1)],
        ),
      },
    );
    await _pumpShell(tester, harness: harness);
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 16);
    await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s1')));
    await pumpFrames(tester);
    await tester.drag(find.byKey(EduBoardScratchpad.canvasKey('s1')), const Offset(48, 12));
    await tester.pump();
    final container = _container(tester);
    final rail = find.byKey(const ValueKey('edu-chat-split-slot'));
    expect(find.text('1 笔'), findsOneWidget);
    expect(container.read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(container.read(eduBoardChatRailHintProvider), isTrue);
    expect(tester.getSize(rail).width, closeTo(0, 1));
    await tester.tap(find.byKey(EduBoardScratchpad.submitKey('s1')));

    // Both Picture.toImage and PNG encoding complete outside the fake clock.
    final tray = find.byType(ComposerTray);
    for (var i = 0; i < 100 && tray.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(container.read(eduBoardSplitOpenProvider), isTrue);
    expect(container.read(eduBoardChatRailCollapsedProvider), isFalse);
    expect(container.read(eduBoardChatRailHintProvider), isFalse);
    expect(tester.getSize(rail).width, closeTo(384, 1));
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.controller!.text, contains('手写笔迹：共 1 笔'));
    final attachment = tester.widget<ComposerTray>(tray).items.single;
    expect(attachment.name, 'whiteboard-ink-s1.png');
    expect(attachment.mediaType, 'image/png');
    expect(harness.controllers['s1']!.sent, isEmpty);
  });

  testWidgets('resizing below 840dp and back keeps the rail hidden without replaying the hint or peek', (tester) async {
    _useTabletView(tester);
    await _pumpShell(tester, harness: ChatHarness(session: 's1'));
    final container = _container(tester);
    final bubble = find.byKey(const ValueKey('edu-board-rail-hint'));
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester);
    expect(bubble, findsOneWidget);

    tester.view.physicalSize = const Size(839, 818);
    await pumpFrames(tester);
    expect(find.byType(EduBoardPage), findsNothing);
    expect(container.read(eduBoardSplitOpenProvider), isTrue);
    expect(container.read(eduBoardChatRailHintProvider), isFalse);

    tester.view.physicalSize = const Size(840, 818);
    await pumpFrames(tester);
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(container.read(eduBoardChatRailCollapsedProvider), isTrue);
    for (var i = 0; i < 8; i++) {
      expect(bubble, findsNothing);
      expect(tester.getSize(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0, 1));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('390x844 phone opens standalone EduBoardPage route and stays in-board on direct follow-up', (
    tester,
  ) async {
    usePhoneView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: '看这题白板：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    );

    await _pumpShell(tester, harness: harness);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);

    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(tester.getRect(find.byType(EduBoardPage)).width, closeTo(390.0, 1.0));

    // Tapping 追问 on phone pops the quick-ask box; submitting sends directly and stays on the board.
    await tester.tap(find.text('追问').first);
    await pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester, 6);

    expect(tester.takeException(), isNull);
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(harness.controllers['s1']!.sent, hasLength(1));
    expect(harness.controllers['s1']!.sent.single, contains('白板第 1 步'));
    expect(harness.controllers['s1']!.sent.single, contains('dsh-board-patch'));
    expect(_container(tester).read(composerQuoteProvider)['s1'], isNull);

    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 10);
  });

  testWidgets('standalone surface follows the next session into split mode and survives restart', (tester) async {
    _useTabletView(tester, size: const Size(390, 844));
    await EduBoardStore.saveSurface(EduBoardSurface.whiteboard.name);
    await _pumpShell(tester, harness: ChatHarness(session: 's1'));
    final container = _container(tester);
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.whiteboard);

    final open = find.byKey(const ValueKey('chat-edu-board'));
    await tester.tap(open);
    await pumpFrames(tester);
    expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).embedded, isFalse);
    await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
    await pumpFrames(tester);
    expect(await EduBoardStore.loadSurface(), EduBoardSurface.gridPaper.name);
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester);

    container.read(currentSessionProvider.notifier).select('s2');
    tester.view.physicalSize = const Size(1280, 818);
    await pumpFrames(tester);
    await tester.tap(open);
    await pumpFrames(tester);
    final board = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    expect(board.embedded, isTrue);
    expect(board.initialSurface, EduBoardSurface.gridPaper);
    expect(find.text('方格纸'), findsOneWidget);
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.gridPaper);

    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpShell(tester, harness: ChatHarness(session: 's2'));
    expect(_container(tester).read(eduBoardActiveSurfaceProvider), EduBoardSurface.gridPaper);
  });

  testWidgets('840x600 exact boundary activates split with 520dp whiteboard, 320dp clamped chat rail, and zero overflow', (
    tester,
  ) async {
    _useTabletView(tester, size: const Size(840, 600));
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: '看这题白板：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    )..sessions.listed = [
        SessionSummary(
          sessionId: 's1',
          updatedAt: DateTime(2026, 12, 31, 10),
          running: false,
          blank: false,
          agentAvailable: true,
        ),
      ];

    await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);

    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(find.byType(EduBoardPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 8);

    final boardRect = tester.getRect(find.byKey(const ValueKey('edu-board-split-slot')));
    final chatRect = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
    final pageRect = tester.getRect(find.byType(EduBoardPage));

    expect(boardRect.left, 0.0);
    expect(pageRect.left, 0.0);
    expect(boardRect.width, closeTo(520.0, 1.0));
    expect(pageRect.width, closeTo(520.0, 1.0));
    expect(chatRect.width, closeTo(320.0, 1.0));
    expect(boardRect.right, lessThanOrEqualTo(chatRect.left + 0.01));
    expect(chatRect.right, closeTo(840.0, 1.0));

    // Close cleanly at the boundary without overflow.
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 10);

    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
    expect(find.byType(EduBoardPage), findsNothing);
  });

  testWidgets('1280x818 with eduEditionProvider=false hides whiteboard entry points and blocks split mode', (
    tester,
  ) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      extra: [eduEditionProvider.overrideWithValue(false)],
    );

    await _pumpShell(tester, harness: harness);
    expect(tester.takeException(), isNull);

    expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
    expect(find.text('交互白板教程'), findsNothing);
    expect(find.byType(EduBoardPage), findsNothing);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);

    // Even if the split flag is flipped directly, non-EDU builds must not activate split mode.
    _container(tester).read(eduBoardSplitOpenProvider.notifier).open();
    await pumpFrames(tester, 8);

    expect(tester.takeException(), isNull);
    expect(find.byType(EduBoardPage), findsNothing);
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, 0.0);
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, greaterThan(400.0));
  });

  testWidgets('split board only accepts teacher annotations after the latest board fence', (tester) async {
    _useTabletView(tester);
    const cue = '```dsh-board-cue\n{"kind":"focus","stepId":"s2"}\n```\n';
    ChatState stateWith(String trailing) => ChatState(
      loading: false,
      items: [
        AssistantChatItem(id: 'old', text: '$_olderBoardFence$cue', reasoning: '', streaming: false, seq: 1),
        AssistantChatItem(id: 'new', text: '$cue$_boardFence$trailing', reasoning: '', streaming: false, seq: 2),
      ],
    );
    final harness = ChatHarness(session: 's1', states: {'s1': stateWith('')});
    await _pumpShell(tester, harness: harness);
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);
    expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).initialCues, isEmpty);
    harness.controllers['s1']!.emit(stateWith(cue));
    await pumpFrames(tester);
    expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).initialCues.single.stepId, 's2');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('1280x818 tapping inline EduBoardBlock opens that exact doc in 70/30 split pane (not full-screen route)', (
    tester,
  ) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: '先看这道二次函数：\n$_olderBoardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
            AssistantChatItem(
              id: 'a2',
              text: '再看导数切线：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 2,
            ),
          ],
        ),
      },
    )..sessions.listed = [
        SessionSummary(
          sessionId: 's1',
          updatedAt: DateTime(2026, 12, 31, 10),
          running: false,
          blank: false,
          agentAvailable: true,
        ),
      ];

    await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);

    final olderCard = find.byKey(const ValueKey('edu-board-card-board-quadratic'));
    await tester.ensureVisible(olderCard);
    await pumpFrames(tester, 2);

    final olderOpenBtn = find.descendant(
      of: olderCard,
      matching: find.byKey(const ValueKey('edu-board-open')),
    );
    expect(olderOpenBtn, findsOneWidget);
    await tester.ensureVisible(olderOpenBtn);
    await tester.tap(olderOpenBtn);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    }

    // Opened THAT specific older doc inside the split pane (auto-hiding the chat rail on entry).
    expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(_container(tester).read(eduBoardSplitRequestProvider)?.doc?.id, 'board-quadratic');
    expect(_container(tester).read(eduBoardSplitRequestProvider)?.autoStartLecture, isTrue);
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(
      find.descendant(of: find.byType(EduBoardPage), matching: find.text('二次函数顶点精讲')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(EduBoardPage), matching: find.text('配方法求顶点')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 8);
    final boardRect = tester.getRect(find.byKey(const ValueKey('edu-board-split-slot')));
    final pageRect = tester.getRect(find.byType(EduBoardPage));
    final chatRect = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
    expect(boardRect.width, closeTo(896.0, 1.0));
    expect(pageRect.width, closeTo(896.0, 1.0));
    expect(chatRect.width, closeTo(384.0, 1.0));

    // Closing resets split request cleanly and cancels lecture timer.
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
    expect(_container(tester).read(eduBoardSplitRequestProvider), isNull);
  });

  testWidgets('sprint summary opened from the chalkboard rail keeps dark glass and light text', (tester) async {
    _useTabletView(tester);
    await _pumpShell(tester, harness: ChatHarness(session: 's1'));
    final container = _container(tester);
    container.read(eduBoardActiveSurfaceProvider.notifier).set(EduBoardSurface.chalkboard);
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 8);
    final intake = EduMaterialIntakePipeline.analyze(fileName: 'exam.txt', rawText: '1. 求 2 + 3 的值。');
    container.read(eduSprintControllerProvider.notifier).start(
      subject: '数学',
      allQuestions: intake.questions,
      minutes: 15,
    );
    await pumpFrames(tester);
    final summary = find.text('看复习单');
    expect(Theme.of(tester.element(find.byType(ChatScreen))).brightness, Brightness.light);
    expect(Theme.of(tester.element(summary)).brightness, Brightness.dark);
    await tester.tap(summary);
    await pumpFrames(tester);

    final title = find.text('数学 · 复习单');
    final glass = find.ancestor(of: title, matching: find.byType(GlassSurface)).first;
    final fill = tester.widget<GlassSurface>(glass).resolveFinish(tester.element(glass)).fill;
    expect(fill.computeLuminance(), lessThan(0.15));
    expect(tester.widget<Text>(title).style!.color!.computeLuminance(), greaterThan(0.65));
    final body = find.descendant(of: glass, matching: find.byType(SelectableText));
    expect(tester.widget<SelectableText>(body).style!.color!.computeLuminance(), greaterThan(0.65));
    expect(container.read(eduSprintControllerProvider), isNull);
  });

  testWidgets('1280x818 split right chat rail theme & inline EduBoardBlock synchronize live across all 3 surfaces', (
    tester,
  ) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: '看这题白板：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    );

    await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 12);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);

    ThemeData railTheme() {
      final railScaffold = find.descendant(
        of: find.byKey(const ValueKey('edu-chat-split-slot')),
        matching: find.byType(Scaffold),
      );
      return Theme.of(tester.element(railScaffold.first));
    }

    Color? inlineBoardCardBg() {
      final cardFinder = find.descendant(
        of: find.byKey(const ValueKey('edu-chat-split-slot')),
        matching: find.byKey(const ValueKey('edu-board-card-s1_a1')),
      );
      expect(cardFinder, findsOneWidget);
      final box = tester.widget<Container>(cardFinder).decoration as BoxDecoration?;
      return box?.color;
    }

    // The dark board, inline card and chat rail inherit the desk palette.
    expect(find.text('黑板'), findsOneWidget);
    expect(_container(tester).read(eduBoardActiveSurfaceProvider), EduBoardSurface.chalkboard);
    final chalkRail = railTheme();
    final studio = chalkRail.extension<EduStudioPalette>()!;
    expect(chalkRail.brightness, Brightness.dark);
    expect(chalkRail.scaffoldBackgroundColor, studio.canvas);
    expect(chalkRail.colorScheme.surface, studio.canvas);
    expect(chalkRail.colorScheme.primary, studio.accent);
    expect(chalkRail.extension<DshSurfaces>()?.userBubble, studio.userBubble);
    expect(contrastRatio(chalkRail.colorScheme.onSurface, chalkRail.scaffoldBackgroundColor), greaterThanOrEqualTo(7));
    expect(inlineBoardCardBg(), studio.boardPaper);

    // 2. Cycle to 暖白板 -> warm light rail (#F6F1E6), warm ivory userBubble (#EAE2D2), inline card warm ivory.
    await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
    await pumpFrames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.text('暖白板'), findsOneWidget);
    expect(_container(tester).read(eduBoardActiveSurfaceProvider), EduBoardSurface.whiteboard);
    final whiteRail = railTheme();
    expect(whiteRail.brightness, Brightness.light);
    expect(whiteRail.scaffoldBackgroundColor, const Color(0xFFF6F1E6));
    expect(whiteRail.colorScheme.surface, const Color(0xFFF6F1E6));
    expect(whiteRail.extension<DshSurfaces>()?.userBubble, const Color(0xFFEAE2D2));
    expect(whiteRail.colorScheme.onSurface.computeLuminance(), lessThan(0.25));
    expect(inlineBoardCardBg(), const Color(0xFFFAF6EE));

    // 3. Cycle to 方格纸 -> cool light rail (#F0F5FC), cool blue userBubble (#DDEAFD), inline card cool grid.
    await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
    await pumpFrames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.text('方格纸'), findsOneWidget);
    expect(_container(tester).read(eduBoardActiveSurfaceProvider), EduBoardSurface.gridPaper);
    final gridRail = railTheme();
    expect(gridRail.brightness, Brightness.light);
    expect(gridRail.scaffoldBackgroundColor, const Color(0xFFF0F5FC));
    expect(gridRail.colorScheme.surface, const Color(0xFFF0F5FC));
    expect(gridRail.extension<DshSurfaces>()?.userBubble, const Color(0xFFDDEAFD));
    expect(gridRail.colorScheme.onSurface.computeLuminance(), lessThan(0.25));
    expect(inlineBoardCardBg(), const Color(0xFFF2F7FE));
  });

  testWidgets('1280x818 collapsing right chat rail expands board to 100%, preserves draft, and shows unread AI dot', (
    tester,
  ) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: '看这题白板：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    )..sessions.listed = [
        SessionSummary(
          sessionId: 's1',
          updatedAt: DateTime(2026, 12, 31, 10),
          running: false,
          blank: false,
          agentAvailable: true,
        ),
      ];

    await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
    await tester.enterText(find.byType(TextField).first, '收折保留草稿');
    await pumpFrames(tester, 2);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    // Wait past the first-time elastic peek (300ms delay + 980ms peek) so the rail settles fully hidden.
    await pumpFrames(tester, 30);
    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));
    expect(tester.getRect(find.byType(EduBoardPage)).width, closeTo(1280.0, 1.0));
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));
    expect(find.byKey(const ValueKey('edu-board-toggle-rail')), findsOneWidget);
    expect(find.text('展开讲解'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-rail-unread-dot')), findsNothing);

    // New AI reply arrives while auto-collapsed -> lights unread accent dot on 展开讲解.
    harness.controllers['s1']!.emit(
      ChatState(
        loading: false,
        items: [
          AssistantChatItem(
            id: 'a1',
            text: '看这题白板：\n$_boardFence',
            reasoning: '',
            streaming: false,
            seq: 1,
          ),
          const AssistantChatItem(
            id: 'a2',
            text: '再补一句：切线斜率就是导函数在这一点的取值。',
            reasoning: '',
            streaming: false,
            seq: 2,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 2);
    expect(find.byKey(const ValueKey('edu-board-rail-unread-dot')), findsOneWidget);

    // Expand right chat rail -> restores 896/384, clears unread dot, keeps draft intact!
    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 6);
    expect(tester.takeException(), isNull);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isFalse);
    expect(find.byKey(const ValueKey('edu-board-rail-unread-dot')), findsNothing);
    expect(find.text('收起对话'), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(896.0, 1.0));
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(384.0, 1.0));
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '收折保留草稿');

    // Collapsing again -> returns to 100% board width; closing split resets collapsed state cleanly.
    await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
    await pumpFrames(tester, 6);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 8);
    expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
    expect(_container(tester).read(eduBoardChatRailCollapsedProvider), isFalse);
  });

  group('EduBoardExpandPolicy adaptive auto-expand state machine', () {
    test('learns after 3 distinct boards, deduplicates same doc, ignores tutorials, resets on skip, and locks manual', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(eduBoardExpandPolicyProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.learning);
      expect(container.read(eduBoardExpandPolicyProvider).streak, 0);

      // Tutorial boards never count.
      ctrl.recordManualExpand('edu-sample-board');
      ctrl.recordManualExpand('edu-sample-s1');
      expect(container.read(eduBoardExpandPolicyProvider).streak, 0);

      // Same board clicked repeatedly counts once.
      ctrl.recordManualExpand('doc-1');
      ctrl.recordManualExpand('doc-1');
      ctrl.recordManualExpand('doc-1');
      expect(container.read(eduBoardExpandPolicyProvider).streak, 1);

      // Skipping an arrived explanation board by sending a new message resets streak to 0.
      ctrl.markBoardArrived('doc-skipped');
      ctrl.onUserSentMessage();
      expect(container.read(eduBoardExpandPolicyProvider).streak, 0);

      // 3 distinct boards promote learning -> autoLearned and persist.
      ctrl.recordManualExpand('doc-a');
      expect(container.read(eduBoardExpandPolicyProvider).streak, 1);
      ctrl.recordManualExpand('doc-b');
      expect(container.read(eduBoardExpandPolicyProvider).streak, 2);
      ctrl.recordManualExpand('doc-c');
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.autoLearned);
      expect(container.read(eduBoardExpandPolicyProvider).autoExpands, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(await EduBoardStore.loadExpandPolicy(), 'autoLearned');
      expect(await EduBoardStore.loadExpandStreak(), 3);

      // Explicit manualLocked persists and NEVER auto-reverts even after 4 distinct clicks.
      ctrl.setPolicy(EduBoardExpandPolicy.manualLocked);
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.manualLocked);
      expect(container.read(eduBoardExpandPolicyProvider).streak, 0);
      ctrl.recordManualExpand('doc-x1');
      ctrl.recordManualExpand('doc-x2');
      ctrl.recordManualExpand('doc-x3');
      ctrl.recordManualExpand('doc-x4');
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.manualLocked);
      expect(container.read(eduBoardExpandPolicyProvider).autoExpands, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(await EduBoardStore.loadExpandPolicy(), 'manualLocked');
    });

    testWidgets('historical boards never auto-expand, newly closed board auto-expands, and <=3s quick exit locks manual', (
      tester,
    ) async {
      _useTabletView(tester);
      var now = DateTime(2027, 1, 1, 12, 0, 0);
      eduBoardSplitClock = () => now;

      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': ChatState(
            loading: false,
            items: [
              // Historical board already present on session entry.
              AssistantChatItem(
                id: 'hist1',
                text: '历史白板：\n$_olderBoardFence',
                reasoning: '',
                streaming: false,
                seq: 1,
              ),
            ],
          ),
        },
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
      // Set learned policy after shell boots; historical board must NOT falsely auto-expand!
      _container(tester).read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoLearned);
      await pumpFrames(tester, 4);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);

      // Stream an UNCLOSED board -> must not auto-expand yet.
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            AssistantChatItem(
              id: 'hist1',
              text: '历史白板：\n$_olderBoardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
            const AssistantChatItem(
              id: 'live1',
              text: '新讲解白板：\n```dsh-board\n{"title":"流式未闭合"',
              reasoning: '',
              streaming: true,
              seq: 2,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 3);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);

      // Fence closes -> auto-expands immediately!
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: false,
          items: [
            AssistantChatItem(
              id: 'hist1',
              text: '历史白板：\n$_olderBoardFence',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
            AssistantChatItem(
              id: 'live1',
              text: '新讲解白板：\n$_boardFence',
              reasoning: '',
              streaming: false,
              seq: 2,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 12);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
      expect(_container(tester).read(eduBoardSplitRequestProvider)?.triggeredAutomatically, isTrue);

      // User closes within 2.4s (<= 3s quick-exit window) -> shows confirmation banner!
      now = now.add(const Duration(milliseconds: 2400));
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsOneWidget);
      expect(find.text('刚刚自动展开了白板，以后遇到讲解白板还要默认自动展开吗？'), findsOneWidget);

      // User chooses 改回点磁贴再展开 -> permanently locked to manualLocked!
      await tester.tap(find.byKey(const ValueKey('edu-board-quick-exit-manual')));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsNothing);
      expect(_container(tester).read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.manualLocked);

      // Even if 3 more distinct boards are manually clicked, policy stays manualLocked.
      final policyCtrl = _container(tester).read(eduBoardExpandPolicyProvider.notifier);
      policyCtrl.recordManualExpand('m1');
      policyCtrl.recordManualExpand('m2');
      policyCtrl.recordManualExpand('m3');
      expect(_container(tester).read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.manualLocked);
    });

    testWidgets('choosing 保持自动展开 promotes to autoConfirmed and suppresses future quick-exit prompts', (
      tester,
    ) async {
      _useTabletView(tester);
      var now = DateTime(2027, 1, 1, 14, 0, 0);
      eduBoardSplitClock = () => now;

      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      );

      await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
      _container(tester).read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoLearned);
      await pumpFrames(tester, 2);

      // Live board 1 arrives -> auto-expands -> quick exit at 1.5s -> banner appears.
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          items: [
            AssistantChatItem(id: 'b1', text: '第一题：\n$_boardFence', reasoning: '', streaming: false, seq: 1),
          ],
        ),
      );
      await pumpFrames(tester, 10);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);

      now = now.add(const Duration(milliseconds: 1500));
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsOneWidget);

      // Tap 保持自动展开 -> autoConfirmed.
      await tester.tap(find.byKey(const ValueKey('edu-board-quick-exit-keep')));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsNothing);
      expect(_container(tester).read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.autoConfirmed);

      // Live board 2 arrives -> auto-expands -> quick exit at 1.0s -> NO nagging prompt!
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          items: [
            AssistantChatItem(id: 'b1', text: '第一题：\n$_boardFence', reasoning: '', streaming: false, seq: 1),
            AssistantChatItem(id: 'b2', text: '第二题：\n$_olderBoardFence', reasoning: '', streaming: false, seq: 2),
          ],
        ),
      );
      await pumpFrames(tester, 10);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);

      now = now.add(const Duration(milliseconds: 1000));
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsNothing);
    });

    testWidgets('InterfacePage exposes 讲解白板自动展开 switch only in EDU mode and toggles policy cleanly', (
      tester,
    ) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 6);

      final switchFinder = find.byKey(const ValueKey('edu-board-auto-expand-switch'));
      await tester.scrollUntilVisible(switchFinder, 120, scrollable: find.byType(Scrollable).first);
      await pumpFrames(tester, 2);
      expect(switchFinder, findsOneWidget);
      expect(find.text('讲解白板自动展开'), findsOneWidget);

      final container = ProviderScope.containerOf(tester.element(switchFinder));
      expect(container.read(eduBoardExpandPolicyProvider).autoExpands, isFalse);

      // Turn ON -> autoConfirmed.
      await tester.tap(switchFinder);
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.autoConfirmed);

      // Turn OFF -> manualLocked.
      await tester.tap(switchFinder);
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.manualLocked);

      // Non-EDU builds hide the whiteboard auto-expand switch.
      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-board-auto-expand-switch')), findsNothing);
    });
  });
}
