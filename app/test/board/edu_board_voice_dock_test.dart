import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/call/edu_board_call.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/ui/board/edu_board_desktop_voice.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/speech_fakes.dart';

class _FakeDesktopVoiceBridge implements VoiceBridge {
  _FakeDesktopVoiceBridge({
    this.caps = const VoiceCapabilities(recognizer: true, recorder: false),
    this.permission = VoicePermission.granted,
  });

  final VoiceCapabilities caps;
  final VoicePermission permission;
  final _events = StreamController<VoiceEvent>.broadcast(sync: true);
  int starts = 0;
  int stops = 0;
  int cancels = 0;

  void emit(VoiceEvent event) => _events.add(event);

  @override
  Future<VoiceCapabilities> capabilities() async => caps;

  @override
  Future<VoicePermission> requestPermission() async => permission;

  @override
  Future<void> openSettings() async {}

  @override
  Stream<VoiceEvent> get events => _events.stream;

  @override
  Future<void> startRecognizer({String? language}) async {
    starts++;
  }

  @override
  Future<void> startRecorder({required int maxSeconds}) async {
    starts++;
  }

  @override
  Future<Uint8List?> stop() async {
    stops++;
    return null;
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  Future<void> dispose() => _events.close();
}

/// Minimal [SpeechOut] test double allowing raw stream close (`onDone`) and
/// stream errors (`onError`) without emitting [SpeechOutDone]/[SpeechOutFailed].
class _RawStreamSpeechOut implements SpeechOut {
  final _controller = StreamController<SpeechOutEvent>.broadcast();
  bool stopped = false;

  void closeSilently() {
    if (!_controller.isClosed) unawaited(_controller.close());
  }

  void emitError(Object err) {
    if (!_controller.isClosed) _controller.addError(err);
  }

  @override
  void add(String text) {}

  @override
  void finish() {}

  @override
  void stop() {
    stopped = true;
    closeSilently();
  }

  @override
  Stream<SpeechOutEvent> get events => _controller.stream;

  @override
  bool get ended => _controller.isClosed;

  @override
  String get heard => '';

  @override
  void duck(bool on) {}

  @override
  bool get canDuck => false;
}

Widget _wrap(Widget child, {ThemeMode themeMode = ThemeMode.light}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: themeMode,
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = true;
  });

  tearDown(() {
    debugDesktop = null;
  });

  group('EduDesktopVoiceSession unit tests', () {
    test('prepends whiteboard context, streams EduBoardCue live, strips JSON before TTS, and supports barge-in', () async {
      final inner = FakeConversation();
      final cues = <EduBoardCue>[];
      final outs = <FakeOut>[];
      var stopCalls = 0;

      final wrapped = EduBoardCallConversation(
        inner: inner,
        contextBuilder: () => '[白板实时上下文] 课题「导数」｜当前聚焦第2步(id:s2)',
        onCues: cues.addAll,
      );

      final session = EduDesktopVoiceSession(
        conversation: wrapped,
        speechOutFactory: () {
          final out = FakeOut();
          outs.add(out);
          return out;
        },
        onStopSpeak: () => stopCalls++,
      );
      addTearDown(session.dispose);

      expect(session.phase, EduDesktopVoicePhase.idle);
      expect(session.active, isTrue);

      // Send a query -> whiteboard context is prepended and phase becomes thinking.
      final sent = await session.sendQuery('为什么 x 平方的导数是 2x？');
      expect(sent, isTrue);
      expect(session.phase, EduDesktopVoicePhase.thinking);
      expect(session.canInterrupt, isTrue);
      expect(inner.sent.single, contains('[白板实时上下文] 课题「导数」｜当前聚焦第2步(id:s2)'));
      expect(inner.sent.single, contains('为什么 x 平方的导数是 2x？'));

      // Streaming partial chunk with a closed cue fence fires onCues in real time.
      inner.reply(
        '先把指数 2 降到前面。\n```dsh-board-cue\n[{"kind":"circle","stepId":"s2","target":"formula","note":"指数降到前面"}]\n```',
      );
      await Future<void>.delayed(Duration.zero);
      expect(cues, hasLength(1));
      expect(cues.single.kind, EduCueKind.circle);
      expect(cues.single.note, '指数降到前面');
      expect(session.phase, EduDesktopVoicePhase.thinking);

      // Final reply triggers TTS with cleaned spoken text (zero JSON / LaTeX noise).
      inner.reply(
        '先把指数 2 降到前面，所以 \$(x^2)\'=2x\$。\n```dsh-board-cue\n[{"kind":"circle","stepId":"s2","target":"formula","note":"指数降到前面"}]\n```',
        done: true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(session.phase, EduDesktopVoicePhase.speaking);
      expect(outs, hasLength(1));
      expect(outs.single.added.join(), contains('先把指数 2 降到前面'));
      expect(outs.single.added.join(), isNot(contains('dsh-board-cue')));
      expect(outs.single.added.join(), isNot(contains(r'$')));

      // Instant barge-in during speaking stops TTS, interrupts conversation, returns to ready/idle.
      await session.interrupt();
      expect(outs.single.stopped, isTrue);
      expect(stopCalls, greaterThanOrEqualTo(1));
      expect(inner.interrupts, 1);
      expect(session.phase, EduDesktopVoicePhase.idle);

      // Instant barge-in during in-flight thinking aborts reply and ignores stale late chunks.
      expect(await session.sendQuery('那 x 三次方呢？'), isTrue);
      expect(session.phase, EduDesktopVoicePhase.thinking);
      await session.interrupt(resumeListening: true);
      expect(inner.interrupts, 2);
      expect(session.phase, EduDesktopVoicePhase.listening);
      expect(session.composerOpen, isTrue); // graceful fallback when no recognizer is configured

      // Late reply from aborted turn must be ignored.
      inner.reply('这是被取消的旧回答', done: true);
      await Future<void>.delayed(Duration.zero);
      expect(outs, hasLength(1));
      expect(session.phase, EduDesktopVoicePhase.listening);

      await session.end();
      expect(session.phase, EduDesktopVoicePhase.ended);
      expect(session.active, isFalse);
    });

    test('Push-to-Talk via injectable VoiceInputController auto-sends recognized query', () async {
      final inner = FakeConversation();
      final bridge = _FakeDesktopVoiceBridge();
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

      final wrapped = EduBoardCallConversation(
        inner: inner,
        contextBuilder: () => '[白板实时上下文] 第1步(s1)',
        onCues: (_) {},
      );
      final session = EduDesktopVoiceSession(
        conversation: wrapped,
        voiceInput: voiceInput,
      );
      addTearDown(session.dispose);

      expect(session.hasMicrophone, isTrue);

      await session.startPushToTalk(hold: true);
      expect(session.phase, EduDesktopVoicePhase.listening);
      expect(session.composerOpen, isFalse);
      expect(bridge.starts, 1);

      bridge.emit(const VoiceLevel(0.75));
      bridge.emit(const VoicePartial('这一步斜率怎么算'));
      expect(session.micLevel, closeTo(0.75, 1e-6));
      expect(session.heard, '这一步斜率怎么算');

      await session.stopPushToTalk();
      bridge.emit(const VoiceFinal('这一步斜率怎么算？'));
      await Future<void>.delayed(Duration.zero);

      expect(session.phase, EduDesktopVoicePhase.thinking);
      expect(inner.sent.single, contains('[白板实时上下文] 第1步(s1)'));
      expect(inner.sent.single, contains('这一步斜率怎么算？'));
    });

    test('falls back gracefully to inline quick-ask composer when mic permission is denied', () async {
      final inner = FakeConversation();
      final bridge = _FakeDesktopVoiceBridge(
        caps: const VoiceCapabilities(recognizer: true, recorder: false),
        permission: VoicePermission.denied,
      );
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

      final wrapped = EduBoardCallConversation(
        inner: inner,
        contextBuilder: () => '[白板实时上下文] 第1步(s1)',
        onCues: (_) {},
      );
      final session = EduDesktopVoiceSession(
        conversation: wrapped,
        voiceInput: voiceInput,
      );
      addTearDown(session.dispose);

      await session.startPushToTalk();
      expect(session.phase, EduDesktopVoicePhase.listening);
      expect(session.composerOpen, isTrue);
      expect(session.notice, isNotNull);
    });

    test('nextEduPlaybackSpeed and formatEduPlaybackSpeed cycle 0.8× -> 1.0× -> 1.25× -> 1.5× -> 0.8×', () {
      var speed = 0.8;
      expect(formatEduPlaybackSpeed(speed), '0.8×');
      speed = nextEduPlaybackSpeed(speed);
      expect(speed, 1.0);
      expect(formatEduPlaybackSpeed(speed), '1.0×');
      speed = nextEduPlaybackSpeed(speed);
      expect(speed, 1.25);
      expect(formatEduPlaybackSpeed(speed), '1.25×');
      speed = nextEduPlaybackSpeed(speed);
      expect(speed, 1.5);
      expect(formatEduPlaybackSpeed(speed), '1.5×');
      speed = nextEduPlaybackSpeed(speed);
      expect(speed, 0.8);
      expect(formatEduPlaybackSpeed(speed), '0.8×');
    });

    test('QA-C P1-8: out.events onDone and onError exit speaking phase cleanly instead of hanging', () async {
      final inner = FakeConversation();
      final outs = <_RawStreamSpeechOut>[];
      final wrapped = EduBoardCallConversation(
        inner: inner,
        contextBuilder: () => '[白板实时上下文] 第1步',
        onCues: (_) {},
      );
      final session = EduDesktopVoiceSession(
        conversation: wrapped,
        speechOutFactory: () {
          final out = _RawStreamSpeechOut();
          outs.add(out);
          return out;
        },
      );
      addTearDown(session.dispose);

      // 1. Stream closes silently (onDone without SpeechOutDone) -> exits speaking to idle!
      expect(await session.sendQuery('第一问'), isTrue);
      inner.reply('第一答', done: true);
      await Future<void>.delayed(Duration.zero);
      expect(session.phase, EduDesktopVoicePhase.speaking);

      outs.last.closeSilently();
      await Future<void>.delayed(Duration.zero);
      expect(session.phase, EduDesktopVoicePhase.idle);

      // 2. Stream emits an error (onError without SpeechOutFailed) -> exits speaking to idle!
      expect(await session.sendQuery('第二问'), isTrue);
      inner.reply('第二答', done: true);
      await Future<void>.delayed(Duration.zero);
      expect(session.phase, EduDesktopVoicePhase.speaking);

      outs.last.emitError(StateError('tts stream broke'));
      await Future<void>.delayed(Duration.zero);
      expect(session.phase, EduDesktopVoicePhase.idle);
    });
  });

  group('EduBoardVoiceDock desktop & EduPlaybackSpeedPill widget tests', () {
    testWidgets('desktop mode launches EduDesktopVoiceSession without dead-end notice, syncs cues, and supports barge-in', (
      tester,
    ) async {
      final inner = FakeConversation();
      final cues = <EduBoardCue>[];
      final outs = <FakeOut>[];
      final activeEvents = <bool>[];
      EduDesktopVoiceSession? capturedSession;

      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '导数与切线',
            contextBuilder: () => '[白板实时上下文] 当前聚焦第2步(s2)',
            onCues: cues.addAll,
            onActiveChanged: activeEvents.add,
            conversationFactory: () => inner,
            desktopSessionFactory: (wrapped) {
              capturedSession = EduDesktopVoiceSession(
                conversation: wrapped,
                speechOutFactory: () {
                  final out = FakeOut();
                  outs.add(out);
                  return out;
                },
              );
              return capturedSession!;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap launch button on desktop (controllerFactory == null).
      expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();

      // Dead-end desktop unsupported notice must NOT appear; live desktop capsule mounts instead!
      expect(find.byKey(const ValueKey('edu-board-voice-notice')), findsNothing);
      expect(find.textContaining('原生支持 iPad'), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);
      expect(find.byType(EduDesktopVoiceCapsule), findsOneWidget);
      expect(activeEvents, [true]);
      expect(capturedSession, isNotNull);

      // Tap Push-to-Talk / Ask button -> opens graceful inline quick-ask composer.
      await tester.tap(find.byKey(const ValueKey('desktop-voice-ptt')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-voice-input')), findsOneWidget);

      // Submit a spoken question -> whiteboard context prepended & sent.
      await tester.enterText(find.byKey(const ValueKey('desktop-voice-input')), '这里为什么要把 2 提前？');
      await tester.tap(find.byKey(const ValueKey('desktop-voice-send')));
      await tester.pump();

      expect(inner.sent.single, contains('[白板实时上下文] 当前聚焦第2步(s2)'));
      expect(inner.sent.single, contains('这里为什么要把 2 提前？'));
      expect(capturedSession!.phase, EduDesktopVoicePhase.thinking);

      // Receive live teacher reply with dsh-board-cue -> cues fire and TTS starts speaking.
      inner.reply(
        '因为幂函数求导法则要把指数降到系数位。\n```dsh-board-cue\n[{"kind":"arrow","stepId":"s2","target":"formula","note":"指数提前"}]\n```',
        done: true,
      );
      await tester.pump();
      expect(cues, hasLength(1));
      expect(cues.single.kind, EduCueKind.arrow);
      expect(cues.single.note, '指数提前');
      expect(capturedSession!.phase, EduDesktopVoicePhase.speaking);
      expect(outs, hasLength(1));
      expect(outs.single.added.join(), isNot(contains('dsh-board-cue')));
      expect(find.byKey(const ValueKey('desktop-voice-interrupt')), findsOneWidget);

      // Tap instant barge-in interrupt button -> stops TTS + interrupts LLM immediately.
      await tester.tap(find.byKey(const ValueKey('desktop-voice-interrupt')));
      await tester.pump();
      expect(outs.single.stopped, isTrue);
      expect(inner.interrupts, 1);
      expect(capturedSession!.phase, EduDesktopVoicePhase.idle);

      // Tap hang-up -> returns cleanly to idle launch button and reports active=false.
      await tester.tap(find.byKey(const ValueKey('desktop-voice-hangup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);
      expect(activeEvents, [true, false]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('default desktop mode (no desktopSessionFactory) launches EduDesktopVoiceSession cleanly', (
      tester,
    ) async {
      final inner = FakeConversation();
      final activeEvents = <bool>[];

      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '默认桌面语音',
            contextBuilder: () => '[白板实时上下文] 第1步',
            onCues: (_) {},
            onActiveChanged: activeEvents.add,
            conversationFactory: () => inner,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-board-voice-notice')), findsNothing);
      expect(find.byType(EduDesktopVoiceCapsule), findsOneWidget);
      expect(activeEvents, [true]);

      await tester.tap(find.byKey(const ValueKey('desktop-voice-hangup')));
      await tester.pumpAndSettle();
      expect(activeEvents, [true, false]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduPlaybackSpeedPill cycles 0.8× -> 1.0× -> 1.25× -> 1.5× -> 0.8× in whiteboard and chalkboard palettes', (
      tester,
    ) async {
      var speed = 0.8;
      var chalk = false;
      final history = <double>[];

      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => EduBoardVoiceDock(
              boardTitle: '语速切换测试',
              contextBuilder: () => '',
              onCues: (_) {},
              chalk: chalk,
              playbackSpeed: speed,
              onPlaybackSpeedChanged: (next) {
                history.add(next);
                setState(() => speed = next);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pill = find.byKey(const ValueKey('edu-board-playback-speed'));
      expect(pill, findsOneWidget);
      expect(find.text('0.8×'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('1.0×'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('1.25×'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('1.5×'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('0.8×'), findsOneWidget);
      expect(history, [1.0, 1.25, 1.5, 0.8]);

      // Verify chalkboard + dark theme rendering without contrast/layout errors.
      chalk = true;
      await tester.pumpWidget(
        _wrap(
          EduPlaybackSpeedPill(
            key: const ValueKey('chalk-speed-pill'),
            speed: 1.25,
            chalk: true,
            onChanged: (_) {},
          ),
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1.25×'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow and wide desktop widths render idle, active, composer, and speed pill with zero RenderFlex overflow', (
      tester,
    ) async {
      for (final width in [220.0, 280.0, 360.0, 720.0, 1280.0]) {
        final inner = FakeConversation();
        final compact = width < 360;
        var speed = 1.25;

        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: width,
                child: Align(
                  alignment: Alignment.topRight,
                  child: EduBoardVoiceDock(
                    boardTitle: '超长白板标题测试：定积分与多元微积分综合推导',
                    contextBuilder: () => '[白板实时上下文] 第1步',
                    onCues: (_) {},
                    compact: compact,
                    chalk: width == 280.0,
                    playbackSpeed: speed,
                    onPlaybackSpeedChanged: (next) => setState(() => speed = next),
                    conversationFactory: () => inner,
                    desktopSessionFactory: (wrapped) => EduDesktopVoiceSession(
                      conversation: wrapped,
                      speechOutFactory: FakeOut.new,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'idle overflow at width=$width');

        // Launch desktop voice session.
        await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
        await tester.pumpAndSettle();
        expect(find.byType(EduDesktopVoiceCapsule), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'active idle overflow at width=$width');

        // Open inline quick-ask composer.
        await tester.tap(find.byKey(const ValueKey('desktop-voice-ptt')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'composer overflow at width=$width');

        // Send a long query and receive a long speaking reply so interrupt + speed + caption all show.
        await tester.enterText(
          find.byKey(const ValueKey('desktop-voice-input')),
          '请再解释一下为什么定积分的几何意义对应曲线下方的有向面积呢？',
        );
        await tester.tap(find.byKey(const ValueKey('desktop-voice-send')));
        await tester.pump();
        inner.reply('因为把区间切分得越来越细时，每个小矩形的高乘以底边宽度就是局部面积之和。', done: true);
        await tester.pump();
        expect(find.byKey(const ValueKey('desktop-voice-interrupt')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'speaking overflow at width=$width');

        // Cycle speed pill while live.
        await tester.tap(find.byKey(const ValueKey('edu-board-playback-speed')));
        await tester.pump();
        expect(find.text('1.5×'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'speed cycle overflow at width=$width');

        // Hang up cleanly.
        await tester.tap(find.byKey(const ValueKey('desktop-voice-hangup')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'hangup overflow at width=$width');
      }

      // Also verify unbounded Row width (mirroring EduBoardPage's top chrome Row).
      await tester.pumpWidget(
        _wrap(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              EduBoardVoiceDock(
                boardTitle: '顶栏无界宽测试',
                contextBuilder: () => '',
                onCues: (_) {},
                playbackSpeed: 1.0,
                onPlaybackSpeedChanged: (_) {},
                conversationFactory: FakeConversation.new,
                desktopSessionFactory: (wrapped) => EduDesktopVoiceSession(conversation: wrapped),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('QA-C P1-1: ending desktop session or VoiceCallController via listener defers dispose without re-entrant crash, and unmount skips parent callback', (
      tester,
    ) async {
      final inner = FakeConversation();
      final activeEvents = <bool>[];
      EduDesktopVoiceSession? capturedSession;

      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '重入销毁测试',
            contextBuilder: () => '[白板实时上下文] 第1步',
            onCues: (_) {},
            onActiveChanged: activeEvents.add,
            conversationFactory: () => inner,
            desktopSessionFactory: (wrapped) {
              capturedSession = EduDesktopVoiceSession(conversation: wrapped);
              return capturedSession!;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(activeEvents, [true]);

      // Trigger session.end() directly so _onDesktopSessionChanged fires INSIDE notifyListeners()!
      await capturedSession!.end();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(activeEvents, [true, false]);
      expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);

      // Now test mobile full-duplex VoiceCallController ending inside notifyListeners() (e.g. denied permission).
      final mobileActiveEvents = <bool>[];
      VoiceCallController? capturedCall;
      final audio = FakeAudio();

      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '全双工重入销毁测试',
            contextBuilder: () => '[白板实时上下文] 第1步',
            onCues: (_) {},
            onActiveChanged: mobileActiveEvents.add,
            conversationFactory: FakeConversation.new,
            controllerFactory: (wrapped) {
              capturedCall = VoiceCallController(
                audio: audio,
                conversation: wrapped,
                recognizer: () async => FakeCloud(),
                voice: FakeOut.new,
                choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.normal),
                permission: () async => false, // ends with CallEnd.permission inside notifyListeners()
                cutNote: (_) => '',
                thinkingCue: () async {},
                keepInBackground: () async => false,
                callTitle: 'test',
              );
              return capturedCall!;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(capturedCall, isNotNull);
      expect(find.byKey(const ValueKey('edu-board-voice-notice')), findsOneWidget);

      // Now verify unmounting a live dock does NOT fire onActiveChanged(false) during widget teardown.
      var unmountActiveCalls = 0;
      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '卸载不回调父级测试',
            contextBuilder: () => '',
            onCues: (_) {},
            onActiveChanged: (active) {
              if (!active) unmountActiveCalls++;
            },
            conversationFactory: FakeConversation.new,
            desktopSessionFactory: (wrapped) => EduDesktopVoiceSession(conversation: wrapped),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(find.byType(EduDesktopVoiceCapsule), findsOneWidget);

      // Unmount the dock while the session is active.
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(unmountActiveCalls, 0);
    });

    testWidgets('icon-only idle board configuration hides idle speed/label and delegates notices to onNotice', (
      tester,
    ) async {
      final notices = <String>[];
      await tester.pumpWidget(
        _wrap(
          EduBoardVoiceDock(
            boardTitle: '精简顶栏配置测试',
            contextBuilder: () => '',
            onCues: (_) {},
            onPlaybackSpeedChanged: (_) {},
            onNotice: notices.add,
            showSpeedWhenIdle: false,
            iconOnlyWhenIdle: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final launch = find.byKey(const ValueKey('edu-board-voice-call'));
      expect(launch, findsOneWidget);
      expect(tester.getSize(launch), const Size(36, 36));
      expect(find.byKey(const ValueKey('edu-board-playback-speed')), findsNothing);
      expect(find.text('语音讲解'), findsNothing);
      expect(find.text('全双工讲解'), findsNothing);

      await tester.tap(launch);
      await tester.pumpAndSettle();
      expect(notices, ['请先在对话中打开白板以连接语音老师']);
      expect(find.byKey(const ValueKey('edu-board-voice-notice')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
