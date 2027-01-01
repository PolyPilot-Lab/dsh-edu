import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/ui/board/edu_board_desktop_voice.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/speech_fakes.dart';

class _SystemVoice extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() => const CompanionVoiceSettings(source: CompanionVoiceSource.system);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _FakeSpeaker extends Fake implements CompanionSpeaker {
  final output = StreamController<CompanionVoiceEvent>.broadcast();
  final lines = <String>[];

  @override
  set settings(CompanionVoiceSettings value) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Stream<CompanionVoiceEvent> get events => output.stream;

  @override
  void speak(String id, String text, {bool flush = false}) => lines.add(id);

  @override
  void stop() {}

  void emit(CompanionVoiceEventType type) => output.add(CompanionVoiceEvent(type, lines.last));
}

class _FakeMicBridge implements VoiceBridge {
  final _events = StreamController<VoiceEvent>.broadcast(sync: true);

  @override
  Future<VoiceCapabilities> capabilities() async => const VoiceCapabilities(recognizer: true, recorder: false);

  @override
  Future<VoicePermission> requestPermission() async => VoicePermission.granted;

  @override
  Future<void> openSettings() async {}

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<void> startRecognizer({String? language}) async {}

  @override
  Future<void> startRecorder({required int maxSeconds}) async {}

  @override
  Future<Uint8List?> stop() async => null;

  @override
  Future<void> cancel() async {}

  Future<void> dispose() => _events.close();
}

const _twoStepBoardJson = '''
{
  "id": "hit-target-board",
  "title": "移动端触控热区与语音态切换测试",
  "reveal": "step",
  "columns": [
    {
      "id": "col",
      "title": "推导",
      "steps": [
        {
          "id": "s1",
          "kind": "derivation",
          "title": "第一步写出导数定义",
          "body": "把切线斜率写成极限形式并展开分子。",
          "say": "第一步写出导数定义并展开分子"
        },
        {
          "id": "s2",
          "kind": "check",
          "title": "第二步代入检验",
          "body": "代入切点横坐标核验结果。",
          "say": "第二步代入切点横坐标核验"
        }
      ]
    }
  ]
}
''';

Widget _wrapApp(
  Widget child, {
  double textScale = 1.0,
  List<dynamic> overrides = const [],
}) => ProviderScope(
  overrides: overrides.cast(),
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: inner!,
    ),
    home: child,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('320x640 phone + 1.3x font scale + 4 voice buttons have >=44dp hit targets, zero overflow, and voice-skip calls c.skip()', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fakeConv = FakeConversation();
    final fakeAudio = FakeAudio();
    final fakeCloud = FakeCloud('老师这一步为什么这样写？');
    final outs = <FakeOut>[];
    VoiceCallController? capturedCall;

    await tester.pumpWidget(
      _wrapApp(
        EduBoardPage(
          doc: parseEduBoard(_twoStepBoardJson)!,
          onQuote: (_) {},
          callConversationFactory: () => fakeConv,
          voiceControllerFactory: (wrapped) {
            capturedCall = VoiceCallController(
              audio: fakeAudio,
              conversation: wrapped,
              recognizer: () async => fakeCloud,
              voice: () {
                final out = FakeOut();
                outs.add(out);
                return out;
              },
              choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.quick),
              keepInBackground: () async => false,
              cutNote: (heard) => '（打断：$heard）',
              thinkingCue: () async {},
              confirmAfter: const Duration(milliseconds: 40),
              cueAfter: const Duration(milliseconds: 30),
            );
            return capturedCall!;
          },
        ),
        textScale: 1.3,
      ),
    );
    await tester.pumpAndSettle();

    // Launch full-duplex voice call.
    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);

    // Trigger speaking phase so all 4 action icons (skip, bargein, mute, hangup) render together.
    fakeAudio.emit(const SpeechStart(over: false));
    fakeAudio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    fakeConv.reply('把指数降到系数位就能立刻看出切线斜率。', done: true);
    await tester.pump();
    outs.last.emit(const SpeechOutStarted());
    await tester.pumpAndSettle();

    expect(capturedCall!.phase, CallPhase.speaking);

    final rects = <Rect>[];
    for (final keyName in const ['voice-skip', 'voice-bargein', 'voice-mute', 'voice-hangup']) {
      final finder = find.byKey(ValueKey(keyName));
      expect(finder, findsOneWidget, reason: '$keyName should be visible during speaking');
      final rect = tester.getRect(finder);
      expect(rect.height, greaterThanOrEqualTo(44.0), reason: '$keyName hit height must be >= 44dp');
      expect(rect.width, greaterThanOrEqualTo(40.0), reason: '$keyName hit width must be >= 40dp');
      expect(rect.left, greaterThanOrEqualTo(0.0), reason: '$keyName must stay within viewport');
      expect(rect.right, lessThanOrEqualTo(320.0), reason: '$keyName must stay within 320px viewport');
      rects.add(rect);
    }
    for (var i = 0; i + 1 < rects.length; i++) {
      expect(
        rects[i].right,
        lessThanOrEqualTo(rects[i + 1].left + 0.01),
        reason: 'voice action hit targets must not overlap',
      );
    }
    expect(tester.takeException(), isNull);

    // Tap near the top-left edge of voice-skip to verify the expanded hit target triggers c.skip().
    final skipRect = tester.getRect(find.byKey(const ValueKey('voice-skip')));
    await tester.tapAt(skipRect.topLeft + const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(outs.last.stopped, isTrue);
    expect(capturedCall!.phase, CallPhase.listening);
    expect(find.byKey(const ValueKey('voice-skip')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('voice-hangup')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact EduDesktopVoiceCapsule at 320x640 + 1.3x font scale keeps >=44dp hit targets with zero overflow', (
    tester,
  ) async {
    final prevDesktop = debugDesktop;
    debugDesktop = true;
    addTearDown(() => debugDesktop = prevDesktop);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final inner = FakeConversation();
    final bridge = _FakeMicBridge();
    addTearDown(bridge.dispose);
    final input = TextEditingController();
    addTearDown(input.dispose);
    final voiceInput = VoiceInputController(
      input: input,
      bridge: bridge,
      client: () => null,
      observeLifecycle: false,
    );
    addTearDown(voiceInput.dispose);
    await voiceInput.refresh();

    final outs = <FakeOut>[];
    late EduDesktopVoiceSession session;

    await tester.pumpWidget(
      _wrapApp(
        Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 240,
              child: EduBoardVoiceDock(
                boardTitle: '桌面紧凑态热区测试',
                contextBuilder: () => '[白板上下文]',
                onCues: (_) {},
                compact: true,
                playbackSpeed: 1.25,
                onPlaybackSpeedChanged: (_) {},
                conversationFactory: () => inner,
                desktopSessionFactory: (wrapped) {
                  session = EduDesktopVoiceSession(
                    conversation: wrapped,
                    voiceInput: voiceInput,
                    speechOutFactory: () {
                      final out = FakeOut();
                      outs.add(out);
                      return out;
                    },
                  );
                  return session;
                },
              ),
            ),
          ),
        ),
        textScale: 1.3,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pumpAndSettle();

    // Enter speaking phase so ptt + keyboard + interrupt + hangup (all 4 buttons) are visible.
    expect(await session.sendQuery('这一步怎么化简？'), isTrue);
    await tester.pump();
    inner.reply('先提公因式再约掉分母即可。', done: true);
    await tester.pumpAndSettle();

    final desktopRects = <Rect>[];
    for (final keyName in const [
      'desktop-voice-ptt',
      'desktop-voice-keyboard',
      'desktop-voice-interrupt',
      'desktop-voice-hangup',
    ]) {
      final finder = find.byKey(ValueKey(keyName));
      expect(finder, findsOneWidget, reason: '$keyName should render in compact speaking state');
      final rect = tester.getRect(finder);
      expect(rect.height, greaterThanOrEqualTo(44.0), reason: '$keyName hit height must be >= 44dp');
      expect(rect.width, greaterThanOrEqualTo(40.0), reason: '$keyName hit width must be >= 40dp');
      expect(rect.left, greaterThanOrEqualTo(0.0));
      expect(rect.right, lessThanOrEqualTo(320.0));
      desktopRects.add(rect);
    }
    for (var i = 0; i + 1 < desktopRects.length; i++) {
      expect(
        desktopRects[i].right,
        lessThanOrEqualTo(desktopRects[i + 1].left + 0.01),
        reason: 'compact desktop voice targets must not overlap',
      );
    }
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('desktop-voice-interrupt')));
    await tester.pumpAndSettle();
    expect(outs.single.stopped, isTrue);

    await tester.tap(find.byKey(const ValueKey('desktop-voice-hangup')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom bar edu-board-autoplay has >=44dp hit height and zero overflow on 320x640 + 1.3x font scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final speaker = _FakeSpeaker();
    addTearDown(speaker.output.close);

    await tester.pumpWidget(
      _wrapApp(
        EduBoardPage(
          doc: parseEduBoard(_twoStepBoardJson)!,
          onQuote: (_) {},
        ),
        textScale: 1.3,
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
          speechSpeakerProvider.overrideWithValue(speaker),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final autoplayFinder = find.byKey(const ValueKey('edu-board-autoplay'));
    expect(autoplayFinder, findsOneWidget);
    final size = tester.getSize(autoplayFinder);
    expect(size.height, greaterThanOrEqualTo(44.0));
    expect(size.width, greaterThanOrEqualTo(44.0));
    expect(tester.takeException(), isNull);

    // Tap near the top edge of the 44dp hit zone to verify expanded vertical touch area works.
    final rect = tester.getRect(autoplayFinder);
    await tester.tapAt(rect.topCenter + const Offset(0, 2));
    await tester.pump();
    expect(find.text('暂停'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Stop autoplay, advance to the final step ("已是末步"), and confirm narrow bottom bar still has zero overflow.
    await tester.tapAt(rect.bottomCenter - const Offset(0, 2));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(find.text('已是末步'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('voice call hides dead edu-board-autoplay and edu-board-resume-checkpoint pills and restores both on hangup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final speaker = _FakeSpeaker();
    addTearDown(speaker.output.close);
    final fakeConv = FakeConversation();
    final fakeAudio = FakeAudio();
    final fakeCloud = FakeCloud();

    await tester.pumpWidget(
      _wrapApp(
        EduBoardPage(
          doc: parseEduBoard(_twoStepBoardJson)!,
          onQuote: (_) {},
          callConversationFactory: () => fakeConv,
          voiceControllerFactory: (wrapped) => VoiceCallController(
            audio: fakeAudio,
            conversation: wrapped,
            recognizer: () async => fakeCloud,
            voice: FakeOut.new,
            choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.quick),
            keepInBackground: () async => false,
            cutNote: (_) => '',
            thinkingCue: () async {},
            confirmAfter: const Duration(milliseconds: 40),
            cueAfter: const Duration(milliseconds: 30),
          ),
        ),
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
          speechSpeakerProvider.overrideWithValue(speaker),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final autoplay = find.byKey(const ValueKey('edu-board-autoplay'));
    final resume = find.byKey(const ValueKey('edu-board-resume-checkpoint'));
    expect(autoplay, findsOneWidget);
    expect(resume, findsNothing);

    // Start board lecture so launching voice call freezes it into a checkpoint.
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
    await tester.tap(autoplay);
    await tester.pump();
    speaker.emit(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

    // Start voice call -> bottom dead pause button AND dead checkpoint resume pill must be hidden.
    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);
    expect(autoplay, findsNothing);
    expect(resume, findsNothing);

    // Hang up voice call -> autoplay pill and preserved checkpoint resume pill both return and work.
    await tester.tap(find.byKey(const ValueKey('voice-hangup')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);
    expect(autoplay, findsOneWidget);
    expect(resume, findsOneWidget);

    await tester.tap(resume);
    await tester.pump();
    expect(resume, findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
