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
  int stopCalls = 0;

  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> prefetch(String messageId, String markdown) async {}

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    lastToggledId = messageId;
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
    });

    test('ReadAloudController resolves multi-chunk audioDurationMs and resets elapsedMs/audioDurationMs on stop or switch', () async {
      const channel = MethodChannel('dsh/companion_voice');
      final tempDir = Directory.systemTemp.createTempSync('read-aloud-clock-test');
      final playedIds = <String>[];
      final firstPlayed = Completer<String>();
      final secondPlayed = Completer<String>();
      var expectingSecond = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String?;
          if (id != null) {
            playedIds.add(id);
            if (!firstPlayed.isCompleted) {
              firstPlayed.complete(id);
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
      const chunk1 = '第一句先看边界条件，';
      const chunk2 = '第二句把结论写完整。';
      const msg2Text = '切换后的新内容。';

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

      // While chunk 2 is still in flight, boundariesComplete is false and audioDurationMs is null.
      expect(container.read(readAloudProvider).boundariesComplete, isFalse);
      expect(container.read(readAloudProvider).audioDurationMs, isNull);

      // Resolve chunk 2 -> summed audioDurationMs = 900 + 1300 = 2200ms, elapsedMs advances monotonically.
      chunk2Gate.complete(
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(mp3, 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 1300, text: '第二句')],
        ),
      );
      final wait = Stopwatch()..start();
      var prevElapsed = 0;
      while ((container.read(readAloudProvider).audioDurationMs == null ||
              container.read(readAloudProvider).elapsedMs < 50) &&
          wait.elapsed < const Duration(seconds: 3)) {
        final e = container.read(readAloudProvider).elapsedMs;
        expect(e, greaterThanOrEqualTo(prevElapsed));
        prevElapsed = e;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final resolved = container.read(readAloudProvider);
      expect(resolved.boundariesComplete, isTrue);
      expect(resolved.audioDurationMs, 2200);
      expect(resolved.elapsedMs, greaterThanOrEqualTo(50));

      // Switching to msg-2 resets elapsedMs to 0 and resolves msg-2's 1400ms audioDurationMs.
      expectingSecond = true;
      await ctrl.toggle('msg-2', msg2Text, onError: (e) => fail('unexpected error: $e'));
      expect(container.read(readAloudProvider).elapsedMs, 0);
      expect(container.read(readAloudProvider).audioDurationMs, isNull);

      final id2 = await secondPlayed.future.timeout(const Duration(seconds: 5));
      await emitNative('start', id2);
      final wait2 = Stopwatch()..start();
      while (container.read(readAloudProvider).phase != ReadAloudPhase.playing &&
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

      // Audio stalls at 1100ms across 1 second of wall time -> handwriting & cue stay frozen!
      await tester.pump(const Duration(milliseconds: 50));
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

      // Interrupt via toolbar pause button -> freezes progress and shows checkpoint resume pill.
      final beforePause = tester.widget<EduBoardCard>(card('s1')).writeProgress;
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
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

      // Standalone visual replay (重播板书) stops lecture player and replays smoothly via writing notifier without audio.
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
