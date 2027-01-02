// Verifies whiteboard speech privacy, authorization, and playback-intent guards:
// - Opening EduBoardPage in preview mode (autoStartLecture: false) triggers 0 Edge TTS prefetches.
// - Credentials in whiteboard steps (including underscored tokens) are masked before both
//   interactive/silent read-aloud and next-step prefetch, with prefetch capped at 2 chunks.
// - Unauthorized study steps outside _authorizedPrefix are never prefetched.
// - Delayed TTS arriving before or after EduBoardPlayer.gateMs never causes premature step advance.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_out.dart' show chunkForSpeakerOut;
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EdgeVoiceSettings extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() =>
      const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: edgeTtsDefaultVoice);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _FakeSpeaker extends Fake implements CompanionSpeaker {
  final _events = StreamController<CompanionVoiceEvent>.broadcast();
  final spoken = <({String id, String text, bool flush})>[];
  void Function(String text)? onSpeak;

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
    onSpeak?.call(text);
  }

  @override
  void stop() {}

  void emit(CompanionVoiceEventType type, [String? id]) {
    final targetId = id ?? (spoken.isEmpty ? '' : spoken.last.id);
    if (targetId.isEmpty || _events.isClosed) return;
    _events.add(CompanionVoiceEvent(type, targetId));
  }

  @override
  void dispose() => unawaited(_events.close());
}

class _FakeStudy extends EduBoardStudy {
  _FakeStudy({ProviderContainer? owner, String? sessionId}) : super(owner ?? ProviderContainer(), sessionId);

  final requests = <String>[];
  final writes = <Completer<bool>>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    final c = Completer<bool>();
    writes.add(c);
    return c.future;
  }
}

class _FakeEdgeSocket implements EdgeTtsSocket {
  _FakeEdgeSocket(this.frames, {required this.onSsml});

  final List<Object> frames;
  final void Function(String ssmlFrame) onSsml;
  final _ctrl = StreamController<Object?>();
  var _sent = 0;

  @override
  Stream<Object?> get stream => _ctrl.stream;

  @override
  void send(String data) {
    _sent++;
    if (_sent == 2) {
      onSsml(data);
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

const _mp3 = [0x49, 0x44, 0x33, 0x03, 0x00, 0xFF, 0xFB];

EduBoardDoc _makeStepDoc(List<EduBoardStep> steps) => EduBoardDoc(
  id: 'delayed-tts-board',
  title: '延迟门控',
  columns: [EduBoardColumn(id: 'c1', title: '列 1', steps: steps)],
  steps: steps,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final archive = EduBoardArchive(rootDir: () async => throw StateError('use prefs fallback'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  tearDown(() {
    edgeTtsCache.clear();
    setEdgeTtsDefaultSpeed(1.0);
    resetEdgeTtsCircuitBreaker();
  });

  Future<({
    _FakeSpeaker speaker,
    List<String> prefetchedSsml,
  })> mountBoard(
    WidgetTester tester, {
    required EduBoardDoc doc,
    bool autoStartLecture = false,
    EduBoardStudy? study,
    EdgeTtsConnector? connector,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final speaker = _FakeSpeaker();
    addTearDown(speaker.dispose);
    final prefetchedSsml = <String>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_EdgeVoiceSettings.new),
          speechSpeakerProvider.overrideWithValue(speaker),
          edgeTtsPrefetchConnectorProvider.overrideWithValue(connector ?? (_, _) async {
            return _FakeEdgeSocket(
              [_audioFrame(_mp3), 'X-RequestId:1\r\nPath:turn.end\r\n\r\n'],
              onSsml: (frame) => prefetchedSsml.add(_extractSsmlText(frame)),
            );
          }),
        ],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: EduBoardPage(
            doc: doc,
            study: study,
            archive: archive,
            autoStartLecture: autoStartLecture,
          ),
        ),
      ),
    );
    return (speaker: speaker, prefetchedSsml: prefetchedSsml);
  }

  Future<void> flushPrefetch(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }

  group('Whiteboard P0 prefetch authorization, playback intent & secret masking', () {
    testWidgets('reset withdraws pending Edge synthesis and retires both native callback IDs', (tester) async {
      final doc = parseEduBoardMap({
        'id': 'prediction-prefetch',
        'steps': [
          {
            'id': 'p',
            'title': '推导',
            'body': 'AnswerSentinel713',
            'say': 'AnswerSentinel713',
            'predict': {
              'question': '先猜一下',
              'options': ['甲', '乙'],
            },
          },
          {'id': 'next', 'body': '继续推导'},
        ],
      })!;
      final handshake = Completer<EdgeTtsSocket>();
      var requests = 0;
      final rig = await mountBoard(tester, doc: doc, autoStartLecture: true, connector: (_, _) {
        requests++;
        return handshake.future;
      });
      await flushPrefetch(tester);
      await tester.pump(const Duration(milliseconds: 500));
      final prompt = rig.speaker.spoken.single;
      expect(prompt.text, '先猜一下');
      expect(requests, 0);
      await tester.tap(find.byKey(const ValueKey('predict-option-0')));
      await flushPrefetch(tester);
      final answer = rig.speaker.spoken.last;
      expect(answer.text, 'AnswerSentinel713');
      expect(requests, 1);
      rig.speaker.emit(CompanionVoiceEventType.start, prompt.id);
      rig.speaker.emit(CompanionVoiceEventType.done, prompt.id);
      rig.speaker.emit(CompanionVoiceEventType.start, answer.id);
      await tester.pump();
      final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
      await tester.tap(find.byKey(const ValueKey('predict-reset')));
      await tester.pump();
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      final sent = <String>[];
      handshake.complete(_FakeEdgeSocket([], onSsml: sent.add));
      rig.speaker.emit(CompanionVoiceEventType.done, answer.id);
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(sent, isEmpty);
      expect(edgeTtsCache.isEmpty, isTrue);
      expect(rig.speaker.spoken, hasLength(2));
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 'p');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('opening board in preview (autoStartLecture: false) triggers 0 Edge TTS prefetches', (tester) async {
      final doc = parseEduBoard('''
      {
        "id": "preview-zero-prefetch",
        "title": "预览白板",
        "reveal": "step",
        "columns": [
          {"id": "c1", "title": "步骤", "steps": [
            {"id": "s1", "kind": "derivation", "title": "第一步", "body": "已知函数表达式。", "say": "先看第一步的已知条件。"},
            {"id": "s2", "kind": "derivation", "title": "第二步", "body": "展开求解。", "say": "再看第二步展开求解。"}
          ]}
        ]
      }
      ''')!;

      final rig = await mountBoard(tester, doc: doc, autoStartLecture: false);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));

      // Previewing the board must not issue any speech or prefetch traffic.
      expect(rig.speaker.spoken, isEmpty);
      expect(rig.prefetchedSsml, isEmpty);

      // Even stepping manually without speaking must not trigger background Edge TTS prefetches.
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(rig.speaker.spoken, isEmpty);
      expect(rig.prefetchedSsml, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('never prefetches unauthorized hint/result steps outside _authorizedPrefix', (tester) async {
      final study = _FakeStudy();
      addTearDown(study.container.dispose);
      final doc = parseEduBoard('''
      {
        "id": "auth-guard-board",
        "title": "授权边界",
        "reveal": "step",
        "columns": [
          {"id": "c1", "title": "主线", "steps": [
            {"id": "q", "kind": "problem", "title": "题目", "body": "求极限。", "say": "请先看这道极限题目。"},
            {"id": "h", "kind": "hint", "title": "提示", "body": "洛必达法则。", "say": "未授权提示内容绝不能提前外发。"},
            {"id": "d", "kind": "derivation", "title": "推导", "body": "求导化简。", "say": "授权后允许预取的下一步推导内容。"}
          ]}
        ]
      }
      ''')!;

      final rig = await mountBoard(tester, doc: doc, study: study, autoStartLecture: false);
      await tester.pumpAndSettle();

      // User explicitly reads step 0 ('q'): step 0 speaks, unauthorized step 1 ('h') MUST NOT prefetch.
      await tester.tap(find.byKey(const ValueKey('edu-board-speak')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(rig.speaker.spoken.map((s) => s.text).join(), contains('极限题目'));
      expect(rig.prefetchedSsml, isEmpty);

      // Even when step 0 begins playing natively, unauthorized step 1 still MUST NOT prefetch.
      rig.speaker.emit(CompanionVoiceEventType.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(rig.prefetchedSsml, isEmpty);

      // Stopping playback via edu-board-speak also must not trigger any prefetch.
      await tester.tap(find.byKey(const ValueKey('edu-board-speak')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(rig.prefetchedSsml, isEmpty);

      // Authorize step 1 ('h') through the study ledger, then explicitly read step 1:
      // now step 2 ('d', non-assisted derivation) IS within _authorizedPrefix and prefetches cleanly.
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(study.requests, ['h']);
      study.writes.single.complete(true);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-speak')));
      await flushPrefetch(tester);
      expect(rig.prefetchedSsml.join(), contains('授权后允许预取的下一步推导内容'));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('masks secrets on both interactive and silent read-aloud paths and caps board prefetch to 2 chunks', (
      tester,
    ) async {
      const skToken = 'sk-proj1234567890abcdefghij';
      const ghpToken = 'ghp_abcdefghijklmnopqrstuvwxyz1234567890';
      const liveToken = 'sk_live_secretvalue9876543210';
      const dbPass = 'SuperSecretPass99';

      const longNextStepSay =
          '第一句先配置令牌 $liveToken 并核对全部前置边界条件与环境变量。'
          '第二句再检查数据库连接 mysql://admin:$dbPass@db.local 与所有读写权限范围是否完全匹配。'
          '第三句接着把复合函数拆成外层函数和内层函数，逐项展开求导并整理分子分母公共因子。'
          '第四句最后把驻点与区间端点代入原式比较大小，写出完整的单调性与极值证明结论。';
      expect(chunkForSpeakerOut(longNextStepSay).length, greaterThanOrEqualTo(3));

      final doc = parseEduBoardMap({
        'id': 'secret-mask-board',
        'title': '脱敏验证',
        'reveal': 'all',
        'columns': [
          {
            'id': 'c1',
            'title': '步骤',
            'steps': [
              {
                'id': 's1',
                'kind': 'derivation',
                'title': '第一步',
                'body': '查看接口配置。',
                'say': '先看密钥 $skToken 和令牌 $ghpToken 的配置说明。',
              },
              {
                'id': 's2',
                'kind': 'derivation',
                'title': '第二步',
                'body': '长步骤验证。',
                'say': longNextStepSay,
              },
            ],
          },
        ],
      })!;

      // 1. Silent walkthrough path (autoStartLecture: true -> _speakStep(..., silentIfUnconfigured: true)).
      final silentRig = await mountBoard(tester, doc: doc, autoStartLecture: true);
      await flushPrefetch(tester);
      await flushPrefetch(tester);

      expect(silentRig.speaker.spoken, isNotEmpty);
      final silentSpoken = silentRig.speaker.spoken.map((s) => s.text).join();
      expect(silentSpoken, contains('配置说明'));
      expect(silentSpoken, isNot(contains('1234567890abcdefghij')));
      expect(silentSpoken, isNot(contains('abcdefghijklmnopqrstuvwxyz1234567890')));

      // Prefetch for step 2 must be masked AND capped to at most 2 chunks (not 3+/6).
      expect(silentRig.prefetchedSsml, hasLength(2));
      final silentPrefetched = silentRig.prefetchedSsml.join();
      expect(silentPrefetched, isNot(contains('secretvalue9876543210')));
      expect(silentPrefetched, isNot(contains(dbPass)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // 2. Interactive read-aloud tap path (autoStartLecture: false -> user clicks edu-board-speak).
      edgeTtsCache.clear();
      final interactiveRig = await mountBoard(tester, doc: doc, autoStartLecture: false);
      await tester.pumpAndSettle();
      expect(interactiveRig.prefetchedSsml, isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu-board-speak')));
      await flushPrefetch(tester);
      await flushPrefetch(tester);

      expect(interactiveRig.speaker.spoken, isNotEmpty);
      final interactiveSpoken = interactiveRig.speaker.spoken.map((s) => s.text).join();
      expect(interactiveSpoken, isNot(contains('1234567890abcdefghij')));
      expect(interactiveSpoken, isNot(contains('abcdefghijklmnopqrstuvwxyz1234567890')));

      expect(interactiveRig.prefetchedSsml, hasLength(2));
      final interactivePrefetched = interactiveRig.prefetchedSsml.join();
      expect(interactivePrefetched, isNot(contains('secretvalue9876543210')));
      expect(interactivePrefetched, isNot(contains(dbPass)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('Delayed TTS & EduBoardPlayer gate safety', () {
    for (final count in [2, 3]) {
      testWidgets('step B can join its delayed prefetch when a $count-step lecture advances', (tester) async {
        const lines = ['第一步讲解。', '第二步讲解。', '第三步讲解。'];
        final doc = parseEduBoardMap({
          'id': 'delayed-handoff',
          'steps': [
            for (var i = 0; i < count; i++)
              {'id': 's$i', 'kind': 'derivation', 'body': lines[i], 'say': lines[i]},
          ],
        })!;
        final handshakes = <Completer<EdgeTtsSocket>>[];
        final rig = await mountBoard(
          tester,
          doc: doc,
          autoStartLecture: true,
          connector: (_, _) {
            final handshake = Completer<EdgeTtsSocket>();
            handshakes.add(handshake);
            return handshake.future;
          },
        );
        await flushPrefetch(tester);
        expect(rig.speaker.spoken.single.text, lines.first);
        final key = EdgeTtsCache.keyFor(voice: edgeTtsDefaultVoice, rate: '+0%', text: lines[1]);
        final original = edgeTtsCache.inFlight(key);
        expect(original, isNotNull);
        Future<EdgeTtsSynthesisResult>? atPlayback;
        rig.speaker.onSpeak = (text) {
          if (text == lines[1]) atPlayback = edgeTtsCache.inFlight(key);
        };
        rig.speaker.emit(CompanionVoiceEventType.start);
        await tester.pump();
        // Leave room for the inter-step pause within the 2.5 s Edge handshake
        // budget. A timed-out request cannot exercise playback handoff.
        await tester.pump(const Duration(seconds: 1));
        rig.speaker.emit(CompanionVoiceEventType.done);
        await tester.pump();
        for (var i = 0; i < 20 && rig.speaker.spoken.length == 1; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(rig.speaker.spoken.last.text, lines[1]);
        expect(atPlayback, same(original));
        expect(handshakes, hasLength(count - 1));

        // A manual switch must still revoke both requests while the provider lives.
        if (count == 3) {
          await tester.tap(find.byKey(const ValueKey('edu-board-next')));
          await tester.pump();
          expect(rig.speaker.spoken.last.text, lines[2]);
        } else {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        final sent = <String>[];
        for (final handshake in handshakes) {
          handshake.complete(_FakeEdgeSocket([], onSsml: sent.add));
        }
        await tester.pump();
        expect(sent, isEmpty);
        expect(edgeTtsCache.inFlight(key), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    test('delayed first-chunk audio arriving before or after gateMs never causes premature advance', () {
      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '',
        body: '一二三四五六七八九十甲乙丙丁', // 14 chars -> 1000ms write duration
        say: '第一步骤讲解。',
      );
      const s2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.derivation,
        title: '',
        body: '一二三四五六七八九十甲乙丙丁',
        say: '第二步骤讲解。',
      );
      final doc = _makeStepDoc(const [s1, s2]);

      // Case 1: TTS arrives just BEFORE gateMs (t = 1400ms < 1500ms).
      final p1 = EduBoardPlayer(doc: doc, gateMs: 1500, gapMs: 450);
      p1.start(nowMs: 0);
      expect(p1.tick(1400), isEmpty);
      final start1 = p1.onVoiceStarted('s1', nowMs: 1400);
      expect((start1.single as EduPlayerStartWritingEffect).fromGateFallback, isFalse);
      // Writing completes at 2400ms; even well past 2400 + 450ms, must NOT advance while TTS speaks.
      expect(p1.tick(2400), isEmpty);
      expect(p1.tick(6000), isEmpty);
      expect(p1.currentStepId, 's1');
      expect(p1.onVoiceEnded('s1', nowMs: 6200), isEmpty);
      expect(p1.tick(6649), isEmpty);
      expect((p1.tick(6650).single as EduPlayerAdvanceEffect).toStepId, 's2');

      // Case 2: TTS arrives AFTER gateMs during fallback writing (t = 1900ms > 1500ms).
      final p2 = EduBoardPlayer(doc: doc, gateMs: 1500, gapMs: 450);
      p2.start(nowMs: 0);
      expect((p2.tick(1500).single as EduPlayerStartWritingEffect).fromGateFallback, isTrue);
      expect(p2.onVoiceStarted('s1', nowMs: 1900), isEmpty);
      // Fallback writing finishes at 2500ms, yet delayed TTS is still speaking -> no advance!
      expect(p2.tick(2500), isEmpty);
      expect(p2.tick(4500), isEmpty);
      expect(p2.currentStepId, 's1');
      expect(p2.onVoiceEnded('s1', nowMs: 4600), isEmpty);
      expect(p2.tick(5049), isEmpty);
      expect((p2.tick(5050).single as EduPlayerAdvanceEffect).toStepId, 's2');

      // Case 3: TTS arrives AFTER gateMs AND AFTER fallback writing completed (during gapMs countdown).
      final p3 = EduBoardPlayer(doc: doc, gateMs: 1500, gapMs: 450);
      p3.start(nowMs: 0);
      expect(p3.tick(1500).single, isA<EduPlayerStartWritingEffect>());
      expect(p3.tick(2500), isEmpty); // writing ends -> silent gap countdown armed until 2950ms
      expect(p3.onVoiceStarted('s1', nowMs: 2700), isEmpty); // disarms silent advance!
      expect(p3.tick(3500), isEmpty); // past 2950ms, still held on s1 until voice ends
      expect(p3.currentStepId, 's1');
      expect(p3.onVoiceEnded('s1', nowMs: 3600), isEmpty);
      expect(p3.tick(4049), isEmpty);
      expect((p3.tick(4050).single as EduPlayerAdvanceEffect).toStepId, 's2');
    });

    testWidgets('EduBoardPage holds step 1 when delayed TTS starts after gateMs until audio completes', (tester) async {
      final doc = parseEduBoard('''
      {
        "id": "delayed-tts-widget",
        "title": "延迟音频门控",
        "reveal": "step",
        "columns": [
          {"id": "c1", "title": "主线", "steps": [
            {"id": "s1", "kind": "derivation", "title": "第一步", "body": "一二三四五六七八九十甲乙丙丁", "say": "第一步延迟到达音频。"},
            {"id": "s2", "kind": "derivation", "title": "第二步", "body": "完成第二步。", "say": "第二步音频。"}
          ]}
        ]
      }
      ''')!;

      final rig = await mountBoard(tester, doc: doc, autoStartLecture: true);
      await flushPrefetch(tester);
      expect(rig.speaker.spoken, hasLength(1));

      // Advance past gateMs (1500ms) into fallback writing without emitting audio start yet.
      await tester.pump(const Duration(milliseconds: 1650));
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's1');

      // Delayed audio finally starts playing at ~1700ms.
      rig.speaker.emit(CompanionVoiceEventType.start);
      await tester.pump();

      // Advance 4 seconds while step 1 audio is still playing: must NOT advance prematurely to s2!
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's1');

      // Once step 1 audio finishes naturally, the player advances cleanly to s2.
      rig.speaker.emit(CompanionVoiceEventType.done);
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's2');

      await flushPrefetch(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
