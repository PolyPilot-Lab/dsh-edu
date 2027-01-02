import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/edu/edu_dictation_mic_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/composer_fakes.dart';
import '../chat/support/harness.dart';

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
    bridge.emit(const VoiceFinal('因为分母不能为零，所以 x 不等于 1。'));
    await pumpFrames(tester);

    expect(input.text, '先看定义域：因为分母不能为零，所以 x 不等于 1。');
    expect(synced.last, '先看定义域：因为分母不能为零，所以 x 不等于 1。');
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

  testWidgets('zero overflow in compact mode at 1.35x text scale in light and dark themes', (tester) async {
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
                  compact: true,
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
    }
  });
}
