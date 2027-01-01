// Verifies director v2 dynamic whiteboard cues (spotlight, cross, link),
// cue lifetime policies (sentence, step, sticky), and WordBoundary word/leadMs timing.

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_timeref.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EduBoardCue v2 contract', () {
    test('parses spotlight, cross, link, until lifetimes, leadMs, word, and link targets', () {
      const text = '''
讲解开始。
```dsh-board-cue
[
  {"op":"spotlight","stepId":"s1","target":"formula","until":"sentence","word":"斜率","leadMs":-120,"note":"关键式"},
  {"op":"cross","stepId":"s1","target":"formula","until":"sticky","color":"red","note":"符号写反"},
  {"op":"link","stepId":"s1","target":"formula","toStepId":"s2","toTarget":"lab","until":"step","note":"对应曲线"}
]
```
''';
      final cues = extractEduBoardCues(text);
      expect(cues, hasLength(3));

      expect(cues[0].kind, EduCueKind.spotlight);
      expect(cues[0].until, EduCueLifetime.sentence);
      expect(cues[0].word, '斜率');
      expect(cues[0].leadMs, -120);
      expect(cues[0].note, '关键式');

      expect(cues[1].kind, EduCueKind.cross);
      expect(cues[1].until, EduCueLifetime.sticky);
      expect(cues[1].color, 'red');

      expect(cues[2].kind, EduCueKind.link);
      expect(cues[2].until, EduCueLifetime.step);
      expect(cues[2].toStepId, 's2');
      expect(cues[2].toTarget, EduCueTarget.lab);
      expect(stripEduBoardCueFences(text), '讲解开始。');
    });

    test('resolveCueTimings aligns cue.word with leadMs=-120ms against EdgeWordBoundary', () {
      const cues = [
        EduBoardCue(
          id: 'sp_word',
          kind: EduCueKind.spotlight,
          stepId: 's1',
          word: '斜率',
          leadMs: -120,
          until: EduCueLifetime.sentence,
        ),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 220, text: '先看'),
        EdgeWordBoundary(offsetMs: 420, durationMs: 240, text: '斜率'),
        EdgeWordBoundary(offsetMs: 700, durationMs: 260, text: '变化'),
      ];
      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '先看斜率变化',
        boundaries: boundaries,
      );
      expect(timings, hasLength(1));
      expect(timings.first.matchedPhrase, isTrue);
      expect(timings.first.triggerMs, 300); // 420 - 120
    });

    test('EduBoardCueOverlayNotifier replaces transient sentence cues and clears sticky on clear', () {
      final notifier = EduBoardCueOverlayNotifier();
      addTearDown(notifier.dispose);

      notifier.applyCues(
        const [
          EduBoardCue(id: 'c_sticky', kind: EduCueKind.cross, stepId: 's1', until: EduCueLifetime.sticky),
          EduBoardCue(id: 'c_sent1', kind: EduCueKind.spotlight, stepId: 's1', until: EduCueLifetime.sentence),
        ],
        reducedMotion: true,
      );
      expect(notifier.cues.map((e) => e.cue.id).toList(), ['c_sticky', 'c_sent1']);

      // New sentence-lifetime cue on the same step replaces c_sent1 without touching c_sticky.
      notifier.applyCues(
        const [
          EduBoardCue(id: 'c_sent2', kind: EduCueKind.circle, stepId: 's1', until: EduCueLifetime.sentence),
        ],
        reducedMotion: true,
      );
      expect(notifier.cues.map((e) => e.cue.id).toList(), ['c_sticky', 'c_sent2']);

      // Explicit clear (e.g. before solo retest) clears all lifetimes including sticky.
      final res = notifier.applyCues(
        const [EduBoardCue(id: 'c_clear', kind: EduCueKind.clear)],
        reducedMotion: true,
      );
      expect(res.cleared, isTrue);
      expect(notifier.cues, isEmpty);
    });

    test('sticky circles survive a mark on another target even when a reply reuses the cue ID', () {
      final notifier = EduBoardCueOverlayNotifier();
      addTearDown(notifier.dispose);
      const formula = EduBoardCue(id: 'a', kind: EduCueKind.circle, stepId: 's1', until: EduCueLifetime.sticky);
      const card = EduBoardCue(id: 'b', kind: EduCueKind.circle, stepId: 's1', target: EduCueTarget.card);
      const replacement = EduBoardCue(id: 'a', kind: EduCueKind.circle, stepId: 's1', target: EduCueTarget.card);

      notifier.applyCues(const [formula], reducedMotion: true);
      notifier.applyCues(const [card], reducedMotion: true);
      expect(notifier.cues.map((s) => s.cue), [formula, card]);
      notifier.applyCues(const [replacement], reducedMotion: true);
      expect(notifier.visibleCues.map((s) => s.cue), [formula, replacement]);
      notifier.clear(immediate: true);
      expect(notifier.cues, isEmpty);
    });

    test('sticky links with the same start and ID keep distinct destinations', () {
      final notifier = EduBoardCueOverlayNotifier();
      addTearDown(notifier.dispose);
      EduBoardCue link(String step, EduCueTarget target) => EduBoardCue(
        id: 'same',
        kind: EduCueKind.link,
        stepId: 's1',
        toStepId: step,
        toTarget: target,
        until: EduCueLifetime.sticky,
      );
      final title = link('s2', EduCueTarget.title);
      final body = link('s2', EduCueTarget.body);
      final next = link('s3', EduCueTarget.body);
      for (final cue in [title, body, next]) {
        notifier.applyCues([cue], reducedMotion: true);
      }
      expect(notifier.visibleCues.map((e) => e.cue), [title, body, next]);
      final replacement = link('s2', EduCueTarget.body);
      notifier.applyCues([replacement], reducedMotion: true);
      expect(notifier.visibleCues.map((e) => e.cue), [title, next, replacement]);
    });

    testWidgets('EduBoardCanvas paints spotlight, cross, and link cues cleanly on whiteboard and chalkboard', (
      tester,
    ) async {
      const steps = [
        EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.problem,
          title: '步骤1',
          formula: 'y = x^2',
          body: '原式',
        ),
        EduBoardStep(
          id: 's2',
          columnIndex: 0,
          order: 1,
          kind: EduStepKind.derivation,
          title: '步骤2',
          formula: "y' = 2x",
          body: '求导',
        ),
      ];
      const doc = EduBoardDoc(
        id: 'board-cue-v2',
        title: 'Cue v2 渲染',
        revealStepByStep: false,
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: steps)],
        steps: steps,
      );
      final layout = EduBoardLayout.compute(doc, measuredHeights: const {});
      final ink = EduInkController();

      const cues = [
        EduTeacherCueState(
          cue: EduBoardCue(
            id: 'sp1',
            kind: EduCueKind.spotlight,
            stepId: 's1',
            target: EduCueTarget.formula,
            note: '看这里',
          ),
          resolvedStepId: 's1',
          progress: 1.0,
          opacity: 1.0,
        ),
        EduTeacherCueState(
          cue: EduBoardCue(
            id: 'cr1',
            kind: EduCueKind.cross,
            stepId: 's1',
            target: EduCueTarget.formula,
            until: EduCueLifetime.sticky,
            note: '勿漏系数',
          ),
          resolvedStepId: 's1',
          progress: 1.0,
          opacity: 1.0,
        ),
        EduTeacherCueState(
          cue: EduBoardCue(
            id: 'lk1',
            kind: EduCueKind.link,
            stepId: 's1',
            target: EduCueTarget.formula,
            toStepId: 's2',
            toTarget: EduCueTarget.formula,
            note: '求导对应',
          ),
          resolvedStepId: 's1',
          progress: 1.0,
          opacity: 1.0,
        ),
      ];

      for (final surface in const [EduBoardSurface.whiteboard, EduBoardSurface.chalkboard]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 600,
                child: EduBoardCanvas(
                  doc: doc,
                  layout: layout,
                  surface: surface,
                  camera: const EduBoardCamera(x: 40, y: 40, zoom: 1.0),
                  tool: EduBoardTool.pan,
                  ink: ink,
                  inkVersion: 0,
                  activeStepId: 's2',
                  circledStepIds: const {},
                  cardBuilder: (_, step, _) => SizedBox(width: 320, height: 140, child: Text(step.title)),
                  teacherCues: cues,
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
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });

    test('only a numbered formula moves the arrow above the tag', () {
      const cardRect = Rect.fromLTWH(0, 0, 320, 140);
      const targetRect = Rect.fromLTWH(20, 48, 238, 44);
      const tag = Rect.fromLTWH(258, 62, 50, 16);

      final formula = computeEduCueArrowGeometry(
        cardRect: cardRect,
        targetRect: targetRect,
        target: EduCueTarget.formula,
        formulaTag: tag,
      );
      final body = computeEduCueArrowGeometry(
        cardRect: cardRect,
        targetRect: targetRect,
        target: EduCueTarget.body,
        formulaTag: tag,
      );
      final unnumbered = computeEduCueArrowGeometry(
        cardRect: cardRect,
        targetRect: targetRect,
        target: EduCueTarget.formula,
      );

      expect(formula.tip.dy, lessThan(tag.top));
      expect(formula.tip.dx, lessThan(tag.left));
      expect(formula.tail.dy, lessThan(targetRect.top));
      expect(unnumbered, body);
      expect(body, (tail: const Offset(334, 46), ctrl: const Offset(340, 60), tip: const Offset(262, 70)));
    });
  });
}
