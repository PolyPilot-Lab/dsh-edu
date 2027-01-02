import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_visual_frame.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _tangent = {'type': 'tangent', 'at': 1};
const _first = EduBoardInteractionContact(stepId: 's', componentId: 'lab', pointerId: 1);
const _second = EduBoardInteractionContact(stepId: 's', componentId: 'lab', pointerId: 2);
const _predict = {
  'question': '先猜',
  'options': ['左', '右'],
};

EduBoardPlayer _player([Map<String, Object?> fields = const {'lab': _tangent}]) =>
    EduBoardPlayer(
        doc: parseEduBoardMap({
          'steps': [
            {'id': 's', 'body': '尝试一下', ...fields},
            {'id': 'next', 'body': '再想想'},
          ],
        })!,
        minWriteMs: 1,
        maxWriteMs: 1,
      )
      ..start()
      ..onVoiceStarted('s', nowMs: 0);

Future<void> _canvas(
  WidgetTester tester,
  EduBoardPlayer player, {
  Widget? child,
  VoidCallback? onGlideStop,
  VoidCallback? onMove,
  EduBoardContactCallback? onContact,
}) async {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: EduBoardCanvas(
          doc: player.doc,
          layout: EduBoardLayout.compute(player.doc, visibleStepCount: 1),
          camera: const EduBoardCamera(),
          tool: EduBoardTool.pan,
          ink: EduInkController(),
          inkVersion: 0,
          activeStepId: 's',
          circledStepIds: const {},
          onCameraChanged: (_) => onMove?.call(),
          onPointerInteractionStart: onGlideStop,
          onInteractionContact: (contact, phase) {
            onContact?.call(contact, phase);
            player.onInteractionContact(contact, phase);
          },
          onUserMoved: () {},
          onInkChanged: () {},
          onInkCommitted: () {},
          onCardMeasured: (_, _) {},
          onLassoHits: (_) {},
          onViewportChanged: (_) {},
          cardBuilder: (_, step, active) =>
              child ??
              EduBoardCard(
                step: step,
                active: active,
                readingPhase: ReadAloudPhase.playing,
                onSelect: () => fail('interactive contact selected the outer card'),
                onReadStep: () {},
                onScratchpadSubmit: (_, _) {},
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('last millisecond, nested zones and two pointers cannot release one another', () {
    final player = _player()
      ..tick(320)
      ..setVisualUsable('s', EduBoardVisualTarget.lab, true)
      ..onVoiceEnded('s', nowMs: 320);
    expect(player.tick(2819), isEmpty);
    player
      ..onInteractionContact(_first, EduBoardContactPhase.down)
      ..onInteractionContact(_first, EduBoardContactPhase.down)
      ..onInteractionContact(_second, EduBoardContactPhase.down)
      ..onInteractionContact(_first, EduBoardContactPhase.up)
      ..onInteractionContact(_second, EduBoardContactPhase.cancel);
    expect(player.tick(2820), isEmpty);
    expect(player.visualFrames.single.frozenByLearner, isTrue);
    expect(player.interactionHeld, isFalse);
    player.onInteractionContact(_first, EduBoardContactPhase.up);
    expect(player.tick(2821).single, isA<EduPlayerAdvanceEffect>());
    player.onInteractionContact(_first, EduBoardContactPhase.down);
    expect(player.advancementInhibited, isFalse);
  });

  test('ownership is component scoped, orthogonal to voice and LIFO checkpoints', () {
    final player = _player({
      'lab': _tangent,
      'ui': {'type': 'metric', 'label': '静态', 'value': '1'},
    })..tickAudioClock('s', elapsedMs: 100, nowMs: 100);
    player
      ..onInteractionContact(_first, EduBoardContactPhase.down)
      ..tickAudioClock('s', elapsedMs: 200, nowMs: 200);
    expect(player.visualElapsedMs, 100);
    expect(player.visualFrames.last.revealProgress, greaterThan(player.visualFrames.first.revealProgress));
    expect(player.currentElapsedMs, 200);
    player
      ..onInteractionContact(_first, EduBoardContactPhase.edited)
      ..onInterrupt(nowMs: 200)
      ..onInterrupt(nowMs: 300)
      ..onInterruptAnswered(nowMs: 500)
      ..onInterruptAnswered(nowMs: 700)
      ..tickAudioClock('s', elapsedMs: 800, nowMs: 1300)
      ..onVoiceEnded('s', nowMs: 1300);
    expect(player.currentElapsedMs, 800);
    expect(player.visualElapsedMs, 100);
    expect(player.phase, EduPlayerPhase.speaking);
    expect(player.learnerInteractionHeld, isTrue);
    expect(player.tick(10000), isEmpty);
    player.continueFromInteractionHold(nowMs: 10000);
    expect(player.tick(10001).single, isA<EduPlayerAdvanceEffect>());
  });

  test('manual pause and cancellation preserve the clock without manufacturing a sticky hold', () {
    final player = _player()
      ..tick(100)
      ..pause(nowMs: 100)
      ..tick(20000);
    expect(player.visualElapsedMs, 100);
    player
      ..resumeFromPause(nowMs: 20000)
      ..onVoiceStarted('s', nowMs: 20000)
      ..onInteractionContact(_first, EduBoardContactPhase.down)
      ..tick(20200)
      ..onInteractionContact(_first, EduBoardContactPhase.cancel)
      ..tick(20210);
    expect(player.visualElapsedMs, 110);
    expect(player.advancementInhibited, isFalse);
  });

  test('a prediction consumes its own interaction even if a release follows the answer', () {
    final player = _player({'lab': _tangent, 'predict': _predict});
    const pick = EduBoardInteractionContact(stepId: 's', componentId: 'prediction', pointerId: 1);
    player
      ..tick(9000)
      ..onInteractionContact(pick, EduBoardContactPhase.down);
    expect(player.visualProgress, 0);
    expect(player.advancementInhibited, isTrue);
    expect(player.onPredictionCommitted('s', nowMs: 9000).single, isA<EduPlayerStartExplanationEffect>());
    player.onInteractionContact(pick, EduBoardContactPhase.edited);
    expect(player.advancementInhibited, isFalse);
  });

  for (final fields in <Map<String, Object?>>[
    for (final lab in [
      _tangent,
      {'type': 'integral'},
      {
        'type': 'vector_plane',
        'matrix': [1, 2, 3, 4],
      },
      {'type': 'expr_calculus', 'expr': 'sin(x)'},
      {'type': 'signal_wave'},
      {'type': 'bayes'},
      {
        'type': 'matrix',
        'matrix': [
          [1, 2],
          [0, 3],
        ],
      },
      {
        'type': 'concept_map',
        'nodes': [
          {'label': 'A'},
          {'label': 'B'},
        ],
      },
      {'type': 'cloze', 'text': 'fill {{item|hint}} here'},
      {'type': 'geometry'},
      {'type': 'algorithm'},
      {'type': 'physics_circuit'},
      {'type': 'chemistry'},
    ])
      {'lab': lab},
    {
      'ui': {'type': 'metric', 'label': '图表', 'value': '12'},
    },
    {'scratchpad': true},
    {'predict': _predict},
  ]) {
    testWidgets('contact on $fields inhibits advance until cancelled', (tester) async {
      final player = _player(fields);
      final events = <(String, EduBoardContactPhase)>[];
      var stops = 0;
      await _canvas(
        tester,
        player,
        onContact: (contact, phase) => events.add((contact.componentId, phase)),
        onGlideStop: () => stops++,
      );
      final zone = find.byType(EduBoardInteractiveZone);
      final gesture = await tester.startGesture(tester.getCenter(zone));
      expect(player.advancementInhibited, isTrue);
      expect(stops, 1);
      player.onVoiceEnded('s', nowMs: 1);
      expect(player.tick(12000), isEmpty);
      expect(player.currentStepId, 's');
      await gesture.cancel();
      await tester.pump();
      final component = fields.containsKey('ui')
          ? 'embeddedUi'
          : fields.containsKey('predict')
          ? 'prediction'
          : fields.keys.first;
      expect(events, [(component, EduBoardContactPhase.down), (component, EduBoardContactPhase.cancel)]);
      expect(player.advancementInhibited, isFalse);
    });
  }

  testWidgets('nested zones keep two pointers independent and balance disposal', (tester) async {
    final player = _player();
    final phases = <EduBoardContactPhase>[];
    await _canvas(
      tester,
      player,
      child: const EduBoardInteractiveZone(child: EduBoardInteractiveZone(child: SizedBox(height: 80, width: 120))),
      onContact: (_, phase) => phases.add(phase),
    );
    final point = tester.getCenter(find.byType(EduBoardInteractiveZone).last);
    final first = await tester.startGesture(point);
    final second = await tester.startGesture(point + const Offset(20, 0));
    expect(phases, List.filled(4, EduBoardContactPhase.down));
    await first.up();
    await tester.pump();
    expect(player.advancementInhibited, isTrue);
    expect(phases.skip(4), List.filled(2, EduBoardContactPhase.up));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(phases.skip(6), List.filled(2, EduBoardContactPhase.cancel));
    expect(player.advancementInhibited, isFalse);
    await second.cancel();
  });

  for (final (lab, key) in [
    ({'type': 'signal_wave', 'harmonics': 8}, 'wave-harmonics-slider'),
    ({'type': 'expr_calculus', 'expr': 'sin(x)', 'xMin': -2, 'xMax': 2, 'at': 0}, 'calc-x-slider'),
  ]) {
    testWidgets('$key holds playback only when the learner changes the value', (tester) async {
      final player = _player({'lab': lab});
      final phases = <EduBoardContactPhase>[];
      await _canvas(tester, player, onContact: (_, phase) => phases.add(phase));
      final slider = find.byKey(ValueKey(key));
      final initial = tester.widget<Slider>(slider).value;
      await tester.tap(slider);
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, initial);
      expect(phases, isNot(contains(EduBoardContactPhase.edited)));
      expect(player.interactionHeld, isFalse);
      await tester.drag(slider, const Offset(90, 0));
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, isNot(initial));
      expect(phases, contains(EduBoardContactPhase.edited));
      expect(player.interactionHeld, isTrue);
    });
  }

  testWidgets('tapping a geometry overlay holds without a textual interaction report', (tester) async {
    final player = _player({
      'lab': {'type': 'geometry'},
    });
    await _canvas(tester, player);
    await tester.tap(find.byKey(const ValueKey('geo-toggle-euler')));
    await tester.pump();
    expect(player.interactionHeld, isTrue);
  });

  testWidgets('pinch and stylus preemption cancel a drag, and a resting palm cannot reacquire it', (tester) async {
    final player = _player();
    final events = <EduBoardContactPhase>[];
    var moves = 0;
    await _canvas(tester, player, onContact: (_, phase) => events.add(phase), onMove: () => moves++);
    final position = tester.getCenter(find.byType(Slider));
    final first = await tester.startGesture(position);
    await first.moveBy(const Offset(45, 0));
    expect(moves, 0);
    final second = await tester.startGesture(position + const Offset(60, 0));
    await second.moveBy(const Offset(50, 0));
    await first.up();
    await second.up();
    await tester.pump();
    expect(events.where((phase) => phase == EduBoardContactPhase.cancel), hasLength(2));
    expect(player.advancementInhibited, isFalse);
    final palm = await tester.startGesture(position);
    final pen = await tester.startGesture(position, kind: PointerDeviceKind.stylus);
    expect(events.last, EduBoardContactPhase.cancel);
    final before = events.length;
    final stray = await tester.startGesture(position);
    expect(events, hasLength(before));
    await stray.up();
    await palm.up();
    await pen.cancel();
    await tester.pump();
    expect(player.advancementInhibited, isFalse);
  });

  testWidgets('committed scratchpad ink holds, cancellation and expansion do not', (tester) async {
    final player = _player({'scratchpad': true});
    await _canvas(tester, player);
    await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s')));
    await tester.pumpAndSettle();
    expect(player.interactionHeld, isFalse);
    final sheet = find.byKey(EduBoardScratchpad.canvasKey('s'));
    final cancelled = await tester.startGesture(tester.getCenter(sheet));
    await cancelled.moveBy(const Offset(30, 10));
    await cancelled.cancel();
    expect(player.interactionHeld, isFalse);
    await tester.drag(sheet, const Offset(60, 20));
    await tester.pump();
    expect(player.interactionHeld, isTrue);
  });

  testWidgets('controlled tangent follows the frame until the first edit, including during reveal', (tester) async {
    final edits = <double>[];
    Widget lab(double x, double progress) => MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: TangentLabWidget(
          spec: const EduLabTangent(coefficient: 1, power: 2, at: 1),
          controlledX: x,
          onLearnerEdit: edits.add,
          drawProgress: progress,
        ),
      ),
    );
    await tester.pumpWidget(lab(0.25, 0.1));
    await tester.pumpWidget(lab(0.5, 0.5));
    double x() => tester.widget<Slider>(find.byType(Slider)).value;
    expect(x(), 0.5);
    await tester.drag(find.byType(Slider), const Offset(200, 0));
    await tester.pump();
    expect(x(), edits.last);
    final owned = x();
    await tester.pumpWidget(lab(-2, 1));
    expect(x(), owned);
  });
}
