import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'speech_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpeakerOut', () {
    test('a settings preview retires an Edge read still loading without completing the lecture', () async {
      SharedPreferences.setMockInitialValues({});
      resetEdgeTtsCircuitBreaker();
      edgeTtsCache.clear();
      addTearDown(edgeTtsCache.clear);
      final folder = await Directory.systemTemp.createTemp('speech-preview-');
      addTearDown(() => folder.delete(recursive: true));
      final native = _PreviewVoice();
      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_EdgeSettings.new),
          companionVoiceProvider.overrideWithValue(native),
          companionVoiceFolderProvider.overrideWithValue(() async => folder),
        ],
      );
      addTearDown(container.dispose);
      final reader = container.read(readAloudProvider.notifier);
      final speaker = container.read(speechSpeakerProvider);
      const settings = CompanionVoiceSettings(source: CompanionVoiceSource.edge);
      const lesson = '还在下载的讲解';
      const sample = '试听新声音';
      String key(String text) => EdgeTtsCache.keyFor(voice: settings.edgeVoice, rate: '+0%', text: text);
      final pending = Completer<EdgeTtsSynthesisResult>();
      final clip = EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(Uint8List(8), 'mp3'), boundaries: const []);
      unawaited(edgeTtsCache.trackInFlight(key(lesson), pending.future));
      edgeTtsCache.put(key(sample), clip);

      await reader.toggle('step-1', lesson);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.loading);
      expect(native.played, isEmpty);
      expect(await speaker.preview(settings, sample), isNull);
      await pumpEventQueue();
      final state = container.read(readAloudProvider);
      expect(state.phase, ReadAloudPhase.idle);
      expect(state.id, isNull);
      expect(state.completedId, isNull);
      expect(native.played.single, startsWith('preview-'));

      final stops = native.stops;
      pending.complete(clip);
      await pumpEventQueue();
      reader.stop();
      expect(native.stops, stops, reason: 'the old reader no longer owns the preview');
      expect(native.played, hasLength(1));
    });

    test('the first flush retires pending lines and late callbacks cannot interrupt the new owner', () async {
      final speaker = _SharedSpeaker();
      addTearDown(speaker.output.close);
      final playing = <bool>[];
      final first = SpeakerOut(speaker, onPlaying: playing.add);
      final oldEvents = first.events.toList();
      first
        ..add('这' * 900)
        ..finish();
      final pending = speaker.ids.toList();
      expect(pending, hasLength(3), reason: 'two more pieces are held back');

      final next = SpeakerOut(speaker);
      final newEvents = next.events.toList();
      next.add('新');
      expect(first.ended, isFalse, reason: 'a buffered fragment has not taken playback yet');
      next.finish();
      expect(first.ended, isTrue);
      expect((await oldEvents).single, isA<SpeechOutDone>().having((e) => e.natural, 'natural', false));
      expect(speaker.flushes, [true, false, false, true]);

      final active = speaker.ids.last;
      speaker.emit(CompanionVoiceEventType.start, active);
      for (final id in pending) {
        speaker.emit(CompanionVoiceEventType.start, id);
        speaker.emit(CompanionVoiceEventType.done, id);
      }
      await Future<void>.delayed(Duration.zero);
      first.stop();
      expect(speaker.stopCount, 0);
      expect(speaker.ids, hasLength(4));
      expect(first.heard, isEmpty);
      expect(playing, [false]);
      expect(next.ended, isFalse);
      speaker.emit(CompanionVoiceEventType.done, active);
      final events = await newEvents;
      expect(events.first, isA<SpeechOutStarted>());
      expect(events.last, isA<SpeechOutDone>().having((e) => e.natural, 'natural', true));
      expect(next.heard, '新');
    });

    test('only the active owner of the same speaker can stop it', () async {
      final speaker = _SharedSpeaker();
      final other = _SharedSpeaker();
      addTearDown(speaker.output.close);
      addTearDown(other.output.close);
      final playing = <bool>[];
      final first = SpeakerOut(speaker, onPlaying: playing.add, streaming: true)..add('第一段已经在播放了。');
      speaker.emit(CompanionVoiceEventType.start, speaker.ids.single);
      await Future<void>.delayed(Duration.zero);
      final separate = SpeakerOut(other, streaming: true)..add('另一台设备也在播放。');
      SpeakerOut(speaker, streaming: true).finish();
      expect(first.ended, isFalse);

      final next = SpeakerOut(speaker, streaming: true)..add('新的通话开始播放了。');
      expect(playing, [true, false]);
      expect(first.ended, isTrue);
      expect(separate.ended, isFalse);
      first.stop();
      expect(speaker.stopCount, 0);
      next.stop();
      expect(speaker.stopCount, 1);
      expect(other.stopCount, 0);
      separate.stop();
      expect(other.stopCount, 1);
    });
  });

  group('speakable', () {
    test('drops code, tables, images and link addresses; keeps the words', () {
      const reply = '''
## 结果

先看**重点**：[文档](https://example.com/doc) 写得很清楚。

```dart
print('不读');
```

| 列 | 值 |
| --- | --- |
| a | 1 |

![图](x.png)
- 第一条
- 第二条 `inline` 也读
''';
      final text = speakable(reply);
      expect(text, contains('结果'));
      expect(text, contains('先看重点：文档 写得很清楚。'));
      expect(text, contains('第一条'));
      expect(text, contains('第二条 inline 也读'));
      expect(text, isNot(contains('print')));
      expect(text, isNot(contains('|')));
      expect(text, isNot(contains('example.com')));
      expect(text, isNot(contains('**')));
      expect(text, isNot(contains('#')));
    });

    test('nothing readable is empty', () => expect(speakable('```\ncode\n```'), isEmpty));
  });

  group('SpeechChunker', () {
    test('the first piece is short; later ones are grouped', () {
      final chunker = SpeechChunker(first: 3, target: 20, max: 60);
      chunker.add('好的。我来看看今天的天气情况。北京晴，');
      final now = chunker.take();
      expect(now, ['好的。']);
      chunker.add('最高二十度。上海有雨，记得带伞。');
      final rest = [...now.skip(1), ...chunker.take(final_: true)];
      expect(rest.join(), '我来看看今天的天气情况。北京晴，最高二十度。上海有雨，记得带伞。');
      for (final piece in rest.take(rest.length - 1)) {
        expect(piece.length, greaterThanOrEqualTo(12));
      }
    });

    test('waits for a sentence end while text is still coming', () {
      final chunker = SpeechChunker(first: 4);
      chunker.add('今天天气');
      expect(chunker.take(), isEmpty);
      chunker.add('很好。');
      expect(chunker.take(), ['今天天气很好。']);
    });

    test('a very long sentence is cut at a pause before max', () {
      final chunker = SpeechChunker(first: 4, max: 20);
      chunker.add('这是一个非常非常长的句子，里面没有句号一直说下去一直说下去');
      final pieces = chunker.take();
      expect(pieces.first, endsWith('，'));
      expect(pieces.first.length, lessThanOrEqualTo(20));
    });

    test('the first piece goes at a comma once long enough; later ones wait for a sentence', () {
      final chunker = SpeechChunker(first: 8, target: 20, max: 60);
      chunker.add('好的，这周末北京以晴为主，周六最高二十度');
      // 「好的，」 is too short to go alone; the next comma is far enough.
      expect(chunker.take(), ['好的，这周末北京以晴为主，']);
      chunker.add('，周日有小雨。');
      // Later pieces stop at sentence ends only.
      expect(chunker.take(), isEmpty);
      expect(chunker.take(final_: true), ['周六最高二十度，周日有小雨。']);
    });

    test('a number or a time is not a pause', () {
      final chunker = SpeechChunker(first: 4);
      chunker.add('门票是1,000元，3:30开门');
      expect(chunker.take(), ['门票是1,000元，']);
    });

    test('pieces with no letters or digits are dropped', () {
      final chunker = SpeechChunker(first: 1);
      chunker.add('……\n好。');
      expect(chunker.take(final_: true), ['好。']);
    });

    test('forSpeakerOut scopes single-clip <=160 chars to preferSingleClip while keeping chat chunking fast', () {
      const boardStep =
          '第一步先写出目标函数的定义域与区间端点。'
          '第二步对原函数按幂函数与链式求导法则展开，注意负号不要遗漏。'
          '第三步把驻点代入检验单调性并写出最终结论。';
      expect(boardStep.length, inInclusiveRange(50, 150));
      // Default non-board read-aloud (chat / tavern / non-EDU) keeps first: 24, target: 60 for low TTFA.
      final defaultChunks = chunkForSpeakerOut(boardStep);
      expect(defaultChunks.length, greaterThan(1));
      expect(defaultChunks.first.length, lessThan(80));
      expect(defaultChunks.join(), boardStep);

      // Board playback (preferSingleClip: true) keeps <=160 char steps as one single clip.
      expect(chunkForSpeakerOut(boardStep, preferSingleClip: true), [boardStep]);

      // Board steps longer than 160 chars fall back to normal first: 24 / target: 60 chunks (safe for 0.75x watchdog).
      const longStep =
          '第一步先完整写出目标函数的定义域与全部边界条件，确认端点连续性与参数取值范围，确保推导起点清晰无误。'
          '第二步按复合函数链式法则展开求导，逐项核对正负号并化简分子分母的公共因子，避免漏掉内层导数。'
          '第三步列出全部驻点与不可导点并划分单调子区间，逐一比较一阶导数符号变化与单调趋势。'
          '第四步将驻点与端点取值代入原式比较大小，写出完整的极值与最值证明结论。';
      expect(longStep.length, greaterThan(160));
      final longChunks = chunkForSpeakerOut(longStep, preferSingleClip: true);
      expect(longChunks.length, greaterThanOrEqualTo(2));
      expect(longChunks.first, endsWith('。'));
      expect(longChunks.first.length, lessThan(100));
      expect(longChunks.every((c) => c.length <= 200), isTrue);
      expect(longChunks.join(), longStep);
    });

    test('forSpeakerOut(streaming: true) preserves fast first:8 comma splitting for voice calls', () {
      final streaming = SpeechChunker.forSpeakerOut(streaming: true);
      expect(streaming.first, 8);
      expect(streaming.splitFirstOnPause, isTrue);
      streaming.add('好的，这周末北京以晴为主，周六最高二十度');
      expect(streaming.take(), ['好的，这周末北京以晴为主，']);
    });
  });

  group('DeepSeekOut', () {
    test('pending diagnostic persistence never reorders synthesis requests', () async {
      const channel = MethodChannel('dsh/diagnostics');
      final writes = Completer<void>();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => writes.future);
      addTearDown(() {
        if (!writes.isCompleted) writes.complete();
        messenger.setMockMethodCallHandler(channel, null);
      });
      final audio = FakeAudio();
      final speech = FakeDeepSeek();
      final out = DeepSeekOut(() async => speech, audio, call: true);
      out.add('今天北京是晴天。最高气温二十度，适合出门散步。');
      out.finish();
      await pumpEventQueue();
      expect(speech.asked, ['今天北京是晴天。', '最高气温二十度，适合出门散步。']);
      expect(writes.isCompleted, false);
      expect(audio.calls, ['open:${out.id}:call=true', 'end:${out.id}']);
      out.stop();
    });
    test('streams every piece, in order, into one native stream, then ends it', () async {
      final audio = FakeAudio();
      final speech = FakeDeepSeek();
      final out = DeepSeekOut(() async => speech, audio, call: true);
      final events = <SpeechOutEvent>[];
      out.events.listen(events.add);
      out.add('今天北京是晴天。最高气温二十度，');
      out.add('适合出门散步。');
      out.finish();
      await pumpEventQueue();
      expect(speech.asked.first, '今天北京是晴天。');
      expect(speech.asked, ['今天北京是晴天。', '最高气温二十度，适合出门散步。']);
      final id = out.id;
      expect(audio.calls, ['open:$id:call=true', 'end:$id']);
      final played = String.fromCharCodes([
        for (var i = 0; i + 1 < audio.written[id]!.length; i += 2)
          audio.written[id]![i] | (audio.written[id]![i + 1] << 8),
      ]);
      expect(played, speech.asked.join());
      audio.emit(PlayEvent(id, PlayPhase.start));
      audio.emit(PlayEvent(id, PlayPhase.done));
      await pumpEventQueue();
      expect(events.first, isA<SpeechOutStarted>());
      expect(events.last, isA<SpeechOutDone>());
      expect(out.ended, isTrue);
    });

    test('a native stop is terminal but cannot be used as natural completion', () async {
      final audio = FakeAudio();
      final out = DeepSeekOut(() async => FakeDeepSeek(), audio);
      final last = out.events.last;
      out
        ..add('读到一半被打断。')
        ..finish();
      await pumpEventQueue();
      audio.emit(PlayEvent(out.id, PlayPhase.start));
      audio.emit(PlayEvent(out.id, PlayPhase.stopped));
      expect((await last as SpeechOutDone).natural, isFalse);
    });

    test('what was heard follows playback: whole pieces, then the share of the one playing', () async {
      final audio = FakeAudio();
      final out = DeepSeekOut(() async => _Seconds(), audio, call: true, levels: true);
      out
        ..add('第一句话说完了。')
        ..add('第二句也很长很长。')
        ..finish();
      await pumpEventQueue();
      expect(out.heard, '');
      // Each piece is 80 ms of audio here; each level tick is 40 ms heard.
      audio.emit(PlayLevel(out.id, 0.5));
      expect(out.heard, '第一句话');
      audio.emit(PlayLevel(out.id, 0.5));
      expect(out.heard, '第一句话说完了。');
      audio.emit(PlayLevel(out.id, 0.5));
      expect(out.heard, '第一句话说完了。第二句也');
      audio.emit(PlayEvent(out.id, PlayPhase.done));
      expect(out.heard, '第一句话说完了。第二句也很长很长。');
    });

    test('nobody to pay: fails before any sound', () async {
      final audio = FakeAudio();
      final out = DeepSeekOut(() async => null, audio);
      final events = <SpeechOutEvent>[];
      out.events.listen(events.add);
      out
        ..add('你好。')
        ..finish();
      await pumpEventQueue();
      expect(events.single, isA<SpeechOutFailed>());
      final error = (events.single as SpeechOutFailed).error;
      expect(error, isA<DeepSeekSpeechError>());
      expect((error as DeepSeekSpeechError).failure, DeepSeekSpeechFailure.noCredential);
      expect(audio.calls, isEmpty);
    });

    test('stop silences it and asks for nothing more', () async {
      final audio = FakeAudio();
      final speech = FakeDeepSeek();
      final out = DeepSeekOut(() async => speech, audio);
      final done = Completer<void>();
      out.events.listen((e) {
        if (e is SpeechOutDone) done.complete();
      });
      out.add('第一句已经够长了。');
      await pumpEventQueue();
      out.stop();
      out.add('第二句很长很长很长很长很长很长很长很长很长很长很长很长很长。');
      out.finish();
      await done.future;
      await pumpEventQueue();
      expect(audio.calls, contains('stop'));
      expect(speech.asked, ['第一句已经够长了。']);
    });
  });

  group('SpeakerOut chunk fallback settlement', () {
    test('emits settled SpeechOutChunkFallback when a chunk errors or completes without starting', () async {
      final speaker = _SharedSpeaker();
      addTearDown(speaker.output.close);
      final out = SpeakerOut(speaker);
      final events = <SpeechOutEvent>[];
      out.events.listen(events.add);

      out
        ..add(
          '第一句先完整写出目标函数、定义域与全部边界条件。'
          '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏。'
          '第三句最后代入切点坐标核验最终斜率结论。',
        )
        ..finish();
      await pumpEventQueue();
      expect(speaker.ids, hasLength(3));

      // Chunk 0 starts and finishes normally (never settled-fallback).
      speaker.emit(CompanionVoiceEventType.start, speaker.ids[0]);
      speaker.emit(CompanionVoiceEventType.done, speaker.ids[0]);
      // Chunk 1 falls back then errors before emitting any native start -> settled=true.
      speaker.emit(CompanionVoiceEventType.fallback, speaker.ids[1]);
      speaker.emit(CompanionVoiceEventType.error, speaker.ids[1]);
      // Chunk 2 recovers and plays normally.
      speaker.emit(CompanionVoiceEventType.start, speaker.ids[2]);
      speaker.emit(CompanionVoiceEventType.done, speaker.ids[2]);
      await pumpEventQueue();

      final fallbacks = events.whereType<SpeechOutChunkFallback>().toList();
      expect(fallbacks, hasLength(2));
      expect(fallbacks[0].chunkIndex, 1);
      expect(fallbacks[0].settled, isFalse);
      expect(fallbacks[1].chunkIndex, 1);
      expect(fallbacks[1].settled, isTrue);

      final starts = events.whereType<SpeechOutChunkStarted>().toList();
      expect(starts.map((e) => (e.chunkIndex, e.fallback)), [(0, false), (2, false)]);
      expect((events.last as SpeechOutDone).natural, isFalse);
    });
  });
}

/// Every piece is 80 ms of 24 kHz PCM.
class _Seconds implements DeepSeekSpeech {
  @override
  DeepSeekSpeechRoute get route => DeepSeekSpeechRoute.apiKey;

  @override
  Stream<Uint8List> synthesize(String text, {String voice = 'stella'}) async* {
    yield Uint8List(deepSeekTtsRate * 2 * 80 ~/ 1000);
  }

  @override
  Future<String> transcribe(Uint8List wav) async => '';

  @override
  void close() {}
}

class _EdgeSettings extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() => const CompanionVoiceSettings(source: CompanionVoiceSource.edge);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _PreviewVoice extends Fake implements CompanionVoice {
  final played = <String>[];
  int stops = 0;

  @override
  Stream<CompanionVoiceEvent> get events => const Stream.empty();

  @override
  Future<bool> ready({String language = 'zh-CN'}) async => true;

  @override
  Future<bool> play(String id, String path) async {
    played.add(id);
    return true;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

class _SharedSpeaker extends Fake implements CompanionSpeaker {
  final output = StreamController<CompanionVoiceEvent>.broadcast();
  final ids = <String>[];
  final flushes = <bool>[];
  int stopCount = 0;

  @override
  Stream<CompanionVoiceEvent> get events => output.stream;

  @override
  void speak(String id, String text, {bool flush = false}) {
    ids.add(id);
    flushes.add(flush);
  }

  @override
  void stop() => stopCount++;

  void emit(CompanionVoiceEventType type, String id) => output.add(CompanionVoiceEvent(type, id));
}
