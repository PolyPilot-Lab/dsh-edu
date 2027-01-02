// Verifies ReadAloudController prefetch lifecycle, handoff, board-scoped single-clip
// chunking parity, and monotonic epoch cancellation guards:
// - Board-prefixed IDs (`edu_board:...`, `prefetch:...:edu_board:...`) keep <=160 char
//   steps as one single clip so prefetch & toggle share exact cache keys without regressing
//   non-board Chat/Tavern/non-EDU read-aloud chunking.
// - Seamless handoff adopts in-flight prefetches for matching text+chunking with 0 duplicate
//   handshakes, and drops handed-off sockets immediately on setPlaybackRate() or cancelPrefetch().
// - Monotonic epoch guards cancel stale prefetches on stop(), rate change, or step switch,
//   closing sockets and preventing stale cache writes.
// - Active in-flight prefetch tracking stays strictly bounded by maxConcurrentPrefetches,
//   cancelling active sockets on FIFO eviction and deduplicating cold-start rate hydration.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_out.dart' show chunkForSpeakerOut;
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

class _FakeEdgeSocket implements EdgeTtsSocket {
  _FakeEdgeSocket(this.frames);

  final List<Object> frames;
  final sent = <String>[];
  bool closed = false;
  final _ctrl = StreamController<Object?>();

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void send(String data) {
    sent.add(data);
    if (sent.length == 2) {
      scheduleMicrotask(() {
        for (final f in frames) {
          _ctrl.add(f);
        }
        _ctrl.close();
      });
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_ctrl.isClosed) await _ctrl.close();
  }
}

class _FixedVoiceSettings extends SpeechVoiceSettingsController {
  _FixedVoiceSettings(this._settings);
  final CompanionVoiceSettings _settings;

  @override
  CompanionVoiceSettings? build() => _settings;

  @override
  Future<CompanionVoiceSettings> ready() async => _settings;
}

class _HeldPlaybackSettings extends _FixedVoiceSettings {
  _HeldPlaybackSettings() : super(const CompanionVoiceSettings(source: CompanionVoiceSource.edge));

  final waiting = Completer<void>();
  final release = Completer<void>();
  int reads = 0;

  @override
  Future<CompanionVoiceSettings> ready() async {
    if (++reads == 2) {
      waiting.complete();
      await release.future;
    }
    return super.ready();
  }
}

class _DelayedPrefsStore extends InMemorySharedPreferencesStore {
  _DelayedPrefsStore(super.data, this.loadGate) : super.withData();

  final Completer<void> loadGate;

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    await loadGate.future;
    return super.getAllWithParameters(parameters);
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

String _wordBoundaryFrame(int offsetTicks, int durationTicks, String text) {
  final payload = jsonEncode({
    'Metadata': [
      {
        'Type': 'WordBoundary',
        'Data': {
          'Offset': offsetTicks,
          'Duration': durationTicks,
          'text': {'Text': text, 'Length': text.length, 'BoundaryType': 'WordBoundary'},
        },
      },
    ],
  });
  return 'X-RequestId:1\r\nContent-Type:application/json; charset=utf-8\r\nPath:audio.metadata\r\n\r\n$payload';
}

const _mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
const _channel = MethodChannel('dsh/companion_voice');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
    tempDir = Directory.systemTemp.createTempSync('read-aloud-prefetch-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'ready' || 'play' || 'speak' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('ReadAloudController board-scoped prefetch & epoch guard', () {
    test('board prefetch warms <=160 char steps as single clip while non-board IDs keep multi-chunk splitting', () async {
      var connectCalls = 0;
      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) async {
            connectCalls++;
            return _FakeEdgeSocket([
              _wordBoundaryFrame(0, 2200000, '先看题目'),
              _audioFrame(_mp3),
              'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
            ]);
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);

      const stepText =
          '第一步先完整审题并写出已知目标函数与全部定义域边界条件。'
          '第二步观察目标表达式结构，利用幂函数与链式求导法则展开求导。'
          '第三步令一阶导数为零求驻点并写出单调性与结论。';
      expect(stepText.length, inInclusiveRange(50, 150));
      expect(chunkForSpeakerOut(stepText, preferSingleClip: true), [stepText]);
      expect(chunkForSpeakerOut(stepText).length, greaterThan(1));

      // Board prefetch ID warms the entire 50-150 char step in 1 single clip.
      await ctrl.prefetch('prefetch:1:1:edu_board:b1:s0', stepText, maxChunks: 2);
      expect(connectCalls, 1);
      final singleKey = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: stepText);
      expect(edgeTtsCache.peek(singleKey)?.boundaries.single.text, '先看题目');

      // Non-board chat/tavern ID keeps responsive multi-chunk splitting (2 chunks for maxChunks: 2).
      edgeTtsCache.clear();
      connectCalls = 0;
      await ctrl.prefetch('chat-msg-1', stepText, maxChunks: 2);
      expect(connectCalls, 2);
      expect(edgeTtsCache.peek(singleKey), isNull);
      for (final chunk in chunkForSpeakerOut(stepText).take(2)) {
        final chunkKey = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk);
        expect(edgeTtsCache.peek(chunkKey), isNotNull);
      }
    });

    test('toggle() seamlessly adopts an in-flight board prefetch without opening a duplicate handshake', () async {
      final playedId = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String;
          if (!playedId.isCompleted) playedId.complete(id);
        }
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });

      var connectCalls = 0;
      final connectGate = Completer<EdgeTtsSocket>();
      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) {
            connectCalls++;
            return connectGate.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      const step0Text = '第一步先写出已知条件与定义域范围。第二步利用导数分析单调性与极值。';
      final ctrl = container.read(readAloudProvider.notifier);

      // Start board prefetch while controller is idle; WebSocket handshake is still in flight.
      final prefetchFuture = ctrl.prefetch('prefetch:1:1:edu_board:b1:s0', step0Text, maxChunks: 1);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 1);

      // Now board playback starts on Step 0 with matching single-clip chunking -> adopts in-flight entry.
      await ctrl.toggle('edu_board:b1:s0', step0Text, onError: (e) => fail('unexpected error: $e'));
      expect(connectCalls, 1);

      final socket = _FakeEdgeSocket([
        _wordBoundaryFrame(0, 1800000, '第一步'),
        _audioFrame(_mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      connectGate.complete(socket);
      await prefetchFuture;

      final id = await playedId.future.timeout(const Duration(seconds: 3));
      expect(id, isNotEmpty);
      expect(connectCalls, 1);
      expect(socket.closed, isTrue);

      ctrl.stop();
    });

    for (final changeRate in [false, true]) {
      test('handoff drops late audio after ${changeRate ? 'rate change' : 'targeted cancellation'}', () async {
        final started = Completer<void>();
        final gate = Completer<EdgeTtsSocket>();
        final settings = _HeldPlaybackSettings();
        final container = ProviderContainer(overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(() => settings),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) {
            started.complete();
            return gate.future;
          }),
        ]);
        addTearDown(container.dispose);
        final ctrl = container.read(readAloudProvider.notifier);
        const text = '等待播放交接。';
        final pending = ctrl.prefetch('original', text);
        await started.future;
        final playback = ctrl.toggle('playing', text);
        await settings.waiting.future;
        if (changeRate) {
          ctrl.setPlaybackRate(1.25);
        } else {
          ctrl.cancelPrefetch('original');
        }
        await Future<void>.delayed(Duration.zero);
        final socket = _FakeEdgeSocket([_audioFrame(_mp3), 'X-RequestId:1\r\nPath:turn.end\r\n\r\n']);
        gate.complete(socket);
        await pending;
        await Future<void>.delayed(Duration.zero);
        ctrl.stop();
        settings.release.complete();
        await playback;
        expect(socket.closed, isTrue);
        expect(socket.sent, isEmpty);
        expect(edgeTtsCache.isEmpty, isTrue);
      });
    }

    test('stop(), step switch to different text, and rate change cancel stale prefetches and keep cache clean', () async {
      // Case 1: stop() while prefetch is in flight closes late socket and prevents cache write.
      final gate1 = Completer<EdgeTtsSocket>();
      final socket1 = _FakeEdgeSocket([
        _audioFrame(_mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      final container = ProviderContainer(
        overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) => gate1.future),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      final epoch0 = ctrl.debugPrefetchEpoch;
      final p1 = ctrl.prefetch('prefetch:1:1:edu_board:b1:s0', '第一步将被停止。', maxChunks: 1);
      await Future<void>.delayed(Duration.zero);

      ctrl.stop();
      expect(ctrl.debugPrefetchEpoch, greaterThan(epoch0));
      gate1.complete(socket1);
      await p1;
      await Future<void>.delayed(Duration.zero);
      expect(socket1.closed, isTrue);
      expect(edgeTtsCache.isEmpty, isTrue, reason: 'cancelled stale prefetch must not write into cache');

      // Case 2: toggle() to a DIFFERENT step cancels stale prefetch immediately.
      final gate2 = Completer<EdgeTtsSocket>();
      final socket2 = _FakeEdgeSocket([
        _audioFrame(_mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      final container2 = ProviderContainer(
        overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) => gate2.future),
        ],
      );
      addTearDown(container2.dispose);

      final ctrl2 = container2.read(readAloudProvider.notifier);
      const step1Text = '切到第二步直接播放。';
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: step1Text),
        EdgeTtsSynthesisResult(audio: CompanionVoiceAudio(Uint8List.fromList(_mp3), 'mp3'), boundaries: const []),
      );

      final p2 = ctrl2.prefetch('prefetch:1:1:edu_board:b1:s0', '未播放的第一步。', maxChunks: 1);
      await Future<void>.delayed(Duration.zero);

      await ctrl2.toggle('edu_board:b1:s1', step1Text);
      gate2.complete(socket2);
      await p2;
      await Future<void>.delayed(Duration.zero);
      expect(socket2.closed, isTrue);
      final staleKey = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '未播放的第一步。');
      expect(edgeTtsCache.peek(staleKey), isNull);
      ctrl2.stop();

      // Case 3: setPlaybackRate() cancels in-flight stale-rate prefetch and prevents stale-rate cache write.
      edgeTtsCache.clear();
      final gate3 = Completer<EdgeTtsSocket>();
      final socket3 = _FakeEdgeSocket([
        _audioFrame(_mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      final container3 = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) => gate3.future),
        ],
      );
      addTearDown(container3.dispose);

      final ctrl3 = container3.read(readAloudProvider.notifier);
      final p3 = ctrl3.prefetch('prefetch:1:1:edu_board:b1:s0', '变速前预取。', maxChunks: 1);
      await Future<void>.delayed(Duration.zero);

      ctrl3.setPlaybackRate(1.5);
      gate3.complete(socket3);
      await p3;
      await Future<void>.delayed(Duration.zero);
      expect(socket3.closed, isTrue);
      expect(edgeTtsCache.isEmpty, isTrue);
    });

    test('in-flight prefetch tracking evicts active sockets when exceeding maxConcurrentPrefetches', () async {
      final gates = <Completer<EdgeTtsSocket>>[];
      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) {
            final g = Completer<EdgeTtsSocket>();
            gates.add(g);
            return g.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      const limit = ReadAloudController.maxConcurrentPrefetches;
      final futures = <Future<void>>[];

      // Fill all 4 slots and let their WebSocket handshakes actually start before evicting.
      for (var i = 0; i < limit; i++) {
        futures.add(ctrl.prefetch('edu_board:b1:s$i', '预取步骤内容$i。', maxChunks: 1));
      }
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(gates, hasLength(limit));
      expect(ctrl.debugActivePrefetchCount, limit);

      // Enqueue 2 more active prefetches -> evicts active handshakes 0 and 1.
      for (var i = limit; i < limit + 2; i++) {
        futures.add(ctrl.prefetch('edu_board:b1:s$i', '预取步骤内容$i。', maxChunks: 1));
      }
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.debugActivePrefetchCount, limit);
      expect(gates, hasLength(limit + 2));

      final createdSockets = <_FakeEdgeSocket>[];
      for (var i = 0; i < gates.length; i++) {
        final s = _FakeEdgeSocket([
          _audioFrame(_mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]);
        createdSockets.add(s);
        gates[i].complete(s);
      }
      await Future.wait(futures);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.debugActivePrefetchCount, 0);

      // Evicted active sockets 0 and 1 must be closed without sending SSML or writing cache.
      for (var i = 0; i < 2; i++) {
        expect(createdSockets[i].closed, isTrue);
        expect(createdSockets[i].sent, isEmpty);
        final k = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '预取步骤内容$i。');
        expect(edgeTtsCache.peek(k), isNull, reason: 'evicted prefetch $i should never populate cache');
      }
      // Surviving newest items warmed cleanly.
      for (var i = 2; i < limit + 2; i++) {
        final k = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '预取步骤内容$i。');
        expect(edgeTtsCache.peek(k), isNotNull, reason: 'surviving prefetch $i should warm cache');
      }
    });

    test('cold-start prefetch waits for persisted rate, deduplicates across hydration, and cancels on 1.25 -> 1.0', () async {
      SharedPreferences.setMockInitialValues({});
      final loadGate = Completer<void>();
      SharedPreferencesStorePlatform.instance = _DelayedPrefsStore(
        {'flutter.${ReadAloudController.playbackRatePrefKey}': 1.25},
        loadGate,
      );
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      final connectGate = Completer<EdgeTtsSocket>();
      final socket = _FakeEdgeSocket([
        _audioFrame(_mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      var connectCalls = 0;
      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) {
            connectCalls++;
            return connectGate.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      // Prefetch registers before hydration finishes (initial state.playbackRate == 1.0).
      final p1 = ctrl.prefetch('edu_board:b1:cold', '冷启动一点二五倍速后切回原速。', maxChunks: 1);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 0, reason: 'must wait for persisted playbackRate before fetching');

      // Persisted 1.25x hydrates and prefetch starts an in-flight +25% WebSocket handshake.
      loadGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).playbackRate, 1.25);
      expect(connectCalls, 1);

      // Duplicate prefetch after hydration must share the single tracking slot (count stays 1).
      final p2 = ctrl.prefetch('edu_board:b1:cold', '冷启动一点二五倍速后切回原速。', maxChunks: 1);
      expect(ctrl.debugActivePrefetchCount, 1);

      // User switches back to 1.0x while the +25% prefetch is still in flight -> MUST cancel it!
      ctrl.setPlaybackRate(1.0);
      expect(ctrl.debugActivePrefetchCount, 0);
      connectGate.complete(socket);
      await Future.wait([p1, p2]);
      await Future<void>.delayed(Duration.zero);

      expect(socket.closed, isTrue, reason: 'stale +25% WebSocket must be closed on 1.25 -> 1.0 rate change');
      expect(edgeTtsCache.isEmpty, isTrue, reason: 'cancelled +25% prefetch must not populate edgeTtsCache');
    });
  });
}
