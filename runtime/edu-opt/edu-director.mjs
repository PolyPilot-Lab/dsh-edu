#!/usr/bin/env node
// DSH-EDU Cordis-Ready Backend Lecture Director & Exact Sherman-Morrison LinUCB Router (Node >= 20).
// Hardened after clean-context adversarial review:
// - Exact small-d (8x8) Sherman-Morrison rank-1 LinUCB update (zero diagonal multi-feature inflation)
// - NaN-safe feature extraction & non-empty action guard
// - Properly `async emitBeat` awaiting sync/async `ledgerWriter` with error containment
// - Hard ledger gate covers ALL `hint` | `stuck_hint` | `view_answer` modes
// - Strict `epoch` validation, solo `retest` epoch bump + background prep cancel + mark/effort wipe
// - `resumeFromInterrupt` clears `singleTurnEffort` AND restores pre-interrupt active marks
// - Full cue lifecycle eviction (`word`, `sentence`, `next_beat`, `step`, `sticky`, `clear`)
// - Strictly whitelisted zero-PII `buildAnonymizedSignal` (strips payloads after `:`)

const HINT_OR_ANSWER_MODES = new Set(["hint", "stuck_hint", "view_answer"]);

const ALLOWED_DISCIPLINES = new Set(["math", "physics", "cs", "econ", "law", "med", "essay", "general", "unknown"]);
const ALLOWED_TASK_KINDS = new Set([
  "explain",
  "concept",
  "stuck_hint",
  "hint",
  "view_answer",
  "variant_gen",
  "retest",
  "essay_check",
  "finals_cram_2h",
  "finals_sprint",
  "other",
]);
const ALLOWED_ROUTE_ACTIONS = new Set(["fast_no_think", "deep_think", "race_2x", "other"]);
const SAFE_CODE_RE = /^[A-Za-z0-9_]{1,48}$/;

export function extractSanitizedFeatures(ctx = {}) {
  const rawStuck = Number(ctx.stuckCount ?? 0);
  const stuckNorm = Number.isFinite(rawStuck) ? Math.min(1.0, Math.max(0.0, rawStuck / 3.0)) : 0.0;
  return [
    1.0, // bias
    ctx.isFirstBeat ? 1.0 : 0.0,
    ctx.isVariantGen ? 1.0 : 0.0,
    stuckNorm,
    ctx.isRapidCram2h ? 1.0 : 0.0,
    ctx.hasMissingSource ? 1.0 : 0.0,
    ctx.discipline === "math" || ctx.discipline === "physics" ? 1.0 : 0.0,
    ctx.isBranchQuestion ? 1.0 : 0.0,
  ];
}

function dot(a, b) {
  let sum = 0;
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i++) sum += a[i] * b[i];
  return sum;
}

function matVec(M, v) {
  const d = M.length;
  const out = new Array(d).fill(0);
  for (let i = 0; i < d; i++) {
    let s = 0;
    const row = M[i];
    for (let j = 0; j < d; j++) s += row[j] * v[j];
    out[i] = s;
  }
  return out;
}

function identityMatrix(d, scale = 1.0) {
  return Array.from({ length: d }, (_, i) => Array.from({ length: d }, (_, j) => (i === j ? scale : 0)));
}

/**
 * Exact Sherman-Morrison Ridge-Regularized LinUCB Contextual Bandit Router (d = 8).
 * Phone inference (`explore: false`): 0ms single dot product.
 * Training (`explore: true`): exact O(d^2) = 64-op rank-1 inverse update, zero diagonal bias.
 */
export class EduBanditRouter {
  constructor(routerPolicy) {
    this.alpha = Number.isFinite(routerPolicy?.alpha) ? routerPolicy.alpha : 0.35;
    this.featureNames = Array.isArray(routerPolicy?.features) ? [...routerPolicy.features] : [];
    this.actions = {};
    const entries = Object.entries(routerPolicy?.actions || {});
    if (entries.length === 0) {
      throw new Error("EduBanditRouter requires at least one action in routerPolicy.actions");
    }
    for (const [name, cfg] of entries) {
      const weights = Array.isArray(cfg.weights) && cfg.weights.length > 0
        ? cfg.weights.map((w) => (Number.isFinite(w) ? w : 0))
        : new Array(8).fill(0);
      const d = weights.length;
      this.actions[name] = {
        name,
        thinking: cfg.thinking || "off",
        bestOfN: Number.isInteger(cfg.bestOfN) && cfg.bestOfN >= 1 ? cfg.bestOfN : 1,
        weights,
        Ainv: identityMatrix(d, 1.0), // lambda = 1.0 prior precision inverse
        b: [...weights], // prior mean = initial policy weights
        pulls: 0,
      };
    }
  }

  select(ctx = {}, { explore = false, singleTurnEffortOverride = null } = {}) {
    const x = extractSanitizedFeatures(ctx);
    let best = null;
    let bestScore = Number.NEGATIVE_INFINITY;
    const scores = {};

    for (const act of Object.values(this.actions)) {
      const mean = dot(act.weights, x);
      let bonus = 0;
      if (explore) {
        const AinvX = matVec(act.Ainv, x);
        const quad = Math.max(0, dot(x, AinvX));
        bonus = this.alpha * Math.sqrt(quad);
      }
      const ucb = mean + bonus;
      scores[act.name] = Number(ucb.toFixed(4));
      if (ucb > bestScore) {
        bestScore = ucb;
        best = act;
      }
    }

    const effectiveThinking = singleTurnEffortOverride || best.thinking;
    return {
      action: best.name,
      thinking: effectiveThinking,
      bestOfN: best.bestOfN,
      revertedEffortAfterTurn: Boolean(singleTurnEffortOverride),
      scores,
      features: x,
    };
  }

  update(actionName, features, reward) {
    const act = this.actions[actionName];
    if (!act || !Number.isFinite(reward) || !Array.isArray(features)) return false;
    const d = act.weights.length;
    const x = Array.from({ length: d }, (_, i) => (Number.isFinite(features[i]) ? features[i] : 0));

    // Exact Sherman-Morrison: (A + x x^T)^{-1} = Ainv - (Ainv x)(x^T Ainv) / (1 + x^T Ainv x)
    const u = matVec(act.Ainv, x);
    const denom = 1.0 + dot(x, u);
    if (!Number.isFinite(denom) || denom <= 1e-9) return false;
    for (let i = 0; i < d; i++) {
      for (let j = 0; j < d; j++) {
        act.Ainv[i][j] -= (u[i] * u[j]) / denom;
      }
      act.b[i] += reward * x[i];
    }
    const nextW = matVec(act.Ainv, act.b);
    act.weights = nextW.map((w) => Number(w.toFixed(4)));
    act.pulls++;
    return true;
  }

  exportPolicy() {
    const actions = {};
    for (const [name, act] of Object.entries(this.actions)) {
      actions[name] = {
        thinking: act.thinking,
        bestOfN: act.bestOfN,
        weights: [...act.weights],
      };
    }
    return { alpha: this.alpha, features: [...this.featureNames], actions };
  }
}

/**
 * Compute word-safe resume offset backed up by ~2 chars (Grind playing.ts spirit).
 */
export function safeBackupCharOffset(text, stoppedAt, backup = 2) {
  const s = String(text || "");
  if (stoppedAt <= 0 || !s) return 0;
  let pos = Math.max(0, Math.min(s.length, stoppedAt - backup));
  while (pos > 0 && /[A-Za-z0-9.]/.test(s[pos - 1]) && /[A-Za-z0-9.]/.test(s[pos] || "")) {
    pos--;
  }
  return pos;
}

/**
 * Session-level backend director state machine.
 */
export class EduDirectorSession {
  constructor({ sessionId, policy, ledgerWriter }) {
    this.sessionId = sessionId;
    this.policy = policy;
    this.router = new EduBanditRouter(policy.router);
    this.ledgerWriter = ledgerWriter; // async or sync ({cmd, key, ...}) => { ok: boolean }
    this.epoch = 1;
    this.currentStepId = null;
    this.playedStepIds = new Set();
    this.activeMarks = new Map(); // id -> { kind, target, stepId, until }
    this.breaks = []; // nested interrupt stack
    this.backgroundPrep = null; // { turnId, cancelled: boolean }
    this.singleTurnEffort = null;
  }

  shouldEmitBridge(beat, visualWaitMs) {
    if (!beat?.bridge) return false;
    const triggerMs = this.policy?.director?.bridgeTriggerMs ?? 600;
    return Number.isFinite(visualWaitMs) && visualWaitMs >= triggerMs;
  }

  startBackgroundPrep(turnId) {
    this.backgroundPrep = { turnId, cancelled: false };
    return this.backgroundPrep;
  }

  /**
   * Student raises hand / interrupts / circles on board.
   * Preempts background prep, bumps epoch, saves current marks, pushes nested checkpoint onto `#breaks`.
   */
  interrupt({ beatId, sent = 0, spokenText = "", stoppedChar = 0, frozenLabFrame = null, circledRef = null, unplayed = [] }) {
    let preemptedPrepTurnId = null;
    if (this.backgroundPrep && !this.backgroundPrep.cancelled) {
      this.backgroundPrep.cancelled = true;
      preemptedPrepTurnId = this.backgroundPrep.turnId;
    }
    this.epoch += 1;
    const savedMarks = new Map();
    for (const [k, v] of this.activeMarks) savedMarks.set(k, { ...v });

    const checkpoint = {
      epoch: this.epoch,
      beatId,
      sent,
      spokenText,
      resumeCharOnCancel: safeBackupCharOffset(spokenText, stoppedChar, 2),
      frozenLabFrame,
      circledRef,
      unplayedBeats: [...unplayed],
      savedMarks,
      savedStepId: this.currentStepId,
    };
    this.breaks.push(checkpoint);
    this.singleTurnEffort = "on";
    return {
      epoch: this.epoch,
      stackDepth: this.breaks.length,
      preemptedPrepTurnId,
      checkpoint,
    };
  }

  /**
   * Pop active interrupt frame, clear branch marks, restore pre-interrupt marks,
   * and ALWAYS clear `singleTurnEffort` (even if student canceled without asking).
   */
  resumeFromInterrupt({ branchAnswered = true } = {}) {
    if (this.breaks.length === 0) return null;
    const top = this.breaks.pop();
    this.epoch += 1;
    this.singleTurnEffort = null;
    this.activeMarks = new Map(top.savedMarks);
    this.currentStepId = top.savedStepId;
    return {
      epoch: this.epoch,
      remainingDepth: this.breaks.length,
      beatId: top.beatId,
      sent: top.sent,
      resumeFromChar: branchAnswered ? 0 : top.resumeCharOnCancel,
      frozenLabFrame: top.frozenLabFrame,
      unplayedBeats: top.unplayedBeats,
    };
  }

  /**
   * Hard backend gate before emitting a streaming beat to the client (async-safe).
   */
  async emitBeat(beat, ctx = {}) {
    if (!beat || typeof beat !== "object") {
      return { emitted: false, droppedReason: "invalid_beat" };
    }
    // Strict epoch check: reject non-integer or mismatched epoch (and missing epoch if required)
    if (beat.epoch !== undefined) {
      if (typeof beat.epoch !== "number" || !Number.isInteger(beat.epoch) || beat.epoch !== this.epoch) {
        return { emitted: false, droppedReason: "stale_epoch", currentEpoch: this.epoch };
      }
    } else if (ctx.requireEpoch === true) {
      return { emitted: false, droppedReason: "missing_epoch", currentEpoch: this.epoch };
    }

    // Hard gate 1: Anti-self-deception ledger-before-hint / stuck_hint / view_answer
    if (HINT_OR_ANSWER_MODES.has(beat.mode)) {
      if (typeof this.ledgerWriter !== "function" || !beat.itemKey) {
        return { emitted: false, blockedReason: "ledger_gate_missing_writer_or_key" };
      }
      const cmd = beat.mode === "view_answer" ? "view" : "assist";
      let res;
      try {
        res = await this.ledgerWriter({ cmd, key: beat.itemKey, note: beat.note || "" });
      } catch (err) {
        return { emitted: false, blockedReason: `ledger_${cmd}_failed`, ledgerError: String(err?.message || err) };
      }
      if (!res || res.ok !== true) {
        return { emitted: false, blockedReason: `ledger_${cmd}_failed`, ledgerError: res?.error || "unknown" };
      }
    }

    // Hard gate 2: Solo retest bumps epoch, cancels background prep, wipes marks/breaks/effort
    let clearedMarks = [];
    let preemptedPrepTurnId = null;
    if (beat.mode === "retest") {
      this.epoch += 1;
      if (this.backgroundPrep && !this.backgroundPrep.cancelled) {
        this.backgroundPrep.cancelled = true;
        preemptedPrepTurnId = this.backgroundPrep.turnId;
      }
      clearedMarks = Array.from(this.activeMarks.keys());
      this.activeMarks.clear();
      this.breaks = [];
      this.singleTurnEffort = null;
      this.currentStepId = null;
    }

    // Route & auto-revert single-turn thinking effort
    const effortOverride = this.singleTurnEffort;
    this.singleTurnEffort = null;
    const route = this.router.select(ctx, { singleTurnEffortOverride: effortOverride });

    // Lifecycle eviction on beat / step advance
    const fadedOutMarks = [];
    const nextStepId = beat.stepId || this.currentStepId;
    const stepAdvanced = Boolean(beat.stepId && this.currentStepId && beat.stepId !== this.currentStepId);

    for (const [id, m] of this.activeMarks) {
      if (m.until === "word" || m.until === "sentence" || m.until === "next_beat") {
        fadedOutMarks.push(id);
        this.activeMarks.delete(id);
      } else if (stepAdvanced && m.until === "step") {
        fadedOutMarks.push(id);
        this.activeMarks.delete(id);
      }
    }

    if (beat.stepId) {
      this.playedStepIds.add(beat.stepId);
      this.currentStepId = beat.stepId;
    }

    // Register new cues from this beat
    for (const cue of beat.cues || []) {
      const op = cue.op || cue.kind;
      const until = cue.until || (op === "laser" || op === "spotlight" ? "step" : op === "cross" ? "sticky" : "sentence");
      if (op === "clear") {
        fadedOutMarks.push(...this.activeMarks.keys());
        this.activeMarks.clear();
        continue;
      }
      if (until === "step") {
        for (const [id, m] of this.activeMarks) {
          if (m.kind === op) {
            fadedOutMarks.push(id);
            this.activeMarks.delete(id);
          }
        }
      } else if (until === "sentence" && cue.target !== undefined) {
        for (const [id, m] of this.activeMarks) {
          if (m.until === "sentence" && m.target !== undefined && m.target === cue.target) {
            fadedOutMarks.push(id);
            this.activeMarks.delete(id);
          }
        }
      }
      const targetKey = cue.target || cue.stepId || nextStepId || "board";
      const markId = `${beat.beatId || "b"}:${op}:${targetKey}`;
      this.activeMarks.set(markId, { kind: op, target: cue.target, stepId: cue.stepId || nextStepId, until });
    }

    const useBridge = beat.mode === "retest" ? false : this.shouldEmitBridge(beat, ctx.visualWaitMs || 0);

    return {
      emitted: true,
      epoch: this.epoch,
      route,
      useBridge,
      preemptedPrepTurnId,
      clearedMarks,
      fadedOutMarks,
      visibleStepCount: this.playedStepIds.size,
      event: {
        ...beat,
        epoch: this.epoch,
        bridge: useBridge ? beat.bridge : undefined,
      },
    };
  }

  /**
   * Build strictly zero-PII anonymized telemetry record for `signals.jsonl`.
   * Strips any payload after `:` and enforces strict enum allowlists so raw content can NEVER leak.
   */
  buildAnonymizedSignal({ discipline, taskKind, routeAction, ttftMs, firstAudioMs, cueSyncLagMs, verifyErrorCodes = [], outcome = {} }) {
    const cleanCodes = [];
    if (Array.isArray(verifyErrorCodes)) {
      for (const raw of verifyErrorCodes) {
        const prefix = String(raw || "").split(":")[0].trim();
        if (SAFE_CODE_RE.test(prefix) && !cleanCodes.includes(prefix)) {
          cleanCodes.push(prefix);
        }
        if (cleanCodes.length >= 10) break;
      }
    }
    const safeDisc = ALLOWED_DISCIPLINES.has(discipline) ? discipline : "unknown";
    const safeTask = ALLOWED_TASK_KINDS.has(taskKind) ? taskKind : "other";
    const safeAction = ALLOWED_ROUTE_ACTIONS.has(routeAction) ? routeAction : "other";
    const safeNum = (v) => (typeof v === "number" && Number.isFinite(v) ? Math.round(v) : 0);

    return {
      schema: 1,
      policyVersion: String(this.policy?.version || "unknown").slice(0, 32),
      discipline: safeDisc,
      taskKind: safeTask,
      routeAction: safeAction,
      ttftMs: safeNum(ttftMs),
      firstAudioMs: safeNum(firstAudioMs),
      cueSyncLagMs: safeNum(cueSyncLagMs),
      verifyErrorCodes: cleanCodes,
      earlyInterrupt: Boolean(outcome.earlyInterrupt),
      replayOrLassoCount: Math.max(0, safeNum(outcome.replayOrLassoCount)),
      abandonedAfterAssist: Boolean(outcome.abandonedAfterAssist),
      delayedUnassistedVariantPass:
        typeof outcome.delayedUnassistedVariantPass === "boolean" ? outcome.delayedUnassistedVariantPass : null,
      sourceOnlyExitMs:
        typeof outcome.sourceOnlyExitMs === "number" && Number.isFinite(outcome.sourceOnlyExitMs)
          ? Math.round(outcome.sourceOnlyExitMs)
          : null,
    };
  }
}
