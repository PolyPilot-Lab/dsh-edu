// Verifies shared SpeakerOut/ReadAloud chunking parity, overlapped next-line
// temp-file prewriting & cleanup in CompanionSpeaker, and real chunk-start
// WordBoundary offset calibration across playback handoff gaps.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingSpeaker extends Fake implements CompanionSpeaker {
  _RecordingSpeaker({this.autoFinish = true});
  final bool autoFinish;

  final _events = StreamController<CompanionVoiceEvent>.broadcast();
  final spoken = <({String id, String text, bool flush})>[];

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
    spoken.add((id: id, text: text, flush: flush));
    if (!autoFinish) return;
    scheduleMicrotask(() {
      if (_events.isClosed) return;
      _events.add(CompanionVoiceEvent(CompanionVoiceEventType.start, id));
      _events.add(CompanionVoiceEvent(CompanionVoiceEventType.done, id));
    });
  }

  @override
  void stop() {}

  @override
  void dispose() => unawaited(_events.close());
}

class _FixedSpeechVoiceSettings extends SpeechVoiceSettingsController {
  _FixedSpeechVoiceSettings(this._settings);
  final CompanionVoiceSettings _settings;

  @override
  CompanionVoiceSettings? build() => _settings;

  @override
  Future<CompanionVoiceSettings> ready() async => _settings;
}

class _FakeEdgeSocket implements EdgeTtsSocket {
  _FakeEdgeSocket(this.frames, {this.onSsml});

  final List<Object> frames;
  final void Function(String ssmlFrame)? onSsml;
  final _ctrl = StreamController<Object?>();
  var _sent = 0;

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void send(String data) {
    _sent++;
    if (_sent == 2) {
      onSsml?.call(data);
      scheduleMicrotask(() {
        for (final frame in frames) {
          _ctrl.add(frame);
        }
        _ctrl.close();
      });
    }
  }

  @override
  Future<void> close() async {
    if (!_ctrl.isClosed) await _ctrl.close();
  }
}

Uint8List _audioFrame(List<int> payload) {
  final header = utf8.encode('X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n');
  final out = BytesBuilder()
    ..add([(header.length >> 8) & 0xFF, header.length & 0xFF])
    ..add(header)
    ..add(payload);
  return out.takeBytes();
}

String _extractSsmlText(String ssmlFrame) {
  final match = RegExp(r"<prosody[^>]*>([\s\S]*?)</prosody>").firstMatch(ssmlFrame);
  return match?.group(1) ?? '';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
  const channel = MethodChannel('dsh/companion_voice');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  for (final scenario in ['mixed', 'interrupted', 'interrupted words', 'evicted']) {
    testWidgets('Edge uses the final MP3 clip on the media clock ($scenario)', (tester) async {
      const first =
          '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
          '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
          '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。';
      const last = '第二句把结论写完整。';
      const text = '$first$last';
      expect(chunkForSpeakerOut(text), [first, last]);
      final speaker = _RecordingSpeaker(autoFinish: false);
      addTearDown(speaker.dispose);
      final container = ProviderContainer(
        overrides: [
          speechSpeakerProvider.overrideWithValue(speaker),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(readAloudProvider.notifier);
      final interrupted = scenario.startsWith('interrupted');
      final duration = interrupted ? 3600 : 900;
      for (final chunk in [first, last]) {
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3', durationMs: chunk == first ? duration : 600),
            boundaries: chunk == first && (scenario == 'mixed' || scenario == 'interrupted words')
                ? [EdgeWordBoundary(offsetMs: 0, durationMs: duration, text: '第一句')]
                : const [],
          ),
        );
      }
      await ctrl.toggle('clip', text);
      final id = speaker.spoken.first.id;
      speaker._events.add(CompanionVoiceEvent(CompanionVoiceEventType.start, id, durationMs: duration));
      await tester.pump();
      expect(container.read(readAloudProvider).audioDurationMs, isNull);
      await tester.pump(const Duration(milliseconds: 500));
      speaker._events.add(CompanionVoiceEvent(
        interrupted ? CompanionVoiceEventType.error : CompanionVoiceEventType.done,
        id,
      ));
      await tester.pump();
      if (scenario == 'evicted') edgeTtsCache.clear();
      final lastId = speaker.spoken.last.id;
      expect(lastId, isNot(id));
      speaker._events.add(CompanionVoiceEvent(CompanionVoiceEventType.start, lastId, durationMs: 600));
      await tester.pump();
      final state = container.read(readAloudProvider);
      expect(state.audioDurationMs, interrupted ? 1100 : 1500);
      expect(state.hasFinalBoundary, isFalse);
      if (scenario == 'mixed') expect(state.playbackBoundaries.single.endMs, 900);
      if (interrupted) {
        expect(state.playbackBoundaries.every((b) => b.endMs <= 500), isTrue);
      }
      speaker._events.add(CompanionVoiceEvent(CompanionVoiceEventType.fallback, lastId));
      await tester.pump();
      expect(container.read(readAloudProvider).audioDurationMs, isNull);
      ctrl.stop();
      await tester.pump();
    });
  }

  group('Shared chunking parity (SpeakerOut <-> ReadAloudController)', () {
    test('SpeakerOut and ReadAloudController.prefetch produce 100% identical chunks without splitting short commas', () async {
      final samples = <String>[
        // Short opening sentence with a comma: must NOT be chopped mid-sentence in read-aloud.
        '先写出幂函数导数公式，把指数二搬到前面。',
        // Multi-sentence lecture explanation with commas and multiple periods.
        '第一段先写出已知条件和目标函数，再把边界点全部标出来。'
            '第二段把原函数拆成两个可微部分，分别求导并检查符号，不要遗漏内层导数。'
            '第三段代入临界点比较单调性变化，最后核对区间端点的取值并写出完整结论。',
        // Very long clause exceeding max(200) without full stops.
        '这是一个用于验证超长无句号文本分段一致性的连续说明，' * 12,
      ];

      expect(chunkForSpeakerOut(samples.first), [samples.first]);

      // Streaming voice-call mode still keeps fast 8-char comma splitting for low TTFA.
      final streamingChunker = SpeechChunker.forSpeakerOut(streaming: true)..add('好的，这周末北京以晴为主，周六最高二十度');
      expect(streamingChunker.take(), ['好的，这周末北京以晴为主，']);

      for (final sample in samples) {
        edgeTtsCache.clear();
        final expectedChunks = chunkForSpeakerOut(sample);
        expect(expectedChunks, isNotEmpty);

        // 1. Capture exact chunks SpeakerOut sends to CompanionSpeaker.
        final recorder = _RecordingSpeaker();
        final out = SpeakerOut(recorder);
        final done = Completer<void>();
        final sub = out.events.listen((e) {
          if (e is SpeechOutDone && !done.isCompleted) done.complete();
        });
        out
          ..add(sample)
          ..finish();
        await done.future.timeout(const Duration(seconds: 3));
        await sub.cancel();
        recorder.dispose();

        final speakerTexts = recorder.spoken.map((item) => item.text).toList();
        expect(speakerTexts, expectedChunks);

        // 2. Capture exact chunks ReadAloudController.prefetch sends to Edge TTS.
        final prefetchedTexts = <String>[];
        final container = ProviderContainer(
          overrides: [
            speechVoiceSettingsProvider.overrideWith(
              () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
            ),
            edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) async {
              return _FakeEdgeSocket(
                [_audioFrame(mp3), 'X-RequestId:1\r\nPath:turn.end\r\n\r\n'],
                onSsml: (frame) => prefetchedTexts.add(_extractSsmlText(frame)),
              );
            }),
          ],
        );
        addTearDown(container.dispose);

        await container.read(readAloudProvider.notifier).prefetch('parity-msg', sample, maxChunks: expectedChunks.length);
        expect(prefetchedTexts, expectedChunks);
        expect(prefetchedTexts, speakerTexts);

        // Every SpeakerOut chunk hits EdgeTtsCache with the exact key generated by prefetch.
        for (final chunk in speakerTexts) {
          final key = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk);
          expect(edgeTtsCache.peek(key), isNotNull, reason: 'missing cache entry for "$chunk"');
        }
      }
    });

    test('ReadAloudController.prefetch honors maxChunks and masks secrets before external synthesis', () async {
      final fourChunksText =
          '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
          '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
          '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。'
          '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏，'
          '接着列出全部驻点与不可导点并划分单调子区间，逐一判断一阶导数在每个区间内的正负号变化方向，同时结合端点函数值与变化趋势核对极值形态，'
          '把这一整段推导过程完整梳理清楚再准备衔接最后的结论验证环节，确保每步推导都严谨可靠。'
          '第三句最后把端点取值与极值放在一起核对，写出完整的最大值与最小值证明结论。';
      final allChunks = chunkForSpeakerOut(fourChunksText);
      expect(allChunks.length, greaterThanOrEqualTo(3));

      final sentSsml = <String>[];
      final speaker = _RecordingSpeaker();
      addTearDown(speaker.dispose);
      final container = ProviderContainer(
        overrides: [
          speechSpeakerProvider.overrideWithValue(speaker),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) async {
            return _FakeEdgeSocket(
              [_audioFrame(mp3), 'X-RequestId:1\r\nPath:turn.end\r\n\r\n'],
              onSsml: (frame) => sentSsml.add(_extractSsmlText(frame)),
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(readAloudProvider.notifier).prefetch('cap-msg', fourChunksText, maxChunks: 2);
      expect(sentSsml, hasLength(2));
      expect(sentSsml, allChunks.take(2).toList());

      sentSsml.clear();
      await container.read(readAloudProvider.notifier).prefetch(
        'secret-msg',
        '请使用密钥 sk-proj1234567890abcdefghij 和 ghp_abcdefghijklmnopqrstuvwxyz1234567890 连接',
      );
      expect(sentSsml, hasLength(1));
      expect(sentSsml.single, isNot(contains('1234567890abcdefghij')));
      expect(sentSsml.single, isNot(contains('abcdefghijklmnopqrstuvwxyz1234567890')));

      // Emphasis joins the first token and strips the underscores from the second.
      const markdown = '请核对 sk-**proj**1234567890abcdefghij 和 sk_live_secretvalue9876543210 后继续。';
      final ctrl = container.read(readAloudProvider.notifier);
      sentSsml.clear();
      await ctrl.prefetch('markdown', markdown);
      await ctrl.toggle('markdown', markdown);
      expect(sentSsml, [speaker.spoken.single.text]);
      expect(sentSsml.single, contains('后继续'));
      expect(sentSsml.single, isNot(contains('1234567890abcdefghij')));
      expect(sentSsml.single, isNot(contains('secretvalue9876543210')));
    });
  });

  group('CompanionSpeaker next-line prewrite and temp-file lifecycle', () {
    late Directory tempDir;
    late MethodChannel testChannel;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('companion-prewrite-');
      testChannel = MethodChannel('dsh/companion_voice_prewrite_${DateTime.now().microsecondsSinceEpoch}');
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(testChannel, null);
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> emitNative(String type, String id) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          testChannel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
          (_) {},
        );

    Future<void> waitForFilesEmpty() async {
      final sw = Stopwatch()..start();
      while (tempDir.listSync().isNotEmpty && sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('prewrites next queued clip while line 1 plays, hands off immediately, and deletes all temp files', () async {
      const text1 = '第一句预写测试';
      const text2 = '第二句预写测试';
      final bytes1 = Uint8List.fromList([...mp3, 1]);
      final bytes2 = Uint8List.fromList([...mp3, 2]);
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: text1),
        EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(bytes1, 'mp3'), boundaries: const []),
      );
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: text2),
        EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(bytes2, 'mp3'), boundaries: const []),
      );

      final played = <({String id, String path})>[];
      final line1Playing = Completer<void>();
      final line2Playing = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'play') {
          final args = call.arguments as Map;
          final id = args['id'] as String;
          final path = args['path'] as String;
          played.add((id: id, path: path));
          if (id == 'line-1' && !line1Playing.isCompleted) line1Playing.complete();
          if (id == 'line-2' && !line2Playing.isCompleted) line2Playing.complete();
          return true;
        }
        return call.method == 'ready' ? true : null;
      });

      final voice = CompanionVoice(testChannel);
      final speaker = CompanionSpeaker(
        voice,
        () => MockClient((_) async => http.Response('', 500)),
        () async => tempDir,
      );
      addTearDown(() {
        speaker.dispose();
        voice.dispose();
      });
      speaker.settings = const CompanionVoiceSettings(source: CompanionVoiceSource.edge);

      speaker.speak('line-1', text1);
      speaker.speak('line-2', text2);
      await line1Playing.future.timeout(const Duration(seconds: 2));

      // While line-1 is STILL playing (before done), line-2 must already be written to disk.
      final prewritten = File('${tempDir.path}/companion-voice-line-2.mp3');
      final sw = Stopwatch()..start();
      while (!prewritten.existsSync() && sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(prewritten.existsSync(), isTrue);
      expect(prewritten.readAsBytesSync(), bytes2);
      expect(played.map((p) => p.id), ['line-1']);

      // Finish line-1: line-2 plays using the prewritten path immediately, and line-1's file is removed.
      await emitNative('done', 'line-1');
      await line2Playing.future.timeout(const Duration(seconds: 2));
      expect(played.last.id, 'line-2');
      expect(played.last.path, prewritten.path);

      await emitNative('done', 'line-2');
      await waitForFilesEmpty();
      expect(tempDir.listSync(), isEmpty);
    });

    test('stop() and generation switch clean up prewritten files and leave zero orphan temp files', () async {
      const text1 = '首句中断测试';
      const text2 = '次句应被清理';
      const text3 = '新世代首句';
      for (final text in [text1, text2, text3]) {
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: text),
          EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'), boundaries: const []),
        );
      }

      final line1Playing = Completer<void>();
      final line3Playing = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String;
          if (id == 'line-1' && !line1Playing.isCompleted) line1Playing.complete();
          if (id == 'line-3' && !line3Playing.isCompleted) line3Playing.complete();
          return true;
        }
        return call.method == 'ready' ? true : null;
      });

      final voice = CompanionVoice(testChannel);
      final speaker = CompanionSpeaker(
        voice,
        () => MockClient((_) async => http.Response('', 500)),
        () async => tempDir,
      );
      addTearDown(() {
        speaker.dispose();
        voice.dispose();
      });
      speaker.settings = const CompanionVoiceSettings(source: CompanionVoiceSource.edge);

      speaker.speak('line-1', text1);
      speaker.speak('line-2', text2);
      await line1Playing.future.timeout(const Duration(seconds: 2));

      final prewritten = File('${tempDir.path}/companion-voice-line-2.mp3');
      final sw = Stopwatch()..start();
      while (!prewritten.existsSync() && sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(prewritten.existsSync(), isTrue);

      // Generation switch via flush=true immediately stops line-1 and purges prewritten line-2.
      speaker.speak('line-3', text3, flush: true);
      await line3Playing.future.timeout(const Duration(seconds: 2));
      final sw2 = Stopwatch()..start();
      while ((File('${tempDir.path}/companion-voice-line-1.mp3').existsSync() || prewritten.existsSync()) &&
          sw2.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(File('${tempDir.path}/companion-voice-line-1.mp3').existsSync(), isFalse);
      expect(prewritten.existsSync(), isFalse);

      // Mid-playback stop() cleans up line-3 as well.
      speaker.stop();
      await waitForFilesEmpty();
      expect(tempDir.listSync(), isEmpty);
    });

    test('playback refusal after prewrite still cleans up the prewritten temp file', () async {
      const text1 = '首句成功';
      const text2 = '次句播放失败';
      for (final text in [text1, text2]) {
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: text),
          EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'), boundaries: const []),
        );
      }

      final line1Playing = Completer<void>();
      final line2Refused = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'ready') return false; // disable phone fallback so error finishes immediately
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String;
          if (id == 'line-1') {
            if (!line1Playing.isCompleted) line1Playing.complete();
            return true;
          }
          if (id == 'line-2') {
            if (!line2Refused.isCompleted) line2Refused.complete();
            return false;
          }
        }
        return null;
      });

      final voice = CompanionVoice(testChannel);
      final speaker = CompanionSpeaker(
        voice,
        () => MockClient((_) async => http.Response('', 500)),
        () async => tempDir,
      );
      addTearDown(() {
        speaker.dispose();
        voice.dispose();
      });
      speaker.settings = const CompanionVoiceSettings(source: CompanionVoiceSource.edge);

      speaker.speak('line-1', text1);
      speaker.speak('line-2', text2);
      await line1Playing.future.timeout(const Duration(seconds: 2));

      final prewritten = File('${tempDir.path}/companion-voice-line-2.mp3');
      final sw = Stopwatch()..start();
      while (!prewritten.existsSync() && sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(prewritten.existsSync(), isTrue);

      await emitNative('done', 'line-1');
      await line2Refused.future.timeout(const Duration(seconds: 2));
      await waitForFilesEmpty();
      expect(tempDir.listSync(), isEmpty);
    });
  });

  group('Real chunk-start WordBoundary calibration (C2)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('read-aloud-calib-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> emitNative(String type, String id) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
          (_) {},
        );

    test('cached chunks wait for native start and the same player fires the circle at 630ms, never 330ms', () async {
      var now = DateTime.utc(2027, 1, 1, 12, 0, 0);
      await withClock(Clock(() => now), () async {
        const chunk1 =
            '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
            '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
            '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。';
        const chunk2 =
            '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏，'
            '接着列出全部驻点与不可导点并划分单调子区间，逐一判断一阶导数在每个区间内的正负号变化方向，同时结合端点函数值与变化趋势核对极值形态，'
            '把这一整段推导过程完整梳理清楚再准备衔接最后的结论验证环节，确保每步推导都严谨可靠。';
        const chunk3 = '第三句最后代入切点坐标核验最终斜率结论。';
        const fullText = '$chunk1$chunk2$chunk3';
        expect(chunkForSpeakerOut(fullText), [chunk1, chunk2, chunk3]);

        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [
              EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '第二句'),
              EdgeWordBoundary(offsetMs: 250, durationMs: 300, text: '负号'),
            ],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk3),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第三句')],
          ),
        );

        final playedIds = <String>[];
        final chunk1Ready = Completer<String>();
        final chunk2Ready = Completer<String>();
        final chunk3Ready = Completer<String>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'play') {
            final id = (call.arguments as Map)['id'] as String;
            playedIds.add(id);
            if (playedIds.length == 1 && !chunk1Ready.isCompleted) chunk1Ready.complete(id);
            if (playedIds.length == 2 && !chunk2Ready.isCompleted) chunk2Ready.complete(id);
            if (playedIds.length == 3 && !chunk3Ready.isCompleted) chunk3Ready.complete(id);
            return true;
          }
          return switch (call.method) {
            'ready' || 'speak' => true,
            _ => null,
          };
        });

        final container = ProviderContainer(
          overrides: [
            companionVoiceClientProvider.overrideWithValue(
              () => MockClient((_) async => throw StateError('unexpected HTTP')),
            ),
            companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
            speechVoiceSettingsProvider.overrideWith(
              () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(readAloudProvider.notifier);
        await ctrl.toggle('calib-step', fullText);

        // All three files are warm, but only the first native start is known.
        final id1 = await chunk1Ready.future.timeout(const Duration(seconds: 2));
        await emitNative('start', id1);
        await Future<void>.delayed(Duration.zero);

        const cue = EduBoardCue(id: 'c_neg', kind: EduCueKind.circle, stepId: 's1', word: '负号');
        final step = const EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.derivation,
          title: '核对负号',
          body: '一二三四五六七八九十甲乙丙丁',
          say: fullText,
          cues: [cue],
        );
        final player = EduBoardPlayer(
          doc: EduBoardDoc(
            id: 'calib-board',
            title: '校准',
            columns: [EduBoardColumn(id: 'c1', title: '列', steps: [step])],
            steps: [step],
          ),
        );
        player.start(nowMs: 0);
        player.onVoiceStarted('s1', nowMs: 0);
        final first = container.read(readAloudProvider);
        expect(first.activeBoundaries, const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')]);
        expect(first.boundariesComplete, isFalse);
        expect(
          player.onWordBoundaries('s1', first.activeBoundaries, boundariesComplete: first.boundariesComplete),
          isEmpty,
        );

        // t = 200ms: chunk 1 ends.
        now = now.add(const Duration(milliseconds: 200));
        await emitNative('done', id1);
        final id2 = await chunk2Ready.future.timeout(const Duration(seconds: 2));

        // The old estimate (200 + 250 - 120) would permanently consume the cue in this gap.
        now = now.add(const Duration(milliseconds: 130));
        expect(player.tick(330), isEmpty);
        expect(player.emittedCueIds, isEmpty);
        now = now.add(const Duration(milliseconds: 170));
        await emitNative('start', id2);
        await Future<void>.delayed(Duration.zero);

        final calibrated = container.read(readAloudProvider);
        expect(calibrated.activeBoundaries, const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
          EdgeWordBoundary(offsetMs: 500, durationMs: 250, text: '第二句'),
          EdgeWordBoundary(offsetMs: 750, durationMs: 300, text: '负号'),
        ]);
        expect(calibrated.boundariesComplete, isFalse);
        expect(
          player.onWordBoundaries(
            's1',
            calibrated.activeBoundaries,
            elapsedMs: calibrated.elapsedMs,
            nowMs: 500,
            boundariesComplete: calibrated.boundariesComplete,
          ),
          isEmpty,
        );
        expect(player.tick(629), isEmpty);
        final cueEffects = player.tick(630);
        expect(cueEffects, hasLength(1));
        expect((cueEffects.single as EduPlayerCueEffect).cue.id, 'c_neg');
        expect((cueEffects.single as EduPlayerCueEffect).triggerMs, 630);

        now = now.add(const Duration(milliseconds: 550));
        await emitNative('done', id2);
        final id3 = await chunk3Ready.future.timeout(const Duration(seconds: 2));
        now = now.add(const Duration(milliseconds: 100));
        await emitNative('start', id3);
        await Future<void>.delayed(Duration.zero);
        final complete = container.read(readAloudProvider);
        expect(complete.boundariesComplete, isTrue);
        expect(complete.activeBoundaries, [
          ...calibrated.activeBoundaries,
          const EdgeWordBoundary(offsetMs: 1150, durationMs: 200, text: '第三句'),
        ]);
        ctrl.stop();
      });
    });

    test('chunk 2 403-cooldown fallback to system TTS never merges late-arriving Edge prefetch boundaries', () async {
      const chunk1 =
          '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
          '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
          '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。';
      const chunk2 = '第二句仔细检查求导过程中的负号变化，并把各项符号核对清楚。';
      const fullText = '$chunk1$chunk2';
      expect(chunkForSpeakerOut(fullText), [chunk1, chunk2]);

      // Warm chunk 1 so chunk 1 plays via Edge TTS with real WordBoundary timings.
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')],
        ),
      );

      // Trip the Edge TTS 403 circuit breaker so chunk 2 fails fast and falls back to system TTS.
      final now = DateTime.utc(2027, 1, 1, 12, 30, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      await expectLater(
        fetchEdgeTtsWithTimings(
          '触发冷却',
          useCache: false,
          connect: (_, _) async => throw const EdgeTtsHttpException(403, 'Forbidden'),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      final playedChunk1 = Completer<String>();
      final spokenChunk2 = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String;
          if (!playedChunk1.isCompleted) playedChunk1.complete(id);
          return true;
        }
        if (call.method == 'speak') {
          final id = (call.arguments as Map)['id'] as String;
          if (!spokenChunk2.isCompleted) spokenChunk2.complete(id);
          return true;
        }
        return call.method == 'ready' ? true : null;
      });

      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      await ctrl.toggle('r2-403-fallback', fullText);

      // Chunk 1 plays via Edge TTS -> activeBoundaries contains chunk 1's boundary; chunk 2 still unresolved.
      final id1 = await playedChunk1.future.timeout(const Duration(seconds: 2));
      await emitNative('start', id1);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).activeBoundaries, const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
      ]);
      expect(container.read(readAloudProvider).boundariesComplete, isFalse);

      // Chunk 1 finishes; chunk 2 hits 403 cooldown -> CompanionSpeaker emits fallback and speaks via system TTS.
      await emitNative('done', id1);
      final id2 = await spokenChunk2.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).boundariesComplete, isFalse);
      await emitNative('start', id2);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).boundariesComplete, isTrue);

      // Late-arriving prefetch for chunk 2 now writes Edge boundaries into edgeTtsCache.
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
          boundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '第二句'),
            EdgeWordBoundary(offsetMs: 250, durationMs: 300, text: '负号'),
          ],
        ),
      );

      // Advance across several 50ms ticker cycles: chunk 2's Edge boundaries MUST NEVER be merged.
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
      expect(container.read(readAloudProvider).boundariesComplete, isTrue);
      expect(container.read(readAloudProvider).activeBoundaries, const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
      ]);

      ctrl.stop();
    });

    test('pre-cached chunk 2 falls back without publishing Edge timings and chunk 3 re-anchors cleanly', () async {
      var now = DateTime.utc(2027, 1, 1, 13, 0, 0);
      await withClock(Clock(() => now), () async {
        const chunk1 =
            '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
            '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
            '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。';
        const chunk2 =
            '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏，'
            '接着列出全部驻点与不可导点并划分单调子区间，逐一判断一阶导数在每个区间内的正负号变化方向，同时结合端点函数值与变化趋势核对极值形态，'
            '把这一整段推导过程完整梳理清楚再准备衔接最后的结论验证环节，确保每步推导都严谨可靠。';
        const chunk3 = '第三句最后代入切点坐标核验最终斜率结论。';
        const fullText = '$chunk1$chunk2$chunk3';
        expect(chunkForSpeakerOut(fullText), [chunk1, chunk2, chunk3]);

        // All 3 chunks are already in edgeTtsCache before playback begins.
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [
              EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '第二句'),
              EdgeWordBoundary(offsetMs: 250, durationMs: 300, text: '负号'),
            ],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk3),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第三句')],
          ),
        );

        var playCount = 0;
        final play1 = Completer<String>();
        final fallbackSpeak2 = Completer<String>();
        final play3 = Completer<String>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'play') {
            final id = (call.arguments as Map)['id'] as String;
            playCount++;
            if (playCount == 1) {
              if (!play1.isCompleted) play1.complete(id);
              return true;
            }
            if (playCount == 2) {
              // Simulate native MP3 play refusal on chunk 2 -> forces CompanionSpeaker fallback to system TTS.
              return false;
            }
            if (playCount == 3) {
              if (!play3.isCompleted) play3.complete(id);
              return true;
            }
          }
          if (call.method == 'speak') {
            final id = (call.arguments as Map)['id'] as String;
            if (!fallbackSpeak2.isCompleted) fallbackSpeak2.complete(id);
            return true;
          }
          return call.method == 'ready' ? true : null;
        });

        final container = ProviderContainer(
          overrides: [
            companionVoiceClientProvider.overrideWithValue(
              () => MockClient((_) async => throw StateError('unexpected HTTP')),
            ),
            companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
            speechVoiceSettingsProvider.overrideWith(
              () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(readAloudProvider.notifier);
        await ctrl.toggle('r2-precached-fallback', fullText);

        // Neither the refused clip nor the following clip has started yet.
        final id1 = await play1.future.timeout(const Duration(seconds: 2));
        await emitNative('start', id1);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(readAloudProvider).activeBoundaries, hasLength(1));
        expect(container.read(readAloudProvider).boundariesComplete, isFalse);

        // Chunk 1 ends -> chunk 2 play fails -> fallback emitted BEFORE native start!
        now = now.add(const Duration(milliseconds: 200));
        await emitNative('done', id1);
        final id2 = await fallbackSpeak2.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);

        // Refusal cannot expose the cached Edge timings for either remaining chunk.
        expect(container.read(readAloudProvider).activeBoundaries, const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
        ]);
        expect(container.read(readAloudProvider).boundariesComplete, isFalse);

        // System TTS plays chunk 2; boundaries remain strictly chunk 1 only.
        now = now.add(const Duration(milliseconds: 100));
        await emitNative('start', id2);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(container.read(readAloudProvider).activeBoundaries, const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
        ]);

        // Chunk 2 finishes and chunk 3 recovers on Edge TTS at t = 1800ms -> anchored cleanly at 1800ms!
        now = now.add(const Duration(milliseconds: 1400));
        await emitNative('done', id2);
        final id3 = await play3.future.timeout(const Duration(seconds: 2));
        now = now.add(const Duration(milliseconds: 100));
        await emitNative('start', id3);
        await Future<void>.delayed(Duration.zero);

        expect(container.read(readAloudProvider).activeBoundaries, const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
          EdgeWordBoundary(offsetMs: 1800, durationMs: 200, text: '第三句'),
        ]);
        expect(container.read(readAloudProvider).boundariesComplete, isTrue);

        ctrl.stop();
      });
    });

    test('chunk 2 fallback error without start still completes boundaries when chunk 3 recovers on Edge', () async {
      var now = DateTime.utc(2027, 1, 1, 13, 30, 0);
      await withClock(Clock(() => now), () async {
        const chunk1 =
            '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
            '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
            '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。';
        const chunk2 =
            '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏，'
            '接着列出全部驻点与不可导点并划分单调子区间，逐一判断一阶导数在每个区间内的正负号变化方向，同时结合端点函数值与变化趋势核对极值形态，'
            '把这一整段推导过程完整梳理清楚再准备衔接最后的结论验证环节，确保每步推导都严谨可靠。';
        const chunk3 = '第三句最后代入切点坐标核验最终斜率结论。';
        const fullText = '$chunk1$chunk2$chunk3';
        expect(chunkForSpeakerOut(fullText), [chunk1, chunk2, chunk3]);

        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '负号')],
          ),
        );
        edgeTtsCache.put(
          EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk3),
          EdgeTtsSynthesisResult(
            audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
            boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第三句')],
          ),
        );

        var playCount = 0;
        final play1 = Completer<String>();
        final play3 = Completer<String>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'play') {
            final id = (call.arguments as Map)['id'] as String;
            playCount++;
            if (playCount == 1) {
              if (!play1.isCompleted) play1.complete(id);
              return true;
            }
            if (playCount == 2) {
              // Chunk 2 MP3 playback fails -> triggers system fallback.
              return false;
            }
            if (playCount == 3) {
              if (!play3.isCompleted) play3.complete(id);
              return true;
            }
          }
          if (call.method == 'speak') {
            // System fallback ALSO fails before emitting start -> CompanionSpeaker emits error for chunk 2.
            return false;
          }
          return call.method == 'ready' ? true : null;
        });

        final container = ProviderContainer(
          overrides: [
            companionVoiceClientProvider.overrideWithValue(
              () => MockClient((_) async => throw StateError('unexpected HTTP')),
            ),
            companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
            speechVoiceSettingsProvider.overrideWith(
              () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(readAloudProvider.notifier);
        await ctrl.toggle('r2-fallback-error-recovery', fullText);

        final id1 = await play1.future.timeout(const Duration(seconds: 2));
        await emitNative('start', id1);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(readAloudProvider).boundariesComplete, isFalse);

        // Chunk 1 ends -> chunk 2 play fails -> system speak returns false (error without start)
        // -> chunk 3 starts via Edge at t = 900ms.
        now = now.add(const Duration(milliseconds: 900));
        await emitNative('done', id1);
        final id3 = await play3.future.timeout(const Duration(seconds: 2));
        // Before chunk 3 starts, boundariesComplete must still be false so chunk 3's Edge boundaries aren't skipped.
        expect(container.read(readAloudProvider).boundariesComplete, isFalse);

        await emitNative('start', id3);
        await Future<void>.delayed(Duration.zero);

        // Chunk 2 settled without start, while chunks 1 & 3 keep their exact Edge timings and boundariesComplete=true!
        expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
        expect(container.read(readAloudProvider).activeBoundaries, const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
          EdgeWordBoundary(offsetMs: 900, durationMs: 200, text: '第三句'),
        ]);
        expect(container.read(readAloudProvider).boundariesComplete, isTrue);

        ctrl.stop();
      });
    });
  });
}
