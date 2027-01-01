import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_rail_hint.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    eduBoardRailHintHoldDuration = const Duration(milliseconds: 2800);
  });

  tearDown(() {
    eduBoardRailHintHoldDuration = const Duration(milliseconds: 2800);
  });

  void useTabletView(WidgetTester tester) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 818);
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpShell(
    WidgetTester tester, {
    required ChatHarness harness,
    bool disableAnimations = false,
  }) async {
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        MediaQuery(
          data: MediaQueryData(
            size: const Size(1280, 818),
            disableAnimations: disableAnimations,
          ),
          child: const HomeShell(),
        ),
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

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

  testWidgets('entering split whiteboard auto-hides right chat rail, peeks elastically once with "对话在这里", and never repeats', (
    tester,
  ) async {
    useTabletView(tester);
    final harness = ChatHarness(session: 's1');
    await pumpShell(tester, harness: harness);

    // 1. First open -> right chat rail auto-hides and triggers first-time elastic peek + hint bubble.
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 2);
    expect(containerOf(tester).read(eduBoardSplitOpenProvider), isTrue);
    expect(containerOf(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(containerOf(tester).read(eduBoardChatRailHintProvider), isTrue);
    expect(await EduBoardStore.loadChatRailHintSeen(), isTrue);

    // Sample frames through the elastic peek window (delay 300ms + peek 980ms).
    var sawElasticPeek = false;
    var sawHintBubble = false;
    for (var i = 0; i < 28; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      final chatW = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width;
      if (i >= 6 && i <= 24 && chatW > 20.0 && chatW < 90.0) {
        sawElasticPeek = true;
      }
      if (find.byKey(const ValueKey('edu-board-rail-hint')).evaluate().isNotEmpty) {
        sawHintBubble = true;
      }
    }
    expect(sawElasticPeek, isTrue, reason: 'First entry should elastically peek the hidden right chat rail');
    expect(sawHintBubble, isTrue, reason: 'First entry should show the "对话在这里" hint bubble');
    expect(find.text('对话在这里'), findsOneWidget);
    // After the peek tucks back, the whiteboard fills 100% width cleanly.
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

    // Tapping the "对话在这里" hint bubble dismisses the hint and expands the right chat rail.
    await tester.tap(find.byKey(const ValueKey('edu-board-rail-hint')));
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(containerOf(tester).read(eduBoardChatRailHintProvider), isFalse);
    expect(containerOf(tester).read(eduBoardChatRailCollapsedProvider), isFalse);
    expect(find.byKey(const ValueKey('edu-board-rail-hint')), findsNothing);
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(384.0, 1.0));

    // 2. Close and re-open whiteboard -> still auto-hides right rail, does NOT replay the first-time hint or peek.
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 8);
    expect(containerOf(tester).read(eduBoardSplitOpenProvider), isFalse);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 12);
    expect(containerOf(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(containerOf(tester).read(eduBoardChatRailHintProvider), isFalse);
    expect(find.byKey(const ValueKey('edu-board-rail-hint')), findsNothing);
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

    // Clean close so no timers remain pending.
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first-time hint auto-dismisses after hold duration and respects reduced motion', (tester) async {
    useTabletView(tester);
    eduBoardRailHintHoldDuration = const Duration(milliseconds: 300);
    final harness = ChatHarness(session: 's1');
    await pumpShell(tester, harness: harness, disableAnimations: true);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 3);

    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(containerOf(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(find.byKey(const ValueKey('edu-board-rail-hint')), findsOneWidget);
    // Under reduced motion, the rail does not bounce out; board stays full width immediately.
    expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1280.0, 1.0));

    // Auto-dismisses cleanly after eduBoardRailHintHoldDuration.
    await tester.pump(const Duration(milliseconds: 350));
    await pumpFrames(tester, 2);
    expect(containerOf(tester).read(eduBoardChatRailHintProvider), isFalse);
    expect(find.byKey(const ValueKey('edu-board-rail-hint')), findsNothing);
  });

  testWidgets('persisted rail-hint-seen preference suppresses hint on fresh launch', (tester) async {
    useTabletView(tester);
    SharedPreferences.setMockInitialValues({'edu_board.chat_rail_hint_seen.v1': true});
    final harness = ChatHarness(session: 's1');
    await pumpShell(tester, harness: harness);

    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 12);

    expect(containerOf(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(containerOf(tester).read(eduBoardChatRailHintProvider), isFalse);
    expect(find.byKey(const ValueKey('edu-board-rail-hint')), findsNothing);
  });
}
