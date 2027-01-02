import 'package:dsh_app/board/edu_board_choreography.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_store.dart' show EduBoardWritePace;
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:flutter_test/flutter_test.dart';

EduBoardDoc _makeDoc(List<EduBoardStep> steps) {
  final columns = <int, List<EduBoardStep>>{};
  for (final step in steps) {
    columns.putIfAbsent(step.columnIndex, () => []).add(step);
  }
  final colList = [
    for (final entry in columns.entries)
      EduBoardColumn(id: 'c${entry.key + 1}', title: '列 ${entry.key + 1}', steps: entry.value),
  ];
  return EduBoardDoc(id: 'test-board', title: '测试白板', columns: colList, steps: steps);
}

EduBoardStep _makeStep({
  required String id,
  int columnIndex = 0,
  int order = 0,
  EduStepKind kind = EduStepKind.derivation,
  String title = '',
  String body = '一二三四五六七八九十甲乙丙丁', // 14 chars -> 1000ms at 14 chars/s
  String? formula,
  String? why,
  String? say,
  List<EduBoardCue> cues = const [],
  Map<String, String> cuePhrases = const {},
}) {
  return EduBoardStep(
    id: id,
    columnIndex: columnIndex,
    order: order,
    kind: kind,
    title: title,
    body: body,
    formula: formula,
    why: why,
    say: say,
    cues: cues,
    cuePhrases: cuePhrases,
  );
}

void main() {
  test('a lecture can follow an append but cannot inherit a changed or truncated stream', () {
    final first = _makeStep(id: 'one');
    final second = _makeStep(id: 'two', order: 1);
    final initial = _makeDoc([first]);
    final player = EduBoardPlayer(doc: initial)..start(nowMs: 0);
    final full = _makeDoc([first, second]);
    expect(player.followStream(full), isTrue);
    expect(player.followStream(initial), isFalse);
    expect(player.followStream(full.copyWith(ledgerKey: 'another paper')), isFalse);
    expect(player.followStream(full.copyWith(id: 'another board')), isFalse);
    expect(player.followStream(_makeDoc([_makeStep(id: 'one', body: 'changed'), second])), isFalse);
    expect(player.doc, same(full));
    player.dispose();
    expect(player.followStream(full), isFalse);
  });

  group('Prediction advancement barrier', () {
    EduBoardDoc prediction({bool last = false, bool explicitCue = true, String question = '先猜'}) =>
        parseEduBoardMap({
          'id': 'prediction',
          'title': '问题',
          'steps': [
            {
              'id': 'p',
              'body': '答案',
              'say': '解释答案',
              'predict': {
                'question': question,
                'options': ['甲', '乙'],
              },
              if (explicitCue)
                'cues': [
                  {'kind': 'circle', 'note': '答案', 'word': '答案'},
                ],
            },
            if (!last) {'id': 'next', 'body': '下一步'},
          ],
        })!;

    for (final mode in EduLectureAdvanceMode.values) {
      for (final withVoice in [true, false]) {
        for (final pace in [EduBoardWritePace.normal, EduBoardWritePace.upstream]) {
          test('$mode, $pace, voice=$withVoice waits through clock jumps and releases only on commit', () {
            final player = EduBoardPlayer(
              doc: prediction(explicitCue: withVoice),
              pace: pace,
              advanceMode: mode,
              gapMs: 0,
              fallbackCues: (_) => const [EduBoardCue(id: 'auto', kind: EduCueKind.circle)],
            )..start();
            expect(player.segment, EduStepNarrationSegment.prompt);
            final effects = <EduBoardPlayerEffect>[
              if (withVoice) ...[
                ...player.onVoiceStarted('p', nowMs: 0),
                ...player.onWordBoundaries('p', const [
                  EdgeWordBoundary(offsetMs: 100, durationMs: 400, text: '答案'),
                ], elapsedMs: 60000, nowMs: 60000, boundariesComplete: true),
                ...player.tickAudioClock('p', elapsedMs: 60000, nowMs: 60000),
                ...player.finishWritingNow(nowMs: 60000),
                ...player.onVoiceEnded('p', nowMs: 60000),
              ] else
                ...player.tick(60000),
              ...player.tick(120000),
              ...player.onVoiceEnded('p', nowMs: 120000),
              ...player.onCueProgress(120000),
            ];
            expect(effects.single, isA<EduPlayerAwaitInteractionEffect>());
            expect(player.phase, EduPlayerPhase.awaitingInteraction);
            expect(player.currentStepId, 'p');
            expect(player.pausedNextIndex, isNull);
            expect(player.emittedCueIds, isEmpty);
            expect(player.onPredictionCommitted('p', nowMs: 120000).single, isA<EduPlayerStartExplanationEffect>());
            expect(player.onPredictionCommitted('p', nowMs: 120000), isEmpty);
            expect(player.currentElapsedMs, 0);
            expect(player.currentProgress, 0);
            expect(player.segment, EduStepNarrationSegment.explanation);
            final released = [
              ...player.tick(125000),
              ...player.tick(185000),
            ];
            expect(released.whereType<EduPlayerCueEffect>(), hasLength(1));
            expect(
              released.last,
              mode.pausesAfterStep ? isA<EduPlayerStepPausedEffect>() : isA<EduPlayerAdvanceEffect>(),
            );
          });
        }
      }
    }

    test('a silent final prompt can survive nested interruptions, reset, then finish exactly once', () {
      final player = EduBoardPlayer(doc: prediction(last: true, question: r'$$$$'))..start();
      expect(player.phase, EduPlayerPhase.awaitingInteraction);
      player.onInterrupt(nowMs: 100);
      player.onInterrupt(nowMs: 200);
      expect(player.breakStack.first.previousPhase, EduPlayerPhase.awaitingInteraction);
      player.onInterruptAnswered(nowMs: 60000, voiceStopped: true);
      expect(player.phase, EduPlayerPhase.interrupted);
      player.onInterruptAnswered(nowMs: 90000, voiceStopped: true);
      expect(player.phase, EduPlayerPhase.awaitingInteraction);
      expect(player.currentElapsedMs, 0);
      expect(player.tick(150000), isEmpty);

      player.onPredictionCommitted('p', nowMs: 150000);
      player.onVoiceStarted('p', nowMs: 150000);
      player.onWordBoundaries('p', const [], nowMs: 150000, boundariesComplete: true);
      player.tickAudioClock('p', elapsedMs: 6000);
      expect(player.emittedCueIds, isNotEmpty);
      expect(player.onPredictionReset('p', nowMs: 156000).single, isA<EduPlayerAwaitInteractionEffect>());
      expect(player.emittedCueIds, isEmpty);
      expect(player.onVoiceEnded('p', nowMs: 156001), isEmpty);
      expect(player.tick(216000), isEmpty);
      expect(player.phase, EduPlayerPhase.awaitingInteraction);
      player.onPredictionCommitted('p', nowMs: 216000);
      player.tick(221000);
      expect(player.tick(281000).whereType<EduPlayerCompleteEffect>(), hasLength(1));
      expect(player.phase, EduPlayerPhase.done);
    });

    test('a loading timeout and an append preserve the waiting cursor across LIFO changes', () {
      final player = EduBoardPlayer(doc: prediction(last: true))..start();
      player.onVoiceLoadingChanged('p', loading: true, nowMs: 0);
      player.tick(1600);
      expect(player.tick(60000).single, isA<EduPlayerAwaitInteractionEffect>());
      expect(player.followStream(prediction()), isTrue);
      expect(player.tick(120000), isEmpty);
      expect(player.currentStepId, 'p');
      player.onInterrupt(nowMs: 120000);
      player.onInterrupt(nowMs: 120001);
      expect(player.onPredictionCommitted('p', nowMs: 120002), isEmpty);
      expect(player.onInterruptAnswered(nowMs: 120003), isEmpty);
      expect(player.onInterruptAnswered(nowMs: 120004).single, isA<EduPlayerStartExplanationEffect>());
      player.onVoiceStarted('p', nowMs: 120005);
      player.onInterrupt(nowMs: 120100);
      player.onPredictionReset('p', nowMs: 120101);
      expect(player.onInterruptAnswered(nowMs: 120102).single, isA<EduPlayerAwaitInteractionEffect>());
      expect(player.tick(180102), isEmpty);
      expect(player.emittedCueIds, isEmpty);
    });
  });

  group('Voice gating & write duration', () {
    test('waits in awaitingVoice and starts writing immediately on onVoiceStarted', () {
      final doc = _makeDoc([_makeStep(id: 's1')]);
      final player = EduBoardPlayer(doc: doc);

      expect(player.phase, EduPlayerPhase.idle);
      expect(player.currentStepId, isNull);

      player.start();
      expect(player.phase, EduPlayerPhase.awaitingVoice);
      expect(player.currentStepId, 's1');
      expect(player.currentProgress, 0.0);

      expect(player.tick(500), isEmpty);
      expect(player.tick(1499), isEmpty);
      expect(player.phase, EduPlayerPhase.awaitingVoice);

      final effects = player.onVoiceStarted('s1', nowMs: 1499);
      expect(effects, hasLength(1));
      final startWrite = effects.single as EduPlayerStartWritingEffect;
      expect(startWrite.stepId, 's1');
      expect(startWrite.stepOrder, 0);
      expect(startWrite.durationMs, 1000);
      expect(startWrite.fromGateFallback, isFalse);
      expect(player.phase, EduPlayerPhase.writing);

      // Duplicate onVoiceStarted for the same step is ignored.
      expect(player.onVoiceStarted('s1', nowMs: 1550), isEmpty);
    });

    test('triggers fallback writing when tick exceeds gateMs in silence', () {
      final doc = _makeDoc([_makeStep(id: 's1')]);
      final player = EduBoardPlayer(doc: doc, gateMs: 1500);

      player.start(nowMs: 100);
      expect(player.tick(1599), isEmpty);
      expect(player.phase, EduPlayerPhase.awaitingVoice);

      final effects = player.tick(1600);
      expect(effects, hasLength(1));
      final startWrite = effects.single as EduPlayerStartWritingEffect;
      expect(startWrite.stepId, 's1');
      expect(startWrite.durationMs, 1000);
      expect(startWrite.fromGateFallback, isTrue);
      expect(player.phase, EduPlayerPhase.writing);

      // Late onVoiceStarted after gate fallback must not emit a second start-writing.
      expect(player.onVoiceStarted('s1', nowMs: 1700), isEmpty);
    });

    test('late voice start completes cue-free fallback writing and waits for speech to end', () {
      final player = EduBoardPlayer(doc: _makeDoc([_makeStep(id: 's1')]))..start();
      expect((player.tick(1500).single as EduPlayerStartWritingEffect).fromGateFallback, isTrue);
      expect(player.onVoiceStarted('s1', nowMs: 2500), isEmpty);
      expect(player.currentProgress, 1.0);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.tick(3500), isEmpty);
      expect(player.onVoiceEnded('s1', nowMs: 3600), isEmpty);
      expect(player.tick(4050).single, isA<EduPlayerCompleteEffect>());
    });

    test('computes writing duration at 14 chars/sec and clamps to 700..2600ms', () {
      final shortStep = _makeStep(id: 's_short', body: '短句'); // 2 chars -> 143ms -> 700ms
      final exactStep = _makeStep(id: 's_mid', body: 'a' * 21); // 21 chars -> 1500ms
      final longStep = _makeStep(id: 's_long', body: '字' * 80); // 80 chars -> 5714ms -> 2600ms
      final doc = _makeDoc([shortStep, exactStep, longStep]);
      final player = EduBoardPlayer(doc: doc);

      expect(player.computeWriteDurationMs(shortStep), 700);
      expect(player.computeWriteDurationMs(exactStep), 1500);
      expect(player.computeWriteDurationMs(longStep), 2600);

      player.start(fromIndex: 0);
      expect((player.onVoiceStarted('s_short', nowMs: 0).single as EduPlayerStartWritingEffect).durationMs, 700);

      player.start(fromIndex: 1);
      expect((player.onVoiceStarted('s_mid', nowMs: 0).single as EduPlayerStartWritingEffect).durationMs, 1500);

      player.start(fromIndex: 2);
      expect((player.onVoiceStarted('s_long', nowMs: 0).single as EduPlayerStartWritingEffect).durationMs, 2600);
    });
  });

  group('WordBoundary cue alignment & fallback', () {
    test('aligns cue.word with leadMs(-120) and emits in ascending triggerMs without duplicates', () {
      const cueLate = EduBoardCue(id: 'c_late', kind: EduCueKind.underline, stepId: 's1', word: '展开');
      const cueEarly = EduBoardCue(id: 'c_early', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      final step = _makeStep(id: 's1', say: '注意负号，然后再展开计算。', cues: const [cueLate, cueEarly]);
      final player = EduBoardPlayer(doc: _makeDoc([step]));

      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 250, text: '注意'),
        EdgeWordBoundary(offsetMs: 600, durationMs: 250, text: '负号'),
        EdgeWordBoundary(offsetMs: 900, durationMs: 300, text: '然后'),
        EdgeWordBoundary(offsetMs: 1200, durationMs: 200, text: '再'),
        EdgeWordBoundary(offsetMs: 1400, durationMs: 300, text: '展开'),
        EdgeWordBoundary(offsetMs: 1700, durationMs: 300, text: '计算'),
      ];

      player.start(nowMs: 100);
      expect(player.onVoiceStarted('s1', nowMs: 200), hasLength(1));

      // Cue triggers: c_early -> 600 - 120 = 480ms; c_late -> 1400 - 120 = 1280ms.
      expect(player.onWordBoundaries('s1', boundaries, elapsedMs: 0, nowMs: 200), isEmpty);

      // 479ms elapsed (nowMs = 679): neither cue due yet.
      expect(player.tick(679), isEmpty);

      // 480ms elapsed (nowMs = 680): c_early fires first even though listed second.
      final earlyEffects = player.tick(680);
      expect(earlyEffects, hasLength(1));
      final firstCue = earlyEffects.single as EduPlayerCueEffect;
      expect(firstCue.cue.id, 'c_early');
      expect(firstCue.triggerMs, 480);
      expect(firstCue.matchedPhrase, isTrue);

      // Repeating or advancing slightly never re-emits c_early.
      expect(player.tick(680), isEmpty);
      expect(player.tick(1479), isEmpty);

      // 1280ms elapsed (nowMs = 1480): c_late fires.
      final lateEffects = player.tick(1480);
      expect(lateEffects, hasLength(1));
      final secondCue = lateEffects.single as EduPlayerCueEffect;
      expect(secondCue.cue.id, 'c_late');
      expect(secondCue.triggerMs, 1280);
      expect(secondCue.matchedPhrase, isTrue);
      expect(player.emittedCueIds, {'c_early', 'c_late'});

      // Subsequent ticks do not duplicate.
      expect(player.tick(1600), isEmpty);
    });

    test('aligns via step.cuePhrases and falls back gracefully when boundaries are empty', () {
      const clearCue = EduBoardCue(id: 'c_clear', kind: EduCueKind.clear, stepId: 's1');
      const focusCue = EduBoardCue(id: 'c_focus', kind: EduCueKind.focus, stepId: 's1');
      const circleCue = EduBoardCue(id: 'c_circle', kind: EduCueKind.circle, stepId: 's1');
      const arrowCue = EduBoardCue(id: 'c_arrow', kind: EduCueKind.arrow, stepId: 's1');
      final step = _makeStep(
        id: 's1',
        body: 'a' * 21, // 1500ms write duration -> 2 eligible cues -> slots at 500ms, 1000ms
        say: '第一步看分子，第二步看分母。',
        cues: const [clearCue, focusCue, circleCue, arrowCue],
        cuePhrases: const {'c_circle': '分子'},
      );
      final player = EduBoardPlayer(doc: _makeDoc([step]));

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0);
      expect(player.onWordBoundaries('s1', const [], elapsedMs: 0, nowMs: 0), isEmpty);

      // Before first fallback slot (500ms): no cue.
      expect(player.onCueProgress(499), isEmpty);

      // At 500ms (progress 1/3): circleCue fires; clear & focus skipped in fallback.
      final first = player.onCueProgress(500);
      expect(first.map((e) => (e as EduPlayerCueEffect).cue.id), ['c_circle']);
      expect((first.single as EduPlayerCueEffect).matchedPhrase, isFalse);

      // At 1000ms (progress 2/3): arrowCue fires.
      final second = player.tick(1000);
      expect(second.map((e) => (e as EduPlayerCueEffect).cue.id), ['c_arrow']);
      expect(player.emittedCueIds, {'c_circle', 'c_arrow'});
    });

    test('triggers due cues on elapsedMs without double-counting subsequent tick deltas', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.spotlight, stepId: 's1', word: '斜率');
      const c2 = EduBoardCue(id: 'c2', kind: EduCueKind.circle, stepId: 's1', word: '变化');
      final step = _makeStep(id: 's1', say: '观察斜率的变化', cues: const [c1, c2]);
      final player = EduBoardPlayer(doc: _makeDoc([step]));

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 100);

      // c1 triggerMs = 400 - 120 = 280; c2 triggerMs = 700 - 120 = 580.
      // Passing elapsedMs=300 without nowMs must emit c1 immediately, then tick(500)
      // (400ms after voice start) must NOT double-count and fire c2 early.
      final effects = player.onWordBoundaries('s1', const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '观察'),
        EdgeWordBoundary(offsetMs: 400, durationMs: 300, text: '斜率'),
        EdgeWordBoundary(offsetMs: 700, durationMs: 300, text: '变化'),
      ], elapsedMs: 300);
      expect(effects.map((e) => (e as EduPlayerCueEffect).cue.id), ['c1']);
      expect((effects.single as EduPlayerCueEffect).triggerMs, 280);

      expect(player.tick(500), isEmpty);
      expect(player.tick(679), isEmpty);
      final lateCue = player.tick(680);
      expect(lateCue.map((e) => (e as EduPlayerCueEffect).cue.id), ['c2']);
      expect((lateCue.single as EduPlayerCueEffect).triggerMs, 580);
    });

    test('anchors word-boundary cues to real voice start even after gate fallback', () {
      const cue = EduBoardCue(id: 'c_late_tts', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      final step = _makeStep(id: 's1', body: 'a' * 21, say: '这里注意负号变化', cues: const [cue]);
      final player = EduBoardPlayer(doc: _makeDoc([step]), gateMs: 1500);

      player.start(nowMs: 0);
      // Gate fallback fires at 1500ms; 600ms of silent writing pass before TTS connects at 2100ms.
      expect(player.tick(1500).single, isA<EduPlayerStartWritingEffect>());
      expect(player.tick(2100), isEmpty); // 600ms < first fallback slot (750ms)

      // Delayed TTS starts at t=2100 with word boundary at offsetMs=600 -> triggerMs=480 after voice start (t=2580).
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

      // Must NOT fire early using pre-voice silent elapsed (600ms); fires at 2100 + 480 = 2580ms.
      expect(player.tick(2579), isEmpty);
      final due = player.tick(2580);
      expect(due, hasLength(1));
      expect((due.single as EduPlayerCueEffect).cue.id, 'c_late_tts');
      expect((due.single as EduPlayerCueEffect).triggerMs, 480);
    });
  });

  group('Interrupt checkpoint stack (LIFO)', () {
    test('freezes progress while interrupted and resumes exact state without re-emitting cues', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1');
      const c2 = EduBoardCue(id: 'c2', kind: EduCueKind.arrow, stepId: 's1');
      final step = _makeStep(
        id: 's1',
        body: 'a' * 21, // 1500ms -> fallback cues at 500ms and 1000ms
        cues: const [c1, c2],
      );
      final player = EduBoardPlayer(doc: _makeDoc([step]));

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0);

      // Advance to 600ms: progress = 0.4, c1 emitted, c2 not yet emitted.
      final preEffects = player.tick(600);
      expect(preEffects.map((e) => (e as EduPlayerCueEffect).cue.id), ['c1']);
      expect(player.currentProgress, closeTo(0.4, 1e-6));

      // Student interrupts at t=600.
      expect(player.onInterrupt(nowMs: 600), isEmpty);
      expect(player.phase, EduPlayerPhase.interrupted);
      expect(player.hasCheckpoint, isTrue);
      expect(player.breakStack, hasLength(1));
      expect(player.breakStack.single.stepId, 's1');
      expect(player.breakStack.single.elapsedMs, 600);
      expect(player.breakStack.single.emittedCueIds, {'c1'});

      // Wall time advances 10 seconds while paused: timeline stays frozen.
      expect(player.tick(5000), isEmpty);
      expect(player.tick(10600), isEmpty);
      expect(player.currentProgress, closeTo(0.4, 1e-6));
      expect(player.currentElapsedMs, 600);
      expect(player.onVoiceEnded('s1', nowMs: 10600), isEmpty);

      // Resume at t=12000: restores exact breakpoint with remaining write duration (900ms).
      final resumeEffects = player.onInterruptAnswered(nowMs: 12000);
      expect(resumeEffects, hasLength(1));
      final resumed = resumeEffects.single as EduPlayerResumeEffect;
      expect(resumed.stepId, 's1');
      expect(resumed.stepOrder, 0);
      expect(resumed.elapsedMs, 600);
      expect(resumed.writeProgress, closeTo(0.4, 1e-6));
      expect(resumed.remainingWriteMs, 900);
      expect(resumed.emittedCueIds, {'c1'});
      expect(resumed.restoredPhase, EduPlayerPhase.writing);
      expect(resumed.pendingEffects, hasLength(1));
      expect((resumed.pendingEffects.single as EduPlayerStartWritingEffect).isResume, isTrue);
      expect((resumed.pendingEffects.single as EduPlayerStartWritingEffect).durationMs, 900);

      expect(player.phase, EduPlayerPhase.writing);
      expect(player.hasCheckpoint, isFalse);

      // Calling onInterruptAnswered again safely returns empty (no double restore).
      expect(player.onInterruptAnswered(nowMs: 12050), isEmpty);

      // Advance 400ms after resume (t=12400 -> step elapsed 1000ms): only c2 fires, c1 never repeats.
      final postEffects = player.tick(12400);
      expect(postEffects.map((e) => (e as EduPlayerCueEffect).cue.id), ['c2']);
      expect(player.emittedCueIds, {'c1', 'c2'});
      expect(player.currentProgress, closeTo(1000 / 1500, 1e-6));
    });

    test('a stopped voice resumes silently and fires only previously unseen cues', () {
      final step = _makeStep(
        id: 's1',
        cues: const [
          EduBoardCue(id: 'first', kind: EduCueKind.circle, stepId: 's1'),
          EduBoardCue(id: 'second', kind: EduCueKind.arrow, stepId: 's1'),
        ],
      );
      final player = EduBoardPlayer(doc: _makeDoc([step]));
      player.start();
      player.onVoiceStarted('s1', nowMs: 0);
      expect((player.tick(400).single as EduPlayerCueEffect).cue.id, 'first');
      player.onInterrupt(nowMs: 400);
      player.onInterruptAnswered(nowMs: 5000, voiceStopped: true);
      expect((player.tick(5300).single as EduPlayerCueEffect).cue.id, 'second');
      expect(player.tick(6049), isEmpty);
      expect(player.tick(6050).single, isA<EduPlayerCompleteEffect>());
    });

    test('an interrupted speaking phase cannot wait forever for the cancelled utterance', () {
      final player = EduBoardPlayer(doc: _makeDoc([_makeStep(id: 's1')]));
      player.start();
      player.onVoiceStarted('s1', nowMs: 0);
      player.tick(1200);
      expect(player.phase, EduPlayerPhase.speaking);
      player.onInterrupt(nowMs: 1300);
      player.onInterruptAnswered(nowMs: 6000, voiceStopped: true);
      expect(player.tick(6449), isEmpty);
      expect(player.tick(6450).single, isA<EduPlayerCompleteEffect>());
    });

    test('handles nested interrupts strictly in LIFO order', () {
      final doc = _makeDoc([_makeStep(id: 's1')]);
      final player = EduBoardPlayer(doc: doc);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 100);
      player.tick(400); // 300ms into writing

      // Outer interrupt #1 at t=400.
      player.onInterrupt(nowMs: 400);
      expect(player.breakStack, hasLength(1));
      expect(player.breakStack.last.interruptedAtMs, 400);
      expect(player.breakStack.last.previousPhase, EduPlayerPhase.writing);

      // Nested interrupt #2 while still interrupted at t=900.
      player.onInterrupt(nowMs: 900);
      expect(player.breakStack, hasLength(2));
      expect(player.breakStack.last.interruptedAtMs, 900);
      expect(player.breakStack.last.previousPhase, EduPlayerPhase.interrupted);

      // First pop restores inner frame (remains interrupted waiting for outer answer).
      final popInner = player.onInterruptAnswered(nowMs: 1500);
      expect(popInner, hasLength(1));
      expect((popInner.single as EduPlayerResumeEffect).restoredPhase, EduPlayerPhase.interrupted);
      expect(player.phase, EduPlayerPhase.interrupted);
      expect(player.breakStack, hasLength(1));
      expect(player.breakStack.single.interruptedAtMs, 400);

      // Second pop restores outer frame back to writing at exact 300ms elapsed.
      final popOuter = player.onInterruptAnswered(nowMs: 2200);
      expect(popOuter, hasLength(1));
      final outerResume = popOuter.single as EduPlayerResumeEffect;
      expect(outerResume.restoredPhase, EduPlayerPhase.writing);
      expect(outerResume.elapsedMs, 300);
      expect(outerResume.remainingWriteMs, 700);
      expect(player.phase, EduPlayerPhase.writing);
      expect(player.hasCheckpoint, isFalse);

      // Third pop with empty stack is a safe no-op.
      expect(player.onInterruptAnswered(nowMs: 2300), isEmpty);
    });

    test('preserves remaining gate timeout across interrupt during awaitingVoice', () {
      final player = EduBoardPlayer(doc: _makeDoc([_makeStep(id: 's1')]), gateMs: 1500);
      player.start(nowMs: 0);
      player.tick(600); // 900ms remaining on gate
      player.onInterrupt(nowMs: 600);

      player.onInterruptAnswered(nowMs: 5000);
      expect(player.phase, EduPlayerPhase.awaitingVoice);

      // Must wait the remaining 900ms (until 5900ms), not fire immediately at 5000ms.
      expect(player.tick(5899), isEmpty);
      final fired = player.tick(5900);
      expect(fired, hasLength(1));
      expect((fired.single as EduPlayerStartWritingEffect).fromGateFallback, isTrue);
    });
  });

  group('Step advancement & completion', () {
    test('waits for both voice and writing then advances after gapMs (same column) and breathMs (new column)', () {
      final s1 = _makeStep(id: 's1', columnIndex: 0, order: 0); // 1000ms write
      final s2 = _makeStep(id: 's2', columnIndex: 0, order: 1); // same column -> gapMs(450)
      final s3 = _makeStep(id: 's3', columnIndex: 1, order: 2); // new column -> breathMs(2500)
      final player = EduBoardPlayer(doc: _makeDoc([s1, s2, s3]), gapMs: 450, breathMs: 2500);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 100);

      // Case 1: voice ends early (t=500) before writing completes (t=1100).
      expect(player.onVoiceEnded('s1', nowMs: 500), isEmpty);
      expect(player.phase, EduPlayerPhase.writing);

      // Writing completes at t=1100 -> enters speaking, waits gapMs=450 until t=1550.
      expect(player.tick(1100), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.tick(1549), isEmpty);

      final adv1 = player.tick(1550);
      expect(adv1, hasLength(1));
      final eff1 = adv1.single as EduPlayerAdvanceEffect;
      expect(eff1.fromStepId, 's1');
      expect(eff1.toStepId, 's2');
      expect(eff1.toStepOrder, 1);
      expect(eff1.toIndex, 1);
      expect(eff1.pauseMs, 450);
      expect(player.currentStepId, 's2');
      expect(player.phase, EduPlayerPhase.awaitingVoice);

      // Case 2: writing completes (t=2600) before voice ends (t=3000), cross-column -> breathMs=2500.
      player.onVoiceStarted('s2', nowMs: 1600);
      expect(player.tick(2600), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.tick(2999), isEmpty); // still waiting for voice end

      expect(player.onVoiceEnded('s2', nowMs: 3000), isEmpty);
      expect(player.tick(5499), isEmpty);

      final adv2 = player.tick(5500);
      expect(adv2, hasLength(1));
      final eff2 = adv2.single as EduPlayerAdvanceEffect;
      expect(eff2.fromStepId, 's2');
      expect(eff2.toStepId, 's3');
      expect(eff2.pauseMs, 2500);
      expect(player.currentStepId, 's3');

      // Case 3: final step completes -> transitions to done after gapMs.
      player.onVoiceStarted('s3', nowMs: 5600);
      player.tick(6600);
      player.onVoiceEnded('s3', nowMs: 6700);
      expect(player.tick(7149), isEmpty);

      final done = player.tick(7150);
      expect(done, hasLength(1));
      expect((done.single as EduPlayerCompleteEffect).lastStepId, 's3');
      expect(player.phase, EduPlayerPhase.done);
      expect(player.currentStepId, isNull);
      expect(player.tick(9000), isEmpty);
    });

    test('does not auto-advance when onVoiceEnded has natural=false', () {
      final doc = _makeDoc([_makeStep(id: 's1', order: 0), _makeStep(id: 's2', order: 1)]);
      final player = EduBoardPlayer(doc: doc, gapMs: 450);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0);
      player.tick(1000); // writing done -> speaking
      expect(player.onVoiceEnded('s1', nowMs: 1100, natural: false), isEmpty);

      // Even long after gapMs, player stays on s1 without advancing.
      expect(player.tick(5000), isEmpty);
      expect(player.currentStepId, 's1');
      expect(player.phase, EduPlayerPhase.speaking);
    });

    test('does not auto-advance when natural=false arrives before gate fallback', () {
      final doc = _makeDoc([_makeStep(id: 's1', order: 0), _makeStep(id: 's2', order: 1)]);
      final player = EduBoardPlayer(doc: doc, gateMs: 1500, gapMs: 450);

      player.start(nowMs: 0);
      expect(player.onVoiceEnded('s1', nowMs: 200, natural: false), isEmpty);
      expect(player.tick(1500), hasLength(1)); // gate fallback starts writing
      expect(player.tick(2500), isEmpty); // writing completes
      expect(player.tick(4000), isEmpty); // stays on s1 because natural=false
      expect(player.currentStepId, 's1');
      expect(player.phase, EduPlayerPhase.speaking);
    });

    test('preserves remaining gap pause across interrupt and advances in silent mode', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1');
      final doc = _makeDoc([
        _makeStep(id: 's1', columnIndex: 0, order: 0, cues: const [c1]),
        _makeStep(id: 's2', columnIndex: 0, order: 1),
      ]);
      final player = EduBoardPlayer(doc: doc, gateMs: 1500, gapMs: 450);

      player.start(nowMs: 0);
      expect(player.tick(1500).single, isA<EduPlayerStartWritingEffect>());
      // Complete silent writing at t=2500: fallback cue flushes, 450ms gap armed.
      final writeDone = player.tick(2500);
      expect(writeDone.map((e) => (e as EduPlayerCueEffect).cue.id), ['c1']);
      expect(player.phase, EduPlayerPhase.speaking);

      // Advance 200ms into gap, then interrupt for 3000ms.
      expect(player.tick(2700), isEmpty);
      player.onInterrupt(nowMs: 2700);
      expect(player.tick(5700), isEmpty);

      // Resume at t=6000 -> 250ms of gap remaining (due at 6250).
      final resumed = player.onInterruptAnswered(nowMs: 6000);
      expect(resumed.single, isA<EduPlayerResumeEffect>());
      expect(player.tick(6249), isEmpty);
      final adv = player.tick(6250);
      expect(adv.single, isA<EduPlayerAdvanceEffect>());
      expect(player.currentStepId, 's2');
    });

    test('measures gapMs strictly from voice end even without intermediate ticks', () {
      final doc = _makeDoc([_makeStep(id: 's1', order: 0), _makeStep(id: 's2', order: 1)]);
      final player = EduBoardPlayer(doc: doc, gapMs: 450);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0); // writeDuration = 1000ms
      // No intermediate ticks; voice speaks for 1800ms and ends naturally at t=1800.
      expect(player.onVoiceEnded('s1', nowMs: 1800, natural: true), isEmpty);
      expect(player.phase, EduPlayerPhase.speaking);

      // Must wait full 450ms after voice end (until t=2250), not advance immediately.
      expect(player.tick(2249), isEmpty);
      expect(player.tick(2250).single, isA<EduPlayerAdvanceEffect>());
      expect(player.currentStepId, 's2');
    });

    test('flushes remaining word-timed cues after interrupt crossing write completion', () {
      const c1 = EduBoardCue(id: 'c_tail', kind: EduCueKind.circle, stepId: 's1', word: '结论');
      final doc = _makeDoc([
        _makeStep(id: 's1', order: 0, say: '前面推导最后结论', cues: const [c1]),
        _makeStep(id: 's2', order: 1),
      ]);
      final player = EduBoardPlayer(doc: doc, gapMs: 450);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0); // writeDuration = 1000ms
      player.onWordBoundaries(
        's1',
        const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '前面推导最后'),
          EdgeWordBoundary(offsetMs: 920, durationMs: 200, text: '结论'), // triggerMs = 800
        ],
        elapsedMs: 0,
        nowMs: 0,
      );
      // Voice ends naturally early at 600ms (before triggerMs=800 and before write ends at 1000ms).
      expect(player.onVoiceEnded('s1', nowMs: 600, natural: true), isEmpty);
      // Interrupt arrives at 1050ms without an intermediate tick.
      expect(player.onInterrupt(nowMs: 1050), isEmpty);

      // Resume at 5000ms; next tick must flush c_tail before advancing to s2.
      expect(player.onInterruptAnswered(nowMs: 5000).single, isA<EduPlayerResumeEffect>());
      final flushEffects = player.tick(5000);
      expect(flushEffects.map((e) => (e as EduPlayerCueEffect).cue.id), ['c_tail']);
      expect(player.tick(5450).single, isA<EduPlayerAdvanceEffect>());
      expect(player.currentStepId, 's2');
    });
  });

  group('Boundary & defensive guards', () {
    test('handles empty doc and out-of-range fromIndex cleanly', () {
      final emptyPlayer = EduBoardPlayer(doc: _makeDoc(const []));
      emptyPlayer.start();
      expect(emptyPlayer.phase, EduPlayerPhase.done);
      expect(emptyPlayer.currentStepId, isNull);
      expect(emptyPlayer.tick(2000), isEmpty);
      expect(emptyPlayer.onInterrupt(nowMs: 2000), isEmpty);

      final player = EduBoardPlayer(doc: _makeDoc([_makeStep(id: 's1')]));
      player.start(fromIndex: 5);
      expect(player.phase, EduPlayerPhase.done);
      expect(player.currentStepId, isNull);

      // Negative fromIndex clamps to 0.
      player.start(fromIndex: -3);
      expect(player.phase, EduPlayerPhase.awaitingVoice);
      expect(player.currentStepId, 's1');
      expect(player.currentIndex, 0);
    });

    test('ignores events belonging to non-current stepIds', () {
      final doc = _makeDoc([_makeStep(id: 's1', order: 0), _makeStep(id: 's2', order: 1)]);
      final player = EduBoardPlayer(doc: doc);

      player.start(nowMs: 0);
      expect(player.onVoiceStarted('s2', nowMs: 100), isEmpty);
      expect(player.onVoiceStarted('unknown', nowMs: 100), isEmpty);
      expect(player.phase, EduPlayerPhase.awaitingVoice);

      expect(player.onWordBoundaries('s2', const [EdgeWordBoundary(offsetMs: 0, durationMs: 100, text: 'x')]), isEmpty);
      expect(player.onVoiceEnded('s2', nowMs: 200), isEmpty);
    });

    test('tolerates backwards or repeated tick timestamps and dispose cleanly', () {
      final doc = _makeDoc([_makeStep(id: 's1')]);
      final player = EduBoardPlayer(doc: doc);

      player.start(nowMs: 1000);
      player.onVoiceStarted('s1', nowMs: 1000);
      player.tick(1500);
      final progressAt1500 = player.currentProgress;

      // Backwards & repeated timestamps never decrease progress or throw.
      expect(player.tick(1200), isEmpty);
      expect(player.tick(1500), isEmpty);
      expect(player.currentProgress, progressAt1500);

      player.onInterrupt(nowMs: 1500);
      expect(player.hasCheckpoint, isTrue);

      player.dispose();
      expect(player.isDisposed, isTrue);
      expect(player.phase, EduPlayerPhase.idle);
      expect(player.hasCheckpoint, isFalse);
      expect(player.breakStack, isEmpty);
      expect(player.emittedCueIds, isEmpty);
      expect(player.tick(5000), isEmpty);
      expect(player.onVoiceStarted('s1', nowMs: 5000), isEmpty);
      expect(player.onInterruptAnswered(nowMs: 5000), isEmpty);
    });
  });

  group('Audio-clock calibration & single-clock sync', () {
    test('calibrates write duration to ~88% of audioDurationMs with pace bounds and preserves upstream 0ms', () {
      final shortStep = _makeStep(id: 'short', body: 'x=2'); // 3 chars -> normal base = 1200ms
      final mediumStep = _makeStep(id: 'mid', body: '导' * 40); // 40 chars -> normal base = 5000ms
      final longStep = _makeStep(id: 'long', body: '字' * 100); // 100 chars -> normal base = 12500ms

      final normalPlayer = EduBoardPlayer(doc: _makeDoc([shortStep, mediumStep, longStep]), pace: EduBoardWritePace.normal);
      // Medium step with 7000ms voice -> exact 88% = 6160ms.
      expect(normalPlayer.computeWriteDurationMs(mediumStep, audioDurationMs: 7000), 6160);
      // Long step (base 12500ms) with shorter 6000ms voice -> tightens to 88% = 5280ms.
      expect(normalPlayer.computeWriteDurationMs(longStep, audioDurationMs: 6000), 5280);
      // Short step (base 1200ms) with 10s monologue -> capped at 2*base (2400ms) so it does not crawl.
      expect(normalPlayer.computeWriteDurationMs(shortStep, audioDurationMs: 10000), 2400);
      // Tiny utterance respects pace minMs floor.
      expect(normalPlayer.computeWriteDurationMs(mediumStep, audioDurationMs: 500), EduBoardWritePace.normal.minMs);
      // Null / non-positive audioDurationMs leaves pace-based duration untouched.
      expect(normalPlayer.computeWriteDurationMs(mediumStep, audioDurationMs: null), 5000);
      expect(normalPlayer.computeWriteDurationMs(mediumStep, audioDurationMs: 0), 5000);

      // Upstream fastest tier stays 0ms regardless of audioDurationMs.
      final upstreamPlayer = EduBoardPlayer(doc: _makeDoc([mediumStep]), pace: EduBoardWritePace.upstream);
      expect(upstreamPlayer.computeWriteDurationMs(mediumStep, audioDurationMs: 7000), 0);
      upstreamPlayer.start(nowMs: 0);
      final start = upstreamPlayer.onVoiceStarted('mid', nowMs: 50, audioDurationMs: 7000).single as EduPlayerStartWritingEffect;
      expect(start.durationMs, 0);
      expect(upstreamPlayer.currentProgress, 1.0);
    });

    test('tickAudioClock drives handwriting progress and cues from the same elapsedMs clock without wall drift', () {
      const c1 = EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1', word: '斜率');
      const c2 = EduBoardCue(id: 'c2', kind: EduCueKind.underline, stepId: 's1', word: '结论');
      final step = _makeStep(
        id: 's1',
        body: '求' * 32, // 32 chars -> normal base = 4000ms
        say: '先看斜率变化再写结论',
        cues: const [c1, c2],
      );
      final player = EduBoardPlayer(doc: _makeDoc([step]), pace: EduBoardWritePace.normal);

      player.start(nowMs: 0);
      // Voice starts with known 5000ms audio -> calibrated writeDuration = 4400ms (88%).
      final start = player.onVoiceStarted('s1', nowMs: 100, audioDurationMs: 5000).single as EduPlayerStartWritingEffect;
      expect(start.durationMs, 4400);
      expect(player.currentWriteDurationMs, 4400);
      expect(player.currentAudioDurationMs, 5000);

      // c1 triggerMs = 1200 - 120 = 1080ms; c2 triggerMs = 3000 - 120 = 2880ms.
      expect(
        player.onWordBoundaries(
          's1',
          const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 600, text: '先看'),
            EdgeWordBoundary(offsetMs: 1200, durationMs: 400, text: '斜率'),
            EdgeWordBoundary(offsetMs: 3000, durationMs: 500, text: '结论'),
            EdgeWordBoundary(offsetMs: 4500, durationMs: 500, text: '。'),
          ],
          elapsedMs: 0,
          nowMs: 100,
          boundariesComplete: true,
        ),
        isEmpty,
      );

      // Wall clock jumps +1500ms while audio only reaches 1000ms -> progress & cues follow audio (1000ms).
      expect(player.tickAudioClock('s1', elapsedMs: 1000, audioDurationMs: 5000, nowMs: 1600), isEmpty);
      expect(player.currentProgress, closeTo(1000 / 4400, 1e-6));

      // Audio stalls at 1000ms while wall clock advances: tick() must freeze progress and not fire c1 early.
      expect(player.tickAudioClock('s1', elapsedMs: 1000, audioDurationMs: 5000, nowMs: 1650), isEmpty);
      expect(player.tick(2500), isEmpty);
      expect(player.currentProgress, closeTo(1000 / 4400, 1e-6));

      // Non-monotonic backward audio sample never decreases progress.
      expect(player.tickAudioClock('s1', elapsedMs: 800, audioDurationMs: 5000, nowMs: 2550), isEmpty);
      expect(player.currentProgress, closeTo(1000 / 4400, 1e-6));

      // Audio advances to 1100ms -> c1 fires on audio clock and progress matches 1100 / 4400.
      final cue1 = player.tickAudioClock('s1', elapsedMs: 1100, audioDurationMs: 5000, nowMs: 2600);
      expect(cue1.map((e) => (e as EduPlayerCueEffect).cue.id), ['c1']);
      expect(player.currentProgress, closeTo(1100 / 4400, 1e-6));

      // Audio reaches 2900ms -> c2 fires; writing still in progress.
      final cue2 = player.tickAudioClock('s1', elapsedMs: 2900, audioDurationMs: 5000, nowMs: 4400);
      expect(cue2.map((e) => (e as EduPlayerCueEffect).cue.id), ['c2']);
      expect(player.phase, EduPlayerPhase.writing);

      // Audio reaches 4400ms (88% of 5000ms) -> writing completes right before speech concludes.
      expect(player.tickAudioClock('s1', elapsedMs: 4400, audioDurationMs: 5000, nowMs: 5900), isEmpty);
      expect(player.currentProgress, 1.0);
      expect(player.phase, EduPlayerPhase.speaking);
    });

    for (final instant in [false, true]) {
      test('generated cues keep media time after ${instant ? 'instant reveal' : 'tap to skip'}', () {
        const first = EduBoardCue(id: 'one', kind: EduCueKind.laser, stepId: 's1');
        const second = EduBoardCue(id: 'two', kind: EduCueKind.underline, stepId: 's1');
        final player = EduBoardPlayer(
          doc: _makeDoc([_makeStep(id: 's1', body: '字' * 32)]),
          pace: instant ? EduBoardWritePace.upstream : EduBoardWritePace.normal,
          fallbackCues: (_) => const [first, second],
        )..start();
        final opening = player.onVoiceStarted('s1', nowMs: 0, audioDurationMs: 5000);
        expect(opening.whereType<EduPlayerCueEffect>().map((e) => e.cue), instant ? [first] : isEmpty);
        expect(player.tickAudioClock('s1', elapsedMs: instant ? 0 : 1000), isEmpty);
        if (!instant) expect(player.finishWritingNow(nowMs: 1000), isEmpty);
        expect(player.currentProgress, 1.0);
        expect(player.tick(5000), isEmpty);
        if (!instant) {
          expect(player.tickAudioClock('s1', elapsedMs: 1979), isEmpty);
          expect((player.tickAudioClock('s1', elapsedMs: 1980).single as EduPlayerCueEffect).cue, first);
        }
        final due = instant ? 450 : 2430;
        expect(player.tickAudioClock('s1', elapsedMs: due - 1), isEmpty);
        expect((player.tickAudioClock('s1', elapsedMs: due).single as EduPlayerCueEffect).cue, second);
        expect(player.tickAudioClock('s1', elapsedMs: due + 1), isEmpty);
      });
    }

    test('a silent position stream cannot spend the remaining cue delay while buffering or paused', () {
      const cue = EduBoardCue(id: 'mark', kind: EduCueKind.underline, stepId: 's1');
      final player = EduBoardPlayer(
        doc: _makeDoc([_makeStep(id: 's1')]),
        fallbackCues: (_) => const [cue],
      )..start();
      player.onVoiceStarted('s1', nowMs: 0);
      expect(player.tickAudioClock('s1', elapsedMs: 449, nowMs: 449), isEmpty);
      expect(player.tick(2000), isEmpty);
      expect(player.currentElapsedMs, 449);
      player.onInterrupt(nowMs: 3000);
      expect(player.breakStack.single.elapsedMs, 449);
      expect(player.tickAudioClock('s1', elapsedMs: 900, nowMs: 4000), isEmpty);
      player.onInterruptAnswered(nowMs: 5000, voiceStopped: true);
      expect(player.tick(5000), isEmpty);
      expect((player.tick(5001).single as EduPlayerCueEffect).cue, cue);
      expect(player.tick(5100), isEmpty);
    });

    test('manual replay resumes writing on fresh media ticks and stops at the next step gate', () {
      const first = EduBoardCue(id: 'first', kind: EduCueKind.circle, stepId: 's1');
      const second = EduBoardCue(id: 'second', kind: EduCueKind.underline, stepId: 's1');
      final player = EduBoardPlayer(
        doc: _makeDoc([
          _makeStep(id: 's1', body: '字' * 21, cues: const [first, second]),
          _makeStep(id: 's2', order: 1),
        ]),
        advanceMode: EduLectureAdvanceMode.stepByStep,
      )..start();
      player.onVoiceStarted('s1', nowMs: 0);
      expect((player.tickAudioClock('s1', elapsedMs: 600, nowMs: 700).single as EduPlayerCueEffect).cue, first);
      player.pause(nowMs: 1000);
      expect(player.tickAudioClock('s1', elapsedMs: 1500, nowMs: 2000), isEmpty);
      expect(player.currentProgress, closeTo(0.4, 1e-6));
      expect(player.resumeFromPause(nowMs: 3000), isTrue);
      expect(player.tickAudioClock('s1', elapsedMs: 1400, nowMs: 3100), isEmpty);
      player.onVoiceStarted('s1', nowMs: 3300);
      expect(player.tickAudioClock('s1', elapsedMs: 0, nowMs: 3300), isEmpty);
      expect(player.tick(5000), isEmpty);
      expect(player.currentProgress, closeTo(0.4, 1e-6));
      expect(player.tickAudioClock('s1', elapsedMs: 399, nowMs: 5500), isEmpty);
      expect((player.tickAudioClock('s1', elapsedMs: 400, nowMs: 5600).single as EduPlayerCueEffect).cue, second);
      expect(player.tickAudioClock('s1', elapsedMs: 900, nowMs: 6100), isEmpty);
      expect(player.currentProgress, 1.0);
      expect(player.onVoiceEnded('s1', nowMs: 6300), isEmpty);
      expect(player.tick(6750).single, isA<EduPlayerStepPausedEffect>());
      expect(player.tickAudioClock('s1', elapsedMs: 9000, nowMs: 10000), isEmpty);
      expect(player.tick(11000), isEmpty);
      expect(player.phase, EduPlayerPhase.stepPaused);
      expect(player.currentStepId, 's1');
      expect(player.continueFromStepPause(nowMs: 11000), isA<EduPlayerAdvanceEffect>());
      expect(player.currentStepId, 's2');
      expect(player.currentProgress, 0.0);
    });

    test('silent resume does not charge pre-voice fallback time against a word cue', () {
      const cue = EduBoardCue(id: 'word', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      final player = EduBoardPlayer(
        doc: _makeDoc([_makeStep(id: 's1', body: '字' * 21, say: '注意负号', cues: const [cue])]),
      )..start();
      player.onVoiceLoadingChanged('s1', loading: true, nowMs: 0);
      player.tick(1500);
      player.onVoiceStarted('s1', nowMs: 2100); // 600 ms of silent writing.
      player.onWordBoundaries('s1', const [
        EdgeWordBoundary(offsetMs: 800, durationMs: 200, text: '负号'),
      ], nowMs: 2100);
      expect(player.tickAudioClock('s1', elapsedMs: 100, nowMs: 2200), isEmpty);
      player.onInterrupt(nowMs: 2300);
      player.onInterruptAnswered(nowMs: 7000, voiceStopped: true);
      // Trigger = 800 - 120. Only 100 ms of the 680 ms have been heard.
      expect(player.tick(7579), isEmpty);
      expect((player.tick(7580).single as EduPlayerCueEffect).cue, cue);
    });

    test('mid-write audioDurationMs recalibration stays strictly monotonic and preserves checkpoint resume', () {
      final step = _makeStep(id: 's1', body: '导' * 20); // 20 chars -> normal base = 2500ms
      final player = EduBoardPlayer(doc: _makeDoc([step]), pace: EduBoardWritePace.normal);

      player.start(nowMs: 0);
      expect((player.onVoiceStarted('s1', nowMs: 0).single as EduPlayerStartWritingEffect).durationMs, 2500);

      // Advance halfway on base pace (1250 / 2500 = 0.50).
      player.tickAudioClock('s1', elapsedMs: 1250, nowMs: 1250);
      expect(player.currentProgress, closeTo(0.50, 1e-6));

      // Late audioDurationMs = 5000ms resolves mid-write -> calibrated = 4400ms (> 2500ms).
      // Progress must NOT jump backwards from 0.50 to 1250/4400.
      player.tickAudioClock('s1', elapsedMs: 1250, audioDurationMs: 5000, nowMs: 1250);
      expect(player.currentWriteDurationMs, 4400);
      expect(player.currentProgress, closeTo(0.50, 1e-6));

      // Halfway through the remaining 3150ms span (at 2825ms) -> progress = 0.75.
      player.tickAudioClock('s1', elapsedMs: 2825, audioDurationMs: 5000, nowMs: 2825);
      expect(player.currentProgress, closeTo(0.75, 1e-6));

      // Interrupt at 0.75 and resume silently after a 5s pause -> finishes smoothly over remaining 1575ms.
      player.onInterrupt(nowMs: 2825);
      final resumed = player.onInterruptAnswered(nowMs: 7825, voiceStopped: true).single as EduPlayerResumeEffect;
      expect(resumed.writeProgress, closeTo(0.75, 1e-6));
      expect(resumed.remainingWriteMs, 1575);
      expect(player.currentProgress, closeTo(0.75, 1e-6));

      player.tick(7825 + 1575);
      expect(player.currentProgress, 1.0);
      expect(player.phase, EduPlayerPhase.speaking);
    });

    test('interleaved slower-than-realtime audio ticks never accumulate cumulative drift', () {
      final step = _makeStep(id: 's1', body: '导' * 40); // normal base = 5000ms
      final player = EduBoardPlayer(doc: _makeDoc([step]), pace: EduBoardWritePace.normal);
      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0, audioDurationMs: 6000); // calibrated = 5280ms
      player.tickAudioClock('s1', elapsedMs: 0, audioDurationMs: 6000, nowMs: 0);

      // Simulate 2 seconds of wall time while audio advances at 0.6x (1200ms total),
      // with 16ms vsync frames interleaved between 50ms audio clock ticks.
      var wallMs = 0;
      for (var sample = 1; sample <= 40; sample++) {
        player.tick(wallMs + 16);
        player.tick(wallMs + 32);
        wallMs = sample * 50;
        final audioMs = sample * 30;
        player.tickAudioClock('s1', elapsedMs: audioMs, audioDurationMs: 6000, nowMs: wallMs);
      }

      // After 2000ms wall time vs 1200ms audio time, progress tracks ~1200ms (not 2000ms).
      expect(player.currentProgress, closeTo(1200 / 5280, 0.02));
      expect(player.currentElapsedMs, inInclusiveRange(1200, 1235));
    });

    test('finishWritingNow completes writing cleanly without cancelling active voice or cues', () {
      const cue = EduBoardCue(id: 'c_after', kind: EduCueKind.circle, stepId: 's1', word: '重点');
      final step = _makeStep(id: 's1', body: '导' * 30, say: '后面强调重点', cues: const [cue]);
      final player = EduBoardPlayer(doc: _makeDoc([step]), pace: EduBoardWritePace.normal);

      player.start(nowMs: 0);
      player.onVoiceStarted('s1', nowMs: 0, audioDurationMs: 4000);
      player.onWordBoundaries(
        's1',
        const [
          EdgeWordBoundary(offsetMs: 0, durationMs: 1000, text: '后面强调'),
          EdgeWordBoundary(offsetMs: 2500, durationMs: 400, text: '重点'),
          EdgeWordBoundary(offsetMs: 2900, durationMs: 1100, text: '内容'),
        ],
        elapsedMs: 0,
        nowMs: 0,
        boundariesComplete: true,
      );

      expect(player.finishWritingNow(nowMs: 300), isEmpty);
      expect(player.currentProgress, 1.0);
      expect(player.phase, EduPlayerPhase.speaking);

      // Word-aligned cue still fires at 2380ms on the active audio clock.
      final due = player.tickAudioClock('s1', elapsedMs: 2400, audioDurationMs: 4000, nowMs: 2400);
      expect(due.map((e) => (e as EduPlayerCueEffect).cue.id), ['c_after']);
    });
  });
}
