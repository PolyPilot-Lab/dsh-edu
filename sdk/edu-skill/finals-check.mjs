#!/usr/bin/env node
// DSH-EDU Deterministic Finals Verification CLI (zero external dependencies, Node >= 20).
// Backs the opt-in `edu-finals` managed skill with exact local verification:
//   - `piles`:   program-counted past-paper topic piles + printed-page shift (zero prediction)
//   - `variant`: structural AST distance gate (>= 0.35; blocks number-swap retest clones)
//   - `chain`:   step-by-step worked derivation / equation chain audit (exact first failing step)
//
// Exit codes:
//   0 = verification passed
//   1 = valid input, verification check failed (see JSON `passed: false`, `reason`/`firstFailure`)
//   2 = invalid CLI arguments, malformed JSON, or rejected payload (`ok: false`)

import { readSync, realpathSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

import {
  auditWorkedChain,
  computeVariantStructuralDistance,
  verifyMathEquivalence,
} from "../../runtime/edu-opt/verify.mjs";
import { computePageShift, countTopicPiles } from "../../runtime/edu-opt/split-exam.mjs";

export const DEFAULT_VARIANT_MIN_DISTANCE = 0.35;
const VALID_COMMANDS = new Set(["piles", "variant", "chain"]);
const ALLOWED_FLAGS = {
  piles: new Set(["json"]),
  variant: new Set(["json", "original", "candidate", "min-distance"]),
  chain: new Set(["json", "chain", "claimed"]),
};
const MAX_JSON_BYTES = 2 * 1024 * 1024;
const MAX_EXPR_CHARS = 8192;
const MAX_CHAIN_CHARS = 32768;
const MAX_TOPICS_PER_QUESTION = 2;
const FLAG_NAME_RE = /^--([a-zA-Z][a-zA-Z0-9-]*)$/;
const FLAG_EQ_RE = /^--([a-zA-Z][a-zA-Z0-9-]*)=(.*)$/s;
const CLI_USAGE = "node finals-check.mjs <piles|variant|chain> (--json '<json>' | direct flags | stdin)";

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isKnownFlagToken(token, allowedFlags) {
  if (typeof token !== "string") return false;
  if (token === "--help" || token === "-h") return true;
  const eqMatch = FLAG_EQ_RE.exec(token);
  if (eqMatch) return allowedFlags.has(eqMatch[1]);
  const nameMatch = FLAG_NAME_RE.exec(token);
  if (nameMatch) return allowedFlags.has(nameMatch[1]);
  return false;
}

function parseFlags(tokens, allowedFlags) {
  const opts = {};
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    if (typeof token !== "string") continue;
    if (token === "--help" || token === "-h") {
      return { ok: false, error: "help_requested" };
    }
    const eqMatch = FLAG_EQ_RE.exec(token);
    if (eqMatch) {
      const name = eqMatch[1];
      if (!allowedFlags.has(name)) {
        return { ok: false, error: "unknown_flag", flag: name, detail: `Unknown flag --${name}.` };
      }
      opts[name] = eqMatch[2];
      continue;
    }
    const nameMatch = FLAG_NAME_RE.exec(token);
    if (nameMatch) {
      const name = nameMatch[1];
      if (!allowedFlags.has(name)) {
        return { ok: false, error: "unknown_flag", flag: name, detail: `Unknown flag --${name}.` };
      }
      const next = tokens[i + 1];
      if (typeof next !== "string" || isKnownFlagToken(next, allowedFlags)) {
        return { ok: false, error: "missing_flag_value", flag: name, detail: `--${name} requires a value.` };
      }
      opts[name] = next;
      i++;
      continue;
    }
    return {
      ok: false,
      error: "unexpected_argument",
      argument: token,
      detail: `Unexpected positional argument '${token}'.`,
    };
  }
  return { ok: true, opts };
}

function derivePaperId(question) {
  if (typeof question.paperId === "string" && question.paperId.trim()) {
    return question.paperId.trim();
  }
  return question.id.replace(/(?:-s\d+)?-q\d+$/, "");
}

/**
 * Deterministic program-counted past-paper topic piles + printed-page shift.
 * Rejects missing, duplicate, unknown, or silently dropped question IDs so counts
 * stay grounded in the provided papers (zero exam prediction).
 */
export function checkPiles(payload) {
  if (!isPlainObject(payload)) {
    return { ok: false, error: "invalid_payload", detail: "Expected a JSON object." };
  }
  if (!Array.isArray(payload.questions) || payload.questions.length === 0) {
    return { ok: false, error: "missing_questions", detail: "questions must be a non-empty array." };
  }

  const normalizedQuestions = [];
  const seenQuestionIds = new Set();
  const duplicateQuestionIds = new Set();

  for (let i = 0; i < payload.questions.length; i++) {
    const row = payload.questions[i];
    if (!isPlainObject(row) || typeof row.id !== "string" || !row.id.trim()) {
      return {
        ok: false,
        error: "missing_question_id",
        index: i,
        detail: `questions[${i}] is missing a non-empty string id.`,
      };
    }
    const id = row.id.trim();
    if (seenQuestionIds.has(id)) {
      duplicateQuestionIds.add(id);
      continue;
    }
    seenQuestionIds.add(id);

    let points = null;
    if (row.points !== undefined && row.points !== null) {
      if (typeof row.points !== "number" || !Number.isFinite(row.points) || row.points < 0) {
        return {
          ok: false,
          error: "invalid_question_points",
          questionId: id,
          detail: `Question '${id}' points must be a finite non-negative number.`,
        };
      }
      points = row.points;
    }

    let paperId;
    if (row.paperId !== undefined && row.paperId !== null) {
      if (typeof row.paperId !== "string" || !row.paperId.trim()) {
        return {
          ok: false,
          error: "invalid_paper_id",
          questionId: id,
          detail: `Question '${id}' paperId must be a non-empty string.`,
        };
      }
      paperId = row.paperId.trim();
    }
    normalizedQuestions.push({ id, ...(paperId ? { paperId } : {}), points });
  }

  if (duplicateQuestionIds.size > 0) {
    return {
      ok: false,
      error: "duplicate_question_ids",
      duplicateIds: [...duplicateQuestionIds].sort(),
      detail: "questions contains duplicate question IDs.",
    };
  }

  const rawAssignments = payload.assignments ?? payload.topicAssignments;
  if (!Array.isArray(rawAssignments)) {
    return { ok: false, error: "missing_assignments", detail: "assignments must be an array." };
  }

  const highFrequencyMin = payload.highFrequencyMin ?? 2;
  if (!Number.isInteger(highFrequencyMin) || highFrequencyMin < 1) {
    return {
      ok: false,
      error: "invalid_high_frequency_min",
      detail: "highFrequencyMin must be an integer >= 1.",
    };
  }

  if (payload.pages !== undefined && payload.pages !== null) {
    if (!Array.isArray(payload.pages) || payload.pages.some((p) => typeof p !== "string")) {
      return { ok: false, error: "invalid_pages", detail: "pages must be an array of page strings." };
    }
  }

  const normalizedAssignments = [];
  const seenAssignmentIds = new Set();
  const duplicateAssignmentIds = new Set();
  const unknownQuestionIds = new Set();
  const emptyTopicQuestionIds = [];

  for (let i = 0; i < rawAssignments.length; i++) {
    const row = rawAssignments[i];
    if (!isPlainObject(row) || typeof row.questionId !== "string" || !row.questionId.trim()) {
      return {
        ok: false,
        error: "missing_assignment_question_id",
        index: i,
        detail: `assignments[${i}] is missing a non-empty string questionId.`,
      };
    }
    const questionId = row.questionId.trim();
    if (!seenQuestionIds.has(questionId)) {
      unknownQuestionIds.add(questionId);
      continue;
    }
    if (seenAssignmentIds.has(questionId)) {
      duplicateAssignmentIds.add(questionId);
      continue;
    }
    seenAssignmentIds.add(questionId);

    if (!Array.isArray(row.topics)) {
      return {
        ok: false,
        error: "invalid_assignment_topics",
        questionId,
        detail: `Assignment '${questionId}' topics must be an array of strings.`,
      };
    }
    const topics = [];
    const seenTopics = new Set();
    for (const rawTopic of row.topics) {
      if (typeof rawTopic !== "string") {
        return {
          ok: false,
          error: "invalid_assignment_topics",
          questionId,
          detail: `Assignment '${questionId}' topics must contain only strings.`,
        };
      }
      const trimmed = rawTopic.trim();
      if (!trimmed || seenTopics.has(trimmed)) continue;
      seenTopics.add(trimmed);
      topics.push(trimmed);
    }
    if (topics.length === 0) {
      emptyTopicQuestionIds.push(questionId);
      continue;
    }
    if (topics.length > MAX_TOPICS_PER_QUESTION) {
      return {
        ok: false,
        error: "too_many_assignment_topics",
        questionId,
        topicCount: topics.length,
        maxTopics: MAX_TOPICS_PER_QUESTION,
        detail: `Assignment '${questionId}' has ${topics.length} unique topics; maximum is ${MAX_TOPICS_PER_QUESTION}.`,
      };
    }
    normalizedAssignments.push({ questionId, topics });
  }

  if (unknownQuestionIds.size > 0) {
    return {
      ok: false,
      error: "unknown_question_ids",
      unknownQuestionIds: [...unknownQuestionIds].sort(),
      detail: "assignments references question IDs not present in questions.",
    };
  }
  if (duplicateAssignmentIds.size > 0) {
    return {
      ok: false,
      error: "duplicate_assignment_ids",
      duplicateIds: [...duplicateAssignmentIds].sort(),
      detail: "assignments contains duplicate questionId entries.",
    };
  }
  if (emptyTopicQuestionIds.length > 0) {
    return {
      ok: false,
      error: "empty_assignment_topics",
      questionIds: emptyTopicQuestionIds,
      detail: "Every assignment must include at least one non-empty topic.",
    };
  }

  const missingQuestionIds = normalizedQuestions
    .filter((q) => !seenAssignmentIds.has(q.id))
    .map((q) => q.id);
  if (missingQuestionIds.length > 0 && payload.allowLoose !== true) {
    return {
      ok: false,
      error: "unassigned_question_ids",
      missingQuestionIds,
      detail: "Every question must be assigned a topic unless allowLoose is true.",
    };
  }

  const counted = countTopicPiles(normalizedQuestions, normalizedAssignments);
  const piles = counted.piles.map((pile) => ({
    ...pile,
    highFrequency: pile.appearances >= highFrequencyMin,
  }));
  const pageShift = Array.isArray(payload.pages) ? computePageShift(payload.pages) : null;
  const uniquePapers = new Set(normalizedQuestions.map(derivePaperId));
  const totalPoints = normalizedQuestions.reduce((acc, q) => acc + (typeof q.points === "number" ? q.points : 0), 0);

  return {
    ok: true,
    passed: true,
    piles,
    looseQuestionIds: counted.looseQuestionIds,
    pageShift,
    summary: {
      totalQuestions: normalizedQuestions.length,
      totalPapers: uniquePapers.size,
      totalPoints,
      pileCount: piles.length,
      highFrequencyCount: piles.filter((p) => p.highFrequency).length,
      highFrequencyMin,
    },
    note: counted.note,
  };
}

/**
 * Anti-fake-retest structural AST distance checker.
 * Rejects isomorphic number-swap / variable-rename / term-reorder clones and
 * enforces distance >= threshold (default 0.35).
 */
export function checkVariant(payload) {
  if (!isPlainObject(payload)) {
    return { ok: false, error: "invalid_payload", detail: "Expected a JSON object." };
  }
  const original = typeof payload.original === "string" ? payload.original.trim() : "";
  const candidate = typeof payload.candidate === "string" ? payload.candidate.trim() : "";
  if (!original) return { ok: false, error: "missing_original", detail: "original expression is required." };
  if (!candidate) return { ok: false, error: "missing_candidate", detail: "candidate expression is required." };
  if (original.length > MAX_EXPR_CHARS || candidate.length > MAX_EXPR_CHARS) {
    return {
      ok: false,
      error: "expression_too_long",
      detail: `original and candidate expressions must each be <= ${MAX_EXPR_CHARS} characters.`,
    };
  }

  const threshold = payload.minDistance ?? DEFAULT_VARIANT_MIN_DISTANCE;
  if (typeof threshold !== "number" || !Number.isFinite(threshold) || threshold <= 0 || threshold > 1) {
    return { ok: false, error: "invalid_min_distance", detail: "minDistance must be a finite number in (0, 1]." };
  }

  const dist = computeVariantStructuralDistance(original, candidate);
  if (!dist) {
    return {
      ok: false,
      error: "unparseable_expression",
      original,
      candidate,
      detail: "Unable to parse original or candidate math expression, or expression exceeds the 4-variable verification limit.",
    };
  }

  const passed = !dist.isomorphic && dist.distance >= threshold;
  const reason = dist.isomorphic
    ? "isomorphic_number_swap"
    : dist.distance < threshold
      ? "below_structural_threshold"
      : "structurally_distinct";

  return {
    ok: true,
    passed,
    distance: dist.distance,
    threshold,
    isomorphic: dist.isomorphic,
    reason,
    origSkeleton: dist.origSkeleton,
    candSkeleton: dist.candSkeleton,
  };
}

function enrichError(err) {
  if (typeof err.stepIndex === "number") {
    return { ...err, stepNumber: err.stepIndex + 1 };
  }
  return { ...err };
}

function auditEquationSteps(steps, claimedAnswer) {
  const errors = [];
  let stepsChecked = 0;

  for (let i = 0; i < steps.length - 1; i++) {
    const res = verifyMathEquivalence(steps[i], steps[i + 1]);
    if (res.equivalent === true) {
      stepsChecked++;
    } else if (res.equivalent === false) {
      errors.push({ kind: "broken_step", stepIndex: i, from: steps[i], to: steps[i + 1] });
    } else {
      errors.push({
        kind: "unparseable_or_undetermined_step",
        stepIndex: i,
        from: steps[i],
        to: steps[i + 1],
      });
    }
  }

  if (claimedAnswer !== null && claimedAnswer !== undefined && String(claimedAnswer).trim() !== "") {
    const last = steps[steps.length - 1];
    const claimStr = String(claimedAnswer).trim();
    const res = verifyMathEquivalence(last, claimStr);
    if (res.equivalent === false) {
      errors.push({ kind: "claimed_answer_mismatch", chainEnd: last, claimedAnswer: claimStr });
    } else if (res.equivalent !== true) {
      errors.push({ kind: "unparseable_claimed_answer", chainEnd: last, claimedAnswer: claimStr });
    }
  }

  return {
    ok: errors.length === 0 && stepsChecked === steps.length - 1,
    stepsChecked,
    totalTransitions: steps.length - 1,
    errors,
  };
}

/**
 * Step-by-step worked derivation chain auditor backed by exact BigInt rationals,
 * Sturm univariate real-root equivalence, domain boundary guards, and stratified sampling.
 * Supports both `chain` ("a = b = c") and `steps` (expression array or equation-solving array).
 */
export function checkChain(payload) {
  if (!isPlainObject(payload)) {
    return { ok: false, error: "invalid_payload", detail: "Expected a JSON object." };
  }

  const rawClaim = payload.claimedAnswer;
  let claimed = null;
  if (rawClaim !== undefined && rawClaim !== null) {
    if (typeof rawClaim === "number") {
      if (!Number.isFinite(rawClaim)) {
        return { ok: false, error: "invalid_claimed_answer", detail: "claimedAnswer must be finite." };
      }
      claimed = String(rawClaim);
    } else if (typeof rawClaim === "string") {
      claimed = rawClaim.trim() || null;
    } else {
      return { ok: false, error: "invalid_claimed_answer", detail: "claimedAnswer must be a string or number." };
    }
  }
  if (claimed !== null && claimed.length > MAX_EXPR_CHARS) {
    return {
      ok: false,
      error: "expression_too_long",
      detail: `claimedAnswer must be <= ${MAX_EXPR_CHARS} characters.`,
    };
  }

  let mode;
  let audited;

  if (Array.isArray(payload.steps)) {
    if (payload.steps.length < 2) {
      return { ok: false, error: "too_few_steps", detail: "steps must contain at least 2 entries." };
    }
    const steps = [];
    for (let i = 0; i < payload.steps.length; i++) {
      const s = payload.steps[i];
      if (typeof s !== "string" || !s.trim()) {
        return { ok: false, error: "invalid_step", index: i, detail: `steps[${i}] must be a non-empty string.` };
      }
      const trimmed = s.trim();
      if (trimmed.length > MAX_EXPR_CHARS) {
        return {
          ok: false,
          error: "expression_too_long",
          index: i,
          detail: `steps[${i}] must be <= ${MAX_EXPR_CHARS} characters.`,
        };
      }
      steps.push(trimmed);
    }
    if (steps.some((s) => s.includes("="))) {
      mode = "equation_chain";
      audited = auditEquationSteps(steps, claimed);
    } else {
      mode = "expression_chain";
      audited = auditWorkedChain(steps.join(" = "), claimed);
    }
  } else if (typeof payload.chain === "string" && payload.chain.trim()) {
    if (payload.chain.length > MAX_CHAIN_CHARS) {
      return {
        ok: false,
        error: "expression_too_long",
        detail: `chain must be <= ${MAX_CHAIN_CHARS} characters.`,
      };
    }
    mode = "expression_chain";
    audited = auditWorkedChain(payload.chain, claimed);
    if (audited.errors.some((e) => e.kind === "too_few_parts")) {
      return {
        ok: false,
        error: "too_few_steps",
        detail: "chain must contain at least two '='-separated expressions.",
      };
    }
  } else {
    return { ok: false, error: "missing_chain_or_steps", detail: "Provide either chain string or steps array." };
  }

  const errors = audited.errors.map(enrichError);
  return {
    ok: true,
    passed: audited.ok,
    mode,
    stepsChecked: audited.stepsChecked,
    totalTransitions: audited.totalTransitions,
    firstFailure: errors[0] ?? null,
    errors,
  };
}

function parseJsonPayload(raw) {
  if (typeof raw !== "string" || !raw.trim()) {
    return { ok: false, error: "missing_json_input", detail: "Provide --json '{...}' or pipe JSON via stdin." };
  }
  if (Buffer.byteLength(raw, "utf8") > MAX_JSON_BYTES) {
    return { ok: false, error: "input_too_large", detail: "JSON payload exceeds 2 MiB limit." };
  }
  try {
    const parsed = JSON.parse(raw);
    if (!isPlainObject(parsed)) {
      return { ok: false, error: "invalid_payload", detail: "Top-level JSON value must be an object." };
    }
    return { ok: true, payload: parsed };
  } catch (err) {
    return { ok: false, error: "invalid_json", detail: String(err?.message || err) };
  }
}

export function runCommand(argv, { stdinText = "" } = {}) {
  const [subcommand, ...rest] = argv;
  if (!subcommand || subcommand === "--help" || subcommand === "-h") {
    return {
      ok: false,
      error: "missing_command",
      usage: CLI_USAGE,
    };
  }
  if (!VALID_COMMANDS.has(subcommand)) {
    return {
      ok: false,
      error: "unknown_command",
      command: subcommand,
      usage: CLI_USAGE,
    };
  }

  const parsedFlags = parseFlags(rest, ALLOWED_FLAGS[subcommand]);
  if (!parsedFlags.ok) {
    if (parsedFlags.error === "help_requested") {
      return { ok: false, error: "help_requested", command: subcommand, usage: CLI_USAGE };
    }
    return parsedFlags;
  }
  const opts = parsedFlags.opts;

  let payload;
  if (typeof opts.json === "string") {
    const parsed = parseJsonPayload(opts.json);
    if (!parsed.ok) return parsed;
    payload = parsed.payload;
  } else if (subcommand === "variant" && (typeof opts.original === "string" || typeof opts.candidate === "string")) {
    payload = {
      original: opts.original,
      candidate: opts.candidate,
    };
  } else if (subcommand === "chain" && typeof opts.chain === "string") {
    payload = {
      chain: opts.chain,
    };
  } else {
    const parsed = parseJsonPayload(stdinText);
    if (!parsed.ok) return parsed;
    payload = parsed.payload;
  }

  if (subcommand === "variant") {
    if (typeof opts.original === "string") payload.original = opts.original;
    if (typeof opts.candidate === "string") payload.candidate = opts.candidate;
    if (typeof opts["min-distance"] === "string") {
      payload.minDistance = opts["min-distance"].trim() ? Number(opts["min-distance"]) : Number.NaN;
    }
    return checkVariant(payload);
  }
  if (subcommand === "chain") {
    if (typeof opts.chain === "string") {
      if (Array.isArray(payload.steps)) {
        return {
          ok: false,
          error: "conflicting_chain_and_steps",
          detail: "Cannot combine --chain with JSON steps.",
        };
      }
      payload.chain = opts.chain;
    }
    if (typeof opts.claimed === "string") payload.claimedAnswer = opts.claimed;
    return checkChain(payload);
  }
  return checkPiles(payload);
}

export function exitCodeFor(result) {
  if (!result || result.ok !== true) return 2;
  return result.passed === false ? 1 : 0;
}

function readBoundedStdin() {
  const chunks = [];
  let total = 0;
  const buf = Buffer.allocUnsafe(64 * 1024);
  while (true) {
    let n;
    try {
      n = readSync(0, buf, 0, buf.length, null);
    } catch (err) {
      if (err && err.code === "EAGAIN") continue;
      throw err;
    }
    if (n <= 0) break;
    total += n;
    if (total > MAX_JSON_BYTES) {
      return { ok: false, error: "input_too_large", detail: "JSON payload exceeds 2 MiB limit." };
    }
    chunks.push(Buffer.from(buf.subarray(0, n)));
  }
  return { ok: true, text: Buffer.concat(chunks, total).toString("utf8") };
}

function isMainModule() {
  if (!process.argv[1]) return false;
  const selfPath = fileURLToPath(import.meta.url);
  const argPath = resolve(process.argv[1]);
  try {
    return realpathSync(argPath) === realpathSync(selfPath);
  } catch {
    return argPath === selfPath;
  }
}

if (isMainModule()) {
  try {
    const args = process.argv.slice(2);
    const subcommand = args[0];
    const parsedFlags =
      subcommand && VALID_COMMANDS.has(subcommand)
        ? parseFlags(args.slice(1), ALLOWED_FLAGS[subcommand])
        : { ok: false, opts: {} };
    const opts = parsedFlags.ok ? parsedFlags.opts : {};
    const needsStdin =
      parsedFlags.ok &&
      opts.json === undefined &&
      opts.original === undefined &&
      opts.candidate === undefined &&
      opts.chain === undefined;
    let stdinText = "";
    if (needsStdin && !process.stdin.isTTY) {
      const readRes = readBoundedStdin();
      if (!readRes.ok) {
        process.stdout.write(JSON.stringify(readRes, null, 2) + "\n");
        process.exit(2);
      }
      stdinText = readRes.text;
    }
    const out = runCommand(args, { stdinText });
    process.stdout.write(JSON.stringify(out, null, 2) + "\n");
    process.exit(exitCodeFor(out));
  } catch (err) {
    process.stdout.write(JSON.stringify({ ok: false, error: "runtime_error", detail: String(err?.message || err) }) + "\n");
    process.exit(2);
  }
}
