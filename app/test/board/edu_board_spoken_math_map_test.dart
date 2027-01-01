import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:flutter_test/flutter_test.dart';

/// Verifies core bidirectional offset invariants for every [SpokenMathMap].
void expectValidSpokenMathMap(SpokenMathMap map) {
  expect(map.spoken, cleanSpokenMathForTts(map.written));

  var prevW = 0;
  var prevS = 0;
  for (final seg in map.segments) {
    expect(seg.writtenStart, greaterThanOrEqualTo(prevW));
    expect(seg.writtenEnd, greaterThanOrEqualTo(seg.writtenStart));
    expect(seg.writtenEnd, lessThanOrEqualTo(map.written.length));
    expect(seg.spokenStart, greaterThanOrEqualTo(prevS));
    expect(seg.spokenEnd, greaterThanOrEqualTo(seg.spokenStart));
    expect(seg.spokenEnd, lessThanOrEqualTo(map.spoken.length));

    // Gap before this segment must copy 1:1 verbatim.
    expect(map.written.substring(prevW, seg.writtenStart), map.spoken.substring(prevS, seg.spokenStart));
    // Each segment records a genuine rewrite.
    expect(
      map.written.substring(seg.writtenStart, seg.writtenEnd),
      isNot(map.spoken.substring(seg.spokenStart, seg.spokenEnd)),
    );
    prevW = seg.writtenEnd;
    prevS = seg.spokenEnd;
  }
  expect(map.written.substring(prevW), map.spoken.substring(prevS));

  // Both offset directions must be monotonically non-decreasing.
  for (final isEnd in const [false, true]) {
    var lastSpoken = 0;
    for (var w = 0; w <= map.written.length; w++) {
      final s = map.toSpokenOffset(w, end: isEnd);
      expect(s, inInclusiveRange(lastSpoken, map.spoken.length));
      lastSpoken = s;
    }
    var lastWritten = 0;
    for (var s = 0; s <= map.spoken.length; s++) {
      final w = map.toWrittenOffset(s, end: isEnd);
      expect(w, inInclusiveRange(lastWritten, map.written.length));
      lastWritten = w;
    }
  }
}

void main() {
  group('cleanSpokenMathWithMap', () {
    test('handles empty, plain prose, and delimiter-only inputs cleanly', () {
      final empty = cleanSpokenMathWithMap('');
      expectValidSpokenMathMap(empty);
      expect(empty.spoken, '');
      expect(empty.segments, isEmpty);
      expect(empty.writtenRangeToSpoken(0, 0), (start: 0, end: 0));
      expect(empty.spokenRangeToWritten(0, 0), (start: 0, end: 0));

      final plain = cleanSpokenMathWithMap('这里要注意负号变化。');
      expectValidSpokenMathMap(plain);
      expect(plain.spoken, '这里要注意负号变化。');
      expect(plain.segments, isEmpty);
      expect(plain.writtenRangeToSpoken(4, 6), (start: 4, end: 6));
      expect(plain.spokenRangeToWritten(4, 6), (start: 4, end: 6));

      final stripped = cleanSpokenMathWithMap(r'  $$  ');
      expectValidSpokenMathMap(stripped);
      expect(stripped.spoken, '');
      expect(stripped.writtenRangeToSpoken(0, 6), (start: 0, end: 0));
    });

    test('maps Chinese + LaTeX mixed sentence bidirectionally with exact ranges', () {
      const written =
          r"看 $\int_0^2 3x^2 dx = x^3|_0^2 = 8$，再算 $\frac{a}{b}$ 和 $f'(x)$ 与 \begin{pmatrix}1&0\\0&1\end{pmatrix}。";
      final map = cleanSpokenMathWithMap(written);
      expectValidSpokenMathMap(map);

      expect(map.spoken, '看 从0到2积分 3x的平方 dx = x的三次方代入0到2 = 8，再算 a除以b 和 f撇x 与 矩阵。');

      void expectPair(String wSub, String sSub) {
        final wStart = written.indexOf(wSub);
        expect(wStart, greaterThanOrEqualTo(0), reason: 'missing written "$wSub"');
        final sRange = map.writtenRangeToSpoken(wStart, wStart + wSub.length);
        expect(map.spoken.substring(sRange.start, sRange.end), sSub, reason: 'w->s for "$wSub"');

        final sStart = map.spoken.indexOf(sSub);
        expect(sStart, greaterThanOrEqualTo(0), reason: 'missing spoken "$sSub"');
        final wRange = map.spokenRangeToWritten(sStart, sStart + sSub.length);
        expect(map.written.substring(wRange.start, wRange.end), wSub, reason: 's->w for "$sSub"');
      }

      expectPair(r'\int_0^2', '从0到2积分');
      expectPair('3x^2', '3x的平方');
      expectPair('x^3', 'x的三次方');
      expectPair('|_0^2', '代入0到2');
      expectPair('再算', '再算');
      expectPair(r'\frac{a}{b}', 'a除以b');
      expectPair("f'(x)", 'f撇x');
      expectPair(r'\begin{pmatrix}1&0\\0&1\end{pmatrix}', '矩阵');
    });

    test('maps fractions, powers, subscripts, derivatives, roots, and Greek letters', () {
      const written =
          r"当 $\alpha + \beta = \pi$ 时，$\frac{\alpha^2}{\beta} + \sqrt{x_0^2} = f'(1) + \sin\theta + x^{n+1} + y^k$。";
      final map = cleanSpokenMathWithMap(written);
      expectValidSpokenMathMap(map);

      expect(map.spoken, '当 阿尔法 + 贝塔 = 派 时，阿尔法的平方除以贝塔 + 根号x0的平方 = f撇1 + 正弦西塔 + x的n+1次方 + y的k次方。');

      // Greek letters round-trip individually.
      for (final (wTok, sTok) in const [
        (r'\alpha', '阿尔法'),
        (r'\beta', '贝塔'),
        (r'\pi', '派'),
        (r'\sin', '正弦'),
        (r'\theta', '西塔'),
        ("f'(1)", 'f撇1'),
        (r'\frac{\alpha^2}{\beta}', '阿尔法的平方除以贝塔'),
        (r'\sqrt{x_0^2}', '根号x0的平方'),
        ('x^{n+1}', 'x的n+1次方'),
        ('y^k', 'y的k次方'),
      ]) {
        final wIdx = written.indexOf(wTok);
        final toSpoken = map.writtenRangeToSpoken(wIdx, wIdx + wTok.length);
        expect(map.spoken.substring(toSpoken.start, toSpoken.end), sTok);

        final sIdx = map.spoken.indexOf(sTok);
        final toWritten = map.spokenRangeToWritten(sIdx, sIdx + sTok.length);
        expect(map.written.substring(toWritten.start, toWritten.end), wTok);
      }

      // Nested fractions map cleanly across both passes.
      final nested = cleanSpokenMathWithMap(r'算 \frac{\frac{1}{2}}{x^2} 即可');
      expectValidSpokenMathMap(nested);
      expect(nested.spoken, '算 1除以2除以x的平方 即可');
      final fStart = nested.written.indexOf(r'\frac');
      final fEnd = nested.written.lastIndexOf('}') + 1;
      final nestedRange = nested.writtenRangeToSpoken(fStart, fEnd);
      expect(nested.spoken.substring(nestedRange.start, nestedRange.end), '1除以2除以x的平方');
      final back = nested.spokenRangeToWritten(nestedRange.start, nestedRange.end);
      expect(nested.written.substring(back.start, back.end), r'\frac{\frac{1}{2}}{x^2}');
    });

    test('preserves interior prose inside Markdown bold, \\text{}, and trimmed whitespace', () {
      const written = r'  **注意负号**，\text{当 } $x^2 > 0$  ';
      final map = cleanSpokenMathWithMap(written);
      expectValidSpokenMathMap(map);
      expect(map.spoken, '注意负号，当 x的平方 > 0');

      final boldStart = written.indexOf('注意负号');
      final boldSpoken = map.writtenRangeToSpoken(boldStart, boldStart + 4);
      expect(boldSpoken, (start: 0, end: 4));
      expect(map.spokenRangeToWritten(0, 4), (start: boldStart, end: boldStart + 4));

      final xStart = written.indexOf('x^2');
      final xSpoken = map.writtenRangeToSpoken(xStart, xStart + 3);
      expect(map.spoken.substring(xSpoken.start, xSpoken.end), 'x的平方');
      expect(map.spokenRangeToWritten(xSpoken.start, xSpoken.end), (start: xStart, end: xStart + 3));
    });

    test('tracks repeated occurrences at distinct offsets and spreads intra-segment offsets proportionally', () {
      const written = r'先看 $x^2$，再把 $x^2$ 求导，最后核对 $x^2$。';
      final map = cleanSpokenMathWithMap(written);
      expectValidSpokenMathMap(map);
      expect(map.spoken, '先看 x的平方，再把 x的平方 求导，最后核对 x的平方。');

      final wStarts = <int>[];
      var from = 0;
      while (true) {
        final idx = written.indexOf('x^2', from);
        if (idx < 0) break;
        wStarts.add(idx);
        from = idx + 3;
      }
      expect(wStarts, hasLength(3));

      final sRanges = [for (final w in wStarts) map.writtenRangeToSpoken(w, w + 3)];
      expect(sRanges.map((r) => map.spoken.substring(r.start, r.end)).toList(), ['x的平方', 'x的平方', 'x的平方']);
      expect(sRanges[0].end, lessThan(sRanges[1].start));
      expect(sRanges[1].end, lessThan(sRanges[2].start));

      // Intra-segment spoken word ("平方" inside "的平方") stays bounded within "^2".
      final firstCaret = wStarts[0] + 1;
      final pingFangStart = sRanges[0].start + 2; // '平方' within 'x的平方'
      final backRange = map.spokenRangeToWritten(pingFangStart, pingFangStart + 2);
      expect(backRange.start, greaterThanOrEqualTo(firstCaret));
      expect(backRange.end, firstCaret + 2);
    });
  });
}
