import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EduBoardCard tight centered formula reveal', () {
    testWidgets('short non-stroke-font formula reveal box hugs formula width and stays centered', (tester) async {
      // Formula with \frac bypasses single-line stroke font and uses EduBoardHandwriteReveal.
      const step = EduBoardStep(
        id: 's-frac',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '分式',
        formula: r'\frac{1}{2}',
        body: '',
      );
      Map<EduCueTarget, Rect> measuredAnchors = const {};

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 560,
                child: EduBoardCard(
                  step: step,
                  active: true,
                  readingPhase: ReadAloudPhase.idle,
                  surface: EduBoardSurface.whiteboard,
                  // Slice layout: title=0.18, formula=0.34 -> wp=0.65 lands mid-formula reveal.
                  writeProgress: 0.65,
                  writingActive: true,
                  onSelect: () {},
                  onReadStep: () {},
                  onAnchorsMeasured: (anchors) => measuredAnchors = anchors,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);

      final singleLineReveals = find.byWidgetPredicate(
        (w) => w is EduBoardHandwriteReveal && w.singleLine,
      );
      expect(singleLineReveals, findsOneWidget);

      final cardRect = tester.getRect(find.byType(EduBoardCard));
      final revealRect = tester.getRect(singleLineReveals);

      // Reveal box should tightly wrap the short fraction rather than spanning the full 560dp card.
      expect(revealRect.width, greaterThan(16.0));
      expect(revealRect.width, lessThan(cardRect.width * 0.45));
      // Centered horizontally inside the formula zone (not pinned to left or right edge).
      expect(revealRect.left, greaterThan(cardRect.left + 80.0));
      expect(revealRect.right, lessThan(cardRect.right - 80.0));

      // Measured cue anchor for formula should match the same tight rect (no empty-space halo).
      final formulaAnchor = measuredAnchors[EduCueTarget.formula];
      expect(formulaAnchor, isNotNull);
      expect(formulaAnchor!.width, closeTo(revealRect.width, 1.0));
    });

    testWidgets('wide complex formula still scales down cleanly without overflow inside tight reveal', (tester) async {
      const step = EduBoardStep(
        id: 's-wide',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '展开式',
        formula: r'\int_0^1 \frac{x^4 + 3x^3 + 2x^2 + 5x + 7}{\sqrt{x^2 + 4x + 9}}\,dx = \sum_{n=0}^{\infty} \frac{a_n}{n!}',
        body: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 340,
                child: EduBoardCard(
                  step: step,
                  active: true,
                  readingPhase: ReadAloudPhase.idle,
                  surface: EduBoardSurface.chalkboard,
                  writeProgress: 0.70,
                  writingActive: true,
                  onSelect: () {},
                  onReadStep: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      final singleLineReveals = find.byWidgetPredicate(
        (w) => w is EduBoardHandwriteReveal && w.singleLine,
      );
      expect(singleLineReveals, findsOneWidget);
      final cardRect = tester.getRect(find.byType(EduBoardCard));
      final revealRect = tester.getRect(singleLineReveals);
      expect(revealRect.width, lessThanOrEqualTo(cardRect.width));
    });
  });
}
