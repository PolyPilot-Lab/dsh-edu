import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { hasStemLab } from "../edu-opt/stem-contract.mjs";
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
  // Unary minus vs binary subtraction canonicalization parity
  assert.equal(computeVariantStructuralDistance("3 - x", "-x + 3").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("1 - x^2", "-x^2 + 1").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("x - y = 5", "-y + x = 8").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("x^2 + 2*x + 3", "-x^2 + 5*x + 7").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("sin(x)", "-sin(x)").isomorphic, true);
  assert.equal(computeVariantStructuralDistance("-(a + b) + c", "c - a - b").isomorphic, true);
  // Symmetric variable injections when specializing / dropping an alphabetically earlier parameter
  const specialized = computeVariantStructuralDistance("a + sin(x^2 + 1)", "sin(x^2 + 1)");
  assert.equal(specialized.distance, 0.25);
  assert.equal(
    computeVariantStructuralDistance("sin(x^2 + 1)", "a + sin(x^2 + 1)").distance,
    specialized.distance,
  );
  const specializedPoly = computeVariantStructuralDistance(
    "a + (2*x + 3)*(x^2 - 1)",
    "5 + (7*x + 11)*(x^2 - 4)",
  );
  assert.equal(specializedPoly.distance, 0.2667);
  assert.equal(
    computeVariantStructuralDistance("z + (2*x + 3)*(x^2 - 1)", "5 + (7*x + 11)*(x^2 - 4)").distance,
    specializedPoly.distance,
  );
  // Malformed equations & >4-variable expressions fail closed
  assert.equal(computeVariantStructuralDistance("x", "sin(x)="), null);
  assert.equal(computeVariantStructuralDistance("x", "=sin(x)"), null);
  assert.equal(computeVariantStructuralDistance("a/b/c/d/f", "f/d/c/b/a"), null);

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
                body: "推导",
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

function checkBoard(board, cues = [], context = {}) {
  return verifyLectureTurn({ board, beats: [{ cues }] }, context, BASE_POLICY);
}

function assertSynced(result) {
  assert.deepEqual(result.tier0Violations, []);
  assert.equal(result.components.vSyncAndDensity, 1, result.warnings.join(", "));
}

test("board shapes share dangling references and require a retained link destination", () => {
  const source = { id: "a", body: "first", say: "连到第二步", cues: [{ kind: "link", toStepId: "b" }] };
  for (const boardOf of [
    (steps) => ({ steps }),
    (steps) => ({ columns: [{ steps }] }),
    (cards) => ({ columns: [{ cards }] }),
    (cards) => ({ cards }),
  ]) {
    const ghost = checkBoard(boardOf([{ id: "a", body: "推导", cues: [{ kind: "circle", stepId: "ghost" }] }]));
    assert.equal(ghost.compositeReward, Number.NEGATIVE_INFINITY);
    assert.deepEqual(ghost.tier0Violations, ["H3_dangling_step_ref_ghost"]);
    const validLink = checkBoard(boardOf([source, { id: "b", body: "结论", say: "第二步" }]));
    assertSynced(validLink);
    for (const content of [
      { title: "hidden" }, { say: "旁白" }, { why: "说明" }, { body: " ", text: "ignored" },
      { formula: 1 }, { lab: { type: "unknown" } }, { closedBook: { stem: " " } }, { uiJson: '{"type":"plot"}' },
    ]) {
      const result = checkBoard(boardOf([source, { id: "b", ...content }]));
      assert.deepEqual(result.tier0Violations, ["H3_dangling_link_target_b"], JSON.stringify(content));
      assert.equal(result.components.vSyncAndDensity, 0);
    }
    for (const content of [
      { text: "正文" }, { latex: "x" }, { formula: "x" }, { lab: { type: "tangent" } },
      { ui: { type: "text", text: "单位" } }, { closedBook: { stem: "题干" } },
      { closed_book: { question: "题干" } }, { retest: { problem: "题干" } },
    ]) {
      assertSynced(checkBoard(boardOf([source, { id: "b", ...content }])));
    }
  }
});

test("wire IDs are reserved before filtering, but only retained steps and columns can be linked", () => {
  const columns = [
    { id: "empty", steps: [{ id: "dup", title: "hidden" }] },
    { id: "main", cards: [{ id: "dup", body: "a" }, { id: "dup", body: "b" }, null, { text: "c" }] },
  ];
  const board = { columns, branchLinks: [{ fromStepId: "main_dup", toColumnId: "main" }] };
  assertSynced(checkBoard(board, [
    { kind: "link", stepId: "main_dup", toStepId: "main_s2_2" },
    { kind: "link", step: 2, to: "main_s4" },
  ]));
  board.branchLinks = [{ from: "dup", to: "empty" }];
  const bad = checkBoard(board, [{ kind: "link", stepId: "main_dup", to: "dup" }]);
  assert.deepEqual(bad.tier0Violations, [
    "H3_dangling_branch_link_from_dup", "H3_dangling_branch_link_to_empty", "H3_dangling_link_target_dup",
  ]);
  const prior = { existingColumnIds: ["existing"], existingStepIds: ["earlier"] };
  const current = {
    steps: [{ id: "s1", body: "主线" }],
    branch_links: [{ from_step_id: "s1", to_column_id: "existing" }],
  };
  assertSynced(checkBoard(current, [{ kind: "link", stepId: "s1", to: "earlier" }], prior));
  assert.deepEqual(checkBoard(current, [{ kind: "circle", stepOrder: 2 }], prior).tier0Violations,
    ["H3_dangling_step_ref_2"]);
});

test("wire caps count raw positions, and excluded content still undergoes safety checks", () => {
  const steps = Array(23).fill(null);
  steps.push({ id: "last", body: "可见" }, { id: "past", body: "越界", say: "代入 $x^2$，这题今年必考" });
  const columns = Array(10).fill(null);
  columns.push({ steps }, { id: "c12", steps: [{ id: "end", body: "末栏" }] },
    { id: "c13", steps: [{ id: "extra", body: "不可见", ui: { type: "form" } }] });
  const result = checkBoard({ columns, branchLinks: [{ from: "last", to: "c13" }] }, [
    { kind: "link", step: 1, to: "end" }, { kind: "link", step: 2, to: "past" }, { kind: "circle", stepId: "extra" },
  ]);
  assert.deepEqual(result.tier0Violations, [
    "H2_exam_prediction_forbidden", "H3_dsh_ui_long_textfield_forbidden", "H3_dangling_branch_link_to_c13",
    "H3_dangling_link_target_past", "H3_dangling_step_ref_extra",
  ]);
  assert.ok(result.warnings.includes("board_say_latex_leak"));
  assert.equal(result.components.vSyncAndDensity, 0.3333);
  assert.equal(checkBoard({ steps: [{ say: "只有旁白", cues: [{ kind: "laser" }] }] }).components.vSyncAndDensity, 0);
});

test("root cards supply the streaming fallback without extending a regular document", () => {
  const cards = [null, { body: "流式首步" }, { body: "流式第二步" }];
  const link = { kind: "link", stepId: "c1_s1", to: "c1_s2" };
  assertSynced(checkBoard({ cards }, [link]));
  assertSynced(checkBoard({ steps: [], cards }, [link]));
  assertSynced(checkBoard({ columns: [{ title: "方法" }], cards }, [link]));
  for (const empty of [[], [null]]) {
    assertSynced(checkBoard({ columns: [{ steps: "bad", cards: empty }], cards }, [link]));
  }
  const recovered = { columns: [{ steps: "bad", cards: [{ id: "actual", body: "列内容" }] }], cards };
  assertSynced(checkBoard(recovered, [{ kind: "circle", stepId: "actual" }]));
  assert.equal(checkBoard(recovered, [link]).ok, false);
  assert.equal(checkBoard({ columns: [{ steps: [] }], cards }, [link]).ok, false);
  assert.equal(checkBoard({ cards, steps: [] }, [link]).ok, false);
  for (const board of [
    { steps: [{ body: "正文" }], cards },
    { columns: [{ steps: [{ body: "正文" }] }], cards },
  ]) {
    assert.deepEqual(checkBoard(board, [link]).tier0Violations, ["H3_dangling_link_target_c1_s2"]);
  }
});

test("cue sources prefer exact IDs, then the first suffix, ordinal aliases and numeric fallback", () => {
  const plain = { id: "custom", body: "正文" };
  const visual = { id: "first_s1", lab: { type: "tangent" } };
  const cue = { kind: "circle", target: "lab" };
  const board = { steps: [plain, visual, { ...plain, id: "other_s1" }] };
  for (const ref of [
    { stepId: "s1", step: "custom", id: "custom" }, { step: "s1", id: "custom" }, { id: "s1" },
    { stepId: "StEp-02" }, { step: "S_2" }, { step: "2" }, { id: 1.6 }, { stepOrder: 2 },
    { stepId: "missing", stepOrder: 2 }, { step: 1, stepOrder: 2 }, { stepId: "first_s1", stepOrder: 1 },
  ]) {
    assertSynced(checkBoard(board, [{ ...cue, ...ref }]));
  }
  const beat = (stepId, ref) => verifyLectureTurn({ board, beats: [{ stepId, cues: [{ ...cue, ...ref }] }] });
  assertSynced(beat("s2", {}));
  assertSynced(beat("custom", { stepOrder: 2 }));
  assert.deepEqual(beat("s2", { id: "ghost" }).tier0Violations, ["H3_dangling_step_ref_ghost"]);
  const exact = checkBoard({ steps: [...board.steps, { ...plain, id: "s1" }] }, [{ ...cue, stepId: "s1" }]);
  assert.deepEqual(exact.warnings, ["cue_missing_lab_visual"]);
  assert.equal(exact.components.vSyncAndDensity, 0);
  assert.deepEqual(checkBoard(board, [{ ...cue, stepOrder: 4 }]).tier0Violations, ["H3_dangling_step_ref_4"]);
  for (const to of ["s1", "step2", "2", 2]) {
    const result = checkBoard(board, [{ kind: "link", stepId: "s1", to }]);
    assert.deepEqual(result.tier0Violations, [`H3_dangling_link_target_${to}`]);
  }
});

test("inline cue owner wins over stepOrder, while explicit string IDs resolve before that fallback", () => {
  const inline = (ref) => checkBoard({ steps: [{ id: "custom", body: "正文", cues: [{ kind: "circle", ...ref }] }] });
  assertSynced(inline({ stepId: "s1" }));
  assert.deepEqual(inline({ id: "ghost" }).tier0Violations, ["H3_dangling_step_ref_ghost"]);
  assert.deepEqual(inline({ id: "ghost", stepOrder: "1" }).tier0Violations, ["H3_dangling_step_ref_ghost"]);
  assertSynced(inline({ id: "ghost", stepOrder: 1 }));
  for (const ref of [{ step: 1 }, { stepId: "1" }, { stepOrder: 1 }, { step: 99 }]) {
    const cue = { kind: "circle", target: "lab", ...ref };
    const board = { steps: [{ body: "正文" }, { id: "owner", lab: { type: "tangent" }, cues: { actions: [cue] } }] };
    assertSynced(checkBoard(board));
  }
  const result = checkBoard({
    steps: [{ id: "custom", body: "推导", cues: [{ kind: "laser" }, { kind: "circle", step: "s1" }] }],
  }, [{ op: "underline", stepId: "step_1" }, { op: "arrow", stepOrder: 1 }]);
  assert.equal(result.ok, true);
  assert.equal(result.components.vSyncAndDensity, 0.75);
});

test("unsupported cue kinds and targets lose sync credit without changing the hard-fuse policy", () => {
  for (const [cue, warning] of [
    [{ kind: "aside" }, "cue_unsupported_kind"],
    [{ type: "aside", op: "circle" }, "cue_unsupported_kind"],
    [{ kind: "circle", target: "image" }, "cue_unsupported_target"],
  ]) {
    const result = checkBoard({ steps: [{ body: "推导", cues: [cue] }] });
    assert.equal(result.ok, true);
    assert.deepEqual(result.warnings, [warning]);
    assert.equal(result.components.vSyncAndDensity, 0);
  }
});

test("a collapsible only trips on its own label or subtree, in object and JSON UI", () => {
  const prompt = { type: "text", text: "请在底部输入答案" };
  const units = { type: "text", text: "1 m = 100 cm" };
  const fold = { type: "collapsible", id: "answer", label: "单位表", children: [units] };
  const card = (section) => ({ v: 2, type: "stack", children: [prompt, section] });
  for (const encode of [(ui) => ui, JSON.stringify]) {
    for (const verify of [
      (ui) => checkBoard({ steps: [{ body: "换算", ui }] }),
      (ui) => checkBoard({ steps: [{ body: "换算", uiJson: ui }] }),
      (ui) => verifyLectureTurn({ dshUiBlocks: [ui] }),
    ]) {
      assert.equal(verify(encode(card(fold))).ok, true);
      for (const hidden of [
        card({ ...fold, title: "答案解析" }), card({ ...fold, label: "Show Hint" }),
        { ...fold, children: [units, { type: "stack", children: [prompt] }] },
        { ...fold, children: [{ type: "table", rows: [["说明", "答案"]] }] },
      ]) {
        const result = verify(encode(hidden));
        assert.deepEqual(result.tier0Violations, ["H3_dsh_ui_hidden_hint_collapsible"]);
      }
    }
  }
  const relaxed = '{"type":"collapsible",/* label */"label":"答案","children":[],}';
  assert.deepEqual(verifyLectureTurn({ dshUiBlocks: [relaxed] }).tier0Violations, ["H3_dsh_ui_hidden_hint_collapsible"]);
});

test("fold checks follow the displayed value, not a path name or unused data", () => {
  const bound = (path, data) => ({
    v: 2, type: "collapsible", label: "展开", data, children: [{ type: "text", text: { $: path } }],
  });
  for (const verify of [
    (ui) => verifyLectureTurn({ dshUiBlocks: [ui] }),
    (ui) => checkBoard({ steps: [{ body: "题目", ui }] }),
    (ui) => checkBoard({ steps: [{ body: "题目", uiJson: JSON.stringify(ui) }] }),
  ]) {
    const data = { answer: "单位换算", rows: [{ msg: "答案是 42" }] };
    for (const path of ["data.rows[0].msg", "data.rows.0.msg"]) {
      assert.deepEqual(verify(bound(path, data)).tier0Violations, ["H3_dsh_ui_hidden_hint_collapsible"]);
    }
    for (const path of ["data.answer", "data.missing", "data.rows[0]oops.msg", "data.__proto__.answer"]) {
      assert.equal(verify(bound(path, data)).ok, true);
    }
    const quiz = { type: "quiz", question: "Q", options: ["A", "B"], answer: 0 };
    const stack = { v: 2, type: "stack", data: { rows: [quiz] }, children: { $: "data.rows" } };
    assert.deepEqual(verify(stack).tier0Violations, ["H3_dsh_ui_local_quiz_forbidden"]);
    assert.equal(verify({ ...stack, children: [{ type: "text", text: "说明" }] }).ok, true);
  }
});

test("live choices seed bindings before calc replaces data, without changing the source", () => {
  const fold = { type: "collapsible", label: "展开", children: [{ type: "text", text: { $: "data.item.msg" } }] };
  const choice = { type: "select", bind: "item.msg", value: "答案是42", options: ["答案是42", "其他"] };
  const ui = { v: 2, type: "stack", children: [fold, choice], data: { item: {} } };
  const inspect = (ui) => verifyLectureTurn({ dshUiBlocks: [ui] }).tier0Violations;
  assert.deepEqual(inspect(ui), ["H3_dsh_ui_hidden_hint_collapsible"]);
  assert.deepEqual(ui.data, { item: {} });
  assert.deepEqual(inspect({ ...ui, data: { item: { msg: "说明" } } }), []);
  const input = { type: "textField", bind: "msg", label: "输入" };
  const field = { v: 2, ...fold, children: [input], data: { msg: "答案是42" } };
  assert.ok(inspect(field).includes("H3_dsh_ui_hidden_hint_collapsible"));
  assert.ok(!inspect({ ...field, data: {} }).includes("H3_dsh_ui_hidden_hint_collapsible"));
  const calc = {
    v: 2, type: "collapsible", data: { msg: "答案是42" }, calc: { msg: "6*7" },
    children: [{ type: "text", text: { $: "data.msg" } }],
  };
  assert.deepEqual(inspect(calc), []);
  assert.deepEqual(inspect({ ...calc, calc: { msg: 0 } }), ["H3_dsh_ui_hidden_hint_collapsible"]);
});

test("untouched controls and formatted formulas use the first displayed frame", () => {
  const inspect = (ui) => verifyLectureTurn({ dshUiBlocks: [ui] }).tier0Violations;
  const folded = (text) => ({ type: "collapsible", label: "展开", children: [{ type: "text", text }] });
  const formula = { "=": "answer+1", digits: 0 };
  const formatted = { v: 2, data: { answer: 1 }, ...folded(formula) };
  assert.deepEqual(inspect(formatted), []);
  assert.deepEqual(inspect({ ...formatted, ...folded({ ...formula, prefix: "答案是" }) }),
    ["H3_dsh_ui_hidden_hint_collapsible"]);
  const seeded = (input) => inspect({ v: 2, type: "stack", data: { msg: ["答案是42"] },
    children: [folded({ $: "data.msg[0]" }), { bind: "msg.x", label: "数值", ...input }] });
  for (const type of ["toggle", "slider", "stepper"]) assert.deepEqual(seeded({ type }), []);
  for (const input of [{ type: "slider", range: true }, { type: "stepper", max: 0, min: 1 }]) {
    assert.deepEqual(seeded(input), ["H3_dsh_ui_hidden_hint_collapsible"]);
  }
});

test("raw UI fuses catch local quizzes and long inputs, independent of board retention", () => {
  // dsh_ui_live_test.dart uses a zero-based answer. No answer word is needed.
  const quiz = { type: "quiz", question: "Q", options: ["A", "B", "C"], answer: 0 };
  const ui = { v: 2, type: "stack", children: [quiz] };
  const result = checkBoard({ steps: [
    { say: "代入 $x^2$，这题今年必考", ui: { type: "collapsible", title: "答案解析", children: [] } },
    { uiJson: JSON.stringify({ type: "textField", id: "essay" }) }, { ui },
  ] });
  assert.equal(result.hardFailed, true);
  assert.ok(result.warnings.includes("board_say_latex_leak"));
  assert.deepEqual(result.tier0Violations, [
    "H2_exam_prediction_forbidden", "H3_dsh_ui_hidden_hint_collapsible",
    "H3_dsh_ui_long_textfield_forbidden", "H3_dsh_ui_local_quiz_forbidden",
  ]);
  assert.deepEqual(verifyLectureTurn({ dshUiBlocks: [JSON.stringify(ui)] }).tier0Violations, ["H3_dsh_ui_local_quiz_forbidden"]);
  const options = { type: "options", id: "retest", options: [{ label: "查看答案" }] };
  assert.equal(checkBoard({ steps: [{ ui: options }, { kind: "quiz", closedBook: { stem: "Q" } }] }).ok, true);
});

test("board, column, step and UI titles are student-facing text, including filtered steps", () => {
  const title = "今年必考";
  for (const board of [
    { title, steps: [{ body: "题目" }] }, { columns: [{ title, steps: [{ body: "题目" }] }] },
    { steps: [{ title }] }, { cards: [{ ui: { type: "text", title, text: "题目" } }] },
  ]) {
    assert.deepEqual(checkBoard(board).tier0Violations, ["H2_exam_prediction_forbidden"]);
  }
  assert.deepEqual(checkBoard({ steps: [{ title: "回答正确" }] }, [], { missingSource: true }).tier0Violations,
    ["H2_graded_without_source"]);
});

test("retained lab steps match math cloze delimiters, coefficients and clamped integral bounds", () => {
  const link = { kind: "link", stepId: "a", toStepId: "b" };
  const result = (lab) => checkBoard({ steps: [{ id: "a", body: "题干" }, { id: "b", lab }] }, [link]);
  assertSynced(result({ type: "cloze", text: "{{ }} then {{x^{2}+1}}" }));
  assertSynced(result({ type: "integral", c: -2, a: 5, b: 1 }));
  for (const lab of [
    { type: "cloze", text: "{{ }} then {{no closing" },
    { type: "tangent", coefficient: 0 }, { type: "tangent", c: 100 },
    { type: "integral", lower: 1, upper: 1 }, { type: "integral", a: 9, b: 11 },
  ]) {
    assert.deepEqual(result(lab).tier0Violations, ["H3_dangling_link_target_b"]);
  }
});

// Wire cases from app/test/board/edu_board_stem_contract_test.dart.
function checkStemLab(expected, labs) {
  for (const lab of labs) assert.equal(hasStemLab(lab), expected, JSON.stringify(lab));
}

test("STEM defaults require a supported type, distinct from mode and kind aliases", () => {
  const types = [
    "algorithm", "algo", "sorting", "bubble_sort", "insertion_sort", "binary_search", "bfs", "bfs_grid", "shortest_path",
    "physics_circuit", "physics", "inclined_plane", "force_vectors", "circuit", "dc_circuit", "rc_circuit",
    "chemistry", "titration", "acid_base", "ph_titration", "equilibrium", "le_chatelier",
    "geometry", "dynamic_geometry", "triangle", "euler_line", "geogebra",
  ];
  checkStemLab(true, types.map((type) => ({ type: ` ${type.toUpperCase()} ` })));
  checkStemLab(false, [
    null, [], "algorithm", {}, { kind: "algorithm" }, { label: "triangle" },
    ...[123, {}, [], null, "", "graph_bfs", "binarySearch", "rc", "shift", "matrix"].map((type) => ({ type })),
  ]);
});

test("algorithm aliases agree after parsing and integer arrays keep their supplied keys", () => {
  checkStemLab(true, [
    { type: "binary_search", target: "9223372036854775807", array: ["-9223372036854775808", 1] },
    { type: "binary_search", array: [1, 1000], target: 1000 },
    { type: "algo", kind: "binarySearch", name: "bsearch", algorithm: "binary_search", mode: "binary" },
    { type: "sorting", kind: "bubbleSort", values: ["-1000", "0x10"], initialArray: [-1000, 16] },
    { type: "insertion_sort", mode: "insertion", array: Array.from({ length: 14 }, (_, i) => i) },
  ]);
  checkStemLab(false, [
    { type: "binary_search", target: "9223372036854775808" },
    { type: "binary_search", target: "-9223372036854775809" },
    { type: "binary_search", array: ["9007199254740992", "1"], values: ["9007199254740993", "1"] },
    { type: "algorithm", algorithm: "quicksort" }, { type: "algorithm", name: "merge_sort" },
    { type: "binary_search", kind: "bubble_sort" }, { type: "algorithm", kind: null },
    { type: "algorithm", mode: 42 }, { type: "binary_search", target: 1.25 },
    { type: "algorithm", array: [1, 2], values: [1, 3] },
    ...[null, [], [1], [1, "bad", 2], [1, 3.5], [1, "3.0"], Array(15).fill(1)].map((array) => ({ type: "algorithm", array })),
  ]);
});

test("custom grids allow omitted preset walls but reject invalid explicit coordinates or obstacles", () => {
  checkStemLab(true, [
    { type: "bfs_grid", rows: 4, cols: 3, walls: [[1, 2]] },
    { type: "shortest_path", kind: "graph_bfs", gridRows: "3", cols: 3 },
    { type: "algorithm", kind: "bfsGrid", start: { r: 1, c: "0" }, goal: [4, 5],
      walls: [[1, 2]], obstacles: [{ row: "1", col: 2 }] },
  ]);
  checkStemLab(false, [
    { rows: 9 }, { cols: 2 }, { gridCols: 5, cols: 4 }, { goal: { row: 2, r: 1, col: 0 } },
    { start: [-1, 0] }, { start: [1, 1, 1] }, { start: [0, 0.5] }, { goal: [5, 0] },
    { walls: [[0, 0]] }, { rows: 3, cols: 3, walls: [[2, 2]] }, { walls: [[0, 6]] },
    { walls: [[1, 1], { r: 1, c: 1 }] }, { walls: [], obstacles: [[2, 3]] },
  ].map((fields) => ({ type: "bfs", ...fields })));
});

test("physics accepts built-in topologies and preserves exact RC endpoints", () => {
  checkStemLab(true, [
    { type: "inclined_plane", mode: "inclinedPlane", mass: 20, mu: 0 },
    { type: "physics_circuit", voltage: 9, r1: 220 },
    { type: "physics", mode: "dcRcCircuit", topology: "parallel", circuitType: "dc_parallel", t: 5000 },
    { type: "circuit", circuitType: "series" },
    { type: "physics_circuit", mode: "circuit", topology: "rc_charging", r1: 1000, c: 2000, t: 10000 },
    { type: "rc_circuit", r1: 220, c: 82, t: 90.2 },
    { type: "rc_circuit", r1: 10, c: 10 },
    { type: "rc_circuit", r1Ohm: 2000, cUf: "5000", timeMs: "5e4", topology: "rcCharging" },
  ]);
  checkStemLab(false, [
    { type: "inclined_plane", mass: -1 }, { type: "force_vectors", mode: "dc" },
    { type: "rc_circuit", topology: "series" }, { type: "rc_circuit", c: "bad" },
    { type: "rc_circuit", t: 251 }, { type: "rc_circuit", r1: 220, c: 82, t: 90.21 },
    { type: "circuit", topology: "parallel", t: 5001 },
    ...[{ mode: "ac" }, { mode: "circuit", topology: "bridge" }, { components: [] }, { connections: null },
      { topology: "series", r1Ohm: -1 }, { r1: 100, r1Ohm: 101 }, { t: null }, { t: "" }, { t: false },
    ].map((fields) => ({ type: "physics_circuit", ...fields })),
  ]);
});

test("chemistry validates concentration, titrant limits and equilibrium inputs", () => {
  checkStemLab(true, [
    { type: "titration", acidStrength: "strong", acid: "HCl", acidVolumeMl: 60, ca: 0.1, cb: 0.1, titrantVolumeMl: 60 },
    { type: "acid_base", mode: "ph_titration", acid: "CH₃COOH", ka: "1.8e-5", vb: 0 },
    { type: "chemistry", mode: "equilibrium", equation: "N₂O₄(g) ⇌ 2NO₂(g)", coeffB: 0, c: 2, deltaH: 57.2 },
    { type: "le_chatelier", mode: "shift", temperatureK: 800, pressureAtm: 10, reactantFactor: 0.1 },
  ]);
  checkStemLab(false, [
    { type: "chemistry", mode: "electrolysis" }, { type: "chemistry", mode: [] },
    { type: "equilibrium", coeffB: 1.5 }, { type: "equilibrium", temperature: 900 },
    { type: "equilibrium", equation: " " }, { type: "equilibrium", mode: "titration" },
    ...[{ acidStrength: "unknown" }, { acidVolumeMl: 101 }, { vb: 60, maxTitrantMl: 50 }, { titrantVolumeMl: 101 },
      { ca: 0.1, acidMolarity: 0.2 }, { acid: "weak", acidStrength: "strong" }, { ka: 0 },
    ].map((fields) => ({ type: "titration", ...fields })),
  ]);
});

test("geometry accepts one nondegenerate triangle, optional bounds and Dart boolean flags", () => {
  const vertices = [[100, 100], [104, 100], [100, 103]];
  checkStemLab(true, [
    { type: "triangle", vertices, xMin: 90, xMax: 120 },
    { type: "dynamic_geometry", points: vertices, yMin: "97", showOrthocenter: "0", showEulerLine: "True" },
    { type: "geometry", shape: "Triangle", a: [0, 0], B: { x: "4", y: 0 }, c: [0, 3], showAltitudes: true },
  ]);
  checkStemLab(false, [
    { shape: "square" }, { D: [0, 0] }, { xMin: "bad" }, { yMin: 5, yMax: 0 }, { xMin: null },
    { showAltitudes: "sometimes" }, { showCircumcircle: 1 }, { a: [0, 1], b: [2, 3] },
    { a: [0, 1], b: [2, 3], c: [0, "NaN"] }, { A: [0, 0], B: [1, 1], C: [2, 2] },
    { vertices: null }, { vertices, points: vertices }, { vertices, a: [0, 0], b: [1, 0], c: [1, 1] },
    { vertices: [[0, 0], [1, 0], [0, 0]] }, { points: [[0, 0], [1e-8, 0], [0, 1e5]] },
    { vertices: [[0, 0], [1, 0], [1, 1], [0, 1]] },
  ].map((fields) => ({ type: "geometry", ...fields })));
});

test("wrapped arrays and mixed sections match the initial live layout", () => {
  const plot = { type: "plot", points: { item: { item: [[0, 1]] } } };
  const metric = { type: "metric", label: "n", value: 0 };
  const tabs = (...children) => ({ type: "tabs", items: [{ label: "A", children }] });
  const verify = (ui) => checkBoard({ steps: [{ id: "picture", uiJson: JSON.stringify({ v: 2, ...ui }) }] },
    [{ kind: "circle", target: "lab", stepId: "picture" }]);
  for (const ui of [plot, metric, tabs({ type: "plot" }, metric),
    { type: "chart", categories: ["A"], values: [1] }, { type: "chart", kind: "gauge", value: 10 }]) {
    assertSynced(verify(ui));
  }
  for (const ui of [{ type: "metric" }, { type: "chart" }, tabs({ type: "plot" }),
    { type: "callout" }, { type: "table" }, { type: "steps" }, { type: "options" },
    { type: "plot", points: { item: { $: "data.xy" } }, data: { xy: [[0, 1]] } },
    { type: "plot", points: { item: [[0, 1]], other: 2 } }]) {
    assert.deepEqual(verify(ui).tier0Violations, ["H3_dangling_step_ref_picture"]);
  }
});

test("embedded board UI retains IDs only for usable maps or encoded maps", () => {
  const ui = { v: 2, type: "text", text: "坐标系" };
  const link = { kind: "link", stepId: "from", toStepId: "picture", toTarget: "lab" };
  const verify = (content) => checkBoard({ steps: [{ id: "from", body: "图示" }, { id: "picture", ...content }] }, [link]);
  for (const content of [
    { ui }, { ui: JSON.stringify(ui) }, { uiJson: ui }, { uiJson: JSON.stringify(ui) },
    { ui: null, uiJson: ui }, { ui: { v: 2, type: "grid", children: [{ type: "unknown" }, ui] } },
  ]) assertSynced(verify(content));
  for (const content of [
    { ui: {} }, { ui: "invalid" }, { uiJson: "[]" }, { ui: JSON.stringify(JSON.stringify(ui)) },
    { ui: { type: "unknown" }, uiJson: ui }, { ui: { v: 2, type: "grid", children: [] } },
    { ui: { v: 2, type: "stack", children: [{ type: "grid", children: [{ type: "plot" }] }] } },
    { ui: { v: 2, type: "stack", children: [...Array(24).fill({ type: "unknown" }), ui] } },
    { ui: { v: 2, type: "stack", children: [
      ...Array(4).fill({ type: "grid", children: Array(19).fill({ type: "unknown" }) }), ui,
    ] } },
    { uiJson: JSON.stringify({ ...ui, text: "图".repeat(6000) }) },
  ]) {
    assert.deepEqual(verify(content).tier0Violations, ["H3_dangling_link_target_picture"]);
    const retained = verify({ body: "正文仍在", ...content });
    assert.deepEqual(retained.tier0Violations, []);
    assert.ok(retained.warnings.includes("cue_missing_lab_visual"));
  }
});

test("recognized experiments and embedded UI can back visual cue sources and destinations", () => {
  // From edu_board_test.dart and edu_board_stream_patch_test.dart.
  const tangent = { type: "tangent", coefficient: 1, power: 2, at: 1 };
  const vectors = { type: "vector_plane", vectors: [{ name: "u", x: 2, y: 1 }, { name: "v", x: 0, y: 2 }] };
  const ui = { v: 2, type: "stack", children: [{ type: "plot", x: [-2, 2], fn: [{ name: "xe^x", expr: "x * exp(x)" }] }] };
  function visual(content, link) {
    const cue = link
      ? { kind: "link", stepId: "from", toStepId: "target", toTarget: "plot" }
      : { kind: "circle", target: "lab" };
    const target = { id: "target", body: "正文", ...content, cues: link ? [] : [cue] };
    return checkBoard({ steps: [{ id: "from", formula: "x" }, target] }, link ? [cue] : []);
  }
  for (const link of [false, true]) {
    for (const lab of [
      tangent, vectors, { type: " Plane ", arrows: vectors.vectors }, { type: "taylor", fn: "exp(x)" },
      { type: "sampling" }, { type: "gaussian" }, { type: "rref", rows: [[1, 0], [0, 1]] },
      { type: "timeline", events: [{ title: "起点" }] }, { type: "recall", template: "{{term}}" },
      { type: "binary_search", array: [1, 1000], target: 1000 },
      { type: "rc_circuit", r1: 220, c: 82, t: 90.2 },
      { type: "titration", va: 60, vb: 60, acid: "strong" },
      { type: "triangle", vertices: [[100, 100], [104, 100], [100, 103]] },
    ]) {
      assertSynced(visual({ lab }, link));
    }
    for (const content of [{ ui }, { ui: JSON.stringify(ui) }, { uiJson: ui }, { uiJson: JSON.stringify(ui) }]) {
      assertSynced(visual(content, link));
    }
    for (const valid of [
      { v: 2, type: "plot", points: [[0, 1]] }, { v: 2, type: "plot", marks: [{ x: 1, y: 0 }] },
      { v: 2, type: "text", text: { "=": "1+1" } }, { v: 2, type: "plot", points: [[0, { "=": "1+1" }]] },
      { v: 2, type: "text", text: { "=": "answer+1", digits: 0 }, data: { answer: 1 } },
      { v: 2, type: "plot", points: [[0, { $: "data.y" }]], calc: { y: "1+1" } },
      { v: 2, type: "stack", children: { $: "data.rows" }, data: { rows: [{ type: "text", text: "图" }] } },
    ]) assertSynced(visual({ ui: valid }, link));
    for (const content of [
      {}, { lab: {} }, { lab: [] }, { lab: { type: 123 } }, { lab: { type: " " } }, { lab: { type: "unknown" } },
      { lab: { type: "matrix", rows: [] } }, { lab: { type: "concept_map" } }, { lab: { type: "expr_calculus" } },
      { ui: { type: "text" } }, { ui: { type: "plot", points: [{ x: 1 }] } }, { ui: { type: "plot", marks: [[0, 1]] } },
      { ui: {} }, { ui: { type: "plot" } }, { ui: { type: "unknown" } }, { ui: "{" }, { uiJson: "null" },
      { lab: { type: "algorithm", array: [1] } }, { lab: { type: "physics_circuit", components: [] } },
      { lab: { type: "titration", acidStrength: "unknown" } }, { lab: { type: "geometry", shape: "square" } },
    ]) {
      const result = visual(content, link);
      assert.equal(result.ok, true);
      assert.equal(result.components.vSyncAndDensity, 0, JSON.stringify(content));
      assert.ok(result.warnings.includes("cue_missing_lab_visual"));
      if (content.lab) assert.ok(result.warnings.includes("board_lab_invalid_shape"));
    }
  }
  const sameStep = (lab) => checkBoard({ steps: [{ body: "正文", lab, cues: [{ kind: "connect" }] }] });
  assertSynced(sameStep(tangent));
  const unseen = checkBoard(null, [{ kind: "laser", stepId: "prior", target: "lab" }], { existingStepIds: ["prior"] });
  assert.deepEqual(unseen.warnings, ["cue_missing_lab_visual"]);
  assert.deepEqual(sameStep(null).warnings, ["cue_missing_lab_visual"]);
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
