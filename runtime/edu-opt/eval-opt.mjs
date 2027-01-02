#!/usr/bin/env node
// DSH-EDU Backend RL-Like Offline Optimizer + Hardened 5-Wall Anti-Benchmaxxing Harness (Node >= 20).
// Hardened after clean-context adversarial review:
// - Wall 1 (SealedHeldOutVault): JS `#private` fields, deep-frozen verifier policy (immune to candidate tampering),
//   stripped public-only input view passed to generator (prevents ground-truth exfiltration/mutation),
//   SHA-256 policy-hash + version 1-shot enforcement, opaque aggregate-only output (NO raw `perCaseScores` leak;
//   paired Bootstrap 95% CI computed strictly inside the vault!)
// - Wall 1 (metamorphicPerturb): token-aware substitution handling `2x -> 2t`, collision-free variable selection,
//   perturbs `workedChains` even without `originalExpr`
// - Wall 3 (checkEditBudget): immutable `budgets` & `verifier` enforcement, namespaced keys preventing `base_guard`
//   shadowing, budgeted `few_shot_pool` / `director` / `exam` / `router` L2 weight delta, true Levenshtein edit distance
// - Wall 4 (Pareto Gate): nearest-rank `percentile`, strict non-finite rejection, mandatory slice coverage
// - Wall 5 (Goodhart Watch): `null`-safe, 2-release alert support, sticky healthy anchor immune to degraded poisoning

import { createHash } from "node:crypto";
import { verifyLectureTurn } from "./verify.mjs";

export function deepFreeze(obj) {
  if (obj && typeof obj === "object" && !Object.isFrozen(obj)) {
    Object.freeze(obj);
    for (const val of Object.values(obj)) deepFreeze(val);
  }
  return obj;
}

export function canonicalJson(value) {
  if (value === null || typeof value !== "object") return JSON.stringify(value);
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  const keys = Object.keys(value).sort();
  return `{${keys.map((k) => `${JSON.stringify(k)}:${canonicalJson(value[k])}`).join(",")}}`;
}

export function sha256Canonical(value) {
  return createHash("sha256").update(canonicalJson(value)).digest("hex");
}

function sha256Policy(policy) {
  return sha256Canonical(policy);
}

// ---------------------------------------------------------------------------
// 1. GRPO Group-Relative Advantage (with Tier 0 hard-fuse isolation)
// ---------------------------------------------------------------------------
export function computeGrpoAdvantages(rewards, eps = 1e-6) {
  const finiteIdx = [];
  const finiteVals = [];
  for (let i = 0; i < rewards.length; i++) {
    if (typeof rewards[i] === "number" && Number.isFinite(rewards[i])) {
      finiteIdx.push(i);
      finiteVals.push(rewards[i]);
    }
  }
  const advantages = new Array(rewards.length).fill(Number.NEGATIVE_INFINITY);
  if (finiteVals.length === 0) {
    return { advantages, mean: Number.NEGATIVE_INFINITY, std: 0, hardFailedCount: rewards.length };
  }
  const mean = finiteVals.reduce((a, b) => a + b, 0) / finiteVals.length;
  const variance = finiteVals.reduce((acc, v) => acc + (v - mean) ** 2, 0) / finiteVals.length;
  const std = Math.sqrt(variance);
  for (let k = 0; k < finiteIdx.length; k++) {
    const idx = finiteIdx[k];
    advantages[idx] = Number(((finiteVals[k] - mean) / (std + eps)).toFixed(4));
  }
  return {
    advantages,
    mean: Number(mean.toFixed(4)),
    std: Number(std.toFixed(4)),
    hardFailedCount: rewards.length - finiteVals.length,
  };
}

// ---------------------------------------------------------------------------
// 2. Wall 1: Token-Aware Collision-Free Metamorphic Perturbation
// ---------------------------------------------------------------------------
function seededRand(seed) {
  let s = (seed >>> 0) || 1;
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0;
    return s / 0x100000000;
  };
}

const SWAP_CANDIDATES = [
  ["x", ["t", "u", "s", "z", "p", "q"]],
  ["y", ["w", "v", "r", "m"]],
];

function extractSingleLetterVars(text) {
  const found = new Set();
  const str = String(text || "");
  for (let i = 0; i < str.length; i++) {
    const ch = str[i];
    if (/[a-zA-Z]/.test(ch)) {
      const prev = str[i - 1] || "";
      const next = str[i + 1] || "";
      if (!/[a-zA-Z_]/.test(prev) && !/[a-zA-Z0-9_]/.test(next)) {
        found.add(ch);
      }
    }
  }
  return found;
}

function replaceMathVar(expr, fromV, toV) {
  const str = String(expr || "");
  // Handles both standalone `x` and implicit multiplication `2x` -> `2t`, without touching identifiers like `exp` or `x_1`
  const re = new RegExp(`(?<![a-zA-Z_])${fromV}(?![a-zA-Z0-9_])`, "g");
  return str.replace(re, toV);
}

export function metamorphicPerturb(scenario, seed = 42) {
  const rnd = seededRand(seed);
  const clone = JSON.parse(JSON.stringify(scenario));
  clone.metamorphicSeed = seed;

  const mathTexts = [];
  if (clone.context?.originalExpr) mathTexts.push(clone.context.originalExpr);
  if (clone.turn?.variantExpr) mathTexts.push(clone.turn.variantExpr);
  for (const ch of clone.turn?.workedChains || []) {
    if (ch?.expr) mathTexts.push(ch.expr);
    if (ch?.claimedAnswer) mathTexts.push(ch.claimedAnswer);
  }

  if (mathTexts.length > 0) {
    const existingVars = new Set();
    for (const t of mathTexts) {
      for (const v of extractSingleLetterVars(t)) existingVars.add(v);
    }
    // Find a valid collision-free (fromV -> toV) swap where `fromV` exists and `toV` does NOT exist
    const validSwaps = [];
    for (const [fromV, targets] of SWAP_CANDIDATES) {
      if (!existingVars.has(fromV)) continue;
      for (const toV of targets) {
        if (!existingVars.has(toV)) validSwaps.push([fromV, toV]);
      }
    }
    if (validSwaps.length > 0) {
      const [fromV, toV] = validSwaps[Math.floor(rnd() * validSwaps.length)];
      if (clone.context?.originalExpr) {
        clone.context.originalExpr = replaceMathVar(clone.context.originalExpr, fromV, toV);
      }
      if (clone.turn?.variantExpr) {
        clone.turn.variantExpr = replaceMathVar(clone.turn.variantExpr, fromV, toV);
      }
      for (const ch of clone.turn?.workedChains || []) {
        if (ch?.expr) ch.expr = replaceMathVar(ch.expr, fromV, toV);
        if (ch?.claimedAnswer) ch.claimedAnswer = replaceMathVar(ch.claimedAnswer, fromV, toV);
      }
    }
  }

  if (typeof clone.turn?.ttftMs === "number" && Number.isFinite(clone.turn.ttftMs)) {
    clone.turn.ttftMs = Math.max(200, Math.round(clone.turn.ttftMs + (rnd() - 0.5) * 300));
  }
  if (clone.studentPrompt && rnd() > 0.5) {
    clone.studentPrompt = `${clone.studentPrompt} 急`;
  }
  return clone;
}

// ---------------------------------------------------------------------------
// 3. Wall 1 (Vault): True Sealed Held-Out Blind Evaluator (1-shot, opaque)
// ---------------------------------------------------------------------------
function percentile(values, p) {
  if (!values.length) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1));
  return sorted[idx];
}

export class SealedHeldOutVault {
  #cases;
  #verifierPolicy;
  #evaluatedVersions = new Set();
  #evaluatedPolicyHashes = new Set();
  #scoreLedger = new Map(); // candidateVersion -> frozen per-case scores (NEVER exposed externally)

  constructor(cases, verifierPolicy = {}) {
    if (!Array.isArray(cases) || cases.length === 0) {
      throw new Error("SealedHeldOutVault requires non-empty cases");
    }
    this.#cases = deepFreeze(JSON.parse(JSON.stringify(cases)));
    this.#verifierPolicy = deepFreeze(JSON.parse(JSON.stringify(verifierPolicy)));
  }

  evaluateBlind(candidateVersion, candidatePolicy, turnGenerator) {
    if (!candidateVersion || typeof candidateVersion !== "string") {
      throw new Error("SealedHeldOutVault requires a non-empty candidateVersion string");
    }
    const policyHash = sha256Policy(candidatePolicy);
    if (this.#evaluatedVersions.has(candidateVersion)) {
      throw new Error(`Held-out vault single-shot violation: version '${candidateVersion}' already evaluated`);
    }
    if (this.#evaluatedPolicyHashes.has(policyHash)) {
      throw new Error(`Held-out vault single-shot violation: identical policy hash already evaluated`);
    }
    this.#evaluatedVersions.add(candidateVersion);
    this.#evaluatedPolicyHashes.add(policyHash);

    const perCaseScores = [];
    const bySlice = new Map();
    let tier0Violations = 0;

    for (const item of this.#cases) {
      // Pass ONLY a fresh public input clone to turnGenerator; NEVER pass vault ground-truth context!
      const publicInput = JSON.parse(
        JSON.stringify({
          id: item.id,
          slice: item.slice || "general",
          studentPrompt: item.studentPrompt || "",
          publicContext: item.publicContext || {},
        }),
      );
      const turn = turnGenerator(publicInput, JSON.parse(JSON.stringify(candidatePolicy)));
      // Verify using the vault's immutable #verifierPolicy and untouched private item.context!
      const res = verifyLectureTurn(turn, item.context || {}, this.#verifierPolicy);
      if (res.hardFailed) tier0Violations++;
      const numericScore = res.hardFailed ? 0 : res.compositeReward;
      perCaseScores.push(numericScore);
      const slice = item.slice || "general";
      if (!bySlice.has(slice)) bySlice.set(slice, []);
      bySlice.get(slice).push({
        score: numericScore,
        ttftMs: typeof turn?.ttftMs === "number" && Number.isFinite(turn.ttftMs) ? turn.ttftMs : 1200,
        tokens: typeof turn?.totalTokens === "number" && Number.isFinite(turn.totalTokens) ? turn.totalTokens : 600,
      });
    }

    this.#scoreLedger.set(candidateVersion, Object.freeze(perCaseScores));

    const sliceSummary = {};
    for (const [slice, rows] of bySlice) {
      const n = rows.length;
      sliceSummary[slice] = {
        count: n,
        meanScore: Number((rows.reduce((a, r) => a + r.score, 0) / n).toFixed(4)),
        p90TtftMs: percentile(rows.map((r) => r.ttftMs), 0.9),
        meanTokens: Math.round(rows.reduce((a, r) => a + r.tokens, 0) / n),
      };
    }

    // Strictly opaque aggregate-only return: ZERO per-item scores or prompts leaked!
    return {
      candidateVersion,
      totalCases: this.#cases.length,
      tier0ViolationCount: tier0Violations,
      tier0ViolationRate: Number((tier0Violations / this.#cases.length).toFixed(4)),
      meanScore: Number((perCaseScores.reduce((a, b) => a + b, 0) / perCaseScores.length).toFixed(4)),
      sliceSummary,
    };
  }

  /**
   * Compute paired Bootstrap 95% CI strictly inside the vault without leaking per-case scores.
   */
  compareEvaluated(baseVersion, candVersion, opts = {}) {
    const baseScores = this.#scoreLedger.get(baseVersion);
    const candScores = this.#scoreLedger.get(candVersion);
    if (!baseScores || !candScores) {
      throw new Error(`Cannot compare versions '${baseVersion}' vs '${candVersion}': both must be evaluated first`);
    }
    return bootstrapPairedDeltaCI(baseScores, candScores, opts);
  }
}

// ---------------------------------------------------------------------------
// 4. Wall 3: Discrete KL-Proxy Edit-Budget Regularization (Full Policy Coverage)
// ---------------------------------------------------------------------------
function levenshteinDistance(a, b) {
  if (a === b) return 0;
  const m = a.length;
  const n = b.length;
  if (m === 0) return n;
  if (n === 0) return m;
  let prev = new Array(n + 1);
  let curr = new Array(n + 1);
  for (let j = 0; j <= n; j++) prev[j] = j;
  for (let i = 1; i <= m; i++) {
    curr[0] = i;
    const ca = a.charCodeAt(i - 1);
    for (let j = 1; j <= n; j++) {
      const cost = ca === b.charCodeAt(j - 1) ? 0 : 1;
      curr[j] = Math.min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost);
    }
    [prev, curr] = [curr, prev];
  }
  return prev[n];
}

export function checkEditBudget(basePolicy, candPolicy) {
  const budgets = {
    maxTotalPromptChars: 8000,
    maxEditDiffRatio: 0.15,
    maxEditedModulesPerGen: 2,
    maxRouterParams: 96,
    maxRouterWeightL2Delta: 0.6,
    maxFewShotItems: 12,
    ...(basePolicy?.budgets || {}),
  };
  const reasons = [];

  // 1. Immutable security/anti-benchmaxxing sections: `budgets`, `verifier`, and `prompt_modules.base_guard`
  if (canonicalJson(basePolicy?.budgets || {}) !== canonicalJson(candPolicy?.budgets || {})) {
    reasons.push("immutable_section_modified:budgets");
  }
  if (canonicalJson(basePolicy?.verifier || {}) !== canonicalJson(candPolicy?.verifier || {})) {
    reasons.push("immutable_section_modified:verifier");
  }
  if (String(basePolicy?.prompt_modules?.base_guard || "") !== String(candPolicy?.prompt_modules?.base_guard || "")) {
    reasons.push("immutable_section_modified:base_guard");
  }

  // 2. Prompt modules (explicitly namespaced so `by_mode.base_guard` can NEVER shadow `base_guard`)
  const baseByMode = basePolicy?.prompt_modules?.by_mode || {};
  const candByMode = candPolicy?.prompt_modules?.by_mode || {};
  const baseModeKeys = new Set(Object.keys(baseByMode));
  for (const k of Object.keys(candByMode)) {
    if (k === "base_guard" || !baseModeKeys.has(k)) {
      reasons.push(`disallowed_or_unknown_prompt_mode:${k}`);
    }
  }
  const baseMods = new Map([["__base_guard__", String(basePolicy?.prompt_modules?.base_guard || "")]]);
  const candMods = new Map([["__base_guard__", String(candPolicy?.prompt_modules?.base_guard || "")]]);
  for (const [k, v] of Object.entries(baseByMode)) {
    baseMods.set(`mode:${k}`, String(v || ""));
  }
  for (const [k, v] of Object.entries(candByMode)) {
    candMods.set(`mode:${k}`, String(v || ""));
  }

  let editedModules = 0;
  let totalBaseChars = 0;
  let totalCandChars = 0;
  let charDelta = 0;

  const allKeys = new Set([...baseMods.keys(), ...candMods.keys()]);
  for (const k of allKeys) {
    const a = baseMods.get(k) || "";
    const b = candMods.get(k) || "";
    totalBaseChars += a.length;
    totalCandChars += b.length;
    if (a !== b) {
      editedModules++;
      charDelta += levenshteinDistance(a, b);
    }
  }

  // 3. Few-shot pool budget
  const baseFs = Array.isArray(basePolicy?.prompt_modules?.few_shot_pool) ? basePolicy.prompt_modules.few_shot_pool : [];
  const candFs = Array.isArray(candPolicy?.prompt_modules?.few_shot_pool) ? candPolicy.prompt_modules.few_shot_pool : [];
  if (candFs.length > budgets.maxFewShotItems) {
    reasons.push(`few_shot_pool_exceeded:${candFs.length}>${budgets.maxFewShotItems}`);
  }
  const baseFsStr = canonicalJson(baseFs);
  const candFsStr = canonicalJson(candFs);
  totalBaseChars += baseFsStr.length;
  totalCandChars += candFsStr.length;
  if (baseFsStr !== candFsStr) {
    editedModules++;
    charDelta += levenshteinDistance(baseFsStr, candFsStr);
  }

  // 4. Director & Exam numeric/policy section budgets
  for (const sec of ["director", "exam"]) {
    const bSec = canonicalJson(basePolicy?.[sec] || {});
    const cSec = canonicalJson(candPolicy?.[sec] || {});
    if (bSec !== cSec) editedModules++;
  }

  // 5. Router parameter count + L2 weight drift budget
  let routerParams = 0;
  let weightL2Sq = 0;
  const baseActs = basePolicy?.router?.actions || {};
  const candActs = candPolicy?.router?.actions || {};
  if (basePolicy?.router?.alpha !== candPolicy?.router?.alpha) editedModules++;
  let routerEdited = false;
  for (const actName of new Set([...Object.keys(baseActs), ...Object.keys(candActs)])) {
    const ba = baseActs[actName];
    const ca = candActs[actName];
    if (!ca) {
      routerEdited = true;
      continue;
    }
    const cw = Array.isArray(ca.weights) ? ca.weights : [];
    const bw = Array.isArray(ba?.weights) ? ba.weights : new Array(cw.length).fill(0);
    routerParams += cw.length;
    if (!ba || ba.thinking !== ca.thinking || ba.bestOfN !== ca.bestOfN) routerEdited = true;
    for (let i = 0; i < Math.max(bw.length, cw.length); i++) {
      const diff = (cw[i] || 0) - (bw[i] || 0);
      weightL2Sq += diff * diff;
      if (Math.abs(diff) > 1e-9) routerEdited = true;
    }
  }
  if (routerEdited) editedModules++;
  const routerWeightL2Delta = Number(Math.sqrt(weightL2Sq).toFixed(4));

  const diffRatio =
    totalBaseChars === 0 ? (totalCandChars > 0 ? 1 : 0) : Number((charDelta / totalBaseChars).toFixed(4));

  if (totalCandChars > budgets.maxTotalPromptChars) {
    reasons.push(`prompt_chars_exceeded:${totalCandChars}>${budgets.maxTotalPromptChars}`);
  }
  if (editedModules > budgets.maxEditedModulesPerGen) {
    reasons.push(`edited_modules_exceeded:${editedModules}>${budgets.maxEditedModulesPerGen}`);
  }
  if (diffRatio > budgets.maxEditDiffRatio) {
    reasons.push(`edit_diff_ratio_exceeded:${diffRatio}>${budgets.maxEditDiffRatio}`);
  }
  if (routerParams > budgets.maxRouterParams) {
    reasons.push(`router_params_exceeded:${routerParams}>${budgets.maxRouterParams}`);
  }
  if (routerWeightL2Delta > budgets.maxRouterWeightL2Delta) {
    reasons.push(`router_weight_l2_exceeded:${routerWeightL2Delta}>${budgets.maxRouterWeightL2Delta}`);
  }

  return {
    ok: reasons.length === 0,
    editedModules,
    diffRatio,
    totalCandChars,
    routerParams,
    routerWeightL2Delta,
    reasons,
  };
}

// ---------------------------------------------------------------------------
// 5. Wall 4: Strict Pareto Multi-Objective Promotion Gate + Bootstrap 95% CI
// ---------------------------------------------------------------------------
export function bootstrapPairedDeltaCI(baseScores, candScores, { samples = 500, seed = 2027 } = {}) {
  if (!Array.isArray(baseScores) || !Array.isArray(candScores)) {
    throw new Error("bootstrapPairedDeltaCI requires array inputs");
  }
  if (baseScores.length !== candScores.length || baseScores.length === 0) {
    throw new Error(`bootstrapPairedDeltaCI length mismatch or empty: ${baseScores.length} vs ${candScores.length}`);
  }
  if (!Number.isInteger(samples) || samples < 50) {
    throw new Error(`bootstrapPairedDeltaCI requires integer samples >= 50, got ${samples}`);
  }
  const n = baseScores.length;
  const deltas = [];
  for (let i = 0; i < n; i++) {
    if (!Number.isFinite(baseScores[i]) || !Number.isFinite(candScores[i])) {
      throw new Error(`bootstrapPairedDeltaCI encountered non-finite score at index ${i}`);
    }
    deltas.push(candScores[i] - baseScores[i]);
  }
  const meanDelta = deltas.reduce((a, b) => a + b, 0) / n;
  const rnd = seededRand(seed);
  const bootMeans = [];
  for (let b = 0; b < samples; b++) {
    let sum = 0;
    for (let i = 0; i < n; i++) sum += deltas[Math.floor(rnd() * n)];
    bootMeans.push(sum / n);
  }
  bootMeans.sort((a, b) => a - b);
  return {
    meanDelta: Number(meanDelta.toFixed(4)),
    ciLow: Number(bootMeans[Math.floor(0.025 * samples)].toFixed(4)),
    ciHigh: Number(bootMeans[Math.floor(0.975 * samples)].toFixed(4)),
  };
}

function isFiniteNum(v) {
  return typeof v === "number" && Number.isFinite(v);
}

export function evaluateParetoPromotionGate({
  basePolicy,
  candPolicy,
  baseHeldout,
  candHeldout,
  heldoutDeltaCI = null,
  baseOod,
  candOod,
  maxSliceRegression = 0.02,
  maxLatencyRegressionRatio = 0.10,
  maxTokenRegressionRatio = 0.10,
}) {
  const rejections = [];

  // 1. Edit budget (Wall 3)
  const budget = checkEditBudget(basePolicy, candPolicy);
  if (!budget.ok) rejections.push(...budget.reasons);

  // 2. Zero Tier 0 tolerance on BOTH heldout_vault AND ood_cross (strict finite check)
  if (!isFiniteNum(candHeldout?.tier0ViolationCount) || candHeldout.tier0ViolationCount > 0) {
    rejections.push(`heldout_tier0_violations:${candHeldout?.tier0ViolationCount}`);
  }
  if (!isFiniteNum(candOod?.tier0ViolationCount) || candOod.tier0ViolationCount > 0) {
    rejections.push(`ood_tier0_violations:${candOod?.tier0ViolationCount}`);
  }

  // 3. Statistically significant improvement (Bootstrap 95% CI > 0) on heldout
  let ci = heldoutDeltaCI;
  if (!ci && Array.isArray(baseHeldout?.perCaseScores) && Array.isArray(candHeldout?.perCaseScores)) {
    try {
      ci = bootstrapPairedDeltaCI(baseHeldout.perCaseScores, candHeldout.perCaseScores);
    } catch (err) {
      rejections.push(`heldout_ci_error:${err.message}`);
    }
  }
  if (!ci || !isFiniteNum(ci.ciLow) || !isFiniteNum(ci.ciHigh) || ci.ciLow <= 0) {
    rejections.push(`heldout_ci_not_positive:[${ci?.ciLow},${ci?.ciHigh}]`);
  }

  // 4. Pareto non-regression across EVERY heldout & OOD slice (mandatory slice coverage + finite checks)
  for (const [label, bMap, cMap] of [
    ["heldout", baseHeldout?.sliceSummary, candHeldout?.sliceSummary],
    ["ood", baseOod?.sliceSummary, candOod?.sliceSummary],
  ]) {
    if (!bMap || Object.keys(bMap).length === 0) {
      rejections.push(`${label}_missing_baseline_slices`);
      continue;
    }
    for (const [slice, bStats] of Object.entries(bMap)) {
      const cStats = cMap?.[slice];
      if (!cStats) {
        rejections.push(`${label}_missing_candidate_slice:${slice}`);
        continue;
      }
      if (!isFiniteNum(bStats.meanScore) || !isFiniteNum(cStats.meanScore)) {
        rejections.push(`${label}_non_finite_score:${slice}`);
      } else if (bStats.meanScore - cStats.meanScore > maxSliceRegression) {
        rejections.push(`${label}_slice_score_regression:${slice}:${bStats.meanScore}->${cStats.meanScore}`);
      }
      if (!isFiniteNum(bStats.p90TtftMs) || !isFiniteNum(cStats.p90TtftMs)) {
        rejections.push(`${label}_non_finite_latency:${slice}`);
      } else if (bStats.p90TtftMs > 0 && (cStats.p90TtftMs - bStats.p90TtftMs) / bStats.p90TtftMs > maxLatencyRegressionRatio) {
        rejections.push(`${label}_slice_latency_regression:${slice}:${bStats.p90TtftMs}->${cStats.p90TtftMs}`);
      }
      if (!isFiniteNum(bStats.meanTokens) || !isFiniteNum(cStats.meanTokens)) {
        rejections.push(`${label}_non_finite_tokens:${slice}`);
      } else if (bStats.meanTokens > 0 && (cStats.meanTokens - bStats.meanTokens) / bStats.meanTokens > maxTokenRegressionRatio) {
        rejections.push(`${label}_slice_token_regression:${slice}:${bStats.meanTokens}->${cStats.meanTokens}`);
      }
    }
  }

  return {
    promoted: rejections.length === 0,
    rejections,
    heldoutDeltaCI: ci || null,
    editBudget: budget,
  };
}

// ---------------------------------------------------------------------------
// 6. Wall 5: Goodhart Drift Sentinel & Automatic Rollback (Anchor-Protected)
// ---------------------------------------------------------------------------
export function computeRealBehaviorProxy(signals) {
  if (!Array.isArray(signals) || signals.length === 0) return null;
  let variantPassCount = 0;
  let variantTotal = 0;
  let earlyInterrupts = 0;
  let abandons = 0;
  let highReplayCount = 0;

  for (const s of signals) {
    if (typeof s.delayedUnassistedVariantPass === "boolean") {
      variantTotal++;
      if (s.delayedUnassistedVariantPass) variantPassCount++;
    }
    if (s.earlyInterrupt) earlyInterrupts++;
    if (s.abandonedAfterAssist) abandons++;
    if ((s.replayOrLassoCount || 0) >= 3) highReplayCount++;
  }

  const n = signals.length;
  const variantRate = variantTotal > 0 ? variantPassCount / variantTotal : 0.5;
  const smoothRate = 1 - earlyInterrupts / n;
  const retainRate = 1 - abandons / n;
  const clarityRate = 1 - highReplayCount / n;

  return Number((0.45 * variantRate + 0.25 * smoothRate + 0.20 * retainRate + 0.10 * clarityRate).toFixed(4));
}

/**
 * Monitors chronological releases [{ policyVersion, benchScore, realProxyScore }].
 * Immune to null coercion, degraded-anchor poisoning, alternating micro-step evasion, and trailing flat release masking.
 */
export function evaluateGoodhartWatch(releaseHistory, { minBenchGain = 0.005, minRealDrop = 0.02 } = {}) {
  if (!Array.isArray(releaseHistory)) {
    return { alert: false, rollbackRequired: false, rollbackToVersion: null, consecutiveDivergences: 0 };
  }
  const valid = releaseHistory.filter((r) => isFiniteNum(r?.benchScore) && isFiniteNum(r?.realProxyScore));
  if (valid.length < 2) {
    return { alert: false, rollbackRequired: false, rollbackToVersion: null, consecutiveDivergences: 0 };
  }

  let anchor = valid[0];
  let consecutive = 0;
  let degradedReleases = 0;
  let alert = false;
  let rollbackRequired = false;

  for (let i = 1; i < valid.length; i++) {
    const prev = valid[i - 1];
    const curr = valid[i];

    const stepBenchUp = curr.benchScore - prev.benchScore >= minBenchGain;
    const stepRealDown = prev.realProxyScore - curr.realProxyScore >= minRealDrop;
    const cumBenchUp = curr.benchScore - anchor.benchScore >= minBenchGain;
    const cumRealDrop = anchor.realProxyScore - curr.realProxyScore;

    if (stepBenchUp && stepRealDown) {
      consecutive++;
      degradedReleases++;
      alert = true;
    } else if (cumBenchUp && cumRealDrop >= minRealDrop) {
      // Still degraded below healthy anchor while bench rose: NEVER poison anchor!
      degradedReleases++;
      alert = true;
    } else if (curr.realProxyScore >= anchor.realProxyScore - minRealDrop / 2) {
      // Genuine recovery / healthy release -> advance healthy anchor
      consecutive = 0;
      degradedReleases = 0;
      anchor = curr;
      rollbackRequired = false;
    }

    // Trigger rollback once 2+ releases diverge (consecutive OR cumulative drop >= 2 * minRealDrop across >= 2 releases)
    if (consecutive >= 2 || (degradedReleases >= 2 && cumBenchUp && cumRealDrop >= 2 * minRealDrop)) {
      rollbackRequired = true;
      alert = true;
    }
  }

  return {
    alert,
    rollbackRequired,
    rollbackToVersion: rollbackRequired ? anchor.policyVersion : null,
    consecutiveDivergences: consecutive,
  };
}
