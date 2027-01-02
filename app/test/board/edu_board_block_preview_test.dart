import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('cleanEduBoardFormulaPreview', () {
    test('strips LaTeX spacing escapes such as backslash-space and thin spaces', () {
      expect(cleanEduBoardFormulaPreview(r'2+2=\ ?'), '2+2= ?');
      expect(cleanEduBoardFormulaPreview(r'f(x)=x^2,\quad x_0\;=\:1\!'), 'f(x)=x^2, x_0 = 1');
      expect(cleanEduBoardFormulaPreview('   '), isNull);
      expect(cleanEduBoardFormulaPreview(null), isNull);
    });

    test('formats common math fractions, integrals, symbols, and text wrappers cleanly', () {
      expect(
        cleanEduBoardFormulaPreview(r'b_n = \frac{2}{\pi}\int_0^\pi \sin(nx)\,dx = \frac{2(1-\cos n\pi)}{n\pi}'),
        'b_n = 2/π∫_0^π sin(nx) dx = (2(1-cos nπ))/(nπ)',
      );
      expect(
        cleanEduBoardFormulaPreview(r'\int_0^2 3x^2\,dx = \left.x^3\right|_0^2 = 8'),
        '∫_0^2 3x^2 dx = x^3|_0^2 = 8',
      );
      expect(
        cleanEduBoardFormulaPreview(r'n \in \{1,3,5,7\} \Rightarrow 4\text{ terms}, \max n = 7'),
        'n ∈ {1,3,5,7} ⇒ 4 terms, max n = 7',
      );
    });

    test('preserves complete command names when removing delimiters and spacing', () {
      expect(cleanEduBoardFormulaPreview(r'a\rightarrow b\leftrightarrow c\leftarrow d'), 'a→ b↔ c← d');
      expect(cleanEduBoardFormulaPreview(r'x\in\!t'), 'x∈t');
      expect(cleanEduBoardFormulaPreview(r'\left(1+\rightleftarrows\right)'), r'(1+\rightleftarrows)');
    });

    test('formats extensible labeled arrows and common math arrows cleanly', () {
      expect(
        cleanEduBoardFormulaPreview(r'\frac{(x+h)^2-x^2}{h}=\frac{2xh+h^2}{h}=2x+h \xrightarrow{h \to 0} 2x'),
        '((x+h)^2-x^2)/h=(2xh+h^2)/h=2x+h →(h → 0) 2x',
      );
      expect(
        cleanEduBoardFormulaPreview(r'A \xleftarrow[\text{inv}]{f^{-1}} B \xRightarrow{n \to \infty} C'),
        'A ←(f^{-1}, inv) B ⇒(n → ∞) C',
      );
      expect(
        cleanEduBoardFormulaPreview(r'x \mapsto x^2 \implies \partial f \equiv 2x'),
        'x ↦ x^2 ⇒ ∂ f ≡ 2x',
      );
      expect(
        cleanEduBoardFormulaPreview(r'x \xrightarrow{} y'),
        'x → y',
      );
    });

    test('accepts spaces around arrow arguments and preserves grouped interval labels', () {
      expect(cleanEduBoardFormulaPreview(r'A \xrightarrow {n \to \infty} B'), 'A →(n → ∞) B');
      expect(cleanEduBoardFormulaPreview('A \\xleftarrow \n [inv]  {f^{-1}} B'), 'A ←(f^{-1}, inv) B');
      expect(cleanEduBoardFormulaPreview(r'A \xrightarrow[{[0,1)}]{f} B'), 'A →(f, {[0,1)}) B');
      expect(cleanEduBoardFormulaPreview(r'A \xrightarrow{\}} B'), 'A →(}) B');
      expect(cleanEduBoardFormulaPreview(r'A \xleftarrow{\{} B'), 'A ←({) B');
      expect(cleanEduBoardFormulaPreview(r'A \xrightarrow [n] B'), r'A \xrightarrow [n] B');
      expect(cleanEduBoardFormulaPreview(r'A \xrightarrowtail{f} B'), r'A \xrightarrowtail{f} B');
    });

    test('groups fractions across compound operands, products and powers', () {
      expect(cleanEduBoardFormulaPreview(r'\frac{1}{(2)+(3)}'), '1/((2)+(3))');
      expect(cleanEduBoardFormulaPreview(r'\frac{3\pm1}{2}'), '(3±1)/2');
      expect(cleanEduBoardFormulaPreview(r'\frac{2}{3}^2'), '(2/3)^2');
      expect(cleanEduBoardFormulaPreview(r'\frac{2}{3} ^2'), '(2/3) ^2');
      expect(cleanEduBoardFormulaPreview(r'\frac{1}{2}\frac{3}{4}'), '(1/2)(3/4)');
      expect(cleanEduBoardFormulaPreview(r'2\frac{1}{3}'), '2(1/3)');
      expect(cleanEduBoardFormulaPreview(r'1/\frac{2}{3}'), '1/(2/3)');
    });

    test('does not corrupt longer commands sharing a prefix with short symbols', () {
      expect(cleanEduBoardFormulaPreview(r'\int_0^1 x\,dx \to 1/2'), '∫_0^1 x dx → 1/2');
      expect(cleanEduBoardFormulaPreview(r'x \leq y \neq z'), 'x ≤ y ≠ z');
    });
  });

  testWidgets('EduBoardBlock preview tile renders cleaned formula without raw backslashes', (tester) async {
    const fence = r'''
{
  "id": "preview_escape_test",
  "title": "2+2 为什么等于 4",
  "columns": [
    {
      "id": "c1",
      "title": "推导",
      "steps": [
        {
          "id": "s1",
          "kind": "derivation",
          "title": "先读懂题",
          "body": "$5 and $10，路径 C:\\alpha\\pi.txt，示例 `$\\pi$`，计算 $2+2=\\ ?$ 并对比 $\\frac{4}{\\pi}\\sin t$。单价$5，求$\\frac{1}{2}$。",
          "formula": "2+2=\\ ?"
        }
      ]
    }
  ]
}
''';

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildDarkTheme(),
          home: const Scaffold(body: EduBoardBlock(source: fence)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining(r'$5 and $10，路径 C:\alpha\pi.txt，示例 `$\pi$`，计算 2+2= ? 并对比 4/πsin t。单价$5，求1/2。'), findsOneWidget);
    expect(find.text('2+2= ?'), findsOneWidget);
    expect(find.textContaining(r'\ ?'), findsNothing);
    expect(find.textContaining(r'\frac'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
