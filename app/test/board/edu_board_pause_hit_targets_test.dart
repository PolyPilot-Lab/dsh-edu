import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_desktop_voice.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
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
  double speechRate = CompanionVoice.rate;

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
  Key? key,
  double textScale = 1.0,
  List<dynamic> overrides = const [],
}) => ProviderScope(
  key: key,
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

class _DelayedPace extends EduBoardWritePaceController {
  final loaded = Completer<EduBoardWritePace>();

  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;

  @override
  bool get isLoaded => loaded.isCompleted;

  @override
  Future<EduBoardWritePace> ensureLoaded() => loaded.future;
}

class _PendingStudy extends EduBoardStudy {
  _PendingStudy() : super(ProviderContainer(), null);

  final writes = <Completer<bool>>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

class _VoiceBoard {
  final conversation = FakeConversation();
  final audio = FakeAudio();
  final out = FakeOut();
  final doc = parseEduBoard(_twoStepBoardJson)!;
  late final VoiceCallController call;

  Widget page({
    EduBoardStudy? study,
    Future<FakeCloud>? recognizer,
    VoidCallback? toggleRail,
    bool railCollapsed = false,
  }) => EduBoardPage(
    doc: doc,
    chatRailCollapsed: railCollapsed,
    onQuote: (_) {},
    embedded: toggleRail != null,
    onToggleChatRail: toggleRail,
    study: study,
    callConversationFactory: () => conversation,
    voiceControllerFactory: (wrapped) => call = VoiceCallController(
      audio: audio,
      conversation: wrapped,
      recognizer: () => recognizer ?? Future.value(FakeCloud('解释一下')),
      voice: () => out,
      choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.quick),
      keepInBackground: () async => false,
      cutNote: (_) => '',
      thinkingCue: () async {},
      confirmAfter: const Duration(milliseconds: 40),
      cueAfter: const Duration(milliseconds: 30),
    ),
  );

  Future<void> start(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pumpAndSettle();
  }
}

void _expectButton(WidgetTester tester, Finder finder, String label) {
  final semantics = tester.getSemantics(finder).getSemanticsData();
  expect(semantics.label, label);
  expect(semantics.tooltip, isEmpty);
  expect(semantics.hasAction(SemanticsAction.tap), isTrue, reason: '$finder must expose SemanticsAction.tap');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('connecting only offers hangup until the mic is ready', (tester) async {
    final board = _VoiceBoard();
    final ready = Completer<FakeCloud>();
    await tester.pumpWidget(_wrapApp(board.page(recognizer: ready.future)));
    await board.start(tester);
    expect(board.call.phase, CallPhase.starting);
    final mute = find.byKey(const ValueKey('voice-mute'));
    final bargeIn = find.byKey(const ValueKey('voice-bargein'));
    final hangup = find.byKey(const ValueKey('voice-hangup'));
    expect(mute, findsNothing);
    expect(bargeIn, findsNothing);
    expect(hangup.hitTestable(), findsOneWidget);
    ready.complete(FakeCloud());
    await tester.pumpAndSettle();
    expect(board.call.phase, CallPhase.listening);
    expect(bargeIn.hitTestable(), findsOneWidget);
    await tester.tap(mute);
    await tester.pumpAndSettle();
    expect(board.audio.calls, contains('mute:true'));
    await tester.tap(hangup);
    await tester.pumpAndSettle();
  });

  testWidgets('a pending lecture cannot claim narration after the call takes over', (tester) async {
    final board = _VoiceBoard();
    final pace = _DelayedPace();
    final speaker = _FakeSpeaker();
    addTearDown(speaker.output.close);
    await tester.pumpWidget(_wrapApp(
      board.page(),
      overrides: [
        eduBoardWritePaceProvider.overrideWith(() => pace),
        speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
        speechSpeakerProvider.overrideWithValue(speaker),
      ],
    ));
    await tester.pumpAndSettle();
    final lecture = find.byKey(const ValueKey('edu-board-autoplay'));
    await tester.tap(lecture);
    await tester.pump();
    expect(speaker.lines, isEmpty);
    await board.start(tester);
    expect(board.call.phase, CallPhase.listening);
    pace.loaded.complete(EduBoardWritePace.normal);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(speaker.lines, isEmpty);
    await tester.tap(find.byKey(const ValueKey('voice-hangup')));
    await tester.pumpAndSettle();
    await tester.tap(lecture);
    await tester.pump();
    expect(speaker.lines, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hangup while connecting prevents a late mic start', (tester) async {
    final board = _VoiceBoard();
    final ready = Completer<FakeCloud>();
    await tester.pumpWidget(_wrapApp(board.page(recognizer: ready.future)));
    await board.start(tester);
    await tester.tap(find.byKey(const ValueKey('voice-hangup')));
    ready.complete(FakeCloud());
    await tester.pumpAndSettle();
    expect(board.audio.calls.where((action) => action.startsWith('callStart:')), isEmpty);
    expect(find.byKey(const ValueKey('edu-board-voice-call')).hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-autoplay')).hitTestable(), findsOneWidget);
  });

  for (final retry in [false, true]) {
    testWidgets('voice board awaiting first hint releases call ownership (retry: $retry)', (tester) async {
      final board = _VoiceBoard();
      final study = _PendingStudy();
      addTearDown(study.container.dispose);
      await tester.pumpWidget(_wrapApp(board.page(study: study)));
      await board.start(tester);
      final oldDock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
      final autoplay = find.byKey(const ValueKey('edu-board-autoplay'));
      expect(autoplay, findsNothing);
      final revision = _twoStepBoardJson
          .replaceFirst('derivation', 'hint')
          .replaceFirst('hit-target-board', retry ? 'another-board' : 'hit-target-board');
      board.conversation.reply('```dsh-board\n$revision\n```', done: true);
      await tester.pumpAndSettle();
      expect(find.byType(EduBoardVoiceDock), findsNothing);
      expect(board.audio.calls, contains('callStop'));
      expect(study.writes, hasLength(1));
      if (retry) {
        study.writes.single.complete(false);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-board-retry-reveal')));
        await tester.pumpAndSettle();
        expect(study.writes, hasLength(2));
      }
      study.writes.last.complete(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-voice-call')).hitTestable(), findsOneWidget);
      expect(autoplay.hitTestable(), findsOneWidget);
      oldDock.onActiveChanged!(true);
      await tester.pumpAndSettle();
      expect(autoplay.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('live speech and rail toggle both fit while resizing the embedded pane', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final board = _VoiceBoard();
    var toggles = 0;
    final page = board.page(toggleRail: () => toggles++);
    Widget pane(double width) => _wrapApp(
      Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(width: width, child: page),
      ),
    );
    await tester.pumpWidget(pane(520));
    await board.start(tester);
    board.audio.emit(const SpeechStart(over: false));
    board.audio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    board.conversation.reply('先取极限。', done: true);
    await tester.pump();
    board.out.emit(const SpeechOutStarted());
    await tester.pumpAndSettle();
    expect(board.call.phase, CallPhase.speaking);
    final rail = find.byKey(const ValueKey('edu-board-toggle-rail'));
    final skip = find.byKey(const ValueKey('voice-skip'));
    final hangup = find.byKey(const ValueKey('voice-hangup'));
    for (final width in [320, 519, 520, 599, 600, 640, 680, 711, 759, 760, 800, 960, 1023, 1024, 1180, 520]) {
      await tester.pumpWidget(pane(width.toDouble()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'pane width $width');
      for (final button in [rail, skip, hangup]) {
        expect(button.hitTestable(), findsOneWidget, reason: 'pane width $width');
        expect(tester.getRect(button).right, lessThanOrEqualTo(width.toDouble()));
      }
      expect(tester.getRect(hangup).right, lessThan(tester.getRect(rail).left));
    }
    await tester.tap(rail);
    expect(toggles, 1);
    await tester.tap(skip);
    await tester.pumpAndSettle();
    expect(board.out.stopped, isTrue);
    await tester.tap(hangup);
    await tester.pumpAndSettle();
    expect(board.audio.calls, contains('callStop'));
  });

  testWidgets('tablet call keeps its controls when the chat rail leaves 520dp at 1.5x text', (tester) async {
    tester.view.physicalSize = const Size(840, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final board = _VoiceBoard();
    var collapsed = false;
    final rail = find.byKey(const ValueKey('edu-board-toggle-rail'));
    final hangup = find.byKey(const ValueKey('voice-hangup'));
    final pen = find.byKey(const ValueKey('edu-board-side-pencase'));
    await tester.pumpWidget(
      _wrapApp(
        StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              width: collapsed ? 840 : 520,
              child: board.page(
                railCollapsed: collapsed,
                toggleRail: () => setState(() => collapsed = !collapsed),
              ),
            ),
          ),
        ),
        textScale: 1.5,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(rail);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(EduBoardPage)).width, 840);
    expect(find.text('清批注(1)'), findsOneWidget);
    final flip = find.byKey(const ValueKey('side-dock-flip'));
    await tester.ensureVisible(flip);
    await tester.tap(flip);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('tool-blue')));
    await board.start(tester);
    expect(board.call.phase, CallPhase.listening);
    expect(tester.takeException(), isNull, reason: 'full-width tablet');
    await tester.tap(rail);
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull, reason: 'rail opening and 520dp pane');
    expect(tester.getSize(find.byType(EduBoardPage)).width, 520);
    expect(find.text('清批注(1)'), findsOneWidget);
    expect(tester.getRect(pen).left, greaterThan(440));
    final bargeIn = find.byKey(const ValueKey('voice-bargein'));
    final mute = find.byKey(const ValueKey('voice-mute'));
    for (final control in [rail, bargeIn, mute, hangup]) {
      expect(control.hitTestable(), findsOneWidget);
      expect(tester.getRect(control).right, lessThanOrEqualTo(520));
      expect(tester.getRect(control).overlaps(tester.getRect(pen)), isFalse);
    }
    await tester.tap(rail);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(EduBoardPage)).width, 840);
    await tester.tap(rail);
    await tester.pumpAndSettle();
    expect(board.call.phase, CallPhase.listening);
    await tester.tapAt(tester.getRect(hangup).bottomCenter - const Offset(0, 2));
    await tester.pumpAndSettle();
    expect(board.audio.calls, contains('callStop'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('right-hand pen case leaves the full hangup target reachable on a small tablet', (tester) async {
    tester.view.physicalSize = const Size(720, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final board = _VoiceBoard();
    await tester.pumpWidget(_wrapApp(board.page()));
    await tester.pumpAndSettle();
    final flip = find.byKey(const ValueKey('side-dock-flip'));
    await tester.ensureVisible(flip);
    await tester.tap(flip);
    await tester.pumpAndSettle();
    final pen = find.byKey(const ValueKey('edu-board-side-pencase'));
    await tester.ensureVisible(find.byKey(const ValueKey('tool-blue')));
    await board.start(tester);
    final hangup = tester.getRect(find.byKey(const ValueKey('voice-hangup')));
    expect(tester.getRect(pen).left, greaterThan(600));
    expect(tester.getRect(pen).overlaps(hangup), isFalse);
    await tester.tapAt(hangup.bottomCenter - const Offset(0, 2));
    await tester.pumpAndSettle();
    expect(board.audio.calls, contains('callStop'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp with large text keeps reveal all reachable and waits for ledger approval', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final study = _PendingStudy();
    addTearDown(study.container.dispose);
    final doc = parseEduBoard(_twoStepBoardJson.replaceFirst('check', 'hint'))!;
    await tester.pumpWidget(_wrapApp(EduBoardPage(doc: doc, study: study), textScale: 1.3));
    await tester.pumpAndSettle();
    final reveal = find.byKey(const ValueKey('edu-board-reveal-all'));
    final second = find.byKey(const ValueKey('board-card-s2'));
    expect(reveal.hitTestable(), findsOneWidget);
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(second, findsNothing);
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(second, findsOneWidget);
    expect(reveal, findsNothing);
    expect(tester.takeException(), isNull);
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
    _expectButton(tester, find.byKey(const ValueKey('voice-skip')), '打断当前讲解');
    _expectButton(tester, find.byKey(const ValueKey('voice-mute')), '静音');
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

    _expectButton(tester, find.byKey(const ValueKey('desktop-voice-hangup')), '结束桌面语音');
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
    _expectButton(tester, autoplayFinder, '开始逐步讲解');
    final size = tester.getSize(autoplayFinder);
    expect(size.height, greaterThanOrEqualTo(44.0));
    expect(size.width, greaterThanOrEqualTo(44.0));
    expect(tester.takeException(), isNull);

    // Tap near the top edge of the 44dp hit zone to verify expanded vertical touch area works.
    final rect = tester.getRect(autoplayFinder);
    await tester.tapAt(rect.topCenter + const Offset(0, 2));
    await tester.pump();
    expect(find.text('暂停'), findsOneWidget);
    _expectButton(tester, autoplayFinder, '暂停逐步板书讲解');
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

  testWidgets(
    '320dp portrait <-> 840dp landscape rotation in tablet handwrite mode keeps right pen-case voice controls live and hit-testable',
    (tester) async {
      tester.view.physicalSize = const Size(840, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final board = _VoiceBoard();
      var railCollapsed = false;
      final rail = find.byKey(const ValueKey('edu-board-toggle-rail'));
      final pen = find.byKey(const ValueKey('edu-board-side-pencase'));
      final hangup = find.byKey(const ValueKey('voice-hangup'));
      final skip = find.byKey(const ValueKey('voice-skip'));
      final mute = find.byKey(const ValueKey('voice-mute'));
      final bargeIn = find.byKey(const ValueKey('voice-bargein'));

      Widget buildApp() => _wrapApp(
        StatefulBuilder(
          builder: (context, setState) => board.page(
            railCollapsed: railCollapsed,
            toggleRail: () => setState(() => railCollapsed = !railCollapsed),
          ),
        ),
        textScale: 1.3,
      );

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // Flip the default left pen case to the right edge and start an active speaking call.
      final flip = find.byKey(const ValueKey('side-dock-flip'));
      await tester.ensureVisible(flip);
      await tester.tap(flip);
      await tester.pumpAndSettle();

      await board.start(tester);
      board.audio.emit(const SpeechStart(over: false));
      board.audio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      board.conversation.reply('继续沿切线方向推导。', done: true);
      await tester.pump();
      board.out.emit(const SpeechOutStarted());
      await tester.pumpAndSettle();
      expect(board.call.phase, CallPhase.speaking);

      // Rotate to narrow 320x640 portrait while call is actively speaking.
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '320x640 portrait tablet handwrite call must not overflow');
      expect(board.call.phase, CallPhase.speaking);
      final penRectPortrait = tester.getRect(pen);
      for (final control in [rail, skip, bargeIn, mute, hangup]) {
        expect(control.hitTestable(), findsOneWidget, reason: '$control must stay hit-testable at 320dp portrait');
        final rect = tester.getRect(control);
        expect(rect.left, greaterThanOrEqualTo(0.0));
        expect(rect.right, lessThanOrEqualTo(320.0));
        expect(rect.width, greaterThanOrEqualTo(36.0));
        if (control != rail) {
          expect(rect.overlaps(penRectPortrait), isFalse, reason: '$control must clear right pen case');
        }
      }

      // Rotate back to 840x680 landscape -> call stays live and hang-up still ends the call.
      tester.view.physicalSize = const Size(840, 680);
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'rotating back to landscape must stay clean');
      expect(board.call.phase, CallPhase.speaking);
      expect(hangup.hitTestable(), findsOneWidget);
      await tester.tap(hangup);
      await tester.pumpAndSettle();
      expect(board.audio.calls, contains('callStop'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'streaming board receiving its final board ID during an active voice call never steals speech',
    (tester) async {
      final board = _VoiceBoard();
      final speaker = _FakeSpeaker();
      addTearDown(speaker.output.close);

      final draftDoc = parseEduBoard(_twoStepBoardJson.replaceFirst('hit-target-board', 'stream-draft-id'))!;
      final finalDoc = parseEduBoard(_twoStepBoardJson.replaceFirst('hit-target-board', 'stream-final-id'))!;

      Widget buildPage(EduBoardDoc currentDoc, {required bool streaming}) => _wrapApp(
        EduBoardPage(
          doc: currentDoc,
          isStreaming: streaming,
          autoStartLecture: true,
          onQuote: (_) {},
          callConversationFactory: () => board.conversation,
          voiceControllerFactory: (wrapped) => board.call = VoiceCallController(
            audio: board.audio,
            conversation: wrapped,
            recognizer: () => Future.value(FakeCloud('听着呢')),
            voice: () => board.out,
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
      );

      await tester.pumpWidget(buildPage(draftDoc, streaming: true));
      await tester.pumpAndSettle();
      // Start voice call while streaming draft board is mounted.
      await board.start(tester);
      expect(board.call.phase, CallPhase.listening);
      final spokenBeforeFinalId = speaker.lines.length;

      // Stream completes and replaces the board with its final committed ID.
      await tester.pumpWidget(buildPage(finalDoc, streaming: false));
      await tester.pumpAndSettle();

      // Active voice call must stay intact and board auto-lecture must NOT start speaking.
      expect(board.call.phase, CallPhase.listening);
      expect(speaker.lines.length, spokenBeforeFinalId);
      expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);
      expect(find.byKey(const ValueKey('board-card-s1')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('voice-hangup')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('short and narrow viewports keep pen case clear of sub-strip chips on both edges', (tester) async {
    const closedBookJson = r'''
{
  "id": "short-viewport-substrip",
  "title": "短屏与窄屏防遮挡测试",
  "reveal": "step",
  "ledgerKey": "math:short-viewport",
  "columns": [
    {
      "id": "col1",
      "title": "第一步",
      "steps": [
        {
          "id": "s1",
          "kind": "derivation",
          "title": "求导推导",
          "body": "把指数降为系数。",
          "closedBook": {"prompt": "默写导数公式", "answer": "2x"},
          "cues": [
            {"id": "c1", "kind": "circle", "stepId": "s1", "target": "card", "note": "看这里"}
          ]
        },
        {
          "id": "s2",
          "kind": "check",
          "title": "代入检验",
          "body": "代入 x = 1。"
        }
      ]
    }
  ]
}
''';
    final doc = parseEduBoard(closedBookJson)!;

    for (final cfg in [
      (size: const Size(320, 568), scale: 1.3),
      (size: const Size(667, 375), scale: 1.0),
    ]) {
      tester.view.physicalSize = cfg.size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          EduBoardPage(
            key: ValueKey(cfg.size),
            doc: doc,
            isStreaming: true,
            onQuote: (_) {},
          ),
          textScale: cfg.scale,
        ),
      );
      await tester.pumpAndSettle();

      final pen = find.byKey(const ValueKey('edu-board-side-pencase'));
      final streaming = find.byKey(const ValueKey('edu-board-streaming-pill'));
      final revealAll = find.byKey(const ValueKey('edu-board-reveal-all'));
      final closedBook = find.byKey(const ValueKey('edu-board-closed-book'));
      final clearCues = find.byKey(const ValueKey('edu-board-clear-cues'));

      for (final rightSide in [false, true]) {
        if (rightSide) {
          final flip = find.byKey(const ValueKey('side-dock-flip'));
          await tester.ensureVisible(flip);
          await tester.tap(flip);
          await tester.pumpAndSettle();
        }
        final penRect = tester.getRect(pen);
        final topChromeRect = tester.getRect(find.byKey(const ValueKey('edu-board-top-chrome')));
        expect(
          penRect.top,
          greaterThanOrEqualTo(topChromeRect.bottom),
          reason: 'pen case must sit below top chrome at ${cfg.size} scale=${cfg.scale} right=$rightSide',
        );
        for (final chip in [streaming, closedBook, clearCues]) {
          expect(chip, findsOneWidget);
          expect(
            penRect.overlaps(tester.getRect(chip)),
            isFalse,
            reason: '$chip must not overlap pen case at ${cfg.size} scale=${cfg.scale} right=$rightSide',
          );
        }
        expect(
          penRect.overlaps(tester.getRect(revealAll)),
          isFalse,
          reason: 'reveal-all must not overlap pen case at ${cfg.size} scale=${cfg.scale} right=$rightSide',
        );
        expect(revealAll.hitTestable(), findsOneWidget);
        expect(closedBook.hitTestable(), findsOneWidget);
        await tester.ensureVisible(clearCues);
        await tester.pumpAndSettle();
        expect(
          penRect.overlaps(tester.getRect(clearCues)),
          isFalse,
          reason: 'scrolled clear-cues must not overlap pen case at ${cfg.size} scale=${cfg.scale} right=$rightSide',
        );
        expect(clearCues.hitTestable(), findsOneWidget);
      }

      // Tapping a sub-strip chip must execute rather than be intercepted by the pen case.
      await tester.ensureVisible(clearCues);
      await tester.pumpAndSettle();
      await tester.tap(clearCues);
      await tester.pumpAndSettle();
      expect(clearCues, findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'active voice call on narrow portrait and landscape viewports keeps voice controls, sub-strip, and overflow menu clear of pen case',
    (tester) async {
      for (final cfg in [
        (size: const Size(320, 640), scale: 1.3),
        (size: const Size(667, 375), scale: 1.0),
      ]) {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final board = _VoiceBoard();
        await tester.pumpWidget(
          _wrapApp(
            board.page(),
            key: ValueKey('voice-viewport-${cfg.size.width.toInt()}x${cfg.size.height.toInt()}'),
            textScale: cfg.scale,
          ),
        );
        await board.start(tester);

        // Move into speaking phase so all 4 live voice controls + caption render.
        board.audio.emit(const SpeechStart(over: false));
        board.audio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        board.conversation.reply('继续沿切线方向推导。', done: true);
        await tester.pump();
        board.out.emit(const SpeechOutStarted());
        await tester.pumpAndSettle();
        expect(board.call.phase, CallPhase.speaking);

        final pen = find.byKey(const ValueKey('edu-board-side-pencase'));
        final skip = find.byKey(const ValueKey('voice-skip'));
        final bargeIn = find.byKey(const ValueKey('voice-bargein'));
        final mute = find.byKey(const ValueKey('voice-mute'));
        final hangup = find.byKey(const ValueKey('voice-hangup'));
        final revealAll = find.byKey(const ValueKey('edu-board-reveal-all'));
        final clearCues = find.byKey(const ValueKey('edu-board-clear-cues'));
        final more = find.byKey(const ValueKey('edu-board-more'));

        for (final rightSide in [false, true]) {
          if (rightSide) {
            final flip = find.byKey(const ValueKey('side-dock-flip'));
            await tester.ensureVisible(flip);
            await tester.tap(flip);
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: 'no overflow at ${cfg.size} right=$rightSide');
          final penRect = tester.getRect(pen);
          expect(
            rightSide ? penRect.center.dx > cfg.size.width / 2 : penRect.center.dx < cfg.size.width / 2,
            isTrue,
            reason: 'pen case must dock on ${rightSide ? 'right' : 'left'} at ${cfg.size}',
          );
          for (final control in [skip, bargeIn, mute, hangup, revealAll, clearCues, more]) {
            expect(
              control.hitTestable(),
              findsOneWidget,
              reason: '$control must be hit-testable at ${cfg.size} right=$rightSide',
            );
            expect(
              penRect.overlaps(tester.getRect(control)),
              isFalse,
              reason: '$control must not overlap pen case at ${cfg.size} right=$rightSide',
            );
          }
        }

        // Secondary utilities (including surface switch) stay reachable mid-call via overflow menu.
        final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)));
        final beforeSurface = resolveEduBoardSurface(
          container.read(eduBoardActiveSurfaceProvider),
          Theme.of(tester.element(find.byType(EduBoardPage))).brightness,
        );
        await tester.tap(more);
        await tester.pumpAndSettle();
        final surfaceItem = find.byKey(const ValueKey('edu-board-surface'));
        expect(surfaceItem, findsOneWidget);
        expect(find.byKey(const ValueKey('edu-board-export')), findsOneWidget);
        await tester.tap(surfaceItem);
        await tester.pumpAndSettle();
        expect(container.read(eduBoardActiveSurfaceProvider), beforeSurface.next());
        expect(board.call.phase, CallPhase.speaking);

        await tester.tap(hangup);
        await tester.pumpAndSettle();
        expect(board.audio.calls, contains('callStop'));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets('tapping voice call without a conversation shows floating notice without narrow-bar overflow or vertical jump', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrapApp(
        EduBoardPage(
          doc: parseEduBoard(_twoStepBoardJson)!,
          onQuote: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final closeTopBefore = tester.getTopLeft(find.byKey(const ValueKey('edu-board-close'))).dy;
    final surfaceTopBefore = tester.getTopLeft(find.byKey(const ValueKey('edu-board-surface'))).dy;
    final moreTopBefore = tester.getTopLeft(find.byKey(const ValueKey('edu-board-more'))).dy;

    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('edu-board-notice')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-voice-notice')), findsNothing);
    expect(tester.getTopLeft(find.byKey(const ValueKey('edu-board-close'))).dy, closeTopBefore);
    expect(tester.getTopLeft(find.byKey(const ValueKey('edu-board-surface'))).dy, surfaceTopBefore);
    expect(tester.getTopLeft(find.byKey(const ValueKey('edu-board-more'))).dy, moreTopBefore);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
