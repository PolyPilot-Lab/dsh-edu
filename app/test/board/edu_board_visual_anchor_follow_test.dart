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
const _lateLab = (
  title: null,
  formula: null,
  body: null,
  why: null,
  lab: Rect.fromLTWH(10, 1200, 330, 200),
  embeddedUi: null,
);

EduBoardDoc _doc({String id = 'demo', String title = '观察切线', Map<String, Object?> fields = const {}}) =>
    parseEduBoardMap({
      'id': id,
      'title': '切线与斜率',
      'steps': [
        {
          'id': 's',
          'title': title,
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
}

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget(find.byType(EduBoardCanvas));
EduBoardCard _card(WidgetTester tester) => tester.widget(find.byType(EduBoardCard));
EduBoardCameraNotifier _camera(WidgetTester tester) => _canvas(tester).cameraListenable! as EduBoardCameraNotifier;

Future<({ValueNotifier<EduBoardDoc> doc, _Speech speech})> _open(
  WidgetTester tester, {
  bool reduced = false,
  bool lecture = false,
  Map<String, Object?> fields = const {},
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _phone;
  addTearDown(tester.view.reset);
  final doc = ValueNotifier(_doc(fields: fields));
  addTearDown(doc.dispose);
  final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
  final speech = _Speech();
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
          builder: (_, value, _) =>
              EduBoardPage(doc: value, archive: archive, embedded: true, autoStartLecture: lecture),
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
    EduBoardCamera? resolve() => follow.resolve(
      current: current,
      viewport: _phone,
      topInset: 58,
      bottomInset: 126,
      origin: origin,
      predictionLocked: false,
    );
    final both = resolve()!;
    expect(both.worldToScreen(ui.bottomRight).dy, closeTo(514, 0.01));
    expect(both.worldToScreen(lab.topLeft).dy, greaterThanOrEqualTo(58));
    follow.cue(EduCueTarget.lab);
    await tester.pump();
    expect(resolve(), isNull);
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
    tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock)).onCues(const [
      EduBoardCue(id: 'title', kind: EduCueKind.focus, stepId: 's', target: EduCueTarget.title),
    ]);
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
      tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock)).onCues([
        EduBoardCue(id: 'focus', kind: EduCueKind.focus, stepId: 's', target: target),
      ]);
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
    final (:speech, doc: _) = await _open(
      tester,
      lecture: true,
      fields: {
        'lab': null,
        'ui': {
          'v': 2,
          'type': 'stack',
          'data': {'note': ''},
          'children': [
            {'type': 'textField', 'label': '观察结果', 'bind': 'note'},
          ],
        },
      },
    );
    speech.play(500);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    final field = find.byKey(const ValueKey('input:view.children[0]'));
    await tester.tap(field);
    await tester.pump();
    final camera = _camera(tester);
    final before = camera.value;
    tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock)).onCues(const [
      EduBoardCue(id: 'title', kind: EduCueKind.focus, stepId: 's', target: EduCueTarget.title),
    ]);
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
    await tester.dragFrom(const Offset(16, 240), const Offset(0, 140));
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
}
