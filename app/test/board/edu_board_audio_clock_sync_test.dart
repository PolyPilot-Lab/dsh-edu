// Verifies the Single Master Audio Clock across ReadAloudState/Controller,
// EduBoardPlayer, and EduBoardPage:
// - ReadAloudState derives audioDurationMs from completed EdgeWordBoundary end times
//   and resets elapsedMs / audioDurationMs cleanly on stop or utterance switch.
// - EduBoardPage locks lecture handwriting progress and word cues to the single
//   audio clock (including mid-write stall freeze, pause/resume checkpoint, upstream
//   0ms preservation, standalone visual replay, and offline system TTS fallback).

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_out.dart' show chunkForSpeakerOut;
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedVoiceSettings extends SpeechVoiceSettingsController {
  _FixedVoiceSettings(this._fixed);
  final CompanionVoiceSettings _fixed;

  @override
  CompanionVoiceSettings build() => _fixed;

  @override
  Future<CompanionVoiceSettings> ready() async => _fixed;
}

class _HydratedPace extends EduBoardWritePaceController {
  _HydratedPace(this._pace);
  final EduBoardWritePace _pace;

  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => _pace;

  @override
  Future<EduBoardWritePace> ensureLoaded() async => _pace;
}

class _ControlledReadAloud extends ReadAloudController {
  String? lastToggledId;
  void Function(Object)? reportError;
  int stopCalls = 0;

  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {}

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    lastToggledId = messageId;
    reportError = onError;
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  void emitState(ReadAloudState next) {
    state = next;
  }

  @override
  void stop() {
    stopCalls++;
    if (!ref.mounted) return;
    state = const ReadAloudState();
  }

  @override
  void stopWhere(bool Function(String id) reading) {
    if (!ref.mounted) return;
    final id = state.id;
    if (id != null && reading(id)) stop();
  }
}

class _FakeSystemVoice extends Fake implements CompanionSpeaker {
  final _events = StreamController<CompanionVoiceEvent>.broadcast();
  final List<Timer> _timers = [];

  @override
  double speechRate = 1.0;

  @override
  set settings(CompanionVoiceSettings value) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Stream<CompanionVoiceEvent> get events => _events.stream;

  @override
  void speak(String id, String text, {bool flush = false}) {
    _timers.add(Timer(const Duration(milliseconds: 10), () => _events.add(CompanionVoiceEvent(CompanionVoiceEventType.start, id))));
    _timers.add(Timer(const Duration(milliseconds: 2200), () => _events.add(CompanionVoiceEvent(CompanionVoiceEventType.done, id))));
  }

  @override
  void stop() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  @override
  void dispose() {
    stop();
    unawaited(_events.close());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    edgeTtsCache.clear();
  });

  group('ReadAloudState & ReadAloudController audioDurationMs', () {
    test('derives audioDurationMs from completed activeBoundaries and respects explicit override', () {
      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '先写出'),
        EdgeWordBoundary(offsetMs: 400, durationMs: 600, text: '导函数'),
        EdgeWordBoundary(offsetMs: 1100, durationMs: 500, text: '结论'),
      ];

      // Incomplete boundaries must NOT report a partial audioDurationMs.
      const incomplete = ReadAloudState(
        id: 'm1',
        phase: ReadAloudPhase.playing,
        activeBoundaries: boundaries,
        boundariesComplete: false,
      );
      expect(incomplete.audioDurationMs, isNull);

      // Completed boundaries derive max(endMs) = 1100 + 500 = 1600ms.
      const complete = ReadAloudState(
        id: 'm1',
        phase: ReadAloudPhase.playing,
        activeBoundaries: boundaries,
        boundariesComplete: true,
      );
      expect(complete.audioDurationMs, 1600);

      // Empty completed boundaries (system TTS) report null duration.
      const system = ReadAloudState(
        id: 'm1',
        phase: ReadAloudPhase.playing,
        activeBoundaries: [],
        boundariesComplete: true,
      );
      expect(system.audioDurationMs, isNull);

      // Explicit audioDurationMs takes precedence and survives copyWith unless cleared.
      final explicit = incomplete.copyWith(audioDurationMs: 3200);
      expect(explicit.audioDurationMs, 3200);
      expect(explicit.copyWith(elapsedMs: 500).audioDurationMs, 3200);
      expect(explicit.copyWith(clearAudioDuration: true).audioDurationMs, isNull);
      // A final system fallback has no Edge endpoint. Do not calibrate the
      // entire utterance to the last earlier chunk.
      expect(complete.copyWith(hasFinalBoundary: false).audioDurationMs, isNull);
    });

    test('ReadAloudController resolves multi-chunk audioDurationMs and resets elapsedMs/audioDurationMs on stop or switch', () async {
      const channel = MethodChannel('dsh/companion_voice');
      final tempDir = Directory.systemTemp.createTempSync('read-aloud-clock-test');
      final playedIds = <String>[];
      final firstPlayed = Completer<String>();
      final nextChunk = Completer<String>();
      final secondPlayed = Completer<String>();
      var expectingSecond = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String?;
          if (id != null) {
            playedIds.add(id);
            if (!firstPlayed.isCompleted) {
              firstPlayed.complete(id);
            } else if (!expectingSecond && !nextChunk.isCompleted) {
              nextChunk.complete(id);
            } else if (expectingSecond && !secondPlayed.isCompleted) {
              secondPlayed.complete(id);
            }
          }
        }
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      Future<void> emitNative(String type, String id) =>
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
            (_) {},
          );

      final mp3 = Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB]);
      const chunk1 = '第一句先完整写出目标函数、定义域与全部边界条件。';
      const chunk2 = '第二句把结论写完整。';
      const msg2Text = '切换后的新内容。';
      expect(chunkForSpeakerOut('$chunk1$chunk2'), [chunk1, chunk2]);

      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(mp3, 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 900, text: '第一句')],
        ),
      );
      final chunk2Gate = Completer<EdgeTtsSynthesisResult>();
      edgeTtsCache.trackInFlight(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
        chunk2Gate.future,
      );
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: msg2Text),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(mp3, 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 1400, text: '新内容')],
        ),
      );

      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.0);
      await ctrl.toggle('msg-1', '$chunk1$chunk2', onError: (e) => fail('unexpected error: $e'));

      final id1 = await firstPlayed.future.timeout(const Duration(seconds: 5));
      await emitNative('start', id1);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

      // While chunk 2 is still in flight, boundariesComplete is false and audioDurationMs is null.
      expect(container.read(readAloudProvider).boundariesComplete, isFalse);
      expect(container.read(readAloudProvider).audioDurationMs, isNull);

      // At done, the first segment has played for 900 ms. Neither synthesis
      // nor handoff to a prepared second clip counts as heard media.
      await emitNative('done', id1);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).elapsedMs, 900);
      chunk2Gate.complete(
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(mp3, 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 1300, text: '第二句')],
        ),
      );
      final nextId = await nextChunk.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 160));
      final buffered = container.read(readAloudProvider);
      expect(buffered.elapsedMs, 900);
      expect(buffered.audioDurationMs, isNull);
      expect(buffered.boundariesComplete, isFalse);
      expect(buffered.playbackBoundaries, hasLength(1));
      await emitNative('start', nextId);

      final wait = Stopwatch()..start();
      var prevElapsed = 900;
      while ((container.read(readAloudProvider).audioDurationMs == null ||
              container.read(readAloudProvider).elapsedMs < 950) &&
          wait.elapsed < const Duration(seconds: 3)) {
        final e = container.read(readAloudProvider).elapsedMs;
        expect(e, greaterThanOrEqualTo(prevElapsed));
        prevElapsed = e;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final resolved = container.read(readAloudProvider);
      expect(resolved.boundariesComplete, isTrue);
      expect(resolved.audioDurationMs, 2200);
      expect(resolved.playbackBoundaries.last.offsetMs, 900);
      expect(resolved.elapsedMs, greaterThanOrEqualTo(950));

      // Switching to msg-2 resets elapsedMs to 0 and resolves msg-2's 1400ms audioDurationMs.
      expectingSecond = true;
      await ctrl.toggle('msg-2', msg2Text, onError: (e) => fail('unexpected error: $e'));
      expect(container.read(readAloudProvider).elapsedMs, 0);
      expect(container.read(readAloudProvider).audioDurationMs, isNull);

      final id2 = await secondPlayed.future.timeout(const Duration(seconds: 5));
      await emitNative('start', id2);
      final wait2 = Stopwatch()..start();
      while ((container.read(readAloudProvider).phase != ReadAloudPhase.playing ||
              !container.read(readAloudProvider).boundariesComplete) &&
          wait2.elapsed < const Duration(seconds: 3)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final switched = container.read(readAloudProvider);
      expect(switched.id, 'msg-2');
      expect(switched.phase, ReadAloudPhase.playing);
      expect(switched.elapsedMs, lessThan(200));
      expect(switched.audioDurationMs, 1400);

      // Stop resets elapsedMs and audioDurationMs cleanly.
      ctrl.stop();
      final stopped = container.read(readAloudProvider);
      expect(stopped.phase, ReadAloudPhase.idle);
      expect(stopped.elapsedMs, 0);
      expect(stopped.audioDurationMs, isNull);
      expect(stopped.boundariesComplete, isFalse);
      expect(stopped.playbackBoundaries, isEmpty);
    });

    test('typical 50-150 char multi-sentence board step stays singleClip with instant audioDurationMs calibration', () async {
      const channel = MethodChannel('dsh/companion_voice');
      final tempDir = Directory.systemTemp.createTempSync('read-aloud-single-clip-');
      final playedIds = <String>[];
      final firstPlayed = Completer<String>();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String?;
          if (id != null) {
            playedIds.add(id);
            if (!firstPlayed.isCompleted) firstPlayed.complete(id);
          }
        }
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      Future<void> emitNative(String type, String id) =>
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
            (_) {},
          );

      // 114-char multi-sentence board step stays single-clip ONLY for board playback,
      // while non-board read-aloud preserves responsive multi-chunk splitting.
      const boardStepText =
          '第一步先完整写出目标函数与定义域范围，并标注端点是否取等。'
          '第二步利用幂函数与链式求导法则展开求导，特别注意内外层导数的符号变化。'
          '第三步令一阶导数为零求驻点，并结合单调区间比较端点取值写出结论。';
      expect(boardStepText.length, inInclusiveRange(50, 150));
      expect(chunkForSpeakerOut(boardStepText, preferSingleClip: true), [boardStepText]);
      expect(chunkForSpeakerOut(boardStepText).length, greaterThan(1));

      final mp3 = Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB]);
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: boardStepText),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(mp3, 'mp3', durationMs: 6300),
          boundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 1200, text: '第一步'),
            EdgeWordBoundary(offsetMs: 2400, durationMs: 1500, text: '第二步'),
            EdgeWordBoundary(offsetMs: 5100, durationMs: 1200, text: '结论'),
          ],
        ),
      );

      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.0);
      await ctrl.toggle('edu_board:b1:step-1', boardStepText, onError: (e) => fail('unexpected error: $e'));

      final id1 = await firstPlayed.future.timeout(const Duration(seconds: 5));
      await emitNative('start', id1);
      await Future<void>.delayed(Duration.zero);

      final playing = container.read(readAloudProvider);
      expect(playing.phase, ReadAloudPhase.playing);
      expect(playing.boundariesComplete, isTrue);
      expect(playing.audioDurationMs, 6300);

      // Emit native done and verify natural completion with zero second clip played.
      await emitNative('done', id1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final finished = container.read(readAloudProvider);
      expect(finished.phase, ReadAloudPhase.idle);
      expect(finished.completedId, 'edu_board:b1:step-1');
      expect(playedIds, hasLength(1), reason: 'zero mid-step MediaPlayer split or teardown gap');
    });
  });

  group('EduBoardPage Single Master Audio Clock integration', () {
    const step1 = EduBoardStep(
      id: 's1',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: '求导',
      body: '先把幂函数按求导法则展开再写出切线斜率与切线方程完整表达式', // ~32 chars -> normal ~4000ms
      formula: "f'(x)=2x",
      say: '先看斜率变化，再写完整结论。',
      cues: [
        EduBoardCue(id: 'c_slope', kind: EduCueKind.circle, stepId: 's1', target: EduCueTarget.formula, word: '斜率'),
      ],
    );
    const step2 = EduBoardStep(
      id: 's2',
      columnIndex: 0,
      order: 1,
      kind: EduStepKind.derivation,
      title: '化简',
      body: '整理结果并检验边界条件。',
      say: '第二步整理结果。',
    );
    const boardDoc = EduBoardDoc(
      id: 'audio-clock-board',
      title: '单时钟同步测试',
      columns: [EduBoardColumn(id: 'c1', title: '一、推导', steps: [step1, step2])],
      steps: [step1, step2],
    );

    testWidgets('locks card writeProgress and word cues to audio elapsedMs, freezes on stall, and supports checkpoint resume', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final controlled = _ControlledReadAloud();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _HydratedPace(EduBoardWritePace.normal)),
            readAloudProvider.overrideWith(() => controlled),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: boardDoc, archive: archive, autoStartLecture: true),
          ),
        ),
      );
      await tester.pump();
      final readId = controlled.lastToggledId!;
      Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);
      List<String> activeCueIds() {
        final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
        return [for (final c in canvas.teacherCuesGetter!()) c.cue.id];
      }

      // Voice starts with 5000ms audio (calibrated write duration = 4400ms), cue '斜率' at 1800ms (-120 -> 1680ms).
      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 600, text: '先看'),
        EdgeWordBoundary(offsetMs: 1800, durationMs: 400, text: '斜率'),
        EdgeWordBoundary(offsetMs: 4500, durationMs: 500, text: '结论'),
      ];
      controlled.emitState(
        ReadAloudState(
          id: readId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 0,
          activeBoundaries: boundaries,
          boundariesComplete: true,
        ),
      );
      await tester.pump();
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 0.0);

      // Advance audio clock to 1100ms (25% of calibrated 4400ms).
      controlled.emitState(
        ReadAloudState(
          id: readId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 1100,
          activeBoundaries: boundaries,
          boundariesComplete: true,
        ),
      );
      await tester.pump();
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, closeTo(1100 / 4400, 0.02));
      expect(activeCueIds(), isEmpty);

      // The progress stream suppresses unchanged samples. Vsync alone must
      // leave both the handwriting and the cue before its 1680 ms trigger.
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, closeTo(1100 / 4400, 1e-6));
      expect(activeCueIds(), isEmpty);
      controlled.emitState(
        ReadAloudState(
          id: readId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 1100,
          activeBoundaries: boundaries,
          boundariesComplete: true,
        ),
      );
      await tester.pump();
      final stalledProgress = tester.widget<EduBoardCard>(card('s1')).writeProgress;
      await tester.pump(const Duration(milliseconds: 1000));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, closeTo(stalledProgress, 1e-6));
      expect(activeCueIds(), isEmpty);

      // Audio resumes to 1700ms (> 1680ms cue trigger) -> cue fires AND writeProgress jumps directly to ~1700/4400!
      controlled.emitState(
        ReadAloudState(
          id: readId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 1700,
          activeBoundaries: boundaries,
          boundariesComplete: true,
        ),
      );
      await tester.pump();
      expect(activeCueIds(), ['c_slope']);
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, closeTo(1700 / 4400, 0.02));

      // A question uses a checkpoint. Manual pause below restarts speech instead.
      final beforePause = tester.widget<EduBoardCard>(card('s1')).writeProgress;
      debugPushNestedLectureInterrupt(tester.state<State<EduBoardPage>>(find.byType(EduBoardPage)));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1200));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, closeTo(beforePause, 1e-6));

      // Resume from checkpoint -> continues silently from frozen progress and reaches 1.0 cleanly.
      await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsNothing);
      await tester.pump(const Duration(milliseconds: 3000));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('failed standalone speech keeps silent annotations at the next problem', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const problem = EduBoardStep(
        id: 'final',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.problem,
        title: '想一想',
        body: '请独立作答',
      );
      const doc = EduBoardDoc(
        id: 'problem-cues',
        title: '结束讲解',
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: [step1, problem])],
        steps: [step1, problem],
      );
      final controlled = _ControlledReadAloud();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _HydratedPace(EduBoardWritePace.upstream)),
            readAloudProvider.overrideWith(() => controlled),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(
              doc: doc,
              archive: EduBoardArchive(rootDir: () async => throw StateError('memory')),
              autoStartLecture: true,
            ),
          ),
        ),
      );
      await tester.pump();
      List<String> visible() => [
        for (final mark in tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).teacherCuesGetter!()) mark.cue.id,
      ];
      final id = controlled.lastToggledId!;
      controlled.emitState(ReadAloudState(id: id, phase: ReadAloudPhase.playing));
      await tester.pump();
      controlled.emitState(ReadAloudState(completedId: id));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(controlled.lastToggledId, endsWith('final'));
      controlled.emitState(const ReadAloudState());
      controlled.reportError?.call(const ReadAloudNotSetUp());
      await tester.pump(const Duration(milliseconds: 500));
      expect(visible(), contains('auto_final_underline'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('generated annotations wait for audio and preserve remaining delays across pause', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const step = EduBoardStep(
        id: 'generated',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '求导',
        body: '先把幂函数按求导法则展开再写出切线斜率与切线方程完整表达式',
      );
      const doc = EduBoardDoc(
        id: 'generated-cues',
        title: '自动生成的批注',
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: [step])],
        steps: [step],
      );
      final controlled = _ControlledReadAloud();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _HydratedPace(EduBoardWritePace.normal)),
            readAloudProvider.overrideWith(() => controlled),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(
              doc: doc,
              archive: EduBoardArchive(rootDir: () async => throw StateError('memory')),
              autoStartLecture: true,
            ),
          ),
        ),
      );
      await tester.pump();
      List<String> visible() => [
        for (final mark in tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).teacherCuesGetter!()) mark.cue.id,
      ];
      // Write time = 4400 ms. Generated laser and underline are due at
      // 1980 and 2430 ms of active time, respectively.
      final playing = ReadAloudState(
        id: controlled.lastToggledId!,
        phase: ReadAloudPhase.playing,
        elapsedMs: 1900,
        audioDurationMs: 5000,
        boundariesComplete: true,
      );
      controlled.emitState(playing);
      await tester.pump(const Duration(milliseconds: 2500));
      expect(visible(), isEmpty);
      controlled.emitState(playing.copyWith(elapsedMs: 1980));
      await tester.pump();
      expect(visible(), ['auto_generated_laser']);

      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsNothing);
      expect(find.text('继续讲解'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(visible(), isNot(contains('auto_generated_underline')));
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      final scope = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
      expect(scope.read(readAloudProvider).phase, ReadAloudPhase.loading);
      // The same step restarts its voice at zero. Handwriting starts where
      // it was paused, and the original laser cannot fire a second time.
      controlled.emitState(playing.copyWith(elapsedMs: 0));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).writeProgress, closeTo(1980 / 4400, 1e-6));
      expect(visible(), isEmpty);
      controlled.emitState(playing.copyWith(elapsedMs: 449));
      await tester.pump(const Duration(milliseconds: 449));
      expect(visible(), isEmpty);
      controlled.emitState(playing.copyWith(elapsedMs: 450));
      await tester.pump(const Duration(milliseconds: 1));
      expect(visible(), ['auto_generated_underline']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('preserves upstream 0ms immediate reveal with audioDurationMs, standalone replay, and offline system TTS fallback', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);

      // 1. Upstream pace stays 0ms immediate even when audioDurationMs is 5000ms.
      final controlled = _ControlledReadAloud();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _HydratedPace(EduBoardWritePace.upstream)),
            readAloudProvider.overrideWith(() => controlled),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: boardDoc, archive: archive, autoStartLecture: true),
          ),
        ),
      );
      await tester.pump();
      controlled.emitState(
        ReadAloudState(
          id: controlled.lastToggledId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 0,
          audioDurationMs: 5000,
          boundariesComplete: true,
        ),
      );
      await tester.pump();
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // 2. Offline system TTS fallback (empty boundaries, null audioDurationMs) + standalone 重播板书 without audio.
      final fakeSystem = _FakeSystemVoice();
      addTearDown(fakeSystem.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _HydratedPace(EduBoardWritePace.fast)),
            speechVoiceSettingsProvider.overrideWith(
              () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.system)),
            ),
            speechSpeakerProvider.overrideWithValue(fakeSystem),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: boardDoc, archive: archive, autoStartLecture: true),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final midOfflineProgress = tester.widget<EduBoardCard>(card('s1')).writeProgress;
      expect(midOfflineProgress, greaterThan(0.0));
      expect(midOfflineProgress, lessThan(1.0));

      // Standalone visual replay (重播当前步 in overflow menu) stops lecture player and replays smoothly via writing notifier without audio.
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const ValueKey('edu-board-replay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final replayProgress = tester.widget<EduBoardCard>(card('s1')).writeProgress;
      expect(replayProgress, greaterThan(0.0));
      expect(replayProgress, lessThan(1.0));
      await tester.pump(const Duration(milliseconds: 4000));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
