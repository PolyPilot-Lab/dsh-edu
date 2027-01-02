// Regression tests for whiteboard lasso ink selection, visible-only vision
// context trimming (zero leakage of unrevealed or 0-progress voice-gated
// steps), blank-canvas handwriting lasso UX, and world-space lasso snapshot
// rendering.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_lasso.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_vision_payload.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_ink_snapshot.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show ChatHarness;

List<Offset> _loopPoints(Offset center, double rx, double ry, {int count = 16}) => [
  for (var i = 0; i < count; i++)
    Offset(
      center.dx + rx * math.cos(2 * math.pi * i / count),
      center.dy + ry * math.sin(2 * math.pi * i / count),
    ),
];

EduInkStroke _stroke(
  Offset a,
  Offset b, {
  EduInkKind kind = EduInkKind.blue,
  double width = 4.0,
  List<List<Offset>> extras = const [],
}) => EduInkStroke(
  kind: kind,
  width: width,
  points: [a, Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2), b],
  pressures: const [0.85, 1.0, 0.9],
  extras: extras,
);

EduBoardDoc _fourStepDoc() {
  const s1 = EduBoardStep(
    id: 'step_visible_1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: '公开原题步骤',
    body: '解方程 x^2 - 5x + 6 = 0，写出你的尝试步骤。',
    formula: r'x^2 - 5x + 6 = 0',
    why: '先观察常数项 6 的因数分解',
    cues: [
      EduBoardCue(id: 'cue_visible', kind: EduCueKind.underline, stepId: 'step_visible_1', note: '公开标注'),
      EduBoardCue(
        id: 'cue_secret_link',
        kind: EduCueKind.link,
        stepId: 'step_visible_1',
        toStepId: 'step_secret_2',
        note: '秘密提示连线',
        reveal: false,
      ),
    ],
  );
  const s2 = EduBoardStep(
    id: 'step_secret_2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.hint,
    title: '机密提示步骤二',
    body: 'SECRET_BODY_TWO 把 -5 拆成 -2 和 -3',
    formula: r'SECRET_FORMULA_TWO: (-2)+(-3)=-5',
    why: 'SECRET_WHY_TWO 同号相乘得正',
  );
  const s3 = EduBoardStep(
    id: 'step_secret_3',
    columnIndex: 0,
    order: 2,
    kind: EduStepKind.derivation,
    title: '机密推导步骤三',
    body: 'SECRET_BODY_THREE 十字相乘分解因式',
    formula: r'SECRET_FORMULA_THREE: (x-2)(x-3)=0',
    why: 'SECRET_WHY_THREE 零乘积性质',
  );
  const s4 = EduBoardStep(
    id: 'step_secret_4',
    columnIndex: 0,
    order: 3,
    kind: EduStepKind.result,
    title: '机密最终答案四',
    body: 'SECRET_BODY_FOUR 方程两根为 2 与 3',
    formula: r'SECRET_FORMULA_FOUR: x_1=2, x_2=3',
    why: 'SECRET_WHY_FOUR 验根满足原式',
  );
  return const EduBoardDoc(
    id: 'board_visible_guard',
    title: '一元二次方程防剧透测试',
    subject: '初中数学',
    revealStepByStep: true,
    columns: [
      EduBoardColumn(id: 'col_main', title: '主栏', steps: [s1, s2, s3, s4]),
    ],
    steps: [s1, s2, s3, s4],
  );
}

Widget _wrap(Widget child) => ProviderScope(
  overrides: ChatHarness(connected: false).overrides,
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: child,
  ),
);

Future<({int width, int height, Uint8List rgba})> _decodePngRgba(Uint8List pngBytes) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw, isNotNull);
    return (
      width: image.width,
      height: image.height,
      rgba: raw!.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    );
  } finally {
    image.dispose();
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('selectInkStrokesInLasso & no latest-cluster fallback', () {
    test('loop selects left-side old derivation and never selects right-side newest cluster', () {
      final oldLeft1 = _stroke(const Offset(100, 620), const Offset(180, 625));
      final oldLeft2 = _stroke(const Offset(110, 655), const Offset(175, 660), kind: EduInkKind.red);
      final crossingLeft = _stroke(const Offset(40, 640), const Offset(240, 640)); // both endpoints outside, crosses loop
      final newestRight1 = _stroke(const Offset(760, 620), const Offset(860, 624));
      final newestRight2 = _stroke(const Offset(770, 655), const Offset(870, 660));
      final allStrokes = [oldLeft1, oldLeft2, crossingLeft, newestRight1, newestRight2];

      final leftLoop = _loopPoints(const Offset(145, 640), 75, 55);
      final selected = selectInkStrokesInLasso(leftLoop, allStrokes, zoom: 1.0);

      expect(selected, [oldLeft1, oldLeft2, crossingLeft]);
      expect(selected, isNot(contains(newestRight1)));
      expect(selected, isNot(contains(newestRight2)));
    });

    test('loop hits single-point dot and arrow extras while rejecting distant strokes', () {
      final dotInside = EduInkStroke(kind: EduInkKind.blue, width: 4.0, points: const [Offset(200, 200)]);
      final arrowWithWingInside = EduInkStroke(
        kind: EduInkKind.red,
        width: 4.0,
        points: const [Offset(40, 200), Offset(135, 200)],
        extras: const [
          [Offset(145, 195), Offset(165, 200)],
        ],
      );
      final outsideStroke = _stroke(const Offset(500, 500), const Offset(580, 520));

      final loop = _loopPoints(const Offset(200, 200), 45, 45);
      final selected = selectInkStrokesInLasso(loop, [dotInside, arrowWithWingInside, outsideStroke]);

      expect(selected, [dotInside, arrowWithWingInside]);
    });

    test('line and tap respect zoom-normalized hit tolerance', () {
      final targetStroke = _stroke(const Offset(300, 300), const Offset(420, 300));
      final farStroke = _stroke(const Offset(300, 420), const Offset(420, 420));

      // Horizontal swipe 26 world units below targetStroke:
      // at zoom=0.5 tolerance is 40 world units -> hits; at zoom=2.0 tolerance is 10 -> misses.
      final underline = const [Offset(300, 326), Offset(360, 326), Offset(420, 326)];
      expect(selectInkStrokesInLasso(underline, [targetStroke, farStroke], zoom: 0.5), [targetStroke]);
      expect(selectInkStrokesInLasso(underline, [targetStroke, farStroke], zoom: 2.0), isEmpty);

      // Tap 30 world units away from targetStroke:
      // at zoom=0.5 tolerance is 44 world units -> hits; at zoom=1.5 tolerance is ~14.7 -> misses.
      const tap = [Offset(350, 330)];
      expect(selectInkStrokesInLasso(tap, [targetStroke, farStroke], zoom: 0.5), [targetStroke]);
      expect(selectInkStrokesInLasso(tap, [targetStroke, farStroke], zoom: 1.5), isEmpty);
    });

    test('captureEduInkRegion with explicit lasso never falls back to latest ink cluster', () {
      final doc = visibleBoardForVision(_fourStepDoc(), revealedCount: 1);
      final layout = EduBoardLayout.compute(doc, visibleStepCount: 1);
      final stepRects = {for (final e in layout.steps.entries) e.key: e.value.rect};

      final oldLeft = _stroke(const Offset(80, 620), const Offset(160, 630));
      final newestRight = _stroke(const Offset(900, 620), const Offset(1020, 635));

      // 1. Circle oldLeft on open canvas -> captures ONLY oldLeft, never newestRight.
      final leftLoop = _loopPoints(const Offset(120, 625), 65, 45);
      final leftCapture = captureEduInkRegion(
        doc: doc,
        allStrokes: [oldLeft, newestRight],
        stepRects: stepRects,
        targetStepIds: const {},
        lassoPolygon: leftLoop,
      );
      expect(leftCapture.strokes, [oldLeft]);
      expect(leftCapture.steps, isEmpty);
      expect(leftCapture.worldBounds.right, lessThan(400));

      // 2. Circle pure empty canvas -> captures 0 strokes (never falls back to newestRight!).
      final emptyLoop = _loopPoints(const Offset(500, 900), 60, 50);
      final emptyCapture = captureEduInkRegion(
        doc: doc,
        allStrokes: [oldLeft, newestRight],
        stepRects: stepRects,
        targetStepIds: const {},
        lassoPolygon: emptyLoop,
      );
      expect(emptyCapture.strokes, isEmpty);
      expect(emptyCapture.steps, isEmpty);

      // 3. Circle step 1 card when no ink is inside the loop -> 0 strokes (no newestRight bleed).
      final cardRect = stepRects['step_visible_1']!;
      final cardLoop = _loopPoints(cardRect.center, 80, 40);
      final cardCapture = captureEduInkRegion(
        doc: doc,
        allStrokes: [oldLeft, newestRight],
        stepRects: stepRects,
        targetStepIds: const {'step_visible_1'},
        lassoPolygon: cardLoop,
      );
      expect(cardCapture.steps.map((s) => s.id), ['step_visible_1']);
      expect(cardCapture.strokes, isEmpty);
    });
  });

  group('P0 anti-leakage: visibleBoardForVision & buildInkVisionPrompt', () {
    const secretTokens = [
      'step_secret_2',
      'step_secret_3',
      'step_secret_4',
      '机密提示步骤二',
      '机密推导步骤三',
      '机密最终答案四',
      'SECRET_BODY_TWO',
      'SECRET_BODY_THREE',
      'SECRET_BODY_FOUR',
      'SECRET_FORMULA_TWO',
      'SECRET_FORMULA_THREE',
      'SECRET_FORMULA_FOUR',
      'SECRET_WHY_TWO',
      'SECRET_WHY_THREE',
      'SECRET_WHY_FOUR',
      '秘密提示连线',
    ];

    test('revealedCount = 1 never leaks steps 2/3/4 into prompt, stepHeaders, or stepIds', () {
      final fullDoc = _fourStepDoc();
      final visibleDoc = visibleBoardForVision(fullDoc, revealedCount: 1);
      final fullLayout = EduBoardLayout.compute(fullDoc, visibleStepCount: 4);
      final fullRects = {for (final e in fullLayout.steps.entries) e.key: e.value.rect};
      final visibleRects = visibleStepRectsForDoc(fullRects, visibleDoc);

      expect(visibleDoc.steps.map((s) => s.id), ['step_visible_1']);
      expect(visibleDoc.steps.single.cues.map((c) => c.id), ['cue_visible']);
      expect(visibleRects.keys, ['step_visible_1']);

      // Case A: blank-canvas handwriting lasso (steps = []).
      final blankPrompt = buildInkVisionPrompt(
        doc: visibleDoc,
        steps: const [],
        strokeCount: 2,
        hasLassoOverlay: true,
      );
      expect(blankPrompt, contains('step_visible_1'));
      expect(blankPrompt, contains('公开原题步骤'));
      for (final secret in secretTokens) {
        expect(blankPrompt, isNot(contains(secret)), reason: 'Blank prompt leaked "$secret"');
      }

      // Case B: step 1 lassoed (and even if caller mistakenly passes step 2 in targetStepIds).
      final capture = captureEduInkRegion(
        doc: visibleDoc,
        allStrokes: [_stroke(const Offset(60, 120), const Offset(180, 125))],
        stepRects: fullRects,
        targetStepIds: const {'step_visible_1', 'step_secret_2'},
      );
      final stepHeaders = [
        for (final s in capture.steps)
          if (visibleRects[s.id] case final rect?) (step: s, rect: rect),
      ];
      expect(stepHeaders.map((h) => h.step.id), ['step_visible_1']);

      final cardPrompt = buildInkVisionPrompt(
        doc: visibleDoc,
        steps: capture.steps,
        strokeCount: capture.strokes.length,
        hasLassoOverlay: true,
      );
      expect(cardPrompt, contains('公开原题步骤'));
      expect(cardPrompt, contains(r'x^2 - 5x + 6 = 0'));
      expect(cardPrompt, contains('写出你的尝试步骤'));
      for (final secret in secretTokens) {
        expect(cardPrompt, isNot(contains(secret)), reason: 'Card prompt leaked "$secret"');
      }
    });

    test('0-progress awaitingVoice placeholder step leaks zero title, formula, body, why, or id', () {
      final fullDoc = _fourStepDoc();

      // Case A: revealedCount = 2, step 2 is held at 0 write progress (awaitingVoice).
      final visibleWithHold2 = visibleBoardForVision(
        fullDoc,
        revealedCount: 2,
        stepWriteProgress: const {'step_secret_2': 0.0},
      );
      expect(visibleWithHold2.steps.map((s) => s.id), ['step_visible_1']);
      final promptHold2 = buildInkVisionPrompt(
        doc: visibleWithHold2,
        steps: const [],
        strokeCount: 1,
      );
      for (final secret in secretTokens) {
        expect(promptHold2, isNot(contains(secret)), reason: '0-progress step 2 leaked "$secret"');
      }

      // Case B: revealedCount = 1, step 1 itself is held at 0 progress (awaitingVoice on launch).
      final visibleWithHold1 = visibleBoardForVision(
        fullDoc,
        revealedCount: 1,
        stepWriteProgress: const {'step_visible_1': 0.0},
      );
      expect(visibleWithHold1.steps, isEmpty);
      final promptHold1 = buildInkVisionPrompt(
        doc: visibleWithHold1,
        steps: const [],
        strokeCount: 2,
      );
      expect(promptHold1, isNot(contains('step_visible_1')));
      expect(promptHold1, isNot(contains('公开原题步骤')));
      expect(promptHold1, isNot(contains(r'x^2 - 5x + 6 = 0')));
      expect(promptHold1, isNot(contains('写出你的尝试步骤')));
      expect(promptHold1, isNot(contains('"stepId":"s1"')));
      for (final secret in secretTokens) {
        expect(promptHold1, isNot(contains(secret)));
      }

      // Case C: mid-writing step (0 < progress < 1) omits unrevealed body/why and unstarted formula.
      final visibleMidWrite = visibleBoardForVision(
        fullDoc,
        revealedCount: 2,
        stepWriteProgress: const {'step_secret_2': 0.05},
      );
      final midStep2 = visibleMidWrite.steps.firstWhere((s) => s.id == 'step_secret_2');
      expect(midStep2.body, isEmpty);
      expect(midStep2.why, isNull);
      expect(midStep2.formula, isNull);
      final midPrompt = buildInkVisionPrompt(
        doc: visibleMidWrite,
        steps: [midStep2],
        strokeCount: 1,
      );
      expect(midPrompt, isNot(contains('SECRET_BODY_TWO')));
      expect(midPrompt, isNot(contains('SECRET_FORMULA_TWO')));
      expect(midPrompt, isNot(contains('SECRET_WHY_TWO')));
    });
  });

  group('EduBoardPage blank-canvas lasso & visible vision integration', () {
    testWidgets('circling blank-canvas left strokes shows lasso bar and submits only left strokes without hidden steps', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _fourStepDoc();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      final submitted = Completer<({DraftAttachment attachment, String prompt})>();
      String? quoted;

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            onQuote: (text) => quoted = text,
            onSubmitInkVision: (attachment, prompt) {
              if (!submitted.isCompleted) {
                submitted.complete((attachment: attachment, prompt: prompt));
              }
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to blue pen and write TWO old strokes in left blank canvas,
      // then TWO newer strokes in far-right blank canvas (both strictly outside step 1 card).
      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvasWidget.layout.steps.keys, ['step_visible_1']);
      final cam = canvasWidget.cameraListenable!.value;
      final step1Screen = tester.getRect(find.byKey(const ValueKey('board-card-step_visible_1')));
      final leftCenter = Offset(step1Screen.left - 180, step1Screen.center.dy);
      final rightCenter = Offset(step1Screen.right + 180, step1Screen.center.dy);
      expect(leftCenter.dx, greaterThan(80));
      expect(rightCenter.dx, lessThan(1200));

      // Seed strokes cleanly via EduInkController in world coords (deterministic, no layout drift).
      final ink = canvasWidget.ink;
      void addWorldStroke(Offset screenA, Offset screenB) {
        ink
          ..begin(cam.screenToWorld(screenA), EduBoardTool.bluePen, cam.zoom)
          ..move(cam.screenToWorld(screenB))
          ..end();
      }

      addWorldStroke(leftCenter + const Offset(-35, -14), leftCenter + const Offset(35, -12));
      addWorldStroke(leftCenter + const Offset(-30, 14), leftCenter + const Offset(32, 16));
      addWorldStroke(rightCenter + const Offset(-35, -14), rightCenter + const Offset(35, -12));
      addWorldStroke(rightCenter + const Offset(-30, 14), rightCenter + const Offset(32, 16));
      canvasWidget.onInkChanged();
      await tester.pump();
      expect(ink.strokes, hasLength(4));

      // Switch to lasso tool and circle ONLY the left blank-canvas handwriting cluster.
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();

      final loopGesture = await tester.startGesture(leftCenter + const Offset(75, 0), pointer: 91);
      await tester.pump(const Duration(milliseconds: 16));
      const steps = 16;
      for (var i = 1; i <= steps; i++) {
        final angle = (i / steps) * math.pi * 2.0;
        await loopGesture.moveTo(leftCenter + Offset(75 * math.cos(angle), 52 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await loopGesture.up();
      await tester.pumpAndSettle();

      // Blank-canvas handwriting lasso must NOT silently clear: shows floating bar + canvas highlight!
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsOneWidget);
      expect(find.text('已圈选：手写演算（2 笔）'), findsOneWidget);
      expect(find.text('截图批改手写'), findsOneWidget);
      expect(find.text('带入草稿追问'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeLassoPolygon, isNotEmpty);

      // Tap "截图批改手写" -> pump FakeAsync while real async PNG encoding completes.
      await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
      for (var i = 0; i < 60 && !submitted.isCompleted; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(submitted.isCompleted, isTrue);
      final result = await submitted.future;
      await tester.pumpAndSettle();

      expect(result.attachment.isImage, isTrue);
      expect(result.attachment.bytes.sublist(0, 8), const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      // Prompt strictly reflects ONLY the 2 left strokes, never the 2 newest right strokes,
      // and never leaks steps 2/3/4!
      expect(result.prompt, contains('共 2 笔'));
      expect(result.prompt, contains('step_visible_1'));
      expect(result.prompt, isNot(contains('step_secret_2')));
      expect(result.prompt, isNot(contains('step_secret_3')));
      expect(result.prompt, isNot(contains('step_secret_4')));
      expect(result.prompt, isNot(contains('机密提示步骤二')));
      expect(result.prompt, isNot(contains('SECRET_BODY_TWO')));
      expect(result.prompt, isNot(contains('SECRET_FORMULA_FOUR')));
      // Lasso selection cleared cleanly after submission.
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsNothing);
      expect(quoted, isNull);

      // Re-circle left blank ink and tap "带入草稿追问" -> quotes cleanly without hidden steps.
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      final loop2 = await tester.startGesture(leftCenter + const Offset(75, 0), pointer: 94);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= steps; i++) {
        final angle = (i / steps) * math.pi * 2.0;
        await loop2.moveTo(leftCenter + Offset(75 * math.cos(angle), 52 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await loop2.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('带入草稿追问'));
      await tester.pumpAndSettle();
      expect(quoted, isNotNull);
      expect(quoted, contains('共 2 笔'));
      expect(quoted, contains('公开原题步骤'));
      expect(quoted, isNot(contains('机密提示步骤二')));
      expect(quoted, isNot(contains('SECRET_BODY_TWO')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('circling pure empty canvas shows explicit hint and submits nothing', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _fourStepDoc();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      var visionCalls = 0;

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            onQuote: (_) {},
            onSubmitInkVision: (_, _) => visionCalls++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Add a stroke far to the right so an erroneous fallback would have something to grab.
      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvasWidget.layout.steps.keys, ['step_visible_1']);
      final cam = canvasWidget.cameraListenable!.value;
      final step1Screen = tester.getRect(find.byKey(const ValueKey('board-card-step_visible_1')));
      canvasWidget.ink
        ..begin(cam.screenToWorld(Offset(step1Screen.right + 160, 220)), EduBoardTool.bluePen, cam.zoom)
        ..move(cam.screenToWorld(Offset(step1Screen.right + 230, 225)))
        ..end();
      canvasWidget.onInkChanged();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();

      // Circle empty blank space to the left of step 1 (strictly outside cards and strokes).
      final emptyCenter = Offset(step1Screen.left - 180, step1Screen.center.dy + 120);
      expect(emptyCenter.dx, greaterThan(60));
      final g = await tester.startGesture(emptyCenter + const Offset(55, 0), pointer: 92);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= 14; i++) {
        final angle = (i / 14) * math.pi * 2.0;
        await g.moveTo(emptyCenter + Offset(55 * math.cos(angle), 40 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();

      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsNothing);
      expect(find.text('未圈中卡片或手写笔迹，请重新圈选'), findsOneWidget);
      expect(visionCalls, 0);

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('0-progress awaitingVoice card cannot be lasso-targeted or leaked into prompt', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _fourStepDoc();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      final submitted = Completer<({DraftAttachment attachment, String prompt})>();

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            autoStartLecture: true,
            onQuote: (_) {},
            onSubmitInkVision: (attachment, prompt) {
              if (!submitted.isCompleted) {
                submitted.complete((attachment: attachment, prompt: prompt));
              }
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Step 1 is currently held at 0 write progress (awaitingVoice).
      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvasWidget.layout.steps.keys, ['step_visible_1']);
      final cam = canvasWidget.cameraListenable!.value;
      const blankCenter = Offset(860, 280);
      canvasWidget.ink
        ..begin(cam.screenToWorld(blankCenter + const Offset(-30, 0)), EduBoardTool.bluePen, cam.zoom)
        ..move(cam.screenToWorld(blankCenter + const Offset(30, 0)))
        ..end();
      canvasWidget.onInkChanged();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();

      final g = await tester.startGesture(blankCenter + const Offset(60, 0), pointer: 93);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= 14; i++) {
        final angle = (i / 14) * math.pi * 2.0;
        await g.moveTo(blankCenter + Offset(60 * math.cos(angle), 40 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();

      expect(find.text('已圈选：手写演算（1 笔）'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
      for (var i = 0; i < 60 && !submitted.isCompleted; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(submitted.isCompleted, isTrue);
      final result = await submitted.future;
      expect(result.prompt, contains('共 1 笔'));
      expect(result.prompt, isNot(contains('step_visible_1')));
      expect(result.prompt, isNot(contains('公开原题步骤')));
      expect(result.prompt, isNot(contains(r'x^2 - 5x + 6 = 0')));
      expect(result.prompt, isNot(contains('step_secret_2')));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('renderEduInkSnapshotPng with world-space lassoPolygon', () {
    test('renders valid PNG with visible violet lasso overlay alongside student ink', () async {
      final stroke = _stroke(
        const Offset(120, 180),
        const Offset(280, 185),
        kind: EduInkKind.blue,
        width: 5.0,
      );
      final loop = _loopPoints(const Offset(200, 182), 105, 58, count: 24);
      final worldRect = computeCaptureWorldRect(
        strokes: [stroke],
        stepRects: const [],
        lassoPolygon: loop,
        padding: 24.0,
      );

      final pngBytes = await renderEduInkSnapshotPng(
        worldRect: worldRect,
        strokes: [stroke],
        lassoPolygon: loop,
        surface: EduBoardSurface.whiteboard,
      );

      expect(pngBytes.length, greaterThan(128));
      expect(pngBytes.sublist(0, 8), const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

      final decoded = await _decodePngRgba(pngBytes);
      expect(decoded.width, greaterThan(100));
      expect(decoded.height, greaterThan(60));
      expect(decoded.width, lessThanOrEqualTo(1024));
      expect(decoded.height, lessThanOrEqualTo(1024));

      var blueInkPixels = 0;
      var violetLassoPixels = 0;
      final rgba = decoded.rgba;
      for (var i = 0; i < rgba.length; i += 4) {
        final r = rgba[i];
        final g = rgba[i + 1];
        final b = rgba[i + 2];
        final a = rgba[i + 3];
        if (a < 200) continue;
        if (b > 110 && r < 40 && b - r > 80) {
          blueInkPixels++;
        } else if (b > 180 && r > 95 && g < 110 && b > g + 70) {
          violetLassoPixels++;
        }
      }

      expect(blueInkPixels, greaterThan(80), reason: 'Expected crisp blue ink pixels');
      expect(violetLassoPixels, greaterThan(80), reason: 'Expected visible world-space violet lasso contour pixels');
    });

    test('renders valid PNG for open line and single-point tap lassoPolygon without errors', () async {
      final stroke = _stroke(const Offset(60, 80), const Offset(200, 80), width: 4.5);

      for (final poly in const [
        [Offset(50, 96), Offset(130, 96), Offset(210, 96)],
        [Offset(130, 82)],
      ]) {
        final pngBytes = await renderEduInkSnapshotPng(
          worldRect: Rect.zero,
          strokes: [stroke],
          lassoPolygon: poly,
        );
        expect(pngBytes.sublist(0, 8), const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      }
    });

    test('honors explicit canvas lassoGesture instead of reclassifying at export scale', () async {
      // 14x14 world-space polygon: classified as tap/line at 1.0x canvas zoom (<18px),
      // but would be reclassified as a closed loop if evaluated at 2.0x export scale!
      final smallPoly = _loopPoints(const Offset(100, 100), 7, 7, count: 12);
      final worldRect = const Rect.fromLTWH(70, 70, 60, 60);

      final asLine = await renderEduInkSnapshotPng(
        worldRect: worldRect,
        strokes: const [],
        lassoPolygon: smallPoly,
        lassoGesture: EduLassoGesture.line,
      );
      final asLoop = await renderEduInkSnapshotPng(
        worldRect: worldRect,
        strokes: const [],
        lassoPolygon: smallPoly,
        lassoGesture: EduLassoGesture.loop,
      );

      final lineImg = await _decodePngRgba(asLine);
      final loopImg = await _decodePngRgba(asLoop);
      // Center pixel of the polygon: closed loop paints a translucent violet fill, open line leaves ivory paper.
      final cx = lineImg.width ~/ 2;
      final cy = lineImg.height ~/ 2;
      final idx = (cy * lineImg.width + cx) * 4;
      final lineBlueDelta = lineImg.rgba[idx + 2] - lineImg.rgba[idx + 1];
      final loopBlueDelta = loopImg.rgba[idx + 2] - loopImg.rgba[idx + 1];
      expect(loopBlueDelta, greaterThan(lineBlueDelta + 6));
    });
  });

  group('Review blockers: hidden ink, locked predict gate, and same-ID revision cleanup', () {
    test('visibleBoardForVision strips locked predict formula/body/why/say until unlocked', () {
      const predict = EduPredictChallenge(
        question: '先猜一猜导数结果',
        options: ['2x', 'x^2'],
        correctIndex: 0,
      );
      final doc = EduBoardDoc(
        id: 'predict-vision-doc',
        title: '先猜后看测试',
        columns: const [
          EduBoardColumn(
            id: 'c1',
            title: '主线',
            steps: [
              EduBoardStep(
                id: 'p_formula',
                columnIndex: 0,
                order: 0,
                kind: EduStepKind.derivation,
                title: '猜公式',
                body: '已知 f(x) = x^2',
                formula: r'SECRET_FORMULA_2X',
                why: 'SECRET_WHY_RULE',
                say: 'SECRET_SAY_ANSWER',
                predict: predict,
              ),
              EduBoardStep(
                id: 'p_body',
                columnIndex: 0,
                order: 1,
                kind: EduStepKind.derivation,
                title: '猜结论',
                body: 'SECRET_BODY_CONCLUSION',
                say: 'SECRET_BODY_SAY',
                predict: predict,
              ),
            ],
          ),
        ],
        steps: const [
          EduBoardStep(
            id: 'p_formula',
            columnIndex: 0,
            order: 0,
            kind: EduStepKind.derivation,
            title: '猜公式',
            body: '已知 f(x) = x^2',
            formula: r'SECRET_FORMULA_2X',
            why: 'SECRET_WHY_RULE',
            say: 'SECRET_SAY_ANSWER',
            predict: predict,
          ),
          EduBoardStep(
            id: 'p_body',
            columnIndex: 0,
            order: 1,
            kind: EduStepKind.derivation,
            title: '猜结论',
            body: 'SECRET_BODY_CONCLUSION',
            say: 'SECRET_BODY_SAY',
            predict: predict,
          ),
        ],
      );

      final locked = visibleBoardForVision(doc, revealedCount: 2);
      expect(locked.steps[0].formula, isNull);
      expect(locked.steps[0].why, isNull);
      expect(locked.steps[0].say, isNull);
      expect(locked.steps[0].body, '已知 f(x) = x^2');
      expect(locked.steps[1].body, isEmpty);
      expect(locked.steps[1].say, isNull);

      final prompt = buildInkVisionPrompt(doc: locked, steps: locked.steps, strokeCount: 1);
      expect(prompt, isNot(contains('SECRET_FORMULA_2X')));
      expect(prompt, isNot(contains('SECRET_WHY_RULE')));
      expect(prompt, isNot(contains('SECRET_BODY_CONCLUSION')));

      final unlocked = visibleBoardForVision(
        doc,
        revealedCount: 2,
        unlockedPredictStepIds: const {'p_formula', 'p_body'},
      );
      expect(unlocked.steps[0].formula, r'SECRET_FORMULA_2X');
      expect(unlocked.steps[0].why, 'SECRET_WHY_RULE');
      expect(unlocked.steps[1].body, 'SECRET_BODY_CONCLUSION');

      // Body-first writing order (#112): when predict wraps a formula, body writes
      // before formula — mid-write during the body slice must keep formula hidden
      // even if unlocked, and reveal formula only after body's slice finishes.
      final midBody = visibleBoardForVision(
        doc,
        revealedCount: 1,
        stepWriteProgress: const {'p_formula': 0.35},
        unlockedPredictStepIds: const {'p_formula'},
      );
      expect(midBody.steps.single.body, '已知 f(x) = x^2');
      expect(midBody.steps.single.formula, isNull);

      final inFormula = visibleBoardForVision(
        doc,
        revealedCount: 1,
        stepWriteProgress: const {'p_formula': 0.72},
        unlockedPredictStepIds: const {'p_formula'},
      );
      expect(inFormula.steps.single.body, '已知 f(x) = x^2');
      expect(inFormula.steps.single.formula, r'SECRET_FORMULA_2X');
    });

    testWidgets('hiding ink excludes canvas strokes from card lasso vision submission', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _fourStepDoc();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      final submitted = Completer<({DraftAttachment attachment, String prompt})>();

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            onQuote: (_) {},
            onSubmitInkVision: (attachment, prompt) {
              if (!submitted.isCompleted) {
                submitted.complete((attachment: attachment, prompt: prompt));
              }
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      final step1Rect = canvasWidget.layout.steps['step_visible_1']!.rect;
      final cam = canvasWidget.cameraListenable!.value;
      // Draw bold blue stroke directly across step 1.
      canvasWidget.ink
        ..begin(Offset(step1Rect.left + 20, step1Rect.center.dy), EduBoardTool.bluePen, cam.zoom)
        ..move(Offset(step1Rect.right - 20, step1Rect.center.dy))
        ..end();
      canvasWidget.onInkChanged();
      await tester.pump();

      // Enter lasso mode, then hide ink via 隐迹 chip before circling step 1.
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tool-toggle-ink')));
      await tester.pump();

      final step1Screen = Rect.fromPoints(
        cam.worldToScreen(step1Rect.topLeft),
        cam.worldToScreen(step1Rect.bottomRight),
      );
      final g = await tester.startGesture(step1Screen.center + const Offset(80, 0), pointer: 96);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= 14; i++) {
        final angle = (i / 14) * math.pi * 2.0;
        await g.moveTo(step1Screen.center + Offset(80 * math.cos(angle), 55 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();

      expect(find.byKey(const ValueKey('edu-board-lasso-vision')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
      for (var i = 0; i < 60 && !submitted.isCompleted; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(submitted.isCompleted, isTrue);
      final result = await submitted.future;
      expect(result.prompt, isNot(contains('共 1 笔')));

      final decoded = (await tester.runAsync(() => _decodePngRgba(result.attachment.bytes)))!;
      var blueInkPixels = 0;
      for (var i = 0; i < decoded.rgba.length; i += 4) {
        final r = decoded.rgba[i];
        final b = decoded.rgba[i + 2];
        final a = decoded.rgba[i + 3];
        if (a >= 200 && b > 110 && r < 40 && b - r > 80) blueInkPixels++;
      }
      expect(blueInkPixels, 0, reason: 'Hidden ink strokes must never be painted into vision snapshots');
    });

    testWidgets('locked predict step omits hidden formula in quote and vision until student guesses', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const step = EduBoardStep(
        id: 'predict_step_1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '求导先猜后看',
        body: '求 y = x^3 的导数',
        formula: r'HIDDEN_DERIVATIVE_3X2',
        predict: EduPredictChallenge(
          question: '先猜一下导数是？',
          options: ['3x^2', 'x^2'],
          correctIndex: 0,
        ),
      );
      final doc = const EduBoardDoc(
        id: 'predict-widget-board',
        title: '先猜后看白板',
        columns: [EduBoardColumn(id: 'c1', title: '主线', steps: [step])],
        steps: [step],
      );
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      final quotes = <String>[];
      final visionPrompts = <String>[];

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            onQuote: quotes.add,
            onSubmitInkVision: (_, prompt) => visionPrompts.add(prompt),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> askStep() async {
        await tester.tap(find.byKey(const ValueKey('edu-card-ask-predict_step_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
        await tester.pumpAndSettle();
      }

      // Quote while predict gate is still locked: hidden formula must NOT appear.
      await askStep();
      expect(quotes, hasLength(1));
      expect(quotes.last, isNot(contains('HIDDEN_DERIVATIVE_3X2')));

      // Unlock predict gate by choosing an option -> quote now includes formula.
      await tester.tap(find.text('3x^2'));
      await tester.pumpAndSettle();
      await askStep();
      expect(quotes, hasLength(2));
      expect(quotes.last, contains('HIDDEN_DERIVATIVE_3X2'));

      // Tap 重猜 (predict-reset) -> revokes unlocked bit so quote & vision omit hidden formula again.
      await tester.tap(find.byKey(const ValueKey('predict-reset')));
      await tester.pumpAndSettle();
      await askStep();
      expect(quotes, hasLength(3));
      expect(quotes.last, isNot(contains('HIDDEN_DERIVATIVE_3X2')));

      // Circle the card after re-guessing and submit ink vision -> prompt must NOT leak hidden formula.
      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      final stepRect = canvasWidget.layout.steps['predict_step_1']!.rect;
      final cam = canvasWidget.cameraListenable!.value;
      final stepScreen = Rect.fromPoints(
        cam.worldToScreen(stepRect.topLeft),
        cam.worldToScreen(stepRect.bottomRight),
      );
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      final g = await tester.startGesture(stepScreen.center + const Offset(80, 0), pointer: 99);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= 14; i++) {
        final angle = (i / 14) * math.pi * 2.0;
        await g.moveTo(stepScreen.center + Offset(80 * math.cos(angle), 55 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
      for (var i = 0; i < 60 && visionPrompts.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(visionPrompts, hasLength(1));
      expect(visionPrompts.single, isNot(contains('HIDDEN_DERIVATIVE_3X2')));

      // Skipping directly (跳过直看) unlocks again.
      await tester.tap(find.byKey(const ValueKey('predict-skip')));
      await tester.pumpAndSettle();
      await askStep();
      expect(quotes, hasLength(4));
      expect(quotes.last, contains('HIDDEN_DERIVATIVE_3X2'));

      // A reset between opening and sending must also revoke the cached excerpt.
      await tester.tap(find.byKey(const ValueKey('edu-card-ask-predict_step_1')));
      await tester.pumpAndSettle();
      tester.widget<EduBoardCard>(find.byType(EduBoardCard)).onPredictUnlockedChanged!(false);
      await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
      await tester.pumpAndSettle();
      expect(quotes, hasLength(5));
      expect(quotes.last, isNot(contains('HIDDEN_DERIVATIVE_3X2')));
    });

    testWidgets('same-ID board revision clears active blank-canvas lasso selection', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final docV1 = _fourStepDoc();
      final first = docV1.steps.first;
      final revisedFirst = EduBoardStep(
        id: first.id,
        columnIndex: first.columnIndex,
        order: first.order,
        kind: first.kind,
        title: first.title,
        body: '修订后的第一步题干',
        formula: first.formula,
        why: first.why,
        tag: first.tag,
        say: first.say,
      );
      final revisedSteps = [revisedFirst, ...docV1.steps.skip(1)];
      final docV2 = EduBoardDoc(
        id: docV1.id,
        title: docV1.title,
        columns: [
          EduBoardColumn(
            id: docV1.columns.first.id,
            title: docV1.columns.first.title,
            steps: [revisedFirst, ...docV1.columns.first.steps.skip(1)],
          ),
          ...docV1.columns.skip(1),
        ],
        steps: revisedSteps,
      );
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: docV1,
            embedded: true,
            archive: archive,
            onQuote: (_) {},
            onSubmitInkVision: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      final cam = canvasWidget.cameraListenable!.value;
      const blankCenter = Offset(860, 280);
      canvasWidget.ink
        ..begin(cam.screenToWorld(blankCenter + const Offset(-30, 0)), EduBoardTool.bluePen, cam.zoom)
        ..move(cam.screenToWorld(blankCenter + const Offset(30, 0)))
        ..end();
      canvasWidget.onInkChanged();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      final g = await tester.startGesture(blankCenter + const Offset(60, 0), pointer: 97);
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 1; i <= 14; i++) {
        final angle = (i / 14) * math.pi * 2.0;
        await g.moveTo(blankCenter + Offset(60 * math.cos(angle), 40 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsOneWidget);

      // Push same-ID revised document -> triggers _resetAssistAuthorization -> clears lasso selection completely.
      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: docV2,
            embedded: true,
            archive: archive,
            onQuote: (_) {},
            onSubmitInkVision: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsNothing);
    });
  });
}
