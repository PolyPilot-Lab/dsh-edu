// Regression tests for manual step switching and speech lifecycle on EduBoardPage:
// - Immediately stops the current board's active read-aloud and pending cues on manual switch.
// - Preserves per-step learning-ledger authorization (_revealThrough) and _selectionRevision
//   concurrency guards across rapid switches and rejected jumps.
// - Continues single-step reading or lecture autoplay from the exact target step without
//   wrapping back to step 0, while leaving silent switches quiet and non-board audio intact.
// - An appended stream keeps the pending playback mode. New content or newer audio cancels it.
// - The TTS and prefetch paths redact credentials before they reach a speaker or service.

import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SystemVoice extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() => const CompanionVoiceSettings(source: CompanionVoiceSource.system);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _TrackingReadAloud extends ReadAloudController {
  final prefetched = <String>[];

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {
    prefetched.add(markdown);
  }
}

class _Speaker extends Fake implements CompanionSpeaker {
  @override
  double speechRate = 1.0;

  final output = StreamController<CompanionVoiceEvent>.broadcast();
  final spoken = <({String id, String text})>[];
  int stopCount = 0;

  @override
  set settings(CompanionVoiceSettings value) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Stream<CompanionVoiceEvent> get events => output.stream;

  @override
  void speak(String id, String text, {bool flush = false}) => spoken.add((id: id, text: text));

  @override
  void stop() => stopCount++;

  void emitLatest(CompanionVoiceEventType type) => output.add(CompanionVoiceEvent(type, spoken.last.id));
}

class _Study extends EduBoardStudy {
  _Study({ProviderContainer? owner, String? sessionId}) : super(owner ?? ProviderContainer(), sessionId);

  final requests = <String>[];
  final writes = <Completer<bool>>[];
  final credited = <String>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

const _gatedBoardJson = '''
{
  "id": "step-switch-gated",
  "title": "手动切步账本门禁",
  "reveal": "step",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "problem", "title": "题目", "body": "已知函数表达式。", "say": "第一步题目"},
      {"id": "s2", "kind": "hint", "title": "提示", "body": "先考虑配方法。", "say": "第二步提示"},
      {"id": "s3", "kind": "result", "title": "结论", "body": "解得最终结果。", "say": "第三步结论"}
    ]},
    {"id": "c2", "title": "拓展", "steps": [
      {"id": "s4", "kind": "concept", "title": "总结", "body": "归纳同类题通法。", "say": "第四步总结"}
    ]}
  ]
}
''';

const _rapidThreeStepJson = '''
{
  "id": "step-switch-rapid",
  "title": "快速连切",
  "reveal": "step",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "problem", "title": "第一步", "body": "题干条件。", "say": "第一步内容"},
      {"id": "s2", "kind": "hint", "title": "第二步", "body": "关键提示。", "say": "第二步提示"}
    ]},
    {"id": "c2", "title": "收束", "steps": [
      {"id": "s3", "kind": "concept", "title": "第三步", "body": "核心概念。", "say": "第三步概念"}
    ]}
  ]
}
''';

const _staleAuthBoardJson = '''
{
  "id": "step-switch-stale",
  "title": "过期授权拦截",
  "reveal": "step",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "concept", "title": "第一步", "body": "基础定义。", "say": "第一步内容"},
      {"id": "s2", "kind": "concept", "title": "第二步", "body": "中间推导。", "say": "第二步内容"},
      {"id": "s3", "kind": "hint", "title": "第三步", "body": "隐藏提示。", "say": "第三步提示"}
    ]}
  ]
}
''';

const _plainThreeStepJson = '''
{
  "id": "step-switch-plain",
  "title": "三步连播",
  "reveal": "step",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "derivation", "title": "第一步", "body": "写出原方程。", "say": "第一步推导"},
      {"id": "s2", "kind": "derivation", "title": "第二步", "body": "移项并合并。", "say": "第二步推导"},
      {"id": "s3", "kind": "derivation", "title": "第三步", "body": "得到最终解。", "say": "第三步推导"}
    ]}
  ]
}
''';

const _plainTwoStepJson = '''
{
  "id": "step-switch-two",
  "title": "两步末步连播",
  "reveal": "step",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "derivation", "title": "第一步", "body": "写出原方程。", "say": "第一步推导"},
      {"id": "s2", "kind": "derivation", "title": "第二步", "body": "得出最终解。", "say": "第二步末步"}
    ]}
  ]
}
''';

const _allRevealedBoardJson = '''
{
  "id": "step-switch-all",
  "title": "全展开卡片切换",
  "reveal": "all",
  "columns": [
    {"id": "c1", "title": "推导", "steps": [
      {"id": "s1", "kind": "derivation", "title": "第一步", "body": "第一段内容。", "say": "第一步朗读"},
      {"id": "s2", "kind": "derivation", "title": "第二步", "body": "第二段内容。", "say": "第二步朗读"},
      {"id": "s3", "kind": "derivation", "title": "第三步", "body": "第三段内容。", "say": "第三步朗读"}
    ]}
  ]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final archive = EduBoardArchive(rootDir: () async => throw StateError('Use the preferences fallback'));

  late _Speaker speaker;
  late _Study study;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    speaker = _Speaker();
    study = _Study();
    addTearDown(speaker.output.close);
    addTearDown(study.container.dispose);
  });

  Future<ProviderContainer> openBoard(
    WidgetTester tester,
    EduBoardDoc doc, {
    bool withStudy = true,
    _TrackingReadAloud? tracker,
    ValueNotifier<EduBoardDoc>? stream,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget board(EduBoardDoc current) => EduBoardPage(
      doc: current,
      study: withStudy ? study : null,
      archive: archive,
      embedded: true,
      isStreaming: stream != null,
      onQuote: (_) {},
      onAssistReveal: withStudy ? (step) => study.credited.add(step.id) : null,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
          if (tracker != null) readAloudProvider.overrideWith(() => tracker),
          speechSpeakerProvider.overrideWithValue(speaker),
        ],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: stream == null
              ? board(doc)
              : ValueListenableBuilder<EduBoardDoc>(valueListenable: stream, builder: (_, current, _) => board(current)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
  }

  EduBoardCanvas canvas(WidgetTester tester) => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));

  Finder activeCardSpeakButton(WidgetTester tester) {
    final activeId = canvas(tester).activeStepId;
    final card = find.byKey(ValueKey('board-card-$activeId'));
    for (final label in const ['朗读', '停止朗读', '准备朗读…']) {
      final candidate = find.descendant(of: card, matching: find.text(label));
      if (candidate.evaluate().isNotEmpty) return candidate.first;
    }
    return find.descendant(of: card, matching: find.text('朗读'));
  }

  Future<void> startSingleStepSpeech(WidgetTester tester, ProviderContainer container, String expectedReadId) async {
    await tester.tap(activeCardSpeakButton(tester));
    await tester.pump();
    await tester.pump();
    expect(container.read(readAloudProvider).id, expectedReadId);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.loading);
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
  }

  Future<void> startLoadingLecture(WidgetTester tester, ProviderContainer container) async {
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.loading);
    expect(speaker.spoken, hasLength(1));
  }

  Future<void> passVoiceDeadline(WidgetTester tester) async {
    // Advance through the voice gate, silent writing and post-card pause.
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  }

  final single = parseEduBoard('{"id":"last","steps":[{"id":"s1","kind":"concept","body":"最后一步"}]}')!;

  for (final fromPage in [true, false]) {
    testWidgets('lecture reuses a pending read but expires only its own request (from page: $fromPage)', (tester) async {
      final container = await openBoard(tester, single);
      const id = 'edu_board:last:s1';
      if (fromPage) {
        await tester.tap(activeCardSpeakButton(tester));
      } else {
        unawaited(container.read(readAloudProvider.notifier).toggle(id, '另一页的同一步'));
      }
      await tester.pump();
      await tester.pump();
      final loading = container.read(readAloudProvider);
      expect(loading.phaseOf(id), ReadAloudPhase.loading);
      await startLoadingLecture(tester, container);
      expect(container.read(readAloudProvider), same(loading));
      final stops = speaker.stopCount;
      await passVoiceDeadline(tester);
      expect(find.text('暂停讲解'), findsNothing);
      expect(speaker.stopCount, fromPage ? greaterThan(stops) : equals(stops));
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      expect(container.read(readAloudProvider).phase, fromPage ? ReadAloudPhase.idle : ReadAloudPhase.playing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final lastStep in [false, true]) {
    testWidgets('a timed-out voice cannot start after leaving its step (last: $lastStep)', (tester) async {
      final container = await openBoard(tester, lastStep ? single : parseEduBoard(_gatedBoardJson)!);
      await startLoadingLecture(tester, container);
      final stops = speaker.stopCount;
      // A speed adjustment updates the state but keeps the same in-flight request.
      container.read(readAloudProvider.notifier).setPlaybackRate(1.25);
      await passVoiceDeadline(tester);
      if (lastStep) {
        expect(find.text('暂停讲解'), findsNothing);
      } else {
        expect(study.requests, ['s2']);
        expect(canvas(tester).layout.steps.keys, ['s1']);
      }
      expect(speaker.stopCount, greaterThan(stops));
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      if (!lastStep) {
        study.writes.single.complete(true);
        await tester.pump();
        await tester.pump();
        expect(speaker.spoken.last.text, '第二步提示');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final sameId in [false, true]) {
    testWidgets('lecture timeout spares a newer loading request (same ID: $sameId)', (tester) async {
      final container = await openBoard(tester, single);
      await startLoadingLecture(tester, container);
      final id = sameId ? container.read(readAloudProvider).id! : 'chat:other';
      final controller = container.read(readAloudProvider.notifier);
      controller.stop();
      unawaited(controller.toggle(id, '另一条朗读'));
      await tester.pump();
      await tester.pump();
      expect(speaker.spoken.last.text, '另一条朗读');
      final stops = speaker.stopCount;
      await passVoiceDeadline(tester);
      expect(find.text('暂停讲解'), findsNothing);
      expect(speaker.stopCount, stops);
      expect(container.read(readAloudProvider).id, id);
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final ended in [false, true]) {
    testWidgets('newer voice pauses an automatic advance awaiting approval (ended: $ended)', (tester) async {
      final container = await openBoard(tester, parseEduBoard(_gatedBoardJson)!);
      await startLoadingLecture(tester, container);
      await passVoiceDeadline(tester);
      expect(study.requests, ['s2']);
      final otherId = ended ? 'chat:other' : 'edu_board:step-switch-gated:s1';
      unawaited(container.read(readAloudProvider.notifier).toggle(otherId, '另一条朗读'));
      await tester.pump();
      await tester.pump();
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      if (ended) {
        speaker.emitLatest(CompanionVoiceEventType.done);
        await tester.pump();
      }
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(container.read(readAloudProvider).id, ended ? isNull : otherId);
      expect(speaker.spoken.map((e) => e.text), ['第一步题目', '另一条朗读']);
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsOneWidget);
      expect(canvas(tester).layout.steps.keys, ['s1']);
      if (ended) {
        await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
        await tester.pump();
        await tester.pump();
        expect(study.requests, ['s2']);
        expect(canvas(tester).activeStepId, 's2');
        expect(speaker.spoken.last.text, '第二步提示');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  Future<void> startPlayback(WidgetTester tester, bool autoplay) async {
    if (autoplay) {
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    } else {
      await tester.tap(activeCardSpeakButton(tester));
    }
    await tester.pump();
    await tester.pump();
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump(const Duration(milliseconds: 100));
  }

  for (final sameFrame in [false, true]) {
    testWidgets('reveal-all append keeps the resumed hint selected (same frame: $sameFrame)', (tester) async {
      final full = parseEduBoard(_rapidThreeStepJson)!.copyWith(revealStepByStep: false);
      final stream = ValueNotifier(full.copyWith(columns: [full.columns.first], steps: full.columns.first.steps));
      addTearDown(stream.dispose);
      final container = await openBoard(tester, stream.value, stream: stream);
      expect(study.requests, ['s2']);
      await startSingleStepSpeech(tester, container, 'edu_board:${full.id}:s1');
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

      stream.value = full;
      if (!sameFrame) await tester.pump();
      expect(canvas(tester).activeStepId, 's1');
      expect(canvas(tester).layout.steps.keys, ['s1']);
      expect(speaker.spoken.map((e) => e.text), ['第一步内容']);
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(container.read(readAloudProvider).phaseOf('edu_board:${full.id}:s2'), ReadAloudPhase.loading);
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump(const Duration(milliseconds: 100));

      expect(study.requests, ['s2']);
      expect(study.credited, ['s2']);
      expect(canvas(tester).layout.steps.keys, ['s1', 's2', 's3']);
      expect(canvas(tester).activeStepId, 's2');
      expect(container.read(readAloudProvider).phaseOf('edu_board:${full.id}:s2'), ReadAloudPhase.playing);
      expect(speaker.spoken.map((e) => e.text), ['第一步内容', '第二步提示']);
      expect(find.text('暂停讲解'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final sameFrame in [false, true]) {
    testWidgets('reveal-all append keeps manual focus after same-ID audio takeover (same frame: $sameFrame)', (
      tester,
    ) async {
      final full = parseEduBoard(_rapidThreeStepJson)!.copyWith(revealStepByStep: false);
      final stream = ValueNotifier(full.copyWith(columns: [full.columns.first], steps: full.columns.first.steps));
      addTearDown(stream.dispose);
      final container = await openBoard(tester, stream.value, stream: stream);
      const id = 'edu_board:step-switch-rapid:s1';
      expect(study.requests, ['s2']);
      await startSingleStepSpeech(tester, container, id);
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

      final controller = container.read(readAloudProvider.notifier);
      unawaited(controller.toggle(id, '另一页的同一步'));
      await tester.pump();
      await tester.pump();
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      expect(container.read(readAloudProvider).phaseOf(id), ReadAloudPhase.playing);
      final stops = speaker.stopCount;
      final run = controller.activeRun;

      stream.value = full;
      if (!sameFrame) await tester.pump();
      expect(canvas(tester).layout.steps.keys, ['s1']);
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(study.requests, ['s2']);
      expect(study.credited, ['s2']);
      expect(canvas(tester).layout.steps.keys, ['s1', 's2', 's3']);
      expect(canvas(tester).activeStepId, 's2');
      expect(controller.activeRun, run);
      expect(container.read(readAloudProvider).phaseOf(id), ReadAloudPhase.playing);
      expect(speaker.stopCount, stops);
      expect(speaker.spoken.map((e) => e.text), ['第一步内容', '另一页的同一步']);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final playing in [false, true]) {
    testWidgets('manual switch spares another page reading the same ID (playing: $playing)', (tester) async {
      final doc = parseEduBoard(_rapidThreeStepJson)!;
      final container = await openBoard(tester, doc);
      final id = 'edu_board:${doc.id}:s1';
      await startSingleStepSpeech(tester, container, id);
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(study.requests, ['s2']);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

      final controller = container.read(readAloudProvider.notifier);
      unawaited(controller.toggle(id, '另一页的同一步'));
      await tester.pump();
      await tester.pump();
      if (playing) {
        speaker.emitLatest(CompanionVoiceEventType.start);
        await tester.pump(const Duration(milliseconds: 100));
      }
      final phase = playing ? ReadAloudPhase.playing : ReadAloudPhase.loading;
      expect(container.read(readAloudProvider).phaseOf(id), phase);
      final stops = speaker.stopCount;

      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(speaker.stopCount, stops);
      expect(container.read(readAloudProvider).phaseOf(id), phase);
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(study.credited, ['s2']);
      expect(canvas(tester).activeStepId, 's3');
      expect(container.read(readAloudProvider).phaseOf(id), phase);
      expect(speaker.stopCount, stops);
      expect(speaker.spoken.map((e) => e.text), ['第一步内容', '另一页的同一步']);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final autoplay in [false, true]) {
    testWidgets('same-ID replacement ends old speech outside the build (autoplay: $autoplay)', (tester) async {
      final stream = ValueNotifier(parseEduBoard(_plainTwoStepJson)!);
      addTearDown(stream.dispose);
      final container = await openBoard(tester, stream.value, stream: stream);
      await startPlayback(tester, autoplay);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
      final stops = speaker.stopCount;
      stream.value = parseEduBoard(_plainTwoStepJson.replaceFirst('第一步推导', '修改后的第一步'))!;
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      expect(speaker.stopCount, greaterThan(stops));
      expect(speaker.spoken.map((e) => e.text), ['第一步推导']);
      expect(find.text('暂停讲解'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('stream append during approval preserves rapid switch playback (autoplay: $autoplay)', (tester) async {
      final full = parseEduBoard(_rapidThreeStepJson)!;
      final stream = ValueNotifier(full.copyWith(columns: [full.columns.first], steps: full.columns.first.steps));
      addTearDown(stream.dispose);
      final container = await openBoard(tester, stream.value, stream: stream);
      await startPlayback(tester, autoplay);
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(study.requests, ['s2']);
      stream.value = parseEduBoard(_rapidThreeStepJson)!;
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(study.requests, ['s2']);
      expect(canvas(tester).layout.steps.keys, ['s1']);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(study.credited, ['s2']);
      expect(canvas(tester).activeStepId, 's3');
      expect(container.read(readAloudProvider).id, 'edu_board:step-switch-rapid:s3');
      expect(speaker.spoken.map((e) => e.text), ['第一步内容', '第三步概念']);
      expect(find.text('暂停讲解'), autoplay ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('rewritten hint discards the old approval and playback (autoplay: $autoplay)', (tester) async {
      final stream = ValueNotifier(parseEduBoard(_rapidThreeStepJson)!);
      addTearDown(stream.dispose);
      final container = await openBoard(tester, stream.value, stream: stream);
      await startPlayback(tester, autoplay);
      final next = find.byKey(const ValueKey('edu-board-next'));
      await tester.tap(next);
      await tester.pump();
      expect(study.requests, ['s2']);
      stream.value = parseEduBoard(_rapidThreeStepJson.replaceFirst('第二步提示', '修改后的提示'))!;
      await tester.pump();
      study.writes.single.complete(true);
      await tester.pump();
      expect(study.credited, isEmpty);
      expect(canvas(tester).layout.steps.keys, ['s1']);
      await tester.tap(next);
      await tester.pump();
      expect(study.requests, ['s2', 's2']);
      study.writes.last.complete(true);
      await tester.pump();
      await tester.pump();
      expect(study.credited, ['s2']);
      expect(canvas(tester).activeStepId, 's2');
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      expect(speaker.spoken.map((e) => e.text), ['第一步内容']);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final call in [false, true]) {
      for (final ended in [false, true]) {
        testWidgets(
          'pending switch reveals silently after audio takeover (autoplay: $autoplay, call: $call, ended: $ended)',
          (tester) async {
            final doc = parseEduBoard(_gatedBoardJson)!;
            final container = await openBoard(tester, doc);
            await startPlayback(tester, autoplay);
            await tester.tap(find.byKey(const ValueKey('edu-board-next')));
            await tester.pump();
            expect(study.requests, ['s2']);
            expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

            if (call) {
              final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
              dock.onActiveChanged!(true);
              await tester.pump();
              if (ended) dock.onActiveChanged!(false);
            } else {
              unawaited(container.read(readAloudProvider.notifier).toggle('chat:msg-1', '对话里的外部朗读'));
              await tester.pump();
              await tester.pump();
              speaker.emitLatest(CompanionVoiceEventType.start);
              await tester.pump();
              if (ended) speaker.emitLatest(CompanionVoiceEventType.done);
            }
            await tester.pump();
            final stopsBefore = speaker.stopCount;
            final expectedId = call || ended ? null : 'chat:msg-1';
            expect(container.read(readAloudProvider).id, expectedId);

            study.writes.single.complete(true);
            await tester.pump();
            await tester.pump();
            expect(study.credited, ['s2']);
            expect(canvas(tester).activeStepId, 's2');
            expect(container.read(readAloudProvider).id, expectedId);
            expect(speaker.stopCount, stopsBefore);
            expect(speaker.spoken.map((e) => e.text), ['第一步题目', if (!call) '对话里的外部朗读']);
            expect(find.text('暂停讲解'), findsNothing);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }

  testWidgets('direct speech, prefetch and resumed speech all redact synthetic credentials', (tester) async {
    final token = 'sk-test1'.padRight(40, '7');
    final withUnderscore = 'ghp_test'.padRight(40, '7');
    final doc = parseEduBoard(
      _plainThreeStepJson
          .replaceFirst('第一步推导', '第一步推导 $token $withUnderscore')
          .replaceFirst('第二步推导', '第二步推导 $token $withUnderscore'),
    )!;
    final controller = _TrackingReadAloud();
    final container = await openBoard(tester, doc, withStudy: false, tracker: controller);
    await startSingleStepSpeech(tester, container, 'edu_board:step-switch-plain:s1');
    expect(speaker.spoken.single.text, contains('第一步推导'));
    expect(controller.prefetched, contains(contains('第二步推导')));
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();
    expect(speaker.spoken.last.text, contains('第二步推导'));
    expect([...speaker.spoken.map((e) => e.text), ...controller.prefetched], everyElement(isNot(contains('77777777'))));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping next while reading step 1 stops step 1 immediately and speaks step 2 after ledger approval', (
    tester,
  ) async {
    final doc = parseEduBoard(_gatedBoardJson)!;
    final container = await openBoard(tester, doc);

    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s1');
    final stopsBefore = speaker.stopCount;

    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();

    // Old speech is cut immediately while ledger authorization is still pending.
    expect(speaker.stopCount, greaterThan(stopsBefore));
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(study.requests, ['s2']);
    expect(canvas(tester).activeStepId, 's1');
    expect(canvas(tester).layout.steps.keys, ['s1']);
    expect(speaker.spoken.map((e) => e.text), ['第一步题目']);

    // Once approved, step 2 reveals, activates, and starts speaking automatically.
    study.writes.single.complete(true);
    await tester.pump();
    await tester.pump();

    expect(study.credited, ['s2']);
    expect(canvas(tester).activeStepId, 's2');
    expect(canvas(tester).layout.steps.keys, ['s1', 's2']);
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s2');
    expect(speaker.spoken.map((e) => e.text), ['第一步题目', '第二步提示']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rapid switches (1 -> 2 -> 3) supersede pending step 2 auth so only step 3 activates and speaks', (
    tester,
  ) async {
    final doc = parseEduBoard(_rapidThreeStepJson)!;
    final container = await openBoard(tester, doc);

    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s1');

    // Switch 1 -> 2 (s2 is an assisted hint awaiting async ledger approval).
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(study.requests, ['s2']);

    // Rapidly advance to step 3 before step 2's ledger write completes.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    expect(study.requests, ['s2']); // shared pending write, no duplicate

    // Resolve step 2's write: stale step 2 selection must be ignored, only step 3 takes effect.
    study.writes.single.complete(true);
    await tester.pump();
    await tester.pump();

    expect(canvas(tester).activeStepId, 's3');
    expect(canvas(tester).layout.steps.keys, ['s1', 's2', 's3']);
    expect(study.credited, ['s2']);
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s3');
    expect(speaker.spoken.map((e) => e.text), ['第一步内容', '第三步概念']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a slower stale ledger approval finishing after a faster switch cannot take over step or speech', (
    tester,
  ) async {
    final doc = parseEduBoard(_staleAuthBoardJson)!;
    final container = await openBoard(tester, doc);

    // Move silently to step 2 (non-assisted) so steps 1 and 2 are both revealed.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 's2');

    // Start speaking step 2.
    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s2');

    // Tap next to step 3 (hint, slow ledger write) -> cuts step 2 immediately.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(study.requests, ['s3']);

    // Before step 3 resolves, switch to already-revealed step 1 (faster, synchronous).
    await tester.tap(find.byKey(const ValueKey('edu-board-prev')));
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 's1');
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s1');
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

    // Late completion of step 3's write must neither reveal s3 nor steal focus/speech from s1.
    study.writes.single.complete(true);
    await tester.pump();
    await tester.pump();

    expect(canvas(tester).activeStepId, 's1');
    expect(canvas(tester).layout.steps.keys, ['s1', 's2']);
    expect(study.credited, isEmpty);
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s1');
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
    expect(speaker.spoken.map((e) => e.text), ['第二步内容', '第一步内容']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rejected ledger auth on cross-hint jump stops old speech without revealing or speaking target', (
    tester,
  ) async {
    final doc = parseEduBoard(_gatedBoardJson)!;
    final container = await openBoard(tester, doc);

    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s1');

    // Jump across hint (s2) and result (s3) via two rapid next taps.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();

    // Old speech is already cut.
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(study.requests, ['s2']);

    // Approve s2, then reject s3.
    study.writes[0].complete(true);
    await tester.pump();
    expect(study.requests, ['s2', 's3']);
    study.writes[1].complete(false);
    await tester.pumpAndSettle();

    // Target step is neither revealed nor spoken, and no hidden step is credited.
    expect(canvas(tester).activeStepId, 's1');
    expect(canvas(tester).layout.steps.keys, ['s1']);
    expect(study.credited, isEmpty);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(speaker.spoken.map((e) => e.text), ['第一步题目']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('manual step switching while silent never starts speech unexpectedly', (tester) async {
    final doc = parseEduBoard(_allRevealedBoardJson)!;
    final container = await openBoard(tester, doc, withStudy: false);

    expect(speaker.spoken, isEmpty);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 's2');
    expect(speaker.spoken, isEmpty);

    await tester.tap(find.byKey(const ValueKey('edu-board-prev')));
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 's1');
    expect(speaker.spoken, isEmpty);

    await tester.tap(find.byKey(const ValueKey('board-card-s2')));
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 's2');
    expect(speaker.spoken, isEmpty);

    await tester.tap(find.byKey(const ValueKey('tool-blue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 's3');
    expect(speaker.spoken, isEmpty);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping next during lecture autoplay cuts step 1 and continues lecture from target step 2 to step 3', (
    tester,
  ) async {
    final doc = parseEduBoard(_plainThreeStepJson)!;
    final container = await openBoard(tester, doc, withStudy: false);

    // Start lecture autoplay on step 1.
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump();
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s1');
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('暂停讲解'), findsOneWidget);

    // Manually tap next while lecture autoplay is speaking step 1.
    final stopsBefore = speaker.stopCount;
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();

    expect(speaker.stopCount, greaterThan(stopsBefore));
    expect(canvas(tester).activeStepId, 's2');
    expect(find.text('暂停讲解'), findsOneWidget);
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s2');
    expect(speaker.spoken.map((e) => e.text), ['第一步推导', '第二步推导']);

    // Complete step 2 voice + writing -> lecture continues automatically to step 3.
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    speaker.emitLatest(CompanionVoiceEventType.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(canvas(tester).activeStepId, 's3');
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s3');
    expect(speaker.spoken.map((e) => e.text), ['第一步推导', '第二步推导', '第三步推导']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping next to the final step during lecture autoplay continues from the final step without wrapping to step 0', (
    tester,
  ) async {
    final doc = parseEduBoard(_plainTwoStepJson)!;
    final container = await openBoard(tester, doc, withStudy: false);

    // Start lecture autoplay on step 1 of a 2-step board.
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump();
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    // Manually skip to final step (s2): must lecture s2, never wrap back to s1.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();

    expect(canvas(tester).activeStepId, 's2');
    expect(find.text('暂停讲解'), findsOneWidget);
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s2');
    expect(speaker.spoken.map((e) => e.text), ['第一步推导', '第二步末步']);

    // Finish step 2 -> lecture completes cleanly without re-speaking step 1.
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    speaker.emitLatest(CompanionVoiceEventType.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(canvas(tester).activeStepId, 's2');
    expect(find.text('开始讲解'), findsOneWidget);
    expect(speaker.spoken.map((e) => e.text), ['第一步推导', '第二步末步']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('card tap and handwrite stepper follow speech cut/continue; replay and stop leave no lingering audio', (
    tester,
  ) async {
    final doc = parseEduBoard(_allRevealedBoardJson)!;
    final container = await openBoard(tester, doc, withStudy: false);

    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s1');

    // Tapping another revealed card cuts s1 and starts speaking s2.
    await tester.tap(find.byKey(const ValueKey('board-card-s2')));
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 's2');
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s2');
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

    // Ink-bar next stepper cuts s2 and speaks s3 while holding a pen tool.
    await tester.tap(find.byKey(const ValueKey('tool-blue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 's3');
    expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s3');
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

    // Replay via overflow menu cuts lingering speech cleanly and stays silent.
    await tester.tap(find.byKey(const ValueKey('edu-board-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-replay')));
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    await tester.pumpAndSettle();

    // Finish ink mode, start speaking s3 again, then tap stop button on card: toggles off cleanly without restarting.
    await tester.tap(find.byKey(const ValueKey('tool-finish-ink')));
    await tester.pumpAndSettle();
    await startSingleStepSpeech(tester, container, 'edu_board:${doc.id}:s3');
    await tester.tap(activeCardSpeakButton(tester));
    await tester.pump();
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(speaker.spoken.map((e) => e.text), ['第一步朗读', '第二步朗读', '第三步朗读', '第三步朗读']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('manual step switch does not stop unrelated non-board read-aloud', (tester) async {
    final doc = parseEduBoard(_allRevealedBoardJson)!;
    final container = await openBoard(tester, doc, withStudy: false);

    unawaited(container.read(readAloudProvider.notifier).toggle('chat:msg-1', '对话里的外部朗读'));
    await tester.pump();
    await tester.pump();
    speaker.emitLatest(CompanionVoiceEventType.start);
    await tester.pump();
    expect(container.read(readAloudProvider).id, 'chat:msg-1');
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);

    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();

    expect(canvas(tester).activeStepId, 's2');
    expect(container.read(readAloudProvider).id, 'chat:msg-1');
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
    expect(speaker.spoken.map((e) => e.text), ['对话里的外部朗读']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final approved in [false, true]) {
    testWidgets(
      'manual next during lecture autoplay cancels pending cues and gates resume on ledger (approved: $approved)',
      (tester) async {
        final doc = parseEduBoard(_gatedBoardJson)!;
        final container = await openBoard(tester, doc);

        await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
        await tester.pump();
        await tester.pump();
        speaker.emitLatest(CompanionVoiceEventType.start);
        await tester.pump(const Duration(milliseconds: 100));
        expect(canvas(tester).teacherCuesGetter!(), isEmpty);
        expect(find.text('暂停讲解'), findsOneWidget);

        final stopsBefore = speaker.stopCount;
        await tester.tap(find.byKey(const ValueKey('edu-board-next')));
        await tester.pump();

        expect(speaker.stopCount, greaterThan(stopsBefore));
        expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
        expect(study.requests, ['s2']);

        // Pending step-1 visual cues must stay cancelled while awaiting ledger auth.
        await tester.pump(const Duration(seconds: 2));
        expect(canvas(tester).teacherCuesGetter!(), isEmpty);
        expect(canvas(tester).layout.steps.keys, ['s1']);
        expect(speaker.spoken.map((e) => e.text), ['第一步题目']);

        study.writes.single.complete(approved);
        await tester.pump();
        await tester.pump();

        if (approved) {
          expect(study.credited, ['s2']);
          expect(canvas(tester).activeStepId, 's2');
          expect(canvas(tester).layout.steps.keys, ['s1', 's2']);
          expect(find.text('暂停讲解'), findsOneWidget);
          expect(container.read(readAloudProvider).id, 'edu_board:${doc.id}:s2');
          expect(speaker.spoken.map((e) => e.text), ['第一步题目', '第二步提示']);
        } else {
          expect(study.credited, isEmpty);
          expect(canvas(tester).activeStepId, 's1');
          expect(canvas(tester).layout.steps.keys, ['s1']);
          expect(find.text('开始讲解'), findsOneWidget);
          expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
          expect(speaker.spoken.map((e) => e.text), ['第一步题目']);
        }

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
