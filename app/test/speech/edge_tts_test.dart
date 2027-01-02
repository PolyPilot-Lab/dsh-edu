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
  _FakeEdgeSocket(this.frames, {this.autoClose = true});

  final List<Object> frames;
  final bool autoClose;
  final sent = <String>[];
  bool closed = false;
  final _ctrl = StreamController<Object?>();

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void send(String data) {
    sent.add(data);
    if (sent.length == 2 && autoClose) {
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

Uint8List _audioFrame(String header, List<int> payload) {
  final h = utf8.encode(header);
  final out = BytesBuilder()
    ..add([(h.length >> 8) & 0xFF, h.length & 0xFF])
    ..add(h)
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

class _LoopbackHttpOverrides extends HttpOverrides {}

class _FixedSpeechVoiceSettings extends SpeechVoiceSettingsController {
  _FixedSpeechVoiceSettings(this._settings);
  final CompanionVoiceSettings _settings;

  @override
  CompanionVoiceSettings? build() => _settings;

  @override
  Future<CompanionVoiceSettings> ready() async => _settings;
}

class _DelayedSpeechVoiceSettings extends SpeechVoiceSettingsController {
  final requested = Completer<void>();
  final selection = Completer<CompanionVoiceSettings>();

  @override
  CompanionVoiceSettings? build() => null;

  @override
  Future<CompanionVoiceSettings> ready() {
    requested.complete();
    return selection.future;
  }
}

class _DelayedPrefsStore extends InMemorySharedPreferencesStore {
  _DelayedPrefsStore(super.data, this.loadGate) : super.withData();

  final Completer<void> loadGate;
  final Map<String, Object> written = {};

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    await loadGate.future;
    return super.getAllWithParameters(parameters);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    written[key] = value;
    return super.setValue(valueType, key, value);
  }
}

class _ThrowingPrefsStore extends SharedPreferencesStorePlatform {
  @override
  Future<bool> clear() => throw PlatformException(code: 'unavailable', message: 'no prefs');

  @override
  Future<Map<String, Object>> getAll() => throw PlatformException(code: 'unavailable', message: 'no prefs');

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) =>
      throw PlatformException(code: 'unavailable', message: 'no prefs');

  @override
  Future<bool> remove(String key) => throw PlatformException(code: 'unavailable', message: 'no prefs');

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      throw PlatformException(code: 'unavailable', message: 'no prefs');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  tearDown(() {
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  test('computeEdgeSecMsGec buckets to 5-minute windows deterministically', () {
    final a = computeEdgeSecMsGec(DateTime.utc(2026, 12, 31, 10, 0, 1));
    final b = computeEdgeSecMsGec(DateTime.utc(2026, 12, 31, 10, 4, 59));
    final c = computeEdgeSecMsGec(DateTime.utc(2026, 12, 31, 10, 5, 0));
    expect(a, hasLength(64));
    expect(a, equals(a.toUpperCase()));
    expect(a, equals(b));
    expect(a, isNot(equals(c)));
  });

  test('escapeEdgeSsml escapes XML entities and strips illegal control chars', () {
    expect(escapeEdgeSsml('a < b & "c" > \'d\'\x00e'), 'a &lt; b &amp; &quot;c&quot; &gt; &apos;d&apos; e');
  });

  test('edgeTtsRateForSpeed converts speed multipliers into Edge SSML rate percentages', () {
    expect(edgeTtsRateForSpeed(0.8), '-20%');
    expect(edgeTtsRateForSpeed(1.0), '+0%');
    expect(edgeTtsRateForSpeed(1.25), '+25%');
    expect(edgeTtsRateForSpeed(1.5), '+50%');
    expect(edgeTtsRateForSpeed(0.75), '-25%');
    expect(edgeTtsRateForSpeed(0.1), '-50%');
    expect(edgeTtsRateForSpeed(5.0), '+100%');
    expect(edgeTtsRateForSpeed(double.nan), '+0%');
    expect(edgeTtsRateForSpeed(double.infinity), '+0%');
  });

  test('parseEdgeWordBoundaryFrame parses Path:audio.metadata frames and converts ticks to ms', () {
    final frame = _wordBoundaryFrame(500000, 3250000, '注意');
    final parsed = parseEdgeWordBoundaryFrame(frame);
    expect(parsed, [
      const EdgeWordBoundary(offsetMs: 50, durationMs: 325, text: '注意'),
    ]);
    expect(parsed.first.endMs, 375);

    // Multi-entry metadata frame with LF headers and non-WordBoundary entries ignored.
    const multiFrame =
        'X-RequestId:abc\nPath:audio.metadata\n\n'
        '{"Metadata":['
        '{"Type":"SentenceBoundary","Data":{"Offset":0,"Duration":9000000,"text":{"Text":"ignore"}}},'
        '{"Type":"WordBoundary","Data":{"Offset":1250000,"Duration":2500000,"text":{"Text":"negative"}}},'
        '{"Type":"WordBoundary","Data":{"Offset":3750000,"Duration":1800000,"text":{"Text":"sign"}}}'
        ']}';
    expect(parseEdgeWordBoundaryFrame(multiFrame), const [
      EdgeWordBoundary(offsetMs: 125, durationMs: 250, text: 'negative'),
      EdgeWordBoundary(offsetMs: 375, durationMs: 180, text: 'sign'),
    ]);

    // Non-metadata and malformed frames return empty list safely.
    expect(parseEdgeWordBoundaryFrame('Path:turn.end\r\n\r\n{}'), isEmpty);
    expect(parseEdgeWordBoundaryFrame('Path:audio.metadata\r\n\r\nnot-json'), isEmpty);
    expect(parseEdgeWordBoundaryFrame('no-separator'), isEmpty);
  });

  test('fetchEdgeTts sends muid cookie, enables wordBoundaryEnabled, and collects MP3 audio frames', () async {
    final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
    final fake = _FakeEdgeSocket([
      _audioFrame('X-RequestId:1\r\nPath:audio.metadata\r\n', [1, 2, 3]),
      _wordBoundaryFrame(500000, 2000000, '求'),
      _audioFrame('X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n', mp3),
      'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
    ]);
    Uri? capturedUri;
    Map<String, Object>? capturedHeaders;
    final res = await fetchEdgeTts(
      '求 x^2 < 4 的导数',
      voice: 'zh-CN-YunxiNeural',
      clock: () => DateTime.utc(2026, 12, 31, 10, 0, 0),
      idGenerator: () => '0123456789abcdef0123456789abcdef',
      connect: (uri, headers) async {
        capturedUri = uri;
        capturedHeaders = headers;
        return fake;
      },
    );

    expect(capturedUri?.queryParameters['Sec-MS-GEC'], hasLength(64));
    expect(capturedUri?.queryParameters['Sec-MS-GEC-Version'], '1-143.0.3650.75');
    expect(capturedHeaders?['Origin'], isNotEmpty);
    expect(capturedHeaders?['Cookie'], 'muid=0123456789ABCDEF0123456789ABCDEF;');
    expect(fake.sent, hasLength(2));
    expect(fake.sent[0], contains('Path:speech.config'));
    expect(fake.sent[0], contains('"wordBoundaryEnabled":"true"'));
    expect(fake.sent[0], contains('"sentenceBoundaryEnabled":"false"'));
    expect(fake.sent[1], contains('zh-CN-YunxiNeural'));
    expect(fake.sent[1], contains('x^2 &lt; 4'));
    expect(res.ext, 'mp3');
    expect(res.bytes, Uint8List.fromList(mp3));
    expect(fake.closed, isTrue);
  });

  test('fetchEdgeTtsWithTimings collects MP3 audio and real WordBoundary millisecond timings', () async {
    final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
    final fake = _FakeEdgeSocket([
      _wordBoundaryFrame(500000, 3000000, '注意'),
      _audioFrame('X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n', mp3.sublist(0, 4)),
      _wordBoundaryFrame(3500000, 2200000, '负号'),
      _audioFrame('X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n', mp3.sublist(4)),
      'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
    ]);
    final cache = EdgeTtsCache(maxEntries: 8);
    final res = await fetchEdgeTtsWithTimings(
      '注意负号',
      rate: '+25%',
      cache: cache,
      connect: (_, _) async => fake,
    );

    expect(fake.sent[0], contains('"wordBoundaryEnabled":"true"'));
    expect(fake.sent[1], contains("rate='+25%'"));
    expect(res.audio.ext, 'mp3');
    expect(res.audio.bytes, Uint8List.fromList(mp3));
    expect(res.boundaries, const [
      EdgeWordBoundary(offsetMs: 50, durationMs: 300, text: '注意'),
      EdgeWordBoundary(offsetMs: 350, durationMs: 220, text: '负号'),
    ]);
    expect(res.inferredDurationMs, 570);
  });

  test('EdgeTtsCache enforces bounded LRU eviction and promotes hits', () {
    final cache = EdgeTtsCache(maxEntries: 2);
    EdgeTtsSynthesisResult stub(int b) => EdgeTtsSynthesisResult(
      audio: CompanionVoiceAudio(Uint8List.fromList([b]), 'mp3'),
      boundaries: const [],
    );

    final k1 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '第一句');
    final k2 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '第二句');
    final k3 = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '第三句');

    expect(k1, '$edgeTtsDefaultVoice|+0%|第一句');
    expect(EdgeTtsCache.keyFor(voice: ' ', rate: ' ', text: '  第一句  '), k1);

    cache.put(k1, stub(1));
    cache.put(k2, stub(2));
    expect(cache.length, 2);

    // Access k1 so k2 becomes least-recently-used.
    expect(cache.get(k1)?.audio.bytes, Uint8List.fromList([1]));

    // Adding k3 evicts k2, keeping k1 and k3.
    cache.put(k3, stub(3));
    expect(cache.length, 2);
    expect(cache.peek(k1), isNotNull);
    expect(cache.peek(k2), isNull);
    expect(cache.peek(k3), isNotNull);
  });

  test('prefetchEdgeTts deduplicates in-flight requests and warms 0ms cache hits', () async {
    final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
    final cache = EdgeTtsCache(maxEntries: 8);
    final connectGate = Completer<EdgeTtsSocket>();
    var connectCalls = 0;

    Future<EdgeTtsSocket> connector(Uri uri, Map<String, Object> headers) {
      connectCalls++;
      return connectGate.future;
    }

    // Launch two concurrent prefetches + a concurrent fetchEdgeTts for the same text.
    final p1 = prefetchEdgeTts('预热这一步', rate: '+25%', cache: cache, connect: connector);
    final p2 = prefetchEdgeTts('  预热这一步  ', rate: '+25%', cache: cache, connect: connector);
    final f1 = fetchEdgeTts('预热这一步', rate: '+25%', cache: cache, connect: connector);
    expect(connectCalls, 1);

    connectGate.complete(
      _FakeEdgeSocket([
        _wordBoundaryFrame(1000000, 2500000, '预热'),
        _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]),
    );

    final results = await Future.wait([p1, p2]);
    final audio = await f1;
    expect(connectCalls, 1);
    expect(results[0]?.audio.bytes, Uint8List.fromList(mp3));
    expect(results[1]?.boundaries, const [EdgeWordBoundary(offsetMs: 100, durationMs: 250, text: '预热')]);
    expect(audio.bytes, Uint8List.fromList(mp3));

    // Subsequent fetchEdgeTts & fetchEdgeTtsWithTimings hit cache with zero network calls.
    final cachedAudio = await fetchEdgeTts(
      '预热这一步',
      rate: '+25%',
      cache: cache,
      connect: (_, _) => throw StateError('cache should have hit'),
    );
    final cachedTimed = await fetchEdgeTtsWithTimings(
      '预热这一步',
      rate: '+25%',
      cache: cache,
      connect: (_, _) => throw StateError('cache should have hit'),
    );
    expect(cachedAudio.bytes, Uint8List.fromList(mp3));
    expect(cachedTimed.boundaries, hasLength(1));
  });

  test('prefetchEdgeTts swallows errors silently and does not poison the cache', () async {
    final cache = EdgeTtsCache(maxEntries: 4);
    final failed = await prefetchEdgeTts(
      '失败测试',
      cache: cache,
      connect: (_, _) async => throw const SocketException('offline'),
    );
    expect(failed, isNull);
    expect(cache.isEmpty, isTrue);
  });

  test('cancelled fetchEdgeTts racing an in-flight prefetch aborts cleanly without breaking prefetch', () async {
    final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
    final cache = EdgeTtsCache(maxEntries: 4);
    final connectGate = Completer<EdgeTtsSocket>();
    final cancel = Completer<void>();

    final prefetchFuture = prefetchEdgeTts(
      '并发取消测试',
      cache: cache,
      connect: (_, _) => connectGate.future,
    );
    final fetchFuture = fetchEdgeTts(
      '并发取消测试',
      cancel: cancel.future,
      cache: cache,
      connect: (_, _) => throw StateError('should join in-flight prefetch'),
    );

    cancel.complete();
    await expectLater(fetchFuture, throwsA(isA<CompanionVoiceError>()));

    connectGate.complete(
      _FakeEdgeSocket([
        _wordBoundaryFrame(0, 1500000, '并发'),
        _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]),
    );
    final prefetched = await prefetchFuture;
    expect(prefetched?.audio.bytes, Uint8List.fromList(mp3));
    expect(cache.length, 1);
  });

  test('fetchEdgeTts rejects premature stream close before Path:turn.end', () async {
    final mp3 = [0x49, 0x44, 0x33, 0x03];
    final fake = _FakeEdgeSocket([
      _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
    ]);
    await expectLater(
      fetchEdgeTts('截断测试', connect: (_, _) async => fake),
      throwsA(isA<CompanionVoiceError>()),
    );
    expect(fake.closed, isTrue);
  });

  test('fetchEdgeTts throws CompanionVoiceError on empty audio so speaker falls back to system TTS', () async {
    final fake = _FakeEdgeSocket(['Path:turn.end\r\n\r\n']);
    await expectLater(
      fetchEdgeTts('测试', connect: (_, _) async => fake),
      throwsA(isA<CompanionVoiceError>()),
    );
  });

  test('fetchEdgeTts closes late-resolving socket on timeout and honors cancel signal', () async {
    final connectCompleter = Completer<EdgeTtsSocket>();
    final lateSocket = _FakeEdgeSocket(const [], autoClose: false);

    await expectLater(
      fetchEdgeTts(
        '超时测试',
        timeout: const Duration(milliseconds: 20),
        connect: (_, _) => connectCompleter.future,
      ),
      throwsA(isA<CompanionVoiceError>()),
    );
    connectCompleter.complete(lateSocket);
    await Future<void>.delayed(Duration.zero);
    expect(lateSocket.closed, isTrue);

    final cancel = Completer<void>();
    final activeSocket = _FakeEdgeSocket(const [], autoClose: false);
    final future = fetchEdgeTts(
      '中断测试',
      cancel: cancel.future,
      connect: (_, _) async => activeSocket,
    );
    await Future<void>.delayed(Duration.zero);
    cancel.complete();
    await expectLater(future, throwsA(isA<CompanionVoiceError>()));
    expect(activeSocket.closed, isTrue);
  });

  group('ReadAloudController speed, prefetch, and timing ticker', () {
    const channel = MethodChannel('dsh/companion_voice');
    late Directory tempDir;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tempDir = Directory.systemTemp.createTempSync('read-aloud-edge');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> emitNative(String type, String id) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
          (_) {},
        );

    for (final source in [CompanionVoiceSource.system, CompanionVoiceSource.edge]) {
      test('system playback uses the latest speed while waiting for $source settings', () async {
        if (source == CompanionVoiceSource.edge) {
          await expectLater(
            fetchEdgeTts('触发熔断', connect: (_, _) async => throw const EdgeTtsHttpException(403, 'Forbidden')),
            throwsA(isA<CompanionVoiceError>()),
          );
        }
        final spokenRate = Completer<double>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'speak') spokenRate.complete((call.arguments as Map)['rate'] as double);
          return call.method == 'ready' || call.method == 'speak';
        });
        final settings = _DelayedSpeechVoiceSettings();
        final container = ProviderContainer(
          overrides: [
            companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
            speechVoiceSettingsProvider.overrideWith(() => settings),
          ],
        );
        addTearDown(container.dispose);
        final ctrl = container.read(readAloudProvider.notifier);
        final reading = ctrl.toggle('loading-rate', '朗读这一句话。');
        await settings.requested.future;
        expect(container.read(readAloudProvider).playbackRate, 1.0);
        ctrl.setPlaybackRate(1.5);
        settings.selection.complete(CompanionVoiceSettings(source: source));
        await reading;
        expect(await spokenRate.future.timeout(const Duration(seconds: 2)), 1.5);
        expect(container.read(readAloudProvider).playbackRate, 1.5);
        if (source == CompanionVoiceSource.edge) {
          expect(edgeTtsDefaultRate, '+0%', reason: 'only Edge keeps the rate captured before loading');
        }
      });
    }

    test('setPlaybackRate clamps 0.75..1.5 and syncs edgeTtsDefaultRate', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(readAloudProvider.notifier);

      expect(container.read(readAloudProvider).playbackRate, 1.0);
      ctrl.setPlaybackRate(1.25);
      expect(container.read(readAloudProvider).playbackRate, 1.25);
      expect(edgeTtsDefaultRate, '+25%');

      ctrl.setPlaybackRate(0.2);
      expect(container.read(readAloudProvider).playbackRate, 0.75);
      expect(edgeTtsDefaultRate, '-25%');

      ctrl.setPlaybackRate(3.0);
      expect(container.read(readAloudProvider).playbackRate, 1.5);
      expect(edgeTtsDefaultRate, '+50%');
    });

    test('prefetch warms EdgeTtsCache silently, deduplicates calls, and skips non-Edge sources', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      var connectCalls = 0;
      final gate = Completer<EdgeTtsSocket>();

      final container = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(
              const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: 'zh-CN-XiaoxiaoNeural'),
            ),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) {
            connectCalls++;
            return gate.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.25);

      final f1 = ctrl.prefetch('step-2', '**第二步**：注意负号');
      final f2 = ctrl.prefetch('step-2', '**第二步**：注意负号');
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls, 1);

      gate.complete(
        _FakeEdgeSocket([
          _wordBoundaryFrame(200000, 2000000, '第二步'),
          _wordBoundaryFrame(2400000, 3000000, '注意负号'),
          _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await Future.wait([f1, f2]);
      expect(connectCalls, 1);

      final key = EdgeTtsCache.keyFor(voice: 'zh-CN-XiaoxiaoNeural', rate: '+25%', text: '第二步：注意负号');
      expect(edgeTtsCache.peek(key)?.boundaries, hasLength(2));

      // Non-Edge voice source skips prefetch cleanly.
      var systemConnectCalls = 0;
      final systemContainer = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.system)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) {
            systemConnectCalls++;
            throw StateError('should not fetch for system voice');
          }),
        ],
      );
      addTearDown(systemContainer.dispose);
      await systemContainer.read(readAloudProvider.notifier).prefetch('step-3', '不会预热');
      expect(systemConnectCalls, 0);
    });

    test('ticker advances elapsedMs & exposes activeBoundaries only while playing, stopping cleanly on stop', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final playedNativeId = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String?;
          if (id != null && !playedNativeId.isCompleted) {
            playedNativeId.complete(id);
          }
        }
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });

      // Pre-warm Edge cache so toggle hits 0ms cache without real network.
      final key = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: '注意负号');
      edgeTtsCache.put(
        key,
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
          boundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '注意'),
            EdgeWordBoundary(offsetMs: 250, durationMs: 300, text: '负号'),
          ],
        ),
      );

      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP call')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.0);
      await ctrl.toggle('msg-1', '注意负号', onError: (err) => fail('unexpected read-aloud error: $err'));

      final nativeId = await playedNativeId.future.timeout(const Duration(seconds: 5));
      expect(nativeId, isNotEmpty);

      await emitNative('start', nativeId);
      final waitClock = Stopwatch()..start();
      while (container.read(readAloudProvider).elapsedMs < 50 && waitClock.elapsed < const Duration(seconds: 3)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final playingState = container.read(readAloudProvider);
      expect(playingState.phase, ReadAloudPhase.playing);
      expect(playingState.elapsedMs, greaterThanOrEqualTo(50));
      expect(playingState.activeBoundaries, const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '注意'),
        EdgeWordBoundary(offsetMs: 250, durationMs: 300, text: '负号'),
      ]);

      ctrl.stop();
      final stoppedState = container.read(readAloudProvider);
      expect(stoppedState.phase, ReadAloudPhase.idle);
      expect(stoppedState.elapsedMs, 0);
      expect(stoppedState.activeBoundaries, isEmpty);
      expect(stoppedState.playbackRate, 1.0);

      // Confirm ticker is stopped (no further elapsedMs updates after stop).
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(container.read(readAloudProvider).elapsedMs, 0);
    });

    test('P1-7: prefetch breaks out of chunk loop immediately on stop() or setPlaybackRate()', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final longMarkdown =
          '第一段先写出已知条件和目标函数，再把边界点全部标出来。'
          '第二段把原函数拆成两个可微部分，分别求导并检查符号，不要遗漏内层导数。'
          '第三段代入临界点比较单调性变化，最后核对区间端点的取值并写出完整结论。';
      expect(chunkForSpeakerOut(longMarkdown).length, greaterThanOrEqualTo(2));

      // Case 1: stop() during chunk 1 aborts loop before chunk 2.
      var connectCalls1 = 0;
      final gate1 = Completer<EdgeTtsSocket>();
      final container1 = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) {
            connectCalls1++;
            return gate1.future;
          }),
        ],
      );
      addTearDown(container1.dispose);

      final ctrl1 = container1.read(readAloudProvider.notifier);
      final p1 = ctrl1.prefetch('msg-stop', longMarkdown);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls1, 1);

      ctrl1.stop();
      gate1.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await p1;
      expect(connectCalls1, 1);

      // Case 2: setPlaybackRate() during chunk 1 aborts loop before chunk 2.
      edgeTtsCache.clear();
      var connectCalls2 = 0;
      final gate2 = Completer<EdgeTtsSocket>();
      final container2 = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
          edgeTtsPrefetchConnectorProvider.overrideWithValue((uri, headers) {
            connectCalls2++;
            return gate2.future;
          }),
        ],
      );
      addTearDown(container2.dispose);

      final ctrl2 = container2.read(readAloudProvider.notifier);
      final p2 = ctrl2.prefetch('msg-rate', longMarkdown);
      await Future<void>.delayed(Duration.zero);
      expect(connectCalls2, 1);

      ctrl2.setPlaybackRate(1.5);
      gate2.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await p2;
      expect(connectCalls2, 1);
    });

    test('P1-7: mid-utterance setPlaybackRate preserves in-flight utterance rate and boundary lookups', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final playedNativeId = Completer<String>();
      final secondNativeId = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'play') {
          final id = (call.arguments as Map)['id'] as String;
          (playedNativeId.isCompleted ? secondNativeId : playedNativeId).complete(id);
        }
        return switch (call.method) {
          'ready' || 'play' || 'speak' => true,
          _ => null,
        };
      });

      const chunk1 = '第一句先完整检查已知边界条件、定义域与区间限制。';
      const chunk2 = '第二句把符号再核对一遍。';
      const fullText = '$chunk1$chunk2';
      expect(chunkForSpeakerOut(fullText), [chunk1, chunk2]);

      // Pre-warm chunk 1 at +0%; keep chunk 2 in-flight at +0% so SpeakerOut joins it
      // without real network and completes AFTER mid-utterance setPlaybackRate(1.5).
      edgeTtsCache.put(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk1),
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句')],
        ),
      );
      final chunk2Gate = Completer<EdgeTtsSynthesisResult>();
      edgeTtsCache.trackInFlight(
        EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: chunk2),
        chunk2Gate.future,
      );

      final container = ProviderContainer(
        overrides: [
          companionVoiceClientProvider.overrideWithValue(
            () => MockClient((_) async => throw StateError('unexpected HTTP call')),
          ),
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.0);
      await ctrl.toggle('msg-mid-rate', fullText, onError: (err) => fail('unexpected read-aloud error: $err'));

      final nativeId = await playedNativeId.future.timeout(const Duration(seconds: 5));
      expect(nativeId, isNotEmpty);
      await emitNative('start', nativeId);

      // Change playback rate mid-utterance: UI updates to 1.5, but active utterance stays pinned to +0%.
      ctrl.setPlaybackRate(1.5);
      expect(container.read(readAloudProvider).playbackRate, 1.5);
      expect(edgeTtsDefaultRate, '+0%');

      // Completing the +0% synthesis does not start the second playback clock.
      chunk2Gate.complete(
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList(mp3), 'mp3'),
          boundaries: const [EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '第二句')],
        ),
      );
      await emitNative('done', nativeId);
      final nextId = await secondNativeId.future.timeout(const Duration(seconds: 5));
      expect(container.read(readAloudProvider).activeBoundaries, const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '第一句'),
      ]);
      expect(container.read(readAloudProvider).boundariesComplete, isFalse);
      await emitNative('start', nextId);
      await Future<void>.delayed(Duration.zero);
      final playing = container.read(readAloudProvider);
      expect(playing.activeBoundaries.map((b) => b.text), ['第一句', '第二句']);
      expect(playing.activeBoundaries.last.durationMs, 250);
      expect(playing.boundariesComplete, isTrue);

      // Stopping the utterance applies the pending 1.5 (+50%) default rate for future utterances.
      ctrl.stop();
      expect(edgeTtsDefaultRate, '+50%');
    });
  });

  group('P1-7 EdgeTtsCache & connector concurrency regressions', () {
    test('deduplicates in-flight requests even when cancel != null and only aborts when all waiters cancel', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final cache = EdgeTtsCache(maxEntries: 4);
      final connectGate = Completer<EdgeTtsSocket>();
      var connectCalls = 0;

      Future<EdgeTtsSocket> connector(Uri uri, Map<String, Object> headers) {
        connectCalls++;
        return connectGate.future;
      }

      final cancel1 = Completer<void>();
      final cancel2 = Completer<void>();

      final f1 = fetchEdgeTts('共享连接', cancel: cancel1.future, cache: cache, connect: connector);
      final f2 = fetchEdgeTts('共享连接', cancel: cancel2.future, cache: cache, connect: connector);
      expect(connectCalls, 1);

      // Cancelling caller 1 must abort caller 1 without killing the shared WebSocket for caller 2.
      cancel1.complete();
      await expectLater(f1, throwsA(isA<CompanionVoiceError>()));

      final socket = _FakeEdgeSocket([
        _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      connectGate.complete(socket);
      final audio2 = await f2;
      expect(audio2.bytes, Uint8List.fromList(mp3));
      expect(connectCalls, 1);

      // When ALL cancellable waiters cancel, the underlying socket closes and a later caller opens fresh.
      final socketA = _FakeEdgeSocket(const [], autoClose: false);
      final socketB = _FakeEdgeSocket([
        _audioFrame('X-RequestId:2\r\nPath:audio\r\n', mp3),
        'X-RequestId:2\r\nPath:turn.end\r\n\r\n',
      ]);
      var seq = 0;
      Future<EdgeTtsSocket> seqConnector(Uri uri, Map<String, Object> headers) async =>
          (++seq == 1) ? socketA : socketB;

      final cA = Completer<void>();
      final cB = Completer<void>();
      final rA = fetchEdgeTts('全部取消', cancel: cA.future, cache: cache, connect: seqConnector);
      final rB = fetchEdgeTts('全部取消', cancel: cB.future, cache: cache, connect: seqConnector);
      await Future<void>.delayed(Duration.zero);
      expect(seq, 1);

      cA.complete();
      await expectLater(rA, throwsA(isA<CompanionVoiceError>()));
      expect(socketA.closed, isFalse);

      cB.complete();
      await expectLater(rB, throwsA(isA<CompanionVoiceError>()));
      expect(socketA.closed, isTrue);

      final fresh = await fetchEdgeTts('全部取消', cache: cache, connect: seqConnector);
      expect(seq, 2);
      expect(fresh.bytes, Uint8List.fromList(mp3));
    });

    test('EdgeTtsCache.trackInFlight does not resurrect stale entries after cache.clear()', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final cache = EdgeTtsCache(maxEntries: 4);
      final gate = Completer<EdgeTtsSocket>();

      final inFlight = prefetchEdgeTts('清空测试', cache: cache, connect: (_, _) => gate.future);
      await Future<void>.delayed(Duration.zero);

      cache.clear();
      gate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]),
      );

      final result = await inFlight;
      expect(result?.audio.bytes, Uint8List.fromList(mp3));
      expect(cache.isEmpty, isTrue);
    });

    test('_ioConnector closes HttpClient immediately when cancelled during handshake', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final accepted = Completer<Socket>();
        final serverClosed = Completer<void>();
        final sub = server.listen((clientSocket) {
          if (!accepted.isCompleted) accepted.complete(clientSocket);
          clientSocket.listen(
            (_) {},
            onDone: () {
              if (!serverClosed.isCompleted) serverClosed.complete();
            },
            onError: (_) {
              if (!serverClosed.isCompleted) serverClosed.complete();
            },
          );
        });
        addTearDown(() async {
          if (accepted.isCompleted) (await accepted.future).destroy();
          await sub.cancel();
          await server.close();
        });

        final cancel = Completer<void>();
        final connector = debugEdgeTtsIoConnector(const Duration(seconds: 20), cancel: cancel.future);
        final sw = Stopwatch()..start();
        final connectFuture = connector(Uri.parse('ws://127.0.0.1:${server.port}/ws'), const {});

        await accepted.future.timeout(const Duration(seconds: 2));
        cancel.complete();

        await expectLater(connectFuture, throwsA(anything));
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(2000));
        await serverClosed.future.timeout(const Duration(seconds: 2));
      }, _LoopbackHttpOverrides());
    });

    test('synchronous throw from custom connector produces no unhandled async errors even with cancel', () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          final cancel = Completer<void>()..complete();
          await expectLater(
            fetchEdgeTts(
              '同步异常测试',
              cancel: cancel.future,
              useCache: false,
              connect: (_, _) => throw StateError('sync connector boom'),
            ),
            throwsA(isA<CompanionVoiceError>()),
          );

          final pendingCancel = Completer<void>();
          await expectLater(
            fetchEdgeTts(
              '同步异常测试2',
              cancel: pendingCancel.future,
              useCache: false,
              connect: (_, _) => throw StateError('sync connector boom 2'),
            ),
            throwsA(isA<CompanionVoiceError>()),
          );
          pendingCancel.complete();
          await Future<void>.delayed(Duration.zero);
        },
        (err, _) => zoneErrors.add(err),
      );
      expect(zoneErrors, isEmpty);
    });
  });

  group('Edge TTS 403 circuit breaker, system TTS rate/flush, and playbackRate persistence', () {
    test('structured HTTP 403 trips 5-minute breaker, fails fast without socket, and auto-recovers after 5 minutes', () async {
      var now = DateTime.utc(2027, 1, 1, 14, 0, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      var connectCalls = 0;

      Future<EdgeTtsSocket> rejectingConnector(Uri uri, Map<String, Object> headers) async {
        connectCalls++;
        throw const WebSocketException(
          "Connection to 'https://speech.platform.bing.com' was not upgraded to websocket",
          HttpStatus.forbidden,
        );
      }

      // First call receives structured HTTP 403 and opens the 5-minute cooldown.
      await expectLater(
        fetchEdgeTtsWithTimings('第一句测试', useCache: false, connect: rejectingConnector),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(connectCalls, 1);
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts 403 cooldown'), isTrue);

      // Subsequent fetch & prefetch fail fast in 0ms without opening another socket.
      now = now.add(const Duration(seconds: 5));
      await expectLater(
        fetchEdgeTtsWithTimings('第二句测试', useCache: false, connect: rejectingConnector),
        throwsA(
          isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts 403 cooldown'),
        ),
      );
      expect(await prefetchEdgeTts('预热测试', connect: rejectingConnector), isNull);
      expect(connectCalls, 1);

      // Still blocked 1 second before the 5-minute cooldown expires.
      now = DateTime.utc(2027, 1, 1, 14, 4, 59);
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      await expectLater(
        fetchEdgeTtsWithTimings('临近恢复测试', useCache: false, connect: rejectingConnector),
        throwsA(
          isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts 403 cooldown'),
        ),
      );
      expect(connectCalls, 1);

      // At exactly +5 minutes, breaker closes automatically and probes live again.
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      now = DateTime.utc(2027, 1, 1, 14, 5, 0);
      expect(isEdgeTtsCircuitOpen(now), isFalse);
      final autoRecovered = await fetchEdgeTtsWithTimings(
        '五分钟后恢复',
        useCache: false,
        connect: (_, _) async {
          connectCalls++;
          return _FakeEdgeSocket([
            _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
            'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
          ]);
        },
      );
      expect(connectCalls, 2);
      expect(autoRecovered.audio.bytes, Uint8List.fromList(mp3));
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // Structured EdgeTtsHttpException(403), legacy WebSocketException message, and HttpException HTTP 403 all trip;
      // bypassCircuitBreaker: true (settings preview) probes live and resets on success.
      for (final err in <Object>[
        const EdgeTtsHttpException(403, 'Forbidden'),
        const WebSocketException(
          "Connection to 'https://speech.platform.bing.com' was not upgraded to websocket, HTTP status code: 403",
        ),
        const HttpException('Handshake rejected: HTTP status code: 403'),
      ]) {
        resetEdgeTtsCircuitBreaker();
        setEdgeTtsCircuitBreakerClock(() => now);
        await expectLater(
          fetchEdgeTtsWithTimings('触发403', useCache: false, connect: (_, _) async => throw err),
          throwsA(isA<CompanionVoiceError>()),
        );
        expect(isEdgeTtsCircuitOpen(now), isTrue, reason: 'expected breaker open for $err');

        final preview = await fetchEdgeTtsWithTimings(
          '试听恢复',
          useCache: false,
          bypassCircuitBreaker: true,
          connect: (_, _) async => _FakeEdgeSocket([
            _audioFrame('X-RequestId:2\r\nPath:audio\r\n', mp3),
            'X-RequestId:2\r\nPath:turn.end\r\n\r\n',
          ]),
        );
        expect(preview.audio.bytes, Uint8List.fromList(mp3));
        expect(isEdgeTtsCircuitOpen(now), isFalse);
      }
    });

    test('a cached settings preview probes the open circuit and only fresh audio closes it', () async {
      const sample = '试听示例';
      final key = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: sample);
      final cached = EdgeTtsSynthesisResult(
        audio: CompanionVoiceAudio(Uint8List.fromList([1]), 'mp3'),
        boundaries: const [],
      );
      edgeTtsCache.put(key, cached);
      await expectLater(
        fetchEdgeTts('触发熔断', connect: (_, _) async => throw const EdgeTtsHttpException(403, 'Forbidden')),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(await fetchEdgeTtsWithTimings(sample), same(cached));
      expect(isEdgeTtsCircuitOpen(), isTrue);

      var probes = 0;
      Future<EdgeTtsSocket> connect(Uri _, Map<String, Object> headers) async {
        probes++;
        if (probes == 1) throw const SocketException('offline');
        return _FakeEdgeSocket([
          _audioFrame('X-RequestId:p\r\nPath:audio\r\n', [2]),
          'X-RequestId:p\r\nPath:turn.end\r\n\r\n',
        ]);
      }

      await expectLater(
        fetchEdgeTtsWithTimings(sample, connect: connect, bypassCircuitBreaker: true),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(probes, 1);
      expect(isEdgeTtsCircuitOpen(), isTrue);
      final preview = await fetchEdgeTtsWithTimings(sample, connect: connect, bypassCircuitBreaker: true);
      expect(probes, 2);
      expect(preview.audio.bytes, [2]);
      expect(isEdgeTtsCircuitOpen(), isFalse);
    });

    test('real loopback HTTP 403 response through _ioConnector trips structured circuit breaker', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        var hits = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sub = server.listen((req) async {
          hits++;
          req.response
            ..statusCode = HttpStatus.forbidden
            ..write('Forbidden');
          await req.response.close();
        });
        addTearDown(() async {
          await sub.cancel();
          await server.close(force: true);
        });

        final now = DateTime.utc(2027, 1, 1, 14, 10, 0);
        final ioConnector = debugEdgeTtsIoConnector(const Duration(seconds: 5));
        Future<EdgeTtsSocket> loopbackConnector(Uri _, Map<String, Object> headers) =>
            ioConnector(Uri.parse('ws://127.0.0.1:${server.port}/edge'), headers);

        await expectLater(
          fetchEdgeTtsWithTimings(
            '本地403握手',
            useCache: false,
            clock: () => now,
            connect: loopbackConnector,
          ),
          throwsA(isA<CompanionVoiceError>()),
        );
        expect(hits, 1);
        expect(isEdgeTtsCircuitOpen(now), isTrue);

        await expectLater(
          fetchEdgeTtsWithTimings(
            '本地熔断快速失败',
            useCache: false,
            clock: () => now.add(const Duration(seconds: 10)),
            connect: loopbackConnector,
          ),
          throwsA(
            isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts 403 cooldown'),
          ),
        );
        expect(hits, 1);
      }, _LoopbackHttpOverrides());
    });

    test('non-403 errors (single timeout, single socket, non-403 HTTP status, incidental "403" text) never trip breaker', () async {
      final now = DateTime.utc(2027, 1, 1, 14, 20, 0);
      setEdgeTtsCircuitBreakerClock(() => now);

      // A single transient connect timeout must not trip the circuit breaker.
      await expectLater(
        fetchEdgeTtsWithTimings(
          '超时测试',
          useCache: false,
          timeout: const Duration(milliseconds: 15),
          connect: (_, _) => Completer<EdgeTtsSocket>().future,
        ),
        throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // A single transient SocketException (even mentioning "403") must not trip the breaker.
      resetEdgeTtsCircuitBreaker();
      setEdgeTtsCircuitBreakerClock(() => now);
      await expectLater(
        fetchEdgeTtsWithTimings(
          '单次Socket异常',
          useCache: false,
          connect: (_, _) async => throw const SocketException(
            "Failed host lookup: '403.speech.bing.com' (OS Error: errno = 403)",
          ),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // Non-403 non-socket errors (including incidental "403" / "Forbidden" strings) never trip breaker.
      final non403Errors = <Object>[
        const HandshakeException('TLS handshake error 403 Forbidden'),
        StateError('text mentions 403 Forbidden'),
        const WebSocketException(
          "Connection to 'https://proxy:403/ws' was not upgraded to websocket",
          HttpStatus.badGateway,
        ),
        const WebSocketException(
          "Connection to 'https://speech.platform.bing.com' was not upgraded to websocket",
          HttpStatus.tooManyRequests,
        ),
        const WebSocketException("Connection to 'https://example.com/403' failed"),
        const WebSocketException('Forbidden control frame'),
        const HttpException('Connection closed before full header for https://host:403/path'),
        const HttpException('Unexpected 403 bytes in payload'),
        const EdgeTtsHttpException(503, 'upstream 403 mention'),
      ];

      for (final err in non403Errors) {
        await expectLater(
          fetchEdgeTtsWithTimings('非403测试', useCache: false, connect: (_, _) async => throw err),
          throwsA(isA<CompanionVoiceError>()),
        );
        expect(isEdgeTtsCircuitOpen(now), isFalse, reason: 'unexpected breaker trip for $err');
      }

      // Premature close & empty reply also never trip breaker.
      await expectLater(
        fetchEdgeTtsWithTimings(
          '空音频',
          useCache: false,
          connect: (_, _) async => _FakeEdgeSocket(['Path:turn.end\r\n\r\n']),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);
    });

    test('connect timeout is split from synthesis stream timeout (default 2.5s <= 3s) and closes late sockets', () async {
      expect(edgeTtsDefaultConnectTimeout, const Duration(milliseconds: 2500));
      expect(edgeTtsDefaultConnectTimeout, lessThanOrEqualTo(const Duration(seconds: 3)));

      // 1. Stalled handshake times out at connectTimeout (30ms), NOT the 20s stream timeout.
      final connectGate = Completer<EdgeTtsSocket>();
      final lateSocket = _FakeEdgeSocket(const [], autoClose: false);
      final sw = Stopwatch()..start();
      await expectLater(
        fetchEdgeTtsWithTimings(
          '握手超时拆分',
          useCache: false,
          timeout: const Duration(seconds: 20),
          connectTimeout: const Duration(milliseconds: 30),
          connect: (_, _) => connectGate.future,
        ),
        throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
      connectGate.complete(lateSocket);
      await Future<void>.delayed(Duration.zero);
      expect(lateSocket.closed, isTrue);

      // 2. Fast handshake (< connectTimeout) followed by slower stream (> connectTimeout, < timeout) succeeds!
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      final slowStreamSocket = _FakeEdgeSocket(const [], autoClose: false);
      final resFuture = fetchEdgeTtsWithTimings(
        '流式预算独立',
        useCache: false,
        timeout: const Duration(seconds: 2),
        connectTimeout: const Duration(milliseconds: 35),
        connect: (_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return slowStreamSocket;
        },
      );
      // Wait well past connectTimeout (35ms) before delivering audio + turn.end.
      await Future<void>.delayed(const Duration(milliseconds: 70));
      slowStreamSocket._ctrl
        ..add(_audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3))
        ..add('X-RequestId:1\r\nPath:turn.end\r\n\r\n');
      unawaited(slowStreamSocket._ctrl.close());
      final result = await resFuture;
      expect(result.audio.bytes, Uint8List.fromList(mp3));

      // 3. Cached production path (useCache: true) also forwards connectTimeout.
      final cachedGate = Completer<EdgeTtsSocket>();
      final swCached = Stopwatch()..start();
      await expectLater(
        fetchEdgeTtsWithTimings(
          '缓存路径握手超时',
          useCache: true,
          timeout: const Duration(seconds: 20),
          connectTimeout: const Duration(milliseconds: 30),
          connect: (_, _) => cachedGate.future,
        ),
        throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
      );
      swCached.stop();
      expect(swCached.elapsedMilliseconds, lessThan(2000));

      // 4. Real loopback ServerSocket stalling HTTP upgrade aborts cleanly at connectTimeout.
      await HttpOverrides.runWithHttpOverrides(() async {
        final accepted = <Socket>[];
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final sub = server.listen(accepted.add);
        addTearDown(() async {
          await sub.cancel();
          for (final s in accepted) {
            s.destroy();
          }
          await server.close();
        });
        final ioConnector = debugEdgeTtsIoConnector(const Duration(milliseconds: 60));
        final swIo = Stopwatch()..start();
        await expectLater(
          fetchEdgeTtsWithTimings(
            '真实环回握手超时',
            useCache: false,
            timeout: const Duration(seconds: 20),
            connectTimeout: const Duration(milliseconds: 60),
            connect: (_, headers) => ioConnector(Uri.parse('ws://127.0.0.1:${server.port}/edge'), headers),
          ),
          throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
        );
        swIo.stop();
        expect(swIo.elapsedMilliseconds, lessThan(2000));
        expect(accepted, isNotEmpty);
      }, _LoopbackHttpOverrides());
    });

    test('consecutive SocketException / connect-timeout failures trip 60s network cooldown and auto-recover at +60s', () async {
      var now = DateTime.utc(2027, 1, 1, 15, 0, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      var connectCalls = 0;

      // Failure 1: connect timeout -> streak = 1, breaker remains closed.
      await expectLater(
        fetchEdgeTtsWithTimings(
          '网络抖动1',
          useCache: false,
          timeout: const Duration(seconds: 20),
          connectTimeout: const Duration(milliseconds: 20),
          connect: (_, _) {
            connectCalls++;
            return Completer<EdgeTtsSocket>().future;
          },
        ),
        throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
      );
      expect(connectCalls, 1);
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // Failure 2 (within 60s): SocketException -> streak = 2, opens 60s network cooldown.
      now = now.add(const Duration(seconds: 3));
      await expectLater(
        fetchEdgeTtsWithTimings(
          '网络断连2',
          useCache: false,
          connect: (_, _) async {
            connectCalls++;
            throw const SocketException('Network is unreachable');
          },
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(connectCalls, 2);
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts network cooldown'), isTrue);

      // Subsequent fetch & prefetch fail fast in 0ms without opening any socket.
      now = now.add(const Duration(seconds: 10));
      await expectLater(
        fetchEdgeTtsWithTimings(
          '熔断快速失败',
          useCache: false,
          connect: (_, _) async {
            connectCalls++;
            throw StateError('should fail fast during 60s network cooldown');
          },
        ),
        throwsA(
          isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts network cooldown'),
        ),
      );
      expect(await prefetchEdgeTts('预热快速跳过', connect: (_, _) => throw StateError('no socket')), isNull);
      expect(connectCalls, 2);

      // Still blocked at +59s from trip time (15:00:03 + 59s = 15:01:02).
      now = DateTime.utc(2027, 1, 1, 15, 1, 2);
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      // Auto-recovers at exactly +60s (15:01:03), NOT 5 minutes.
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      now = DateTime.utc(2027, 1, 1, 15, 1, 3);
      expect(isEdgeTtsCircuitOpen(now), isFalse);
      final recovered = await fetchEdgeTtsWithTimings(
        '六十秒后恢复',
        useCache: false,
        connect: (_, _) async {
          connectCalls++;
          return _FakeEdgeSocket([
            _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
            'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
          ]);
        },
      );
      expect(connectCalls, 3);
      expect(recovered.audio.bytes, Uint8List.fromList(mp3));
      expect(isEdgeTtsCircuitOpen(now), isFalse);
    });

    test('network cooldown guards: cancels, spaced failures, success resets, late pre-trip success, and 403 precedence', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      var now = DateTime.utc(2027, 1, 1, 15, 10, 0);
      setEdgeTtsCircuitBreakerClock(() => now);

      // 1. User cancellation during connect NEVER counts toward network failure streak.
      for (var i = 0; i < 3; i++) {
        final cancel = Completer<void>();
        final req = fetchEdgeTtsWithTimings(
          '用户取消$i',
          useCache: false,
          cancel: cancel.future,
          connect: (_, _) => Completer<EdgeTtsSocket>().future,
        );
        cancel.complete();
        await expectLater(req, throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'cancelled')));
      }
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 2. Two SocketExceptions separated by >60s do NOT trip the breaker.
      await expectLater(
        fetchEdgeTtsWithTimings('间隔失败1', useCache: false, connect: (_, _) async => throw const SocketException('blip')),
        throwsA(isA<CompanionVoiceError>()),
      );
      now = now.add(const Duration(seconds: 61));
      await expectLater(
        fetchEdgeTtsWithTimings('间隔失败2', useCache: false, connect: (_, _) async => throw const SocketException('blip')),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 3. A successful synthesis resets the streak so a subsequent single failure does not trip.
      await fetchEdgeTtsWithTimings(
        '中间成功',
        useCache: false,
        connect: (_, _) async => _FakeEdgeSocket([
          _audioFrame('X-RequestId:1\r\nPath:audio\r\n', mp3),
          'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await expectLater(
        fetchEdgeTtsWithTimings('成功后单次失败', useCache: false, connect: (_, _) async => throw const SocketException('blip')),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 4. Late pre-trip concurrent success cannot clear a newly opened 60s network cooldown;
      //    only a post-trip bypassCircuitBreaker probe clears it.
      resetEdgeTtsCircuitBreaker();
      setEdgeTtsCircuitBreakerClock(() => now);
      final earlyGate = Completer<EdgeTtsSocket>();
      final earlyReq = fetchEdgeTtsWithTimings('早发并发', useCache: false, connect: (_, _) => earlyGate.future);
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings('连续断网$i', useCache: false, connect: (_, _) async => throw const SocketException('offline')),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      earlyGate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:e\r\nPath:audio\r\n', mp3),
          'X-RequestId:e\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await earlyReq;
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      await fetchEdgeTtsWithTimings(
        '探测恢复',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) async => _FakeEdgeSocket([
          _audioFrame('X-RequestId:p\r\nPath:audio\r\n', mp3),
          'X-RequestId:p\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 5. Active 5-minute 403 cooldown is never downgraded to a 60s network cooldown by preview SocketExceptions.
      resetEdgeTtsCircuitBreaker();
      setEdgeTtsCircuitBreakerClock(() => now);
      await expectLater(
        fetchEdgeTtsWithTimings('先403', useCache: false, connect: (_, _) async => throw const EdgeTtsHttpException(403)),
        throwsA(isA<CompanionVoiceError>()),
      );
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings(
            '预览断网$i',
            useCache: false,
            bypassCircuitBreaker: true,
            connect: (_, _) async => throw const SocketException('offline'),
          ),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      // At +2 minutes, 403 cooldown must STILL be open with 'edge-tts 403 cooldown' (not expired at +60s).
      now = now.add(const Duration(minutes: 2));
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      await expectLater(
        fetchEdgeTtsWithTimings('保持403冷却', useCache: false, connect: (_, _) => throw StateError('blocked')),
        throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts 403 cooldown')),
      );

      // 6. Stale pre-trip failure R3 settling while a post-trip bypass probe P is in flight
      //    must NOT bump _edgeTtsCircuitEpoch or prevent P from clearing the cooldown.
      resetEdgeTtsCircuitBreaker();
      now = DateTime.utc(2027, 1, 1, 15, 20, 0);
      setEdgeTtsCircuitBreakerClock(() => now);

      final r3Gate = Completer<EdgeTtsSocket>();
      final r3 = fetchEdgeTtsWithTimings('早发慢失败R3', useCache: false, connect: (_, _) => r3Gate.future);
      // R1 and R2 fail consecutively and open the 60s network cooldown (epoch -> 1).
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings('触发冷却$i', useCache: false, connect: (_, _) async => throw const SocketException('offline')),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      // Post-trip recovery probe P starts AFTER the cooldown opened (circuitEpochAtStart == 1).
      now = now.add(const Duration(seconds: 5));
      final probeGate = Completer<EdgeTtsSocket>();
      final probe = fetchEdgeTtsWithTimings(
        '恢复探测P',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) => probeGate.future,
      );

      // While P is still in flight, stale pre-trip R3 fails with SocketException at +10s.
      now = now.add(const Duration(seconds: 5));
      r3Gate.completeError(const SocketException('stale pre-trip failure'));
      await expectLater(r3, throwsA(isA<CompanionVoiceError>()));
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      // P succeeds with fresh audio and MUST still clear the cooldown cleanly.
      probeGate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:p2\r\nPath:audio\r\n', mp3),
          'X-RequestId:p2\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      final probeRes = await probe;
      expect(probeRes.audio.bytes, Uint8List.fromList(mp3));
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 7. Shorter non-extending network failure during an active 5-minute 403 cooldown
      //    must NOT bump _edgeTtsCircuitEpoch or block an in-flight 403 recovery probe.
      resetEdgeTtsCircuitBreaker();
      now = DateTime.utc(2027, 1, 1, 15, 30, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      await expectLater(
        fetchEdgeTtsWithTimings('先403冷却', useCache: false, connect: (_, _) async => throw const EdgeTtsHttpException(403)),
        throwsA(isA<CompanionVoiceError>()),
      );
      final probe403Gate = Completer<EdgeTtsSocket>();
      final probe403 = fetchEdgeTtsWithTimings(
        '403探测P',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) => probe403Gate.future,
      );
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings(
            '并发断网$i',
            useCache: false,
            bypassCircuitBreaker: true,
            connect: (_, _) async => throw const SocketException('offline'),
          ),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      probe403Gate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:p403\r\nPath:audio\r\n', mp3),
          'X-RequestId:p403\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await probe403;
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 8. Concurrent stale network failures started BEFORE a newer request succeeded
      //    must NOT trip the 60s cooldown (_edgeTtsSuccessEpoch guard).
      resetEdgeTtsCircuitBreaker();
      now = DateTime.utc(2027, 1, 1, 15, 35, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      final staleFail1 = Completer<EdgeTtsSocket>();
      final staleFail2 = Completer<EdgeTtsSocket>();
      final f1 = fetchEdgeTtsWithTimings('陈旧并发失败1', useCache: false, connect: (_, _) => staleFail1.future);
      final f2 = fetchEdgeTtsWithTimings('陈旧并发失败2', useCache: false, connect: (_, _) => staleFail2.future);
      // Newer request succeeds and advances _edgeTtsSuccessEpoch.
      await fetchEdgeTtsWithTimings(
        '更新成功请求',
        useCache: false,
        connect: (_, _) async => _FakeEdgeSocket([
          _audioFrame('X-RequestId:ok\r\nPath:audio\r\n', mp3),
          'X-RequestId:ok\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      staleFail1.completeError(const SocketException('stale 1'));
      staleFail2.completeError(const SocketException('stale 2'));
      await expectLater(f1, throwsA(isA<CompanionVoiceError>()));
      await expectLater(f2, throwsA(isA<CompanionVoiceError>()));
      expect(isEdgeTtsCircuitOpen(now), isFalse, reason: 'stale pre-success failures must not trip cooldown');

      // 9. Post-handshake stream timeouts (connected == true) never trip the connect-failure breaker.
      resetEdgeTtsCircuitBreaker();
      setEdgeTtsCircuitBreakerClock(() => now);
      for (var i = 0; i < 2; i++) {
        final stalledStream = _FakeEdgeSocket(const [], autoClose: false);
        await expectLater(
          fetchEdgeTtsWithTimings(
            '连接后流超时$i',
            useCache: false,
            timeout: const Duration(milliseconds: 35),
            connectTimeout: const Duration(seconds: 2),
            connect: (_, _) async => stalledStream,
          ),
          throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts timeout')),
        );
      }
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 10. Cancel-induced SocketException (wasAborted == true) throws cancelled and never counts as network failure.
      resetEdgeTtsCircuitBreaker();
      setEdgeTtsCircuitBreakerClock(() => now);
      for (var i = 0; i < 2; i++) {
        final cancel = Completer<void>();
        final sockGate = Completer<EdgeTtsSocket>();
        final req = fetchEdgeTtsWithTimings(
          '取消引发断连$i',
          useCache: false,
          cancel: cancel.future,
          connect: (_, _) => sockGate.future,
        );
        cancel.complete();
        sockGate.completeError(const SocketException('aborted by cancel'));
        await expectLater(req, throwsA(isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'cancelled')));
      }
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 11. Single bypassCircuitBreaker failure during open network cooldown must NOT extend cooldown or block probe.
      resetEdgeTtsCircuitBreaker();
      now = DateTime.utc(2027, 1, 1, 15, 40, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings('开冷却$i', useCache: false, connect: (_, _) async => throw const SocketException('down')),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      now = now.add(const Duration(seconds: 20));
      final probeNetGate = Completer<EdgeTtsSocket>();
      final probeNet = fetchEdgeTtsWithTimings(
        '并发恢复探测',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) => probeNetGate.future,
      );
      now = now.add(const Duration(seconds: 5));
      await expectLater(
        fetchEdgeTtsWithTimings(
          '单次预览失败',
          useCache: false,
          bypassCircuitBreaker: true,
          connect: (_, _) async => throw const SocketException('transient'),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      probeNetGate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:pn\r\nPath:audio\r\n', mp3),
          'X-RequestId:pn\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await probeNet;
      expect(isEdgeTtsCircuitOpen(now), isFalse);

      // 12. Backward wall-clock jump clears wedged cooldown; stale pre-trip 403 after recovery does not re-open it.
      resetEdgeTtsCircuitBreaker();
      now = DateTime.utc(2027, 1, 1, 15, 50, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      final stale403Gate = Completer<EdgeTtsSocket>();
      final stale403 = fetchEdgeTtsWithTimings('早发403', useCache: false, connect: (_, _) => stale403Gate.future);
      await expectLater(
        fetchEdgeTtsWithTimings('立即403', useCache: false, connect: (_, _) async => throw const EdgeTtsHttpException(403)),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isTrue);
      // Backward NTP jump resets cooldown cleanly.
      expect(isEdgeTtsCircuitOpen(now.subtract(const Duration(minutes: 10))), isFalse);
      // Re-trip, recover with newer probe, then let stale pre-trip 403 settle -> must stay closed.
      await expectLater(
        fetchEdgeTtsWithTimings('再403', useCache: false, connect: (_, _) async => throw const EdgeTtsHttpException(403)),
        throwsA(isA<CompanionVoiceError>()),
      );
      await fetchEdgeTtsWithTimings(
        '403后恢复',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) async => _FakeEdgeSocket([
          _audioFrame('X-RequestId:r403\r\nPath:audio\r\n', mp3),
          'X-RequestId:r403\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      stale403Gate.completeError(const EdgeTtsHttpException(403));
      await expectLater(stale403, throwsA(isA<CompanionVoiceError>()));
      expect(isEdgeTtsCircuitOpen(now), isFalse);
    });

    test('concurrent request started before a 403 trip completing late does not clear the new cooldown window', () async {
      final mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];
      var now = DateTime.utc(2027, 1, 1, 14, 30, 0);
      setEdgeTtsCircuitBreakerClock(() => now);

      // Request A starts BEFORE the 403 trip and waits on a gate.
      final gateA = Completer<EdgeTtsSocket>();
      var connectCalls = 0;
      final reqA = fetchEdgeTtsWithTimings(
        '并发早发句子A',
        useCache: false,
        connect: (_, _) {
          connectCalls++;
          return gateA.future;
        },
      );

      // Request B starts at +1s and hits HTTP 403, tripping a 5-minute breaker.
      now = now.add(const Duration(seconds: 1));
      await expectLater(
        fetchEdgeTtsWithTimings(
          '并发失败句子B',
          useCache: false,
          connect: (_, _) async {
            connectCalls++;
            throw const WebSocketException('not upgraded', HttpStatus.forbidden);
          },
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      // Request A now resolves late and succeeds at +2s; it MUST NOT clear the open breaker.
      now = now.add(const Duration(seconds: 1));
      gateA.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:a\r\nPath:audio\r\n', mp3),
          'X-RequestId:a\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      final resultA = await reqA;
      expect(resultA.audio.bytes, Uint8List.fromList(mp3));
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      // Follow-up request C still fails fast without touching the network.
      final callsBeforeC = connectCalls;
      await expectLater(
        fetchEdgeTtsWithTimings(
          '熔断期间句子C',
          useCache: false,
          connect: (_, _) async {
            connectCalls++;
            throw StateError('should fail fast');
          },
        ),
        throwsA(
          isA<CompanionVoiceError>().having((e) => e.reason, 'reason', 'edge-tts 403 cooldown'),
        ),
      );
      expect(connectCalls, callsBeforeC);

      // Even under a frozen clock (same timestamp), a pre-trip concurrent success cannot clear the breaker.
      resetEdgeTtsCircuitBreaker();
      final frozen = DateTime.utc(2027, 1, 1, 15, 0, 0);
      setEdgeTtsCircuitBreakerClock(() => frozen);
      final frozenGate = Completer<EdgeTtsSocket>();
      final preTrip = fetchEdgeTtsWithTimings('同刻早发', useCache: false, connect: (_, _) => frozenGate.future);
      await expectLater(
        fetchEdgeTtsWithTimings(
          '同刻403',
          useCache: false,
          connect: (_, _) async => throw const EdgeTtsHttpException(403),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      frozenGate.complete(
        _FakeEdgeSocket([
          _audioFrame('X-RequestId:f\r\nPath:audio\r\n', mp3),
          'X-RequestId:f\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      await preTrip;
      expect(isEdgeTtsCircuitOpen(frozen), isTrue);

      // Only a request initiated AFTER the trip (bypass probe) clears the breaker on success.
      await fetchEdgeTtsWithTimings(
        '熔断后探测成功',
        useCache: false,
        bypassCircuitBreaker: true,
        connect: (_, _) async => _FakeEdgeSocket([
          _audioFrame('X-RequestId:p\r\nPath:audio\r\n', mp3),
          'X-RequestId:p\r\nPath:turn.end\r\n\r\n',
        ]),
      );
      expect(isEdgeTtsCircuitOpen(frozen), isFalse);
    });

    test('ReadAloudController forwards playbackRate to system TTS and flushes only the first chunk of each utterance', () async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('dsh/companion_voice');
      final speakCalls = <Map<Object?, Object?>>[];
      final tempDir = await Directory.systemTemp.createTemp('dsh-sys-rate-');
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          speakCalls.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return switch (call.method) {
          'ready' || 'speak' || 'play' => true,
          _ => null,
        };
      });

      Future<void> emitNative(String type, String id) =>
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': type, 'id': id})),
            (_) {},
          );

      final container = ProviderContainer(
        overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.system)),
          ),
        ],
      );
      addTearDown(container.dispose);

      const longStep1 = '第一句先完整讲解切线斜率的几何意义与割线极限过程。第二句再看导数的定义与单调性判定。';
      const longStep2 = '第二步骤先列出导数为零的方程并找出全部临界点位置。再代入区间端点比较最大值与最小值。';
      const longStep3 = '切回上一步重新仔细检查每一项的正负号与边界条件。确认区间端点取值没有遗漏。';

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.5);
      await ctrl.toggle('step-1', longStep1);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(speakCalls.length, greaterThanOrEqualTo(2));
      expect(speakCalls[0]['rate'], closeTo(1.5, 1e-6));
      expect(speakCalls[0]['flush'], isTrue);
      expect(speakCalls[1]['rate'], closeTo(1.5, 1e-6));
      expect(speakCalls[1]['flush'], isFalse);

      // Complete step-1 naturally so ReadAloudController returns to idle without calling stop().
      for (final call in List<Map<Object?, Object?>>.of(speakCalls)) {
        await emitNative('done', call['id'] as String);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

      // Starting a fresh utterance after natural completion still flushes only its first chunk.
      final beforeSecond = speakCalls.length;
      await ctrl.toggle('step-2', longStep2);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(speakCalls.length, greaterThanOrEqualTo(beforeSecond + 2));
      expect(speakCalls[beforeSecond]['flush'], isTrue);
      expect(speakCalls[beforeSecond]['rate'], closeTo(1.5, 1e-6));
      expect(speakCalls[beforeSecond + 1]['flush'], isFalse);
      expect(speakCalls[beforeSecond + 1]['rate'], closeTo(1.5, 1e-6));

      // Interrupting mid-utterance also sends flush=true on the replacement's first chunk only.
      final beforeThird = speakCalls.length;
      await ctrl.toggle('step-3', longStep3);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(speakCalls.length, greaterThanOrEqualTo(beforeThird + 2));
      expect(speakCalls[beforeThird]['flush'], isTrue);
      expect(speakCalls[beforeThird]['rate'], closeTo(1.5, 1e-6));
      expect(speakCalls[beforeThird + 1]['flush'], isFalse);
      expect(speakCalls[beforeThird + 1]['rate'], closeTo(1.5, 1e-6));
    });

    test('open Edge TTS 403 breaker triggers instant system TTS fallback with rate and first-chunk flush', () async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('dsh/companion_voice');
      final speakCalls = <Map<Object?, Object?>>[];
      final tempDir = await Directory.systemTemp.createTemp('dsh-edge-fallback-');
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          final args = Map<Object?, Object?>.from(call.arguments as Map);
          speakCalls.add(args);
          scheduleMicrotask(() async {
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': 'start', 'id': args['id']})),
              (_) {},
            );
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': 'done', 'id': args['id']})),
              (_) {},
            );
          });
        }
        return switch (call.method) {
          'ready' || 'speak' || 'play' => true,
          _ => null,
        };
      });

      // Trip the 403 breaker before starting an Edge TTS read-aloud session.
      final now = DateTime.utc(2027, 1, 1, 16, 0, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      await expectLater(
        fetchEdgeTtsWithTimings(
          '触发熔断',
          useCache: false,
          connect: (_, _) async => throw const WebSocketException('not upgraded', HttpStatus.forbidden),
        ),
        throwsA(isA<CompanionVoiceError>()),
      );
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      final container = ProviderContainer(
        overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(readAloudProvider.notifier);
      ctrl.setPlaybackRate(1.25);
      await ctrl.toggle(
        'edge-403-step',
        '第一句先完整讲解切线斜率的几何意义与割线极限过程。第二句再看导数的定义与单调性判定。',
      );

      final wait = Stopwatch()..start();
      while (speakCalls.length < 2 && wait.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(container.read(speechSpeakerProvider).lastError, 'edge-tts 403 cooldown');
      expect(speakCalls.length, greaterThanOrEqualTo(2));
      expect(speakCalls[0]['flush'], isTrue);
      expect(speakCalls[0]['rate'], closeTo(1.25, 1e-6));
      expect(speakCalls[1]['flush'], isFalse);
      expect(speakCalls[1]['rate'], closeTo(1.25, 1e-6));
    });

    test('open Edge TTS 60s network cooldown triggers instant system TTS fallback without stalling', () async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('dsh/companion_voice');
      final speakCalls = <Map<Object?, Object?>>[];
      final tempDir = await Directory.systemTemp.createTemp('dsh-edge-net-fallback-');
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          final args = Map<Object?, Object?>.from(call.arguments as Map);
          speakCalls.add(args);
          scheduleMicrotask(() async {
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': 'start', 'id': args['id']})),
              (_) {},
            );
            await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(MethodCall('event', {'type': 'done', 'id': args['id']})),
              (_) {},
            );
          });
        }
        return switch (call.method) {
          'ready' || 'speak' || 'play' => true,
          _ => null,
        };
      });

      final now = DateTime.utc(2027, 1, 1, 16, 15, 0);
      setEdgeTtsCircuitBreakerClock(() => now);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          fetchEdgeTtsWithTimings(
            '触发网络熔断$i',
            useCache: false,
            connect: (_, _) async => throw const SocketException('Network is unreachable'),
          ),
          throwsA(isA<CompanionVoiceError>()),
        );
      }
      expect(isEdgeTtsCircuitOpen(now), isTrue);

      final container = ProviderContainer(
        overrides: [
          companionVoiceFolderProvider.overrideWithValue(() async => tempDir),
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.edge)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final sw = Stopwatch()..start();
      await container.read(readAloudProvider.notifier).toggle('edge-net-step', '网络冷却期间直接回退系统朗读。');
      while (speakCalls.isEmpty && sw.elapsed < const Duration(seconds: 2)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(1000));
      expect(container.read(speechSpeakerProvider).lastError, 'edge-tts network cooldown');
      expect(speakCalls, hasLength(1));
      expect(speakCalls.single['flush'], isTrue);
    });

    test('ReadAloudController persists playbackRate under speech_read_aloud_rate_v1 and restores on restart', () async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('dsh/companion_voice');
      final speakCalls = <Map<Object?, Object?>>[];
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'speak') {
          speakCalls.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return switch (call.method) {
          'ready' || 'speak' || 'play' => true,
          _ => null,
        };
      });

      // Session 1: change rate rapidly and ensure the final value is persisted under the sole key.
      final c1 = ProviderContainer();
      final ctrl1 = c1.read(readAloudProvider.notifier);
      ctrl1.setPlaybackRate(0.75);
      ctrl1.setPlaybackRate(1.25);
      await ctrl1.flushPlaybackRatePersistence();
      c1.dispose();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble(ReadAloudController.playbackRatePrefKey), closeTo(1.25, 1e-6));

      // Session 2 (simulated app restart): fresh container automatically restores 1.25x and forwards to TTS.
      final c2 = ProviderContainer(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(
            () => _FixedSpeechVoiceSettings(const CompanionVoiceSettings(source: CompanionVoiceSource.system)),
          ),
        ],
      );
      addTearDown(c2.dispose);

      final restored = await c2.read(readAloudProvider.notifier).readyPlaybackRate();
      expect(restored, closeTo(1.25, 1e-6));
      expect(c2.read(readAloudProvider).playbackRate, closeTo(1.25, 1e-6));
      expect(edgeTtsDefaultRate, '+25%');
      expect(c2.read(speechSpeakerProvider).speechRate, closeTo(1.25, 1e-6));

      await c2.read(readAloudProvider.notifier).toggle('restart-step', '重启后按上次保存的倍速朗读。');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(speakCalls, isNotEmpty);
      expect(speakCalls.first['rate'], closeTo(1.25, 1e-6));
    });

    test('ReadAloudController async rate hydration does not overwrite a speed set before load completes', () async {
      // Case 1: user picks a non-default rate (1.5x) while disk load (0.75x) is still pending.
      SharedPreferences.setMockInitialValues({});
      final gate1 = Completer<void>();
      final store1 = _DelayedPrefsStore(
        {'flutter.${ReadAloudController.playbackRatePrefKey}': 0.75},
        gate1,
      );
      SharedPreferencesStorePlatform.instance = store1;
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      final c1 = ProviderContainer();
      addTearDown(c1.dispose);
      final ctrl1 = c1.read(readAloudProvider.notifier);
      ctrl1.setPlaybackRate(1.5);
      expect(c1.read(readAloudProvider).playbackRate, closeTo(1.5, 1e-6));

      gate1.complete();
      expect(await ctrl1.readyPlaybackRate(), closeTo(1.5, 1e-6));
      await ctrl1.flushPlaybackRatePersistence();
      expect(c1.read(readAloudProvider).playbackRate, closeTo(1.5, 1e-6));
      expect(store1.written['flutter.${ReadAloudController.playbackRatePrefKey}'], closeTo(1.5, 1e-6));

      // Case 2: user explicitly sets 1.0x (matching initial default) before disk load (1.5x) finishes.
      SharedPreferences.setMockInitialValues({});
      final gate2 = Completer<void>();
      final store2 = _DelayedPrefsStore(
        {'flutter.${ReadAloudController.playbackRatePrefKey}': 1.5},
        gate2,
      );
      SharedPreferencesStorePlatform.instance = store2;

      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      final ctrl2 = c2.read(readAloudProvider.notifier);
      ctrl2.setPlaybackRate(1.0);

      gate2.complete();
      expect(await ctrl2.readyPlaybackRate(), closeTo(1.0, 1e-6));
      await ctrl2.flushPlaybackRatePersistence();
      expect(c2.read(readAloudProvider).playbackRate, closeTo(1.0, 1e-6));
      expect(store2.written['flutter.${ReadAloudController.playbackRatePrefKey}'], closeTo(1.0, 1e-6));
    });

    test('ReadAloudController tolerates unavailable SharedPreferences without uncaught errors', () async {
      final zoneErrors = <Object>[];
      await runZonedGuarded(
        () async {
          SharedPreferences.setMockInitialValues({});
          SharedPreferencesStorePlatform.instance = _ThrowingPrefsStore();
          addTearDown(() => SharedPreferences.setMockInitialValues({}));

          final container = ProviderContainer();
          addTearDown(container.dispose);

          final ctrl = container.read(readAloudProvider.notifier);
          expect(await ctrl.readyPlaybackRate(), closeTo(1.0, 1e-6));
          ctrl.setPlaybackRate(1.25);
          await ctrl.flushPlaybackRatePersistence();
          expect(container.read(readAloudProvider).playbackRate, closeTo(1.25, 1e-6));
        },
        (err, _) => zoneErrors.add(err),
      );
      expect(zoneErrors, isEmpty);
    });
  });

  group('estimateMp3DurationMs & boundary-less Edge TTS duration fallback', () {
    Uint8List buildMpeg2L3Frames({required int count, bool withId3 = false}) {
      // MPEG-2 (version=2) Layer III (layer=1), no CRC (1): 0xFF, 0xF3
      // 48 kbps (idx=6 -> 0x60), 24 kHz (idx=1 -> 0x04), padding=0: 0x64
      // Frame size = (576 / 8) * 48000 / 24000 = 144 bytes; duration = 24 ms/frame.
      final builder = BytesBuilder(copy: false);
      if (withId3) {
        // 10-byte ID3v2.3 header with 6-byte payload.
        builder.add([0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06]);
        builder.add(List<int>.filled(6, 0));
      }
      final frame = Uint8List(144);
      frame[0] = 0xFF;
      frame[1] = 0xF3;
      frame[2] = 0x64;
      frame[3] = 0xC0;
      for (var i = 0; i < count; i++) {
        builder.add(frame);
      }
      return builder.takeBytes();
    }

    test('parses MPEG-2 Layer III 24kHz 48kbps frames with and without ID3v2 header', () {
      expect(estimateMp3DurationMs(buildMpeg2L3Frames(count: 10)), 240);
      expect(estimateMp3DurationMs(buildMpeg2L3Frames(count: 50, withId3: true)), 1200);
      // Truncated/synthetic stub bytes return 0 rather than guessing bogus durations.
      expect(estimateMp3DurationMs(Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB])), 0);
      expect(estimateMp3DurationMs(Uint8List(0)), 0);
    });

    test('fetchEdgeTtsWithTimings falls back to MP3 frame duration when WordBoundary frames are absent', () async {
      final mp3 = buildMpeg2L3Frames(count: 25, withId3: true); // 600 ms
      final fake = _FakeEdgeSocket([
        _audioFrame('X-RequestId:1\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n', mp3),
        'X-RequestId:1\r\nPath:turn.end\r\n\r\n',
      ]);
      final cache = EdgeTtsCache(maxEntries: 8);
      final res = await fetchEdgeTtsWithTimings(
        '没有词级时间戳的音频',
        cache: cache,
        clock: () => DateTime.utc(2026, 12, 31, 10, 0, 0),
        idGenerator: () => '11112222333344445555666677778888',
        connect: (_, _) async => fake,
      );

      expect(res.boundaries, isEmpty);
      expect(res.audio.durationMs, 600);
      expect(res.inferredDurationMs, 600);
    });
  });
}
