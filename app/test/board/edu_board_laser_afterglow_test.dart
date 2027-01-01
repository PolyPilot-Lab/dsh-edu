// Measure the rendered laser on both board surfaces, including the note-only hold.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _cue = EduBoardCue(id: 'pointer', kind: EduCueKind.laser, stepId: 's', note: 'Slope');
const _step = EduBoardStep(
  id: 's',
  columnIndex: 0,
  order: 0,
  kind: EduStepKind.problem,
  title: 'Line',
  formula: 'y = mx + b',
);
const _doc = EduBoardDoc(
  id: 'laser',
  title: 'Test',
  columns: [
    EduBoardColumn(id: 'c', title: 'Line', steps: [_step]),
  ],
  steps: [_step],
);

void main() {
  test('afterglow lasts 180ms of an 880ms sweep', () {
    expect(EduBoardMotion.cueLaserAfterglow, const Duration(milliseconds: 180));
    expect(EduBoardMotion.cueDurationFor(EduCueKind.laser), const Duration(milliseconds: 880));
  });

  testWidgets('reduced motion resolves both durations to zero and skips the laser', (tester) async {
    await tester.pumpWidget(const MediaQuery(data: MediaQueryData(disableAnimations: true), child: SizedBox()));
    final context = tester.element(find.byType(SizedBox));
    expect(EduBoardMotion.of(context, EduBoardMotion.cueLaserAfterglow), Duration.zero);
    expect(EduBoardMotion.cueDurationFor(EduCueKind.laser, context: context), Duration.zero);
    final overlay = EduBoardCueOverlayNotifier();
    addTearDown(overlay.dispose);
    overlay.applyCues(const [_cue], doc: _doc, reducedMotion: EduBoardMotion.reduced(context));
    expect(overlay.cues, isEmpty);
  });

  for (final surface in [EduBoardSurface.whiteboard, EduBoardSurface.chalkboard]) {
    testWidgets('laser leaves only a short, tapered trail and settles on ${surface.name}', (tester) async {
      final layout = EduBoardLayout.compute(_doc, measuredHeights: const {});
      final card = layout.steps['s']!.rect;
      final ink = EduInkController();
      final boundary = GlobalKey();
      for (final progress in [0.0, 0.25, 0.6, 0.95, 1.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: boundary,
              child: EduBoardCanvas(
                doc: _doc,
                layout: layout,
                surface: surface,
                camera: const EduBoardCamera(),
                tool: EduBoardTool.pan,
                ink: ink,
                inkVersion: 0,
                activeStepId: null,
                circledStepIds: const {},
                cardBuilder: (_, _, _) => const SizedBox(height: 144),
                teacherCues: [EduTeacherCueState(cue: _cue, resolvedStepId: 's', progress: progress, opacity: 1)],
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
        );
        expect(tester.takeException(), isNull);

        final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundary));
        final pixels = await tester.runAsync(() async {
          final image = await layer.toImage();
          try {
            return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          } finally {
            image.dispose();
          }
        });
        // Red minus green isolates the laser from the neutral paper and green chalk grid.
        int peakRed(Rect area) {
          var peak = 0;
          for (var y = area.top.ceil(); y < area.bottom; y++) {
            for (var x = area.left.ceil(); x < area.right; x++) {
              final i = 4 * (y * layer.size.width.toInt() + x);
              peak = math.max(peak, pixels!.getUint8(i) - pixels.getUint8(i + 1));
            }
          }
          return peak;
        }

        final band = Rect.fromLTWH(card.left, card.top + 30, card.width, 64);
        expect(peakRed(Rect.fromLTWH(card.right - 70, card.top - 28, 60, 20)), greaterThan(60));
        if (progress == 1) {
          expect(peakRed(band), lessThan(5), reason: 'Only the note should remain during hold');
          continue;
        }

        // Formula fallback has 16px margins plus an 8px inset on each side.
        final span = card.width - 48;
        final head = card.left + 24 + span * progress;
        final trail = span * 180 / 880;
        int redAt(double x) => peakRed(Rect.fromLTWH(x.roundToDouble(), band.top, 1, band.height));
        expect(redAt(head + 4), progress == 0.95 ? inExclusiveRange(40, 155) : greaterThan(160));
        expect(peakRed(Rect.fromLTRB(head + 19, band.top, band.right, band.bottom)), lessThan(5));
        if (progress == 0) {
          expect(peakRed(Rect.fromLTRB(band.left, band.top, head - 19, band.bottom)), lessThan(5));
        } else {
          expect(peakRed(Rect.fromLTRB(band.left, band.top, head - trail - 3, band.bottom)), lessThan(5));
          final middle = redAt(head - trail * 0.5);
          expect(middle, greaterThan(15));
          expect(redAt(head - trail * 0.75), lessThan(middle * 0.6));
        }
      }
    });
  }
}
