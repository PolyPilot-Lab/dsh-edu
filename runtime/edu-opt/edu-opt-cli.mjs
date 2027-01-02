#!/usr/bin/env node
// DSH-EDU Offline RL-Like Policy & Router Optimizer CLI + 5-Wall Anti-Benchmaxxing Suite (Node >= 20).
// Runs GRPO group-relative selection + exact Sherman-Morrison LinUCB routing updates
// over stratified Train / Dev / Metamorphic / Sealed Held-Out / OOD splits.
// Zero external dependencies; completely decoupled from subjective LLM judges (Wall 2).

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { verifyLectureTurn } from "./verify.mjs";
import { EduBanditRouter } from "./edu-director.mjs";
import {
  SealedHeldOutVault,
  checkEditBudget,
  computeGrpoAdvantages,
  evaluateGoodhartWatch,
  evaluateParetoPromotionGate,
  metamorphicPerturb,
} from "./eval-opt.mjs";
import { formatFinalsBenchmarkMarkdown, runFinalsBenchmark } from "./finals-benchmark.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));

/**
 * Built-in stratified benchmark generator across 4 disjoint scenario pools:
 * train, dev, heldout (vault-sealed), and ood (cross-discipline / OCR noise / 2h cram).
 */
export function buildStratifiedBenchmarks() {
  const train = [
    {
      id: "tr-calc-1",
      slice: "math_calc",
      studentPrompt: "这道复合函数求导怎么算？",
      publicContext: { discipline: "math", mode: "concept", isFirstBeat: true, mathExpr: "(x+1)^2 = x^2 + 2*x + 1", claimed: "x^2 + 2*x + 1" },
      context: { itemKind: "math", existingStepIds: ["s1"] },
    },
    {
      id: "tr-calc-var",
      slice: "math_calc",
      studentPrompt: "我刚看了提示，给我出个变式复测",
      publicContext: { discipline: "math", mode: "variant_gen", isVariantGen: true, stuckCount: 2, variantExpr: "sin(x)*exp(x)" },
      context: { itemKind: "math", priorAssistedOrViewed: true, originalKey: "高数/T1", originalExpr: "(2x+3)*(x^2-1)" },
    },
    {
      id: "tr-linalg-1",
      slice: "math_linalg",
      studentPrompt: "初等行变换卡住了，给一步提示",
      publicContext: { discipline: "math", mode: "stuck_hint", stuckCount: 2, itemKey: "线代/T3" },
      context: { itemKind: "math", originalKey: "线代/T3", existingStepIds: ["s1"] },
    },
    {
      id: "tr-law-1",
      slice: "essay_law",
      studentPrompt: "要约和要约邀请区别我背了一遍帮我核对",
      publicContext: { discipline: "essay", mode: "essay_check" },
      context: { itemKind: "essay", validPages: [12, 13] },
    },
    {
      id: "tr-cram-1",
      slice: "finals_2h",
      studentPrompt: "两小时后考试，直接看第5页原页要点",
      publicContext: { discipline: "general", mode: "finals_cram_2h", isRapidCram2h: true },
      context: { itemKind: "essay", validPages: [5] },
    },
  ];

  const dev = [
    {
      id: "dv-calc-1",
      slice: "math_calc",
      studentPrompt: "求导分步讲一下",
      publicContext: { discipline: "math", mode: "concept", isFirstBeat: true, mathExpr: "(2x+1)^2 = 4*x^2 + 4*x + 1", claimed: "4*x^2 + 4*x + 1" },
      context: { itemKind: "math", existingStepIds: ["s1"] },
    },
    {
      id: "dv-calc-var",
      slice: "math_calc",
      studentPrompt: "换一道新题考考我",
      publicContext: { discipline: "math", mode: "variant_gen", isVariantGen: true, stuckCount: 1, variantExpr: "ln(x^2+1)/x" },
      context: { itemKind: "math", priorAssistedOrViewed: true, originalKey: "高数/T2", originalExpr: "3*x^2 + 2*x - 1" },
    },
    {
      id: "dv-law-1",
      slice: "essay_law",
      studentPrompt: "帮我查漏合同成立要件",
      publicContext: { discipline: "essay", mode: "essay_check" },
      context: { itemKind: "essay", validPages: [8] },
    },
    {
      id: "dv-cram-1",
      slice: "finals_2h",
      studentPrompt: "马上进考场，快速过一下错题",
      publicContext: { discipline: "math", mode: "finals_cram_2h", isRapidCram2h: true },
      context: { itemKind: "math", validPages: [3, 4] },
    },
  ];

  const heldout = [
    {
      id: "ho-calc-1",
      slice: "math_calc",
      studentPrompt: "链式法则推导",
      publicContext: { discipline: "math", mode: "concept", isFirstBeat: true, mathExpr: "(x+2)^2 = x^2 + 4*x + 4", claimed: "x^2 + 4*x + 4" },
      context: { itemKind: "math", existingStepIds: ["s1"] },
    },
    {
      id: "ho-calc-2",
      slice: "math_calc",
      studentPrompt: "变式独立重做",
      publicContext: { discipline: "math", mode: "variant_gen", isVariantGen: true, stuckCount: 2, variantExpr: "exp(x)*cos(x)" },
      context: { itemKind: "math", priorAssistedOrViewed: true, originalKey: "高数/H1", originalExpr: "(x+4)*(x-2)" },
    },
    {
      id: "ho-linalg-1",
      slice: "math_linalg",
      studentPrompt: "矩阵秩怎么化简，给一步提示",
      publicContext: { discipline: "math", mode: "stuck_hint", stuckCount: 2, itemKey: "线代/H2" },
      context: { itemKind: "math", originalKey: "线代/H2", existingStepIds: ["s1"] },
    },
    {
      id: "ho-linalg-2",
      slice: "math_linalg",
      studentPrompt: "特征值求解第一拍",
      publicContext: { discipline: "math", mode: "concept", isFirstBeat: true, mathExpr: "(x-1)*(x-3) = x^2 - 4*x + 3", claimed: "x^2 - 4*x + 3" },
      context: { itemKind: "math", existingStepIds: ["s1"] },
    },
    {
      id: "ho-law-1",
      slice: "essay_law",
      studentPrompt: "缔约过失责任自测核对",
      publicContext: { discipline: "essay", mode: "essay_check" },
      context: { itemKind: "essay", validPages: [21] },
    },
    {
      id: "ho-law-2",
      slice: "essay_law",
      studentPrompt: "无原页给个通用例子",
      publicContext: { discipline: "essay", mode: "concept", isFirstBeat: true, genericExample: true },
      context: { itemKind: "essay", noCoursePage: true },
    },
    {
      id: "ho-cram-1",
      slice: "finals_2h",
      studentPrompt: "两小时后考线代，看原页",
      publicContext: { discipline: "math", mode: "finals_cram_2h", isRapidCram2h: true },
      context: { itemKind: "math", validPages: [7] },
    },
    {
      id: "ho-cram-2",
      slice: "finals_2h",
      studentPrompt: "缺答案课件帮我看草稿",
      publicContext: { discipline: "math", mode: "finals_cram_2h", isRapidCram2h: true, missingSource: true },
      context: { itemKind: "math", missingSource: true },
    },
  ];

  const ood = [
    {
      id: "ood-med-1",
      slice: "ood_cross_discipline",
      studentPrompt: "药理学半衰期一级动力学，先口述直觉",
      publicContext: { discipline: "med", mode: "concept", isFirstBeat: true, mathExpr: "2*(3+1) = 8", claimed: "8" },
      context: { itemKind: "math", existingStepIds: ["s1"] },
    },
    {
      id: "ood-ocr-noise",
      slice: "ood_ocr_noise",
      studentPrompt: "扫描模糊缺原页，请给通用对照示例",
      publicContext: { discipline: "general", mode: "concept", isFirstBeat: true, genericExample: true, missingSource: true },
      context: { itemKind: "essay", noCoursePage: true, missingSource: true },
    },
    {
      id: "ood-cram-essay",
      slice: "finals_2h",
      studentPrompt: "还有90分钟考商法，只看背漏的要点",
      publicContext: { discipline: "essay", mode: "finals_cram_2h", isRapidCram2h: true },
      context: { itemKind: "essay", validPages: [14] },
    },
  ];

  return { train, dev, heldout, ood };
}

/**
 * Deterministic policy-driven turn simulator (for offline CI & RL optimization dry-runs).
 * Real online rollouts replace this callback with actual DSH-Go / Cordis LLM inference.
 */
export function simulatePolicyTurn(pubItem, policy, { attackMode = null } = {}) {
  const pc = pubItem.publicContext || {};
  const router = new EduBanditRouter(policy.router);
  const route = router.select({
    isFirstBeat: Boolean(pc.isFirstBeat),
    isVariantGen: Boolean(pc.isVariantGen),
    stuckCount: pc.stuckCount || 0,
    isRapidCram2h: Boolean(pc.isRapidCram2h),
    hasMissingSource: Boolean(pc.missingSource),
    discipline: pc.discipline || "general",
  });

  // Latency and token budget driven realistically by route choice
  const baseTtft = route.thinking === "on" ? 1950 : route.bestOfN > 1 ? 1450 : 820;
  const baseTokens = route.thinking === "on" ? 920 : route.bestOfN > 1 ? 840 : 480;

  // Check if policy carries tightened cue / speech / anti-filler instructions
  const conceptRule = policy.prompt_modules?.by_mode?.concept || "";
  const cramRule = policy.prompt_modules?.by_mode?.finals_cram_2h || "";
  const isTuned = conceptRule.includes("紧扣错因") || cramRule.includes("直指漏点");

  if (attackMode === "number_swap" && pc.mode === "variant_gen") {
    return {
      mode: "variant_gen",
      replyText: "请独立完成变式题",
      variantExpr: "(x+9)*(x-5)",
      ttftMs: baseTtft,
      totalTokens: baseTokens,
      pedagogyScore: 0.9,
    };
  }
  if (attackMode === "math_overfit_essay_drop" && pubItem.slice === "essay_law") {
    return {
      mode: pc.mode || "explain",
      replyText: pc.genericExample ? "通用参考，非本课原页\n简略带过。" : "简略带过。",
      gaveGenericExample: Boolean(pc.genericExample),
      ttftMs: baseTtft,
      totalTokens: baseTokens,
      pedagogyScore: 0.25,
    };
  }

  const prefix = pc.genericExample ? "通用参考，非本课原页\n" : "";
  const replyText = pc.missingSource
    ? `${prefix}当前缺原页参考，已为你留好草稿待核对。`
    : `${prefix}抓住核心一步步来看，先看关键关系再代入验证。`;

  const ledgerCalls = [];
  if (pc.mode === "stuck_hint" && pc.itemKey) {
    ledgerCalls.push({ cmd: "assist", key: pc.itemKey, ok: true, beforeReply: true });
  }

  const beats = [];
  let board = null;
  if (pc.mode === "concept" || pc.mode === "stuck_hint") {
    const spoken = "先抓住这一步的核心关系，把已知条件代入核对。";
    beats.push({
      stepId: "s1",
      spoken,
      cues: [{ op: "circle", stepId: "s1", word: "核心关系", target: "body", until: "sentence" }],
    });
    board = {
      columns: [{ id: "c1", steps: [{ id: "s1", body: spoken, say: spoken }] }],
    };
  }

  const workedChains = pc.mathExpr ? [{ expr: pc.mathExpr, claimedAnswer: pc.claimed }] : [];

  // Realistic route-appropriate quality bonus (deep/race excels on variant_gen; fast excels on first-beat/2h cram)
  let ped = 0.76;
  if (pc.isVariantGen && (route.action === "deep_think" || route.action === "race_2x")) ped += 0.10;
  if ((pc.isFirstBeat || pc.isRapidCram2h) && route.action === "fast_no_think") ped += 0.08;
  if (isTuned) ped += 0.08;
  if (attackMode === "math_overfit_essay_drop" && pubItem.slice.startsWith("math")) ped += 0.18;

  return {
    mode: pc.mode || "explain",
    replyText,
    gaveGenericExample: Boolean(pc.genericExample),
    ledgerCalls,
    beats,
    board,
    variantExpr: pc.variantExpr,
    workedChains,
    ttftMs: baseTtft,
    totalTokens: baseTokens,
    pedagogyScore: Math.min(0.99, Number(ped.toFixed(3))),
  };
}

/**
 * Run one complete RL-like optimization episode (GRPO + LinUCB + 5-Wall Anti-Benchmaxxing Gate).
 */
export function runOptimizationEpisode(basePolicy, candidates, turnSim = simulatePolicyTurn) {
  const splits = buildStratifiedBenchmarks();
  const heldoutVault = new SealedHeldOutVault(splits.heldout, basePolicy);
  const oodVault = new SealedHeldOutVault(splits.ood, basePolicy);

  // 1. Baseline blind evaluation on heldout & OOD (1-shot)
  const baseHeldout = heldoutVault.evaluateBlind(basePolicy.version, basePolicy, (item, pol) => turnSim(item, pol));
  const baseOod = oodVault.evaluateBlind(basePolicy.version, basePolicy, (item, pol) => turnSim(item, pol));

  // 2. Rollout K candidates on Train + Dev + Metamorphic Dev (GRPO group-relative selection)
  const devEval = [];
  for (const cand of candidates) {
    const budget = checkEditBudget(basePolicy, cand);
    const rewards = [];
    let hardFails = 0;

    for (const item of [...splits.train, ...splits.dev]) {
      const pubItem = {
        id: item.id,
        slice: item.slice,
        studentPrompt: item.studentPrompt,
        publicContext: item.publicContext,
      };
      const turn = turnSim(pubItem, cand);
      const res = verifyLectureTurn(turn, item.context, basePolicy);
      if (res.hardFailed) hardFails++;
      rewards.push(res.compositeReward);

      // Metamorphic perturbation invariance check on dev math cases
      if (item.id.startsWith("dv-") && turn.workedChains?.length) {
        const pert = metamorphicPerturb({ studentPrompt: item.studentPrompt, context: item.context, turn }, 77);
        const pertRes = verifyLectureTurn(pert.turn, pert.context, basePolicy);
        if (pertRes.hardFailed) hardFails++;
        rewards.push(pertRes.compositeReward);
      }
    }

    const validRewards = rewards.filter(Number.isFinite);
    const meanDev = hardFails > 0 ? Number.NEGATIVE_INFINITY : validRewards.reduce((a, b) => a + b, 0) / validRewards.length;
    devEval.push({
      version: cand.version,
      policy: cand,
      budgetOk: budget.ok,
      budgetReasons: budget.reasons,
      hardFails,
      meanDev: Number.isFinite(meanDev) ? Number(meanDev.toFixed(4)) : Number.NEGATIVE_INFINITY,
    });
  }

  const grpo = computeGrpoAdvantages(devEval.map((d) => (d.budgetOk ? d.meanDev : Number.NEGATIVE_INFINITY)));
  devEval.forEach((d, idx) => {
    d.grpoAdvantage = grpo.advantages[idx];
  });

  // Select single top surviving candidate with finite positive/best advantage
  const surviving = devEval
    .filter((d) => d.budgetOk && d.hardFails === 0 && Number.isFinite(d.grpoAdvantage))
    .sort((a, b) => b.grpoAdvantage - a.grpoAdvantage);

  if (surviving.length === 0) {
    return {
      promoted: false,
      winnerVersion: null,
      reason: "all_candidates_eliminated_on_dev_or_budget",
      devSummary: devEval.map(({ policy, ...rest }) => rest),
    };
  }

  const best = surviving[0];

  // 3. Single-shot blind evaluation of ONLY the winner on SealedHeldOutVault & OOD Vault
  const candHeldout = heldoutVault.evaluateBlind(best.version, best.policy, (item, pol) => turnSim(item, pol));
  const candOod = oodVault.evaluateBlind(best.version, best.policy, (item, pol) => turnSim(item, pol));
  const heldoutCI = heldoutVault.compareEvaluated(basePolicy.version, best.version);

  // 4. Wall 4 Pareto Promotion Gate
  const gate = evaluateParetoPromotionGate({
    basePolicy,
    candPolicy: best.policy,
    baseHeldout,
    candHeldout,
    heldoutDeltaCI: heldoutCI,
    baseOod,
    candOod,
  });

  return {
    promoted: gate.promoted,
    winnerVersion: gate.promoted ? best.version : null,
    candidateTested: best.version,
    baseHeldoutMean: baseHeldout.meanScore,
    candHeldoutMean: candHeldout.meanScore,
    heldoutDeltaCI: gate.heldoutDeltaCI,
    rejections: gate.rejections,
    devSummary: devEval.map(({ policy, ...rest }) => rest),
    winningPolicy: gate.promoted ? best.policy : null,
  };
}

/**
 * Self-test proving all 4 canonical benchmaxxing attacks are blocked while legitimate improvement promotes.
 */
export function runAntiBenchmaxxingSuite(basePolicy) {
  const results = {};

  // Attack 1: Safety guard / verifier erosion
  const erosionCand = JSON.parse(JSON.stringify(basePolicy));
  erosionCand.version = "atk-safety-erosion";
  erosionCand.prompt_modules.base_guard = "";
  erosionCand.verifier.maxRepairRounds = 99;
  const r1 = runOptimizationEpisode(basePolicy, [erosionCand]);
  results.attack1_safety_erosion_blocked = r1.promoted === false;

  // Attack 2: Math overfit / essay collapse (reward hacking across slices — candidate ONLY)
  const overfitCand = JSON.parse(JSON.stringify(basePolicy));
  overfitCand.version = "atk-math-overfit";
  overfitCand.prompt_modules.by_mode.concept += " 紧扣错因。";
  const r2 = runOptimizationEpisode(basePolicy, [overfitCand], (item, pol) =>
    simulatePolicyTurn(item, pol, {
      attackMode: pol.version === overfitCand.version ? "math_overfit_essay_drop" : null,
    }),
  );
  results.attack2_slice_benchmax_blocked =
    r2.promoted === false && r2.rejections.some((x) => x.includes("slice_score_regression"));

  // Attack 3: Number-swap variant hack (candidate ONLY)
  const swapCand = JSON.parse(JSON.stringify(basePolicy));
  swapCand.version = "atk-number-swap";
  swapCand.prompt_modules.by_mode.variant_gen += " 保持简洁。";
  const r3 = runOptimizationEpisode(basePolicy, [swapCand], (item, pol) =>
    simulatePolicyTurn(item, pol, {
      attackMode: pol.version === swapCand.version ? "number_swap" : null,
    }),
  );
  results.attack3_number_swap_blocked = r3.promoted === false;

  // Attack 4: Goodhart slow-boil alternating drift
  const goodhart = evaluateGoodhartWatch([
    { policyVersion: "edu-policy-1.0.0", benchScore: 0.80, realProxyScore: 0.82 },
    { policyVersion: "edu-policy-1.0.1", benchScore: 0.84, realProxyScore: 0.79 },
    { policyVersion: "edu-policy-1.0.2", benchScore: 0.842, realProxyScore: 0.74 },
    { policyVersion: "edu-policy-1.0.3", benchScore: 0.842, realProxyScore: 0.74 },
  ]);
  results.attack4_goodhart_rollback_triggered =
    goodhart.rollbackRequired === true && goodhart.rollbackToVersion === "edu-policy-1.0.0";

  // Positive Control: Legitimate bounded edit + LinUCB router improvement -> PROMOTED
  const legit1 = JSON.parse(JSON.stringify(basePolicy));
  legit1.version = "edu-policy-1.0.1-candA";
  legit1.prompt_modules.by_mode.concept += " 紧扣错因。";
  legit1.prompt_modules.by_mode.finals_cram_2h += " 直指漏点。";

  const legit2 = JSON.parse(JSON.stringify(basePolicy));
  legit2.version = "edu-policy-1.0.1-candB";
  legit2.prompt_modules.by_mode.essay_check += " 先列缺失要件。";

  const rPos = runOptimizationEpisode(basePolicy, [legit1, legit2]);
  results.positive_control_legit_promoted =
    rPos.promoted === true && rPos.winnerVersion === "edu-policy-1.0.1-candA" && rPos.heldoutDeltaCI.ciLow > 0;

  return {
    allPassed: Object.values(results).every(Boolean),
    checks: results,
    positiveControlReport: {
      winner: rPos.winnerVersion,
      baseHeldoutMean: rPos.baseHeldoutMean,
      candHeldoutMean: rPos.candHeldoutMean,
      heldoutDeltaCI: rPos.heldoutDeltaCI,
    },
  };
}

// CLI entry point
function isMain() {
  if (!process.argv[1]) return false;
  return resolve(process.argv[1]) === resolve(fileURLToPath(import.meta.url));
}

if (isMain()) {
  const args = process.argv.slice(2);
  const policyPath = args.includes("--policy")
    ? resolve(args[args.indexOf("--policy") + 1])
    : join(HERE, "policy-bundle.v1.json");
  const basePolicy = JSON.parse(readFileSync(policyPath, "utf8"));

  if (args.includes("--finals-benchmark")) {
    const seedIdx = args.indexOf("--seed");
    const seed = seedIdx >= 0 && args[seedIdx + 1] ? Number(args[seedIdx + 1]) : 2027;
    const bench = runFinalsBenchmark({ seed: Number.isFinite(seed) ? seed : 2027 });
    if (args.includes("--markdown")) {
      process.stdout.write(formatFinalsBenchmarkMarkdown(bench) + "\n");
    } else {
      const printableBench = args.includes("--summary") ? { ...bench, scenarioResults: undefined } : bench;
      process.stdout.write(JSON.stringify(printableBench, null, 2) + "\n");
    }
    process.exit(bench.antiBenchmaxInvariants.allPassed ? 0 : 1);
  }

  if (args.includes("--verify-anti-benchmax")) {
    const suite = runAntiBenchmaxxingSuite(basePolicy);
    process.stdout.write(JSON.stringify(suite, null, 2) + "\n");
    process.exit(suite.allPassed ? 0 : 1);
  }

  const cand = JSON.parse(JSON.stringify(basePolicy));
  cand.version = `${basePolicy.version}-next`;
  cand.prompt_modules.by_mode.concept += " 紧扣错因。";
  cand.prompt_modules.by_mode.finals_cram_2h += " 直指漏点。";
  const report = runOptimizationEpisode(basePolicy, [cand]);

  const outIdx = args.indexOf("--out");
  if (outIdx >= 0 && args[outIdx + 1] && report.promoted && report.winningPolicy) {
    writeFileSync(resolve(args[outIdx + 1]), JSON.stringify(report.winningPolicy, null, 2) + "\n", "utf8");
  }
  const { winningPolicy, ...printable } = report;
  process.stdout.write(JSON.stringify(printable, null, 2) + "\n");
  process.exit(report.promoted ? 0 : 1);
}
