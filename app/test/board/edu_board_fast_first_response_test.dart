import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _EdgeVoiceSettings extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() =>
      const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: edgeTtsDefaultVoice);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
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

class _FakeEdgeSocket implements EdgeTtsSocket {
  _FakeEdgeSocket({required this.onSsml});

  final void Function(String ssmlFrame) onSsml;
  final _ctrl = StreamController<Object?>();
  var _sent = 0;

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void send(String data) {
    _sent++;
    if (_sent == 2) {
      onSsml(data);
      scheduleMicrotask(() {
        if (_ctrl.isClosed) return;
        const header = 'Path:audio\r\nContent-Type:audio/mpeg\r\n';
        final headerBytes = header.codeUnits;
        final payload = Uint8List.fromList([
          (headerBytes.length >> 8) & 0xFF,
          headerBytes.length & 0xFF,
          ...headerBytes,
          0xFF,
          0xFB,
          0x90,
          0x00,
        ]);
        _ctrl.add(payload);
        _ctrl.add('Path:turn.end\r\n\r\n');
        unawaited(_ctrl.close());
      });
    }
  }

  @override
  Future<void> close() async {
    if (!_ctrl.isClosed) await _ctrl.close();
  }
}

void _useTabletView(WidgetTester tester, {Size size = const Size(1280, 818)}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

void main() {
  setUp(() {
    resetEdgeTtsCircuitBreaker();
    edgeTtsCache.clear();
  });

  tearDown(() {
    resetEdgeTtsCircuitBreaker();
    edgeTtsCache.clear();
  });

  testWidgets('learned auto-expand opens split board on streaming step 1, prefetches step-0 audio once, and prewarms prefs', (
    tester,
  ) async {
    _useTabletView(tester);
    SharedPreferences.setMockInitialValues({
      'edu_board.expand_policy.v1': EduBoardExpandPolicy.autoConfirmed.name,
      'edu_board.write_pace.v1': EduBoardWritePace.fast.name,
      'edu_board.advance_mode.v1': 'stepByStep',
    });

    final ssmlRequests = <String>[];
    EdgeTtsConnector fakeConnector() => (uri, headers) async => _FakeEdgeSocket(onSsml: ssmlRequests.add);

    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': const ChatState(loading: false, items: []),
      },
    );

    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const HomeShell(),
        overrides: [
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          edgeTtsPrefetchConnectorProvider.overrideWithValue(fakeConnector()),
          ...harness.overrides,
        ],
      ),
    );
    await pumpFrames(tester, 8);

    final container = _container(tester);
    // Board write pace and advance mode preferences are already pre-warmed before any board opens.
    expect(container.read(eduBoardWritePaceProvider.notifier).isLoaded, isTrue);
    expect(container.read(eduBoardAdvanceModeProvider.notifier).isLoaded, isTrue);
    expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.fast);
    expect(container.read(eduBoardExpandPolicyProvider).autoExpands, isTrue);
    expect(container.read(eduBoardSplitOpenProvider), isFalse);

    // Emit streaming board whose step 1 just closed while step 2 is still unfinished (fence still open!).
    const streamingStep1 = '''好，马上开始：
```dsh-board
{"id":"fast_stream_1","title":"极速首响测试","subject":"高数","reveal":"step","steps":[{"id":"s1","kind":"concept","title":"直觉引入","body":"先把函数写成幂函数","say":"我们先看最核心的求导直觉"},{"id":"s2","title":"正在生成第二步","body":"还在流式''';

    harness.controllers['s1']!.emit(
      ChatState(
        loading: false,
        running: true,
        items: [
          AssistantChatItem(
            id: 'a1',
            rowKey: 'r1',
            text: streamingStep1,
            reasoning: '',
            streaming: true,
            seq: 1,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    // Split board opened IMMEDIATELY on step 1 without waiting for fence closure!
    expect(container.read(eduBoardSplitOpenProvider), isTrue);
    expect(find.byType(EduBoardPage), findsOneWidget);
    final boardPage = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    expect(boardPage.isStreaming, isTrue);
    expect(boardPage.doc.steps, hasLength(1));

    // Step-0 Edge TTS audio was proactively prefetched once into edgeTtsCache!
    expect(ssmlRequests, hasLength(1));
    expect(ssmlRequests.single, contains('我们先看最核心的求导直觉'));

    // Further streaming tokens in step 2 append cleanly without duplicating step-0 prefetch.
    const streamingStep2Done = '''好，马上开始：
```dsh-board
{"id":"fast_stream_1","title":"极速首响测试","subject":"高数","reveal":"step","steps":[{"id":"s1","kind":"concept","title":"直觉引入","body":"先把函数写成幂函数","say":"我们先看最核心的求导直觉"},{"id":"s2","kind":"derivation","title":"展开求导","body":"按幂法则得 2x","say":"第二步直接套幂法则"}]}
```''';

    harness.controllers['s1']!.emit(
      ChatState(
        loading: false,
        running: false,
        items: [
          AssistantChatItem(
            id: 'a1',
            rowKey: 'r1',
            text: streamingStep2Done,
            reasoning: '',
            streaming: false,
            seq: 1,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 6);

    expect(ssmlRequests, hasLength(1));
    final updatedPage = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    expect(updatedPage.isStreaming, isFalse);
    expect(updatedPage.doc.steps, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing chat cancels a step-0 connection while the voice provider stays alive', (tester) async {
    _useTabletView(tester);
    SharedPreferences.setMockInitialValues({
      'edu_board.expand_policy.v1': EduBoardExpandPolicy.learning.name,
    });
    final showChat = ValueNotifier(true);
    addTearDown(showChat.dispose);
    final handshake = Completer<EdgeTtsSocket>();
    final requests = <String>[];
    var connects = 0;
    final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<bool>(
          valueListenable: showChat,
          builder: (_, visible, _) => visible ? const HomeShell() : const SizedBox.shrink(),
        ),
        overrides: [
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) {
            connects++;
            return handshake.future;
          }),
          ...harness.overrides,
        ],
      ),
    );
    await pumpFrames(tester, 8);
    final container = _container(tester);
    final voice = container.read(readAloudProvider.notifier);
    harness.controllers['s1']!.emit(ChatState(
      loading: false,
      running: true,
      items: [
        AssistantChatItem(
          id: 'a1',
          rowKey: 'r1',
          text: '```dsh-board\n{"id":"gone","steps":[{"body":"求导","say":"先看导数的定义"}',
          reasoning: '',
          streaming: true,
          seq: 1,
        ),
      ],
    ));
    await pumpFrames(tester, 6);
    expect(connects, 1);
    showChat.value = false;
    await pumpFrames(tester, 3);
    expect(find.byType(ChatScreen, skipOffstage: false), findsNothing);
    expect(container.read(readAloudProvider.notifier), same(voice));
    final socket = _FakeEdgeSocket(onSsml: requests.add);
    handshake.complete(socket);
    await pumpFrames(tester, 4);
    expect(requests, isEmpty);
    expect(socket._ctrl.isClosed, isTrue);
  });

  testWidgets('explicit opt-out suppresses streaming auto-open and voice prefetch for that reply', (tester) async {
    _useTabletView(tester);
    SharedPreferences.setMockInitialValues({
      'edu_board.expand_policy.v1': EduBoardExpandPolicy.autoConfirmed.name,
    });
    final requests = <String>[];
    final harness = ChatHarness(session: 's1', states: {'s1': const ChatState(loading: false)});
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const HomeShell(),
        overrides: [
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) async => _FakeEdgeSocket(onSsml: requests.add)),
          ...harness.overrides,
        ],
      ),
    );
    await pumpFrames(tester, 8);
    final container = _container(tester);
    expect(container.read(eduBoardExpandPolicyProvider).autoExpands, isTrue);
    const decline = '不要使用白板，讲讲导数';
    await tester.enterText(find.byType(TextField).first, decline);
    await pumpFrames(tester, 2);
    await tester.tap(find.byIcon(AppIcons.send).first);
    await pumpFrames(tester, 3);
    final chat = harness.controllers['s1']!;
    expect(chat.sent.single, decline);
    final user = UserChatItem(seq: 1, time: DateTime(2027), text: decline, images: const [], files: const []);
    const prefix = '```dsh-board\n{"id":"declined","steps":[{"body":"求导","say":"先看导数的定义"}';
    for (final streaming in [true, false]) {
      chat.emit(ChatState(
        loading: false,
        running: streaming,
        items: [
          user,
          AssistantChatItem(
            id: 'a2',
            rowKey: 'r2',
            seq: 2,
            reasoning: '',
            streaming: streaming,
            text: streaming ? prefix : '$prefix]}\n```',
          ),
        ],
      ));
      await pumpFrames(tester, 8);
      expect((container.read(eduBoardSplitOpenProvider), requests.length), (false, 0));
    }
  });

  testWidgets('never prefetches assisted, predict, or closedBook step-0 audio prematurely', (tester) async {
    _useTabletView(tester);
    SharedPreferences.setMockInitialValues({
      'edu_board.expand_policy.v1': EduBoardExpandPolicy.learning.name,
    });

    final ssmlRequests = <String>[];
    EdgeTtsConnector fakeConnector() => (uri, headers) async => _FakeEdgeSocket(onSsml: ssmlRequests.add);

    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': const ChatState(loading: false, items: []),
      },
    );

    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const HomeShell(),
        overrides: [
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          edgeTtsPrefetchConnectorProvider.overrideWithValue(fakeConnector()),
          ...harness.overrides,
        ],
      ),
    );
    await pumpFrames(tester, 8);

    const spoilerCases = <String>[
      // Assisted hint step
      '```dsh-board\n{"id":"g_hint","title":"提示","steps":[{"id":"h1","kind":"hint","title":"提示","body":"看这里","say":"这是提示语音"}]}',
      // Predict step (must not leak explanation audio before prediction commit)
      '```dsh-board\n{"id":"g_pred","title":"预测","steps":[{"id":"p1","kind":"concept","title":"先猜一猜","body":"方向朝哪","say":"正确答案是向右","predict":{"prompt":"选方向","options":["左","右"],"answerIndex":1,"explain":"向右"}}]}',
      // Closed-book check step
      '```dsh-board\n{"id":"g_cb","title":"闭卷","steps":[{"id":"c1","kind":"check","title":"闭卷测","body":"做一下","say":"答案是选项B","closedBook":{"stem":"求值","kind":"choice","options":["A","B"],"correctOptionIndex":1}}]}',
    ];

    for (var i = 0; i < spoilerCases.length; i++) {
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            AssistantChatItem(
              id: 'a_$i',
              rowKey: 'r_$i',
              text: spoilerCases[i],
              reasoning: '',
              streaming: true,
              seq: i + 1,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 5);
    }

    expect(ssmlRequests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('skips step-0 TTS prefetch when user disabled voiceLecturingEnabled', (tester) async {
    _useTabletView(tester);
    SharedPreferences.setMockInitialValues({
      'edu_board.expand_policy.v1': EduBoardExpandPolicy.autoConfirmed.name,
    });

    final ssmlRequests = <String>[];
    EdgeTtsConnector fakeConnector() => (uri, headers) async => _FakeEdgeSocket(onSsml: ssmlRequests.add);

    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': const ChatState(loading: false, items: []),
      },
    );

    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const HomeShell(),
        overrides: [
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          edgeTtsPrefetchConnectorProvider.overrideWithValue(fakeConnector()),
          eduOnboardingProvider.overrideWith(_SilentOnboardingController.new),
          ...harness.overrides,
        ],
      ),
    );
    await pumpFrames(tester, 8);

    harness.controllers['s1']!.emit(
      ChatState(
        loading: false,
        running: true,
        items: [
          AssistantChatItem(
            id: 'a1',
            rowKey: 'r1',
            text: '```dsh-board\n{"id":"silent_b1","title":"静默测试","steps":[{"id":"s1","kind":"concept","title":"步1","body":"内容","say":"不该被预取的语音"}]}',
            reasoning: '',
            streaming: true,
            seq: 1,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    // Split board still opens fast on step 1, while 0 Edge TTS requests fire.
    expect(_container(tester).read(eduBoardSplitOpenProvider), isTrue);
    expect(ssmlRequests, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

class _SilentOnboardingController extends EduOnboardingController {
  @override
  EduOnboardingState build() => const EduOnboardingState(
    loaded: true,
    hasPersistedProfile: true,
    profile: EduOnboardingProfile(completed: true, voiceLecturingEnabled: false),
  );
}
