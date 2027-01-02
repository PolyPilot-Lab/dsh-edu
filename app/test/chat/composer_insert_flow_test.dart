// The chat screen takes a word handed over by another page (技能 ›
// 「在对话里用」 / 「新对话里用」): into the right composer, at the caret,
// focused, with a short confirmation that stays clear of the composer. A
// picked skill always goes out as a message, never as a look-alike command.

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/composer_toast.dart';
import 'package:dsh_app/ui/chat/empty_actions.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/edu/edu_sprint_bar.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/phone/phone_skill_detail_page.dart';
import 'package:dsh_app/ui/safe_mode/engine_failure_card.dart';
import 'package:dsh_app/ui/session/session_detail_page.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../desktop/support.dart' show desktopApp, desktopOverrides, useDesktop;
import '../phone/support.dart' as phone;
import '../remote/traffic/fake_host.dart' show FakeHost, FakeTunnelCarrier;
import '../safe_mode/support.dart';
import '../shell/adaptive/support.dart' show homeOverrides, useWindow;
import 'support/harness.dart';

Future<ProviderContainer> _pump(WidgetTester tester, ChatHarness harness) async {
  usePhoneView(tester);
  mockClipboard(tester);
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
  await pumpFrames(tester);
  return ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
}

// The study desk can show a separate whiteboard topic field alongside the composer.
Finder get _composerField => find.descendant(of: find.byType(Composer), matching: find.byType(TextField));

TextEditingController _field(WidgetTester tester) => tester.widget<TextField>(_composerField).controller!;

bool _focused(WidgetTester tester) => tester.widget<TextField>(_composerField).focusNode!.hasFocus;

void main() {
  setUpAll(loadTestFonts);

  testWidgets('this conversation: at the caret, focused, confirmed', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(_composerField, '总结这个文件');
    _field(tester).selection = const TextSelection.collapsed(offset: 2);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 14);

    expect(_field(tester).text, '总结 /pdf 这个文件');
    expect(_field(tester).selection, const TextSelection.collapsed(offset: 8));
    expect(_focused(tester), isTrue);
    expect(container.read(composerInsertProvider), isNull, reason: 'taken once');
    expect(container.read(currentSessionProvider), 's1');

    // The confirmation renders as a compact top-right corner popup tinted to
    // the active theme rather than a full-width bottom SnackBar banner.
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
    expect(find.text(composerInsertedText), findsOneWidget);
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final header = tester.getRect(find.byKey(const ValueKey('chat-header-bar')));
    final popup = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(popup.right, moreOrLessEquals(screen.width - 16, epsilon: 1));
    expect(popup.top, greaterThanOrEqualTo(header.bottom));
    expect(popup.top, lessThan(screen.height * 0.35));
    expect(popup.width, lessThan(screen.width * 0.7));
    expect(popup.bottom, lessThan(tester.getRect(find.byType(Composer)).top));

    tester.view.padding = const FakeViewPadding(top: 48);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await pumpFrames(tester, 3);
    expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
    expect(tester.getRect(find.byKey(composerCornerNoticeKey)).bottom, lessThan(tester.getRect(find.byType(Composer)).top));

    // Dismiss cleanly before test ends so no overlay timer remains pending.
    await tester.tap(find.byKey(composerCornerNoticeKey));
    await tester.pump();
    expect(find.byKey(composerCornerNoticeKey), findsNothing);
  });

  for (final next in ['s2', 's1']) {
    testWidgets('selecting $next before the first frame retires the pending s1 confirmation', (tester) async {
      final container = await _pump(tester, ChatHarness(session: 's1'));
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      expect(_field(tester).text, '/pdf ');
      container.read(currentSessionProvider.notifier).select(next);
      await pumpFrames(tester, 3);
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });
  }

  for (final (frames, phase) in [(0, 'pending'), (1, 'inserted but unmounted'), (3, 'visible')]) {
    testWidgets('disconnect retires the $phase confirmation', (tester) async {
      final container = await _pump(tester, ChatHarness(session: 's1'));
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, frames);
      expect(find.byKey(composerCornerNoticeKey), frames > 1 ? findsOneWidget : findsNothing);
      _setConnection(tester, container, null);
      await pumpFrames(tester, 3);
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });

    testWidgets('same-client mux loss retires the $phase confirmation without changing drafts', (tester) async {
      final container = await _pump(tester, ChatHarness(session: 's1'));
      final host = FakeHost(topLevel: 1, subagents: 0, longTurns: 0);
      final client = DshClient.withCarrier(
        FakeTunnelCarrier(host),
        muxOptions: const MuxOptions(retryCaps: [Duration(seconds: 10)]),
      );
      final ready = client.mux.start();
      await tester.pump(Duration.zero);
      await ready;
      _setConnection(tester, container, HostConnection(client: client, isLocal: true));
      await pumpFrames(tester, 3);
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, frames);
      expect(find.byKey(composerCornerNoticeKey), frames > 1 ? findsOneWidget : findsNothing);

      host.drop();
      await pumpFrames(tester, 3);
      expect(client.mux.state, DshConnectionState.reconnecting);
      expect(container.read(activeConnectionProvider).requireValue!.client, same(client));
      expect(container.read(currentSessionProvider), 's1');
      expect(_field(tester).text, '/pdf ');
      expect(find.byKey(composerCornerNoticeKey), findsNothing);

      client.mux.reconnect();
      await tester.pump(Duration.zero);
      expect(client.mux.state, DshConnectionState.connected);
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, 3);
      expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
      await client.close();
    });
  }

  testWidgets('desktop split confirmation clears the chat rail header with and without a sprint', (tester) async {
    useDesktop(tester, const Size(1440, 900));
    mockClipboard(tester);
    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(), eduEditionProvider.overrideWithValue(true)]),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    container.read(eduBoardActiveSurfaceProvider.notifier).set(EduBoardSurface.chalkboard);
    container.read(eduBoardSplitOpenProvider.notifier).open();
    container.read(eduBoardChatRailCollapsedProvider.notifier).set(false);
    await pumpFrames(tester, 10);
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 4);

    final slot = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
    final header = tester.getRect(find.byKey(const ValueKey('chat-header-bar')));
    final popup = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(tester.getSize(find.byKey(const ValueKey('edu-board-split-slot'))).width, greaterThan(0));
    expect(popup.left, greaterThanOrEqualTo(slot.left));
    expect(popup.right, lessThanOrEqualTo(slot.right));
    expect(popup.top, greaterThanOrEqualTo(header.bottom), reason: 'header $header, popup $popup');
    expect(find.byKey(const ValueKey('chat-edu-board')).hitTestable(), findsOneWidget);
    final fill = tester.widget<Material>(find.byKey(composerCornerNoticeKey)).color!;
    expect(fill.computeLuminance(), lessThan(0.25), reason: 'chalkboard rail theme must override light app theme');
    expect(fill.g, greaterThan(fill.r), reason: 'chalkboard rail popup must carry chalkboard green tint');

    await tester.tap(find.byKey(composerCornerNoticeKey));
    await tester.pump();
    container.read(eduSprintControllerProvider.notifier).start(
      subject: '数学',
      allQuestions: splitExamText('1. 计算 2+2 的结果是多少？\n2. 计算 3+3 的结果是多少？'),
      minutes: 25,
      sessionId: 's1',
    );
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 4);
    final sprint = tester.getRect(find.byType(EduSprintBar));
    final confirmation = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(confirmation.top, greaterThanOrEqualTo(sprint.bottom), reason: 'sprint $sprint, popup $confirmation');
    expect(find.byKey(const ValueKey('edu-sprint-bar-next')).hitTestable(), findsOneWidget);
  });

  testWidgets('non-EDU desktop anchors confirmation inside chat column clear of SessionDetailPage panel', (
    tester,
  ) async {
    useDesktop(tester, const Size(1440, 900));
    mockClipboard(tester);
    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(panelOpen: true), eduEditionProvider.overrideWithValue(false)]),
    );
    await pumpFrames(tester, 6);
    expect(find.byType(SessionDetailPage), findsOneWidget);

    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 4);

    final chatRect = tester.getRect(find.byType(ChatScreen));
    final headerRect = tester.getRect(find.byKey(const ValueKey('chat-header-bar')));
    final panelRect = tester.getRect(find.byType(SessionDetailPage));
    final popupRect = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(popupRect.right, moreOrLessEquals(chatRect.right - 16, epsilon: 1));
    expect(popupRect.right, lessThanOrEqualTo(headerRect.right));
    expect(popupRect.right, lessThan(panelRect.left));
    expect(popupRect.overlaps(panelRect), isFalse);
  });

  testWidgets('landscape phone inside HomeShell clears right cutout safe area and rising keyboard', (tester) async {
    useWindow(tester, const Size(844, 390), left: 48, right: 48);
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        HomeShell(chatBuilder: (openDrawer) => ChatScreen(onOpenDrawer: openDrawer, backdrop: false)),
        overrides: [...homeOverrides(session: 's1'), eduEditionProvider.overrideWithValue(true)],
      ),
    );
    await pumpFrames(tester, 6);

    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    container.read(eduSprintControllerProvider.notifier).start(
      subject: '数学',
      allQuestions: splitExamText('1. 计算 2+2 的结果是多少？\n2. 计算 3+3 的结果是多少？'),
      minutes: 25,
      sessionId: 's1',
    );
    await pumpFrames(tester, 3);

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 4);

    final popupBefore = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(popupBefore.right, moreOrLessEquals(844 - 48 - 16, epsilon: 1));
    expect(popupBefore.top, greaterThanOrEqualTo(tester.getRect(find.byType(EduSprintBar)).bottom));

    // DPR is 2 in useWindow: 400 physical px == 200 logical px soft keyboard.
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.resetViewInsets);
    await pumpFrames(tester, 4);

    final popupTyping = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(popupTyping.right, moreOrLessEquals(844 - 48 - 16, epsilon: 1));
    expect(popupTyping.bottom, lessThan(tester.getRect(find.byType(Composer)).top));
  });

  for (final (frames, phase) in [(0, 'pending'), (1, 'inserted but unmounted'), (3, 'visible')]) {
    testWidgets('pushing another route retires the $phase confirmation', (tester) async {
      final container = await _pump(tester, ChatHarness(session: 's1'));
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, frames);
      expect(find.byKey(composerCornerNoticeKey), frames > 1 ? findsOneWidget : findsNothing);

      Navigator.of(tester.element(find.byType(ChatScreen))).push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Settings'))),
      );
      await pumpFrames(tester, 6);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });

    testWidgets('collapsing the desktop split chat rail retires the $phase confirmation', (tester) async {
      useDesktop(tester, const Size(1440, 900));
      mockClipboard(tester);
      await tester.pumpWidget(
        desktopApp(overrides: [...desktopOverrides(), eduEditionProvider.overrideWithValue(true)]),
      );
      await pumpFrames(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(eduBoardSplitOpenProvider.notifier).open();
      container.read(eduBoardChatRailCollapsedProvider.notifier).set(false);
      await pumpFrames(tester, 10);

      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, frames);
      expect(find.byKey(composerCornerNoticeKey), frames > 1 ? findsOneWidget : findsNothing);

      container.read(eduBoardChatRailCollapsedProvider.notifier).set(true);
      await pumpFrames(tester, 10);
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });
  }

  testWidgets('composer insert while covered by a pushed route does not leak an overlay', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1'));
    Navigator.of(tester.element(find.byType(ChatScreen))).push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('FullscreenBoard'))),
    );
    await pumpFrames(tester, 8);
    expect(find.text('FullscreenBoard'), findsOneWidget);

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 6);
    expect(find.byKey(composerCornerNoticeKey), findsNothing);
  });

  testWidgets('composer insert reveals a collapsed desktop split rail before anchoring inside it', (tester) async {
    useDesktop(tester, const Size(1440, 900));
    mockClipboard(tester);
    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(), eduEditionProvider.overrideWithValue(true)]),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    container.read(eduBoardSplitOpenProvider.notifier).open();
    await pumpFrames(tester, 15);
    expect(container.read(eduBoardChatRailCollapsedProvider), isTrue);
    expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    // While the rail is still animating open from 0px, the toast must not float over the whiteboard.
    await pumpFrames(tester, 2);
    expect(container.read(eduBoardChatRailCollapsedProvider), isFalse);
    expect(find.byKey(composerCornerNoticeKey), findsNothing);

    // Rail animation is 220ms; pumpFrames uses 100ms steps, so 6 frames (600ms)
    // settles the rail while remaining well inside the 1.66s notice lifetime.
    await pumpFrames(tester, 6);
    final slotRect = tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot')));
    final headerRect = tester.getRect(find.byKey(const ValueKey('chat-header-bar')));
    final popupRect = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(slotRect.width, greaterThan(200));
    expect(popupRect.left, greaterThanOrEqualTo(slotRect.left));
    expect(popupRect.right, lessThanOrEqualTo(slotRect.right));
    expect(popupRect.top, greaterThanOrEqualTo(headerRect.bottom));
  });

  testWidgets('re-collapsing a revealing split rail cancels its pending confirmation', (tester) async {
    useDesktop(tester, const Size(1440, 900));
    mockClipboard(tester);
    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(), eduEditionProvider.overrideWithValue(true)]),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    container.read(eduBoardSplitOpenProvider.notifier).open();
    await pumpFrames(tester, 15);

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    await pumpFrames(tester, 2);
    container.read(eduBoardChatRailCollapsedProvider.notifier).set(true);
    await pumpFrames(tester, 6);
    expect(find.byKey(composerCornerNoticeKey), findsNothing);
  });

  for (final (frames, phase) in [(0, 'pending'), (3, 'visible')]) {
    testWidgets('activeHostProvider A -> B -> A bounce retires the $phase confirmation', (tester) async {
      final host = _MutableHost(HostRef.local);
      final container = await _pump(
        tester,
        ChatHarness(session: 's1', extra: [activeHostProvider.overrideWith(() => host)]),
      );
      container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
      await pumpFrames(tester, frames);
      expect(find.byKey(composerCornerNoticeKey), frames > 1 ? findsOneWidget : findsNothing);

      host.set(const HostRef.ssh('lab'));
      host.set(HostRef.local);
      await pumpFrames(tester, 4);
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });
  }

  testWidgets('a skill that adds lines: the top-right popup stays clear of the grown composer', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(_composerField, '一段很长的话' * 12);
    await tester.pump();
    await pumpFrames(tester, 14);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    final before = tester.getRect(find.byType(Composer)).height;

    container
        .read(composerInsertProvider.notifier)
        .request(ComposerInsert.skill('一个名字很长很长很长很长的技能' * 4, sessionId: 's1'));
    // Measure after the composer settles, before the brief confirmation expires.
    await pumpFrames(tester, 10);

    expect(tester.getRect(find.byType(Composer)).height, greaterThan(before), reason: 'the insert did add a line');
    expect(find.byType(SnackBar), findsNothing);
    final popup = tester.getRect(find.byKey(composerCornerNoticeKey));
    expect(popup.bottom, lessThan(tester.getRect(find.byType(Composer)).top));

    await tester.tap(find.byKey(composerCornerNoticeKey));
    await tester.pump();
    expect(find.byKey(composerCornerNoticeKey), findsNothing);
  });

  testWidgets('a new conversation: the open one keeps its draft', (tester) async {
    final container = await _pump(tester, ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)}));
    await tester.enterText(_composerField, '还没发的话');
    await tester.pump();

    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: null));
    await pumpFrames(tester, 6);

    expect(container.read(currentSessionProvider), isNull);
    expect(find.byType(eduEdition ? EduStudyDesk : ChatEmptyState), findsOneWidget);
    expect(_field(tester).text, '/pdf ');
    expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
    expect(_focused(tester), isTrue);
    expect(container.read(draftStoreProvider).drafts['s1']?.text, '还没发的话');
  });

  for (final origin in [HostRef.local, const HostRef.ssh('lab'), const HostRef.relay('other-device')]) {
    testWidgets('a managed phone skill opens a new local composer from ${origin.kind}', (tester) async {
      const name = 'phone-read-catalog';
      final native = phone.FakePhoneNative();
      native.skills[name] = {
        'name': name, 'display': 'Read catalog', 'description': 'Read items', 'whenToUse': 'When browsing',
        'apps': ['example.catalog'], 'source': 'learned', 'state': 'active', 'uses': 1, 'recent': ['ok'],
        'updatedAt': 100, 'history': <int>[],
        'sections': {for (final k in ['entry', 'steps', 'pitfalls', 'success', 'handoff']) k: 'Check the list.'},
      };
      native.install();
      final harness = ChatHarness(
        session: 'prior',
        created: 'fresh',
        states: {'prior': const ChatState(loading: false)},
        extra: [activeHostProvider.overrideWith(() => phone.FixedActiveHost(origin))],
      );
      final container = await _pump(tester, harness);
      tester.view.physicalSize = const Size(780, 4200);
      await pumpFrames(tester, 3);
      await tester.enterText(_composerField, 'Unsent note in the original chat');
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpFrames(tester, 3);
      final context = tester.element(find.byType(ChatScreen));
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PhoneSkillDetailPage(name: name)));
      await pumpFrames(tester, 12);
      final use = find.byKey(const ValueKey('phone-skill-use'));
      await tester.ensureVisible(use);
      await tester.tap(use);
      await pumpFrames(tester, 12);
      expect(container.read(activeHostProvider), HostRef.local);
      expect(container.read(currentSessionProvider), isNull);
      expect(container.read(draftStoreProvider).drafts['prior']?.text, 'Unsent note in the original chat');
      expect(_field(tester).text, '/$name ');
      expect(harness.sessions.creates, 0);
      await tester.tap(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 6);
      expect(harness.sessions.creates, 1);
      expect(harness.controllers['fresh']!.sent, ['/$name']);
    });
  }

  testWidgets('asked before the chat was built', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
    final show = ValueNotifier(false);
    addTearDown(show.dispose);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<bool>(
          valueListenable: show,
          builder: (_, on, _) => on ? const ChatScreen() : const SizedBox(),
        ),
        overrides: harness.overrides,
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(SizedBox).first));
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('pdf', sessionId: 's1'));
    show.value = true;
    await pumpFrames(tester, 6);
    expect(_field(tester).text, '/pdf ');
    expect(container.read(composerInsertProvider), isNull);
  });

  testWidgets('a picked skill goes out as a message in a new chat', (tester) async {
    // `go` is the start of the host command `goal`: typed by hand, a bare
    // `/go` would pick that command; picked from 技能 it is the skill.
    final harness = ChatHarness(created: 'fresh');
    final container = await _pump(tester, harness);
    container.read(composerInsertProvider.notifier).request(ComposerInsert.skill('go', sessionId: null));
    await pumpFrames(tester, 4);
    expect(_field(tester).text, '/go ');

    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester, 4);
    expect(harness.sessions.creates, 1);
    expect(harness.controllers['fresh']!.sent, ['/go']);
    expect(harness.controllers['fresh']!.commandLines, isEmpty);
  });

  testWidgets('the engine failure card keeps the only primary action', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(
      connected: false,
      runtime: () => RecordingRuntime(LocalRuntimeState(loaded: true, status: failedStatus())),
    );
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          activeConnectionProvider.overrideWithValue(AsyncError<HostConnection?>(StateError('raw'), StackTrace.empty)),
          ...harness.overrides.skip(1),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    expect(find.byType(EngineFailureCard), findsOneWidget);
    expect(find.byType(EmptyPrimaryPill), findsNothing);
    expect(find.text('重新连接'), findsNothing);
  });

  testWidgets('a remote host never shows the local engine failure card', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(
      runtime: () => RecordingRuntime(LocalRuntimeState(loaded: true, status: failedStatus())),
    );
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          ...harness.overrides,
          activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('box'))),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    expect(find.byType(EngineFailureCard), findsNothing);
    expect(find.byType(eduEdition ? EduStudyDesk : ChatEmptyState), findsOneWidget);
  });
}

void _setConnection(WidgetTester tester, ProviderContainer container, HostConnection? connection) {
  final overrides = tester.widget<ProviderScope>(find.byType(ProviderScope).first).overrides;
  container.updateOverrides([
    for (final override in overrides)
      if (override.origin != activeConnectionProvider) override,
    activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(connection)),
  ]);
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this.host);
  final HostRef host;
  @override
  HostRef build() => host;
}

class _MutableHost extends ActiveHostController {
  _MutableHost(this.initial);
  final HostRef initial;
  @override
  HostRef build() => initial;
  void set(HostRef next) => state = next;
}
