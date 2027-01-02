// Verifies native offline TTS word-boundary progress (SpeakerOut.wordProgress)
// and audio playback position/duration reporting (SpeakerOut & DeepSeekOut
// playbackPosition), including stop/restart reset, stale callback suppression,
// and non-breaking SpeechOutProgress extension compatibility.

import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/deepseek_speech.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:flutter_test/flutter_test.dart';

import 'speech_fakes.dart';

class _FakeSpeaker implements CompanionSpeaker {
  final _events = StreamController<CompanionVoiceEvent>.broadcast(sync: true);
  final _stops = StreamController<void>.broadcast(sync: true);
  final spoken = <(String id, String text)>[];
  int stopCount = 0;

  @override
  double speechRate = CompanionVoice.rate;

  @override
  String? lastError;

  @override
  Stream<CompanionVoiceEvent> get events => _events.stream;

  @override
  Stream<void> get stops => _stops.stream;

  @override
  set settings(CompanionVoiceSettings next) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Future<bool> warmPhone() async => true;

  @override
  void speak(String id, String text, {bool flush = false}) {
    spoken.add((id, text));
  }

  @override
  void stop() {
    stopCount++;
    if (!_stops.isClosed) _stops.add(null);
  }

  @override
  Future<String?> preview(CompanionVoiceSettings next, String text) async => null;

  void emit(CompanionVoiceEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  @override
  void dispose() {
    unawaited(_events.close());
    unawaited(_stops.close());
  }
}

/// Yields [msPerPiece] milliseconds of 24 kHz mono PCM16 per synthesized piece.
class _FixedDurationDeepSeek implements DeepSeekSpeech {
  _FixedDurationDeepSeek({this.msPerPiece = 80, this.chunksPerPiece = 1});

  final int msPerPiece;
  final int chunksPerPiece;
  final chunkGates = <Completer<void>>[];

  @override
  DeepSeekSpeechRoute get route => DeepSeekSpeechRoute.apiKey;

  @override
  Stream<Uint8List> synthesize(String text, {String voice = 'stella'}) async* {
    final totalBytes = deepSeekTtsRate * 2 * msPerPiece ~/ 1000;
    final perChunk = (totalBytes ~/ chunksPerPiece) & ~1;
    for (var i = 0; i < chunksPerPiece; i++) {
      if (i > 0) {
        final gate = Completer<void>();
        chunkGates.add(gate);
        await gate.future;
      }
      final size = i == chunksPerPiece - 1 ? totalBytes - perChunk * i : perChunk;
      yield Uint8List(size);
    }
  }

  @override
  Future<String> transcribe(Uint8List wav) async => '';

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpeechOutProgress non-breaking interface', () {
    test('minimal SpeechOut implementations compile unchanged and return null streams', () {
      final SpeechOut fake = FakeOut();
      expect(fake.wordProgress, isNull);
      expect(fake.playbackPosition, isNull);
    });

    test('SpeakerOut and DeepSeekOut expose expected progress streams via SpeechOut', () {
      final speaker = _FakeSpeaker();
      final audio = FakeAudio();
      final SpeechOut speakerOut = SpeakerOut(speaker);
      final SpeechOut deepSeekOut = DeepSeekOut(() async => FakeDeepSeek(), audio);
      addTearDown(() {
        speakerOut.stop();
        deepSeekOut.stop();
        speaker.dispose();
      });

      expect(speakerOut.wordProgress, isNotNull);
      expect(speakerOut.playbackPosition, isNotNull);
      expect(deepSeekOut.wordProgress, isNull);
      expect(deepSeekOut.playbackPosition, isNotNull);
    });

    test('value equality and toString hold for SpeechWordProgress and SpeechPlaybackPosition', () {
      const a = SpeechWordProgress(text: '先求导', start: 0, end: 3, word: '先求导', elapsedMs: 120);
      const b = SpeechWordProgress(text: '先求导', start: 0, end: 3, word: '先求导', elapsedMs: 120);
      const c = SpeechWordProgress(text: '先求导', start: 1, end: 3, word: '求导', elapsedMs: 180);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('先求导'));

      const p1 = SpeechPlaybackPosition(positionMs: 200, durationMs: 1000);
      const p2 = SpeechPlaybackPosition(positionMs: 200, durationMs: 1000);
      const p3 = SpeechPlaybackPosition(positionMs: 200);
      expect(p1, equals(p2));
      expect(p1.hashCode, equals(p2.hashCode));
      expect(p1, isNot(equals(p3)));
      expect(p3.toString(), contains('?ms'));
    });
  });

  group('SpeakerOut native word progress', () {
    testWidgets('emits monotonic word progress across ranges and chunked lines, clamping bad bounds', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker, streaming: true);
      final words = <SpeechWordProgress>[];
      final events = <SpeechOutEvent>[];
      var wordClosed = false;

      out.wordProgress.listen(words.add, onDone: () => wordClosed = true);
      out.events.listen(events.add);

      out
        ..add('第一句话足够长了先求导。')
        ..add('第二句话接着说再代入。')
        ..finish();

      expect(speaker.spoken, hasLength(2));
      final (id1, text1) = speaker.spoken[0];
      final (id2, text2) = speaker.spoken[1];

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id1));
      await tester.pump(const Duration(milliseconds: 80));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 0, end: 3));

      // Out-of-bounds native range gets clamped safely; empty/inverted/null ranges are dropped.
      await tester.pump(const Duration(milliseconds: 120));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: -4, end: 2));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 8, end: 99));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 5, end: 5));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 7, end: 4));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id1));

      // Stale range for finished line 1 must be suppressed.
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 0, end: 2));

      await tester.pump(const Duration(milliseconds: 100));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id2));
      await tester.pump(const Duration(milliseconds: 150));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id2, start: 7, end: 10));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id2));
      await tester.pump();

      expect(words, [
        SpeechWordProgress(text: text1, start: 0, end: 3, word: '第一句', elapsedMs: 80),
        SpeechWordProgress(text: text1, start: 0, end: 2, word: '第一', elapsedMs: 200),
        SpeechWordProgress(text: text1, start: 8, end: text1.length, word: '先求导。', elapsedMs: 200),
        SpeechWordProgress(text: text2, start: 7, end: 10, word: '再代入', elapsedMs: 450),
      ]);
      expect(events.whereType<SpeechOutLevel>(), isNotEmpty);
      expect(events.last, isA<SpeechOutDone>());
      expect((events.last as SpeechOutDone).natural, isTrue);
      expect(wordClosed, isTrue);
    });

    test('preserves monotonic elapsedMs even if underlying clock steps backward', () async {
      var now = DateTime(2027, 1, 1, 12, 0, 0);
      await withClock(Clock(() => now), () async {
        final speaker = _FakeSpeaker();
        final out = SpeakerOut(speaker);
        final words = <SpeechWordProgress>[];
        out.wordProgress.listen(words.add);

        out
          ..add('先求导再代入求值。')
          ..finish();
        final id = speaker.spoken.single.$1;

        speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id));
        now = now.add(const Duration(milliseconds: 300));
        speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 0, end: 3));
        now = now.subtract(const Duration(milliseconds: 200));
        speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 3, end: 6));
        speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id));
        await pumpEventQueue();

        expect(words.map((w) => w.elapsedMs).toList(), [300, 300]);
        expect(words.map((w) => w.word).toList(), ['先求导', '再代入']);
        speaker.dispose();
      });
    });

    testWidgets('fallback to system TTS marks fallbackToSystem and streams native word progress', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);
      final events = <SpeechOutEvent>[];
      final words = <SpeechWordProgress>[];

      out.events.listen(events.add);
      out.wordProgress.listen(words.add);

      out
        ..add('离线回退到系统语音。')
        ..finish();
      final id = speaker.spoken.single.$1;

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.fallback, id));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id));
      await tester.pump(const Duration(milliseconds: 60));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 0, end: 4));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id));
      await tester.pump();

      final started = events.whereType<SpeechOutStarted>().single;
      expect(started.fallbackToSystem, isTrue);
      expect(words.single.word, '离线回退');
      expect(words.single.elapsedMs, 60);
    });

    testWidgets('stop resets state, closes streams, and suppresses stale callbacks on restart', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);

      final out1 = SpeakerOut(speaker);
      final words1 = <SpeechWordProgress>[];
      final pos1 = <SpeechPlaybackPosition>[];
      var words1Closed = false;
      var pos1Closed = false;

      out1.wordProgress.listen(words1.add, onDone: () => words1Closed = true);
      out1.playbackPosition.listen(pos1.add, onDone: () => pos1Closed = true);

      out1
        ..add('第一轮播放内容足够长。')
        ..finish();
      final oldId = speaker.spoken.single.$1;

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, oldId));
      await tester.pump(const Duration(milliseconds: 120));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, oldId, start: 0, end: 3));
      await tester.pump();
      expect(words1, hasLength(1));

      // Stop mid-utterance: streams close, timers stop, late callbacks are dropped.
      out1.stop();
      await tester.pump();
      expect(words1Closed, isTrue);
      expect(pos1Closed, isTrue);

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, oldId, start: 3, end: 6));
      await tester.pump();
      expect(words1, hasLength(1));

      // Start a brand-new SpeakerOut on the same speaker after stop/run bump.
      final out2 = SpeakerOut(speaker);
      final words2 = <SpeechWordProgress>[];
      final pos2 = <SpeechPlaybackPosition>[];
      out2.wordProgress.listen(words2.add);
      out2.playbackPosition.listen(pos2.add);

      out2
        ..add('第二轮重新开始朗读。')
        ..finish();
      final newId = speaker.spoken.last.$1;
      expect(newId, isNot(equals(oldId)));

      // Stale callbacks from oldId must never leak into out2.
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, oldId));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, oldId, start: 0, end: 4));
      await tester.pump();
      expect(words2, isEmpty);
      expect(pos2, isEmpty);

      // New playback starts cleanly at elapsedMs = 0 / positionMs = 0.
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, newId));
      await tester.pump(const Duration(milliseconds: 40));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, newId, start: 0, end: 3));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, newId));
      await tester.pump();

      expect(pos2.first, const SpeechPlaybackPosition(positionMs: 0));
      expect(words2, [
        const SpeechWordProgress(
          text: '第二轮重新开始朗读。',
          start: 0,
          end: 3,
          word: '第二轮',
          elapsedMs: 40,
        ),
      ]);
    });

    testWidgets('ignores out-of-order range for an inactive queued line once another line is active', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker, streaming: true);
      final words = <SpeechWordProgress>[];
      out.wordProgress.listen(words.add);

      out
        ..add('第一句先占住队列位置。')
        ..add('第二句紧跟着进入队列。')
        ..finish();
      final id1 = speaker.spoken[0].$1;
      final id2 = speaker.spoken[1].$1;

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id2));
      await tester.pump(const Duration(milliseconds: 50));
      // Stale/out-of-order range for id1 while id2 is active.
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id1, start: 0, end: 3));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id2, start: 0, end: 3));
      out.stop();
      await tester.pump();

      expect(words.map((w) => w.word).toList(), ['第二句']);
    });
  });

  group('SpeakerOut audio playback position & duration', () {
    testWidgets('tracks Edge TTS boundary duration across multi-chunk playback and snaps on done', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker, streaming: true);
      final positions = <SpeechPlaybackPosition>[];
      var closed = false;
      out.playbackPosition.listen(positions.add, onDone: () => closed = true);

      out
        ..add('第一段用边界对齐时长。')
        ..add('第二段继续累加总时长。')
        ..finish();
      final id1 = speaker.spoken[0].$1;
      final id2 = speaker.spoken[1].$1;

      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          id1,
          boundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '第一段'),
            EdgeWordBoundary(offsetMs: 400, durationMs: 600, text: '对齐'),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      // Finish chunk 1 early: position snaps to chunk 1's 1000 ms duration.
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id1));
      await tester.pump();
      final countAfterChunk1 = positions.length;

      // Gap between chunks emits no spurious ticks.
      await tester.pump(const Duration(milliseconds: 200));
      expect(positions, hasLength(countAfterChunk1));

      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          id2,
          boundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 800, text: '第二段'),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id2));
      await tester.pump();

      expect(positions.first, const SpeechPlaybackPosition(positionMs: 0, durationMs: 1000));
      expect(positions, contains(const SpeechPlaybackPosition(positionMs: 100, durationMs: 1000)));
      expect(positions, contains(const SpeechPlaybackPosition(positionMs: 1000, durationMs: 1000)));
      expect(positions, contains(const SpeechPlaybackPosition(positionMs: 1000, durationMs: 1800)));
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 1800, durationMs: 1800));
      // Every emitted position is monotonic and never exceeds its known duration.
      for (var i = 0; i < positions.length; i++) {
        final p = positions[i];
        expect(p.durationMs, isNotNull);
        expect(p.positionMs, lessThanOrEqualTo(p.durationMs!));
        if (i > 0) {
          expect(p.positionMs, greaterThanOrEqualTo(positions[i - 1].positionMs));
        }
      }
      expect(closed, isTrue);
    });

    testWidgets('system fallback ignores stale file timing and carries real elapsed audio to the next chunk', (
      tester,
    ) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);
      final positions = <SpeechPlaybackPosition>[];
      final events = <SpeechOutEvent>[];
      final words = <SpeechWordProgress>[];
      out.playbackPosition.listen(positions.add);
      out.events.listen(events.add);
      out.wordProgress.listen(words.add);
      out
        ..add(
          '第一句先完整写出目标函数、定义域与全部边界条件，逐项核对已知前提、参数取值范围、单调区间划分与端点连续性，确保推导起点清晰准确，'
          '随后把原函数按求导与运算法则展开并整理各项系数与符号变化，把核心变形步骤完整交代清楚，再对照题目条件复核边界约束、特殊点取值与几何含义，'
          '把整段开篇分析彻底讲透并做好衔接准备再推进到下一环节，不遗漏任何前提条件。'
          '第二句仔细检查求导过程中的负号变化，把复合函数外层导数和内层导数逐项展开并化简分子分母的公共因子，确认各项符号都没有遗漏，'
          '接着列出全部驻点与不可导点并划分单调子区间，逐一判断一阶导数在每个区间内的正负号变化方向，同时结合端点函数值与变化趋势核对极值形态，'
          '把这一整段推导过程完整梳理清楚再准备衔接最后的结论验证环节，确保每步推导都严谨可靠。'
          '第三句最后代入切点坐标核验最终斜率结论。',
        )
        ..finish();
      expect(speaker.spoken, hasLength(3));
      final [first, second, third] = speaker.spoken.map((line) => line.$1).toList();
      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          first,
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 100, text: '第一句')],
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, first));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.fallback, second));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, second, start: 0, end: 1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(words, isEmpty);
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 100, durationMs: 100));

      // A failed external player can leave cached metadata under the system utterance ID.
      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          second,
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 50, text: '第二句')],
          loudness: const [0.3, 0.2],
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 400));
      expect(events.whereType<SpeechOutLevel>(), isEmpty);
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, second, start: 0, end: 3));
      await tester.pump(const Duration(milliseconds: 25));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, second));
      await tester.pump();
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 425));
      final count = positions.length;
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, second, start: 3, end: 4));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, third, start: 0, end: 3));
      await tester.pump(const Duration(milliseconds: 500));
      expect(positions, hasLength(count));
      expect(words.single.word, '第二句');
      expect(words.single.elapsedMs, 600);

      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          third,
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第三句')],
        ),
      );
      await tester.pump();
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 425, durationMs: 625));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, third));
      await tester.pump();
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 625, durationMs: 625));
      expect(events.whereType<SpeechOutChunkStarted>().map((e) => (e.chunkIndex, e.fallback, e.positionMs)), [
        (0, false, 0),
        (1, true, 100),
        (2, false, 425),
      ]);
      expect(events.whereType<SpeechOutChunkFallback>().single.settled, isFalse);
      expect(events.whereType<SpeechOutStarted>().single.fallbackToSystem, isFalse);
      expect(events.whereType<SpeechOutDone>().single.natural, isTrue);
    });

    testWidgets('a failed player hands off after start without counting the wait or accepting late ranges', (
      tester,
    ) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);
      final positions = <SpeechPlaybackPosition>[];
      final events = <SpeechOutEvent>[];
      final words = <SpeechWordProgress>[];
      out.playbackPosition.listen(positions.add);
      out.events.listen(events.add);
      out.wordProgress.listen(words.add);
      out
        ..add('检查系统接管。')
        ..finish();
      final id = speaker.spoken.single.$1;
      final start = CompanionVoiceEvent(
        CompanionVoiceEventType.start,
        id,
        loudness: List<double>.filled(10, 0.5),
      );
      speaker.emit(start);
      await tester.pump(const Duration(milliseconds: 125));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.fallback, id));
      final count = positions.length;
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 0, end: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(positions, hasLength(count));
      expect(words, isEmpty);

      speaker.emit(start);
      await tester.pump(const Duration(milliseconds: 450));
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 575));
      expect(events.whereType<SpeechOutChunkStarted>().last.positionMs, 125);
      expect(events.whereType<SpeechOutChunkStarted>().last.fallback, isTrue);
      SpeakerOut.retireForPreview(speaker);
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 0, end: 2));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, id));
      await tester.pump(const Duration(milliseconds: 500));
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 575));
      expect(words, isEmpty);
      expect(events.whereType<SpeechOutDone>().single.natural, isFalse);
    });

    testWidgets('system failure before native start settles the chunk without producing progress', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);
      final positions = <SpeechPlaybackPosition>[];
      final events = <SpeechOutEvent>[];
      final words = <SpeechWordProgress>[];
      out.playbackPosition.listen(positions.add);
      out.events.listen(events.add);
      out.wordProgress.listen(words.add);
      out
        ..add('这段没有成功起播。')
        ..finish();
      final id = speaker.spoken.single.$1;
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.fallback, id));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.range, id, start: 0, end: 2));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.error, id));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, id));
      await tester.pump(const Duration(milliseconds: 250));
      expect(positions, isEmpty);
      expect(words, isEmpty);
      expect(events.whereType<SpeechOutChunkStarted>(), isEmpty);
      expect(events.whereType<SpeechOutChunkFallback>().map((e) => (e.chunkIndex, e.settled)), [(0, false), (0, true)]);
      expect(events.last, isA<SpeechOutFailed>());
    });

    testWidgets('derives WAV duration from 40 ms loudness frames and stops without snapping on error', (tester) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);
      final positions = <SpeechPlaybackPosition>[];
      out.playbackPosition.listen(positions.add);

      out
        ..add('这是一段模拟 WAV 音频。')
        ..finish();
      final id = speaker.spoken.single.$1;

      // 10 loudness frames @ 40 ms = 400 ms total duration.
      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          id,
          loudness: List<double>.filled(10, 0.5),
        ),
      );
      await tester.pump(const Duration(milliseconds: 110));
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.error, id));
      await tester.pump();

      expect(positions.first, const SpeechPlaybackPosition(positionMs: 0, durationMs: 400));
      expect(positions.last.positionMs, 100);
      expect(positions.last.durationMs, 400);
    });

    testWidgets('late playbackPosition subscriber gets immediate update and cancels timer on unsubscribe', (
      tester,
    ) async {
      final speaker = _FakeSpeaker();
      addTearDown(speaker.dispose);
      final out = SpeakerOut(speaker);

      out
        ..add('晚订阅也要拿到进度。')
        ..finish();
      final id = speaker.spoken.single.$1;

      speaker.emit(
        CompanionVoiceEvent(
          CompanionVoiceEventType.start,
          id,
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 600, text: '进度')],
        ),
      );
      await tester.pump(const Duration(milliseconds: 175));

      final positions = <SpeechPlaybackPosition>[];
      final sub = out.playbackPosition.listen(positions.add);
      await tester.pump();

      expect(positions, [const SpeechPlaybackPosition(positionMs: 175, durationMs: 600)]);

      unawaited(sub.cancel());
      await tester.pump(const Duration(milliseconds: 150));
      expect(positions, hasLength(1));

      // Leave out unstopped until teardown verifies timer was truly cancelled on unsubscribe.
      out.stop();
      await tester.pump();
    });

    testWidgets('reports event.durationMs on playbackPosition when word boundaries are absent', (tester) async {
      final speaker = _FakeSpeaker();
      final out = SpeakerOut(speaker);
      final positions = <SpeechPlaybackPosition>[];
      out.playbackPosition.listen(positions.add);
      addTearDown(() {
        out.stop();
        speaker.dispose();
      });

      out
        ..add('无词级边界的 MP3 朗读。')
        ..finish();
      final lineId = speaker.spoken.single.$1;
      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.start, lineId, durationMs: 3600));
      await tester.pump();

      expect(positions, isNotEmpty);
      expect(positions.last.durationMs, 3600);

      await tester.pump(const Duration(milliseconds: 500));
      expect(positions.last.positionMs, greaterThanOrEqualTo(450));
      expect(positions.last.durationMs, 3600);

      speaker.emit(CompanionVoiceEvent(CompanionVoiceEventType.done, lineId));
      await tester.pump();
      expect(positions.last, const SpeechPlaybackPosition(positionMs: 3600, durationMs: 3600));
    });
  });

  group('DeepSeekOut playback position & duration', () {
    test('reports real 40 ms PCM level ticks and final duration with levels: true', () async {
      final audio = FakeAudio();
      final out = DeepSeekOut(
        () async => _FixedDurationDeepSeek(msPerPiece: 80),
        audio,
        call: true,
        levels: true,
      );
      final positions = <SpeechPlaybackPosition>[];
      var closed = false;
      out.playbackPosition.listen(positions.add, onDone: () => closed = true);

      out
        ..add('第一句话说完了。')
        ..add('第二句也很长很长。')
        ..finish();
      await pumpEventQueue();

      audio.emit(PlayEvent(out.id, PlayPhase.start));
      audio.emit(PlayLevel(out.id, 0.5));
      audio.emit(PlayLevel(out.id, 0.6));
      audio.emit(PlayLevel(out.id, 0.4));
      audio.emit(PlayEvent(out.id, PlayPhase.done));
      // Stale callbacks after completion are suppressed.
      audio.emit(PlayLevel(out.id, 0.9));
      await pumpEventQueue();

      expect(positions, const [
        SpeechPlaybackPosition(positionMs: 0, durationMs: 160),
        SpeechPlaybackPosition(positionMs: 40, durationMs: 160),
        SpeechPlaybackPosition(positionMs: 80, durationMs: 160),
        SpeechPlaybackPosition(positionMs: 120, durationMs: 160),
        SpeechPlaybackPosition(positionMs: 160, durationMs: 160),
      ]);
      expect(closed, isTrue);
    });

    testWidgets(
      'tracks monotonic playback position with levels: false, updates streaming duration, and clears on stop',
      (tester) async {
        final audio = FakeAudio();
        final speech = _FixedDurationDeepSeek(msPerPiece: 400, chunksPerPiece: 2);
        final out = DeepSeekOut(() async => speech, audio);
        final positions = <SpeechPlaybackPosition>[];
        var closed = false;
        out.playbackPosition.listen(positions.add, onDone: () => closed = true);

        out
          ..add('流式音频分块到达。')
          ..finish();
        await tester.pump();

        // First 200 ms chunk is written; playback begins while second chunk is pending.
        audio.emit(PlayEvent(out.id, PlayPhase.start));
        await tester.pump(const Duration(milliseconds: 100));
        expect(positions.first, const SpeechPlaybackPosition(positionMs: 0, durationMs: 200));
        expect(positions.last, const SpeechPlaybackPosition(positionMs: 100, durationMs: 200));

        // Second 200 ms chunk arrives -> known duration updates to 400 ms live.
        speech.chunkGates.single.complete();
        await tester.pump();
        expect(positions.last, const SpeechPlaybackPosition(positionMs: 100, durationMs: 400));

        await tester.pump(const Duration(milliseconds: 50));
        expect(positions.last, const SpeechPlaybackPosition(positionMs: 150, durationMs: 400));

        // Stop mid-stream: closes stream, clears timers, does not snap to 400 ms.
        out.stop();
        await tester.pump();
        expect(closed, isTrue);
        expect(positions.last, const SpeechPlaybackPosition(positionMs: 150, durationMs: 400));

        // Stale native done after stop does nothing.
        audio.emit(PlayEvent(out.id, PlayPhase.done));
        await tester.pump();
        expect(positions.last, const SpeechPlaybackPosition(positionMs: 150, durationMs: 400));
      },
    );
  });
}
