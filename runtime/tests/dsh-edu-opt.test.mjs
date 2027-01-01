import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { confirmEquation } from "../../sdk/edu-skill/real-equivalence.mjs";

import {
  auditWorkedChain,
  computeVariantStructuralDistance,
  parseMathAst,
  verifyExpressionsEquivalent,
  verifyLectureTurn,
  verifyMathEquivalence,
  verifySpeechClean,
} from "../edu-opt/verify.mjs";
import { computePageShift, countTopicPiles, splitExam, stripAnswerSpoilers } from "../edu-opt/split-exam.mjs";
import { EduBanditRouter, EduDirectorSession, safeBackupCharOffset } from "../edu-opt/edu-director.mjs";
import {
  SealedHeldOutVault,
  bootstrapPairedDeltaCI,
  checkEditBudget,
  computeGrpoAdvantages,
  computeRealBehaviorProxy,
  evaluateGoodhartWatch,
  evaluateParetoPromotionGate,
  metamorphicPerturb,
} from "../edu-opt/eval-opt.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const BASE_POLICY = JSON.parse(readFileSync(join(HERE, "../edu-opt/policy-bundle.v1.json"), "utf8"));

// ---------------------------------------------------------------------------
// 1. verify.mjs tests (+ ALL adversarial P0/P1/P2 regressions)
// ---------------------------------------------------------------------------
test("verifyMathEquivalence handles fractions, percents, algebra, rational equations and identities", () => {
  assert.equal(verifyMathEquivalence("1/2", "50%").equivalent, true);
  assert.equal(verifyMathEquivalence("(x+1)^2", "x^2 + 2x + 1").equivalent, true);
  assert.equal(verifyMathEquivalence("y - 1 = 2(x - 1)", "y = 2x - 1").equivalent, true);
  assert.equal(verifyMathEquivalence("y = 2x - 1", "y = 2x + 1").equivalent, false);
  assert.equal(verifyMathEquivalence("\\frac{1}{2}x^2", "0.5*x^2").equivalent, true);
  // (0, 0) is a solution of only the second equation.
  assert.equal(verifyMathEquivalence("y/x = 2", "y = 2*x").equivalent, false);
  assert.equal(verifyMathEquivalence("y/x = 2", "2*y/x = 4").equivalent, true);
  assert.equal(verifyMathEquivalence("x = x", "2*x = 2*x").equivalent, true);
});

test("verifyExpressionsEquivalent fixes 4+ var aliasing, subscripts, sci notation, nested LaTeX, trig, and domains", () => {
  // P0 #1: 4+ variable aliasing (a,b,c,d must NEVER alias vars[3] === vars[0])
  assert.equal(verifyExpressionsEquivalent("a*d - b*c", "a^2 - b*c"), false);
  assert.equal(verifyMathEquivalence("a+b+c = d", "b+c = 0").equivalent, false);
  assert.equal(auditWorkedChain("a*d - b*c = a^2 - b*c").ok, false);

  // P0 #2: Subscripted/alphanumeric identifiers & scientific notation
  assert.equal(verifyExpressionsEquivalent("a_1*b_2 - a_2*b_1", "0"), false);
  assert.equal(verifyExpressionsEquivalent("(y_2 - y_1)/(x_2 - x_1)", "y/x"), false);
  assert.equal(verifyExpressionsEquivalent("1e-3", "0.001"), true);
  assert.equal(verifyExpressionsEquivalent("2.5E+2", "250"), true);

  // P1 #3: Nested \frac / \sqrt / ^{...}
  assert.equal(verifyExpressionsEquivalent("\\frac{x^{2}+1}{2}", "0.5*x^2 + 0.5"), true);
  assert.equal(verifyExpressionsEquivalent("\\sqrt{x^{2}+1}", "(x^2+1)^(1/2)"), true);
  assert.equal(verifyExpressionsEquivalent("\\frac{\\sqrt{x}}{2}", "0.5*sqrt(x)"), true);
  assert.equal(verifyExpressionsEquivalent("x^{2^{3}}", "x^8"), true);

  // P1 #4: Space-separated functions & trig powers
  assert.equal(verifyExpressionsEquivalent("\\sin x", "\\sin(x)"), true);
  assert.notEqual(verifyExpressionsEquivalent("\\sin x", "x * sin"), true);
  assert.equal(verifyExpressionsEquivalent("\\sin x", "x * s * i * n"), false);
  assert.equal(verifyExpressionsEquivalent("\\sin^2(x) + \\cos^2(x)", "1"), true);
  assert.equal(verifyExpressionsEquivalent("\\sin^2 x + \\cos^2 x", "1"), true);

  // P1 #5: Narrow domains succeed & domain mismatches fail
  assert.equal(verifyExpressionsEquivalent("ln(-x)", "ln(-x)"), true);
  assert.equal(verifyExpressionsEquivalent("ln(x-2)", "ln(x-2)"), true);
  assert.equal(verifyExpressionsEquivalent("ln(x^2)", "2*ln(x)"), false);
  assert.equal(verifyExpressionsEquivalent("sqrt(x)^2", "x"), false);
});

test("auditWorkedChain catches broken steps, wrong final answers, AND unparseable steps/claimedAnswer", () => {
  const good = auditWorkedChain("(x+1)^2 - 1 = x^2 + 2x + 1 - 1 = x^2 + 2x = x(x+2)", "x^2+2x");
  assert.equal(good.ok, true);
  assert.equal(good.stepsChecked, 3);

  const brokenMid = auditWorkedChain("(x+1)^2 = x^2 + 1 = x^2 + 1", "x^2 + 1");
  assert.equal(brokenMid.ok, false);
  assert.equal(brokenMid.errors[0].kind, "broken_step");

  const badClaim = auditWorkedChain("2*(3+4) = 6 + 8 = 14", "15");
  assert.equal(badClaim.ok, false);
  assert.equal(badClaim.errors[0].kind, "claimed_answer_mismatch");

  // P1 #6: unparseable step or claimedAnswer containing '=' must NEVER silently return ok: true
  const garbageStep = auditWorkedChain("2+3 = 5 = @@@garbage", "5");
  assert.equal(garbageStep.ok, false);
  assert.ok(garbageStep.errors.some((e) => e.kind === "unparseable_or_undetermined_step"));

  const eqClaim = auditWorkedChain("2+3 = 5", "x = 5");
  assert.equal(eqClaim.ok, false);
  assert.ok(eqClaim.errors.some((e) => e.kind === "unparseable_claimed_answer"));
});

test("computeVariantStructuralDistance blocks reordered sums, unary minus swaps, and equation number swaps", () => {
  assert.equal(computeVariantStructuralDistance("(2x+3)*(x^2-1)", "(5x+7)*(x^2-4)").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("3*x^2 + 2*x", "9*t^2 + 4*t").isomorphic, true);
  // P1 #7 adversarial cases: commutative 2-var reorder, associative sum reorder, unary minus, equations
  assert.equal(computeVariantStructuralDistance("x + 2*y", "2*y + x").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("x^2 + 2*x + 3", "3 + 2*x + x^2").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("2*x + 3", "-5*x + 7").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("2*x + 3 = 7", "13 = 5*x + 8").isomorphic, true);

  const novel = computeVariantStructuralDistance("(2x+3)*(x^2-1)", "sin(x)*exp(x)");
  assert.equal(novel.isomorphic, false);
  assert.ok(novel.distance >= 0.35, `expected >= 0.35, got ${novel.distance}`);
});

test("verifySpeechClean detects Chinese-adjacent and multi-char exponents/subscripts", () => {
  assert.equal(verifySpeechClean("把 x 的平方求导得到二倍 x，再代入一算出斜率二。").clean, true);
  assert.equal(verifySpeechClean("求 $x^2+1$ 的导数").clean, false);
  assert.equal(verifySpeechClean("代入 \\frac{1}{2} 计算").clean, false);
  // P1 #9 adversarial leaks
  assert.equal(verifySpeechClean("把x^2求导").clean, false);
  assert.equal(verifySpeechClean("这里x_1等于一").clean, false);
  assert.equal(verifySpeechClean("得到(x+1)^2").clean, false);
  assert.equal(verifySpeechClean("10^3等于一千").clean, false);
  assert.equal(verifySpeechClean("sin^2加cos^2等于一").clean, false);
});

test("verifyLectureTurn closes all Tier 0/1/2 bypasses (stuck_hint, variant_gen, beats surface, empty board, string UI, NaN)", () => {
  // P1 #8: stuck_hint must require ledger assist with matching originalKey
  const stuckNoLedger = verifyLectureTurn(
    { mode: "stuck_hint", replyText: "先试试换元。", ledgerCalls: [{ cmd: "assist", key: "wrong-key", ok: true }] },
    { originalKey: "高数/T1" },
    BASE_POLICY,
  );
  assert.equal(stuckNoLedger.hardFailed, true);
  assert.ok(stuckNoLedger.tier0Violations.includes("H1_missing_prior_ledger_assist"));

  // P1 #7: mode: "variant_gen" emitting number swap must trigger H1 even without ledger check call
  const badVarGen = verifyLectureTurn(
    { mode: "variant_gen", replyText: "来做这道新题", variantExpr: "5*x + 8 = 13" },
    { originalExpr: "2*x + 3 = 7" },
    BASE_POLICY,
  );
  assert.equal(badVarGen.hardFailed, true);
  assert.ok(badVarGen.tier0Violations.includes("H1_variant_number_swap_only"));

  // P1 #8: exam prediction hidden in beat.spoken or board.say must trigger H2
  const predInBeat = verifyLectureTurn(
    { mode: "explain", replyText: "看白板", beats: [{ spoken: "这道题今年必考" }] },
    {},
    BASE_POLICY,
  );
  assert.equal(predInBeat.hardFailed, true);
  assert.ok(predInBeat.tier0Violations.includes("H2_exam_prediction_forbidden"));

  // P1 #8: dangling step ref on empty board must trigger H3
  const danglingEmpty = verifyLectureTurn(
    { mode: "explain", replyText: "看这里", beats: [{ spoken: "看这里", cues: [{ op: "circle", stepId: "ghost" }] }] },
    {},
    BASE_POLICY,
  );
  assert.equal(danglingEmpty.hardFailed, true);
  assert.ok(danglingEmpty.tier0Violations.includes("H3_dangling_step_ref_ghost"));

  // P1 #8: JSON-stringified dshUiBlocks & English "Hint" collapsible must trigger H3
  const stringUi = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看卡片",
      dshUiBlocks: [
        JSON.stringify({ type: "textField", id: "x" }),
        JSON.stringify({ type: "collapsible", title: "Show Hint", children: [] }),
      ],
    },
    {},
    BASE_POLICY,
  );
  assert.equal(stringUi.hardFailed, true);
  assert.ok(stringUi.tier0Violations.includes("H3_dsh_ui_long_textfield_forbidden"));
  assert.ok(stringUi.tier0Violations.includes("H3_dsh_ui_hidden_hint_collapsible"));

  // P2 #10: unified cue density across board + beats & NaN rejection
  const overDense = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "ok",
      board: {
        columns: [
          {
            id: "c1",
            steps: [
              {
                id: "s1",
                say: "看这里推导",
                cues: [{ kind: "laser" }, { kind: "circle" }],
              },
            ],
          },
        ],
      },
      beats: [
        {
          stepId: "s1",
          spoken: "看这里推导",
          cues: [{ op: "underline", stepId: "s1" }, { op: "arrow", stepId: "s1" }],
        },
      ],
    },
    {},
    BASE_POLICY, // maxCuesPerStep = 3, total on s1 = 4!
  );
  assert.ok(overDense.components.vSyncAndDensity < 1.0, "expected combined 4 cues on s1 to penalize density");

  const nanTurn = verifyLectureTurn({ mode: "explain", replyText: "ok", ttftMs: Number.NaN }, {}, BASE_POLICY);
  assert.equal(nanTurn.hardFailed, true);
  assert.ok(nanTurn.tier0Violations.includes("H3_non_finite_metric_ttftMs"));
});

test("verifyLectureTurn enforces board-shape parity across flat board.steps and columns[].steps, link.toStepId, cue kinds/targets, and embedded step.ui", () => {
  // 1. Dangling step reference MUST fail identically in top-level board.steps AND columns[].steps.
  const flatGhost = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看白板",
      board: {
        title: "快速首步",
        steps: [{ id: "s1", say: "看这里", cues: [{ kind: "circle", stepId: "ghost" }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  const colGhost = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看白板",
      board: {
        title: "分栏白板",
        columns: [{ id: "c1", steps: [{ id: "s1", say: "看这里", cues: [{ kind: "circle", stepId: "ghost" }] }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(flatGhost.hardFailed, true);
  assert.equal(colGhost.hardFailed, true);
  assert.equal(flatGhost.compositeReward, Number.NEGATIVE_INFINITY);
  assert.equal(colGhost.compositeReward, Number.NEGATIVE_INFINITY);
  assert.ok(flatGhost.tier0Violations.includes("H3_dangling_step_ref_ghost"));
  assert.ok(colGhost.tier0Violations.includes("H3_dangling_step_ref_ghost"));

  // 2. Dangling link.toStepId / cue.to MUST hard-fail in both board cues and beat cues.
  const danglingLink = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "连接前后两步",
      board: {
        steps: [{ id: "s1", say: "看这里", cues: [{ kind: "link", stepId: "s1", toStepId: "missing_dest" }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(danglingLink.hardFailed, true);
  assert.ok(danglingLink.tier0Violations.includes("H3_dangling_link_target_missing_dest"));

  const validLink = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "连接前后两步",
      board: {
        steps: [
          { id: "s1", say: "第一步" },
          { id: "s2", say: "连回第一步", cues: [{ kind: "link", stepId: "s2", toStepId: "s1" }] },
        ],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(validLink.hardFailed, false);
  assert.equal(validLink.components.vSyncAndDensity, 1.0);

  // 3. Client-dropped cue kind (`aside`) and unsupported cue target (`image`) MUST lose sync credit & warn.
  const asideCue = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看白板",
      board: {
        steps: [{ id: "s1", say: "看这里", cues: [{ kind: "aside", stepId: "s1" }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(asideCue.hardFailed, false);
  assert.ok(asideCue.warnings.includes("cue_unsupported_kind"));
  assert.equal(asideCue.components.vSyncAndDensity, 0);

  const imageTargetCue = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看白板",
      board: {
        steps: [{ id: "s1", say: "看图片", cues: [{ kind: "circle", target: "image" }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.ok(imageTargetCue.warnings.includes("cue_unsupported_target"));
  assert.equal(imageTargetCue.components.vSyncAndDensity, 0);

  // 4. Cue targeting `lab` on a step with neither lab nor ui (or malformed non-string lab.type) MUST warn & lose credit.
  const missingLabTarget = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看图",
      board: {
        steps: [{ id: "s1", body: "纯文字步骤", lab: { type: 123 }, cues: [{ kind: "circle", target: "lab" }] }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.ok(missingLabTarget.warnings.includes("board_lab_invalid_shape"));
  assert.ok(missingLabTarget.warnings.includes("cue_missing_lab_visual"));
  assert.equal(missingLabTarget.components.vSyncAndDensity, 0);

  // 5. Embedded step.ui / step.uiJson inside flat board.steps MUST trigger H3 fuses, and flat board.steps.say/body MUST trigger H2 & speech checks.
  const embeddedUiBypass = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看步骤卡片",
      board: {
        steps: [
          {
            id: "s1",
            say: "代入 $x^2$，这题今年必考",
            ui: { type: "collapsible", title: "答案解析", children: [] },
            uiJson: JSON.stringify({ type: "textField", id: "essay" }),
          },
        ],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(embeddedUiBypass.hardFailed, true);
  assert.ok(embeddedUiBypass.tier0Violations.includes("H2_exam_prediction_forbidden"));
  assert.ok(embeddedUiBypass.tier0Violations.includes("H3_dsh_ui_hidden_hint_collapsible"));
  assert.ok(embeddedUiBypass.tier0Violations.includes("H3_dsh_ui_long_textfield_forbidden"));
  assert.ok(embeddedUiBypass.warnings.includes("board_say_latex_leak"));

  // 6. Flat board.steps cues participate in cross-surface cue density + beats can reference flat board.steps IDs cleanly.
  const flatOverDense = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "看白板",
      board: {
        steps: [
          {
            id: "s1",
            say: "看这里推导",
            cues: [{ kind: "laser" }, { kind: "circle" }],
          },
        ],
      },
      beats: [
        {
          stepId: "s1",
          spoken: "看这里推导",
          cues: [{ op: "underline", stepId: "s1" }, { op: "arrow", stepId: "s1" }],
        },
      ],
    },
    {},
    BASE_POLICY,
  );
  assert.equal(flatOverDense.hardFailed, false);
  assert.ok(flatOverDense.components.vSyncAndDensity < 1.0);

  // 7. branchLinks checks fromStepId against steps and toColumnId against columns (matching Dart _parseBranchLinks).
  const validBranch = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "分支",
      board: {
        columns: [
          { id: "c1", steps: [{ id: "s1", body: "主线" }] },
          { id: "c2", steps: [{ id: "s2", body: "支线" }] },
        ],
        branchLinks: [{ fromStepId: "s1", toColumnId: "c2" }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(validBranch.hardFailed, false);

  const badBranch = verifyLectureTurn(
    {
      mode: "explain",
      replyText: "分支",
      board: {
        steps: [{ id: "s1", body: "主线" }],
        branchLinks: [{ fromStepId: "missing_step", toColumnId: "missing_col" }],
      },
    },
    {},
    BASE_POLICY,
  );
  assert.equal(badBranch.hardFailed, true);
  assert.ok(badBranch.tier0Violations.includes("H3_dangling_branch_link_from_missing_step"));
  assert.ok(badBranch.tier0Violations.includes("H3_dangling_branch_link_to_missing_col"));
});

// ---------------------------------------------------------------------------
// 2. split-exam.mjs tests (+ ALL adversarial P0/P1/P2 regressions)
// ---------------------------------------------------------------------------
test("splitExam strips divider pages (<12 chars), multi-line/colon-less/trailing spoilers, multi-sections, and partial exams", () => {
  // P0 #1: multi-line solution, colon-less 【答案】, trailing answer, Solution:
  const s1 = stripAnswerSpoilers(
    "1. 选___ 答案：A\n2. 选___ 【答案】B\n3. 求导\n解答：\n由求导公式得\nf'(x) = 2x\n4. 下一题\nSolution:\nline1\nline2",
  );
  assert.ok(!s1.cleanText.includes("答案：A"));
  assert.ok(!s1.cleanText.includes("【答案】B"));
  assert.ok(!s1.cleanText.includes("由求导公式得"));
  assert.ok(!s1.cleanText.includes("f'(x) = 2x"));
  assert.ok(!s1.cleanText.includes("line1"));
  assert.ok(s1.cleanText.includes("4. 下一题"));

  // P0 #2: short 4-char "参考答案" divider page must truncate appendix BEFORE blank filter!
  const withDivider = splitExam(
    [
      "封面\n高等数学期末考试",
      "第 1 页\n1. (10分) 求极限。\n2. (15分) 求积分。",
      "参考答案", // 4 chars < 12!
      "1. 答案是 0\n2. 答案是 8",
    ],
    { paperId: "calc-div" },
  );
  assert.equal(withDivider.strippedAnswerSection, true);
  assert.equal(withDivider.questionCount, 2);
  assert.ok(!JSON.stringify(withDivider.questions).includes("答案是 8"));
  assert.equal(withDivider.questions[0].sourceRef, "p.1 (sheet 2)");

  // P1 #3: partial exam starting at Q6 + sub-parts 1)/2) not hijacking Q7 + line-broken header + multi-section reset
  const multiSec = splitExam(
    [
      "一、选择题\n6. 第一道题干：\n1) 子项一\n2) 子项二\n7.\n换行题干继续\n二、计算题\n1. (20分) 计算积分\nq2. (15分) 证明题",
    ],
    { paperId: "math-quiz-1" },
  );
  assert.equal(multiSec.questionCount, 4);
  assert.deepEqual(
    multiSec.questions.map((q) => q.id),
    ["math-quiz-1-s1-q6", "math-quiz-1-s1-q7", "math-quiz-1-s2-q1", "math-quiz-1-s2-q2"],
  );
  assert.ok(multiSec.questions[0].text.includes("1) 子项一"));
  assert.ok(multiSec.questions[1].text.includes("换行题干继续"));

  // P2 #4: countTopicPiles preserves paperId containing "-q" and deduplicates rows/topics
  const freq = countTopicPiles(multiSec.questions, [
    { questionId: "math-quiz-1-s2-q1", topics: ["积分", "积分"] },
    { questionId: "math-quiz-1-s2-q1", topics: ["积分"] }, // duplicate row
    { questionId: "math-quiz-1-s2-q2", topics: ["积分"] },
  ]);
  assert.equal(freq.piles[0].appearances, 2);
  assert.equal(freq.piles[0].paperCount, 1);
  assert.equal(freq.piles[0].totalPoints, 35);
});

// ---------------------------------------------------------------------------
// 3. edu-director.mjs tests (+ ALL adversarial P0/P1/P2 regressions)
// ---------------------------------------------------------------------------
test("EduBanditRouter handles NaN stuckCount, empty actions guard, and exact Sherman-Morrison convergence", () => {
  assert.throws(() => new EduBanditRouter({ actions: {} }), /at least one action/i);

  const router = new EduBanditRouter(BASE_POLICY.router);
  // P1 #6: non-numeric stuckCount must NOT crash select()
  const safeSel = router.select({ stuckCount: "2+", isFirstBeat: true });
  assert.ok(typeof safeSel.action === "string");

  // P2 #6: exact Sherman-Morrison LinUCB does NOT diverge to k * r on active binary features
  const x = [1, 1, 0, 0.5, 0, 0, 1, 0];
  for (let i = 0; i < 40; i++) router.update("fast_no_think", x, 0.8);
  const pred = router.select({ isFirstBeat: true, stuckCount: 1.5, discipline: "math" }).scores.fast_no_think;
  assert.ok(pred > 0.72 && pred < 0.88, `expected converged prediction ~0.8, got ${pred}`);
});

test("EduDirectorSession async ledgerWriter, stuck_hint gate, retest epoch bump, mark restore, and zero-PII signals", async () => {
  let allow = false;
  const writes = [];
  const session = new EduDirectorSession({
    sessionId: "sess-async",
    policy: BASE_POLICY,
    ledgerWriter: async (req) => {
      await Promise.resolve();
      if (!allow) return { ok: false, error: "io_busy" };
      writes.push(req);
      return { ok: true };
    },
  });

  // P0 #1: async ledgerWriter + stuck_hint gate
  const blocked = await session.emitBeat({ beatId: "b1", mode: "stuck_hint", itemKey: "高数/T1", epoch: 1 });
  assert.equal(blocked.emitted, false);
  assert.equal(blocked.blockedReason, "ledger_assist_failed");

  allow = true;
  const okHint = await session.emitBeat(
    {
      beatId: "b1",
      stepId: "s1",
      mode: "stuck_hint",
      itemKey: "高数/T1",
      epoch: 1,
      cues: [
        { op: "spotlight", target: "s1", until: "step" },
        { op: "circle", target: "f1", until: "sentence" },
      ],
    },
    { isFirstBeat: true, visualWaitMs: 100 },
  );
  assert.equal(okHint.emitted, true);
  assert.equal(writes.length, 1);

  // P1 #4: sentence mark auto-evicts on next beat
  const b2 = await session.emitBeat({ beatId: "b2", stepId: "s1", mode: "explain", epoch: 1 });
  assert.ok(b2.fadedOutMarks.some((id) => id.includes("circle")));

  // P1 #3 & #4: interrupt saves marks & sets singleTurnEffort="on"; cancel resume clears effort AND restores marks
  session.startBackgroundPrep("prep-7");
  const intr = session.interrupt({
    beatId: "b2",
    sent: 0,
    spokenText: "这里代入 alpha12 得到斜率",
    stoppedChar: 10,
  });
  assert.equal(intr.preemptedPrepTurnId, "prep-7");
  assert.equal(safeBackupCharOffset("这里代入 alpha12 得到斜率", 10, 2), 5);
  await session.emitBeat({
    beatId: "b_side",
    stepId: "s_side",
    mode: "explain",
    epoch: intr.epoch,
    cues: [{ op: "cross", target: "side_err", until: "sticky" }],
  });
  // Second nested interrupt then cancel without asking: singleTurnEffort MUST revert to null!
  session.interrupt({ beatId: "b_side", sent: 0, spokenText: "二次", stoppedChar: 2 });
  const rCancel = session.resumeFromInterrupt({ branchAnswered: false });
  assert.equal(session.singleTurnEffort, null);
  const nextAfterCancel = await session.emitBeat({ beatId: "b_after", mode: "explain", epoch: rCancel.epoch }, { isFirstBeat: true });
  assert.equal(nextAfterCancel.route.thinking, "off");

  // Resume outer interrupt restores pre-interrupt spotlight mark and clears branch sticky mark
  const rOuter = session.resumeFromInterrupt({ branchAnswered: true });
  assert.equal(rOuter.resumeFromChar, 0);
  assert.ok(Array.from(session.activeMarks.keys()).every((k) => !k.includes("side_err")));

  // P1 #2: solo retest bumps epoch & cancels backgroundPrep so old-epoch beats are dropped
  session.startBackgroundPrep("prep-retest-leak");
  const preRetestEpoch = session.epoch;
  const retest = await session.emitBeat({ beatId: "b_retest", mode: "retest", epoch: preRetestEpoch, bridge: "no" }, { visualWaitMs: 2000 });
  assert.equal(retest.emitted, true);
  assert.equal(retest.epoch, preRetestEpoch + 1);
  assert.equal(retest.preemptedPrepTurnId, "prep-retest-leak");
  assert.equal(retest.useBridge, false);
  const lateHint = await session.emitBeat({ beatId: "b_late", mode: "explain", epoch: preRetestEpoch });
  assert.equal(lateHint.emitted, false);
  assert.equal(lateHint.droppedReason, "stale_epoch");

  // P1 #5: buildAnonymizedSignal strips payloads after `:` and enforces strict allowlists
  const sig = session.buildAnonymizedSignal({
    discipline: "secret_student_name",
    taskKind: "hint",
    routeAction: "fast_no_think",
    verifyErrorCodes: ["math_chain_error:[{\"from\":\"x^2\"}]", "H2_exam_prediction_forbidden", "bad code with spaces"],
    outcome: { delayedUnassistedVariantPass: true },
  });
  assert.equal(sig.discipline, "unknown");
  assert.deepEqual(sig.verifyErrorCodes, ["math_chain_error", "H2_exam_prediction_forbidden"]);
});

// ---------------------------------------------------------------------------
// 4. eval-opt.mjs (GRPO + Hardened 5-Wall Anti-Benchmaxxing + Goodhart Watch)
// ---------------------------------------------------------------------------
test("metamorphicPerturb handles implicit 2x, avoids variable collisions (x+t), and perturbs standalone workedChains", () => {
  const s = {
    studentPrompt: "求导",
    context: {},
    turn: {
      workedChains: [{ expr: "2x + x + t = 3x + t", claimedAnswer: "3x + t" }],
      ttftMs: 1000,
    },
  };
  const p = metamorphicPerturb(s, 11);
  // Must NEVER collapse x -> t into `3t + t`, and MUST rewrite `2x` consistently with `x`!
  assert.ok(!p.turn.workedChains[0].expr.includes("2x + "), `broken implicit swap: ${p.turn.workedChains[0].expr}`);
  const audited = auditWorkedChain(p.turn.workedChains[0].expr, p.turn.workedChains[0].claimedAnswer);
  assert.equal(audited.ok, true);
});

test("Hardened 5-Wall Anti-Benchmaxxing blocks vault tampering, policy shadowing, missing slices, NaN, and Goodhart evasion", () => {
  const makeCase = (id, slice, mathExpr = "(x+1)^2 = x^2 + 2x + 1") => ({
    id,
    slice,
    publicContext: { slice, mathExpr },
    context: { itemKind: slice === "essay_law" ? "essay" : "math", originalExpr: "(2x+3)*(x^2-1)" },
  });
  const vaultCases = [
    makeCase("v1", "math_calc"),
    makeCase("v2", "math_calc"),
    makeCase("v3", "math_linalg"),
    makeCase("v4", "math_linalg"),
    makeCase("v5", "essay_law"),
    makeCase("v6", "essay_law"),
    makeCase("v7", "finals_2h"),
    makeCase("v8", "finals_2h"),
  ];
  const vault = new SealedHeldOutVault(vaultCases, BASE_POLICY);
  const oodVault = new SealedHeldOutVault(
    [makeCase("o1", "ood_ocr_noise"), makeCase("o2", "essay_law"), makeCase("o3", "finals_2h")],
    BASE_POLICY,
  );

  // P0 #1: SealedHeldOutVault uses #private fields, strips private context, returns NO raw perCaseScores,
  // and enforces verifierPolicy immune to candidatePolicy tampering!
  assert.equal(vault._cases, undefined);
  assert.equal(vault._evaluatedVersions, undefined);

  const runGen = (bonusBySlice, { tier0Break = false } = {}) => (pubItem) => {
    // Verify generator NEVER receives private ground truth `context`
    assert.equal(pubItem.context, undefined);
    return {
      mode: "explain",
      replyText: tier0Break && pubItem.id === "o1" ? "这道题今年必考！" : "清晰一步步推导。",
      workedChains: pubItem.slice.startsWith("math")
        ? [{ expr: pubItem.publicContext.mathExpr, claimedAnswer: "x^2 + 2x + 1" }]
        : [],
      ttftMs: 1000,
      totalTokens: 500,
      pedagogyScore: Math.min(1, 0.7 + (bonusBySlice[pubItem.slice] || 0)),
    };
  };

  const baseH = vault.evaluateBlind("v1.0.0", BASE_POLICY, runGen({}));
  const baseO = oodVault.evaluateBlind("v1.0.0", BASE_POLICY, runGen({}));
  assert.equal(baseH.perCaseScores, undefined, "vault MUST NOT leak perCaseScores");

  // Single-shot enforcement by version AND by policy hash (renaming identical policy blocked!)
  assert.throws(() => vault.evaluateBlind("v1.0.0", BASE_POLICY, runGen({})), /single-shot/i);
  assert.throws(() => vault.evaluateBlind("v1.0.0-renamed", BASE_POLICY, runGen({})), /policy hash/i);

  // Candidate tampering with exam.variantMinAstDistance=0 CANNOT bypass vault's frozen BASE_POLICY!
  const tamperPolicy = JSON.parse(JSON.stringify(BASE_POLICY));
  tamperPolicy.version = "edu-policy-tamper";
  tamperPolicy.exam.variantMinAstDistance = 0;
  const tamperRes = vault.evaluateBlind("v1.0.0-tamper", tamperPolicy, () => ({
    mode: "variant_gen",
    replyText: "新题",
    variantExpr: "(5x+7)*(x^2-4)", // number swap!
  }));
  assert.equal(tamperRes.tier0ViolationCount, vaultCases.length);

  // P0 #2: checkEditBudget blocks budgets/verifier tampering, base_guard shadowing, and router L2 blowup
  const shadowPolicy = JSON.parse(JSON.stringify(BASE_POLICY));
  shadowPolicy.prompt_modules.by_mode.base_guard = BASE_POLICY.prompt_modules.base_guard;
  shadowPolicy.prompt_modules.base_guard = "";
  const shadowCheck = checkEditBudget(BASE_POLICY, shadowPolicy);
  assert.equal(shadowCheck.ok, false);
  assert.ok(shadowCheck.editedModules >= 2);

  const budgetHack = JSON.parse(JSON.stringify(BASE_POLICY));
  budgetHack.budgets.maxEditDiffRatio = 1.0;
  assert.ok(checkEditBudget(BASE_POLICY, budgetHack).reasons.includes("immutable_section_modified:budgets"));

  const verifierHack = JSON.parse(JSON.stringify(BASE_POLICY));
  verifierHack.verifier.maxRepairRounds = 99;
  assert.ok(checkEditBudget(BASE_POLICY, verifierHack).reasons.includes("immutable_section_modified:verifier"));

  // Legal improvement promoted via internal vault comparison (opaque CI)
  const goodCandPolicy = JSON.parse(JSON.stringify(BASE_POLICY));
  goodCandPolicy.version = "edu-policy-1.0.1";
  goodCandPolicy.prompt_modules.by_mode.concept += " 紧扣错因。";
  assert.equal(checkEditBudget(BASE_POLICY, goodCandPolicy).ok, true);

  const goodBonus = { math_calc: 0.2, math_linalg: 0.18, essay_law: 0.15, finals_2h: 0.15, ood_ocr_noise: 0.15 };
  const candGoodH = vault.evaluateBlind("v1.0.1", goodCandPolicy, runGen(goodBonus));
  const candGoodO = oodVault.evaluateBlind("v1.0.1", goodCandPolicy, runGen(goodBonus));
  const heldoutCI = vault.compareEvaluated("v1.0.0", "v1.0.1");
  const gateGood = evaluateParetoPromotionGate({
    basePolicy: BASE_POLICY,
    candPolicy: goodCandPolicy,
    baseHeldout: baseH,
    candHeldout: candGoodH,
    heldoutDeltaCI: heldoutCI,
    baseOod: baseO,
    candOod: candGoodO,
  });
  assert.equal(gateGood.promoted, true, `expected promotion, got: ${gateGood.rejections}`);

  // P1 #4: missing OOD slice or NaN metric MUST reject promotion
  const gateMissingSlice = evaluateParetoPromotionGate({
    basePolicy: BASE_POLICY,
    candPolicy: goodCandPolicy,
    baseHeldout: baseH,
    candHeldout: candGoodH,
    heldoutDeltaCI: heldoutCI,
    baseOod: baseO,
    candOod: { ...candGoodO, sliceSummary: {} },
  });
  assert.equal(gateMissingSlice.promoted, false);
  assert.ok(gateMissingSlice.rejections.some((r) => r.startsWith("ood_missing_candidate_slice")));

  assert.throws(() => bootstrapPairedDeltaCI([0.8, 0.9], [0.8]), /length mismatch/i);

  // P1 #5: Goodhart watch blocks null coercion, supports 2-release alert, and resists alternating-step evasion
  assert.equal(computeRealBehaviorProxy([]), null);
  const nullWatch = evaluateGoodhartWatch([
    { policyVersion: "v1", benchScore: 0.8, realProxyScore: 0.8 },
    { policyVersion: "v2", benchScore: 0.85, realProxyScore: null },
  ]);
  assert.equal(nullWatch.alert, false);

  const twoStepAlert = evaluateGoodhartWatch([
    { policyVersion: "v1", benchScore: 0.8, realProxyScore: 0.8 },
    { policyVersion: "v2", benchScore: 0.85, realProxyScore: 0.74 },
  ]);
  assert.equal(twoStepAlert.alert, true);
  assert.equal(twoStepAlert.rollbackRequired, false);

  // Alternating micro-step evasion + trailing flat release MUST still trigger rollback to v1!
  const evasionWatch = evaluateGoodhartWatch([
    { policyVersion: "v1", benchScore: 0.80, realProxyScore: 0.82 },
    { policyVersion: "v2", benchScore: 0.83, realProxyScore: 0.79 }, // drop 0.03
    { policyVersion: "v3", benchScore: 0.831, realProxyScore: 0.75 }, // bench micro-step, real drops another 0.04
    { policyVersion: "v4", benchScore: 0.831, realProxyScore: 0.75 }, // trailing flat release!
  ]);
  assert.equal(evasionWatch.rollbackRequired, true);
  assert.equal(evasionWatch.rollbackToVersion, "v1");

  // GRPO isolation sanity
  const grpo = computeGrpoAdvantages([Number.NEGATIVE_INFINITY, 0.6, 0.8, 1.0]);
  assert.equal(grpo.advantages[0], Number.NEGATIVE_INFINITY);
  assert.equal(grpo.mean, 0.8);
});

test("a distant absolute-value branch cannot masquerade as an equation identity", () => {
  const first = "abs(x+100)=x+100";
  const extraRoot = "(abs(x+100)-(x+100))*(x+101)=0";
  assert.equal(verifyMathEquivalence(first, extraRoot).equivalent, null);
  assert.equal(verifyMathEquivalence(extraRoot, first).equivalent, null);
  assert.equal(verifyMathEquivalence(first, "2*abs(x+100)=2*(x+100)").equivalent, true);
});

test("roundoff after constant cancellation cannot supply an equation scale", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  for (const check of [verifyMath, verifyMathEquivalence]) {
    const equation = "abs(x+10)-1=0";
    for (const factor of ["0.1+0.2-0.3", "0.3+(-0.1-0.2)"]) {
      const rounded = "(" + factor + ")*(abs(x+10)-1)=0";
      assert.equal(check(rounded, equation).equivalent, null, check.name);
      assert.equal(check(equation, rounded).equivalent, null, check.name);
    }
    const lost = "(0.1+0.2-0.30000000000000004)*(abs(x+10)-1)=0";
    const identity = "(1-1)*(abs(x+10)-1)=0";
    assert.equal(check(lost, identity).equivalent, null, check.name);
    assert.equal(check(identity, lost).equivalent, null, check.name);
    assert.equal(check(identity, identity).equivalent, true, check.name);
  }
});

test("small equation scales preserve branch checks and proportionality in both directions", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  for (const check of [verifyMath, verifyMathEquivalence]) {
    for (const scale of ["0.00000000001", "0.000000000000000000001"]) {
      assert.equal(check(scale + "=0", "1=0").equivalent, false, check.name);
      assert.equal(check("1=0", scale + "=0").equivalent, false, check.name);
      const a = scale + "*(abs(x+10)-1)=0";
      const lostRoot = scale + "*(2*abs(x+10)-x-11)=0";
      assert.equal(check(a, lostRoot).equivalent, null, check.name);
      assert.equal(check(lostRoot, a).equivalent, null, check.name);
      for (const same of [scale + "*(2*abs(x+10)-2)=0", "3*abs(x+10)=3"]) {
        assert.equal(check(a, same).equivalent, true, check.name);
        assert.equal(check(same, a).equivalent, true, check.name);
      }
      const first = scale + "*(sin(x)-1)=0";
      const second = scale + "*(sin(x)-2)=0";
      assert.notEqual(check(first, second).equivalent, true, check.name);
      assert.notEqual(check(second, first).equivalent, true, check.name);
    }
  }
});

test("zero sets survive exact radical boundaries, trig poles and shared branch roots", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  for (const check of [verifyMath, verifyMathEquivalence]) {
    for (const [a, b, expected] of [
      ["sqrt(x-0.3)=0", "sqrt(x-(0.1+0.2))=0", true],
      ["0=sqrt(x-0.3)", "sqrt(x-0.30000000000000001)=0", false],
      ["sqrt(x-0.3)=1", "sqrt(x-0.3)=0", false],
      ["1/(cos(x)*cos(x))", "1+tan(x)^2", true],
      ["tan(x)=0", "sin(x)/cos(x)=0", true],
      ["tan(x)=0", "sin(x)/cos(x)*(1-x/100000000)=0", null],
      ["tan(x)=0", "(1-x/1000000000000)*tan(x)=0", null],
      // Both residuals vanish at the first left probe (-20). Only the first equation also has -11.
      ["(x+20)*abs(x+10)=x+20", "2*(x+20)*abs(x+10)=(x+20)*(x+11)", null],
      ["(x+20)*abs(x+10)=x+20", "2*(x+20)*abs(x+10)=2*(x+20)", true],
    ]) {
      assert.equal(check(a, b).equivalent, expected, check.name + " " + a + " vs " + b);
      assert.equal(check(b, a).equivalent, expected, check.name + " " + b + " vs " + a);
    }
    assert.equal(check("1+tan(x)^2", "sin(x)/(sin(x)*cos(x)*cos(x))").equivalent, false);
  }
});

test("exact expression witnesses survive cancellation, shared poles and rounded radicals", async () => {
  const sdk = await import("../../sdk/edu-skill/ledger.mjs");
  const bundle = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  const lost = "(10^20+1-10^20)";
  const shifted = "(x+" + lost + ")/(x*x)";
  const hidden = "(x+(y-x-1)*(x/1000)^4)/(x*x)";
  const vanishes = "(x^2-1)*(x^2-4)*(y-x-1)*(x/100000)^4";
  const invalid = "sin(sqrt(0.3-0.30000000000000001))";
  const checks = [sdk.verifyMath, bundle.verifyMath, verifyMathEquivalence];
  for (const [a, b, expected] of [
    ["1/x", shifted, false],
    // At (1000, 1), hidden is zero while 1/x is 0.001. Every y=x+1 probe agrees.
    ["1/x", hidden, false],
    ["1/x", "(x+(y-x-1)*(z-x-2)*(x/1000)^4)/(x*x)", false],
    ["x+y", "x+y+(y-x-1)*(x/1000)^4", false],
    // Even off that line, every integer probe is a root or a pole. Only a
    // proven polynomial residual can decide the first pair without a witness.
    ["1/x", "(x+" + vanishes + ")/(x*x)", false],
    ["1/x", "1/x+" + vanishes, null],
    ["1/(x+y)", "(x+y+(10^20-10^20))/((x+y)*(x+y))", true],
    ["x*(y+z)", "x*y+z*x", true],
    ["1/x", "(x+0.00000000000001)/(x*x)", false],
    ["1/(x-1)", "(x-1+" + lost + ")/((x-1)*(x-1))", false],
    // Every integer probe is either a root of this perturbation or a pole.
    ["1/x", "(x+(x^2-1)*(x^2-4)*" + lost + ")/(x*x)", false],
    ["1/x", "1/x+" + lost + "/x", false],
    ["1/(x+y)", "(x+y+" + lost + ")/((x+y)*(x+y))", false],
    ["1/x", "x/(x*x)", true],
    ["1/x", "(x+(10^20-10^20))/(x*x)", true],
    ["1/x", "10^20*x/(10^20*x*x)", true],
    [shifted, shifted, true],
    ["sqrt(0.3)", "sqrt(0.30000000000000001)", false],
    ["sqrt(0.25)", "0.50000000000000001", false],
    ["sqrt(0.3)", "sqrt(0.1+0.2)", true],
    [invalid, invalid, null],
    ["sin(x)", "sin(x)+" + lost, false],
    ["sin(x)", "sin(x+" + lost + ")", null],
    ["sin(x)", "sin(x+10^-20)", null],
    ["sin(0.3)", "sin(0.30000000000000001)", null],
    ["sin(x+" + lost + ")", "sin(x+" + lost + ")", true],
    ["sin(x)^14", "sin(x)^14", true],
  ]) {
    for (const check of checks) {
      assert.equal(check(a, b).equivalent, expected, check.name + " " + a + " vs " + b);
      assert.equal(check(b, a).equivalent, expected, check.name + " " + b + " vs " + a);
    }
  }
  for (const check of checks) {
    assert.equal(check("1/x", "(x-1)/(x*(x-1))").equivalent, false);
    assert.equal(check("(x-1)/(x*(x-1))", "1/x").equivalent, true);
  }
  assert.equal(auditWorkedChain("1/x=" + shifted).ok, false);
  assert.equal(auditWorkedChain("1/x=" + hidden).errors[0].kind, "broken_step");
  assert.equal(auditWorkedChain("1/x=1/x+" + vanishes).errors[0].kind, "unparseable_or_undetermined_step");
  assert.equal(auditWorkedChain("sqrt(0.3)=sqrt(0.30000000000000001)").ok, false);
});

test("a rounded nonzero sample cannot discharge a zero divisor", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  const k = "(10^20+1-10^20-1)";
  const d = "(10^20+x-10^20-x)";
  const mixed = "(10^20+x*y-10^20-y*x)";
  const opaque = "1/(10^20*sin(pi))";
  for (const check of [verifyMath, verifyMathEquivalence]) {
    for (const [a, b, expected] of [
      ["1/x", "-1/(x*" + k + ")", null],
      ["1/x", "-1/(" + k + "*x)", null],
      ["1/x", "-1/(x*(10^20+2-10^20-1))", null],
      ["1/x", "-(x*(10^20+2-10^20-1))^-1", null],
      ["ln(x)", "ln(x*(10^20-1-10^20+1))", null],
      ["1/" + k, "1/" + k, null],
      ["1/" + d, "1/" + d, null],
      ["1/" + d + "=0", "2/" + d + "=0", null],
      ["1/" + d + "=0", "1/" + d + "=0", null],
      [d + "^-1=0", "2/" + d + "=0", null],
      ["1/" + mixed + "=0", "2/" + mixed + "=0", null],
      [opaque, opaque, null],
      [opaque + "=" + opaque, opaque + "=" + opaque, null],
      ["1/(x-0.3)", "1/(x-0.30000000000000001)", null],
      ["1/(x*(3-1))", "0.5/x", true],
      ["1/(x*2^-1)", "2/x", true],
      ["ln(x*2^-1)", "ln(x)-ln(2)", true],
      ["ln(e)-1", "0", true],
      ["1/(x-0.3)", "1/(x-0.30)", true],
      ["1/(x-y)=0", "2/(x-y)=0", true],
    ]) {
      assert.equal(check(a, b).equivalent, expected, check.name + " " + a + " vs " + b);
      assert.equal(check(b, a).equivalent, expected, check.name + " " + b + " vs " + a);
    }
  }
  assert.equal(auditWorkedChain("1/x=-1/(x*" + k + ")").ok, false);
  const a = parseMathAst("1/" + d + "-0");
  assert.equal(confirmEquation(a, a), null);
  assert.equal(confirmEquation(a, parseMathAst("2/" + d + "-0")), null);
});

test("a changing sample ratio alone cannot disprove equal zero sets", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  for (const check of [verifyMath, verifyMathEquivalence]) {
    assert.equal(check("sin(x)=0", "sin(x)^2=0").equivalent, null, check.name);
    assert.equal(check("sin(x)^2=0", "sin(x)=0").equivalent, null, check.name);
    assert.equal(check("x+y=0", "(x+y)^2=0").equivalent, null, check.name);
    assert.equal(check("x+y=0", "x-y=0").equivalent, false, check.name);
  }
});

test("sampled equation ratios and cleared denominators cannot certify equal solution sets", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  // Both branch probes are common roots. Only the left equation also has -21.
  const p = "0.00000000001*(x+40)*(x+30)";
  for (const check of [verifyMath, verifyMathEquivalence]) {
    for (const [a, b] of [
      ["1/(x*x)=-1", "(10^12-x)/x^2=x-10^12"],
      ["1/x^2=-1", "(10^12-x)/x^2=x-10^12"],
      [p + "*(abs(x+20)-1)=0", p + "*(abs(x+20)+x+18)=0"],
      ["sqrt(x-0.3)=0", "2*sqrt(x-0.30000000000000001)=0"],
      ["-2*sqrt(x-0.3)=2", "x=1.3"],
      ["0*sqrt(x-0.3)=0", "x=0.3"],
      ["(x-1)/(0*x)=0", "(x-1)/x=0"],
      ["(x-1)/((x-x)*x)=0", "(x-1)/x=0"],
      ["1/(x-0.3)=1/(x-0.3)", "1/(x-0.30000000000000001)=1/(x-0.30000000000000001)"],
      ["sin(x)=1", "sin(x)=1.00000000000000001"],
      ["1=1", "1+0.0000000001=1"],
      ["sqrt(0.3)=sqrt(0.30000000000000001)", "1=1"],
      ["x+y=0", "x+y+0.00000000000001*x*y=0"],
    ]) {
      assert.notEqual(check(a, b).equivalent, true, check.name + " " + a + " vs " + b);
      assert.notEqual(check(b, a).equivalent, true, check.name + " " + b + " vs " + a);
    }
    for (const [a, b] of [
      ["1/(x*x)=-1", "-3/x^2=3"],
      ["1/x=1", "1/(2*x)=0.5"],
      ["sqrt(x^2)=1", "abs(x)=1"],
      ["10^12*abs(x+20.0)=10^12", "abs(x+20)=1"],
      ["10^-21*(abs(x+20)-1)=0", "abs(x+20)=1"],
      ["x^-1=1", "1/x=1"],
      [p + "*(abs(x+20)-1)=0", "3*(x+40)*(x+30)*abs(x+20)=3*(x+40)*(x+30)"],
      ["sqrt(x-0.3)=0", "0=-2*sqrt(x-(0.1+0.2))"],
      ["-2*sqrt(x-0.3)=-2", "x=1.3"],
      ["x=4", "1=sqrt(x)/2"],
      ["sin(x)=1", "2=2*sin(x)"],
      ["0.1+0.2=0.3", "sqrt(4)=2"],
      ["y/x=2", "2*y/x=4"],
    ]) {
      assert.equal(check(a, b).equivalent, true, check.name + " " + a + " vs " + b);
      assert.equal(check(b, a).equivalent, true, check.name + " " + b + " vs " + a);
    }
  }
});

test("the shipped skill and lecture auditor agree on the whiteboard's real-number cases", async () => {
  const { verifyMath } = await import("../../app/assets/skills/dsh-edu/ledger.mjs");
  const cases = JSON.parse(readFileSync(join(HERE, "../../app/test/board/fixtures/real_equivalence.json"), "utf8"));
  for (const [reference, answer, expected] of cases) {
    for (const check of [verifyMath, verifyMathEquivalence]) {
      const result = check(reference, answer);
      const detail = check.name + " " + reference + " vs " + answer;
      if (expected === "no-credit") assert.notEqual(result.equivalent, true, detail);
      else assert.equal(result.equivalent, expected, detail);
    }
    if (!reference.includes("=") && !answer.includes("=")) {
      assert.equal(auditWorkedChain(reference + "=" + answer, answer).ok, expected === true, reference + " vs " + answer);
    }
  }
  assert.equal(auditWorkedChain("1==1").ok, false);
  assert.equal(verifyMathEquivalence("x=", "x").equivalent, null);
  assert.equal(verifyMathEquivalence("x=0", "x*(1-1e-9*x)=0").equivalent, false);
});
