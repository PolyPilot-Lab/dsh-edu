// Verifies Step-0 / initial non-assisted speech prefetch in ReadAloudController:
// - Non-assisted Step-0 warms single-clip Edge TTS audio & word timings cleanly,
//   and seamless handoff to toggle() adopts the in-flight WebSocket with 0 extra handshakes.
// - Assistance needs ledger authorization; unrevealed answers stay blocked independently.
// - Monotonic epoch guards immediately cancel stale prefetches on stop(), rate change,
//   cancelPrefetch(), cancelAllPrefetches(), or step switch to different text, closing
//   sockets and preventing stale writes into edgeTtsCache.
// - In-flight prefetch tracking stays strictly bounded by maxConcurrentPrefetches.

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
    tempDir = Directory.systemTemp.createTempSync('read-aloud-step0-');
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

  group('ReadAloudController Step-0 non-assisted prefetch & epoch guard', () {
    test('prefetchInitial blocks assisted and spoiler steps before ledger gate, and warms non-assisted Step-0', () async {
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

      // Assisted hint/result step before ledger authorization -> 0 network calls.
      await ctrl.prefetchInitial('step-hint', '未授权提示绝不能提前预取。', isAssisted: true);
      // Spoiler-bearing prediction step before ledger authorization -> 0 network calls.
      await ctrl.prefetchInitial('step-predict', '未揭示答案绝不能提前预取。', isAssisted: false, hasSpoiler: true);
      for (final assisted in [false, true]) {
        await ctrl.prefetchInitial(
          'locked-$assisted',
          '记录受助不等于揭晓预测答案。',
          isAssisted: assisted,
          ledgerAuthorized: true,
          hasSpoiler: true,
        );
      }
      expect(connectCalls, 0);
      expect(edgeTtsCache.isEmpty, isTrue);

      // Non-assisted Step-0 opening text (typical 50-150 chars) warms cleanly in 1 request.
      const step0Text =
          '第一步先完整审题并写出已知函数与定义域范围。第二步观察目标表达式结构，准备采用求导与单调性分析求解。';
      expect(step0Text.length, inInclusiveRange(50, 150));
      expect(chunkForSpeakerOut(step0Text), [step0Text]);

      await ctrl.prefetchInitial('step-0', step0Text, isAssisted: false);
      expect(connectCalls, 1);
      final key0 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: step0Text);
      expect(edgeTtsCache.peek(key0)?.boundaries.single.text, '先看题目');

      // Once ledgerAuthorized == true, previously gated step is allowed.
      await ctrl.prefetchInitial('step-hint', '已授权提示可以预取。', isAssisted: true, ledgerAuthorized: true);
      expect(connectCalls, 2);
      final hintKey = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '已授权提示可以预取。');
      expect(edgeTtsCache.peek(hintKey), isNotNull);
    });

    test('toggle() seamlessly adopts an in-flight Step-0 prefetch without opening a duplicate handshake', () async {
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

      const step0Text = '先看第一步已知条件与目标函数，再展开求导过程。';
      final ctrl = container.read(readAloudProvider.notifier);

      // Start Step-0 prefetch while controller is idle; WebSocket handshake is still in flight.
      final prefetchFuture = ctrl.prefetchInitial('prefetch:step-0', step0Text, isAssisted: false);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 1);

      // Now lecture begins on Step-0 with a different messageId but identical speech text.
      await ctrl.toggle('edu_board:b1:s0', step0Text, onError: (e) => fail('unexpected error: $e'));
      expect(connectCalls, 1, reason: 'SpeakerOut must join the in-flight Step-0 EdgeTtsCache entry');

      final socket = _FakeEdgeSocket([
        _wordBoundaryFrame(0, 1800000, '先看'),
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

    test('stop(), step switch to different text, and rate change cancel stale Step-0 prefetches and keep cache clean', () async {
      // Case 1: stop() while Step-0 prefetch is in flight closes late socket and prevents cache write.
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
      final p1 = ctrl.prefetchInitial('step-0', '第一步将被停止。', isAssisted: false);
      await Future<void>.delayed(Duration.zero);

      ctrl.stop();
      expect(ctrl.debugPrefetchEpoch, greaterThan(epoch0));
      gate1.complete(socket1);
      await p1;
      await Future<void>.delayed(Duration.zero);
      expect(socket1.closed, isTrue);
      expect(edgeTtsCache.isEmpty, isTrue, reason: 'cancelled stale prefetch must not write into cache');

      // Case 2: toggle() to a DIFFERENT step cancels stale Step-0 prefetch immediately.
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

      final p2 = ctrl2.prefetchInitial('step-0', '未播放的第一步。', isAssisted: false);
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
      final p3 = ctrl3.prefetchInitial('step-0', '变速前预取。', isAssisted: false);
      await Future<void>.delayed(Duration.zero);

      ctrl3.setPlaybackRate(1.5);
      gate3.complete(socket3);
      await p3;
      await Future<void>.delayed(Duration.zero);
      expect(socket3.closed, isTrue);
      expect(edgeTtsCache.isEmpty, isTrue);
    });

    test('in-flight prefetch tracking is strictly bounded by maxConcurrentPrefetches and evicts oldest', () async {
      final gates = <Completer<EdgeTtsSocket>>[];
      final sockets = <_FakeEdgeSocket>[];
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
      const total = ReadAloudController.maxConcurrentPrefetches + 2;
      final futures = <Future<void>>[];
      for (var i = 0; i < total; i++) {
        futures.add(ctrl.prefetchInitial('step-$i', '预取步骤内容$i。', isAssisted: false));
      }
      expect(ctrl.debugActivePrefetchCount, ReadAloudController.maxConcurrentPrefetches);

      await Future<void>.delayed(Duration.zero);
      // Only the non-evicted newest tasks should have opened handshakes or stay alive.
      for (var i = 0; i < gates.length; i++) {
        final s = _FakeEdgeSocket([
          _audioFrame(_mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]);
        sockets.add(s);
        gates[i].complete(s);
      }
      await Future.wait(futures);
      expect(ctrl.debugActivePrefetchCount, 0);

      // Evicted oldest items (0 and 1) must NOT have been cached.
      for (var i = 0; i < 2; i++) {
        final k = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '预取步骤内容$i。');
        expect(edgeTtsCache.peek(k), isNull, reason: 'evicted prefetch $i should never populate cache');
      }
      // Surviving newest items warmed cleanly.
      for (var i = 2; i < total; i++) {
        final k = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '预取步骤内容$i。');
        expect(edgeTtsCache.peek(k), isNotNull, reason: 'surviving prefetch $i should warm cache');
      }

      ctrl.cancelAllPrefetches();
    });

    test('cold-start Step-0 prefetch waits for persisted playbackRate hydration before warming cache', () async {
      SharedPreferences.setMockInitialValues({});
      final loadGate = Completer<void>();
      SharedPreferencesStorePlatform.instance = _DelayedPrefsStore(
        {'flutter.${ReadAloudController.playbackRatePrefKey}': 1.25},
        loadGate,
      );
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      var connectCalls = 0;
      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((_, _) async {
            connectCalls++;
            return _FakeEdgeSocket([
              _audioFrame(_mp3),
              'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
            ]);
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      final p = ctrl.prefetchInitial('cold-step-0', '冷启动第一步预取。', isAssisted: false);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 0, reason: 'must wait for persisted playbackRate before fetching');

      loadGate.complete();
      await p;
      expect(connectCalls, 1);
      final key25 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+25%', text: '冷启动第一步预取。');
      final key0 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '冷启动第一步预取。');
      expect(edgeTtsCache.peek(key25), isNotNull);
      expect(edgeTtsCache.peek(key0), isNull);
    });

    test('cold-start hydrated 1.25x prefetch is cancelled when user calls setPlaybackRate(1.0)', () async {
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
      final p = ctrl.prefetchInitial('cold-rate-cancel', '冷启动一点二五倍速后切回原速。', isAssisted: false);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 0);

      // Persisted 1.25x hydrates and prefetch starts an in-flight +25% WebSocket handshake.
      loadGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(readAloudProvider).playbackRate, 1.25);
      expect(connectCalls, 1);

      // User switches back to 1.0x while the +25% prefetch is still in flight -> MUST cancel it!
      ctrl.setPlaybackRate(1.0);
      expect(ctrl.debugActivePrefetchCount, 0);
      connectGate.complete(socket);
      await p;
      await Future<void>.delayed(Duration.zero);

      expect(socket.closed, isTrue, reason: 'stale +25% WebSocket must be closed on 1.25 -> 1.0 rate change');
      expect(edgeTtsCache.isEmpty, isTrue, reason: 'cancelled +25% prefetch must not populate edgeTtsCache');
    });
  });
}
