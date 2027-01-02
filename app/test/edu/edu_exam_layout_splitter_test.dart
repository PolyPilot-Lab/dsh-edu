import 'package:dsh_app/edu/edu_exam_layout_splitter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stripInlineAnswerSpoilers strips punctuation-adjacent inline answers without false-matching prose', () {
    const raw = '''
1. 求极限 lim x->0 sin(x)/x。答案：1
2. 函数 f(x) 在 x=0 处是否连续？解：连续
3. 选出正确选项（单选）参考答案：B
4. Compute the derivative of x^2. Answer: 2x
5. 设 f(x)=x^2，解析：导数为 2x
6. 求微分方程的通解：y'' + y = 0
7. 请说明上述答案：是否唯一？
8. (10分) 求解：x^2 - 1 = 0
''';

    final res = stripInlineAnswerSpoilers(raw);
    expect(res.strippedAnswerSection, isFalse);
    expect(res.strippedInlineCount, 5);
    expect(res.cleanText, contains('1. 求极限 lim x->0 sin(x)/x。 $kEduHiddenInlineAnswerPlaceholder'));
    expect(res.cleanText, contains('2. 函数 f(x) 在 x=0 处是否连续？ $kEduHiddenInlineAnswerPlaceholder'));
    expect(res.cleanText, contains('3. 选出正确选项（单选） $kEduHiddenInlineAnswerPlaceholder'));
    expect(res.cleanText, contains('4. Compute the derivative of x^2. $kEduHiddenInlineAnswerPlaceholder'));
    expect(res.cleanText, contains('5. 设 f(x)=x^2， $kEduHiddenInlineAnswerPlaceholder'));
    expect(res.cleanText, isNot(contains('答案：1')));
    expect(res.cleanText, isNot(contains('解：连续')));
    expect(res.cleanText, isNot(contains('参考答案：B')));
    expect(res.cleanText, isNot(contains('Answer: 2x')));
    expect(res.cleanText, isNot(contains('导数为 2x')));
    // Normal prose stays untouched.
    expect(res.cleanText, contains("6. 求微分方程的通解：y'' + y = 0"));
    expect(res.cleanText, contains('7. 请说明上述答案：是否唯一？'));
    expect(res.cleanText, contains('8. (10分) 求解：x^2 - 1 = 0'));
    expect(res.extractedInlineAnswers, hasLength(5));
  });

  test('stripSingleQuestionSolutionBlock & stripInlineAnswerSpoilers never truncate Q7+ after Solution:/解答：', () {
    expect(isEduAnswerSectionDividerLine('Solution:'), isFalse);
    expect(isEduAnswerSectionDividerLine('Solution'), isFalse);
    expect(isEduAnswerSectionDividerLine('解答：'), isFalse);
    expect(isEduAnswerSectionDividerLine('Solutions'), isTrue);
    expect(isEduAnswerSectionDividerLine('Answer Key'), isTrue);
    expect(isEduAnswerSectionDividerLine('参考答案'), isTrue);

    const raw = '''
6. (15分) Find the integral of x*e^x.
Solution:
1. Choose u = x and dv = e^x dx.
2. Integrate by parts to get (x - 1)e^x + C.
7. (15分) 求矩阵特征值。
解答：
展开特征多项式得到 λ1=1, λ2=2。
8. (20分) 证明中值定理。
参考解答：
构造辅助函数 g(x)。
9. (20分) 求幂级数收敛域。
''';

    final blockOnly = stripSingleQuestionSolutionBlock(raw);
    expect(blockOnly.strippedAnswerSection, isFalse);
    expect(blockOnly.strippedInlineCount, 3);
    expect(blockOnly.cleanText, contains('6. (15分) Find the integral'));
    expect(blockOnly.cleanText, contains('7. (15分) 求矩阵特征值。'));
    expect(blockOnly.cleanText, contains('8. (20分) 证明中值定理。'));
    expect(blockOnly.cleanText, contains('9. (20分) 求幂级数收敛域。'));
    expect(blockOnly.cleanText, isNot(contains('(x - 1)e^x')));
    expect(blockOnly.cleanText, isNot(contains('λ1=1')));
    expect(blockOnly.cleanText, isNot(contains('构造辅助函数')));
    expect(blockOnly.extractedInlineAnswers, hasLength(3));

    final fullStrip = stripInlineAnswerSpoilers(raw);
    expect(fullStrip.strippedAnswerSection, isFalse);
    expect(fullStrip.cleanText, contains('9. (20分) 求幂级数收敛域。'));
  });

  test('reorderTwoColumnPageLines restores header -> left -> right -> footer reading order', () {
    const interleaved = [
      EduPositionedLine(x: 90, y: 30, width: 415, height: 14, text: '2024年高等数学期末考试试卷'),
      EduPositionedLine(x: 36, y: 90, width: 220, height: 12, text: '1. (10分) 求极限。'),
      EduPositionedLine(x: 325, y: 90, width: 230, height: 12, text: '4. (15分) 求极值。'),
      EduPositionedLine(x: 36, y: 140, width: 220, height: 12, text: '2. (10分) 求导数。'),
      EduPositionedLine(x: 325, y: 140, width: 230, height: 12, text: '5. (15分) 求重积分。'),
      EduPositionedLine(x: 36, y: 190, width: 220, height: 12, text: '3. (10分) 求积分。'),
      EduPositionedLine(x: 325, y: 190, width: 230, height: 12, text: '6. (20分) 证明级数收敛。'),
      EduPositionedLine(x: 250, y: 780, width: 95, height: 10, text: '第 1 页 共 4 页'),
    ];

    final res = reorderTwoColumnPageLines(interleaved, pageWidth: 595);
    expect(res.isTwoColumn, isTrue);
    expect(res.seam, inInclusiveRange(0.42, 0.58));
    expect(res.headerCount, 1);
    expect(res.leftCount, 3);
    expect(res.rightCount, 3);
    expect(res.footerCount, 1);
    expect(
      res.lines.map((l) => l.text).toList(),
      [
        '2024年高等数学期末考试试卷',
        '1. (10分) 求极限。',
        '2. (10分) 求导数。',
        '3. (10分) 求积分。',
        '4. (15分) 求极值。',
        '5. (15分) 求重积分。',
        '6. (20分) 证明级数收敛。',
        '第 1 页 共 4 页',
      ],
    );
  });

  test('reorderTwoColumnPageLines falls back gracefully on single-column and 2-column MCQ option layouts', () {
    const single = [
      EduPositionedLine(x: 0.08, y: 0.10, width: 0.84, height: 0.02, text: '1. 设函数在闭区间上连续。'),
      EduPositionedLine(x: 0.08, y: 0.16, width: 0.82, height: 0.02, text: '2. 计算定积分。'),
    ];
    final singleRes = reorderTwoColumnPageLines(single);
    expect(singleRes.isTwoColumn, isFalse);
    expect(singleRes.seam, isNull);
    expect(singleRes.lines.map((l) => l.text).toList(), ['1. 设函数在闭区间上连续。', '2. 计算定积分。']);

    const mcq = [
      EduPositionedLine(x: 0.08, y: 0.10, width: 0.84, height: 0.02, text: '1. 下列极限等于 1 的是（ ）。'),
      EduPositionedLine(x: 0.10, y: 0.16, width: 0.30, height: 0.02, text: 'A. lim sin(x)/x'),
      EduPositionedLine(x: 0.55, y: 0.16, width: 0.30, height: 0.02, text: 'B. lim cos(x)/x'),
      EduPositionedLine(x: 0.10, y: 0.21, width: 0.30, height: 0.02, text: 'C. lim tan(x)/x^2'),
      EduPositionedLine(x: 0.55, y: 0.21, width: 0.30, height: 0.02, text: 'D. lim x*sin(1/x)'),
    ];
    final mcqRes = reorderTwoColumnPageLines(mcq);
    expect(mcqRes.isTwoColumn, isFalse);
    expect(mcqRes.lines.map((l) => l.text).toList(), mcq.map((l) => l.text).toList());
  });

  test('splitMultiPaperDocument splits multi-year PDF bundles while isolating each paper answer key', () {
    const pages = [
      '2023年高等数学期末考试试卷\n第 1 页\n1. (10分) 2023 第一题。\n2. (15分) 2023 第二题。',
      '2023年高等数学期末考试试卷 第 2 页\n3. (20分) 2023 第三题。',
      '2023年高等数学期末考试试卷参考答案\n1. 1\n2. 2x\n3. x^3/3 + C',
      '2024年高等数学期末考试试卷\n第 1 页\n1. (10分) 2024 第一题。\n2. (20分) 2024 第二题。',
      '参考答案\n1. 收敛\n2. y = Ce^x',
    ];

    final res = splitMultiPaperDocument(pages, bundleId: 'calc-pack');
    expect(res.isMultiPaper, isTrue);
    expect(res.paperCount, 2);

    final p1 = res.papers[0];
    expect(p1.paperId, 'calc-pack-p1');
    expect(p1.title, '2023年高等数学期末考试试卷');
    expect(p1.startSheet, 1);
    expect(p1.endSheet, 3);
    expect(p1.questionPages, hasLength(2));
    expect(p1.hasAnswerKey, isTrue);
    expect(p1.answerKeyText, contains('x^3/3 + C'));
    expect(p1.answerKeyText, isNot(contains('y = Ce^x')));

    final p2 = res.papers[1];
    expect(p2.paperId, 'calc-pack-p2');
    expect(p2.title, '2024年高等数学期末考试试卷');
    expect(p2.startSheet, 4);
    expect(p2.endSheet, 5);
    expect(p2.questionPages, hasLength(1));
    expect(p2.questionPages.single, contains('2024 第一题'));
    expect(p2.hasAnswerKey, isTrue);
    expect(p2.answerKeyText, contains('y = Ce^x'));
    expect(p2.answerKeyText, isNot(contains('x^3/3 + C')));

    // Untitled Paper 1 (>= 2 questions) followed by titled 2024 Paper 2 splits cleanly.
    final untitledFirst = splitMultiPaperDocument([
      '1. (10分) 旧卷第一题。\n2. (15分) 旧卷第二题。',
      '2024年线性代数期末考试试卷\n1. (10分) 新卷第一题。',
    ], bundleId: 'mixed');
    expect(untitledFirst.isMultiPaper, isTrue);
    expect(untitledFirst.paperCount, 2);
  });
}
