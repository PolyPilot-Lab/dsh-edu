// Compare real board ink against the same card without an overlay at 3x.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _sum = EduBoardStep(
  id: 'sum',
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.problem,
  title: 'Sum',
  formula: '20+22+24+26+28+30+32+34+36+38=290',
  tag: '(1.1)',
);
const _tall = EduBoardStep(
  id: 'tall',
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.problem,
  title: 'Steps',
  formula:
      r'\begin{aligned}S&=20+22+24+26+28+30+32+34+36+38\\'
      r'&=(20+38)+(22+36)+(24+34)+(26+32)+(28+30)\\'
      r'&=5(20+38)\\&=58+58+58+58+58\\&=5\times58\\&=290\end{aligned}',
  tag: '(12.345)',
);
const _short = EduBoardStep(
  id: 'short',
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.problem,
  title: 'Fraction',
  formula: r'\frac{1}{2}',
  tag: '(12.345)',
);

void main() {
  final tangent = eduSampleBoard().steps.first;
  for (final (step, kind) in [
    (_sum, EduCueKind.arrow),
    (tangent, EduCueKind.circle),
    (_short, EduCueKind.circle),
    (_tall, EduCueKind.circle),
  ]) {
    testWidgets('${kind.name} keeps ${step.id} equation number legible throughout the stroke', (tester) async {
      final doc = EduBoardDoc(
        id: 'test',
        title: 'Test',
        columns: [
          EduBoardColumn(id: 'c', title: 'Test', steps: [step]),
        ],
        steps: [step],
      );
      final layout = EduBoardLayout.compute(doc);
      final card = layout.steps[step.id]!.rect;
      expect(card.width, 380);
      final boundary = GlobalKey();
      final anchors = <String, Map<EduCueTarget, Rect>>{};
      final cues = ValueNotifier<List<EduTeacherCueState>>([]);
      addTearDown(cues.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 450,
              height: 260,
              child: RepaintBoundary(
                key: boundary,
                child: EduBoardCanvas(
                  doc: doc,
                  layout: layout,
                  camera: const EduBoardCamera(),
                  tool: EduBoardTool.pan,
                  ink: EduInkController(),
                  inkVersion: 0,
                  activeStepId: step.id,
                  circledStepIds: const {},
                  stepAnchors: anchors,
                  cardBuilder: (_, step, active) => EduBoardCard(
                    step: step,
                    active: active,
                    readingPhase: ReadAloudPhase.idle,
                    onSelect: () {},
                    onReadStep: () {},
                    onAnchorsMeasured: (value) => anchors[step.id] = value,
                  ),
                  teacherCuesGetter: () => cues.value,
                  cueOverlayListenable: cues,
                  onCameraChanged: (_) {},
                  onUserMoved: () {},
                  onInkChanged: () {},
                  onInkCommitted: () {},
                  onCardMeasured: (_, _) {},
                  onLassoHits: (_) {},
                  onViewportChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
      final origin = tester.getTopLeft(find.byKey(boundary));
      final tag = tester.getRect(find.text(step.tag!)).shift(-origin);
      final formula = anchors[step.id]![EduCueTarget.formula]!.shift(card.topLeft);
      final target = Rect.fromLTRB(formula.left - 10, formula.top - 3, formula.right + 10, formula.bottom + 3);
      if (kind == EduCueKind.circle) {
        expect(target.width > target.height * 3.5, step == tangent);
        expect(target.height, lessThan(target.width * 2.2));
        if (step != _short) expect(target.right, closeTo(tag.left, 1));
      }

      const scale = 3;
      Future<ByteData?> snapshot() => tester.runAsync(() async {
        final image = await layer.toImage(pixelRatio: scale.toDouble());
        try {
          return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        } finally {
          image.dispose();
        }
      });
      Iterable<int> indices(Rect bounds) sync* {
        for (var y = (bounds.top * scale).floor(); y < bounds.bottom * scale; y++) {
          for (var x = (bounds.left * scale).floor(); x < bounds.right * scale; x++) {
            yield 4 * (y * (layer.size.width * scale).round() + x);
          }
        }
      }

      final band = Rect.fromLTRB(card.left, formula.top - 40, card.right + 35, formula.bottom + 25);
      final base = (await snapshot())!;
      final pixels = indices(tag).toList();
      expect(pixels.where((i) => base.getUint8(i) < 185).length, greaterThan(100), reason: 'Visible tag ink');
      final cue = EduBoardCue(id: 'cue', kind: kind, stepId: step.id);
      // Sample the moving nib near the right turn, the growing wings, and the final stroke.
      for (final progress in [0.1, 0.14, 0.16, 0.18, 0.2, 0.22, 0.28, 0.36, 0.5, 1.0]) {
        cues.value = [EduTeacherCueState(cue: cue, resolvedStepId: step.id, progress: progress, opacity: 1)];
        await tester.pump();
        final frame = (await snapshot())!;
        bool changed(int i) => frame.getUint32(i) != base.getUint32(i);
        bool redInk(int i) => changed(i) && frame.getUint8(i) - frame.getUint8(i + 1) > 80;
        expect(pixels.where(changed).length, 0, reason: 'Tag changed at progress $progress');
        expect(indices(band).any(redInk), isTrue, reason: 'Missing stroke at progress $progress');
        if (progress < 0.5) {
          // Only the moving marker barrel darkens the paper this much in the red channel.
          bool pen(int i) => base.getUint8(i) - frame.getUint8(i) > 80;
          expect(indices(band).any(pen), isTrue, reason: 'Missing marker at progress $progress');
        }
        if (progress < 1) continue;

        // Clipping an unadjusted loop or dropping the arrowhead must not pass.
        if (kind == EduCueKind.circle) {
          final edge = Rect.fromLTRB(formula.right, tag.top, target.right + 4, tag.bottom);
          expect(indices(edge).any(redInk), isTrue, reason: 'Missing right edge of the loop');
        } else {
          final arrow = computeEduCueArrowGeometry(
            cardRect: card,
            targetRect: target,
            target: EduCueTarget.formula,
            formulaTag: tag,
          );
          for (final dx in [-6.0, 6.0]) {
            final wing = Rect.fromCircle(center: arrow.tip + Offset(dx, -11), radius: 2);
            expect(indices(wing).any(redInk), isTrue, reason: 'Missing arrow wing');
          }
        }
      }
    });
  }
}
