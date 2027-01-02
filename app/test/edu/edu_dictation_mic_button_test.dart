import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/edu/edu_dictation_mic_button.dart';
import 'package:dsh_app/ui/settings/voice_settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/composer_fakes.dart';
import '../chat/support/harness.dart';

class _SlowCancelBridge extends FakeVoiceBridge {
  final cleanup = Completer<void>();

  @override
  Future<void> cancel() async {
    await super.cancel();
    await cleanup.future;
  }
}

class _MissingPluginBridge extends FakeVoiceBridge {
  _MissingPluginBridge() : super(caps: VoiceCapabilities.none);

  @override
  Future<VoicePermission> requestPermission() async {
    calls.add('permission');
    throw MissingPluginException('No implementation found for method requestPermission on channel dsh/voice');
  }
}

class _HostDisableForm extends StatefulWidget {
  const _HostDisableForm({super.key, required this.bridge, required this.makeVoice});

  final FakeVoiceBridge bridge;
  final VoiceInputController Function(TextEditingController input, FakeVoiceBridge bridge) makeVoice;

  @override
  State<_HostDisableForm> createState() => _HostDisableFormState();
}

class _HostDisableFormState extends State<_HostDisableForm> {
  final controller = TextEditingController(text: '已有文本')
    ..selection = const TextSelection.collapsed(offset: 4);
  bool enabled = true;
  String draft = '已有文本';

  void disable() => setState(() => enabled = false);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TextField(controller: controller, enabled: enabled),
          EduDictationMicButton(
            controller: controller,
            enabled: enabled,
            onTextChanged: (value) => setState(() => draft = value),
            controllerFactory: (c, _) => widget.makeVoice(c, widget.bridge),
          ),
        ],
      ),
    );
  }
}

class _TrackingReadAloud extends ReadAloudController {
  int stopCalls = 0;

  @override
  ReadAloudState build() => const ReadAloudState(id: 'board-step-1', phase: ReadAloudPhase.playing);

  @override
  void stop() {
    stopCalls++;
    state = const ReadAloudState();
  }
}

void main() {
  setUp(EduDictationArbiter.resetForTest);
  tearDown(EduDictationArbiter.resetForTest);

  VoiceInputController makeVoice(TextEditingController input, FakeVoiceBridge bridge) => VoiceInputController(
    input: input,
    bridge: bridge,
    client: () => null,
    observeLifecycle: false,
  );

  testWidgets('chat and education take turns on the same bridge without cross-writing', (tester) async {
    final bridge = FakeVoiceBridge();
    final chatInput = TextEditingController(text: 'chat');
    final input = TextEditingController(text: 'answer');
    final chat = makeVoice(chatInput, bridge);
    addTearDown(chatInput.dispose);
    addTearDown(input.dispose);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(body: EduDictationMicButton(controller: input, controllerFactory: (c, _) => makeVoice(c, bridge))),
      ),
    );
    await pumpFrames(tester);
    await chat.start();
    bridge.emit(const VoicePartial('temporary'));
    await tester.pump();
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('education'));
    await tester.pump();
    expect(chatInput.text, 'chat');
    expect(chat.active, isFalse);
    expect(input.text, 'answer education');
    expect(EduDictationArbiter.isBusy(chatInput), isFalse);
    expect(EduDictationArbiter.isBusy(input), isTrue);

    await chat.start();
    bridge.emit(const VoiceFinal('message'));
    await pumpFrames(tester);
    expect(chatInput.text, 'chat message');
    expect(input.text, 'answer');
    expect(EduDictationArbiter.isBusy(input), isFalse);
    expect(EduDictationArbiter.activeOwner, isNull);
    expect(bridge.calls.where((call) => call == 'cancel'), hasLength(2));
  });

  testWidgets('cancel while a restart waits for cleanup never reopens the mic', (tester) async {
    final bridge = _SlowCancelBridge();
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      testApp(
        Scaffold(body: EduDictationMicButton(controller: input, controllerFactory: (c, _) => makeVoice(c, bridge))),
      ),
    );
    await pumpFrames(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      expect(EduDictationArbiter.isBusy(input), isTrue);
      await pumpFrames(tester);
      expect(EduDictationArbiter.isBusy(input), isTrue);
      await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
      expect(EduDictationArbiter.isBusy(input), isFalse);
      await pumpFrames(tester);
    }
    bridge.cleanup.complete();
    await pumpFrames(tester);
    expect(bridge.calls, ['permission', 'recognizer', 'cancel']);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(EduDictationArbiter.activeOwner, isNull);
  });

  testWidgets('a new scope owns its draft even when identical to the old partial', (tester) async {
    final bridge = FakeVoiceBridge();
    final input = TextEditingController(text: 'base');
    addTearDown(input.dispose);
    final synced = <String>[];
    Widget page(String question) => testApp(
      Scaffold(
        body: EduDictationMicButton(
          controller: input,
          scopeKey: question,
          onTextChanged: (text) => synced.add('$question:$text'),
          controllerFactory: (c, _) => makeVoice(c, bridge),
        ),
      ),
    );
    await tester.pumpWidget(page('a'));
    await pumpFrames(tester);
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('words'));
    await tester.pump();
    input.text = 'base words';
    await tester.pumpWidget(page('b'));
    bridge.emit(const VoiceFinal('late'));
    await pumpFrames(tester);
    expect(input.text, 'base words');
    expect(synced, ['a:base words']);
    expect(bridge.calls.last, 'cancel');
    expect(EduDictationArbiter.isBusy(input), isFalse);
  });

  testWidgets('host edits are not reported as dictation and cannot reacquire the old partial', (tester) async {
    final bridge = FakeVoiceBridge();
    final input = TextEditingController();
    addTearDown(input.dispose);
    final synced = <String>[];
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: input,
            onTextChanged: synced.add,
            controllerFactory: (c, _) => makeVoice(c, bridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('words'));
    await tester.pump();
    input.text = 'edited';
    input.text = 'words';
    bridge.emit(const VoiceFinal('late'));
    await tester.pump();
    expect(input.text, 'words');
    expect(synced, ['words']);
    expect(EduDictationArbiter.isBusy(input), isFalse);
  });

  testWidgets('tap-to-start appends spoken text at cursor without overwriting existing text and fires onTextChanged', (
    tester,
  ) async {
    final bridge = FakeVoiceBridge();
    final input = TextEditingController(text: '先看定义域：')
      ..selection = const TextSelection.collapsed(offset: 6);
    addTearDown(input.dispose);
    final synced = <String>[];

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(
            child: EduDictationMicButton(
              controller: input,
              scopeKey: 'q1',
              onTextChanged: synced.add,
              controllerFactory: (c, _) => makeVoice(c, bridge),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.activeBarKey), findsOneWidget);
    expect(find.byKey(EduDictationMicButton.stopButtonKey), findsOneWidget);
    expect(find.byKey(EduDictationMicButton.cancelButtonKey), findsOneWidget);

    bridge.emit(const VoicePartial('因为分母不能为零'));
    await pumpFrames(tester);
    expect(input.text, '先看定义域：因为分母不能为零');
    expect(synced, contains('先看定义域：因为分母不能为零'));

    // Tap stop to commit final transcript.
    await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
    await pumpFrames(tester);
    expect(EduDictationArbiter.isBusy(input), isTrue);
    bridge.emit(const VoiceFinal('因为分母不能为零，所以 x 不等于 1。'));
    await pumpFrames(tester);

    expect(input.text, '先看定义域：因为分母不能为零，所以 x 不等于 1。');
    expect(synced.last, '先看定义域：因为分母不能为零，所以 x 不等于 1。');
    expect(EduDictationArbiter.isBusy(input), isFalse);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(EduDictationArbiter.activeOwner, isNull);
  });

  testWidgets('cancel discards provisional speech and restores original draft cleanly', (tester) async {
    final bridge = FakeVoiceBridge();
    final input = TextEditingController(text: '原有笔记')
      ..selection = const TextSelection.collapsed(offset: 4);
    addTearDown(input.dispose);
    final synced = <String>[];

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Center(
            child: EduDictationMicButton(
              controller: input,
              scopeKey: 'q1',
              onTextChanged: synced.add,
              controllerFactory: (c, _) => makeVoice(c, bridge),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('说错了删掉'));
    await pumpFrames(tester);
    expect(input.text, '原有笔记说错了删掉');

    await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
    await pumpFrames(tester);

    expect(input.text, '原有笔记');
    expect(synced.last, '原有笔记');
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
  });

  testWidgets('switching scopeKey cancels active dictation and blocks late transcripts from leaking into next question', (
    tester,
  ) async {
    final bridge = FakeVoiceBridge();
    final input = TextEditingController(text: '第1题草稿')
      ..selection = const TextSelection.collapsed(offset: 5);
    addTearDown(input.dispose);
    var scope = 'q1';
    late StateSetter rebuild;

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Center(
                child: EduDictationMicButton(
                  controller: input,
                  scopeKey: scope,
                  controllerFactory: (c, _) => makeVoice(c, bridge),
                ),
              );
            },
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('第1题口述中'));
    await pumpFrames(tester);

    // Switch to question 2 and reset input as the host sheet would.
    input.text = '';
    rebuild(() => scope = 'q2');
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(bridge.calls, contains('cancel'));

    // Late VoiceFinal from question 1 MUST NOT leak into question 2.
    bridge.emit(const VoiceFinal('迟到的第1题答案'));
    await pumpFrames(tester);
    expect(input.text, isEmpty);
  });

  testWidgets('arbitrates single microphone across two EduDictationMicButtons and stops readAloud on start', (
    tester,
  ) async {
    final bridgeA = FakeVoiceBridge();
    final bridgeB = FakeVoiceBridge();
    final inputA = TextEditingController();
    final inputB = TextEditingController();
    addTearDown(inputA.dispose);
    addTearDown(inputB.dispose);
    final readAloud = _TrackingReadAloud();

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Row(
            children: [
              EduDictationMicButton(
                key: const ValueKey('mic-a'),
                controller: inputA,
                scopeKey: 'a',
                controllerFactory: (c, _) => makeVoice(c, bridgeA),
              ),
              EduDictationMicButton(
                key: const ValueKey('mic-b'),
                controller: inputB,
                scopeKey: 'b',
                controllerFactory: (c, _) => makeVoice(c, bridgeB),
              ),
            ],
          ),
        ),
        overrides: [readAloudProvider.overrideWith(() => readAloud)],
      ),
    );
    await pumpFrames(tester);

    // Start mic A -> stops active TTS narration.
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.micButtonKey)));
    await pumpFrames(tester);
    expect(readAloud.stopCalls, 1);
    expect(find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.activeBarKey)), findsOneWidget);

    // Start mic B -> automatically cancels mic A before starting B.
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('mic-b')), matching: find.byKey(EduDictationMicButton.micButtonKey)));
    await pumpFrames(tester);
    expect(bridgeA.calls, contains('cancel'));
    expect(find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.micButtonKey)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('mic-b')), matching: find.byKey(EduDictationMicButton.activeBarKey)), findsOneWidget);
  });

  testWidgets('hides cleanly when voice input is unavailable or when mounted without ProviderScope', (tester) async {
    final unavailableBridge = FakeVoiceBridge(caps: VoiceCapabilities.none);
    final input = TextEditingController();
    addTearDown(input.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: input,
            controllerFactory: (c, _) => makeVoice(c, unavailableBridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);

    // Mounted inside plain MaterialApp without ProviderScope and no factory -> silent SizedBox.shrink, zero throw.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: EduDictationMicButton(controller: input)),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);
  });

  testWidgets('zero overflow in compact and regular modes at 1.35x text scale in light and dark themes', (
    tester,
  ) async {
    for (final compact in [true, false]) {
      for (final brightness in Brightness.values) {
        final bridge = FakeVoiceBridge();
        final input = TextEditingController();
        addTearDown(input.dispose);

        await tester.pumpWidget(
          testApp(
            MediaQuery(
              data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.35)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.centerRight,
                  child: EduDictationMicButton(
                    controller: input,
                    compact: compact,
                    controllerFactory: (c, _) => makeVoice(c, bridge),
                  ),
                ),
              ),
            ),
            brightness: brightness,
          ),
        );
        await pumpFrames(tester);

        await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
        await pumpFrames(tester);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
        await pumpFrames(tester);
        expect(tester.takeException(), isNull);
        if (!compact) {
          expect(find.text(appL10n.chatTranscribingEllipsis), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  testWidgets('disabling during buildScope cancels safely without mutating controller during build', (tester) async {
    final bridge = FakeVoiceBridge();
    final formKey = GlobalKey<_HostDisableFormState>();
    await tester.pumpWidget(
      testApp(_HostDisableForm(key: formKey, bridge: bridge, makeVoice: makeVoice)),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceLevel(0.7));
    bridge.emit(const VoicePartial('口述内容'));
    await pumpFrames(tester);
    expect(formKey.currentState!.controller.text, '已有文本口述内容');
    expect(formKey.currentState!.draft, '已有文本口述内容');

    // Trigger enabled: true -> false during build while TextField and onTextChanged setState share the controller.
    formKey.currentState!.disable();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await pumpFrames(tester);
    expect(tester.takeException(), isNull);

    expect(formKey.currentState!.controller.text, '已有文本');
    expect(formKey.currentState!.draft, '已有文本');
    expect(EduDictationArbiter.isBusy(formKey.currentState!.controller), isFalse);
    expect(EduDictationArbiter.activeOwner, isNull);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);

    bridge.emit(const VoiceFinal('迟到文本'));
    await pumpFrames(tester);
    expect(formKey.currentState!.controller.text, '已有文本');
    expect(formKey.currentState!.draft, '已有文本');
  });

  testWidgets('3-way slow-cancel handoff Edu A -> Edu B -> Chat lets Chat win without hijacking', (tester) async {
    final bridge = _SlowCancelBridge();
    final inputA = TextEditingController();
    final inputB = TextEditingController();
    final chatInput = TextEditingController();
    final chat = makeVoice(chatInput, bridge);
    var bBeforeStart = 0;
    addTearDown(() {
      chat.dispose();
      inputA.dispose();
      inputB.dispose();
      chatInput.dispose();
      if (!bridge.cleanup.isCompleted) bridge.cleanup.complete();
    });

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Row(
            children: [
              EduDictationMicButton(
                key: const ValueKey('mic-a'),
                controller: inputA,
                scopeKey: 'a',
                controllerFactory: (c, _) => makeVoice(c, bridge),
              ),
              EduDictationMicButton(
                key: const ValueKey('mic-b'),
                controller: inputB,
                scopeKey: 'b',
                onBeforeStart: () => bBeforeStart++,
                controllerFactory: (c, _) => makeVoice(c, bridge),
              ),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    // 1. Start Edu A on shared slow-cancel bridge.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await pumpFrames(tester);

    // 2. Tap Edu B -> kicks off Edu A's slow cancel while waiting on bridge.cleanup.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-b')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await tester.pump();

    // 3. Before cleanup completes, Chat claims the shared bridge.
    final chatStart = chat.start();
    await tester.pump();
    expect(bridge.calls, ['permission', 'recognizer', 'cancel']);

    // 4. Cleanup completes: Chat MUST win, superseded Edu B MUST NOT hijack or cancel Chat.
    bridge.cleanup.complete();
    await chatStart;
    await pumpFrames(tester);

    expect(bBeforeStart, 0);
    expect(chat.phase, VoicePhase.listening);
    expect(EduDictationArbiter.activeOwner, isNull);
    expect(EduDictationArbiter.isBusy(inputA), isFalse);
    expect(EduDictationArbiter.isBusy(inputB), isFalse);
    expect(bridge.calls, ['permission', 'recognizer', 'cancel', 'permission', 'recognizer']);

    bridge.emit(const VoiceFinal('chat wins'));
    await pumpFrames(tester);
    expect(chatInput.text, 'chat wins');
    expect(inputA.text, isEmpty);
    expect(inputB.text, isEmpty);
  });

  testWidgets('3-way slow-cancel handoff Edu A -> Edu B -> Edu C waits for A cleanup before C starts', (tester) async {
    final bridgeA = _SlowCancelBridge();
    final bridgeB = _SlowCancelBridge();
    final bridgeC = _SlowCancelBridge();
    final inputA = TextEditingController();
    final inputB = TextEditingController();
    final inputC = TextEditingController();
    var bBeforeStart = 0;
    var cBeforeStart = 0;
    addTearDown(() {
      inputA.dispose();
      inputB.dispose();
      inputC.dispose();
      if (!bridgeA.cleanup.isCompleted) bridgeA.cleanup.complete();
      if (!bridgeB.cleanup.isCompleted) bridgeB.cleanup.complete();
      if (!bridgeC.cleanup.isCompleted) bridgeC.cleanup.complete();
    });

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Row(
            children: [
              EduDictationMicButton(
                key: const ValueKey('mic-a'),
                controller: inputA,
                scopeKey: 'a',
                controllerFactory: (c, _) => makeVoice(c, bridgeA),
              ),
              EduDictationMicButton(
                key: const ValueKey('mic-b'),
                controller: inputB,
                scopeKey: 'b',
                onBeforeStart: () => bBeforeStart++,
                controllerFactory: (c, _) => makeVoice(c, bridgeB),
              ),
              EduDictationMicButton(
                key: const ValueKey('mic-c'),
                controller: inputC,
                scopeKey: 'c',
                onBeforeStart: () => cBeforeStart++,
                controllerFactory: (c, _) => makeVoice(c, bridgeC),
              ),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await pumpFrames(tester);

    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-b')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-c')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await tester.pump();

    // Neither B nor C may start before A's cancel finishes.
    expect(bBeforeStart, 0);
    expect(cBeforeStart, 0);
    expect(bridgeB.calls, isEmpty);
    expect(bridgeC.calls, isEmpty);

    bridgeA.cleanup.complete();
    await pumpFrames(tester);

    expect(bBeforeStart, 0);
    expect(cBeforeStart, 1);
    expect(bridgeB.calls, isEmpty);
    expect(bridgeC.calls, ['permission', 'recognizer']);
    expect(EduDictationArbiter.isBusy(inputC), isTrue);

    bridgeC.emit(const VoiceFinal('c wins'));
    await pumpFrames(tester);
    expect(inputC.text, 'c wins');
    expect(inputA.text, isEmpty);
    expect(inputB.text, isEmpty);
  });

  testWidgets('manual cancel on slow bridge blocks a distinct button until cleanup completes', (tester) async {
    final bridgeA = _SlowCancelBridge();
    final bridgeB = _SlowCancelBridge();
    final inputA = TextEditingController();
    final inputB = TextEditingController();
    var bBeforeStart = 0;
    addTearDown(() {
      inputA.dispose();
      inputB.dispose();
      if (!bridgeA.cleanup.isCompleted) bridgeA.cleanup.complete();
      if (!bridgeB.cleanup.isCompleted) bridgeB.cleanup.complete();
    });

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Row(
            children: [
              EduDictationMicButton(
                key: const ValueKey('mic-a'),
                controller: inputA,
                scopeKey: 'a',
                controllerFactory: (c, _) => makeVoice(c, bridgeA),
              ),
              EduDictationMicButton(
                key: const ValueKey('mic-b'),
                controller: inputB,
                scopeKey: 'b',
                onBeforeStart: () => bBeforeStart++,
                controllerFactory: (c, _) => makeVoice(c, bridgeB),
              ),
            ],
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    // Start Edu A and cancel it directly via its cancel button while bridgeA teardown is pending.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-a')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await pumpFrames(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mic-a')),
        matching: find.byKey(EduDictationMicButton.cancelButtonKey),
      ),
    );
    await tester.pump();
    expect(EduDictationArbiter.activeOwner, isNull);

    // Tap Edu B on a distinct bridge before bridgeA.cleanup completes.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('mic-b')), matching: find.byKey(EduDictationMicButton.micButtonKey)),
    );
    await tester.pump();

    expect(bBeforeStart, 0);
    expect(bridgeB.calls, isEmpty);

    bridgeA.cleanup.complete();
    await pumpFrames(tester);

    expect(bBeforeStart, 1);
    expect(bridgeB.calls, ['permission', 'recognizer']);
    expect(EduDictationArbiter.isBusy(inputB), isTrue);

    bridgeB.emit(const VoiceFinal('b after a cancel'));
    await pumpFrames(tester);
    expect(inputB.text, 'b after a cancel');
    expect(inputA.text, isEmpty);
  });

  testWidgets('default message handler preserves openSettings SnackBar action', (tester) async {
    final blockedBridge = FakeVoiceBridge(permission: VoicePermission.blocked);
    final blockedInput = TextEditingController();
    addTearDown(blockedInput.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: blockedInput,
            controllerFactory: (c, _) => makeVoice(c, blockedBridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);

    expect(find.text(appL10n.chatGoToSettings), findsOneWidget);
    await tester.tap(find.text(appL10n.chatGoToSettings));
    await pumpFrames(tester);
    expect(blockedBridge.calls, contains('settings'));
  });

  testWidgets('default message handler preserves change SnackBar action and navigates to VoiceSettingsPage', (
    tester,
  ) async {
    final noRecognizerBridge = FakeVoiceBridge(caps: VoiceCapabilities.none);
    final changeInput = TextEditingController();
    addTearDown(changeInput.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: changeInput,
            hideWhenUnavailable: false,
            controllerFactory: (c, _) => VoiceInputController(
              input: c,
              bridge: noRecognizerBridge,
              client: () => null,
              mode: () async => VoiceMode.system,
              observeLifecycle: false,
            ),
          ),
        ),
        overrides: ChatHarness(connected: false).overrides,
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);

    expect(find.text(appL10n.nearbyChange), findsOneWidget);
    await tester.tap(find.text(appL10n.nearbyChange));
    await pumpFrames(tester);
    expect(find.byType(VoiceSettingsPage), findsOneWidget);
  });

  testWidgets('MissingPluginException on desktop channel recovers cleanly without wedging arbiter', (tester) async {
    final missingBridge = _MissingPluginBridge();
    final input = TextEditingController();
    addTearDown(input.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: input,
            hideWhenUnavailable: false,
            controllerFactory: (c, _) => makeVoice(c, missingBridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(find.byKey(EduDictationMicButton.activeBarKey), findsNothing);
    expect(EduDictationArbiter.isBusy(input), isFalse);
    expect(EduDictationArbiter.activeOwner, isNull);
    expect(find.text(appL10n.chatVoiceMicrophoneFailed), findsOneWidget);
  });

  testWidgets('default Riverpod path wires chatVoiceInput through voiceBridgeProvider without controllerFactory', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final bridge = FakeVoiceBridge();
    final input = TextEditingController(text: 'Notes:');
    addTearDown(input.dispose);
    final synced = <String>[];

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduDictationMicButton(
            controller: input,
            scopeKey: 'riverpod-default',
            onTextChanged: synced.add,
          ),
        ),
        overrides: [
          ...ChatHarness(connected: false).overrides,
          voiceBridgeProvider.overrideWithValue(bridge),
        ],
      ),
    );
    await pumpFrames(tester);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('hello'));
    await pumpFrames(tester);
    expect(input.text, 'Notes: hello');
    await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceFinal('hello world'));
    await pumpFrames(tester);
    expect(input.text, 'Notes: hello world');
    expect(synced.last, 'Notes: hello world');
    expect(EduDictationArbiter.isBusy(input), isFalse);
  });

  testWidgets('uses localized English labels and starting semantics without hardcoded Chinese', (tester) async {
    final previous = AppLocale.current;
    AppLocale.use(AppLocale.en);
    addTearDown(() => AppLocale.use(previous));

    final bridge = _SlowCancelBridge();
    final input = TextEditingController();
    addTearDown(() {
      input.dispose();
      if (!bridge.cleanup.isCompleted) bridge.cleanup.complete();
    });

    final semanticsHandle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: EduDictationMicButton(
              controller: input,
              controllerFactory: (c, _) => makeVoice(c, bridge),
            ),
          ),
        ),
      );
      await pumpFrames(tester);

      expect(find.bySemanticsLabel('Voice input'), findsOneWidget);

      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      expect(find.bySemanticsLabel('Stop voice input'), findsOneWidget);
      expect(find.bySemanticsLabel('Cancel voice input'), findsOneWidget);

      // Transcribing label is localized in English.
      await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
      await pumpFrames(tester);
      expect(find.text('Transcribing…'), findsOneWidget);
      expect(find.text('识别中…'), findsNothing);

      // Starting while waiting on slow cleanup announces Starting (not Transcribing).
      await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
      await pumpFrames(tester);
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await tester.pump();
      expect(find.bySemanticsLabel('Starting'), findsOneWidget);
      expect(find.bySemanticsLabel('Transcribing'), findsNothing);

      bridge.cleanup.complete();
      await pumpFrames(tester);
    } finally {
      semanticsHandle.dispose();
    }
  });
}
