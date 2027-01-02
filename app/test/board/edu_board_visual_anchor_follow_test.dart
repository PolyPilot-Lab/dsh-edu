import 'dart:convert';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_visual_frame.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/board/edu_board_visual_anchors.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phone = Size(360, 640);
const _lab = {'type': 'tangent', 'at': 1, 'label': '切线实验'};
const _ui = {'type': 'metric', 'label': '斜率', 'value': '2'};
const _input = {
  'v': 2,
  'type': 'stack',
  'data': {'note': ''},
  'children': [
    {'type': 'textField', 'label': '观察结果', 'bind': 'note'},
  ],
};
const _lateLab = (
  title: null,
  formula: null,
  body: null,
  why: null,
  lab: Rect.fromLTWH(10, 1200, 330, 200),
  embeddedUi: null,
);

EduBoardDoc _doc({
  String id = 'demo',
  String title = '观察切线',
  Map<String, Object?> fields = const {},
  bool twoSteps = false,
}) => parseEduBoardMap({
  'id': id,
  'title': '切线与斜率',
  'steps': [
    for (final stepId in ['s', if (twoSteps) 'next'])
      {
        'id': stepId,
        'title': stepId == 's' ? title : '观察第二条切线',
        'formula': 'y=x^2',
        'body': List.filled(14, '在曲线上选择一点，观察切线的方向。').join('\n\n'),
        'say': '先观察，代入公式，然后观察切线。',
        'blockPhrases': {'formula': '代入公式', 'lab': '观察切线'},
        'lab': _lab,
        ...fields,
      },
  ],
})!;

class _Pace extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;
  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;
}

class _FailingStudy extends EduBoardStudy {
  _FailingStudy() : super(ProviderContainer(), 'session-fail');

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) async => false;
}

class _Speech extends ReadAloudController {
  late String _messageId;

  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    _messageId = messageId;
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  void play(int ms) {
    state = ReadAloudState(
      id: _messageId,
      phase: ReadAloudPhase.playing,
      elapsedMs: ms,
      playbackBoundaries: const [
        EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '先观察'),
        EdgeWordBoundary(offsetMs: 3000, durationMs: 400, text: '代入公式'),
        EdgeWordBoundary(offsetMs: 9000, durationMs: 1000, text: '观察切线'),
      ],
      audioDurationMs: 10000,
      boundariesComplete: true,
    );
  }

  void finish() => state = ReadAloudState(completedId: _messageId);
}

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget(find.byType(EduBoardCanvas));
EduBoardCard _card(WidgetTester tester) => tester.widget(find.byType(EduBoardCard));
EduBoardCameraNotifier _camera(WidgetTester tester) => _canvas(tester).cameraListenable! as EduBoardCameraNotifier;

// The pen case occupies the right edge by default. Start in the empty left gutter.
Offset _canvasDragStart(WidgetTester tester) => tester.getTopLeft(find.byType(EduBoardCanvas)) + const Offset(4, 240);

void _focus(WidgetTester tester, String stepId, EduCueTarget target) {
  tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock)).onCues([
    EduBoardCue(id: 'focus', kind: EduCueKind.focus, stepId: stepId, target: target),
  ]);
}

void _expectVisible(WidgetTester tester, String stepId, EduCueTarget target) {
  final canvas = _canvas(tester);
  final rect = canvas.stepAnchors[stepId]![target]!.shift(canvas.layout.steps[stepId]!.rect.topLeft);
  final camera = _camera(tester).value;
  expect(camera.worldToScreen(rect.topLeft).dy, greaterThanOrEqualTo(57.99));
  expect(camera.worldToScreen(rect.bottomRight).dy, lessThanOrEqualTo(514.01));
}

Future<({ValueNotifier<EduBoardDoc> doc, _Speech speech})> _open(
  WidgetTester tester, {
  bool reduced = false,
  bool lecture = false,
  bool twoSteps = false,
  Map<String, Object?> fields = const {},
  EduBoardDoc? initialDoc,
  EduBoardStudy? study,
  Size viewport = _phone,
  VoidCallback? beforePumpWidget,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.reset);
  final doc = ValueNotifier(initialDoc ?? _doc(fields: fields, twoSteps: twoSteps));
  addTearDown(doc.dispose);
  final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
  final speech = _Speech();
  beforePumpWidget?.call();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [readAloudProvider.overrideWith(() => speech), eduBoardWritePaceProvider.overrideWith(_Pace.new)],
      child: MaterialApp(
        theme: buildLightTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: ValueListenableBuilder(
          valueListenable: doc,
          builder: (_, value, _) => EduBoardPage(
            doc: value,
            archive: archive,
            study: study,
            embedded: true,
            autoStartLecture: lecture,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (doc: doc, speech: speech);
}

void main() {
  test('700-unit card clears keyboard and dock by the smallest translation at reading zoom', () {
    const camera = EduBoardCamera(x: -10, y: 62, zoom: 0.8);
    const lab = Rect.fromLTWH(45, 440, 340, 240);
    final next = EduBoardCamera.followSubCardTarget(
      current: camera,
      viewport: _phone,
      topInset: 88,
      bottomInset: 126 + 100,
      targetWorldRect: lab,
      companionWorldRect: const Rect.fromLTWH(40, 10, 120, 40),
    )!;
    expect(next.x, camera.x);
    expect(next.zoom, camera.zoom);
    expect(next.worldToScreen(lab.bottomRight).dy, 414);
    expect(next.worldToScreen(lab.topLeft).dy, greaterThan(88));
  });

  test('a fully visible target never moves, even for an off-screen companion', () {
    const camera = EduBoardCamera(x: 12, y: 88, zoom: 0.75);
    final next = EduBoardCamera.followSubCardTarget(
      current: camera,
      viewport: _phone,
      topInset: 88,
      bottomInset: 126,
      targetWorldRect: const Rect.fromLTWH(0, 0, 448, 568),
      companionWorldRect: const Rect.fromLTWH(0, 700, 20, 20),
    );
    expect(next, isNull);
  });

  test('fractional zoom does not pan twice for the same aligned title', () {
    EduBoardCamera? follow(EduBoardCamera camera) => EduBoardCamera.followSubCardTarget(
      current: camera,
      viewport: _phone,
      topInset: 78,
      bottomInset: 126,
      targetWorldRect: const Rect.fromLTWH(32, 67, 220, 20),
    );
    final aligned = follow(const EduBoardCamera(y: -250, zoom: 0.72))!;
    expect(follow(aligned), isNull);
  });

  test('keep a fitting companion, pan both axes and leave an oversized section stable', () {
    EduBoardCamera? follow(Rect target, {Rect? companion, EduBoardCamera current = const EduBoardCamera()}) =>
        EduBoardCamera.followSubCardTarget(
          current: current,
          viewport: _phone,
          topInset: 88,
          bottomInset: 126,
          targetWorldRect: target,
          companionWorldRect: companion,
        );
    final next = follow(const Rect.fromLTWH(350, 20, 50, 50), companion: const Rect.fromLTWH(90, -10, 80, 40))!;
    expect((next.x, next.y, next.zoom), (-52, 98, 1));
    const long = Rect.fromLTWH(30, 600, 300, 900);
    final aligned = follow(long)!;
    expect(aligned.worldToScreen(long.topLeft).dy, 88);
    expect(follow(long, current: aligned), isNull);
  });

  testWidgets('mixed card reports both world rects, keeps the legacy lab and coalesces layout updates', (tester) async {
    final doc = _doc(fields: {'body': '比较斜率', 'ui': _ui});
    final origin = EduBoardLayout.compute(doc).steps['s']!.rect.topLeft;
    var requests = 0;
    final follow = EduBoardVisualFollow((docId: doc.id, contentRevision: 0, stepId: 's'), (_) => requests++);
    late EduBoardCardAnchors legacy;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: EduBoardCard(
                step: doc.steps.first,
                active: true,
                readingPhase: ReadAloudPhase.idle,
                onSelect: () {},
                onReadStep: () {},
                onAnchorsMeasured: (anchors) => legacy = anchors,
                onVisualAnchorsMeasured: (anchors) {
                  follow.measure(anchors);
                  follow.request();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final lab = follow.visualWorldRect(EduBoardVisualTarget.lab, origin)!;
    final ui = follow.visualWorldRect(EduBoardVisualTarget.embeddedUi, origin)!;
    expect(lab, legacy[EduCueTarget.lab]!.shift(origin));
    expect(lab.bottom, lessThan(ui.top));
    expect(ui.height, greaterThan(0));
    expect(requests, 1);

    // Place the native lab exactly above the dock with the later UI clipped.
    final current = EduBoardCamera(y: 514 - lab.bottom * 0.8, zoom: 0.8);
    EduBoardCamera? resolve({EduBoardCamera? from, bool locked = false}) => follow.resolve(
      current: from ?? current,
      viewport: _phone,
      topInset: 58,
      bottomInset: 126,
      origin: origin,
      predictionLocked: locked,
    );
    final both = resolve()!;
    expect(both.worldToScreen(ui.bottomRight).dy, closeTo(514, 0.01));
    expect(both.worldToScreen(lab.topLeft).dy, greaterThanOrEqualTo(58));
    follow.cue(EduCueTarget.lab);
    await tester.pump();
    expect(resolve(), isNull);

    // A late full measurement must not pull even a nearby formula into view.
    final locked = resolve(from: const EduBoardCamera(y: 600, zoom: 0.8), locked: true)!;
    final title = legacy[EduCueTarget.title]!.shift(origin);
    expect(locked.worldToScreen(title.bottomRight).dy, closeTo(514, 0.01));
  });

  testWidgets('early reveal, formula beat and visual emphasis move the phone camera without changing zoom', (
    tester,
  ) async {
    final (:speech, doc: _) = await _open(tester, lecture: true);
    final camera = _camera(tester);
    final start = camera.value;
    final stage = find.byType(EduBoardVisualStage);
    expect(_canvas(tester).layout.steps['s']!.rect.height, greaterThan(700));
    expect(tester.getBottomRight(stage).dy, greaterThan(514));
    speech.play(500);
    await tester.pump();
    expect(camera.isGliding, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(tester.getTopLeft(stage).dy, greaterThanOrEqualTo(58));
    expect(tester.getBottomRight(stage).dy, lessThanOrEqualTo(514.01));
    expect(camera.value.zoom, start.zoom);
    final firstVisual = camera.value;
    speech.play(3100);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(camera.value.y, greaterThan(firstVisual.y));
    _expectVisible(tester, 's', EduCueTarget.formula);
    expect(camera.value.zoom, start.zoom);
    speech.play(9500);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(tester.getBottomRight(stage).dy, lessThanOrEqualTo(514.01));
    expect(camera.value.zoom, start.zoom);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a cue for a visible title cancels an outgoing glide without nudging the camera', (tester) async {
    final (:speech, doc: _) = await _open(tester, lecture: true);
    final camera = _camera(tester);
    speech.play(500);
    await tester.pump();
    expect(camera.isGliding, isTrue);
    final before = camera.value;
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    expect(camera.isGliding, isFalse);
    await tester.pump(const Duration(milliseconds: 650));
    expect(camera.value, same(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reduced motion snaps embedded UI above the keyboard once and leaves a visible target alone', (
    tester,
  ) async {
    await _open(tester, reduced: true, fields: {'lab': null, 'ui': _ui});
    final camera = _camera(tester);
    final stage = find.byType(EduBoardVisualStage);
    expect(camera.isGliding, isFalse);
    expect(tester.getBottomRight(stage).dy, closeTo(514, 0.01));
    final before = camera.value;
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    await tester.pump();
    expect(camera.isGliding, isFalse);
    expect(camera.value.y, closeTo(before.y - 150, 0.01));
    expect((camera.value.x, camera.value.zoom), (before.x, before.zoom));
    await tester.pump();
    expect(tester.getBottomRight(stage).dy, closeTo(364, 0.01));
    final aboveKeyboard = camera.value;
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump();
    expect(camera.value, same(aboveKeyboard));
    expect(camera.isGliding, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('same-step cues respect ink and learner contact, then follow at the existing zoom', (tester) async {
    final (:speech, doc: _) = await _open(tester, lecture: true, reduced: true);
    speech.play(500);
    await tester.pump();
    await tester.pump();
    final camera = _camera(tester);
    final atLab = camera.value;
    final canvas = _canvas(tester);
    Future<void> cue(EduCueTarget target) async {
      _focus(tester, 's', target);
      await tester.pump();
    }

    canvas.ink.begin(Offset.zero, EduBoardTool.bluePen, atLab.zoom);
    expect(canvas.ink.hasActive, isTrue);
    await cue(EduCueTarget.title);
    expect(camera.value, same(atLab));
    canvas.ink.cancel();
    await cue(EduCueTarget.title);
    final atTitle = camera.value;
    expect(atTitle.y, greaterThan(atLab.y));
    expect(atTitle.zoom, atLab.zoom);
    await cue(EduCueTarget.title);
    expect(camera.value, same(atTitle));

    const contact = EduBoardInteractionContact(stepId: 's', componentId: 'lab', pointerId: 1);
    canvas.onInteractionContact!(contact, EduBoardContactPhase.down);
    await cue(EduCueTarget.lab);
    expect(camera.value, same(atTitle));
    canvas.onInteractionContact!(contact, EduBoardContactPhase.edited);
    await cue(EduCueTarget.lab);
    expect(find.text('试完继续'), findsOneWidget);
    expect(camera.value, same(atTitle));
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    await cue(EduCueTarget.lab);
    expect(camera.value.y, closeTo(atLab.y, 0.01));
    expect(camera.isGliding, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a keyboard edit interrupts a pending pan even after the initiating pointer has lifted', (tester) async {
    final (:speech, doc: _) = await _open(tester, lecture: true, fields: {'lab': null, 'ui': _input});
    speech.play(500);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    final field = find.byKey(const ValueKey('input:view.children[0]'));
    await tester.tap(field);
    await tester.pump();
    final camera = _camera(tester);
    final before = camera.value;
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    expect(camera.isGliding, isTrue);
    await tester.enterText(field, '切点右移');
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    expect(camera.isGliding, isFalse);
    expect(camera.value, same(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('drag survives lecture resume, a new beat, delayed measurement and resize until return', (tester) async {
    final (:speech, doc: _) = await _open(tester, lecture: true);
    speech.play(500);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    final report = _card(tester).onVisualAnchorsMeasured!;
    await tester.dragFrom(_canvasDragStart(tester), const Offset(0, 140));
    await tester.pump();
    final camera = _camera(tester);
    final dragged = camera.value;
    final back = find.byKey(const ValueKey('edu-board-return-live'));
    expect(back, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
    await tester.pump();
    speech.play(9500);
    await tester.pump();
    expect(_card(tester).beatTimeline, isNotNull);
    report(_lateLab);
    _canvas(tester).onCardMeasured('s', 1500);
    tester.view.physicalSize = const Size(400, 640);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(camera.value, same(dragged));
    expect(camera.isGliding, isFalse);
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(back, findsNothing);
    expect(camera.value.y, isNot(dragged.y));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final detached in [false, true]) {
    testWidgets('same-ID replacement of a tall lab with short text respects detached=$detached', (tester) async {
      final (:doc, speech: _) = await _open(tester, reduced: true);
      final camera = _camera(tester);
      if (detached) {
        await tester.dragFrom(_canvasDragStart(tester), const Offset(0, 80));
        await tester.pump();
      }
      final before = camera.value;
      expect(tester.getBottomRight(find.text('观察切线')).dy, lessThan(0));
      doc.value = _doc(title: '修订结论', fields: {'lab': null, 'formula': null, 'body': '斜率为二。'});
      await tester.pump();
      await tester.pump();
      if (detached) {
        expect(camera.value, same(before));
        await tester.tap(find.byKey(const ValueKey('edu-board-return-live')));
        await tester.pump();
      }
      expect(tester.getTopLeft(find.text('修订结论')).dy, greaterThanOrEqualTo(58));
      expect(tester.getBottomRight(find.byType(EduBoardCard)).dy, lessThanOrEqualTo(514.01));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('same-ID locked prediction brings only the public heading and question back into view', (tester) async {
    final (:doc, speech: _) = await _open(tester, reduced: true);
    expect(tester.getBottomRight(find.text('观察切线')).dy, lessThan(0));
    doc.value = _doc(
      title: '预测斜率',
      fields: {
        'lab': null,
        'formula': null,
        'body': '隐藏答案',
        'predict': {
          'question': '斜率如何变化？',
          'options': ['变大', '变小'],
        },
      },
    );
    await tester.pump();
    await tester.pump();
    _expectVisible(tester, 's', EduCueTarget.title);
    expect(find.text('斜率如何变化？').hitTestable(), findsOneWidget);
    expect(find.textContaining('隐藏答案', skipOffstage: false), findsNothing);
    final before = _camera(tester).value;
    _focus(tester, 's', EduCueTarget.body);
    await tester.pump();
    expect(_camera(tester).value, same(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final target in [EduCueTarget.title, EduCueTarget.formula]) {
    testWidgets('cross-step $target wins over the first lab measurement', (tester) async {
      final reduced = target == EduCueTarget.title;
      await _open(tester, reduced: reduced, twoSteps: true);
      _focus(tester, 'next', target);
      await tester.pump();
      await tester.pump();
      if (!reduced) {
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 650));
      }
      expect(_canvas(tester).activeStepId, 'next');
      _expectVisible(tester, 'next', target);
      _focus(tester, 'next', EduCueTarget.lab);
      await tester.pump();
      await tester.pump();
      if (!reduced) await tester.pump(const Duration(milliseconds: 650));
      _expectVisible(tester, 'next', EduCueTarget.lab);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('same-frame A to B to A rebinds measurements on the still-active card', (tester) async {
    await _open(tester, reduced: true, twoSteps: true);
    _focus(tester, 'next', EduCueTarget.title);
    _focus(tester, 's', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    expect(_canvas(tester).activeStepId, 's');
    _expectVisible(tester, 's', EduCueTarget.lab);
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    await tester.pump();
    _expectVisible(tester, 's', EduCueTarget.title);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final keyboard in [false, true]) {
    testWidgets('standalone word cues respect a learner edit with keyboard=$keyboard', (tester) async {
      final (:speech, doc: _) = await _open(
        tester,
        reduced: true,
        fields: {
          if (keyboard) ...{'lab': null, 'ui': _input},
          'cues': [
            {'kind': 'focus', 'target': 'title', 'atPhrase': '代入公式'},
          ],
        },
      );
      _card(tester).onReadStep();
      speech.play(500);
      await tester.pump();
      final camera = _camera(tester);
      final before = camera.value;
      expect(tester.getBottomRight(find.text('观察切线')).dy, lessThan(0));
      if (keyboard) {
        final field = find.byKey(const ValueKey('input:view.children[0]'));
        await tester.tap(field);
        await tester.pump();
        await tester.enterText(field, '切点左移');
      } else {
        final drag = await tester.startGesture(tester.getCenter(find.byType(Slider)));
        await drag.moveBy(const Offset(52, 0));
        _focus(tester, 's', EduCueTarget.title);
        await tester.pump();
        expect(camera.value, same(before));
        await drag.up();
      }
      await tester.pump();
      expect(find.text('试完继续'), findsOneWidget);
      speech.play(3100);
      await tester.pump();
      expect(camera.value, same(before));
      await tester.tap(find.text('试完继续'));
      await tester.pump();
      expect(find.text('试完继续'), findsNothing);
      _focus(tester, 's', EduCueTarget.title);
      await tester.pump();
      expect(camera.value.y, greaterThan(before.y));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('starting a lecture while dragging on the last card does not wrap or discard the edit', (tester) async {
    final (:speech, doc: _) = await _open(tester, reduced: true, twoSteps: true);
    _focus(tester, 'next', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    final last = find.byWidgetPredicate((widget) => widget is EduBoardCard && widget.step.id == 'next');
    tester.widget<EduBoardCard>(last).onReadStep();
    speech.play(500);
    await tester.pump();
    _focus(tester, 'next', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    final slider = find.descendant(of: last, matching: find.byType(Slider));
    expect(slider.hitTestable(), findsOneWidget);
    final drag = await tester.startGesture(tester.getCenter(slider));
    await drag.moveBy(const Offset(52, 0));
    await tester.pump();
    final edited = tester.widget<Slider>(slider).value;
    expect(edited, isNot(1));
    final before = _camera(tester).value;
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump();
    expect(_canvas(tester).activeStepId, 'next');
    expect(tester.widget<EduBoardCard>(last).visualFrames, isNotNull);
    expect(_camera(tester).value, same(before));
    await drag.up();
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    expect(tester.widget<Slider>(slider).value, edited);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('starting a lecture during a standalone drag keeps the camera and the edit', (tester) async {
    final (:speech, doc: _) = await _open(tester, reduced: true);
    _card(tester).onReadStep();
    speech.play(500);
    await tester.pump();
    final camera = _camera(tester);
    final before = camera.value;
    final slider = find.byType(Slider);
    final drag = await tester.startGesture(tester.getCenter(slider));
    await drag.moveBy(const Offset(52, 0));
    await tester.pump();
    final edited = tester.widget<Slider>(slider).value;
    expect(edited, isNot(1));
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump();
    expect(_card(tester).visualFrames, isNotNull);
    expect(camera.value, same(before));
    expect(slider.hitTestable(), findsOneWidget);
    await drag.up();
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    speech.play(3100);
    await tester.pump();
    expect(camera.value, same(before));
    expect(tester.widget<Slider>(slider).value, edited);
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    expect(slider.hitTestable(), findsOneWidget);
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    expect(camera.value.y, greaterThan(before.y));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('standalone cancellation and read completion release their own camera holds', (tester) async {
    final (:speech, doc: _) = await _open(tester, reduced: true);
    _card(tester).onReadStep();
    speech.play(500);
    await tester.pump();
    final contact = _canvas(tester).onInteractionContact!;
    const pointer = EduBoardInteractionContact(stepId: 's', componentId: 'lab', pointerId: 7);
    final camera = _camera(tester);
    final before = camera.value;
    contact(pointer, EduBoardContactPhase.down);
    contact(pointer, EduBoardContactPhase.down);
    contact(pointer, EduBoardContactPhase.up);
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    expect(camera.value, same(before));
    contact(pointer, EduBoardContactPhase.cancel);
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    expect(camera.value.y, greaterThan(before.y));
    expect(find.text('试完继续'), findsNothing);
    contact(pointer, EduBoardContactPhase.down);
    contact(pointer, EduBoardContactPhase.edited);
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    speech.finish();
    await tester.pump();
    expect(find.text('试完继续'), findsNothing);
    _focus(tester, 's', EduCueTarget.lab);
    await tester.pump();
    _expectVisible(tester, 's', EduCueTarget.lab);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('return while a lecture edit is held keeps the manual view and return action', (tester) async {
    final (:speech, doc: _) = await _open(tester, lecture: true, reduced: true);
    speech.play(500);
    await tester.pump();
    await tester.pump();
    await tester.drag(find.byType(Slider), const Offset(52, 0));
    await tester.pump();
    expect(find.text('试完继续'), findsOneWidget);
    await tester.dragFrom(_canvasDragStart(tester), const Offset(0, 90));
    await tester.pump();
    final camera = _camera(tester);
    final before = camera.value;
    final back = find.byKey(const ValueKey('edu-board-return-live'));
    await tester.tap(back);
    await tester.pump();
    expect(camera.value, same(before));
    expect(back, findsOneWidget);
    await tester.tap(find.text('试完继续'));
    await tester.pump();
    expect(camera.value, same(before));
    await tester.tap(back);
    await tester.pump();
    expect(back, findsNothing);
    expect(camera.value.y, isNot(before.y));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('old scopes with reused step IDs cannot move the current camera or replace its measurements', (
    tester,
  ) async {
    final (:doc, speech: _) = await _open(tester, reduced: true);
    final camera = _camera(tester);
    for (final replacement in [_doc(title: '更新推导'), _doc(id: 'other')]) {
      final old = _card(tester).onVisualAnchorsMeasured!;
      final oldHeight = _canvas(tester).onCardMeasured;
      doc.value = replacement;
      await tester.pump();
      await tester.pump();
      final before = camera.value;
      final height = _canvas(tester).layout.steps['s']!.rect.height;
      old(_lateLab);
      oldHeight('s', 1600);
      await tester.pump();
      await tester.pump();
      expect(camera.value, same(before));
      expect(_canvas(tester).layout.steps['s']!.rect.height, height);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('locked predictions reject even a late visual measurement', (tester) async {
    await _open(
      tester,
      reduced: true,
      fields: {
        'predict': {
          'question': '斜率如何变化？',
          'options': ['变大', '变小'],
        },
      },
    );
    expect(find.byType(EduBoardVisualStage, skipOffstage: false), findsNothing);
    final before = _camera(tester).value;
    _card(tester).onVisualAnchorsMeasured!(_lateLab);
    await tester.pump();
    expect(_camera(tester).value, same(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('followSubCardTarget ignores non-finite inputs instead of throwing', () {
    const validCam = EduBoardCamera(x: 0, y: 0, zoom: 1);
    const validRect = Rect.fromLTWH(40, 400, 300, 200);
    expect(
      EduBoardCamera.followSubCardTarget(
        current: const EduBoardCamera(x: double.nan, y: 0, zoom: 1),
        viewport: _phone,
        topInset: 58,
        bottomInset: 126,
        targetWorldRect: validRect,
      ),
      isNull,
    );
    expect(
      EduBoardCamera.followSubCardTarget(
        current: validCam,
        viewport: const Size(double.infinity, 640),
        topInset: 58,
        bottomInset: 126,
        targetWorldRect: validRect,
      ),
      isNull,
    );
    expect(
      EduBoardCamera.followSubCardTarget(
        current: validCam,
        viewport: _phone,
        topInset: double.nan,
        bottomInset: 126,
        targetWorldRect: validRect,
      ),
      isNull,
    );
    expect(
      EduBoardCamera.followSubCardTarget(
        current: validCam,
        viewport: _phone,
        topInset: 58,
        bottomInset: 126,
        targetWorldRect: const Rect.fromLTWH(double.nan, 400, 300, 200),
      ),
      isNull,
    );
    final withBadCompanion = EduBoardCamera.followSubCardTarget(
      current: validCam,
      viewport: _phone,
      topInset: 58,
      bottomInset: 126,
      targetWorldRect: validRect,
      companionWorldRect: const Rect.fromLTWH(double.nan, 10, 100, 40),
    );
    expect(withBadCompanion, isNotNull);
    expect(withBadCompanion!.worldToScreen(validRect.bottomRight).dy, closeTo(514, 0.01));
  });

  testWidgets('return to active step recenters a pan-only detach even when lab stays inside safe bounds', (
    tester,
  ) async {
    await _open(tester);
    final camera = _camera(tester);
    await tester.pump(const Duration(milliseconds: 650));
    expect(camera.isGliding, isFalse);
    final settled = camera.value;
    final stage = find.byType(EduBoardVisualStage);
    expect(tester.getBottomRight(stage).dy, closeTo(514, 0.5));

    // Pan slightly up and left so the lab stays wholly inside the safe viewport
    // at the same zoom, detaching the camera from centered framing.
    await tester.dragFrom(_canvasDragStart(tester), const Offset(-20, -40));
    await tester.pump();
    final dragged = camera.value;
    expect(dragged.zoom, settled.zoom);
    expect(dragged.x, lessThan(settled.x - 10));
    expect(dragged.y, lessThan(settled.y - 20));
    expect(tester.getTopLeft(stage).dx, greaterThanOrEqualTo(12));
    expect(tester.getBottomRight(stage).dx, lessThanOrEqualTo(348));
    expect(tester.getTopLeft(stage).dy, greaterThanOrEqualTo(58));
    expect(tester.getBottomRight(stage).dy, lessThanOrEqualTo(514));

    final back = find.byKey(const ValueKey('edu-board-return-live'));
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(back, findsNothing);
    expect(camera.isGliding, isFalse);
    expect(camera.value.x, closeTo(settled.x, 0.5));
    expect(camera.value.y, closeTo(settled.y, 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('same-zoom multi-column transition preserves followRect horizontal framing for tall cards', (
    tester,
  ) async {
    final twoColDoc = parseEduBoardMap({
      'id': 'two-col',
      'title': '双列切线',
      'reveal': 'all',
      'columns': [
        {
          'id': 'c1',
          'title': '第一列',
          'steps': [
            {
              'id': 's0',
              'title': '第一列切线',
              'formula': 'y=x^2',
              'body': List.filled(14, '在曲线上选择一点，观察切线的方向。').join('\n\n'),
              'lab': _lab,
            },
          ],
        },
        {
          'id': 'c2',
          'title': '第二列',
          'steps': [
            {
              'id': 's1',
              'title': '第二列切线',
              'formula': 'y=2x',
              'body': List.filled(14, '比较第二列中的切线与斜率关系。').join('\n\n'),
              'lab': _lab,
            },
          ],
        },
      ],
    })!;
    const pane = Size(500, 640);
    await _open(tester, initialDoc: twoColDoc, viewport: pane);
    final camera = _camera(tester);
    await tester.pump(const Duration(milliseconds: 650));
    final col0Cam = camera.value;

    final layout = _canvas(tester).layout;
    final col0 = layout.columns[0];
    final placed1 = layout.steps['s1']!;
    final targetRect = Rect.fromLTRB(
      placed1.rect.left,
      placed1.rect.top - EduBoardMetrics.columnHeaderHeight - 6,
      placed1.rect.right,
      placed1.rect.bottom,
    );
    final expectedFollow = EduBoardCamera.followRect(
      targetRect,
      pane,
      current: col0Cam,
      previousColumn: Rect.fromLTRB(col0.left, EduBoardMetrics.boardOriginY, col0.left + col0.width, col0.bottom),
      topInset: 88,
      bottomInset: 126,
      gap: layout.columnGap,
    );
    expect(expectedFollow.zoom, closeTo(col0Cam.zoom, 0.001));

    // Cross-step cue to Column 1's lab (below safe.bottom at followRect destination)
    // triggers _followMeasured while _focusStep's same-zoom glide is in progress.
    _focus(tester, 's1', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(_canvas(tester).activeStepId, 's1');
    expect(camera.value.x, closeTo(expectedFollow.x, 1.0));
    final s1Card = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's1');
    expect(tester.getTopLeft(s1Card).dx, greaterThanOrEqualTo(0));
    expect(tester.getBottomRight(s1Card).dx, lessThanOrEqualTo(pane.width + 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('active contact and keyboard edit protect a step when lecture is paused on another step', (
    tester,
  ) async {
    final doc = parseEduBoardMap({
      'id': 'paused-other-step',
      'title': '跨步暂停保护',
      'steps': [
        {
          'id': 's0',
          'title': '第一步实验',
          'formula': 'y=x^2',
          'body': List.filled(14, '在曲线上选择一点，观察切线的方向。').join('\n\n'),
          'say': '先观察第一步切线实验。',
          'lab': _lab,
          'ui': _input,
        },
        {
          'id': 's1',
          'title': '第二步总结',
          'formula': 'y=2x',
          'body': List.filled(14, '总结切线斜率的规律。').join('\n\n'),
          'say': '第二步继续总结切线斜率。',
          'lab': _lab,
        },
      ],
    })!;
    final (:speech, doc: _) = await _open(tester, initialDoc: doc, lecture: true);
    speech.play(500);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));

    // Switch lecture to s1, then interrupt it as if a voice call started.
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(_canvas(tester).activeStepId, 's1');
    tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock)).onActiveChanged!(true);
    await tester.pump();
    final s1Card = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's1');
    expect(tester.widget<EduBoardCard>(s1Card).lecturePaused, isTrue);

    // Voice-dock cue focuses s0 while the interrupted lecture remains on s1.
    _focus(tester, 's0', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(_canvas(tester).activeStepId, 's0');

    final camera = _camera(tester);
    final beforeContact = camera.value;
    const contact = EduBoardInteractionContact(stepId: 's0', componentId: 'lab', pointerId: 9);
    _canvas(tester).onInteractionContact!(contact, EduBoardContactPhase.down);
    _focus(tester, 's0', EduCueTarget.title);
    await tester.pump();
    expect(camera.isGliding, isFalse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(camera.value, same(beforeContact));

    // Releasing contact restores follow; a keyboard edit on s0 interrupts a running glide.
    _canvas(tester).onInteractionContact!(contact, EduBoardContactPhase.up);
    await tester.pump();
    _focus(tester, 's0', EduCueTarget.title);
    await tester.pump();
    expect(camera.isGliding, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(camera.value.y, greaterThan(beforeContact.y));

    _focus(tester, 's0', EduCueTarget.lab);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));

    final field = find.byKey(const ValueKey('input:view.children[0]'));
    await tester.tap(field);
    await tester.pump();
    final beforeEdit = camera.value;
    _focus(tester, 's0', EduCueTarget.title);
    await tester.pump();
    expect(camera.isGliding, isTrue);
    await tester.enterText(field, '暂停期间记录');
    await tester.pump();
    expect(camera.isGliding, isFalse);
    expect(camera.value, same(beforeEdit));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching to an empty-step document with an active viewport does not throw', (tester) async {
    final (:doc, speech: _) = await _open(tester, reduced: true);
    doc.value = const EduBoardDoc(id: 'empty-doc', title: '空板', columns: [], steps: []);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('content revision bump before initial onViewportChanged still initializes viewport and follow', (
    tester,
  ) async {
    final updatedRaw =
        '```dsh-board\n${jsonEncode({
          'id': 'demo',
          'title': '切线与斜率',
          'steps': [
            {
              'id': 's',
              'title': '首帧更新后的标题',
              'formula': 'y=x^2',
              'body': List.filled(14, '在曲线上选择一点，观察切线的方向。').join('\n\n'),
              'lab': _lab,
            },
          ],
        })}\n```';
    await _open(
      tester,
      reduced: true,
      beforePumpWidget: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final dockFinder = find.byType(EduBoardVoiceDock);
          if (dockFinder.evaluate().isNotEmpty) {
            tester.widget<EduBoardVoiceDock>(dockFinder).onBoardUpdated?.call(updatedRaw);
          }
        });
      },
    );
    await tester.pump();
    await tester.pump();
    final camera = _camera(tester);
    expect(camera.value.zoom, lessThan(1.0));
    _expectVisible(tester, 's', EduCueTarget.lab);
    _focus(tester, 's', EduCueTarget.title);
    await tester.pump();
    _expectVisible(tester, 's', EduCueTarget.title);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed ledger reveal during manual step switch keeps detached view and return action intact', (
    tester,
  ) async {
    final study = _FailingStudy();
    addTearDown(study.container.dispose);
    final doc = parseEduBoardMap({
      'id': 'gated-board',
      'title': '受助步骤',
      'revealStepByStep': true,
      'steps': [
        {
          'id': 's0',
          'kind': 'problem',
          'title': '题目条件',
          'formula': 'y=x^2',
          'body': List.filled(14, '在曲线上选择一点，观察切线的方向。').join('\n\n'),
          'lab': _lab,
        },
        {
          'id': 's1',
          'kind': 'hint',
          'title': '关键提示',
          'body': '先求导再代入切点横坐标。',
        },
      ],
    })!;
    await _open(tester, initialDoc: doc, study: study, reduced: true);
    final camera = _camera(tester);
    await tester.dragFrom(_canvasDragStart(tester), const Offset(0, 80));
    await tester.pump();
    final dragged = camera.value;
    final back = find.byKey(const ValueKey('edu-board-return-live'));
    expect(back, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pump();
    await tester.pump();
    expect(_canvas(tester).activeStepId, 's0');
    expect(back, findsOneWidget);
    expect(camera.value, same(dragged));
    _focus(tester, 's0', EduCueTarget.title);
    await tester.pump();
    expect(camera.value, same(dragged));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
