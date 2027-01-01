import 'dart:ui' as ui;

import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_title_brush.dart';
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

Future<int> _countInkPixelsInBand(
  WidgetTester tester, {
  required double top,
  required double bottom,
  double? left,
  double? right,
  int alphaThreshold = 8,
}) async {
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
  final result = await tester.runAsync<int>(() async {
    final image = await box.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final w = image.width;
    final h = image.height;
    image.dispose();
    final yStart = top.ceil().clamp(0, h - 1);
    final yEnd = bottom.floor().clamp(0, h - 1);
    final xStart = (left?.ceil() ?? 0).clamp(0, w - 1);
    final xEnd = (right?.floor() ?? (w - 1)).clamp(0, w - 1);
    var count = 0;
    for (var y = yStart; y <= yEnd; y++) {
      for (var x = xStart; x <= xEnd; x++) {
        if (bytes.getUint8((y * w + x) * 4 + 3) > alphaThreshold) {
          count++;
        }
      }
    }
    return count;
  });
  return result ?? 0;
}

Future<bool> _hasAnyInkInBand(
  WidgetTester tester, {
  required double top,
  required double bottom,
  double? left,
  double? right,
}) async => (await _countInkPixelsInBand(tester, top: top, bottom: bottom, left: left, right: right)) > 0;

/// Independently locates the first laid-out [RenderParagraph] matching [needle]
/// inside `_boundary` and returns its tight glyph bounding rect in boundary coordinates.
Rect _findParagraphRect(WidgetTester tester, String needle) {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
  Rect? found;
  void visit(RenderObject node) {
    if (found != null) return;
    if (node is RenderParagraph) {
      final plain = node.text.toPlainText(includeSemanticsLabels: false);
      final idx = plain.indexOf(needle);
      if (idx >= 0) {
        final boxes = node.getBoxesForSelection(
          TextSelection(baseOffset: idx, extentOffset: idx + needle.length),
          boxHeightStyle: ui.BoxHeightStyle.tight,
        );
        if (boxes.isNotEmpty) {
          final transform = node.getTransformTo(boundary);
          var rect = MatrixUtils.transformRect(transform, boxes.first.toRect());
          for (var i = 1; i < boxes.length; i++) {
            rect = rect.expandToInclude(MatrixUtils.transformRect(transform, boxes[i].toRect()));
          }
          found = rect;
          return;
        }
      }
    }
    node.visitChildren(visit);
  }

  visit(boundary);
  expect(found, isNotNull, reason: 'Expected laid-out RenderParagraph containing "$needle"');
  return found!;
}

void main() {
  group('EduBoardHandwriteReveal true visual-line reveal', () {
    testWidgets('real bundled EduHandCn/EduHandLatin Chinese+Latin 3-line text never leaks next line across full sweep', (
      tester,
    ) async {
      // Uses the real bundled LxgwWenKai-Medium-Subset (EduHandCn) & Caveat (EduHandLatin)
      // fonts at the exact EduBoardCard body style (15px * 1.58 = 23.7px > lineHeight 22.0).
      const text = '第一步先写出函数 f(x)=x² 的差商形式，\n第二步化简分子并消去增量 Δx，\n第三步令 Δx→0 得到切线斜率 2x。';
      final handStyle = AppType.boardHandStyle(
        size: 15.0,
        weight: FontWeight.w500,
        height: 1.58,
        color: Colors.black,
      );

      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 340,
            child: EduBoardHandwriteReveal(
              progress: 0.30,
              lineHeight: 22.0,
              showNib: false,
              child: Text(text, style: handStyle),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final bands = clipper.resolvedBands;
      expect(bands, hasLength(3));

      // Verify line 1 writes cleanly with ZERO pixels peeking into line 2 or line 3
      // across early, mid, and end-of-line-1 progress samples.
      for (final p in [0.10, 0.22, 0.31]) {
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: 340,
              child: EduBoardHandwriteReveal(
                progress: p,
                lineHeight: 22.0,
                showNib: false,
                child: Text(text, style: handStyle),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(await _hasAnyInkInBand(tester, top: bands[0].top, bottom: bands[0].bottom), isTrue, reason: 'p=$p line1');
        expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isFalse, reason: 'p=$p line2');
        expect(await _hasAnyInkInBand(tester, top: bands[2].top, bottom: bands[2].bottom), isFalse, reason: 'p=$p line3');
      }

      // Advance to near end of line 2: lines 1 & 2 visible, line 3 still ZERO pixels.
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 340,
            child: EduBoardHandwriteReveal(
              progress: 0.62,
              lineHeight: 22.0,
              showNib: false,
              child: Text(text, style: handStyle),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(await _hasAnyInkInBand(tester, top: bands[0].top, bottom: bands[0].bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: bands[2].top, bottom: bands[2].bottom), isFalse);
    });

    testWidgets('MarkdownBody with tall inline LaTeX fraction keeps adjacent lines distinct and leak-free', (
      tester,
    ) async {
      const md = r'第一步计算导数 $\frac{dy}{dx} = 2x$ 并记录结果，接下来在第二行继续把切点坐标代入公式。';
      final handTheme = buildLightTheme().copyWith(
        textTheme: buildLightTheme().textTheme.copyWith(
          bodyMedium: AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: handTheme,
          home: Scaffold(
            backgroundColor: Colors.transparent,
            body: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: _boundary,
                child: const SizedBox(
                  width: 240,
                  child: EduBoardHandwriteReveal(
                    progress: 0.25,
                    lineHeight: 22.0,
                    showNib: false,
                    child: MarkdownBody(text: md, selectable: false),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final bands = clipper.resolvedBands;
      // Tall inline fraction must NOT cause line 1 and line 2 of the same paragraph to merge.
      expect(bands.length, greaterThanOrEqualTo(2));
      expect(await _hasAnyInkInBand(tester, top: bands[0].top, bottom: bands[0].bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isFalse);
    });

    testWidgets('MarkdownBody display math block stays one atomic reveal band without horizontal fraction slicing', (
      tester,
    ) async {
      const md = '先写出分式：\n\n\$\$\n\\frac{x^2 + 1}{x - 1}\n\$\$\n\n再化简结果。';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 300,
            child: EduBoardHandwriteReveal(
              progress: 0.50,
              lineHeight: 22.0,
              showNib: false,
              child: MarkdownBody(text: md, selectable: false),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      // Exactly 3 bands: intro line, single intact display-math block, outro line.
      expect(clipper.resolvedBands, hasLength(3));
      expect(clipper.resolvedBands[1].height, greaterThan(28.0));
    });

    testWidgets('moving nib tracks short final line bounds without sweeping empty right margin', (tester) async {
      const text = '第一行是一句较长的中文手写板书用于占满整行宽度\n短尾';
      final handStyle = AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black);
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 360,
            child: EduBoardHandwriteReveal(
              progress: 0.96,
              lineHeight: 22.0,
              showNib: true,
              child: Text(text, style: handStyle),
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
      const md = '第一段给出定义与前置条件。\n\n第二段推导出最终结论。';
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 340,
            child: EduBoardHandwriteReveal(
              progress: 0.42,
              lineHeight: 22.0,
              showNib: false,
              child: MarkdownBody(text: md, selectable: false),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final bands = clipper.resolvedBands;
      expect(bands, hasLength(2));
      expect(await _hasAnyInkInBand(tester, top: bands[0].top, bottom: bands[0].bottom), isTrue);
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isFalse);
    });

    testWidgets('180px nested Markdown list decomposes sub-list WidgetSpan lines without simultaneous leak', (
      tester,
    ) async {
      const md = '- 外层第一条说明内容较长会在窄列折行\n  - 内层子条目一在窄宽度下同样自动折成多行\n  - 内层子条目二继续展示结论';
      final handStyle = AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black);
      final handTheme = buildLightTheme().copyWith(
        textTheme: buildLightTheme().textTheme.copyWith(
          bodyLarge: handStyle,
          bodyMedium: handStyle,
        ),
      );

      Widget buildNested(double p) => MaterialApp(
        theme: handTheme,
        home: Scaffold(
          backgroundColor: Colors.transparent,
          body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: _boundary,
              child: SizedBox(
                width: 180,
                child: EduBoardHandwriteReveal(
                  progress: p,
                  lineHeight: 22.0,
                  showNib: false,
                  child: const MarkdownBody(text: md, selectable: false),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildNested(0.14));
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final bands = clipper.resolvedBands;

      // Outer item + nested sub-items at 180px must decompose into at least 5 distinct visual lines.
      expect(bands.length, greaterThanOrEqualTo(5));
      expect(await _hasAnyInkInBand(tester, top: bands.first.top, bottom: bands.first.bottom), isTrue);

      // Independently measure inner nested sub-item 2 from its own RenderParagraph.
      final subItem2Rect = _findParagraphRect(tester, '内层子条目二继续展示结论');
      expect(
        await _countInkPixelsInBand(
          tester,
          top: subItem2Rect.top,
          bottom: subItem2Rect.bottom,
          left: subItem2Rect.left,
          right: subItem2Rect.right,
        ),
        0,
        reason: 'p=0.14 must not leak nested sub-item 2',
      );

      // At p=0.58 we are mid-way through nested sub-item 1; sub-item 2 must STILL have ZERO ink!
      await tester.pumpWidget(buildNested(0.58));
      await tester.pump();
      final subItem1Rect = _findParagraphRect(tester, '内层子条目一');
      expect(
        await _hasAnyInkInBand(
          tester,
          top: subItem1Rect.top,
          bottom: subItem1Rect.bottom,
          left: subItem1Rect.left,
          right: subItem1Rect.right,
        ),
        isTrue,
        reason: 'p=0.58 should already be writing nested sub-item 1',
      );
      expect(
        await _countInkPixelsInBand(
          tester,
          top: subItem2Rect.top,
          bottom: subItem2Rect.bottom,
          left: subItem2Rect.left,
          right: subItem2Rect.right,
        ),
        0,
        reason: 'p=0.58 must keep nested sub-item 2 at zero ink (no WidgetSpan simultaneous reveal)',
      );
    });

    testWidgets('same-size text swap [30,240] -> [240,30] at constant progress=0.5 updates clip and nib on frame 1', (
      tester,
    ) async {
      final swapped = ValueNotifier<bool>(false);
      addTearDown(swapped.dispose);
      const style = TextStyle(fontSize: 16, height: 1.5, color: Colors.black);

      Widget buildLineBox(bool wideFirst) => SizedBox(
        width: 240,
        height: 56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: wideFirst ? 240 : 30,
              height: 24,
              child: Text(wideFirst ? 'WWWWWWWWWWWWWW' : 'W', maxLines: 1, softWrap: false, style: style),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: wideFirst ? 30 : 240,
              height: 24,
              child: Text(wideFirst ? 'W' : 'WWWWWWWWWWWWWW', maxLines: 1, softWrap: false, style: style),
            ),
          ],
        ),
      );

      // Even when only an inner ValueListenableBuilder mutates (same size, same progress=0.5),
      // RenderClipPath and NibPainter must share the new geometry on the VERY FIRST frame!
      await tester.pumpWidget(
        _host(
          EduBoardHandwriteReveal(
            progress: 0.5,
            lineHeight: 22.0,
            showNib: true,
            child: ValueListenableBuilder<bool>(
              valueListenable: swapped,
              builder: (_, wideFirst, _) => buildLineBox(wideFirst),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final nibFinder = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is EduBoardHandwritingNibPainter,
      );

      var clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      var bands = clipper.resolvedBands;
      expect(bands, hasLength(2));
      expect(bands[0].width, lessThan(60.0));
      expect(bands[1].width, greaterThan(160.0));
      // Before swap ([30, 240] at p=0.5): line 1 done, line 2 already partially painted.
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isTrue);

      // Swap to [240, 30] at the exact same progress=0.5 and exact same Size(240, 56).
      // Pump ONLY ONE frame and check clip pixels + nib immediately (no stale frame!).
      swapped.value = true;
      await tester.pump();

      clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      bands = clipper.resolvedBands;
      expect(bands, hasLength(2));
      expect(bands[0].width, greaterThan(160.0));
      expect(bands[1].width, lessThan(60.0));

      final nibPainter = tester.widget<CustomPaint>(nibFinder).painter! as EduBoardHandwritingNibPainter;
      final tip = nibPainter.resolveTip(tester.getSize(nibFinder));
      // At p=0.5 on [240, 30], both clip and nib must be on line 1 (x > 90), with ZERO ink on line 2!
      expect(tip.dy, inInclusiveRange(bands[0].top, bands[0].bottom));
      expect(tip.dx, greaterThan(90.0));
      expect(
        await _hasAnyInkInBand(tester, top: bands[0].top, bottom: bands[0].bottom, left: 60, right: tip.dx - 16),
        isTrue,
      );
      expect(
        await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom, left: 0, right: 60),
        isFalse,
      );
    });

    testWidgets('side-by-side tall formula and 3-line paragraph keep all 3 lines distinct and leak-free', (
      tester,
    ) async {
      final handStyle = AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black);
      const threeLines = '第一行介绍几何意义\n第二行推导导数公式\n第三行代入切点验证';

      Widget sideBySide(double p) => _host(
        SizedBox(
          width: 320,
          child: EduBoardHandwriteReveal(
            progress: p,
            lineHeight: 22.0,
            showNib: false,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                MetaData(
                  metaData: #dshRevealAtomic,
                  child: Container(width: 72, height: 68, color: Colors.black),
                ),
                const SizedBox(width: 14),
                Expanded(child: Text(threeLines, style: handStyle)),
              ],
            ),
          ),
        ),
      );

      await tester.pumpWidget(sideBySide(0.18));
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      final bands = clipper.resolvedBands;

      // Tall left atomic block (1) + 3 distinct right paragraph lines (3) = 4 bands (NOT merged into 1!).
      expect(bands, hasLength(4));
      final rightBands = [
        for (final b in bands)
          if (b.left >= 80.0) b,
      ]..sort((a, b) => a.top.compareTo(b.top));
      expect(rightBands, hasLength(3));

      // Early progress (sweeping first right line / tall block): right lines 2 and 3 must have ZERO ink!
      expect(
        await _hasAnyInkInBand(
          tester,
          top: rightBands[1].top,
          bottom: rightBands[1].bottom,
          left: rightBands[1].left,
          right: rightBands[1].right,
        ),
        isFalse,
      );
      expect(
        await _hasAnyInkInBand(
          tester,
          top: rightBands[2].top,
          bottom: rightBands[2].bottom,
          left: rightBands[2].left,
          right: rightBands[2].right,
        ),
        isFalse,
      );

      // Mid progress (right line 1 visible): line 1 has ink while line 3 STILL has ZERO ink.
      await tester.pumpWidget(sideBySide(0.50));
      await tester.pump();
      expect(
        await _hasAnyInkInBand(
          tester,
          top: rightBands[0].top,
          bottom: rightBands[0].bottom,
          left: rightBands[0].left,
          right: rightBands[0].right,
        ),
        isTrue,
      );
      expect(
        await _hasAnyInkInBand(
          tester,
          top: rightBands[2].top,
          bottom: rightBands[2].bottom,
          left: rightBands[2].left,
          right: rightBands[2].right,
        ),
        isFalse,
      );
    });

    testWidgets('side-by-side tall formula and 3 independent Text widgets keep all 4 bands distinct', (tester) async {
      final handStyle = AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black);
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 320,
            child: EduBoardHandwriteReveal(
              progress: 0.18,
              lineHeight: 22.0,
              showNib: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  MetaData(
                    metaData: #dshRevealAtomic,
                    child: Container(width: 72, height: 68, color: Colors.black),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('第一行独立文本', style: handStyle),
                        Text('第二行独立文本', style: handStyle),
                        Text('第三行独立文本', style: handStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      expect(clipper.resolvedBands, hasLength(4));

      final line2 = _findParagraphRect(tester, '第二行独立文本');
      final line3 = _findParagraphRect(tester, '第三行独立文本');
      expect(await _countInkPixelsInBand(tester, top: line2.top, bottom: line2.bottom, left: line2.left, right: line2.right), 0);
      expect(await _countInkPixelsInBand(tester, top: line3.top, bottom: line3.bottom, left: line3.left, right: line3.right), 0);
    });

    testWidgets('same-size text swap inside nested loose RepaintBoundary updates clip and nib on frame 1', (
      tester,
    ) async {
      final swapped = ValueNotifier<bool>(false);
      addTearDown(swapped.dispose);
      const style = TextStyle(fontSize: 16, height: 1.5, color: Colors.black);

      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 240,
            child: EduBoardHandwriteReveal(
              progress: 0.5,
              lineHeight: 22.0,
              showNib: true,
              child: RepaintBoundary(
                child: ValueListenableBuilder<bool>(
                  valueListenable: swapped,
                  builder: (_, wideFirst, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(wideFirst ? 'WWWWWWWWWWWWWW' : 'W', maxLines: 1, softWrap: false, style: style),
                      const SizedBox(height: 6),
                      Text(wideFirst ? 'W' : 'WWWWWWWWWWWWWW', maxLines: 1, softWrap: false, style: style),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final nibFinder = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is EduBoardHandwritingNibPainter,
      );
      var bands = (tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper).resolvedBands;
      expect(bands, hasLength(2));
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom), isTrue);

      swapped.value = true;
      await tester.pump();

      bands = (tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper).resolvedBands;
      final tip = (tester.widget<CustomPaint>(nibFinder).painter! as EduBoardHandwritingNibPainter).resolveTip(
        tester.getSize(nibFinder),
      );
      expect(tip.dy, inInclusiveRange(bands[0].top, bands[0].bottom));
      expect(tip.dx, greaterThan(90.0));
      expect(await _hasAnyInkInBand(tester, top: bands[1].top, bottom: bands[1].bottom, left: 0, right: 60), isFalse);
    });

    testWidgets('MarkdownBody table later in document never leaks preceding paragraph below centered display math', (
      tester,
    ) async {
      const md =
          '\$\$\n\\frac{x^2+1}{x-1}\n\$\$\n下一段\n| 公式 | 说明 |\n| --- | --- |\n'
          '| \$\\frac{\\frac{a}{b}}{\\frac{c}{d}}\$ | 这是一段关于公式的中文文字用于自动折行这是一段关于公式的中文文字用于自动折行 |';
      final handStyle = AppType.boardHandStyle(size: 15.0, height: 1.58, color: Colors.black);
      final themes = [
        buildLightTheme(),
        buildLightTheme().copyWith(
          textTheme: buildLightTheme().textTheme.copyWith(bodyLarge: handStyle, bodyMedium: handStyle),
        ),
      ];

      for (final theme in themes) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              backgroundColor: Colors.transparent,
              body: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  key: _boundary,
                  child: const SizedBox(
                    width: 350,
                    child: EduBoardHandwriteReveal(
                      progress: 0.03,
                      lineHeight: 22.0,
                      showNib: false,
                      child: MarkdownBody(text: md, selectable: false),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final nextParaRect = _findParagraphRect(tester, '下一段');
        final leakedPixels = await _countInkPixelsInBand(
          tester,
          top: nextParaRect.top,
          bottom: nextParaRect.bottom,
          left: nextParaRect.left,
          right: nextParaRect.right,
        );
        expect(leakedPixels, 0, reason: 'Centered formula above table must never leak into "下一段"');
      }
    });

    testWidgets('singleLine and side-by-side column entry keep soft feather alpha at tip (no hard start edge)', (
      tester,
    ) async {
      // 1. Ordinary singleLine solid block (100px wide) at progress=0.05 (tipX=5px).
      await tester.pumpWidget(
        _host(
          const EduBoardHandwriteReveal(
            progress: 0.05,
            singleLine: true,
            showNib: false,
            child: SizedBox(width: 100, height: 44, child: ColoredBox(color: Colors.black)),
          ),
        ),
      );
      await tester.pump();
      final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
      final tipAlpha = await tester.runAsync<int>(() async {
        final image = await box.toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final a = bytes.getUint8((22 * image.width + 4) * 4 + 3);
        image.dispose();
        return a;
      });
      // Soft 14px feather must fade near-transparent at x=4 (~9), NOT hard-clipped (~100).
      expect(tipAlpha, lessThan(20));

      // 2. Side-by-side column 2 early entry: fades softly without erasing completed column 1.
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 240,
            child: EduBoardHandwriteReveal(
              progress: 0.56,
              lineHeight: 22.0,
              showNib: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  MetaData(
                    metaData: #dshRevealAtomic,
                    child: Container(width: 80, height: 64, color: Colors.black),
                  ),
                  const SizedBox(width: 16),
                  const Expanded(
                    child: Text(
                      '第一行内容展示\n第二行内容展示\n第三行内容展示',
                      style: TextStyle(fontSize: 15, height: 1.5, color: Colors.black),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // Left column (completed) must remain completely opaque (alpha == 255) near its right edge.
      final leftBox = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
      final leftAlpha = await tester.runAsync<int>(() async {
        final image = await leftBox.toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final a = bytes.getUint8((32 * image.width + 76) * 4 + 3);
        image.dispose();
        return a;
      });
      expect(leftAlpha, 255);
    });

    testWidgets('progress updates perform zero redundant visual-line extractions for fixed or unchanged child', (
      tester,
    ) async {
      const fixedChild = Text(
        '第一行手写正文用于验证缓存\n第二行手写正文用于验证缓存\n第三行手写正文用于验证缓存\n第四行手写正文用于验证缓存',
        style: TextStyle(fontSize: 15, height: 1.5, color: Colors.black),
      );

      debugEduRevealExtractCount = 0;
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 300,
            child: EduBoardHandwriteReveal(progress: 0.10, showNib: true, child: fixedChild),
          ),
        ),
      );
      await tester.pump();
      final afterMount = debugEduRevealExtractCount;
      expect(afterMount, 1);

      // 10 progress ticks with identical child -> ZERO re-extractions.
      for (var i = 1; i <= 10; i++) {
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: 300,
              child: EduBoardHandwriteReveal(progress: 0.10 + i * 0.08, showNib: true, child: fixedChild),
            ),
          ),
        );
        await tester.pump();
      }
      expect(debugEduRevealExtractCount, afterMount);

      // 10 more progress ticks with freshly-instantiated non-const Text holding identical content -> STILL ZERO re-extractions.
      for (var i = 1; i <= 10; i++) {
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: 300,
              child: EduBoardHandwriteReveal(
                progress: 0.15 + i * 0.07,
                showNib: true,
                child: Text(
                  '第一行手写正文用于验证缓存\n第二行手写正文用于验证缓存\n第三行手写正文用于验证缓存\n第四行手写正文用于验证缓存',
                  style: TextStyle(fontSize: 15, height: 1.5, color: Colors.black.withValues(alpha: 1.0)),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }
      expect(debugEduRevealExtractCount, afterMount);
    });

    testWidgets('3-column layout with tall center formula prevents cross-column merge and keeps both lower rows at 0', (
      tester,
    ) async {
      // Exact 200x50 3-column counterexample:
      // Left col (x 0..60): row1 y 0..20, row2 y 30..50
      // Center tall formula (x 80..120): y 0..50
      // Right col (x 140..200): row1 y 0..20, row2 y 30..50
      Widget buildThreeCol(double p) => _host(
        SizedBox(
          width: 200,
          height: 50,
          child: EduBoardHandwriteReveal(
            progress: p,
            lineHeight: 20.0,
            showNib: false,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  width: 60,
                  height: 20,
                  child: MetaData(metaData: #dshRevealAtomic, child: const ColoredBox(color: Colors.black)),
                ),
                Positioned(
                  left: 0,
                  top: 30,
                  width: 60,
                  height: 20,
                  child: MetaData(metaData: #dshRevealAtomic, child: const ColoredBox(color: Colors.black)),
                ),
                Positioned(
                  left: 80,
                  top: 0,
                  width: 40,
                  height: 50,
                  child: MetaData(metaData: #dshRevealAtomic, child: const ColoredBox(color: Colors.black)),
                ),
                Positioned(
                  left: 140,
                  top: 0,
                  width: 60,
                  height: 20,
                  child: MetaData(metaData: #dshRevealAtomic, child: const ColoredBox(color: Colors.black)),
                ),
                Positioned(
                  left: 140,
                  top: 30,
                  width: 60,
                  height: 20,
                  child: MetaData(metaData: #dshRevealAtomic, child: const ColoredBox(color: Colors.black)),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildThreeCol(0.5));
      await tester.pump();

      final clipFinder = find.descendant(of: find.byType(EduBoardHandwriteReveal), matching: find.byType(ClipPath));
      final clipper = tester.widget<ClipPath>(clipFinder).clipper! as EduBoardHandwritingClipper;
      // All 5 blocks must remain distinct (L1 and R1 must NOT merge across center tall formula M).
      expect(clipper.resolvedBands, hasLength(5));

      // At progress=0.5 (L1 + M done, R1 active): BOTH lower rows (left y 30..50 & right y 30..50) MUST have 0 ink!
      expect(await _countInkPixelsInBand(tester, top: 30, bottom: 50, left: 0, right: 60), 0);
      expect(await _countInkPixelsInBand(tester, top: 30, bottom: 50, left: 140, right: 200), 0);
      // Center tall formula and top-left block are visible.
      expect(await _countInkPixelsInBand(tester, top: 0, bottom: 20, left: 0, right: 60), greaterThan(0));
      expect(await _countInkPixelsInBand(tester, top: 0, bottom: 50, left: 80, right: 120), greaterThan(0));
    });

    testWidgets('EduBoardTitleBrush animated title sweeps cause zero redundant band extractions', (tester) async {
      final style = AppType.boardHandStyle(size: 16.5, weight: FontWeight.w700, height: 1.38, color: Colors.black);
      Widget buildTitle(double p) => _host(
        SizedBox(
          width: 280,
          child: EduBoardHandwriteReveal(
            progress: p,
            lineHeight: 22.0,
            showNib: true,
            child: EduBoardTitleBrush(
              progress: (p * 1.35).clamp(0.0, 1.0),
              color: const Color(0xFFFFD95A),
              child: Text('第一步：写出导函数定义', maxLines: 2, overflow: TextOverflow.ellipsis, style: style),
            ),
          ),
        ),
      );

      debugEduRevealExtractCount = 0;
      await tester.pumpWidget(buildTitle(0.10));
      await tester.pump();
      final afterMount = debugEduRevealExtractCount;
      expect(afterMount, 1);

      for (var i = 1; i <= 10; i++) {
        await tester.pumpWidget(buildTitle(0.10 + i * 0.08));
        await tester.pump();
      }
      expect(debugEduRevealExtractCount, afterMount);
    });
  });
}
