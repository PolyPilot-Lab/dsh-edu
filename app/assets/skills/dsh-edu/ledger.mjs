#!/usr/bin/env node
// DSH-EDU minimal local study ledger (zero external dependencies, Node >= 20).
// Enforces the anti-self-deception invariant in code: once an item is assisted
// or its answer/source page was viewed before answering, it cannot be marked
// independent_pass on the same key until an unseen, structurally distinct
// variant passes unassisted.
//
// v2 additions (backward-compatible v: 1 JSON schema):
// - Spaced-retest scheduling (`reviewStage`: 0..3, `nextReviewAt`: 1d->3d->7d->14d, `retest`, `list --due`)
// - Provenance & attribution metadata (`sourceRef`, `boardId`, `mistake`)
// - Zero-dependency safe AST math equivalence checker (`verify-math`, no eval/Function)

import { randomBytes } from "node:crypto";
import {
  closeSync,
  existsSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readFileSync,
  realpathSync,
  renameSync,
  statSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const VALID_STATUSES = new Set([
  "unattempted",
  "viewed",
  "assisted_or_gap",
  "self_checked",
  "needs_review",
  "independent_pass",
  "missing_source",
]);

/** Spaced-retest intervals in days by stage (0 -> 1d, 1 -> 3d, 2 -> 7d, 3 -> 14d). */
export const RETEST_INTERVAL_DAYS = Object.freeze([1, 3, 7, 14]);

const MS_PER_DAY = 24 * 60 * 60 * 1000;

export function resolveLedgerPath(env = process.env) {
  if (env.DSH_EDU_LEDGER?.trim()) return env.DSH_EDU_LEDGER.trim();
  const dshHome = env.DSH_HOME?.trim() || join(homedir(), ".dsh");
  return join(dshHome, "dsh-edu", "ledger.json");
}

export function loadLedger(filePath) {
  if (!existsSync(filePath)) return { v: 1, items: [] };
  const raw = readFileSync(filePath, "utf8");
  const parsed = JSON.parse(raw);
  if (!parsed || parsed.v !== 1 || !Array.isArray(parsed.items)) {
    throw new Error("Invalid ledger format");
  }
  return parsed;
}

export function saveLedger(filePath, data) {
  mkdirSync(dirname(filePath), { recursive: true });
  const suffix = `${process.pid}.${Date.now()}.${randomBytes(4).toString("hex")}`;
  const tmp = `${filePath}.tmp.${suffix}`;
  const payload = JSON.stringify(data, null, 2) + "\n";
  let fd = -1;
  try {
    fd = openSync(tmp, "wx", 0o600);
    writeSync(fd, payload, 0, "utf8");
    fsyncSync(fd);
    closeSync(fd);
    fd = -1;
    renameSync(tmp, filePath);
  } catch (err) {
    if (fd >= 0) {
      try {
        closeSync(fd);
      } catch {}
    }
    try {
      unlinkSync(tmp);
    } catch {}
    throw err;
  }
}

const SLEEP_BUF = new Int32Array(new SharedArrayBuffer(4));

function sleepMs(ms) {
  Atomics.wait(SLEEP_BUF, 0, 0, ms);
}

function withLedgerLock(filePath, fn) {
  mkdirSync(dirname(filePath), { recursive: true });
  const lockPath = `${filePath}.lock`;
  const token = `${process.pid}:${randomBytes(8).toString("hex")}`;
  const deadline = Date.now() + 2000;

  while (true) {
    let lockFd = -1;
    let acquired = false;
    try {
      lockFd = openSync(lockPath, "wx", 0o600);
      acquired = true;
      writeSync(lockFd, `${token}\n`);
      closeSync(lockFd);
      lockFd = -1;
      break;
    } catch (err) {
      if (lockFd >= 0) {
        try {
          closeSync(lockFd);
        } catch {}
      }
      if (acquired) {
        try {
          unlinkSync(lockPath);
        } catch {}
        throw err;
      }
      if (err?.code !== "EEXIST") throw err;
      // Clean up a stale lock left behind by a crashed process (>10s old).
      try {
        const st = statSync(lockPath);
        if (Date.now() - st.mtimeMs > 10000) {
          unlinkSync(lockPath);
          continue;
        }
      } catch {}
      if (Date.now() >= deadline) {
        throw new Error("Timed out waiting for ledger lock");
      }
      sleepMs(15);
    }
  }

  try {
    return fn();
  } finally {
    try {
      if (readFileSync(lockPath, "utf8").trim() === token) {
        unlinkSync(lockPath);
      }
    } catch {}
  }
}

function normalizeIsoTimestamp(value) {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  const ms = Date.parse(trimmed);
  return Number.isFinite(ms) ? new Date(ms).toISOString() : null;
}

function compareTimestamps(a, b) {
  const aStr = typeof a === "string" ? a : "";
  const bStr = typeof b === "string" ? b : "";
  const aMs = Date.parse(aStr);
  const bMs = Date.parse(bStr);
  const aOk = Number.isFinite(aMs);
  const bOk = Number.isFinite(bMs);
  if (aOk && bOk) return aMs - bMs;
  if (aOk !== bOk) return aOk ? 1 : -1;
  return aStr.localeCompare(bStr);
}

function addDaysIso(iso, days) {
  const ms = Date.parse(iso);
  if (!Number.isFinite(ms)) return new Date(Date.now() + days * MS_PER_DAY).toISOString();
  return new Date(ms + days * MS_PER_DAY).toISOString();
}

function applyOptionalMetadata(item, opts) {
  if (typeof opts.session === "string" && opts.session.trim()) item.sessionId = opts.session.trim();
  if (typeof opts.source === "string" && opts.source.trim()) item.source = opts.source.trim();
  if (typeof opts["source-ref"] === "string" && opts["source-ref"].trim()) {
    item.sourceRef = opts["source-ref"].trim();
  }
  if (typeof opts["board-id"] === "string" && opts["board-id"].trim()) {
    item.boardId = opts["board-id"].trim();
  }
  if (typeof opts.mistake === "string" && opts.mistake.trim()) item.mistake = opts.mistake.trim();
  if (typeof opts.note === "string" && opts.note.trim()) item.note = opts.note.trim();
}

function findOrCreate(ledger, key, opts, now) {
  let item = ledger.items.find((x) => x.key === key);
  if (!item) {
    item = {
      key,
      sessionId: typeof opts.session === "string" ? opts.session.trim() : "",
      status: "unattempted",
      assisted: false,
      updatedAt: now,
    };
    ledger.items.push(item);
  } else {
    item.updatedAt = now;
  }
  applyOptionalMetadata(item, opts);
  return item;
}

const FLAG_NAME_RE = /^--([a-zA-Z][a-zA-Z0-9-]*)$/;
const FLAG_EQ_RE = /^--([a-zA-Z][a-zA-Z0-9-]*)=(.*)$/s;

function isFlagToken(token) {
  return typeof token === "string" && (FLAG_NAME_RE.test(token) || FLAG_EQ_RE.test(token));
}

function parseArgs(rest) {
  const opts = {};
  for (let i = 0; i < rest.length; i++) {
    const token = rest[i];
    if (typeof token !== "string") continue;
    const eqMatch = FLAG_EQ_RE.exec(token);
    if (eqMatch) {
      opts[eqMatch[1]] = eqMatch[2];
      continue;
    }
    const nameMatch = FLAG_NAME_RE.exec(token);
    if (nameMatch) {
      const name = nameMatch[1];
      const next = rest[i + 1];
      if (typeof next !== "string" || isFlagToken(next)) {
        opts[name] = true;
      } else {
        opts[name] = next;
        i++;
      }
    }
  }
  return opts;
}

function hasViewedOrAssisted(item) {
  return Boolean(item.assisted || item.seenAnswer || item.status === "viewed");
}

function runMutating(filePath, fn) {
  return withLedgerLock(filePath, () => {
    const ledger = loadLedger(filePath);
    return fn(ledger);
  });
}

// ── Zero-dependency safe AST math equivalence checker (`verify-math`) ────────

const MAX_MATH_LEN = 512;
const MAX_AST_DEPTH = 64;
const MAX_AST_NODES = 256;
const MAX_BIGINT_ABS = 10n ** 200n;
const MAX_RATIONAL_POW = 100n;

const MATH_FUNCS = new Set([
  "sin",
  "cos",
  "tan",
  "asin",
  "acos",
  "atan",
  "arcsin",
  "arccos",
  "arctan",
  "exp",
  "ln",
  "sqrt",
  "abs",
  "lg",
  "log10",
]);
const INVERSE_TRIG_MAP = Object.freeze({
  sin: "asin",
  cos: "acos",
  tan: "atan",
});
const MATH_CONSTS = new Set(["pi", "e"]);
const SINGLE_VAR_RE = /^[a-zA-Z](?:_?\d{1,2})?$/;

// 15 deterministic non-integer points spanning (0, 1), (1, 5), and (-4, 0)
// so restricted-domain functions (ln(x), ln(x-1), sqrt(1-x^2)) AND parity/sign
// differences (sqrt(x^2) vs x) are both thoroughly covered.
const SAMPLE_POINTS_15 = Object.freeze([
  0.1937,
  0.4219,
  0.6831,
  0.8743,
  1.2371,
  1.6913,
  2.1847,
  2.7419,
  3.3817,
  4.2193,
  -0.2719,
  -0.6413,
  -1.3187,
  -2.1943,
  -3.2719,
]);

const COPRIME_STEPS_15 = Object.freeze([1, 2, 4, 7, 8, 11, 13, 14]);

function readBalancedBraces(src, openIdx) {
  if (src[openIdx] !== "{") return null;
  let depth = 0;
  for (let i = openIdx; i < src.length; i++) {
    const ch = src[i];
    if (ch === "{") depth++;
    else if (ch === "}") {
      depth--;
      if (depth === 0) return { inner: src.slice(openIdx + 1, i), nextIdx: i + 1 };
    }
  }
  return null;
}

function normalizeMathSource(raw) {
  if (typeof raw !== "string") return { ok: false, reason: "invalid_input" };
  let s = raw.trim();
  if (!s) return { ok: false, reason: "empty_expression" };
  if (s.length > MAX_MATH_LEN) return { ok: false, reason: "input_too_long" };

  // Strip symmetric outer $...$ or $$...$$ math delimiters only.
  if (s.startsWith("$$") && s.endsWith("$$") && s.length > 4) {
    s = s.slice(2, -2).trim();
  } else if (s.startsWith("$") && s.endsWith("$") && s.length > 2) {
    s = s.slice(1, -1).trim();
  }
  if (!s) return { ok: false, reason: "empty_expression" };

  // Normalize common Unicode math symbols.
  s = s
    .replaceAll("−", "-")
    .replaceAll("–", "-")
    .replaceAll("×", "*")
    .replaceAll("·", "*")
    .replaceAll("⋅", "*")
    .replaceAll("÷", "/")
    .replaceAll("π", " pi ")
    .replaceAll("√", " sqrt")
    .replaceAll("（", "(")
    .replaceAll("）", ")")
    .replaceAll("＝", "=")
    .replaceAll("**", "^");

  // Bounded safe normalization for basic LaTeX commands (\frac, \sqrt, \left/\right, trig/log).
  if (s.includes("\\")) {
    s = s
      .replaceAll("\\left(", "(")
      .replaceAll("\\right)", ")")
      .replaceAll("\\left|", "abs(")
      .replaceAll("\\right|", ")")
      .replaceAll("\\cdot", "*")
      .replaceAll("\\times", "*")
      .replaceAll("\\div", "/")
      .replaceAll("\\pi", " pi ")
      .replaceAll("\\arcsin", " arcsin")
      .replaceAll("\\arccos", " arccos")
      .replaceAll("\\arctan", " arctan")
      .replaceAll("\\sin", " sin")
      .replaceAll("\\cos", " cos")
      .replaceAll("\\tan", " tan")
      .replaceAll("\\exp", " exp")
      .replaceAll("\\ln", " ln")
      .replaceAll("\\quad", " ")
      .replaceAll("\\,", " ");

    // Expand \frac{A}{B} / \dfrac{A}{B} / \sqrt{A} iteratively (bounded passes).
    for (let pass = 0; pass < 16; pass++) {
      let changed = false;
      const fracIdx = s.search(/\\d?frac\s*\{/);
      if (fracIdx >= 0) {
        const openA = s.indexOf("{", fracIdx);
        const a = readBalancedBraces(s, openA);
        if (!a) return { ok: false, reason: "malformed_latex_frac" };
        let bStart = a.nextIdx;
        while (bStart < s.length && /\s/.test(s[bStart])) bStart++;
        const b = readBalancedBraces(s, bStart);
        if (!b) return { ok: false, reason: "malformed_latex_frac" };
        s = `${s.slice(0, fracIdx)}((${a.inner})/(${b.inner}))${s.slice(b.nextIdx)}`;
        changed = true;
      }
      const sqrtIdx = s.search(/\\sqrt\s*\{/);
      if (sqrtIdx >= 0) {
        const openA = s.indexOf("{", sqrtIdx);
        const a = readBalancedBraces(s, openA);
        if (!a) return { ok: false, reason: "malformed_latex_sqrt" };
        s = `${s.slice(0, sqrtIdx)}sqrt(${a.inner})${s.slice(a.nextIdx)}`;
        changed = true;
      }
      if (!changed) break;
      if (s.length > MAX_MATH_LEN * 2) return { ok: false, reason: "input_too_long" };
    }
  }

  // Convert ^{...} to ^(...) safely.
  for (let pass = 0; pass < 16; pass++) {
    const powBraceIdx = s.indexOf("^{");
    if (powBraceIdx < 0) break;
    const inner = readBalancedBraces(s, powBraceIdx + 1);
    if (!inner) return { ok: false, reason: "malformed_exponent_braces" };
    s = `${s.slice(0, powBraceIdx)}^(${inner.inner})${s.slice(inner.nextIdx)}`;
    if (s.length > MAX_MATH_LEN * 2) return { ok: false, reason: "input_too_long" };
  }

  return { ok: true, text: s };
}

function tokenizeMath(src) {
  const tokens = [];
  let i = 0;
  const len = src.length;

  while (i < len) {
    const ch = src[i];
    if (ch === " " || ch === "\t" || ch === "\n" || ch === "\r") {
      i++;
      continue;
    }
    if (ch === "+" || ch === "-" || ch === "*" || ch === "/" || ch === "^" || ch === "%" || ch === "(" || ch === ")") {
      tokens.push({ type: ch, value: ch });
      i++;
      continue;
    }
    if ((ch >= "0" && ch <= "9") || ch === ".") {
      const start = i;
      let dots = 0;
      while (i < len && ((src[i] >= "0" && src[i] <= "9") || src[i] === ".")) {
        if (src[i] === ".") dots++;
        i++;
      }
      const rawNum = src.slice(start, i);
      if (dots > 1 || rawNum === ".") {
        return { ok: false, reason: "invalid_number" };
      }
      tokens.push({ type: "NUM", raw: rawNum });
      continue;
    }
    if ((ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z")) {
      const start = i;
      while (
        i < len &&
        ((src[i] >= "a" && src[i] <= "z") ||
          (src[i] >= "A" && src[i] <= "Z") ||
          (src[i] >= "0" && src[i] <= "9") ||
          src[i] === "_")
      ) {
        i++;
      }
      const ident = src.slice(start, i);
      const lower = ident.toLowerCase();
      // Reject property access immediately (e.g. process.exit, Math.random).
      if (i < len && src[i] === ".") {
        return { ok: false, reason: "disallowed_property_access" };
      }
      if (MATH_FUNCS.has(lower)) {
        tokens.push({ type: "FUNC", value: lower });
      } else if (MATH_CONSTS.has(lower)) {
        tokens.push({ type: "CONST", value: lower });
      } else if (SINGLE_VAR_RE.test(ident)) {
        tokens.push({ type: "VAR", value: ident });
      } else {
        return { ok: false, reason: "disallowed_identifier" };
      }
      continue;
    }
    return { ok: false, reason: "disallowed_character" };
  }

  if (tokens.length === 0) return { ok: false, reason: "empty_expression" };
  return { ok: true, tokens };
}

function canStartPrimary(tok) {
  return (
    tok != null &&
    (tok.type === "NUM" || tok.type === "CONST" || tok.type === "VAR" || tok.type === "FUNC" || tok.type === "(")
  );
}

function parseMathExpression(src) {
  const tokRes = tokenizeMath(src);
  if (!tokRes.ok) return tokRes;
  const { tokens } = tokRes;
  let pos = 0;
  let nodeCount = 0;
  const vars = new Set();

  function makeNode(node) {
    nodeCount++;
    if (nodeCount > MAX_AST_NODES) throw new Error("max_nodes_exceeded");
    return node;
  }

  function peek() {
    return pos < tokens.length ? tokens[pos] : null;
  }

  function consume() {
    return tokens[pos++];
  }

  function parseExpr(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    let left = parseTerm(depth + 1);
    while (peek()?.type === "+" || peek()?.type === "-") {
      const op = consume().type;
      const right = parseTerm(depth + 1);
      left = makeNode({ type: "bin", op, left, right });
    }
    return left;
  }

  function parseTerm(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    let left = parseUnary(depth + 1);
    while (true) {
      const next = peek();
      if (next?.type === "*" || next?.type === "/") {
        const op = consume().type;
        const right = parseUnary(depth + 1);
        left = makeNode({ type: "bin", op, left, right });
      } else if (canStartPrimary(next)) {
        const right = parseUnary(depth + 1);
        left = makeNode({ type: "bin", op: "*", left, right });
      } else {
        break;
      }
    }
    return left;
  }

  function parseUnary(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    const next = peek();
    if (next?.type === "+" || next?.type === "-") {
      const op = consume().type;
      const arg = parseUnary(depth + 1);
      return op === "+" ? arg : makeNode({ type: "neg", arg });
    }
    return parsePower(depth + 1);
  }

  function parsePower(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    const base = parsePostfix(depth + 1);
    if (peek()?.type === "^") {
      consume();
      const exp = parseUnary(depth + 1);
      return makeNode({ type: "bin", op: "^", left: base, right: exp });
    }
    return base;
  }

  function parsePostfix(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    let node = parsePrimary(depth + 1);
    while (peek()?.type === "%") {
      consume();
      node = makeNode({ type: "pct", arg: node });
    }
    return node;
  }

  function parsePrimary(depth) {
    if (depth > MAX_AST_DEPTH) throw new Error("max_depth_exceeded");
    const tok = peek();
    if (!tok) throw new Error("unexpected_eof");

    if (tok.type === "NUM") {
      consume();
      return makeNode({ type: "num", raw: tok.raw, value: Number(tok.raw) });
    }
    if (tok.type === "CONST") {
      consume();
      return makeNode({ type: "const", name: tok.value });
    }
    if (tok.type === "VAR") {
      consume();
      vars.add(tok.value);
      return makeNode({ type: "var", name: tok.value });
    }
    if (tok.type === "FUNC") {
      const fn = consume().value;
      // Support trig/log power shorthand like sin^2(x) -> (sin(x))^2
      // and inverse trig notation sin^-1(x) / sin^(-1)(x) / sin^{-1}(x) -> asin(x).
      let powerExp = null;
      if (peek()?.type === "^") {
        consume();
        powerExp = parseUnary(depth + 1);
      }
      if (peek()?.type !== "(") throw new Error("expected_lparen_after_func");
      consume();
      const arg = parseExpr(depth + 1);
      if (peek()?.type !== ")") throw new Error("expected_rparen");
      consume();
      const invName = powerExp && isMinusOneNode(powerExp) ? INVERSE_TRIG_MAP[fn] : null;
      if (invName) {
        return makeNode({ type: "call", name: invName, arg });
      }
      let call = makeNode({ type: "call", name: fn, arg });
      if (powerExp) {
        call = makeNode({ type: "bin", op: "^", left: call, right: powerExp });
      }
      return call;
    }
    if (tok.type === "(") {
      consume();
      const inner = parseExpr(depth + 1);
      if (peek()?.type !== ")") throw new Error("expected_rparen");
      consume();
      return inner;
    }
    throw new Error("unexpected_token");
  }

  try {
    const ast = parseExpr(0);
    if (pos !== tokens.length) {
      return { ok: false, reason: "unexpected_trailing_tokens" };
    }
    return { ok: true, ast, vars };
  } catch (err) {
    return { ok: false, reason: String(err?.message || "parse_error") };
  }
}

// ── Exact BigInt Rational Evaluator ─────────────────────────────────────────

function absBigInt(n) {
  return n < 0n ? -n : n;
}

function gcdBigInt(a, b) {
  let x = absBigInt(a);
  let y = absBigInt(b);
  while (y !== 0n) {
    const t = x % y;
    x = y;
    y = t;
  }
  return x === 0n ? 1n : x;
}

function isMinusOneNode(node) {
  if (!node) return false;
  const r = evalRational(node);
  return r != null && !r.divZero && !r.overflow && r.n === -1n && r.d === 1n;
}

function makeRational(n, d) {
  if (d === 0n) return { divZero: true };
  if (d < 0n) {
    n = -n;
    d = -d;
  }
  const g = gcdBigInt(n, d);
  const rn = n / g;
  const rd = d / g;
  if (absBigInt(rn) > MAX_BIGINT_ABS || rd > MAX_BIGINT_ABS) return { overflow: true };
  return { n: rn, d: rd };
}

function parseDecimalToRational(raw) {
  const dotIdx = raw.indexOf(".");
  if (dotIdx < 0) {
    const n = BigInt(raw);
    return makeRational(n, 1n);
  }
  const intPart = raw.slice(0, dotIdx) || "0";
  const fracPart = raw.slice(dotIdx + 1);
  if (fracPart.length > 60) return { overflow: true };
  const scale = 10n ** BigInt(fracPart.length);
  const n = BigInt(intPart + fracPart);
  return makeRational(n, scale);
}

function powBigIntBounded(base, exp) {
  let result = 1n;
  let b = base;
  let e = exp;
  while (e > 0n) {
    if ((e & 1n) === 1n) {
      result *= b;
      if (absBigInt(result) > MAX_BIGINT_ABS) return null;
    }
    e >>= 1n;
    if (e > 0n) {
      b *= b;
      if (absBigInt(b) > MAX_BIGINT_ABS) return null;
    }
  }
  return result;
}

/**
 * Evaluates an AST as an exact BigInt rational when possible.
 * Returns `{ n, d }`, `{ divZero: true }`, `{ overflow: true }`, or `null` (non-rational).
 */
function evalRational(node) {
  switch (node.type) {
    case "num":
      return parseDecimalToRational(node.raw);
    case "neg": {
      const v = evalRational(node.arg);
      if (!v || v.divZero || v.overflow) return v;
      return { n: -v.n, d: v.d };
    }
    case "pct": {
      const v = evalRational(node.arg);
      if (!v || v.divZero || v.overflow) return v;
      return makeRational(v.n, v.d * 100n);
    }
    case "bin": {
      const l = evalRational(node.left);
      const r = evalRational(node.right);
      if (l?.divZero || r?.divZero) return { divZero: true };
      if (l?.overflow || r?.overflow) return { overflow: true };
      if (!l || !r) return null;
      switch (node.op) {
        case "+":
          return makeRational(l.n * r.d + r.n * l.d, l.d * r.d);
        case "-":
          return makeRational(l.n * r.d - r.n * l.d, l.d * r.d);
        case "*":
          return makeRational(l.n * r.n, l.d * r.d);
        case "/":
          if (r.n === 0n) return { divZero: true };
          return makeRational(l.n * r.d, l.d * r.n);
        case "^": {
          if (r.d !== 1n) return null; // fractional exponent -> numeric fallback
          if (absBigInt(r.n) > MAX_RATIONAL_POW) return { overflow: true };
          if (r.n === 0n) return { n: 1n, d: 1n };
          let bn = l.n;
          let bd = l.d;
          let exp = r.n;
          if (exp < 0n) {
            if (bn === 0n) return { divZero: true };
            [bn, bd] = [bd, bn];
            exp = -exp;
          }
          const rn = powBigIntBounded(bn, exp);
          const rd = powBigIntBounded(bd, exp);
          if (rn === null || rd === null) return { overflow: true };
          return makeRational(rn, rd);
        }
        default:
          return null;
      }
    }
    default:
      return null;
  }
}

// ── Floating-point AST Evaluator ────────────────────────────────────────────

function evalFloat(node, env, flags) {
  switch (node.type) {
    case "num":
      if (!Number.isFinite(node.value) && flags) flags.overflowed = true;
      return node.value;
    case "const":
      return node.name === "pi" ? Math.PI : Math.E;
    case "var":
      return env[node.name];
    case "neg":
      return -evalFloat(node.arg, env, flags);
    case "pct":
      return evalFloat(node.arg, env, flags) / 100;
    case "call": {
      const a = evalFloat(node.arg, env, flags);
      if (!Number.isFinite(a)) return Number.NaN;
      switch (node.name) {
        case "sin":
          return Math.sin(a);
        case "cos":
          return Math.cos(a);
        case "tan": {
          if (Math.abs(Math.cos(a)) < 1e-14) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          const out = Math.tan(a);
          if (!Number.isFinite(out) && flags) flags.overflowed = true;
          return out;
        }
        case "asin":
        case "arcsin":
          if (a < -1 || a > 1) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          return Math.asin(a);
        case "acos":
        case "arccos":
          if (a < -1 || a > 1) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          return Math.acos(a);
        case "atan":
        case "arctan":
          return Math.atan(a);
        case "exp": {
          const out = Math.exp(a);
          if (!Number.isFinite(out)) {
            if (flags) flags.overflowed = true;
          } else if (out === 0) {
            if (flags) flags.underflowed = true;
          }
          return out;
        }
        case "ln":
          if (a <= 0) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          return Math.log(a);
        case "lg":
        case "log10":
          if (a <= 0) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          return Math.log10(a);
        case "sqrt":
          if (a < 0) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          return Math.sqrt(a);
        case "abs":
          return Math.abs(a);
        default:
          return Number.NaN;
      }
    }
    case "bin": {
      const l = evalFloat(node.left, env, flags);
      const r = evalFloat(node.right, env, flags);
      if (!Number.isFinite(l) || !Number.isFinite(r)) return Number.NaN;
      switch (node.op) {
        case "+": {
          const out = l + r;
          if (!Number.isFinite(out) && flags) flags.overflowed = true;
          return out;
        }
        case "-": {
          const out = l - r;
          if (!Number.isFinite(out) && flags) flags.overflowed = true;
          return out;
        }
        case "*": {
          const out = l * r;
          if (!Number.isFinite(out) && flags) flags.overflowed = true;
          return out;
        }
        case "/": {
          if (r === 0) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          const out = l / r;
          if (!Number.isFinite(out) && flags) flags.overflowed = true;
          return out;
        }
        case "^": {
          if (l < 0 && !Number.isInteger(r)) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          if (l === 0 && r < 0) {
            if (flags) flags.domainError = true;
            return Number.NaN;
          }
          const out = Math.pow(l, r);
          if (!Number.isFinite(out)) {
            if (flags) flags.overflowed = true;
          } else if (out === 0 && l !== 0) {
            if (flags) flags.underflowed = true;
          }
          return out;
        }
        default:
          return Number.NaN;
      }
    }
    default:
      return Number.NaN;
  }
}

function buildSampleEnv(varList, sampleIndex) {
  const env = Object.create(null);
  for (let k = 0; k < varList.length; k++) {
    const step = COPRIME_STEPS_15[k % COPRIME_STEPS_15.length];
    const idx = (sampleIndex * step + k * 3) % SAMPLE_POINTS_15.length;
    const scale = 1 - 0.04 * (k % 5);
    env[varList[k]] = SAMPLE_POINTS_15[idx] * scale;
  }
  return env;
}

// Shared by the skill and the lecture auditor. The skill ships as a single
// script, so this module must stay self-contained (see sync.mjs).
const polynomialLimit = Symbol("polynomial limit");
const zeroDivisor = Symbol("zero divisor");
const maxDegree = 12;
const maxExponent = 64n;
const maxTerms = 256;
const coefficientLimit = 1n << 512n;

// A polynomial is an ascending array of integer coefficients divided by one
// positive denominator. The empty numerator denotes the zero polynomial.
function magnitude(n) {
  return n < 0n ? -n : n;
}

function commonFactor(a, b) {
  a = magnitude(a);
  b = magnitude(b);
  while (b) [a, b] = [b, a % b];
  return a;
}

function polynomial(nums, den = 1n) {
  while (nums.length && nums.at(-1) === 0n) nums.pop();
  if (nums.length > maxDegree + 1) throw polynomialLimit;
  const divisor = nums.reduce(commonFactor, magnitude(den)) * (den < 0n ? -1n : 1n);
  const coefficients = nums.map(n => n / divisor);
  den /= divisor;
  if (den >= coefficientLimit || coefficients.some(n => magnitude(n) >= coefficientLimit)) throw polynomialLimit;
  return { nums: coefficients, den };
}

function product(a, b) {
  if (!a.nums.length || !b.nums.length) return polynomial([]);
  const out = Array(a.nums.length + b.nums.length - 1).fill(0n);
  for (const [i, x] of a.nums.entries()) {
    for (const [j, y] of b.nums.entries()) out[i + j] += x * y;
  }
  return polynomial(out, a.den * b.den);
}

function sum(a, b, sign) {
  const out = Array.from({ length: Math.max(a.nums.length, b.nums.length) }, (_, i) =>
    (a.nums[i] ?? 0n) * b.den + sign * (b.nums[i] ?? 0n) * a.den);
  return polynomial(out, a.den * b.den);
}

function asPolynomial(node, constantsOnly = false, point) {
  const type = node.type ?? node.kind;
  if (type === "num") {
    // Keep the input digits. Number() alone can erase the only differing term.
    const [mantissa, power = "0"] = node.raw.split(/[eE]/);
    const exp = Number(power) - (mantissa.split(".")[1]?.length ?? 0);
    if (Math.abs(exp) > 200 || mantissa.length > 512) throw polynomialLimit;
    const n = BigInt(mantissa.replace(".", ""));
    return exp < 0 ? polynomial([n], 10n ** BigInt(-exp)) : polynomial([n * 10n ** BigInt(exp)]);
  }
  if (type === "var" && point) return polynomial([point[node.name]]);
  if (type === "var") return constantsOnly ? null : polynomial([0n, 1n]);
  if (type === "neg" || type === "pct") {
    const a = asPolynomial(node.arg, constantsOnly, point);
    if (!a) return null;
    return polynomial(a.nums, a.den * (type === "neg" ? -1n : 100n));
  }
  if (type !== "bin") return null;
  const a = asPolynomial(node.left, constantsOnly, point);
  const b = asPolynomial(node.right, constantsOnly, point);
  // A zero polynomial has no admissible input as a divisor. Do not fall
  // through to floating-point sampling, even with an opaque numerator.
  if (node.op === "/" && b?.nums.length === 0) throw zeroDivisor;
  if (node.op === "^" && a?.nums.length === 0 && b?.nums.length === 1 && b.nums[0] < 0n) throw zeroDivisor;
  if (!a || !b) return null;
  switch (node.op) {
    case "-": return sum(a, b, -1n);
    case "+": return sum(a, b, 1n);
    case "*": return product(a, b);
    case "/":
      if (b.nums.length !== 1) return null; // Keep variable poles in the original tree.
      return polynomial(a.nums.map(n => n * b.den), a.den * b.nums[0]);
    case "^": {
      if (b.nums.length > 1 || b.den !== 1n) return null;
      if (b.nums[0] < 0n) {
        if (!constantsOnly || a.nums.length !== 1) return null;
        return powerOf(polynomial([a.den], a.nums[0]), -b.nums[0]);
      }
      return powerOf(a, b.nums[0] ?? 0n);
    }
    default: return null;
  }
}

function powerOf(base, exp) {
  if (exp > maxExponent) throw polynomialLimit;
  let result = polynomial([1n]);
  for (let i = 0; i < exp; i++) result = product(result, base);
  return result;
}

// Pseudo-division by a positive multiple of the leading coefficient keeps
// Sturm signs intact even for negative divisors. Remove content at each step.
function remainder(a, b) {
  const leading = b.at(-1);
  while (a.length >= b.length) {
    const shift = a.length - b.length;
    const factor = leading < 0n ? -a.at(-1) : a.at(-1);
    const next = a.map((n, i) => magnitude(leading) * n - factor * (b[i - shift] ?? 0n));
    next.pop();
    while (next.length && next.at(-1) === 0n) next.pop();
    const content = next.reduce(commonFactor, 0n);
    a = next.map(n => n / content);
    if (a.some(n => magnitude(n) >= coefficientLimit)) throw polynomialLimit;
  }
  return a;
}

function realRootCount(p) {
  let q = p.slice(1).map((n, i) => n * BigInt(i + 1));
  let count = 0;
  while (q.length) {
    // V(-∞) - V(+∞): even degree gaps give equal sign changes at both ends.
    if ((p.length - q.length) % 2 !== 0) count += (p.at(-1) > 0n) === (q.at(-1) > 0n) ? 1 : -1;
    [p, q] = [q, remainder(p, q).map(n => -n)];
  }
  return count;
}

function sameRealRoots(a, b) {
  if (!a.length || !b.length) return a.length === b.length;
  let x = a, y = b;
  while (y.length) [x, y] = [y, remainder(x, y)];
  // The GCD contains exactly the shared roots. Count distinct real roots
  // instead of comparing multiplicity or discarding complex factors by guess.
  const common = realRootCount(x);
  return common === realRootCount(a) && common === realRootCount(b);
}

// Only divide out exact nonzero constants. Squaring sqrt(P) = k is
// reversible once k is known to be a nonnegative constant.
function equationPolynomial(node) {
  const exact = asPolynomial(node);
  if (exact) return exact;
  let target = node.left;
  let value = asPolynomial(node.right);
  if (!value || value.nums.length > 1) {
    target = node.right;
    value = asPolynomial(node.left);
  }
  if (!value || value.nums.length > 1) return null;
  while (target.name !== "sqrt") {
    const type = target.type ?? target.kind;
    if (type === "neg" || type === "pct") {
      value = product(value, polynomial([type === "neg" ? -1n : 100n]));
      target = target.arg;
      continue;
    }
    const { left, right, op } = target;
    if (op !== "*" && op !== "/") return null;
    let scale = asPolynomial(right);
    target = left;
    if (op === "*" && scale?.nums.length !== 1) {
      scale = asPolynomial(left);
      target = right;
    }
    if (scale?.nums.length !== 1) return null;
    value = product(value, op === "/" ? scale : polynomial([scale.den], scale.nums[0]));
  }
  if (value.nums[0] < 0n) return null;
  const radicand = asPolynomial(target.arg);
  return radicand && sum(radicand, product(value, value), -1n);
}

// undefined means outside the polynomial grammar. A budget exhaustion instead
// returns an explicit undecided result and cannot fall back to a numeric pass.
export function comparePolynomials(left, right, equation) {
  try {
    const convert = equation ? equationPolynomial : asPolynomial;
    const a = convert(left);
    const b = convert(right);
    if (!a || !b) return undefined;
    if (equation && a.nums.length === 1 && b.nums.length === 1) {
      return { ok: true, equivalent: false, reason: "equation_false_constants" };
    }
    const same = a.den === b.den && a.nums.length === b.nums.length && a.nums.every((n, i) => n === b.nums[i]);
    const equivalent = same || (equation && sameRealRoots(a.nums, b.nums));
    return { ok: true, equivalent, reason: equation ? "real_root_sets" : "polynomial_coefficients" };
  } catch (err) {
    if (err === zeroDivisor) return { ok: true, equivalent: null, reason: "division_by_zero" };
    if (err !== polynomialLimit) throw err;
    return { ok: true, equivalent: null, reason: "polynomial_limit" };
  }
}

// Use the input digits for both domain guards and opaque factors. Distinct
// poles can otherwise round to the same Number before we compare them.
function nodeKey(node) {
  return JSON.stringify(node, (_, value) => {
    if ((value?.type ?? value?.kind) !== "num") return value;
    const { nums, den } = asPolynomial(value);
    return (nums[0] ?? 0n) + "/" + den;
  });
}

// Equal restricted subtrees must occur on both sides even if their terms
// cancel: 0 * (1/x) still excludes x = 0.
function residualForm(root) {
  const domain = new Set();
  let variablesOnly = true;
  const one = polynomial([1n]);
  const scalar = coefficient => [{ factors: [], coefficient }];
  function atom(node, reciprocal = false) {
    if ((node.type ?? node.kind) !== "var") variablesOnly = false;
    const key = (reciprocal ? "/" : "") + nodeKey(node);
    if (reciprocal || node.arg || node.op) domain.add(key);
    return [{ factors: [key], coefficient: one }];
  }
  // Distributing products of sums can grow exponentially in the input size.
  function multiply(a, b) {
    if (a.length * b.length > maxTerms) throw polynomialLimit;
    return a.flatMap(x => b.map(y => {
      if (x.factors.length + y.factors.length > maxDegree) throw polynomialLimit;
      return { factors: x.factors.concat(y.factors), coefficient: product(x.coefficient, y.coefficient) };
    }));
  }
  function collect(node) {
    const terms = new Map();
    for (const { factors, coefficient } of expand(node)) {
      const key = JSON.stringify(factors.sort());
      const total = sum(terms.get(key)?.coefficient ?? polynomial([]), coefficient, 1n);
      if (total.nums.length) terms.set(key, { factors, coefficient: total });
      else terms.delete(key);
    }
    return terms;
  }
  function reciprocal(node) {
    const divisor = asPolynomial(node, true);
    // Combine like terms before making a sum opaque: distinct variables
    // must stay distinct, but a cancelled denominator is undefined everywhere.
    const terms = divisor ? scalar(divisor) : [...collect(node).values()];
    if (!terms.length) throw zeroDivisor;
    if (terms.length !== 1) return atom(node, true);
    const [{ factors, coefficient }] = terms;
    if (!coefficient.nums.length) throw zeroDivisor;
    // 1/(k*u*v) = (1/k)*(1/u)*(1/v) only for an exact nonzero k.
    const inverse = factors.map(key => "/" + key);
    for (const key of inverse) domain.add(key);
    return [{ factors: inverse, coefficient: polynomial([coefficient.den], coefficient.nums[0]) }];
  }
  function expand(node) {
    const type = node.type ?? node.kind;
    if (type === "num") return scalar(asPolynomial(node));
    if (type === "neg" || type === "pct") {
      return multiply(scalar(polynomial([1n], type === "neg" ? -1n : 100n)), expand(node.arg));
    }
    if (node.name === "tan" && node.arg) {
      return multiply(atom({ ...node, name: "sin" }), reciprocal({ ...node, name: "cos" }));
    }
    if (node.name === "sqrt" && node.arg?.op === "^") {
      const power = asPolynomial(node.arg.right, true);
      if (power?.den === 1n && power.nums[0] === 2n) return atom({ ...node, name: "abs", arg: node.arg.left });
    }
    if (type !== "bin") return atom(node);
    if (node.op === "^") {
      const power = asPolynomial(node.right, true);
      const n = power?.nums[0];
      if (power?.den !== 1n || !n || magnitude(n) > maxExponent) return atom(node);
      const base = n < 0n ? reciprocal(node.left) : expand(node.left);
      let terms = base;
      for (let i = 1n; i < magnitude(n); i++) terms = multiply(terms, base);
      return terms;
    }
    const a = expand(node.left);
    if (node.op === "/") return multiply(a, reciprocal(node.right));
    const b = expand(node.right);
    if (node.op === "*") return multiply(a, b);
    if (a.length + b.length > maxTerms) throw polynomialLimit;
    return a.concat(node.op === "+" ? b : multiply(scalar(polynomial([-1n])), b));
  }

  const terms = collect(root);
  const isPolynomial = variablesOnly && !domain.size;
  const affine = isPolynomial && [...terms.values()].every(t => t.factors.length <= 1);
  return { terms, domain, affine, isPolynomial };
}

// Sampling can disprove a candidate, but matching ratios (including all-zero
// samples) cannot prove that every branch and every distant root agrees.
export function confirmEquation(left, right, requireIdentity = false) {
  try {
    const a = residualForm(left);
    const b = residualForm(right);
    // Two nonzero constants are proportional, but neither equation is true.
    if (requireIdentity && (a.terms.size || b.terms.size)) return null;
    if (a.domain.size !== b.domain.size || [...a.domain].some(key => !b.domain.has(key))) return null;
    // Affine equations with equal zero sets must be proportional.
    // Nonlinear residuals can instead have different root multiplicities.
    const mismatch = a.affine && b.affine ? false : null;
    if (a.terms.size !== b.terms.size) return mismatch;
    let scale;
    for (const [key, { coefficient: x }] of a.terms) {
      const y = b.terms.get(key)?.coefficient;
      if (!y) return mismatch;
      const n = x.nums[0] * y.den;
      const d = y.nums[0] * x.den;
      if (scale && n * scale.d !== d * scale.n) return mismatch;
      scale = { n, d };
    }
    return true;
  } catch (err) {
    if (err !== polynomialLimit && err !== zeroDivisor) throw err;
    return null;
  }
}

// Mirrors edu_math_boundaries.dart. Ordinary sample points deliberately avoid
// singularities and cannot on their own confirm a cancellation or branch change.
function domainGuards(root, evaluate) {
  const guards = new Map();
  const constants = Object.create(null);
  function provablyPositive(node) {
    if (node.op === "^" && provablyPositive(node.left)) return true;
    return (node.type ?? node.kind) === "const" || asPolynomial(node, true)?.nums[0] > 0n;
  }
  function guard(kind, operand) {
    if (kind === "pole" && operand.op === "*") {
      guard(kind, operand.left);
      return guard(kind, operand.right);
    }
    const constant = Number.isFinite(evaluate(operand, constants));
    if (kind === "pole") {
      // A finite floating-point value is not evidence that a factor is
      // nonzero. Even a nonzero scale can acquire the wrong sign.
      if (unstableConstant(operand, evaluate)) throw polynomialLimit;
      if ((operand.type ?? operand.kind) === "const" || operand.name === "exp") return;
      if (operand.arg && (operand.name === "sqrt" || operand.name === "abs")) return guard(kind, operand.arg);
      if (operand.op === "^" && provablyPositive(operand.right)) return guard(kind, operand.left);
      if (constant && asPolynomial(operand, true)?.nums.length === 1) return;
      const { terms } = residualForm(operand);
      if (!terms.size) throw zeroDivisor;
      if (terms.size === 1 && terms.has("[]")) return;
      if (constant) throw polynomialLimit;
    } else if (constant) {
      // Rounding a negative radicand to zero can even fool an identity check.
      if (kind === "sqrt" && asPolynomial(operand, true)?.nums[0] < 0n) throw polynomialLimit;
      return;
    }
    if (kind === "pole" && (operand.name === "cos" || operand.name === "sin") && operand.arg) {
      return guard(operand.name, operand.arg);
    }
    if ((operand.type ?? operand.kind) === "bin") {
      const { left, right, op } = operand;
      if (op === "^" && kind === "sqrt") {
        const power = asPolynomial(right, true);
        if (power?.den === 1n && power.nums[0] === 2n) return guard("abs", left);
      }
      if (op === "*" && kind === "positive") {
        if (provablyPositive(right)) return guard(kind, left);
        if (provablyPositive(left)) return guard(kind, right);
      }
    }
    guards.set(kind + ":" + nodeKey(operand), operand);
  }
  function visit(node) {
    const type = node.type ?? node.kind;
    if (type === "bin") {
      visit(node.left);
      visit(node.right);
      if (node.op === "/") guard("pole", node.right);
      if (node.op === "^") {
        const exponent = evaluate(node.right, constants);
        if (exponent < 0) guard("pole", node.left);
        if (!Number.isInteger(exponent)) guard("sqrt", node.left);
      }
    } else if (node.arg) {
      visit(node.arg);
      if (type === "call" || type === "fn") {
        const name = node.name.replace(/^arc/, "a");
        if (name === "tan") guard("cos", node.arg);
        if (["ln", "log", "lg", "log10"].includes(name)) guard("positive", node.arg);
        if (["abs", "sqrt", "asin", "acos"].includes(name)) guard(name, node.arg);
      }
    }
  }
  visit(root);
  return guards;
}

// Only allow a tiny residual to count as roundoff when subtracting nearly
// equal sides. Scaling a nonzero expression in f(x) = 0 must not make it an identity.
export function isZeroResidual(value, difference, env, evaluate) {
  if (value === 0) return true;
  if (Math.abs(value) > 1e-9) return false;
  return Math.abs(value) <= 1e-9 * Math.abs(evaluate(difference.left, env));
}

// A rounded constant such as 0.1 + 0.2 - 0.3 can supply a spurious
// nonzero scale at every sample. Compare cancellation with the operands,
// never with a fixed floor that would also reject tiny literal coefficients.
function unstableConstant(node, evaluate, env = Object.create(null)) {
  if (node.arg) return unstableConstant(node.arg, evaluate, env);
  if ((node.type ?? node.kind) !== "bin") return false;
  if (unstableConstant(node.left, evaluate, env) || unstableConstant(node.right, evaluate, env)) return true;
  if (node.op !== "+" && node.op !== "-") return false;
  const a = evaluate(node.left, env);
  const b = evaluate(node.right, env);
  const scale = Math.max(Math.abs(a), Math.abs(b));
  if (!Number.isFinite(scale) || scale === 0) return false;
  const sum = node.op === "+" ? a + b : a - b;
  if (sum !== 0) return Math.abs(sum) <= 1e-12 * scale;
  // Conversely, rounding can erase a genuine difference. Preserve exact zeros.
  try {
    return asPolynomial(node)?.nums.length !== 0;
  } catch (err) {
    if (err !== polynomialLimit && err !== zeroDivisor) throw err;
    return true;
  }
}

// A large scale or a fine rational increment can hide a whole term within
// the sampling tolerance. Inspect exact input digits even inside opaque calls.
const precisionLimit = BigInt(1 / 1e-7);
function precisionRisk(node) {
  if (node.arg && precisionRisk(node.arg)) return true;
  if (node.op && (precisionRisk(node.left) || precisionRisk(node.right))) return true;
  const value = asPolynomial(node, true);
  return value && (value.den >= precisionLimit || magnitude(value.nums[0] ?? 0n) >= precisionLimit);
}

// Only run after domain checks. A single exact counterexample suffices, but
// agreeing probes cannot certify a high-risk expression or cancel a pole.
function checkExpression(left, right, vars) {
  try {
    const rootA = left.name === "sqrt", rootB = right.name === "sqrt";
    if (rootA || rootB) {
      const a = asPolynomial(rootA ? left.arg : left, true);
      const b = asPolynomial(rootB ? right.arg : right, true);
      if (a && b) {
        if ((rootA && a.nums[0] < 0n) || (rootB && b.nums[0] < 0n)) {
          return { ok: true, equivalent: null, reason: "domain_undefined" };
        }
        const sameSquare = !sum(rootA ? a : product(a, a), rootB ? b : product(b, b), -1n).nums.length;
        return { ok: true, equivalent: sameSquare && !(a.nums[0] < 0n || b.nums[0] < 0n), reason: "exact_radicands" };
      }
    }
    if (nodeKey(left) === nodeKey(right)) return null;
    const difference = { type: "bin", op: "-", left, right };
    // Compare products only on the already checked domain. Unlike the pole
    // set, these products retain every occurrence of a repeated factor.
    const cross = left.op === "/" && right.op === "/" ? {
      ...difference,
      left: { type: "bin", op: "*", left: left.left, right: right.right },
      right: { type: "bin", op: "*", left: right.left, right: left.right },
    } : difference;
    if (cross !== difference && vars.length === 1) {
      const exact = comparePolynomials(cross.left, cross.right, false);
      if (exact?.equivalent != null) return exact;
    }
    const { terms, isPolynomial } = residualForm(cross);
    if (!terms.size) return null;
    // Distinct variables are independent indeterminates. A nonzero coefficient
    // disproves a polynomial identity even if every probe lies on its zero set.
    if (vars.length > 1 && isPolynomial) {
      return { ok: true, equivalent: false, reason: "nonzero_multivariate_polynomial" };
    }
    if (terms.size === 1 && terms.has("[]")) {
      return { ok: true, equivalent: false, reason: "nonzero_constant_difference" };
    }
    if (vars.length) {
      const seeds = [1n, -1n, 2n, -2n, 0n];
      for (let i = 0; i < seeds.length; i++) {
        const point = Object.fromEntries(vars.map((v, j) => [v, seeds[(i + j) % seeds.length]]));
        try {
          const value = asPolynomial(difference, true, point);
          if (value?.nums.length) return { ok: true, equivalent: false, reason: "exact_counterexample" };
        } catch (err) {
          if (err !== zeroDivisor) throw err;
        }
      }
    }
    // A finite probe set can disprove, but never certify, a remaining
    // multivariate residual. Tiny coefficients can arise from small literals.
    if (vars.length > 1) return { ok: true, equivalent: null, reason: "unproven_multivariate_expression" };
    if (!precisionRisk(left) && !precisionRisk(right)) return null;
  } catch (err) {
    if (err !== polynomialLimit && err !== zeroDivisor) throw err;
  }
  return { ok: true, equivalent: null, reason: "unresolved_expression_precision" };
}

export function checkBoundaries(expected, actual, vars, equation, evaluate, refRatio) {
  if (equation && (unstableConstant(expected, evaluate) || unstableConstant(actual, evaluate))) {
    return { ok: true, equivalent: null, reason: "equation_constant_cancellation" };
  }
  let reference, answer;
  try {
    reference = domainGuards(expected, evaluate);
    answer = domainGuards(actual, evaluate);
  } catch (err) {
    if (err !== polynomialLimit && err !== zeroDivisor) throw err;
    return { ok: true, equivalent: null, reason: err === zeroDivisor ? "division_by_zero" : "unresolved_domain_or_branch" };
  }
  const env = (x) => Object.fromEntries(vars.map((v) => [v, x]));
  const zero = env(0);
  const one = env(1);
  let uncertain = false;
  for (const [key, operand] of new Map([...reference, ...answer])) {
    const cosine = key.startsWith("cos:");
    const trig = cosine || key.startsWith("sin:");
    const pole = trig || key.startsWith("pole:");
    // Expressions may be simplified over the original domain. Equations must
    // preserve solutions in both directions, even at excluded points.
    if (pole && !equation && !answer.has(key)) continue;
    const shared = reference.has(key) && answer.has(key);
    if (!shared) uncertain = true;
    if (shared && pole) continue;
    // Affine operands give an exact candidate. For nonlinear operands these
    // probes may disprove equivalence but cannot discharge a missing guard.
    const offset = evaluate(operand, zero);
    const slope = evaluate(operand, one) - offset;
    if (!Number.isFinite(slope) || slope === 0) continue;
    const center = -offset / slope;
    const delta = Math.max(1, Math.abs(center));
    const candidates = trig
      ? (cosine ? [-0.5, 0.5] : [-1, 0, 1]).map(k => (k * Math.PI - offset) / slope)
      : [center, center - delta, center + delta];
    // A shared root at the first probe supplies no ratio for that branch.
    if (equation && !trig) candidates.push(center - delta / 2, center + delta / 2);
    for (const x of candidates) {
      if (!Number.isFinite(x)) continue;
      const point = env(x);
      const angle = trig ? evaluate(operand, point) : 0;
      const atPole = trig && Math.abs(cosine ? Math.cos(angle) : Math.sin(angle)) < 1e-14;
      const a = atPole && reference.has(key) ? Number.NaN : evaluate(expected, point);
      const b = atPole && answer.has(key) ? Number.NaN : evaluate(actual, point);
      const both = Number.isFinite(a) && Number.isFinite(b);
      if (equation) {
        if ((a === 0) !== (b === 0) && (!both || Math.abs(a - b) > 1e-7)) {
          return { ok: true, equivalent: false, reason: "equation_solution_lost" };
        }
        // Losing proportionality is not proof of a lost root. Withhold credit
        // if a branch breaks the sampled ratio or a presumed identity.
        if (both && (a !== 0 || b !== 0)) {
          const ratio = a / b;
          // The lecture auditor probes before sampling. Only the ledger passes
          // an explicit null for an all-zero sample.
          if (refRatio === undefined) refRatio = ratio;
          if (refRatio === null || !Number.isFinite(ratio) || ratio === 0 ||
              Math.abs(ratio - refRatio) > 1e-7 * Math.max(Math.abs(ratio), Math.abs(refRatio))) {
            uncertain = true;
          }
        }
      } else if (pole && Number.isFinite(a) && !Number.isFinite(b)) {
        return { ok: true, equivalent: false, reason: "expression_domain_lost" };
      } else if (both && Math.abs(a - b) > 1e-7 * Math.max(1, Math.abs(a), Math.abs(b))) {
        return { ok: true, equivalent: false, reason: "branch_mismatch" };
      }
    }
  }
  if (uncertain) return { ok: true, equivalent: null, reason: "unresolved_domain_or_branch" };
  return equation ? null : checkExpression(expected, actual, vars);
}

function parseMaybeEquation(raw) {
  const norm = normalizeMathSource(raw);
  if (!norm.ok) return norm;
  const parts = norm.text.split("=");
  if (parts.length > 2) return { ok: false, reason: "multiple_equals" };
  if (parts.length === 2) {
    const lhs = parseMathExpression(parts[0]);
    if (!lhs.ok) return lhs;
    const rhs = parseMathExpression(parts[1]);
    if (!rhs.ok) return rhs;
    const vars = new Set([...lhs.vars, ...rhs.vars]);
    return { ok: true, isEquation: true, lhs: lhs.ast, rhs: rhs.ast, vars };
  }
  const expr = parseMathExpression(parts[0]);
  if (!expr.ok) return expr;
  return { ok: true, isEquation: false, ast: expr.ast, vars: expr.vars };
}

function compareEquations(expEq, actEq) {
  const allVars = [...new Set([...expEq.vars, ...actEq.vars])].sort();
  const diff1 = { type: "bin", op: "-", left: expEq.lhs, right: expEq.rhs };
  const diff2 = { type: "bin", op: "-", left: actEq.lhs, right: actEq.rhs };

  if (allVars.length === 0) {
    const r1 = evalRational(diff1);
    const r2 = evalRational(diff2);
    if (r1?.divZero || r2?.divZero) {
      return { ok: true, equivalent: null, reason: "division_by_zero" };
    }
    if (r1?.overflow || r2?.overflow) {
      return { ok: true, equivalent: null, reason: "rational_overflow" };
    }
    if (r1 && r2) {
      const id1 = r1.n === 0n;
      const id2 = r2.n === 0n;
      if (id1 && id2) return { ok: true, equivalent: true, reason: "equation_identity_equal" };
      if (id1 !== id2) return { ok: true, equivalent: false, reason: "equation_not_equivalent" };
      return { ok: true, equivalent: false, reason: "equation_false_constants" };
    }
    const exact = comparePolynomials(diff1, diff2, true);
    if (exact) return exact;
    const flags1 = { overflowed: false, underflowed: false, domainError: false };
    const flags2 = { overflowed: false, underflowed: false, domainError: false };
    const v1 = evalFloat(diff1, Object.create(null), flags1);
    const v2 = evalFloat(diff2, Object.create(null), flags2);
    const ok1 = Number.isFinite(v1);
    const ok2 = Number.isFinite(v2);
    if (!ok1 || !ok2) {
      if (ok1 !== ok2 && !flags1.overflowed && !flags2.overflowed) {
        return { ok: true, equivalent: false, reason: "domain_mismatch" };
      }
      return { ok: true, equivalent: null, reason: "domain_undefined" };
    }
    if (flags1.overflowed || flags2.overflowed || flags1.underflowed || flags2.underflowed) {
      return { ok: true, equivalent: null, reason: "numeric_overflow_or_underflow" };
    }
    const id1 = Math.abs(v1) <= 1e-9;
    const id2 = Math.abs(v2) <= 1e-9;
    if (id1 && id2) {
      const boundary = checkBoundaries(diff1, diff2, allVars, true, evalFloat);
      if (boundary) return boundary;
      const equivalent = confirmEquation(diff1, diff2, true);
      return { ok: true, equivalent, reason: equivalent ? "equation_identity_equal" : "unresolved_equation" };
    }
    if (id1 !== id2) return { ok: true, equivalent: false, reason: "equation_not_equivalent" };
    return { ok: true, equivalent: false, reason: "equation_false_constants" };
  }

  if (allVars.length === 1) {
    const exact = comparePolynomials(diff1, diff2, true);
    if (exact) return exact;
  }
  const evidence = confirmEquation(diff1, diff2);
  if (evidence === false) return { ok: true, equivalent: false, reason: "equation_not_equivalent" };
  let validCount = 0;
  let zeroBothCount = 0;
  let oneValidDomain = 0;
  let oneValidOverflow = 0;
  let anyOverflow = false;
  let anyUnderflow = false;
  let refRatio = null;
  let f1Min = Infinity;
  let f1Max = -Infinity;
  let f2Min = Infinity;
  let f2Max = -Infinity;

  for (let i = 0; i < SAMPLE_POINTS_15.length; i++) {
    const env = buildSampleEnv(allVars, i);
    const flags1 = { overflowed: false, underflowed: false, domainError: false };
    const flags2 = { overflowed: false, underflowed: false, domainError: false };
    const f1 = evalFloat(diff1, env, flags1);
    const f2 = evalFloat(diff2, env, flags2);
    const ok1 = Number.isFinite(f1);
    const ok2 = Number.isFinite(f2);
    if (flags1.overflowed || flags2.overflowed) anyOverflow = true;
    if (flags1.underflowed || flags2.underflowed) anyUnderflow = true;

    if (!ok1 || !ok2) {
      if (ok1 !== ok2) {
        if (flags1.overflowed || flags2.overflowed) {
          oneValidOverflow++;
        } else {
          oneValidDomain++;
        }
      }
      continue;
    }

    validCount++;
    if (f1 < f1Min) f1Min = f1;
    if (f1 > f1Max) f1Max = f1;
    if (f2 < f2Min) f2Min = f2;
    if (f2 > f2Max) f2Max = f2;

    const z1 = isZeroResidual(f1, diff1, env, evalFloat);
    const z2 = isZeroResidual(f2, diff2, env, evalFloat);
    if (z1 && z2) {
      zeroBothCount++;
      continue;
    }
    if (z1 !== z2) {
      return { ok: true, equivalent: false, reason: "equation_not_equivalent" };
    }
    const ratio = f1 / f2;
    if (!Number.isFinite(ratio) || ratio === 0) {
      return { ok: true, equivalent: null, reason: "unresolved_equation" };
    }
    if (refRatio === null) {
      refRatio = ratio;
    } else {
      const tol = 1e-7 * Math.max(Math.abs(refRatio), Math.abs(ratio));
      if (Math.abs(ratio - refRatio) > tol) {
        return { ok: true, equivalent: null, reason: "unresolved_equation" };
      }
    }
  }

  if (oneValidDomain > 0) {
    return { ok: true, equivalent: false, reason: "domain_mismatch" };
  }
  if (validCount < 3) {
    return { ok: true, equivalent: null, reason: "insufficient_valid_samples" };
  }
  const identity = zeroBothCount === validCount;
  if (identity && (anyOverflow || anyUnderflow)) {
    return { ok: true, equivalent: null, reason: "numeric_overflow_or_underflow" };
  }
  if (oneValidOverflow > 0) {
    return { ok: true, equivalent: null, reason: "numeric_overflow" };
  }
  if (!identity && validCount - zeroBothCount < 3) {
    return { ok: true, equivalent: null, reason: "insufficient_valid_samples" };
  }
  const f1Const = Math.abs(f1Max - f1Min) <= 1e-9 * Math.max(Math.abs(f1Min), Math.abs(f1Max));
  const f2Const = Math.abs(f2Max - f2Min) <= 1e-9 * Math.max(Math.abs(f2Min), Math.abs(f2Max));
  if (!identity && f1Const && f2Const) {
    return { ok: true, equivalent: false, reason: "equation_false_constants" };
  }
  const boundary = checkBoundaries(diff1, diff2, allVars, true, evalFloat, refRatio);
  if (boundary) return boundary;
  if (!evidence) {
    return { ok: true, equivalent: null, reason: "unresolved_equation" };
  }
  return { ok: true, equivalent: true, reason: identity ? "equation_identity_equal" : "equation_equivalent" };
}

/**
 * Pure-JS, zero-dependency mathematical equivalence checker (no eval / Function).
 * Supports exact BigInt rationals/fractions/percentages, floating-point constants,
 * 15-point algebraic sampling for (+ - * / ^ sin cos tan asin acos atan exp ln sqrt pi e),
 * and equation rearrangements (lhs = rhs).
 */
export function verifyMath(expectedRaw, actualRaw) {
  const exp = parseMaybeEquation(expectedRaw);
  if (!exp.ok) return { ok: true, equivalent: null, reason: `expected_${exp.reason}` };
  const act = parseMaybeEquation(actualRaw);
  if (!act.ok) return { ok: true, equivalent: null, reason: `actual_${act.reason}` };

  if (exp.isEquation !== act.isEquation) {
    return { ok: true, equivalent: false, reason: "equation_vs_expression" };
  }
  if (exp.isEquation) {
    return compareEquations(exp, act);
  }

  const allVars = [...new Set([...exp.vars, ...act.vars])].sort();

  // 1. Exact BigInt rational path when both expressions are pure constants.
  if (allVars.length === 0) {
    const r1 = evalRational(exp.ast);
    const r2 = evalRational(act.ast);
    if (r1?.divZero || r2?.divZero) {
      return { ok: true, equivalent: null, reason: "division_by_zero" };
    }
    if (r1?.overflow || r2?.overflow) {
      return { ok: true, equivalent: null, reason: "rational_overflow" };
    }
    if (r1 && r2) {
      const equal = r1.n === r2.n && r1.d === r2.d;
      return {
        ok: true,
        equivalent: equal,
        reason: equal ? "exact_rational_equal" : "exact_rational_not_equal",
      };
    }
    const flags1 = { overflowed: false, underflowed: false, domainError: false };
    const flags2 = { overflowed: false, underflowed: false, domainError: false };
    const v1 = evalFloat(exp.ast, Object.create(null), flags1);
    const v2 = evalFloat(act.ast, Object.create(null), flags2);
    const ok1 = Number.isFinite(v1);
    const ok2 = Number.isFinite(v2);
    if (!ok1 || !ok2) {
      if (ok1 !== ok2 && !flags1.overflowed && !flags2.overflowed) {
        return { ok: true, equivalent: false, reason: "domain_mismatch" };
      }
      return { ok: true, equivalent: null, reason: "domain_undefined" };
    }
    const tol = 1e-9 * Math.max(1, Math.abs(v1), Math.abs(v2));
    const equal = Math.abs(v1 - v2) <= tol;
    if (equal && (flags1.overflowed || flags2.overflowed || flags1.underflowed || flags2.underflowed)) {
      return { ok: true, equivalent: null, reason: "numeric_overflow_or_underflow" };
    }
    if (equal) {
      const boundary = checkBoundaries(exp.ast, act.ast, allVars, false, evalFloat);
      if (boundary) return boundary;
    }
    return {
      ok: true,
      equivalent: equal,
      reason: equal ? "numeric_equal" : "numeric_not_equal",
    };
  }

  if (allVars.length === 1) {
    const exact = comparePolynomials(exp.ast, act.ast, false);
    if (exact) return exact;
  }

  // Non-polynomial and multivariate expressions still require sampling.
  let validCount = 0;
  let zeroBothCount = 0;
  let oneValidDomain = 0;
  let oneValidOverflow = 0;
  let anyOverflow = false;
  let anyUnderflow = false;
  const zeroEps = 1e-9;

  for (let i = 0; i < SAMPLE_POINTS_15.length; i++) {
    const env = buildSampleEnv(allVars, i);
    const flags1 = { overflowed: false, underflowed: false, domainError: false };
    const flags2 = { overflowed: false, underflowed: false, domainError: false };
    const v1 = evalFloat(exp.ast, env, flags1);
    const v2 = evalFloat(act.ast, env, flags2);
    const ok1 = Number.isFinite(v1);
    const ok2 = Number.isFinite(v2);
    if (flags1.overflowed || flags2.overflowed) anyOverflow = true;
    if (flags1.underflowed || flags2.underflowed) anyUnderflow = true;

    if (!ok1 || !ok2) {
      if (ok1 !== ok2) {
        if (flags1.overflowed || flags2.overflowed) {
          oneValidOverflow++;
        } else {
          oneValidDomain++;
        }
      }
      continue;
    }

    validCount++;
    if (Math.abs(v1) <= zeroEps && Math.abs(v2) <= zeroEps) {
      zeroBothCount++;
    }
    const tol = 1e-7 * Math.max(1, Math.abs(v1), Math.abs(v2));
    if (Math.abs(v1 - v2) > tol) {
      return { ok: true, equivalent: false, reason: "algebraic_not_equal" };
    }
  }

  if (oneValidDomain > 0) {
    return { ok: true, equivalent: false, reason: "domain_mismatch" };
  }
  if (validCount < 3) {
    return { ok: true, equivalent: null, reason: "insufficient_valid_samples" };
  }
  if (zeroBothCount === validCount && (anyOverflow || anyUnderflow)) {
    return { ok: true, equivalent: null, reason: "numeric_overflow_or_underflow" };
  }
  if (oneValidOverflow > 0) {
    return { ok: true, equivalent: null, reason: "numeric_overflow" };
  }
  return checkBoundaries(exp.ast, act.ast, allVars, false, evalFloat)
    ?? { ok: true, equivalent: true, reason: "algebraic_sampling_equal" };
}

// ── CLI / Command Dispatcher ────────────────────────────────────────────────

export function runCommand(args, { filePath = resolveLedgerPath(), now = new Date().toISOString() } = {}) {
  const [cmd, ...rest] = args;
  const opts = parseArgs(rest);
  const key = typeof opts.key === "string" ? opts.key.trim() : "";

  let effectiveNow = normalizeIsoTimestamp(now) ?? now;
  if (opts.now !== undefined) {
    const normalized = typeof opts.now === "string" ? normalizeIsoTimestamp(opts.now) : null;
    if (!normalized) {
      return { ok: false, error: "invalid --now timestamp" };
    }
    effectiveNow = normalized;
  }

  switch (cmd) {
    case "list": {
      const ledger = loadLedger(filePath);
      let items = ledger.items;
      if (typeof opts.subject === "string" && opts.subject.trim()) {
        const prefix = opts.subject.trim();
        items = items.filter((x) => x.key === prefix || x.key.startsWith(`${prefix}/`));
      }
      if (opts.pending) {
        items = items.filter((x) => x.status !== "independent_pass" && x.status !== "self_checked");
      }
      if (opts.due) {
        const parsedNow = Date.parse(effectiveNow);
        const nowMs = Number.isFinite(parsedNow) ? parsedNow : Date.now();
        items = items.filter((x) => {
          if (typeof x.nextReviewAt !== "string" || !x.nextReviewAt.trim()) return false;
          const dueMs = Date.parse(x.nextReviewAt);
          return Number.isFinite(dueMs) && dueMs <= nowMs;
        });
      }
      const latest = [...ledger.items].sort((a, b) => compareTimestamps(b.updatedAt, a.updatedAt))[0] || null;
      return { ok: true, count: items.length, latest, items };
    }

    case "view": {
      if (!key) return { ok: false, error: "missing --key" };
      return runMutating(filePath, (ledger) => {
        const item = findOrCreate(ledger, key, opts, effectiveNow);
        item.seenAnswer = true;
        if (item.status === "unattempted") {
          item.status = "viewed";
        } else if (item.status === "assisted_or_gap" || item.status === "needs_review") {
          item.assisted = true;
        }
        saveLedger(filePath, ledger);
        return { ok: true, item };
      });
    }

    case "assist": {
      if (!key) return { ok: false, error: "missing --key" };
      return runMutating(filePath, (ledger) => {
        const item = findOrCreate(ledger, key, opts, effectiveNow);
        item.assisted = true;
        if (item.status !== "independent_pass") {
          item.status = "assisted_or_gap";
        }
        saveLedger(filePath, ledger);
        return { ok: true, item };
      });
    }

    case "pass":
    case "check": {
      if (!key) return { ok: false, error: "missing --key" };
      const result = cmd === "pass" ? "independent_pass" : opts.result;
      if (!["independent_pass", "self_checked", "needs_review"].includes(result)) {
        return { ok: false, error: "invalid --result (expected independent_pass|self_checked|needs_review)" };
      }
      const variantOf = typeof opts["variant-of"] === "string" ? opts["variant-of"].trim() : "";
      const structure = typeof opts.structure === "string" ? opts.structure.trim() : "";

      return runMutating(filePath, (ledger) => {
        const existing = ledger.items.find((x) => x.key === key);

        if (result === "independent_pass") {
          // Reject without mutating or persisting when this item already viewed answer/source or received hints.
          if (existing && hasViewedOrAssisted(existing)) {
            return {
              ok: false,
              blocked: "assisted_attempt",
              item: existing,
              message: "本轮已查看提示、原页或答案，不能在原题直接记为独立过；请出换结构新题（新 --key 并传 --variant-of）零求助通过后再记独立过。",
            };
          }
          if (variantOf && variantOf === key) {
            return {
              ok: false,
              blocked: "same_key_variant",
              item: existing ?? null,
              message: "换新题复测的 --variant-of 不能与当前 --key 相同，请使用新的变式题号。",
            };
          }
          if (variantOf && existing && existing.status !== "unattempted") {
            const orig = ledger.items.find((x) => x.key === variantOf);
            if (existing.variantOf === variantOf && existing.status === "independent_pass" &&
                (!orig || (orig.status === "independent_pass" && !hasViewedOrAssisted(orig)))) {
              return { ok: true, item: existing };
            }
            return { ok: false, blocked: "used_variant", item: existing, message: "该变式已做过，请换一道新变式复测。" };
          }
          const wasIndependentPass = existing?.status === "independent_pass";
          const item = findOrCreate(ledger, key, opts, effectiveNow);
          item.status = "independent_pass";
          item.assisted = false;
          delete item.seenAnswer;
          if (!wasIndependentPass || typeof item.nextReviewAt !== "string") {
            item.reviewStage = 0;
            item.nextReviewAt = addDaysIso(effectiveNow, RETEST_INTERVAL_DAYS[0]);
          }
          if (variantOf) item.variantOf = variantOf;
          if (structure) item.structure = structure;
          // If this unseen variant passed unassisted, cleanly clear the original pending or tainted item.
          if (variantOf) {
            const orig = ledger.items.find((x) => x.key === variantOf);
            if (orig && (orig.status !== "independent_pass" || hasViewedOrAssisted(orig))) {
              orig.status = "independent_pass";
              orig.assisted = false;
              delete orig.seenAnswer;
              orig.clearedBy = key;
              orig.reviewStage = 0;
              orig.nextReviewAt = addDaysIso(effectiveNow, RETEST_INTERVAL_DAYS[0]);
              orig.updatedAt = effectiveNow;
            }
          }
          saveLedger(filePath, ledger);
          return { ok: true, item };
        }

        const item = findOrCreate(ledger, key, opts, effectiveNow);
        if (result === "self_checked") {
          // Essay self-check: if assisted or viewed before answering, keep assisted_or_gap; never promote to independent_pass.
          item.status = hasViewedOrAssisted(item) ? "assisted_or_gap" : "self_checked";
        } else {
          item.status = "needs_review";
          item.reviewStage = 0;
          delete item.nextReviewAt;
        }

        saveLedger(filePath, ledger);
        return { ok: true, item };
      });
    }

    case "self-check": {
      if (!key) return { ok: false, error: "missing --key" };
      const mapped = opts.result === "ok" ? "self_checked" : opts.result === "gap" ? "needs_review" : "";
      if (!mapped) return { ok: false, error: "invalid --result (expected ok|gap)" };
      const forwarded = ["check", "--key", key, "--result", mapped];
      for (const flag of ["session", "source", "source-ref", "board-id", "mistake", "note", "now"]) {
        if (typeof opts[flag] === "string" && opts[flag].trim()) {
          forwarded.push(`--${flag}`, opts[flag].trim());
        }
      }
      return runCommand(forwarded, { filePath, now: effectiveNow });
    }

    case "retest": {
      if (!key) return { ok: false, error: "missing --key" };
      if (opts.result !== "pass" && opts.result !== "fail") {
        return { ok: false, error: "invalid --result (expected pass|fail)" };
      }
      return runMutating(filePath, (ledger) => {
        const existing = ledger.items.find((x) => x.key === key);

        if (opts.result === "pass") {
          if (!existing) {
            return {
              ok: false,
              blocked: "not_independent_pass",
              item: null,
              message: "题目尚未记录独立过，不能用 retest --result pass 直接推进间隔复测。",
            };
          }
          if (hasViewedOrAssisted(existing)) {
            return {
              ok: false,
              blocked: "assisted_attempt",
              item: existing,
              message: "本轮已查看提示、原页或答案，不能通过 retest 直接记为独立过；请出换结构新题（新 --key 并传 --variant-of）零求助通过后再记独立过。",
            };
          }
          if (existing.status !== "independent_pass") {
            return {
              ok: false,
              blocked: "not_independent_pass",
              item: existing,
              message: "只有已达到 independent_pass 的题目才能用 retest --result pass 推进间隔复测；请先独立完成或通过换结构新题复测。",
            };
          }
          const currentStage =
            typeof existing.reviewStage === "number" && Number.isFinite(existing.reviewStage)
              ? Math.max(0, Math.min(RETEST_INTERVAL_DAYS.length - 1, Math.floor(existing.reviewStage)))
              : 0;
          const nextStage = Math.min(RETEST_INTERVAL_DAYS.length - 1, currentStage + 1);
          const intervalDays = RETEST_INTERVAL_DAYS[nextStage];
          existing.updatedAt = effectiveNow;
          applyOptionalMetadata(existing, opts);
          existing.reviewStage = nextStage;
          existing.nextReviewAt = addDaysIso(effectiveNow, intervalDays);
          saveLedger(filePath, ledger);
          return { ok: true, item: existing };
        }

        // retest --result fail -> reset to needs_review + stage 0
        const item = findOrCreate(ledger, key, opts, effectiveNow);
        item.status = "needs_review";
        item.reviewStage = 0;
        delete item.nextReviewAt;
        saveLedger(filePath, ledger);
        return { ok: true, item };
      });
    }

    case "verify-math": {
      if (typeof opts.expected !== "string" || typeof opts.actual !== "string") {
        return { ok: false, error: "missing --expected or --actual" };
      }
      return verifyMath(opts.expected, opts.actual);
    }

    case "missing": {
      if (!key) return { ok: false, error: "missing --key" };
      return runMutating(filePath, (ledger) => {
        const item = findOrCreate(ledger, key, opts, effectiveNow);
        item.status = "missing_source";
        saveLedger(filePath, ledger);
        return { ok: true, item };
      });
    }

    case "reset": {
      return runMutating(filePath, (ledger) => {
        if (opts.all) {
          ledger.items = [];
        } else if (key) {
          ledger.items = ledger.items.filter((x) => x.key !== key);
        } else {
          return { ok: false, error: "specify --key or --all" };
        }
        saveLedger(filePath, ledger);
        return { ok: true, count: ledger.items.length };
      });
    }

    default:
      return {
        ok: false,
        error: "unknown command (use: list | view | assist | check | pass | self-check | retest | missing | verify-math | reset)",
      };
  }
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
    const out = runCommand(process.argv.slice(2));
    process.stdout.write(JSON.stringify(out, null, 2) + "\n");
    process.exit(out.ok ? 0 : 1);
  } catch (err) {
    process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message || err) }) + "\n");
    process.exit(1);
  }
}
