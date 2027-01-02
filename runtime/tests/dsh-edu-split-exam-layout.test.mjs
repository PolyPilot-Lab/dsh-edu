import assert from "node:assert/strict";
import test from "node:test";

import {
  isAnswerSectionDividerLine,
  reorderTwoColumnLines,
  splitExam,
  splitMultiPaperBundle,
  stripAnswerSpoilers,
} from "../edu-opt/split-exam.mjs";

test("Bug #1: strips Chinese & ASCII punctuation-adjacent inline answers without false-matching prose", () => {
  const raw = [
    "1. 求极限 lim x->0 sin(x)/x。答案：1",
    "2. 函数 f(x) 在 x=0 处是否连续？解：连续",
    "3. 选出正确选项（单选）参考答案：B",
    "4. Compute the derivative of x^2. Answer: 2x",
    "5. 设 f(x)=x^2，解析：导数为 2x",
    "6. 求微分方程的通解：y'' + y = 0",
    "7. 请说明上述答案：是否唯一？",
    "8. (10分) 求解：x^2 - 1 = 0",
  ].join("\n");

  const stripped = stripAnswerSpoilers(raw);
  assert.equal(stripped.strippedAnswerSection, false);
  assert.equal(stripped.strippedInlineCount, 5);

  // Spoilers must never leak into student-facing text, while sentence punctuation stays intact.
  assert.ok(stripped.cleanText.includes("1. 求极限 lim x->0 sin(x)/x。 [参考答案已按防剧透规则隐藏]"));
  assert.ok(stripped.cleanText.includes("2. 函数 f(x) 在 x=0 处是否连续？ [参考答案已按防剧透规则隐藏]"));
  assert.ok(stripped.cleanText.includes("3. 选出正确选项（单选） [参考答案已按防剧透规则隐藏]"));
  assert.ok(stripped.cleanText.includes("4. Compute the derivative of x^2. [参考答案已按防剧透规则隐藏]"));
  assert.ok(stripped.cleanText.includes("5. 设 f(x)=x^2， [参考答案已按防剧透规则隐藏]"));
  assert.ok(!stripped.cleanText.includes("答案：1"));
  assert.ok(!stripped.cleanText.includes("解：连续"));
  assert.ok(!stripped.cleanText.includes("参考答案：B"));
  assert.ok(!stripped.cleanText.includes("Answer: 2x"));
  assert.ok(!stripped.cleanText.includes("导数为 2x"));

  // Normal mathematical prose ("通解：", "上述答案：", "求解：") must remain untouched.
  assert.ok(stripped.cleanText.includes("6. 求微分方程的通解：y'' + y = 0"));
  assert.ok(stripped.cleanText.includes("7. 请说明上述答案：是否唯一？"));
  assert.ok(stripped.cleanText.includes("8. (10分) 求解：x^2 - 1 = 0"));

  // Extracted inline answers are preserved separately for offline grading.
  assert.equal(stripped.extractedInlineAnswers.length, 5);
  assert.ok(stripped.extractedInlineAnswers[0].text.includes("答案：1"));
});

test("Bug #2: mid-paper singular Solution: / 解答： / 参考解答： strips only that question without truncating Q7+", () => {
  assert.equal(isAnswerSectionDividerLine("Solution:"), false);
  assert.equal(isAnswerSectionDividerLine("Solution"), false);
  assert.equal(isAnswerSectionDividerLine("解答："), false);
  assert.equal(isAnswerSectionDividerLine("Solutions"), true);
  assert.equal(isAnswerSectionDividerLine("Answer Key"), true);
  assert.equal(isAnswerSectionDividerLine("参考答案"), true);
  assert.equal(isAnswerSectionDividerLine("参考答案及评分标准"), true);

  const page = [
    "5. (10分) Compute d/dx (x^3).",
    "Solution:",
    "1. Apply power rule: d/dx (x^3) = 3x^2.",
    "2. Check at x=1 gives 3.",
    "6. (15分) 求积分 ∫ x e^x dx。",
    "解答：",
    "分部积分得 (x - 1)e^x + C。",
    "7. (15分) 求矩阵特征值。",
    "参考解答：",
    "特征多项式为 (λ-1)(λ-2)。",
    "8. (20分) 证明拉格朗日中值定理。",
  ].join("\n");

  const split = splitExam([page], { paperId: "calc-2024" });
  assert.equal(split.strippedAnswerSection, false);
  assert.equal(split.questionCount, 4);
  assert.deepEqual(
    split.questions.map((q) => q.number),
    [5, 6, 7, 8],
  );
  const allText = split.questions.map((q) => q.text).join("\n");
  assert.ok(allText.includes("Compute d/dx (x^3)"));
  assert.ok(allText.includes("求矩阵特征值"));
  assert.ok(allText.includes("证明拉格朗日中值定理"));
  assert.ok(!allText.includes("3x^2"));
  assert.ok(!allText.includes("(x - 1)e^x"));
  assert.ok(!allText.includes("(λ-1)(λ-2)"));

  // Genuine end-of-paper "Solutions" / "参考答案" section still truncates appendix cleanly.
  const endSolutions = splitExam([
    "1. (10分) 求极限。\n2. (10分) 求导数。",
    "Solutions\n1. The limit is 1.\n2. The derivative is 2x.",
  ]);
  assert.equal(endSolutions.strippedAnswerSection, true);
  assert.equal(endSolutions.questionCount, 2);
  assert.ok(!JSON.stringify(endSolutions.questions).includes("The limit is 1"));
});

test("numbered solution steps do not replace the real second question", () => {
  const raw = "1. Solve x+1=43.\nSolution:\n1. Subtract one.\n2. x=42\n2. Compute 3+4.";
  const stripped = stripAnswerSpoilers(raw);
  assert.equal(stripped.cleanText, "1. Solve x+1=43.\n[参考答案已按防剧透规则隐藏]\n2. Compute 3+4.");
  assert.deepEqual(stripped.extractedInlineAnswers, [
    { lineIndex: 1, text: "Solution:\n1. Subtract one.\n2. x=42" },
  ]);
  const { questions } = splitExam(raw);
  assert.deepEqual(questions.map((q) => q.number), [1, 2]);
  assert.equal(questions[1].text, "Compute 3+4.");
});

test("question pages exclude inline answers without mixing them into a paper's answer key", () => {
  const [paper] = splitMultiPaperBundle(["1. 求 2+2 的计算结果。答案：4", "参考答案\n1. 四"]).papers;
  assert.deepEqual(paper.questionPages, ["1. 求 2+2 的计算结果。 [参考答案已按防剧透规则隐藏]"]);
  assert.equal(paper.split.strippedInlineCount, 1);
  assert.equal(paper.answerKeyText, "参考答案\n1. 四");
  assert.deepEqual(paper.extractedInlineAnswers, [
    { sheet: 1, questionNumber: 1, lineIndex: 0, text: "答案：4" },
  ]);
});

test("an inline solution spans pages until a clear question header, even on a short sheet", () => {
  for (const next of ["2. 3+4?", "2. (5分) 求值。", "Q2. Solve.", "第2题 求值。"]) {
    const pages = ["1. Solve x+1=43. Solution: subtract one.", "1. x=42", next];
    const [paper] = splitMultiPaperBundle(pages).papers;
    assert.deepEqual(paper.questionPages, ["1. Solve x+1=43. [参考答案已按防剧透规则隐藏]", "", next]);
    assert.equal(paper.extractedInlineAnswers[0].text, "Solution: subtract one.\n1. x=42");
    assert.deepEqual(paper.questions[1].sheetRange, [3, 3]);
  }
});

test("an unanswered calculation after a completed step starts the next question", () => {
  for (const [first, result, next, stem] of [
    ["1. Solve x+1=43.", "1. x=42", "2. Compute 3+4.", "Compute 3+4."],
    ["1、求 y。", "1、y = -5", "2、计算 (12 − 6) × 3。", "计算 (12 − 6) × 3。"],
  ]) {
    const pages = [`${first}\nSolution:`, `${result}\n${next}`];
    const [paper] = splitMultiPaperBundle(pages).papers;
    assert.deepEqual(paper.questionPages, [`${first}\n[参考答案已按防剧透规则隐藏]`, next]);
    assert.deepEqual(paper.extractedInlineAnswers, [
      { sheet: 1, questionNumber: 1, lineIndex: 1, text: `Solution:\n${result}` },
    ]);
    for (const split of [splitExam(pages), paper.split]) {
      assert.deepEqual(split.questions.map((q) => q.number), [1, 2]);
      assert.equal(split.questions[1].text, stem);
      assert.deepEqual(split.questions[1].sheetRange, [2, 2]);
    }
  }
});

test("ambiguous numbered work stays hidden even when it starts with a calculation verb", () => {
  for (const work of [
    "1. x=42\n2. Compute 3+4=7.",
    "1. x=42\n2. 计算得到 7。",
    "1. x=42\n2. 3+4.",
    "1. Let y = 8.\n2. Evaluate 8/2.\n3. y/2=4.",
    "1. Substitute the values.\n2. Compute 3+4.\n3. The result is 7.",
  ]) {
    const [paper] = splitMultiPaperBundle(["1. Solve.\nSolution:", work]).papers;
    assert.deepEqual(paper.questionPages, ["1. Solve.\n[参考答案已按防剧透规则隐藏]", ""]);
    assert.equal(paper.extractedInlineAnswers[0].text, `Solution:\n${work}`);
  }
});

test("a numbered stem with its own inline answer ends the preceding solution steps", () => {
  for (const [next, stem, answer] of [
    ["2. Compute 3+4. Answer: 7", "Compute 3+4.", "Answer: 7"],
    ["2. 求函数的导数。答案：2x", "求函数的导数。", "答案：2x"],
  ]) {
    const pages = ["1. Solve x+1=43.\nSolution:\n1. x=42", next];
    const [paper] = splitMultiPaperBundle(pages).papers;
    const hiddenStem = `${stem} [参考答案已按防剧透规则隐藏]`;
    assert.deepEqual(paper.questionPages, ["1. Solve x+1=43.\n[参考答案已按防剧透规则隐藏]", `2. ${hiddenStem}`]);
    assert.deepEqual(paper.extractedInlineAnswers, [
      { sheet: 1, questionNumber: 1, lineIndex: 1, text: "Solution:\n1. x=42" },
      { sheet: 2, questionNumber: 2, lineIndex: 0, text: answer },
    ]);
    for (const split of [splitExam(pages), paper.split]) {
      assert.deepEqual(split.questions.map((q) => q.number), [1, 2]);
      assert.equal(split.questions[1].text, hiddenStem);
    }
  }
});

test("an answer key starting above the last question number stays out of question pages", () => {
  const pages = ["1. Find something.", "Answer Key:\n2. B\n3. C"];
  const [paper] = splitMultiPaperBundle(pages).papers;
  assert.deepEqual(paper.questionPages, [pages[0]]);
  assert.deepEqual(paper.answerPages, [pages[1]]);
  assert.equal(paper.answerKeyText, pages[1]);
  assert.deepEqual(paper.extractedInlineAnswers, []);
  assert.deepEqual(splitExam(pages).questions.map((q) => q.text), ["Find something."]);
});

test("solution suppression crosses sheets, preserving source pages and resetting at a new paper", () => {
  const pages = [
    "2023 Final Exam\n1. Solve x+1=43.",
    "Solution:",
    "1. Subtract one.\n2. x=42\nPage 7",
    "Check: 42+1=43.\n2. Compute 3+4.\nSolution:\n3+4=7",
  ];
  const [first, second] = splitMultiPaperBundle([...pages, "2024 Final Exam\n1. Find the sum. Answer: 8"]).papers;
  assert.deepEqual(first.sheetRange, [1, 4]);
  assert.deepEqual(first.questionPages, [
    pages[0], "[参考答案已按防剧透规则隐藏]", "", "2. Compute 3+4.\n[参考答案已按防剧透规则隐藏]",
  ]);
  assert.deepEqual(first.extractedInlineAnswers.map((a) => [a.sheet, a.questionNumber, a.text]), [
    [2, 1, "Solution:\n1. Subtract one.\n2. x=42\nPage 7\nCheck: 42+1=43."],
    [4, 2, "Solution:\n3+4=7"],
  ]);
  assert.deepEqual(second.questionPages, ["2024 Final Exam\n1. Find the sum. [参考答案已按防剧透规则隐藏]"]);
  assert.equal(second.extractedInlineAnswers[0].sheet, 5);
  for (const split of [splitExam(pages), first.split]) {
    assert.equal(split.strippedInlineCount, 2);
    assert.deepEqual(split.questions.map((q) => q.number), [1, 2]);
    assert.doesNotMatch(JSON.stringify(split.questions), /Subtract|42/);
    assert.equal(split.questions[1].sourceRef, "p.8 (sheet 4)");
  }
});

test("reorderTwoColumnLines orders full-width header -> left col -> right col -> full-width footer", () => {
  // Interleaved row-by-row PDF extraction of a 2-column A4 exam page (width = 595pt).
  const interleaved = [
    { x: 90, y: 30, width: 415, height: 14, text: "2024年高等数学期末考试试卷" },
    { x: 36, y: 90, width: 220, height: 12, text: "1. (10分) 求极限 lim sin(x)/x。" },
    { x: 325, y: 90, width: 230, height: 12, text: "4. (15分) 求函数极值。" },
    { x: 36, y: 140, width: 220, height: 12, text: "2. (10分) 求导数 (x^2+1)'。" },
    { x: 325, y: 140, width: 230, height: 12, text: "5. (15分) 计算二重积分。" },
    { x: 36, y: 190, width: 220, height: 12, text: "3. (10分) 求不定积分。" },
    { x: 325, y: 190, width: 230, height: 12, text: "6. (20分) 证明级数收敛。" },
    { x: 250, y: 780, width: 95, height: 10, text: "第 1 页 共 4 页" },
  ];

  const ordered = reorderTwoColumnLines(interleaved, 595);
  assert.equal(ordered.isTwoColumn, true);
  assert.ok(ordered.seam > 0.42 && ordered.seam < 0.58, `unexpected seam ${ordered.seam}`);
  assert.equal(ordered.headerCount, 1);
  assert.equal(ordered.leftCount, 3);
  assert.equal(ordered.rightCount, 3);
  assert.equal(ordered.footerCount, 1);
  assert.equal(ordered.lines.length, interleaved.length);

  assert.deepEqual(
    ordered.lines.map((l) => l.text),
    [
      "2024年高等数学期末考试试卷",
      "1. (10分) 求极限 lim sin(x)/x。",
      "2. (10分) 求导数 (x^2+1)'。",
      "3. (10分) 求不定积分。",
      "4. (15分) 求函数极值。",
      "5. (15分) 计算二重积分。",
      "6. (20分) 证明级数收敛。",
      "第 1 页 共 4 页",
    ],
  );

  // Feeding positioned 2-column page directly into splitExam preserves Q1..Q6 order!
  const split = splitExam([{ width: 595, lines: interleaved }], { paperId: "2024-2col" });
  assert.deepEqual(
    split.questions.map((q) => q.number),
    [1, 2, 3, 4, 5, 6],
  );
});

test("reorderTwoColumnLines falls back cleanly on single-column pages and 2-column MCQ option grids", () => {
  const singleCol = [
    { x: 0.08, y: 0.10, width: 0.84, height: 0.02, text: "1. (10分) 设函数 f(x) 在闭区间 [0,1] 上连续且可导。" },
    { x: 0.08, y: 0.16, width: 0.82, height: 0.02, text: "证明存在 ξ ∈ (0,1) 使得 f'(ξ) = f(1) - f(0)。" },
    { x: 0.08, y: 0.24, width: 0.80, height: 0.02, text: "2. (15分) 计算定积分 ∫_0^1 x^2 e^x dx。" },
  ];
  const singleRes = reorderTwoColumnLines(singleCol, 1);
  assert.equal(singleRes.isTwoColumn, false);
  assert.equal(singleRes.seam, null);
  assert.deepEqual(
    singleRes.lines.map((l) => l.text),
    singleCol.map((l) => l.text),
  );

  // 2-column MCQ options under a single question must NOT be misclassified as 2-column page layout.
  const mcqGrid = [
    { x: 0.08, y: 0.10, width: 0.84, height: 0.02, text: "1. 下列极限等于 1 的是（ ）。" },
    { x: 0.10, y: 0.16, width: 0.30, height: 0.02, text: "A. lim sin(x)/x" },
    { x: 0.55, y: 0.16, width: 0.30, height: 0.02, text: "B. lim cos(x)/x" },
    { x: 0.10, y: 0.21, width: 0.30, height: 0.02, text: "C. lim tan(x)/x^2" },
    { x: 0.55, y: 0.21, width: 0.30, height: 0.02, text: "D. lim x*sin(1/x)" },
  ];
  const mcqRes = reorderTwoColumnLines(mcqGrid, 1);
  assert.equal(mcqRes.isTwoColumn, false);
  assert.deepEqual(
    mcqRes.lines.map((l) => l.text),
    mcqGrid.map((l) => l.text),
  );
});

test("splitMultiPaperBundle splits multi-year PDF bundles while preserving each paper's own answer key", () => {
  const bundlePages = [
    // Paper 1: 2023 (2 question pages + running header + 1 answer page)
    "2023年高等数学期末考试试卷\n第 1 页\n1. (10分) 2023 第一题求极限。答案：1\n2. (15分) 2023 第二题求导。",
    "2023年高等数学期末考试试卷 第 2 页\n3. (20分) 2023 第三题求积分。",
    "2023年高等数学期末考试试卷参考答案\n1. 1\n2. 2x\n3. x^3/3 + C",
    // Paper 2: 2024 (1 question page + 1 answer page — must NOT be truncated at 2023's answer key!)
    "2024年高等数学期末考试试卷\n第 1 页\n1. (10分) 2024 第一题求级数。\n2. (20分) 2024 第二题求微分方程。",
    "参考答案\n1. 收敛\n2. y = Ce^x",
  ];

  const result = splitMultiPaperBundle(bundlePages, { bundleId: "calc-pack" });
  assert.equal(result.isMultiPaper, true);
  assert.equal(result.paperCount, 2);

  const [p2023, p2024] = result.papers;
  assert.equal(p2023.paperId, "calc-pack-p1");
  assert.equal(p2023.title, "2023年高等数学期末考试试卷");
  assert.deepEqual(p2023.sheetRange, [1, 3]);
  assert.equal(p2023.questionCount, 3);
  assert.deepEqual(
    p2023.questions.map((q) => q.number),
    [1, 2, 3],
  );
  assert.ok(!p2023.questions[0].text.includes("答案：1"), "inline spoiler must be stripped in Paper 1");
  assert.equal(p2023.hasAnswerKey, true);
  assert.ok(p2023.answerKeyText.includes("x^3/3 + C"));
  assert.ok(!p2023.answerKeyText.includes("y = Ce^x"), "Paper 1 answer key must stay isolated from Paper 2");

  assert.equal(p2024.paperId, "calc-pack-p2");
  assert.equal(p2024.title, "2024年高等数学期末考试试卷");
  assert.deepEqual(p2024.sheetRange, [4, 5]);
  assert.equal(p2024.questionCount, 2);
  assert.deepEqual(
    p2024.questions.map((q) => q.number),
    [1, 2],
  );
  assert.ok(p2024.questions[0].text.includes("2024 第一题求级数"));
  assert.equal(p2024.hasAnswerKey, true);
  assert.ok(p2024.answerKeyText.includes("y = Ce^x"));
  assert.ok(!p2024.answerKeyText.includes("x^3/3 + C"));
});

test("splitMultiPaperBundle keeps a single paper with a cover page unified without ghost splits", () => {
  const singlePaper = [
    "2024年线性代数期末考试试卷\n（闭卷 120 分钟）",
    "2024年线性代数期末考试试卷（A卷）\n1. (10分) 求行列式。\n2. (15分) 求逆矩阵。",
    "参考答案\n1. 4\n2. A^-1",
  ];
  const res = splitMultiPaperBundle(singlePaper, { bundleId: "linalg" });
  assert.equal(res.isMultiPaper, false);
  assert.equal(res.paperCount, 1);
  assert.equal(res.papers[0].questionCount, 2);
  assert.equal(res.papers[0].hasAnswerKey, true);
  assert.ok(res.papers[0].answerKeyText.includes("A^-1"));

  // Untitled Paper 1 (>= 2 questions) followed by titled 2024 Paper 2 must still split cleanly.
  const untitledFirst = splitMultiPaperBundle(
    [
      "1. (10分) 旧卷第一题。\n2. (15分) 旧卷第二题。",
      "2024年线性代数期末考试试卷\n1. (10分) 新卷第一题。",
    ],
    { bundleId: "mixed" },
  );
  assert.equal(untitledFirst.isMultiPaper, true);
  assert.equal(untitledFirst.paperCount, 2);
  assert.equal(untitledFirst.papers[0].questionCount, 2);
  assert.equal(untitledFirst.papers[1].questionCount, 1);
});
