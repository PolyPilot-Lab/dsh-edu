// Verifies Edge TTS millisecond WordBoundary pass-through from
// CompanionVoiceAudio -> CompanionSpeaker -> CompanionVoiceEventType.start.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EdgeWordBoundary pass-through', () {
    test('CompanionVoiceAudio carries optional boundaries without breaking legacy callers', () {
      final legacy = CompanionVoiceAudio(Uint8List.fromList([0xFF, 0xFB, 0x90, 0x00]), 'mp3');
      expect(legacy.boundaries, isNull);

      final bounds = const [
        EdgeWordBoundary(offsetMs: 120, durationMs: 240, text: '导数'),
        EdgeWordBoundary(offsetMs: 420, durationMs: 260, text: '斜率'),
      ];
      final timed = CompanionVoiceAudio(
        Uint8List.fromList([0xFF, 0xFB, 0x90, 0x00]),
        'mp3',
        boundaries: bounds,
      );
      expect(timed.boundaries, hasLength(2));
      expect(timed.boundaries!.first.text, '导数');
      expect(timed.boundaries!.last.offsetMs, 420);
    });

    test('fetchCompanionVoice(edge) returns cached EdgeWordBoundary timings', () async {
      edgeTtsCache.clear();
      const text = '注意这里的负号变化';
      const voice = edgeTtsDefaultVoice;
      final bounds = const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 180, text: '注意'),
        EdgeWordBoundary(offsetMs: 260, durationMs: 210, text: '负号'),
      ];
      final key = EdgeTtsCache.keyFor(voice: voice, rate: edgeTtsDefaultRate, text: text);
      edgeTtsCache.put(
        key,
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList([0xFF, 0xFB, 0x90, 0x00]), 'mp3'),
          boundaries: bounds,
        ),
      );
      addTearDown(edgeTtsCache.clear);

      final settings = const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: voice);
      final client = MockClient((_) async => http.Response('', 500));
      final audio = await fetchCompanionVoice(settings, text, client);
      expect(audio.ext, 'mp3');
      expect(audio.boundaries, isNotNull);
      expect(audio.boundaries!.map((b) => b.text).toList(), ['注意', '负号']);
    });

    test('CompanionSpeaker forwards EdgeWordBoundary on start event and cleans up on done', () async {
      edgeTtsCache.clear();
      const text = '先求导再代入';
      const voice = edgeTtsDefaultVoice;
      final bounds = const [
        EdgeWordBoundary(offsetMs: 50, durationMs: 150, text: '先求导'),
        EdgeWordBoundary(offsetMs: 280, durationMs: 190, text: '再代入'),
      ];
      final key = EdgeTtsCache.keyFor(voice: voice, rate: edgeTtsDefaultRate, text: text);
      edgeTtsCache.put(
        key,
        EdgeTtsSynthesisResult(
          audio: CompanionVoiceAudio(Uint8List.fromList([0xFF, 0xFB, 0x90, 0x00]), 'mp3'),
          boundaries: bounds,
        ),
      );

      final tempDir = await Directory.systemTemp.createTemp('dsh_edu_voice_bounds_');
      const channel = MethodChannel('dsh/companion_voice_bounds_test');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? playedId;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') return true;
        if (call.method == 'play') {
          playedId = (call.arguments as Map)['id'] as String?;
          scheduleMicrotask(() async {
            await messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('event', {'type': 'start', 'id': playedId}),
              ),
              (_) {},
            );
            await messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('event', {'type': 'done', 'id': playedId}),
              ),
              (_) {},
            );
          });
          return true;
        }
        return null;
      });

      final native = CompanionVoice(channel);
      final speaker = CompanionSpeaker(
        native,
        () => MockClient((_) async => http.Response('', 500)),
        () async => tempDir,
      );
      addTearDown(() async {
        speaker.dispose();
        native.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        edgeTtsCache.clear();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      speaker.settings = const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: voice);
      final received = <CompanionVoiceEvent>[];
      final done = Completer<void>();
      final sub = speaker.events.listen((e) {
        received.add(e);
        if (e.type == CompanionVoiceEventType.done && !done.isCompleted) done.complete();
      });
      addTearDown(sub.cancel);

      speaker.speak('line-1', text);
      await done.future.timeout(const Duration(seconds: 5));

      final startEv = received.firstWhere((e) => e.type == CompanionVoiceEventType.start);
      expect(startEv.id, 'line-1');
      expect(startEv.boundaries, isNotNull);
      expect(startEv.boundaries!.map((b) => b.text).toList(), ['先求导', '再代入']);
      expect(startEv.boundaries!.first.offsetMs, 50);
    });
  });
}
