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

  test('numbered solution steps do not replace the real second question', () {
    const raw = '1. Solve x+1=43.\nSolution:\n1. Subtract one.\n2. x=42\n2. Compute 3+4.';
    for (final stripped in [stripInlineAnswerSpoilers(raw), stripSingleQuestionSolutionBlock(raw)]) {
      expect(stripped.cleanText, '1. Solve x+1=43.\n$kEduHiddenInlineAnswerPlaceholder\n2. Compute 3+4.');
      expect(stripped.extractedInlineAnswers.single.lineIndex, 1);
      expect(stripped.extractedInlineAnswers.single.text, 'Solution:\n1. Subtract one.\n2. x=42');
    }
  });

  test('question pages exclude inline answers without mixing them into a paper key', () {
    final paper = splitMultiPaperDocument(['1. 求 2+2 的计算结果。答案：4', '参考答案\n1. 四']).papers.single;
    expect(paper.questionPages, ['1. 求 2+2 的计算结果。 $kEduHiddenInlineAnswerPlaceholder']);
    expect(paper.answerKeyText, '参考答案\n1. 四');
    final answer = paper.extractedInlineAnswers.single;
    expect((answer.sheet, answer.questionNumber, answer.lineIndex, answer.text), (1, 1, 0, '答案：4'));
  });

  test('an inline solution spans pages until a clear question header, even on a short sheet', () {
    for (final next in ['2. 3+4?', '2. (5分) 求值。', 'Q2. Solve.', '第2题 求值。']) {
      final pages = ['1. Solve x+1=43. Solution: subtract one.', '1. x=42', next];
      final paper = splitMultiPaperDocument(pages).papers.single;
      expect(paper.questionPages, ['1. Solve x+1=43. $kEduHiddenInlineAnswerPlaceholder', '', next]);
      expect(paper.extractedInlineAnswers.single.text, 'Solution: subtract one.\n1. x=42');
    }
  });

  test('an unanswered calculation after a completed step starts the next question', () {
    for (final (first, result, next) in [
      ('1. Solve x+1=43.', '1. x=42', '2. Compute 3+4.'),
      ('1、求 y。', '1、y = -5', '2、计算 (12 − 6) × 3。'),
    ]) {
      final paper = splitMultiPaperDocument(['$first\nSolution:', '$result\n$next']).papers.single;
      expect(paper.questionPages, ['$first\n$kEduHiddenInlineAnswerPlaceholder', next]);
      final answer = paper.extractedInlineAnswers.single;
      expect((answer.sheet, answer.questionNumber, answer.lineIndex, answer.text), (1, 1, 1, 'Solution:\n$result'));
    }
  });

  test('ambiguous numbered work stays hidden even when it starts with a calculation verb', () {
    for (final work in [
      '1. x=42\n2. Compute 3+4=7.',
      '1. x=42\n2. 计算得到 7。',
      '1. x=42\n2. 3+4.',
      '1. Let y = 8.\n2. Evaluate 8/2.\n3. y/2=4.',
      '1. Substitute the values.\n2. Compute 3+4.\n3. The result is 7.',
    ]) {
      final paper = splitMultiPaperDocument(['1. Solve.\nSolution:', work]).papers.single;
      expect(paper.questionPages, ['1. Solve.\n$kEduHiddenInlineAnswerPlaceholder', '']);
      expect(paper.extractedInlineAnswers.single.text, 'Solution:\n$work');
    }
  });

  test('a numbered stem with its own inline answer ends the preceding solution steps', () {
    for (final (next, stem, answer) in [
      ('2. Compute 3+4. Answer: 7', 'Compute 3+4.', 'Answer: 7'),
      ('2. 求函数的导数。答案：2x', '求函数的导数。', '答案：2x'),
    ]) {
      final paper = splitMultiPaperDocument(['1. Solve x+1=43.\nSolution:\n1. x=42', next]).papers.single;
      expect(paper.questionPages, [
        '1. Solve x+1=43.\n$kEduHiddenInlineAnswerPlaceholder',
        '2. $stem $kEduHiddenInlineAnswerPlaceholder',
      ]);
      expect(paper.extractedInlineAnswers.map((a) => (a.sheet, a.questionNumber, a.lineIndex, a.text)), [
        (1, 1, 1, 'Solution:\n1. x=42'),
        (2, 2, 0, answer),
      ]);
    }
  });

  test('an answer key starting above the last question number stays out of question pages', () {
    const pages = ['1. Find something.', 'Answer Key:\n2. B\n3. C'];
    final paper = splitMultiPaperDocument(pages).papers.single;
    expect(paper.questionPages, [pages.first]);
    expect(paper.answerPages, [pages.last]);
    expect(paper.answerKeyText, pages.last);
    expect(paper.extractedInlineAnswers, isEmpty);
  });

  test('solution suppression crosses sheets, preserving page positions and resetting at a new paper', () {
    const pages = [
      '2023 Final Exam\n1. Solve x+1=43.',
      'Solution:',
      '1. Subtract one.\n2. x=42\nPage 7',
      'Check: 42+1=43.\n2. Compute 3+4.\nSolution:\n3+4=7',
      '2024 Final Exam\n1. Find the sum. Answer: 8',
    ];
    final papers = splitMultiPaperDocument(pages).papers;
    expect(papers, hasLength(2));
    expect(papers.first.startSheet, 1);
    expect(papers.first.endSheet, 4);
    expect(papers.first.questionPages, [
      pages[0],
      kEduHiddenInlineAnswerPlaceholder,
      '',
      '2. Compute 3+4.\n$kEduHiddenInlineAnswerPlaceholder',
    ]);
    expect(papers.first.extractedInlineAnswers.map((a) => (a.sheet, a.questionNumber, a.text)), [
      (2, 1, 'Solution:\n1. Subtract one.\n2. x=42\nPage 7\nCheck: 42+1=43.'),
      (4, 2, 'Solution:\n3+4=7'),
    ]);
    expect(papers.last.questionPages, ['2024 Final Exam\n1. Find the sum. $kEduHiddenInlineAnswerPlaceholder']);
    expect(papers.last.extractedInlineAnswers.single.sheet, 5);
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

  test('titled English and >24-char Chinese answer keys never leak into question pages', () {
    expect(isEduAnswerSectionDividerLine('2023 Final Exam Answer Key'), isTrue);
    expect(isEduAnswerSectionDividerLine('2024 Final Exam Solutions'), isTrue);
    expect(isEduAnswerSectionDividerLine('2023-2024学年第一学期高等数学(A)期末考试试卷参考答案'), isTrue);
    expect(isEduAnswerSectionDividerLine('1. Find all solutions.'), isFalse);
    expect(isEduAnswerSectionDividerLine('Find all solutions'), isFalse);

    final enPack = splitMultiPaperDocument([
      '2023 Final Exam\n1. Compute d/dx(x^2).\n2. Compute integral of 2x.',
      '2023 Final Exam Answer Key\n1. 2x\n2. x^2 + C',
      '2024 Final Exam\n1. Solve x+1=2.',
      '2024 Final Exam Solutions\n1. x=1',
    ], bundleId: 'en-pack');
    expect(enPack.paperCount, 2);
    expect(enPack.papers[0].hasAnswerKey, isTrue);
    expect(enPack.papers[0].questionPages.join('\n'), isNot(contains('x^2 + C')));
    expect(enPack.papers[1].hasAnswerKey, isTrue);
    expect(enPack.papers[1].questionPages.join('\n'), isNot(contains('x=1')));

    final longCn = stripInlineAnswerSpoilers(
      '1. 求极限。\n2023-2024学年第一学期高等数学(A)期末考试试卷参考答案\n1. 1\n2. 2x',
    );
    expect(longCn.strippedAnswerSection, isTrue);
    expect(longCn.cleanText, '1. 求极限。');
  });

  test('numbered solution steps do not swallow subsequent university questions while keeping graded/rhetorical steps hidden', () {
    const cnTrailingPts = '''
1. 求极限 lim x->0 sin(x)/x。（10分）
解答：
1. 由重要极限知原式 = 1。
2. 求函数 f(x) = x^3 + 2x 的导数。（15分）
3. 证明拉格朗日中值定理。（20分）
''';
    final cnTrailingRes = stripInlineAnswerSpoilers(cnTrailingPts);
    expect(cnTrailingRes.cleanText, contains('2. 求函数 f(x)'));
    expect(cnTrailingRes.cleanText, contains('3. 证明拉格朗日中值定理'));
    expect(cnTrailingRes.cleanText, isNot(contains('重要极限')));

    const cnBareStems = '''
1. 求极限 lim x->0 sin(x)/x。
解答：
1. 利用洛必达法则得 cos(0) = 1。
2. 求函数 f(x) = x^2 的导数。
3. 求不定积分 ∫ x e^x dx。
4. 证明拉格朗日中值定理。
''';
    final cnBareRes = stripInlineAnswerSpoilers(cnBareStems);
    expect(cnBareRes.cleanText, contains('2. 求函数 f(x)'));
    expect(cnBareRes.cleanText, contains('3. 求不定积分'));
    expect(cnBareRes.cleanText, contains('4. 证明拉格朗日中值定理'));
    expect(cnBareRes.cleanText, isNot(contains('洛必达')));

    const enPts = '''
2. Find f'(x) for f(x) = x^2. (10 pts)
Solution:
1. Apply power rule.
2. Obtain f'(x) = 2x.
3. (15 pts) Integrate x*e^x dx.
4. (20 pts) Prove Rolle's theorem.
''';
    final enRes = stripInlineAnswerSpoilers(enPts);
    expect(enRes.cleanText, contains('3. (15 pts) Integrate'));
    expect(enRes.cleanText, contains("4. (20 pts) Prove Rolle's theorem."));
    expect(enRes.cleanText, isNot(contains('power rule')));

    final rhetorical = stripInlineAnswerSpoilers(
      '1. 判断 f(x) 在 x=0 处是否连续。\n解答：\n1. 左极限是否等于右极限？\n2. 左极限=1，右极限=1，故连续。',
    );
    expect(rhetorical.cleanText, isNot(contains('左极限=1')));

    final rubricPts = stripInlineAnswerSpoilers(
      '1. 求定积分。\n解答：\n1. 原函数为 x^3/3。\n2. (2分) 代入上下限得 1/3。',
    );
    expect(rubricPts.cleanText, isNot(contains('1/3')));
  });

  test('Chinese answer keys block leaks, 【参考解答】 preserves Q8+, parenthesized/ZWSP/fullwidth strip cleanly, and English prose stays intact', () {
    for (final keyHeader in ['参考答案：', '标准答案：', '参考解答：']) {
      final paper = splitMultiPaperDocument(['1. 求极限。', '$keyHeader\n2. B\n3. C']).papers.single;
      expect(paper.hasAnswerKey, isTrue, reason: keyHeader);
      expect(paper.questionPages, ['1. 求极限。']);
    }

    final bracketMid = stripInlineAnswerSpoilers(
      '7. (15分) 求矩阵特征值。\n【参考解答】\n1. 求特征多项式 (λ-1)(λ-2)。\n2. 得 λ1=1, λ2=2。\n8. (20分) 证明拉格朗日中值定理。',
    );
    expect(bracketMid.strippedAnswerSection, isFalse);
    expect(bracketMid.cleanText, contains('8. (20分) 证明拉格朗日中值定理。'));
    expect(bracketMid.cleanText, isNot(contains('特征多项式')));

    final crossPageRef = splitMultiPaperDocument([
      '7. (15分) 求矩阵特征值。\n参考解答：\n特征多项式为 (λ-1)(λ-2)。',
      '8. (20分) 证明拉格朗日中值定理。',
    ]).papers.single;
    expect(crossPageRef.hasAnswerKey, isFalse);
    expect(crossPageRef.questionPages.join('\n'), contains('8. (20分) 证明拉格朗日中值定理。'));

    final obf = stripInlineAnswerSpoilers(
      '1. 下列极限等于 1 的是（答案：B）。\n'
      "2. Find f'(x) (Answer: f(x) + 1).\n"
      '3. Compute sin(x) (Answer in radians).\n'
      '4. 求极限。答\u200B案：1\n'
      '5. Solve x+1=43. Ａｎｓｗｅｒ：42',
    );
    expect(obf.cleanText, isNot(contains('答案：B')));
    expect(obf.cleanText, isNot(contains('f(x) + 1')));
    expect(obf.cleanText, contains('(Answer in radians)'));
    expect(obf.cleanText, isNot(contains('答案：1')));
    expect(obf.cleanText, isNot(contains('42')));
    expect(obf.strippedInlineCount, 4);

    final prose = stripInlineAnswerSpoilers(
      "2. Find the general solution: y'' + 4y = 0.\nSubject to y(0) = 1, y'(0) = 0.\n3. Explain your answer:\n(a) Is f continuous?",
    );
    expect(prose.strippedInlineCount, 0);
    expect(prose.cleanText, contains("y'' + 4y = 0."));
    expect(prose.cleanText, contains('Subject to y(0) = 1'));
    expect(prose.cleanText, contains('(a) Is f continuous?'));

    const withTrailingKey = '1. 求导。\n2. 求积分。\n参考答案\n1. 2x\n2. x^2';
    final singleOnly = stripSingleQuestionSolutionBlock(withTrailingKey);
    final fullStrip = stripInlineAnswerSpoilers(withTrailingKey);
    expect(singleOnly.strippedAnswerSection, isFalse);
    expect(singleOnly.cleanText, contains('参考答案\n1. 2x'));
    expect(fullStrip.strippedAnswerSection, isTrue);
    expect(fullStrip.cleanText, '1. 求导。\n2. 求积分。');
  });

  test('cover->A-variant running header stays unified, abbreviated answer headers never leak, and strict weak ordering + narrow footer work', () {
    final fourPageSingle = splitMultiPaperDocument([
      '2024年线性代数期末考试试卷\n（闭卷 120 分钟）',
      '2024年线性代数期末考试试卷（A卷）\n1. (10分) 求行列式。\n2. (15分) 求逆矩阵。',
      '2024年线性代数期末考试试卷（A卷） 第 2 页\n3. (20分) 求特征值。',
      '参考答案\n1. 4\n2. A^-1\n3. λ=1,2',
    ], bundleId: 'la-4p');
    expect(fourPageSingle.isMultiPaper, isFalse);
    expect(fourPageSingle.paperCount, 1);
    expect(fourPageSingle.papers.single.hasAnswerKey, isTrue);
    expect(fourPageSingle.papers.single.questionPages.join('\n'), contains('3. (20分) 求特征值。'));

    final abbrevAnswerHeader = splitMultiPaperDocument([
      '2023年高等数学期末考试试卷（A卷）\n1. (10分) 求极限。\n2. (15分) 求导数。',
      '参考答案\n1. 1',
      '2023年高等数学期末考试试卷 第 3 页\n2. 2x',
    ], bundleId: 'abbrev-ans');
    expect(abbrevAnswerHeader.isMultiPaper, isFalse);
    expect(abbrevAnswerHeader.paperCount, 1);
    expect(abbrevAnswerHeader.papers.single.questionPages.join('\n'), isNot(contains('2. 2x')));
    expect(abbrevAnswerHeader.papers.single.answerKeyText, contains('2. 2x'));

    final narrowFooter = reorderTwoColumnPageLines(const [
      EduPositionedLine(x: 36, y: 90, width: 220, height: 12, text: '1. (10分) Q1'),
      EduPositionedLine(x: 325, y: 90, width: 220, height: 12, text: '3. (10分) Q3'),
      EduPositionedLine(x: 36, y: 140, width: 220, height: 12, text: '2. (10分) Q2'),
      EduPositionedLine(x: 325, y: 140, width: 220, height: 12, text: '4. (10分) Q4'),
      EduPositionedLine(x: 294.5, y: 780, width: 6, height: 10, text: '1'),
    ], pageWidth: 595);
    expect(narrowFooter.isTwoColumn, isTrue);
    expect(narrowFooter.footerCount, 1);
    expect(narrowFooter.lines.last.text, '1');

    const pts = [
      EduPositionedLine(x: 200, y: 100, width: 40, height: 12, text: 'A'),
      EduPositionedLine(x: 100, y: 105, width: 40, height: 12, text: 'B'),
      EduPositionedLine(x: 50, y: 110, width: 40, height: 12, text: 'C'),
    ];
    final perms = [
      [pts[0], pts[1], pts[2]],
      [pts[0], pts[2], pts[1]],
      [pts[1], pts[0], pts[2]],
      [pts[1], pts[2], pts[0]],
      [pts[2], pts[0], pts[1]],
      [pts[2], pts[1], pts[0]],
    ];
    final baselineOrder = reorderTwoColumnPageLines(perms[0], pageWidth: 595).lines.map((l) => l.text).toList();
    for (final perm in perms.skip(1)) {
      expect(reorderTwoColumnPageLines(perm, pageWidth: 595).lines.map((l) => l.text).toList(), baselineOrder);
    }
  });
}
