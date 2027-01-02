import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _SystemVoice extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() => const CompanionVoiceSettings(source: CompanionVoiceSource.system);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _FakeSpeaker extends Fake implements CompanionSpeaker {
  final output = StreamController<CompanionVoiceEvent>.broadcast();
  final lines = <String>[];
  int stopCount = 0;

  @override
  set settings(CompanionVoiceSettings value) {}

  @override
  set speechRate(double value) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Stream<CompanionVoiceEvent> get events => output.stream;

  @override
  void speak(String id, String text, {bool flush = false}) => lines.add(id);

  @override
  void stop() => stopCount++;

  void emitLatest(CompanionVoiceEventType type) => output.add(CompanionVoiceEvent(type, lines.last));
}

class _DelayedStudy extends EduBoardStudy {
  _DelayedStudy({this.autoApprove = false}) : super(ProviderContainer(), 'step-pause-session');

  final bool autoApprove;
  final requests = <String>[];
  final writes = <Completer<bool>>[];
  final credited = <String>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    if (autoApprove) return Future<bool>.value(true);
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

EduBoardDoc _makeDoc(List<EduBoardStep> steps, {String id = 'step-pause-board'}) {
  final columns = <int, List<EduBoardStep>>{};
  for (final step in steps) {
    columns.putIfAbsent(step.columnIndex, () => []).add(step);
  }
  return EduBoardDoc(
    id: id,
    title: '一步一停测试白板',
    columns: [
      for (final entry in columns.entries)
        EduBoardColumn(id: 'c${entry.key + 1}', title: '第 ${entry.key + 1} 栏', steps: entry.value),
    ],
    steps: steps,
  );
}

EduBoardStep _makeStep({
  required String id,
  int columnIndex = 0,
  int order = 0,
  EduStepKind kind = EduStepKind.derivation,
  String title = '',
  String body = '一二三四五六七八九十甲乙丙丁',
  String? say,
  List<EduBoardCue> cues = const [],
}) => EduBoardStep(
  id: id,
  columnIndex: columnIndex,
  order: order,
  kind: kind,
  title: title,
  body: body,
  say: say,
  cues: cues,
);

Widget _boardApp(
  Widget home, {
  List<Override> overrides = const [],
}) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: home,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduBoardPlayer stepByStep advance mode (C17)', () {
    test('EduLectureAdvanceMode.fromName parses valid values and defaults to continuous', () {
      expect(EduLectureAdvanceMode.fromName('stepByStep'), EduLectureAdvanceMode.stepByStep);
      expect(EduLectureAdvanceMode.fromName(' stepByStep '), EduLectureAdvanceMode.stepByStep);
      expect(EduLectureAdvanceMode.fromName('continuous'), EduLectureAdvanceMode.continuous);
      expect(EduLectureAdvanceMode.fromName(null), EduLectureAdvanceMode.continuous);
      expect(EduLectureAdvanceMode.fromName('unknown'), EduLectureAdvanceMode.continuous);
    });

    test('pauses before entering next step, flushes cues, and keeps currentIndex on finished step', () {
      const cue = EduBoardCue(id: 'c_tail', kind: EduCueKind.circle, stepId: 's1');
      final doc = _makeDoc([
        _makeStep(id: 's1', columnIndex: 0, order: 0, cues: const [cue]),
        _makeStep(id: 's2', columnIndex: 1, order: 1),
      ]);
      final player = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gapMs: 450,
        breathMs: 2500,
      )..start(nowMs: 0);

      expect(player.onVoiceStarted('s1', nowMs: 100), hasLength(1));
      // Write duration is 1000ms (14 chars / 14 cps), fallback cue triggers at 500ms -> 600ms.
      final cueEff = player.tick(600);
      expect(cueEff.whereType<EduPlayerCueEffect>().single.cue.id, 'c_tail');
      expect(player.tick(1100), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);

      // Voice ends naturally at 1300ms; stepByStep uses gapMs (450ms), never breathMs (2500ms).
      expect(player.onVoiceEnded('s1', nowMs: 1300), isEmpty);
      expect(player.tick(1749), isEmpty);

      final paused = player.tick(1750);
      expect(paused, hasLength(1));
      expect(
        paused.single,
        const EduPlayerStepPausedEffect(stepId: 's1', stepOrder: 0, nextIndex: 1),
      );
      expect(paused.whereType<EduPlayerAdvanceEffect>(), isEmpty);
      expect(player.phase, EduPlayerPhase.stepPaused);
      expect(player.currentIndex, 0);
      expect(player.currentStepId, 's1');
      expect(player.pausedNextIndex, 1);
      expect(player.currentProgress, 1.0);

      // Further ticks, late voice callbacks, or interrupts do not advance or mutate state.
      expect(player.tick(9000), isEmpty);
      expect(player.onVoiceStarted('s1', nowMs: 9100), isEmpty);
      expect(player.onInterrupt(nowMs: 9200), isEmpty);
      expect(player.hasCheckpoint, isFalse);
      expect(player.currentIndex, 0);
    });

    test('emits EduPlayerCompleteEffect on the final step even under stepByStep', () {
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0),
        _makeStep(id: 's2', order: 1),
      ]);
      final player = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gapMs: 450,
      )..start(fromIndex: 1, nowMs: 0);

      player.onVoiceStarted('s2', nowMs: 0);
      player.tick(1000);
      player.onVoiceEnded('s2', nowMs: 1100);
      expect(player.tick(1549), isEmpty);

      final done = player.tick(1550);
      expect(done.single, const EduPlayerCompleteEffect(lastStepId: 's2'));
      expect(player.phase, EduPlayerPhase.done);
      expect(player.currentIndex, -1);
      expect(player.pausedNextIndex, isNull);
    });

    test('handles upstream 0ms pace + delayed TTS + word-aligned cue + stepByStep without skipping or deadlock', () {
      const cue = EduBoardCue(id: 'c_neg', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0, say: '这里注意负号变化', cues: const [cue]),
        _makeStep(id: 's2', order: 1),
      ]);
      final player = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);

      expect(player.onVoiceLoadingChanged('s1', loading: true, nowMs: 0), isEmpty);
      final startEff = player.tick(1500);
      expect(startEff.whereType<EduPlayerStartWritingEffect>().single.durationMs, 0);

      // Still loading past 1500 + 450ms -> holds on s1 without pausing or advancing prematurely.
      expect(player.tick(1520), isEmpty);
      expect(player.tick(2000), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.currentIndex, 0);

      // Delayed TTS connects at 2100ms and provides word boundaries.
      expect(player.onVoiceStarted('s1', nowMs: 2100), isEmpty);
      expect(
        player.onWordBoundaries(
          's1',
          const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 300, text: '这里注意'),
            EdgeWordBoundary(offsetMs: 600, durationMs: 250, text: '负号'),
            EdgeWordBoundary(offsetMs: 850, durationMs: 250, text: '变化'),
          ],
          elapsedMs: 0,
          nowMs: 2100,
        ),
        isEmpty,
      );
      final cueEff = player.tick(2580);
      expect(cueEff.whereType<EduPlayerCueEffect>().single.cue.id, 'c_neg');

      // Voice ends -> pauses on s1 instead of entering s2.
      expect(player.onVoiceEnded('s1', nowMs: 3200), isEmpty);
      final paused = player.tick(3650);
      expect(paused.single, const EduPlayerStepPausedEffect(stepId: 's1', stepOrder: 0, nextIndex: 1));
      expect(player.currentIndex, 0);
      expect(player.phase, EduPlayerPhase.stepPaused);
    });

    test('interrupt and resume under stepByStep finishes step and pauses without entering next step', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1');
      const c2 = EduBoardCue(id: 'c2', kind: EduCueKind.arrow, stepId: 's1');
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0, body: 'a' * 21, cues: const [c1, c2]), // 1500ms
        _makeStep(id: 's2', order: 1),
      ]);
      final player = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gapMs: 450,
      )..start(nowMs: 0);

      player.onVoiceStarted('s1', nowMs: 0);
      expect(player.tick(600).whereType<EduPlayerCueEffect>().single.cue.id, 'c1');

      player.onInterrupt(nowMs: 600);
      expect(player.phase, EduPlayerPhase.interrupted);
      expect(player.tick(5000), isEmpty);

      final resumed = player.onInterruptAnswered(nowMs: 5000, voiceStopped: true);
      expect(resumed.single, isA<EduPlayerResumeEffect>());

      // Remaining 900ms finishes writing at 5900ms (firing c2 at 5400ms), then pauses at 6350ms.
      expect(player.tick(5400).whereType<EduPlayerCueEffect>().single.cue.id, 'c2');
      expect(player.tick(5900), isEmpty);
      final paused = player.tick(6350);
      expect(paused.single, const EduPlayerStepPausedEffect(stepId: 's1', stepOrder: 0, nextIndex: 1));
      expect(player.currentIndex, 0);
      expect(player.emittedCueIds, {'c1', 'c2'});
    });

    test('setAdvanceMode switches dynamically mid-step and during cross-column breath pause', () {
      final doc = _makeDoc([
        _makeStep(id: 's1', columnIndex: 0, order: 0),
        _makeStep(id: 's2', columnIndex: 1, order: 1),
      ]);

      // 1. Start continuous, switch to stepByStep during cross-column breathMs(2500) pause -> stops on s1.
      final p1 = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.continuous,
        gapMs: 450,
        breathMs: 2500,
      )..start(nowMs: 0);
      p1.onVoiceStarted('s1', nowMs: 0);
      p1.tick(1000);
      p1.onVoiceEnded('s1', nowMs: 1000);
      expect(p1.tick(1600), isEmpty); // 600ms into 2500ms breath
      p1.setAdvanceMode(EduLectureAdvanceMode.stepByStep);
      // Target shortened from 2500ms to gapMs(450ms), so next tick pauses on s1 immediately.
      final paused = p1.tick(1620);
      expect(paused.single, const EduPlayerStepPausedEffect(stepId: 's1', stepOrder: 0, nextIndex: 1));
      expect(p1.currentIndex, 0);

      // 2. Start stepByStep, switch to continuous mid-step -> advances to s2 after breathMs.
      final p2 = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gapMs: 450,
        breathMs: 2500,
      )..start(nowMs: 0);
      p2.onVoiceStarted('s1', nowMs: 0);
      p2.tick(500);
      p2.setAdvanceMode(EduLectureAdvanceMode.continuous);
      p2.tick(1000);
      p2.onVoiceEnded('s1', nowMs: 1000);
      expect(p2.tick(1500), isEmpty);
      final adv = p2.tick(3500).single as EduPlayerAdvanceEffect;
      expect(adv.toStepId, 's2');
      expect(p2.currentIndex, 1);
    });
  });

  group('EduBoardPlayer manual pause & resume (C16)', () {
    test('mid-write manual pause keeps progress & emitted cues without touching breakStack', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1');
      const c2 = EduBoardCue(id: 'c2', kind: EduCueKind.arrow, stepId: 's1');
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0, body: 'a' * 21, cues: const [c1, c2]), // 1500ms -> c1@500, c2@1000
        _makeStep(id: 's2', order: 1),
      ]);
      final player = EduBoardPlayer(
        doc: doc,
        advanceMode: EduLectureAdvanceMode.stepByStep,
        gapMs: 450,
      )..start(nowMs: 0);

      player.onVoiceStarted('s1', nowMs: 0);
      expect(player.tick(600).whereType<EduPlayerCueEffect>().single.cue.id, 'c1');
      expect(player.currentProgress, closeTo(0.4, 1e-6));

      // Manual pause at 600ms: isolated from breakStack, retains progress & emitted c1.
      player.pause(nowMs: 600);
      expect(player.phase, EduPlayerPhase.paused);
      expect(player.hasCheckpoint, isFalse);
      expect(player.currentProgress, closeTo(0.4, 1e-6));
      expect(player.emittedCueIds, {'c1'});
      expect(player.tick(5000), isEmpty);

      // Manual resume: re-opens voice gate, keeps 40% progress, resumes remaining 900ms on voice start.
      expect(player.resumeFromPause(nowMs: 5000), isTrue);
      expect(player.phase, EduPlayerPhase.awaitingVoice);
      expect(player.currentProgress, closeTo(0.4, 1e-6));

      final voiceStart = player.onVoiceStarted('s1', nowMs: 5100);
      expect(voiceStart.whereType<EduPlayerCueEffect>(), isEmpty); // c1 NOT replayed!
      final writeEff = voiceStart.whereType<EduPlayerStartWritingEffect>().single;
      expect(writeEff.isResume, isTrue);
      expect(writeEff.durationMs, 900);

      // 400ms later (writeElapsed = 1000ms): only c2 fires; c1 never repeats.
      final mid = player.tick(5500);
      expect(mid.map((e) => (e as EduPlayerCueEffect).cue.id), ['c2']);
      expect(player.emittedCueIds, {'c1', 'c2'});

      // Writing completes at 6000ms, waits for voice end at 6400ms, then pauses at 6850ms.
      expect(player.tick(6000), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.onVoiceEnded('s1', nowMs: 6400), isEmpty);
      expect(
        player.tick(6850).single,
        const EduPlayerStepPausedEffect(stepId: 's1', stepOrder: 0, nextIndex: 1),
      );
    });

    test('post-write manual pause resumes speaking without rewinding writing or replaying word cues', () {
      const cEarly = EduBoardCue(id: 'c_early', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      const cLate = EduBoardCue(id: 'c_late', kind: EduCueKind.underline, stepId: 's1', word: '展开');
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0, say: '注意负号，然后再展开计算', cues: const [cEarly, cLate]),
        _makeStep(id: 's2', order: 1),
      ]);
      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '注意'),
        EdgeWordBoundary(offsetMs: 600, durationMs: 250, text: '负号'),
        EdgeWordBoundary(offsetMs: 1400, durationMs: 300, text: '展开'),
      ];

      final player = EduBoardPlayer(doc: doc, gapMs: 450)..start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0);
      player.onWordBoundaries('s1', boundaries, elapsedMs: 0, nowMs: 0);
      expect(player.tick(480).whereType<EduPlayerCueEffect>().single.cue.id, 'c_early');
      expect(player.tick(1100), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.currentProgress, 1.0);

      // Pause while speaking after writing finished (before c_late at 1280ms).
      player.pause(nowMs: 1100);
      expect(player.phase, EduPlayerPhase.paused);
      expect(player.currentProgress, 1.0);

      expect(player.resumeFromPause(nowMs: 4000), isTrue);
      // Voice starts again: already written -> enters speaking directly (no StartWritingEffect).
      final startEffects = player.onVoiceStarted('s1', nowMs: 4100);
      expect(startEffects.whereType<EduPlayerStartWritingEffect>(), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.currentProgress, 1.0);

      // Word boundaries replay from 0ms: c_early MUST NOT replay at 480ms; c_late fires once at 1280ms.
      expect(player.onWordBoundaries('s1', boundaries, elapsedMs: 0, nowMs: 4100), isEmpty);
      expect(player.tick(4580), isEmpty);
      final late = player.tick(5380);
      expect(late.whereType<EduPlayerCueEffect>().single.cue.id, 'c_late');
    });
  });

  group('EduBoardStore & eduBoardAdvanceModeProvider persistence', () {
    test('persists edu_board.advance_mode.v1 across container restarts without writing playbackRate', () async {
      final first = ProviderContainer();
      addTearDown(first.dispose);
      expect(first.read(eduBoardAdvanceModeProvider), EduLectureAdvanceMode.continuous);

      first.read(eduBoardAdvanceModeProvider.notifier).select(EduLectureAdvanceMode.stepByStep);
      expect(first.read(eduBoardAdvanceModeProvider), EduLectureAdvanceMode.stepByStep);
      await Future<void>.delayed(Duration.zero);

      expect(await EduBoardStore.loadAdvanceMode(), 'stepByStep');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('edu_board.advance_mode.v1'), 'stepByStep');
      expect(prefs.getKeys().where((k) => k.contains('playback')), isEmpty);

      // Rebuilding ProviderContainer (simulated restart) hydrates stepByStep automatically.
      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      expect(await restarted.read(eduBoardAdvanceModeProvider.notifier).ensureLoaded(), EduLectureAdvanceMode.stepByStep);
      expect(restarted.read(eduBoardAdvanceModeProvider), EduLectureAdvanceMode.stepByStep);

      // Local selection before hydration completes wins over stale disk value.
      final race = ProviderContainer();
      addTearDown(race.dispose);
      race.read(eduBoardAdvanceModeProvider.notifier).select(EduLectureAdvanceMode.continuous);
      await Future<void>.delayed(Duration.zero);
      expect(race.read(eduBoardAdvanceModeProvider), EduLectureAdvanceMode.continuous);
    });
  });

  group('EduBoardPage & Settings step-pause + manual pause/resume widgets', () {
    testWidgets('whiteboard toggle persists stepByStep across a second board and authorizes next step via ledger', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final study = _DelayedStudy();
      addTearDown(study.container.dispose);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

      final board1 = _makeDoc(
        [
          _makeStep(id: 'b1s1', order: 0, kind: EduStepKind.problem, title: '第一课第一步', body: '简短题干'),
          _makeStep(id: 'b1s2', order: 1, kind: EduStepKind.hint, title: '第一课提示', body: '隐藏提示'),
        ],
        id: 'lesson-1',
      );
      final board2 = _makeDoc(
        [
          _makeStep(id: 'b2s1', order: 0, kind: EduStepKind.derivation, title: '第二课第一步', body: '简短推导'),
          _makeStep(id: 'b2s2', order: 1, kind: EduStepKind.derivation, title: '第二课第二步', body: '下一段推导'),
        ],
        id: 'lesson-2',
      );

      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(
            doc: board1,
            archive: archive,
            study: study,
            onAssistReveal: (s) => study.credited.add(s.id),
          ),
          overrides: [
            eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Overflow menu toggle switches from 连着讲 to 一步一停.
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('edu-board-advance-mode'));
      expect(toggle, findsOneWidget);
      expect(find.descendant(of: toggle, matching: find.textContaining('连着讲')), findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();

      // Start lecture on lesson 1: finishes step 1 (bounded voice-load timeout + gap)
      // and pauses WITHOUT requesting or revealing step 2.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(study.requests, isEmpty);
      expect(find.byKey(const ValueKey('board-card-b1s2')), findsNothing);
      expect(find.text('继续下一段'), findsOneWidget);

      // Tapping 继续下一段 goes through _revealThrough ledger authorization before entering b1s2.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(study.requests, ['b1s2']);
      expect(find.byKey(const ValueKey('board-card-b1s2')), findsNothing);

      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 600));
      expect(study.credited, ['b1s2']);
      expect(find.byKey(const ValueKey('board-card-b1s2')), findsOneWidget);
      // Final step completes back to 开始讲解 (never stuck in stepPaused).
      expect(find.text('开始讲解'), findsOneWidget);

      // Open a brand-new second board in a fresh ProviderScope: stepByStep is STILL persisted!
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: board2, archive: archive, autoStartLecture: true),
          overrides: [
            eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.byKey(const ValueKey('board-card-b2s2')), findsNothing);
      expect(find.text('继续下一段'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: toggle, matching: find.textContaining('一步一停')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('manual pause keeps mid-write progress, restarts voice on resume, and never replays fired cues', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final speaker = _FakeSpeaker();
      addTearDown(speaker.output.close);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

      const c1 = EduBoardCue(id: 'c_early', kind: EduCueKind.circle, stepId: 's1', target: EduCueTarget.title);
      const c2 = EduBoardCue(id: 'c_late', kind: EduCueKind.underline, stepId: 's1', target: EduCueTarget.body);
      final doc = _makeDoc(
        [
          _makeStep(
            id: 's1',
            order: 0,
            title: '分步推导',
            body: '这是一段包含足够多字数的板书讲解，用来验证中途手动暂停不会清空进度且续讲不重放批注。',
            say: '这是一段用来测试手动暂停和继续重讲的语音。',
            cues: const [c1, c2],
          ),
          _makeStep(id: 's2', order: 1, title: '第二步', body: '下一步内容', say: '第二步'),
        ],
        id: 'manual-pause-board',
      );

      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: doc, archive: archive),
          overrides: [
            speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
            speechSpeakerProvider.overrideWithValue(speaker),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Start lecture -> voice begins -> advance past c_early (~33% of write) but before c_late (~66%).
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(speaker.lines, hasLength(1));
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();

      // Normal pace on ~45 chars is ~5625ms -> c_early triggers at ~1875ms, c_late at ~3750ms.
      await tester.pump(const Duration(milliseconds: 2400));
      final cardFinder = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's1');
      final canvasFinder = find.byType(EduBoardCanvas);
      final midProgress = tester.widget<EduBoardCard>(cardFinder).writeProgress;
      expect(midProgress, greaterThan(0.25));
      expect(midProgress, lessThan(0.85));

      final cuesBeforePause = tester.widget<EduBoardCanvas>(canvasFinder).teacherCuesGetter!();
      expect(cuesBeforePause.map((c) => c.cue.id), contains('c_early'));
      expect(cuesBeforePause.map((c) => c.cue.id), isNot(contains('c_late')));

      // Tap manual 暂停讲解.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();

      final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
      expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsNothing);
      expect(find.text('继续讲解'), findsOneWidget);

      // Progress stays frozen (does not revert to 0 or jump to 1) while paused.
      await tester.pump(const Duration(seconds: 2));
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(midProgress, 0.03));

      // Clear drawn visual marks while paused so any replay of c_early on resume shows up immediately.
      await tester.tap(find.byKey(const ValueKey('edu-board-clear-cues')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.widget<EduBoardCanvas>(canvasFinder).teacherCuesGetter!(), isEmpty);

      // Tap 继续讲解 -> restarts speech on current step, keeps progress, finishes writing without replaying c_early.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(speaker.lines, hasLength(2));
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(midProgress, 0.03));

      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3600));

      // Card finished writing; only c_late fired after resume, c_early was NOT replayed!
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(1.0, 1e-6));
      final cuesAfterResume = tester.widget<EduBoardCanvas>(canvasFinder).teacherCuesGetter!();
      expect(cuesAfterResume.map((c) => c.cue.id), ['c_late']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('InterfacePage exposes 讲解推进节奏 in EDU mode and hides it in non-EDU', (
      tester,
    ) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 6);

      final segFinder = find.byKey(const ValueKey('edu-board-advance-mode-segment'));
      await tester.scrollUntilVisible(segFinder, 140, scrollable: find.byType(Scrollable).first);
      await pumpFrames(tester, 2);
      expect(segFinder, findsOneWidget);
      expect(find.text('讲解推进节奏'), findsOneWidget);

      await tester.tap(find.text('一步一停'));
      await pumpFrames(tester, 3);
      final container = ProviderScope.containerOf(tester.element(segFinder));
      expect(container.read(eduBoardAdvanceModeProvider), EduLectureAdvanceMode.stepByStep);

      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-board-advance-mode-segment')), findsNothing);
    });

    testWidgets('390px phone viewport renders overflow advance-mode control without overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _makeDoc([
        _makeStep(id: 'p1', order: 0, title: '第一步', body: '内容一'),
        _makeStep(id: 'p2', order: 1, title: '第二步', body: '内容二'),
      ]);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      await tester.pumpWidget(_boardApp(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-advance-mode')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pausing during delayed ledger auth holds reveal and resumes with a single ledger charge', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final study = _DelayedStudy();
      addTearDown(study.container.dispose);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

      final doc = _makeDoc(
        [
          _makeStep(id: 'd1', order: 0, kind: EduStepKind.problem, title: '例题', body: '简短题干'),
          _makeStep(id: 'd2', order: 1, kind: EduStepKind.hint, title: '提示', body: '需要账本授权'),
        ],
        id: 'delayed-auth-pause-board',
      );

      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(
            doc: doc,
            archive: archive,
            study: study,
            onAssistReveal: (s) => study.credited.add(s.id),
          ),
          overrides: [
            eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-advance-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.text('继续下一段'), findsOneWidget);

      // Request advance to d2; ledger authorization is still pending.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(study.requests, ['d2']);
      expect(find.byKey(const ValueKey('board-card-d2')), findsNothing);
      expect(find.text('暂停讲解'), findsOneWidget);

      // Pause while ledger write is still in flight — must NOT be swallowed.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(find.text('继续讲解'), findsOneWidget);

      // Late ledger completion while paused MUST NOT reveal d2 or credit assist yet.
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('board-card-d2')), findsNothing);
      expect(study.credited, isEmpty);

      // Resuming reuses the already-completed ledger write (charged once) and reveals d2.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(study.requests, ['d2']);
      expect(study.credited, ['d2']);
      expect(find.byKey(const ValueKey('board-card-d2')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('manual pause shows awaiting-voice placeholder and blocks late archive reveal while keeping progress', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final speaker = _FakeSpeaker();
      addTearDown(speaker.output.close);
      final restoreGate = Completer<EduBoardSnapshot?>();
      final doc = _makeDoc(
        [
          _makeStep(id: 'a1', order: 0, title: '第一步', body: '开场白板内容', say: '第一步朗读'),
          _makeStep(id: 'a2', order: 1, title: '第二步', body: '不能在暂停时提前展开', say: '第二步朗读'),
        ],
        id: 'late-archive-pause-board',
      );
      final archive = _DelayedArchive(restoreGate.future);

      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: doc, archive: archive),
          overrides: [
            speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
            speechSpeakerProvider.overrideWithValue(speaker),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Start lecture and immediately pause while still awaiting voice (progress == 0).
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();

      expect(find.text('第 1 步已暂停'), findsOneWidget);
      expect(find.text('继续讲解'), findsOneWidget);

      // Late archive snapshot with revealedCount == 2 finishes during manual pause:
      // must NOT reveal step 2 while paused, and must keep furthest reveal intact.
      restoreGate.complete(EduBoardSnapshot.fromDoc(doc, revealedCount: 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('board-card-a2')), findsNothing);
      expect(find.text('第 1 步已暂停'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('tap-to-skip handwriting never rewinds after manual pause and resume', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final speaker = _FakeSpeaker();
      addTearDown(speaker.output.close);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      final doc = _makeDoc(
        [
          _makeStep(
            id: 'skip1',
            order: 0,
            title: '跳过板书测试',
            body: '这是一段很长的推导内容，用来确保点击跳过后板书已完整显示且手动暂停再续讲时不会倒退回半截。',
            say: '这是一段用来测试点击跳过后暂停续讲不回退的朗读文本。',
          ),
          _makeStep(id: 'skip2', order: 1, title: '第二步', body: '下一步内容', say: '第二步'),
        ],
        id: 'skip-no-rewind-board',
      );

      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: doc, archive: archive),
          overrides: [
            speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
            speechSpeakerProvider.overrideWithValue(speaker),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      final cardFinder = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 'skip1');
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, lessThan(0.7));

      // Student taps the active card to finish writing immediately.
      await tester.tap(cardFinder);
      await tester.pump();
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(1.0, 1e-6));

      // Pause and resume: displayed progress MUST stay at 1.0 (never rewind to player's ~0.15).
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      expect(find.text('继续讲解'), findsOneWidget);
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(1.0, 1e-6));

      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      speaker.emitLatest(CompanionVoiceEventType.start);
      await tester.pump();
      expect(tester.widget<EduBoardCard>(cardFinder).writeProgress, closeTo(1.0, 1e-6));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('320dp narrow viewport renders bottom bar without overflow across advance modes and pause states', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final singleStepDoc = _makeDoc([
        _makeStep(id: 'n1', order: 0, title: '第一步', body: '简短内容'),
      ]);
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: singleStepDoc, archive: archive),
          overrides: [
            eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-advance-mode')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('edu-board-advance-mode')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Multi-step stepByStep walkthrough on compact phone width (360dp) transitions cleanly to 下一段.
      tester.view.physicalSize = const Size(360, 640);
      final twoStepDoc = _makeDoc([
        _makeStep(id: 'm1', order: 0, title: '第一步', body: '简短内容'),
        _makeStep(id: 'm2', order: 1, title: '第二步', body: '下一段内容'),
      ]);
      await tester.pumpWidget(
        _boardApp(
          EduBoardPage(doc: twoStepDoc, archive: archive),
          overrides: [
            eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Advance mode persisted as 一步一停 from Part 1 above.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.text('下一段'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets(
      'stepByStep suppresses cross-step link cue reveal even when ledger approves before step 1 finishes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final board = parseEduBoard(
          '{"id":"linked-step-pause","steps":[{"id":"q","kind":"problem","body":"Question",'
          '"cues":[{"kind":"link","stepId":"q","toStepId":"a"}]},'
          '{"id":"middle","kind":"concept","body":"Intermediate step"},'
          '{"id":"a","kind":"result","body":"Result"}]}',
        )!;
        final study = _DelayedStudy(autoApprove: true);
        final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

        await tester.pumpWidget(
          _boardApp(
            EduBoardPage(
              doc: board,
              study: study,
              archive: archive,
              autoStartLecture: true,
              onAssistReveal: (step) => study.credited.add(step.id),
            ),
            overrides: [
              eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
              eduBoardAdvanceModeProvider.overrideWith(_StepByStepAdvanceModeController.new),
            ],
          ),
        );
        // Pump through step 1 writing, cross-step link cue fire window, and step-pause breath.
        await tester.pump();
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
        // Before clicking 继续/下一段, neither middle nor answer step 'a' may appear or be credited.
        expect(canvas().layout.steps.keys, ['q']);
        expect(study.requests, isEmpty);
        expect(study.credited, isEmpty);
        expect(canvas().teacherCuesGetter!(), isEmpty);
        expect(find.text('继续下一段'), findsOneWidget);

        // First click advances only to 'middle'; 'a' stays hidden.
        await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(canvas().layout.steps.keys, ['q', 'middle']);
        expect(study.requests, isEmpty);
        expect(study.credited, isEmpty);
        expect(find.text('继续下一段'), findsOneWidget);

        // Second click advances to 'a', authorizing and revealing the result step.
        await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(canvas().layout.steps.keys, ['q', 'middle', 'a']);
        expect(study.requests, ['a']);
        expect(study.credited, ['a']);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'switching to stepByStep while a cross-step link ledger request is pending blocks early reveal on approval',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final board = parseEduBoard(
          '{"id":"linked-step-pause-inflight","steps":[{"id":"q","kind":"problem","body":"Question",'
          '"cues":[{"kind":"link","stepId":"q","toStepId":"a"}]},'
          '{"id":"middle","kind":"concept","body":"Intermediate step"},'
          '{"id":"a","kind":"result","body":"Result"}]}',
        )!;
        final study = _DelayedStudy();
        final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

        await tester.pumpWidget(
          _boardApp(
            EduBoardPage(
              doc: board,
              study: study,
              archive: archive,
              autoStartLecture: true,
              onAssistReveal: (step) => study.credited.add(step.id),
            ),
            overrides: [
              eduBoardWritePaceProvider.overrideWith(_InstantPaceController.new),
            ],
          ),
        );
        // Wait until the cross-step link cue requests ledger approval for 'a' while step 1 is still active.
        for (var i = 0; i < 100 && study.requests.isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(study.requests, ['a']);
        EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
        expect(canvas().layout.steps.keys, ['q']);

        // Switch to 一步一停 via overflow menu BEFORE the ledger completes, then approve before step 1 finishes.
        await tester.tap(find.byKey(const ValueKey('edu-board-more')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byKey(const ValueKey('edu-board-advance-mode')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        study.writes.single.complete(true);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // Answer 'a' must NOT appear early before the user clicks 下一段.
        expect(canvas().layout.steps.keys, ['q']);
        expect(study.credited, isEmpty);
        expect(canvas().teacherCuesGetter!(), isEmpty);
        expect(find.text('继续下一段'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}

class _StepByStepAdvanceModeController extends EduBoardAdvanceModeController {
  @override
  bool get isLoaded => true;

  @override
  EduLectureAdvanceMode build() => EduLectureAdvanceMode.stepByStep;

  @override
  Future<EduLectureAdvanceMode> ensureLoaded() async => EduLectureAdvanceMode.stepByStep;
}

class _DelayedArchive extends EduBoardArchive {
  _DelayedArchive(this._loadFuture) : super(rootDir: () async => throw StateError('memory'));

  final Future<EduBoardSnapshot?> _loadFuture;

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) => _loadFuture;

  @override
  Future<EduBoardSnapshot> saveSnapshot(EduBoardSnapshot snapshot) async => snapshot;

  @override
  Future<EduBoardSnapshot?> updateRevealedCount(
    String id,
    int revealedCount, {
    String? sessionId,
    EduBoardDoc? source,
  }) async => null;
}

class _InstantPaceController extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => EduBoardWritePace.upstream;

  @override
  Future<EduBoardWritePace> ensureLoaded() async => EduBoardWritePace.upstream;
}
