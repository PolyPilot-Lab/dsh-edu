import 'dart:ui' as ui;

import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _boundary = ValueKey('line-reveal-boundary');

Widget _host(Widget child) => MaterialApp(
  theme: buildLightTheme(),
  home: Scaffold(
    backgroundColor: Colors.transparent,
    body: Align(
      alignment: Alignment.topLeft,
      child: RepaintBoundary(key: _boundary, child: child),
    ),
  ),
);

Future<bool> _hasAnyInkInBand(
  WidgetTester tester, {
  required double top,
  required double bottom,
}) async {
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
  final result = await tester.runAsync<bool>(() async {
    final image = await box.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final w = image.width;
    final h = image.height;
    image.dispose();
    final yStart = top.ceil().clamp(0, h - 1);
    final yEnd = bottom.floor().clamp(0, h - 1);
    for (var y = yStart; y <= yEnd; y++) {
      for (var x = 0; x < w; x++) {
        if (bytes.getUint8((y * w + x) * 4 + 3) > 8) {
          return true;
        }
      }
    }
    return false;
  });
  return result ?? false;
}

void main() {
  group('EduBoardHandwriteReveal true visual-line reveal', () {
    testWidgets('taller 24px lines never leak the top of line 2 when line 1 finishes (even with lineHeight=22)', (
      tester,
    ) async {
      // Previously, 3 lines at 15px * 1.6 = 24px (72px total) divided by lineHeight=22
      // created 4 fake 18px bands, causing line 2's top glyphs to peek out while line 1 finished.
      const text = 'Line one full sample\nLine two full sample\nLine three full sample';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 300,
            child: EduBoardHandwriteReveal(
              progress: 0.30,
              lineHeight: 22.0,
              showNib: false,
              child: Text(
                text,
                style: TextStyle(fontSize: 15, height: 1.6, color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
        boxHeightStyle: ui.BoxHeightStyle.tight,
      );
      expect(boxes.length, 3);
      final line1 = boxes[0].toRect();
      final line2 = boxes[1].toRect();
      final line3 = boxes[2].toRect();

      // Line 1 has visible ink, while lines 2 and 3 have ZERO pixels peeking through.
      expect(await _hasAnyInkInBand(tester, top: line1.top, bottom: line1.bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: line2.top, bottom: line2.bottom), isFalse);
      expect(await _hasAnyInkInBand(tester, top: line3.top, bottom: line3.bottom), isFalse);

      // Advance to near the end of line 2 (~64%): lines 1 and 2 have ink, line 3 stays completely hidden.
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 300,
            child: EduBoardHandwriteReveal(
              progress: 0.64,
              lineHeight: 22.0,
              showNib: false,
              child: Text(
                text,
                style: TextStyle(fontSize: 15, height: 1.6, color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(await _hasAnyInkInBand(tester, top: line1.top, bottom: line1.bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: line2.top, bottom: line2.bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: line3.top, bottom: line3.bottom), isFalse);
    });

    testWidgets('moving nib tracks short final line bounds without sweeping empty right margin', (tester) async {
      const text = 'A much longer first line occupying most width\nHi';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 360,
            child: EduBoardHandwriteReveal(
              progress: 0.96,
              lineHeight: 22.0,
              showNib: true,
              child: Text(
                text,
                style: TextStyle(fontSize: 15, height: 1.58, color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
        boxHeightStyle: ui.BoxHeightStyle.tight,
      );
      final line2 = boxes.last.toRect();
      final nibFinder = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is EduBoardHandwritingNibPainter,
      );
      expect(nibFinder, findsOneWidget);
      final painter = tester.widget<CustomPaint>(nibFinder).painter! as EduBoardHandwritingNibPainter;
      final tip = painter.resolveTip(tester.getSize(nibFinder));

      // Tip sits on line 2's vertical band and never flies past line 2's actual right edge.
      expect(tip.dy, inInclusiveRange(line2.top, line2.bottom));
      expect(tip.dx, lessThanOrEqualTo(line2.right + 1.0));
      expect(tip.dx, lessThan(120.0));
    });

    testWidgets('multi-paragraph MarkdownBody reveals paragraph 1 cleanly without leaking paragraph 2', (tester) async {
      const md = 'First paragraph explains the setup clearly.\n\nSecond paragraph shows the result.';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 340,
            child: EduBoardHandwriteReveal(
              progress: 0.45,
              lineHeight: 22.0,
              showNib: false,
              child: MarkdownBody(text: md, selectable: false),
            ),
          ),
        ),
      );
      await tester.pump();

      final root = tester.renderObject<RenderBox>(find.byKey(_boundary));
      final paragraphs = <RenderParagraph>[];
      void collect(RenderObject node) {
        if (node is RenderParagraph) {
          paragraphs.add(node);
          return;
        }
        node.visitChildren(collect);
      }

      root.visitChildren(collect);
      expect(paragraphs.length, greaterThanOrEqualTo(2));

      final p1Rect = MatrixUtils.transformRect(
        paragraphs.first.getTransformTo(root),
        Offset.zero & paragraphs.first.size,
      );
      final p2Rect = MatrixUtils.transformRect(
        paragraphs.last.getTransformTo(root),
        Offset.zero & paragraphs.last.size,
      );

      expect(await _hasAnyInkInBand(tester, top: p1Rect.top, bottom: p1Rect.bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: p2Rect.top, bottom: p2Rect.bottom), isFalse);
    });
  });
}
