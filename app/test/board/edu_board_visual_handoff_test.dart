import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_beats.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_visual_frame.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lab = {'type': 'tangent', 'at': 1, 'label': '切线实验'};
const _static = {'type': 'metric', 'label': '静态图', 'value': '12'};
const _live = {
  'v': 2,
  'type': 'stack',
  'data': {'k': 2},
  'children': [
    {'type': 'stepper', 'label': '系数', 'bind': 'k', 'min': 0, 'max': 10, 'step': 1},
  ],
};

EduBoardDoc _doc(Map<String, Object?> fields) => parseEduBoardMap({
  'id': 'visual',
  'title': '切线与斜率',
  'steps': [
    {
      'id': 's',
      'title': '观察切线',
      'body': '拖动切点，比较不同位置的斜率。',
      'say': '先看曲线，最后观察切点。',
      'blockPhrases': {'lab': '观察切点'},
      ...fields,
    },
    {'id': 'next', 'body': '下一步'},
  ],
})!;

class _Pace extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;
  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;
}

class _Speech extends ReadAloudController {
  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {}

  void play(int ms) {
    state = ReadAloudState(
      id: state.id!,
      phase: ReadAloudPhase.playing,
      elapsedMs: ms,
      playbackBoundaries: const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '先看曲线'),
        EdgeWordBoundary(offsetMs: 9000, durationMs: 1000, text: '观察切点'),
      ],
      audioDurationMs: 10000,
      boundariesComplete: true,
    );
  }

  void finish() => state = ReadAloudState(completedId: state.id!);
}

Future<_Speech> _open(WidgetTester tester, Map<String, Object?> fields, {bool stepByStep = false}) async {
  SharedPreferences.setMockInitialValues({if (stepByStep) 'edu_board.advance_mode.v1': 'stepByStep'});
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final speech = _Speech();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [readAloudProvider.overrideWith(() => speech), eduBoardWritePaceProvider.overrideWith(_Pace.new)],
      child: MaterialApp(
        theme: buildLightTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: EduBoardPage(
          doc: _doc(fields),
          archive: EduBoardArchive(rootDir: () async => throw StateError('memory')),
          embedded: true,
          autoStartLecture: true,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return speech;
}

void main() {
  test('visual handoff keeps the base gap, minimum exposure and post-narration floor', () {
    int delay(int base, int credit, {bool live = false, bool visual = true}) => computeVisualHandoffDelayMs(
      baseGapOrBreathMs: base,
      creditedExposureMs: credit,
      manipulable: live,
      hasVisual: visual,
    );
    expect(delay(450, 0, visual: false), 450);
    expect(delay(2500, 0, visual: false), 2500);
    expect(delay(450, 0), 1200);
    expect(delay(450, 200), 1000);
    expect(delay(450, 3000), 700);
    expect(delay(450, 0, live: true), 2500);
    expect(delay(450, 800, live: true), 1700);
    expect(delay(450, 3000, live: true), 1200);
    expect(delay(3000, 800, live: true), 3000);
  });

  for (final (fields, target, delay) in <(Map<String, Object?>, EduBoardVisualTarget?, int)>[
    ({'formula': 'x=1'}, null, 450),
    ({'ui': _static}, EduBoardVisualTarget.embeddedUi, 700),
    ({'ui': _live}, EduBoardVisualTarget.embeddedUi, 1200),
    ({'lab': _lab}, EduBoardVisualTarget.lab, 1200),
  ]) {
    test('credited exposure and floor for $fields', () {
      final player = EduBoardPlayer(doc: _doc(fields), maxWriteMs: 1, minWriteMs: 1)
        ..start()
        ..onVoiceStarted('s', nowMs: 0)
        ..tickAudioClock('s', elapsedMs: 400, nowMs: 400);
      if (target != null) player.setVisualUsable('s', target, true);
      player
        ..tickAudioClock('s', elapsedMs: 5000, nowMs: 5000)
        ..onVoiceEnded('s', nowMs: 5000);
      expect(player.tick(5000 + delay - 1), isEmpty);
      expect(player.tick(5000 + delay).whereType<EduPlayerAdvanceEffect>().single.pauseMs, delay);
    });
  }

  for (final mode in EduLectureAdvanceMode.values) {
    test('a coarse tick across loading timeout cannot skip an unseen lab in $mode', () {
      final player = EduBoardPlayer(doc: _doc({'lab': _lab}), pace: EduBoardWritePace.upstream, advanceMode: mode)
        ..start()
        ..onVoiceLoadingChanged('s', loading: true, nowMs: 0)
        ..tick(1500);
      expect(player.visualElapsedMs, 0);
      player.tick(7000);
      expect(player.currentStepId, 's');
      expect(player.phase, EduPlayerPhase.speaking);
      expect(player.visualElapsedMs, 2500);
      player.setVisualUsable('s', EduBoardVisualTarget.lab, true);
      expect(player.tick(9499), isEmpty);
      expect(
        player.tick(9500).single,
        mode.pausesAfterStep ? isA<EduPlayerStepPausedEffect>() : isA<EduPlayerAdvanceEffect>(),
      );
    });
  }

  test('a tick ending exactly at timeout cannot spend the next frame before the lab is visible', () {
    final player = EduBoardPlayer(doc: _doc({'lab': _lab}), pace: EduBoardWritePace.upstream)
      ..start()
      ..onVoiceLoadingChanged('s', loading: true, nowMs: 0)
      ..tick(1500)
      ..tick(4500);
    expect(player.visualElapsedMs, 0);
    expect(player.tick(7000), isEmpty);
    expect(player.visualProgress, 1);
    player.setVisualUsable('s', EduBoardVisualTarget.lab, true);
    expect(player.tick(9499), isEmpty);
    expect(player.tick(9500).single, isA<EduPlayerAdvanceEffect>());
  });

  test('a delayed live edit must belong to the current, disclosed and usable form', () {
    const target = EduBoardVisualTarget.embeddedUi;
    final player = EduBoardPlayer(doc: _doc({'ui': _live}))
      ..start()
      ..onVoiceStarted('s', nowMs: 0)
      ..tick(400);
    expect(player.onLiveEdit('s'), isFalse);
    player.setVisualUsable('s', target, true);
    expect(player.onLiveEdit('other'), isFalse);
    expect(player.interactionHeld, isFalse);
    expect(player.onLiveEdit('s'), isTrue);
    expect(player.onLiveEdit('s'), isFalse);
    player.continueFromInteractionHold(nowMs: 500);
    player.setVisualUsable('s', target, false);
    expect(player.onLiveEdit('s'), isFalse);
    expect(player.interactionHeld, isFalse);
  });

  testWidgets('tapping a staged lab does not skip ink on the surrounding card', (tester) async {
    final speech = await _open(tester, {'lab': _lab});
    speech.play(100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final stage = find.byType(EduBoardVisualStage);
    expect(tester.widget<EduBoardVisualStage>(stage).progress, inExclusiveRange(0, 1));
    final slider = find.descendant(of: stage, matching: find.byType(Slider));
    final card = find.byType(EduBoardCard);
    final before = tester.widget<EduBoardCard>(card).writeProgress;
    expect(before, lessThan(1));
    await tester.tapAt(tester.getCenter(slider));
    await tester.pump();
    expect(tester.widget<EduBoardCard>(card).writeProgress, before);
    expect(tester.widget<EduBoardCard>(card).readingPhase, ReadAloudPhase.playing);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    speech.play(400);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(tester.widget<EduBoardCard>(card).writeProgress, lessThan(1));
    expect(find.text('试完继续'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a step pause survives trying to continue while an experiment is held', (tester) async {
    final speech = await _open(tester, {'lab': _lab}, stepByStep: true);
    speech.play(500);
    await tester.pump();
    speech.play(10000);
    await tester.pump();
    speech.finish();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('继续下一段'), findsOneWidget);
    final slider = find.descendant(of: find.byType(EduBoardVisualStage), matching: find.byType(Slider));
    await tester.drag(slider, const Offset(75, 0));
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    final advance = find.byKey(const ValueKey('edu-board-autoplay'));
    await tester.tap(advance);
    await tester.pump();
    expect(find.text('继续下一段'), findsOneWidget);
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    await tester.tap(advance);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 'next');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live text edits after pointer up hold the lecture, focus alone does not', (tester) async {
    final speech = await _open(tester, {
      'ui': {
        'v': 2,
        'type': 'stack',
        'data': {'note': ''},
        'children': [
          {'type': 'textField', 'label': '观察结果', 'bind': 'note'},
        ],
      },
    });
    speech.play(500);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final field = find.byKey(const ValueKey('input:view.children[0]'));
    await tester.tap(field);
    await tester.pump();
    expect(find.text('试完继续'), findsNothing);
    await tester.enterText(field, '切点右移');
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    expect(find.text('试完继续'), findsNothing);

    // A finger resting elsewhere on the canvas cannot own the next keystroke.
    final finger = await tester.startGesture(tester.getTopLeft(find.byType(EduBoardCard)) + const Offset(24, 24));
    await tester.pump();
    await finger.moveBy(const Offset(2, 1));
    await tester.pump();
    await tester.enterText(field, '切点左移');
    await tester.pump();
    await finger.cancel();
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('late voice after a silent writing fallback starts the visual clock at zero', () {
    final player = EduBoardPlayer(doc: _doc({'lab': _lab}), gateMs: 100)
      ..start()
      ..onVoiceLoadingChanged('s', loading: true, nowMs: 0)
      ..tick(100)
      ..tick(1000)
      ..onVoiceStarted('s', nowMs: 1500)
      ..tickAudioClock('s', elapsedMs: 0, nowMs: 1500);
    expect(player.visualElapsedMs, 0);
    player.tickAudioClock('s', elapsedMs: 160, nowMs: 1660);
    expect(player.visualProgress, 0.5);
  });

  test('mount, unmount, buffering and nested interrupts count only usable media time', () {
    const target = EduBoardVisualTarget.lab;
    final player = EduBoardPlayer(doc: _doc({'lab': _lab}), maxWriteMs: 1, minWriteMs: 1)
      ..start()
      ..onVoiceStarted('s', nowMs: 0)
      ..tickAudioClock('s', elapsedMs: 120, nowMs: 120);
    final staged = player.visualProgress;
    expect(staged, inExclusiveRange(0, 1));
    player
      ..tick(20120)
      ..tickAudioClock('s', elapsedMs: 120, nowMs: 20120);
    expect(player.visualElapsedMs, 120);
    expect(player.visualProgress, staged);
    player
      ..setVisualUsable('old', target, true)
      ..tickAudioClock('s', elapsedMs: 2000, nowMs: 22000)
      ..setVisualUsable('s', target, true)
      ..tickAudioClock('s', elapsedMs: 2400, nowMs: 22400)
      ..onInterrupt(nowMs: 22400)
      ..onInterrupt(nowMs: 32400)
      ..onInterruptAnswered(nowMs: 42400)
      ..onInterruptAnswered(nowMs: 52400);
    expect(player.visualElapsedMs, 2400);
    player
      ..tick(62400)
      ..tickAudioClock('s', elapsedMs: 2600, nowMs: 62600)
      ..setVisualUsable('s', target, false)
      ..tickAudioClock('s', elapsedMs: 5000, nowMs: 65000)
      ..onVoiceEnded('s', nowMs: 65000);
    expect(player.tick(66899), isEmpty);
    expect(player.tick(66900).whereType<EduPlayerAdvanceEffect>().single.pauseMs, 1900);
  });

  test('a lab beat emphasizes the staged component without supplying parameter edits', () {
    final doc = _doc({'lab': _lab});
    final beat = resolveStepBeatTimeline(
      doc.steps.first,
      boundaries: const [EdgeWordBoundary(offsetMs: 9000, durationMs: 1000, text: '观察切点')],
    );
    expect(beat.labEmphasis(0.1), 0);
    expect(beat.labEmphasis(0.95), greaterThan(0));
    final player = EduBoardPlayer(doc: doc)
      ..start()
      ..onVoiceStarted('s', nowMs: 0)
      ..tick(400);
    expect(player.visualFrames.single.parameters, isNull);
    expect(player.visualProgress, 1);
    expect(player.currentProgress, lessThan(1));
  });

  testWidgets('early lab is usable over unfinished ink and survives the end, interrupt and continue', (tester) async {
    final speech = await _open(tester, {'lab': _lab});
    final stage = find.byType(EduBoardVisualStage);
    Finder within(Type type) => find.descendant(of: stage, matching: find.byType(type));
    expect(tester.widget<IgnorePointer>(within(IgnorePointer).first).ignoring, isTrue);
    expect(tester.widget<ExcludeSemantics>(within(ExcludeSemantics).first).excluding, isTrue);
    expect(tester.widget<Opacity>(within(Opacity).first).opacity, 0);
    final tangent = find.byType(TangentLabWidget, skipOffstage: false);
    final original = tester.state(tangent);
    speech.play(500);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).writeProgress, lessThan(1));
    expect(tester.widget<IgnorePointer>(within(IgnorePointer).first).ignoring, isFalse);
    expect(tester.widget<ExcludeSemantics>(within(ExcludeSemantics).first).excluding, isFalse);
    final slider = within(Slider);
    await tester.drag(slider, const Offset(75, 0));
    await tester.pump();
    final value = tester.widget<Slider>(slider).value;
    expect(value, isNot(1));
    expect(find.text('试完继续'), findsOneWidget);
    expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).readingPhase, ReadAloudPhase.playing);
    speech.play(10000);
    await tester.pump();
    speech.finish();
    await tester.pump(const Duration(seconds: 5));
    expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's');
    debugPushNestedLectureInterrupt(tester.state(find.byType(EduBoardPage)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
    await tester.pump();
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    expect(find.text('试完继续'), findsNothing);
    expect(tester.state(tangent), same(original));
    expect(tester.widget<Slider>(slider).value, value);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 'next');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('locked media never mounts or exposes semantics, and picking needs no continue chip', (tester) async {
    final speech = await _open(tester, {
      'lab': _lab,
      'ui': _static,
      'predict': {
        'question': '斜率如何变化？',
        'options': ['变大', '变小'],
      },
    });
    speech.play(10000);
    await tester.pump();
    expect(find.byType(TangentLabWidget, skipOffstage: false), findsNothing);
    expect(find.byType(EduBoardVisualStage, skipOffstage: false), findsNothing);
    expect(find.bySemanticsLabel(RegExp('切线实验|静态图')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('predict-option-0')));
    await tester.pump();
    speech.play(500);
    await tester.pump();
    expect(find.byType(EduBoardVisualStage), findsNWidgets(2));
    expect(find.text('试完继续'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mounted lab earns exposure during narration and respects the remaining floor', (tester) async {
    final speech = await _open(tester, {'lab': _lab});
    speech.play(500);
    await tester.pump();
    speech.play(10000);
    await tester.pump();
    speech.finish();
    await tester.pump(const Duration(milliseconds: 1199));
    expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 'next');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('live embedded stepper reports a committed edit', (tester) async {
    final speech = await _open(tester, {'ui': _live});
    speech.play(500);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[0]')));
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
