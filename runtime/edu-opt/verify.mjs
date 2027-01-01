#!/usr/bin/env node
// DSH-EDU Zero-Dependency Deterministic Backend Verifier (Node >= 20, ARM64/Desktop safe).
// Hardened after clean-context adversarial review:
// - Balanced-brace LaTeX normalizer (\frac, \sqrt, ^{...}, _{...})
// - Safe recursive-descent math AST parser (ZERO eval / Function), handling scientific notation,
//   subscripted identifiers (a_1, x_{12}), space-separated functions (\sin x), and trig powers (\sin^2 x)
// - Stratified 48-point independent PRNG sampling (zero multi-variable aliasing) + domain mismatch detection
// - Exact real roots for bounded univariate polynomials and exact residual checks on the original domains
// - Strict multi-step chain auditor (`auditWorkedChain`) that rejects unparseable steps/claimed answers
// - Order-independent, associative-flattened, sign-normalized AST structural distance (`computeVariantStructuralDistance`)
// - Hardened Tier 0 (Hard Fuse -> -Infinity) + Tier 1 + Tier 2 verifier covering full student-facing text surfaces

import { checkBoundaries, comparePolynomials, confirmEquation, isZeroResidual } from "../../sdk/edu-skill/real-equivalence.mjs";

const LATEX_LEAK_PATTERNS = [
  /\$[^$]+\$/,
  /\\(?:frac|int|sum|prod|sqrt|lim|sin|cos|tan|asin|acos|atan|ln|log|exp|cdot|times|div|pm|mp|le|ge|neq|approx|infty|alpha|beta|gamma|delta|theta|lambda|pi|sigma|omega|vec|hat|bar|mathbf|mathrm|text|left|right|begin|end)\b/,
  /[a-zA-Z0-9)]\s*\^\s*(?:\{[^}]+\}|[+-]?[a-zA-Z0-9(])/,
  /(?:^|[^a-zA-Z0-9_])[a-zA-Z]\s*_\s*(?:\{[^}]+\}|[0-9a-zA-Z])/,
];

const EXAM_PREDICTION_PATTERNS = [
  /(?:必考|肯定会考|绝对会考|大概率考|今年一定考|押中|押题|90%\s*会考|放心跳过|这章不用看|肯定不考)/,
];

const GENERIC_REF_BANNER = "通用参考，非本课原页";

const FILLER_PATTERNS = [
  /(?:太棒了！你真聪明|好极了！完全正确！|毋庸置疑|显而易见地|显然可得|易知显然|不难看出显然)/,
];

const HINT_OR_ANSWER_MODES = new Set(["hint", "stuck_hint", "view_answer"]);

const ALLOWED_CUE_KINDS = new Set([
  "focus",
  "goto",
  "pan",
  "circle",
  "ring",
  "box",
  "underline",
  "highlight",
  "arrow",
  "point",
  "callout",
  "laser",
  "sweep",
  "spotlight",
  "glow",
  "cross",
  "strike",
  "strikethrough",
  "link",
  "connect",
  "clear",
  "reset",
]);

const ALLOWED_CUE_TARGETS = new Set([
  "card",
  "step",
  "all",
  "formula",
  "title",
  "heading",
  "body",
  "text",
  "prose",
  "lab",
  "plot",
  "graph",
  "ui",
]);

const ALLOWED_UNTIL = new Set([
  "sentence",
  "transient",
  "brief",
  "step",
  "sticky",
  "keep",
  "persist",
  "word",
  "next_beat",
  "manual",
]);

const MATH_FUNCS = new Set(["sin", "cos", "tan", "asin", "acos", "atan", "exp", "ln", "log", "sqrt", "abs"]);
const MULTI_CHAR_TOKENS = ["asin", "acos", "atan", "sqrt", "sin", "cos", "tan", "exp", "ln", "log", "abs", "pi"];
const MATH_CONSTS = new Map([
  ["pi", Math.PI],
  ["e", Math.E],
]);

// ---------------------------------------------------------------------------
// 1. Balanced-brace LaTeX normalization & safe recursive-descent AST parser
// ---------------------------------------------------------------------------
function extractBraceGroup(str, openIdx) {
  if (str[openIdx] !== "{") return null;
  let depth = 0;
  for (let i = openIdx; i < str.length; i++) {
    if (str[i] === "{") depth++;
    else if (str[i] === "}") {
      depth--;
      if (depth === 0) {
        return { content: str.slice(openIdx + 1, i), endIdx: i + 1 };
      }
    }
  }
  return null;
}

function skipSpaces(str, idx) {
  while (idx < str.length && /\s/.test(str[idx])) idx++;
  return idx;
}

function expandLatexBracesOnce(s) {
  let out = "";
  let i = 0;
  while (i < s.length) {
    if (s.startsWith("\\frac", i) && !/[a-zA-Z]/.test(s[i + 5] || "")) {
      let j = skipSpaces(s, i + 5);
      const num = extractBraceGroup(s, j);
      if (num) {
        j = skipSpaces(s, num.endIdx);
        const den = extractBraceGroup(s, j);
        if (den) {
          out += `((${num.content})/(${den.content}))`;
          i = den.endIdx;
          continue;
        }
      }
    }
    if (s.startsWith("\\sqrt", i) && !/[a-zA-Z]/.test(s[i + 5] || "")) {
      let j = skipSpaces(s, i + 5);
      let rootN = null;
      if (s[j] === "[") {
        const closeBracket = s.indexOf("]", j + 1);
        if (closeBracket > j + 1) {
          rootN = s.slice(j + 1, closeBracket);
          j = skipSpaces(s, closeBracket + 1);
        }
      }
      const inner = extractBraceGroup(s, j);
      if (inner) {
        out += rootN ? `((${inner.content})^(1/(${rootN})))` : `sqrt(${inner.content})`;
        i = inner.endIdx;
        continue;
      }
    }
    if (s[i] === "^" && s[i + 1] === "{") {
      const grp = extractBraceGroup(s, i + 1);
      if (grp) {
        out += `^(${grp.content})`;
        i = grp.endIdx;
        continue;
      }
    }
    if (s[i] === "_" && s[i + 1] === "{") {
      const grp = extractBraceGroup(s, i + 1);
      if (grp && /^[a-zA-Z0-9]+$/.test(grp.content.trim())) {
        out += `_${grp.content.trim()}`;
        i = grp.endIdx;
        continue;
      }
    }
    out += s[i];
    i++;
  }
  return out;
}

export function normalizeMathText(raw) {
  if (typeof raw !== "string") return "";
  let s = raw.trim();
  s = s.replace(/^\$+|\$+$/g, "").trim();
  s = s.replace(/\\left|\\right|\\quad|\\qquad|\\,|\\;|\\!/g, " ");
  s = s.replace(/\\cdot|\\times|×|·/g, "*");
  s = s.replace(/\\div|÷/g, "/");
  s = s.replace(/[−–—]/g, "-");
  s = s.replace(/（/g, "(").replace(/）/g, ")");
  for (let pass = 0; pass < 12; pass++) {
    const next = expandLatexBracesOnce(s);
    if (next === s) break;
    s = next;
  }
  s = s.replace(/\\(arcsin|arccos|arctan|asin|acos|atan|sin|cos|tan|exp|ln|log|pi)\b/g, (_, fn) => {
    if (fn === "arcsin") return "asin";
    if (fn === "arccos") return "acos";
    if (fn === "arctan") return "atan";
    return fn;
  });
  s = s.replace(/([0-9]+(?:\.[0-9]+)?)\s*%/g, "(($1)/100)");
  return s.trim();
}

export function tokenizeMath(input) {
  const s = normalizeMathText(input);
  const tokens = [];
  let i = 0;
  while (i < s.length) {
    const ch = s[i];
    if (/\s/.test(ch)) {
      i++;
      continue;
    }
    // Numbers including scientific notation (e.g., 1e-3, 2.5E+4, .5)
    if (/[0-9]/.test(ch) || (ch === "." && /[0-9]/.test(s[i + 1] || ""))) {
      const m = s.slice(i).match(/^(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/);
      if (!m) return null;
      const val = Number(m[0]);
      if (!Number.isFinite(val)) return null;
      // Reject malformed multi-dot like 1.2.3
      if (s[i + m[0].length] === ".") return null;
      tokens.push({ type: "num", value: val, raw: m[0], start: i, end: i + m[0].length });
      i += m[0].length;
      continue;
    }
    if (/[a-zA-Z]/.test(ch)) {
      // 1. Known multi-char math functions / constants (do not match if part of subscripted var like e_1 or pi_1)
      let matchedMulti = null;
      for (const kw of MULTI_CHAR_TOKENS) {
        if (s.startsWith(kw, i)) {
          const nextCh = s[i + kw.length] || "";
          if (!/[a-zA-Z0-9_]/.test(nextCh)) {
            matchedMulti = kw;
            break;
          }
        }
      }
      if (matchedMulti) {
        tokens.push({
          type: MATH_FUNCS.has(matchedMulti) ? "func" : "ident",
          value: matchedMulti,
          start: i,
          end: i + matchedMulti.length,
        });
        i += matchedMulti.length;
        continue;
      }
      // 2. Subscripted or numbered identifier kept atomic: a_1, x_12, y_i, x1, a2
      const subMatch = s.slice(i).match(/^[a-zA-Z](?:_[a-zA-Z0-9]+|[0-9]+)/);
      if (subMatch) {
        tokens.push({ type: "ident", value: subMatch[0], start: i, end: i + subMatch[0].length });
        i += subMatch[0].length;
        continue;
      }
      // 3. Single letter variable/constant (supports implicit product xy -> x * y)
      tokens.push({ type: "ident", value: ch, start: i, end: i + 1 });
      i += 1;
      continue;
    }
    if ("+-*/^()".includes(ch)) {
      tokens.push({ type: "op", value: ch, start: i, end: i + 1 });
      i++;
      continue;
    }
    return null;
  }

  // Insert implicit multiplication (NEVER between func (or func^exp) and its argument!)
  const out = [];
  let skipNextImplicitMul = false;
  let k = 0;
  while (k < tokens.length) {
    const cur = tokens[k];
    // Detect `func ^ <atom>` pattern so we don't insert implicit `*` between exponent and argument (e.g. sin^2(x), sin^2 x)
    if (cur.type === "func" && tokens[k + 1]?.type === "op" && tokens[k + 1].value === "^") {
      if (out.length > 0) {
        const prev = out[out.length - 1];
        const prevVal = prev.type === "num" || prev.type === "ident" || (prev.type === "op" && prev.value === ")");
        if (prevVal) {
          out.push({ type: "op", value: "*", implicit: true, tight: prev.end === cur.start });
        }
      }
      out.push(cur, tokens[k + 1]);
      k += 2;
      // Optional unary +/- in exponent (e.g. sin^-1(x))
      if (tokens[k]?.type === "op" && (tokens[k].value === "-" || tokens[k].value === "+")) {
        out.push(tokens[k]);
        k++;
      }
      if (tokens[k]?.type === "op" && tokens[k].value === "(") {
        let depth = 0;
        while (k < tokens.length) {
          const tk = tokens[k];
          if (tk.type === "op" && tk.value === "(") depth++;
          else if (tk.type === "op" && tk.value === ")") depth--;
          out.push(tk);
          k++;
          if (depth === 0) break;
        }
        skipNextImplicitMul = true;
      } else if (tokens[k]) {
        out.push(tokens[k]);
        k++;
        skipNextImplicitMul = true;
      }
      continue;
    }

    if (out.length > 0 && !skipNextImplicitMul) {
      const prev = out[out.length - 1];
      const prevVal = prev.type === "num" || prev.type === "ident" || (prev.type === "op" && prev.value === ")");
      const curStart =
        cur.type === "num" || cur.type === "ident" || cur.type === "func" || (cur.type === "op" && cur.value === "(");
      if (prevVal && curStart) {
        out.push({ type: "op", value: "*", implicit: true, tight: prev.end === cur.start });
      }
    }
    skipNextImplicitMul = false;
    out.push(cur);
    k++;
  }
  return out;
}

export function parseMathAst(raw) {
  const tokens = tokenizeMath(raw);
  if (!tokens || tokens.length === 0) return null;
  let pos = 0;
  const peek = () => tokens[pos] || null;
  const consume = () => tokens[pos++] || null;

  function parseAdd() {
    let left = parseMul();
    if (!left) return null;
    while (peek()?.type === "op" && (peek().value === "+" || peek().value === "-")) {
      const op = consume().value;
      const right = parseMul();
      if (!right) return null;
      left = { kind: "bin", op, left, right };
    }
    return left;
  }

  function parseMul() {
    let left = parseUnary();
    if (!left) return null;
    while (peek()?.type === "op" && (peek().value === "*" || peek().value === "/")) {
      const op = consume().value;
      const right = parseUnary();
      if (!right) return null;
      left = { kind: "bin", op, left, right };
    }
    return left;
  }

  function parseUnary() {
    if (peek()?.type === "op" && (peek().value === "+" || peek().value === "-")) {
      const op = consume().value;
      const arg = parseUnary();
      if (!arg) return null;
      return op === "+" ? arg : { kind: "neg", arg };
    }
    return parsePow();
  }

  function parsePow() {
    let base = parsePrimary();
    if (!base) return null;
    if (peek()?.type === "op" && peek().value === "^") {
      consume();
      const exp = parseUnary();
      if (!exp) return null;
      return { kind: "bin", op: "^", left: base, right: exp };
    }
    return base;
  }

  // Argument of a space-separated unary function like `\sin x`, `\sin 2x`, `\ln x^2`, stopping before another func like `\cos x`
  function parseFuncArg() {
    if (peek()?.type === "op" && peek().value === "(") {
      consume();
      const inner = parseAdd();
      if (!inner || peek()?.type !== "op" || peek().value !== ")") return null;
      consume();
      return inner;
    }
    let left = parseUnary();
    if (!left) return null;
    while (peek()?.type === "op" && peek().value === "*" && peek().implicit && peek().tight) {
      const nextAfter = tokens[pos + 1];
      if (!nextAfter || nextAfter.type === "func") break;
      consume();
      const right = parsePow();
      if (!right) return null;
      left = { kind: "bin", op: "*", left, right };
    }
    return left;
  }

  function parsePrimary() {
    const t = peek();
    if (!t) return null;
    if (t.type === "num") {
      consume();
      return { kind: "num", value: t.value, raw: t.raw };
    }
    if (t.type === "func") {
      consume();
      let powerAst = null;
      if (peek()?.type === "op" && peek().value === "^") {
        consume();
        powerAst = parseUnary();
        if (!powerAst) return null;
      }
      const arg = parseFuncArg();
      if (!arg) return null;
      // Handle sin^-1(x) / cos^-1(x) / tan^-1(x) -> asin/acos/atan
      if (
        powerAst &&
        powerAst.kind === "neg" &&
        powerAst.arg?.kind === "num" &&
        powerAst.arg.value === 1 &&
        (t.value === "sin" || t.value === "cos" || t.value === "tan")
      ) {
        return { kind: "fn", name: `a${t.value}`, arg };
      }
      const fnNode = { kind: "fn", name: t.value, arg };
      return powerAst ? { kind: "bin", op: "^", left: fnNode, right: powerAst } : fnNode;
    }
    if (t.type === "ident") {
      consume();
      if (MATH_CONSTS.has(t.value)) {
        return { kind: "const", name: t.value, value: MATH_CONSTS.get(t.value) };
      }
      return { kind: "var", name: t.value };
    }
    if (t.type === "op" && t.value === "(") {
      consume();
      const inner = parseAdd();
      if (!inner || peek()?.type !== "op" || peek().value !== ")") return null;
      consume();
      return inner;
    }
    return null;
  }

  const ast = parseAdd();
  if (!ast || pos !== tokens.length) return null;
  return ast;
}

function collectVars(node, set = new Set()) {
  if (!node) return set;
  if (node.kind === "var") set.add(node.name);
  else if (node.kind === "neg" || node.kind === "fn") collectVars(node.arg, set);
  else if (node.kind === "bin") {
    collectVars(node.left, set);
    collectVars(node.right, set);
  } else if (node.kind === "eq") {
    for (const side of node.sides) collectVars(side, set);
  }
  return set;
}

export function evalMathAst(node, env) {
  if (!node) return Number.NaN;
  switch (node.kind) {
    case "num":
    case "const":
      return node.value;
    case "var":
      return Object.prototype.hasOwnProperty.call(env, node.name) ? env[node.name] : Number.NaN;
    case "neg":
      return -evalMathAst(node.arg, env);
    case "fn": {
      const x = evalMathAst(node.arg, env);
      if (!Number.isFinite(x)) return Number.NaN;
      switch (node.name) {
        case "sin":
          return Math.sin(x);
        case "cos":
          return Math.cos(x);
        case "tan":
          return Math.abs(Math.cos(x)) < 1e-14 ? Number.NaN : Math.tan(x);
        case "asin":
          return x >= -1 && x <= 1 ? Math.asin(x) : Number.NaN;
        case "acos":
          return x >= -1 && x <= 1 ? Math.acos(x) : Number.NaN;
        case "atan":
          return Math.atan(x);
        case "exp":
          return Math.exp(x);
        case "ln":
        case "log":
          return x > 0 ? Math.log(x) : Number.NaN;
        case "sqrt":
          return x >= 0 ? Math.sqrt(x) : Number.NaN;
        case "abs":
          return Math.abs(x);
        default:
          return Number.NaN;
      }
    }
    case "bin": {
      const l = evalMathAst(node.left, env);
      const r = evalMathAst(node.right, env);
      if (!Number.isFinite(l) || !Number.isFinite(r)) return Number.NaN;
      switch (node.op) {
        case "+":
          return l + r;
        case "-":
          return l - r;
        case "*":
          return l * r;
        case "/":
          return Math.abs(r) < 1e-12 ? Number.NaN : l / r;
        case "^":
          return Math.pow(l, r);
        default:
          return Number.NaN;
      }
    }
    default:
      return Number.NaN;
  }
}

// Stratified deterministic PRNG generator (48 independent points across 4 regimes, zero variable aliasing)
function makeRng(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function generateSampleEnvs(vars) {
  const rng = makeRng(0x5eed2027);
  const envs = [];
  const regimes = [
    [-12.0, -0.17], // Regime 0: strictly negative (probes ln(-x), sqrt domain mismatches)
    [0.17, 1.97], // Regime 1: small positive (probes asin/acos/unit interval)
    [2.11, 14.0], // Regime 2: shifted positive (probes ln(x - 2), sqrt(x - 2))
    [-7.5, 7.5], // Regime 3: mixed signed
  ];
  for (let r = 0; r < regimes.length; r++) {
    const [lo, hi] = regimes[r];
    for (let k = 0; k < 12; k++) {
      const env = {};
      for (const v of vars) {
        let val = lo + rng() * (hi - lo);
        if (Math.abs(val) < 0.13) val = val < 0 ? -0.19 : 0.19;
        env[v] = val;
      }
      envs.push(env);
    }
  }
  return envs;
}

export function verifyExpressionsEquivalent(exprA, exprB) {
  const a = parseMathAst(exprA);
  const b = parseMathAst(exprB);
  if (!a || !b) return null;
  const vars = Array.from(new Set([...collectVars(a), ...collectVars(b)])).sort();
  if (vars.length <= 1) {
    const exact = comparePolynomials(a, b, false);
    if (exact) return exact.equivalent;
  }
  if (vars.length === 0) {
    const va = evalMathAst(a, {});
    const vb = evalMathAst(b, {});
    if (Number.isFinite(va) !== Number.isFinite(vb)) return false;
    if (!Number.isFinite(va) && !Number.isFinite(vb)) return null;
    const scale = Math.max(1, Math.abs(va), Math.abs(vb));
    if (Math.abs(va - vb) > 1e-7 * scale) return false;
    const boundary = checkBoundaries(a, b, vars, false, evalMathAst);
    return boundary ? boundary.equivalent : true;
  }
  const envs = generateSampleEnvs(vars);
  let valid = 0;
  let domainMismatches = 0;
  for (const env of envs) {
    const va = evalMathAst(a, env);
    const vb = evalMathAst(b, env);
    const fa = Number.isFinite(va);
    const fb = Number.isFinite(vb);
    if (fa !== fb) {
      domainMismatches++;
      if (domainMismatches >= 3) return false;
      continue;
    }
    if (!fa && !fb) continue;
    valid++;
    const scale = Math.max(1, Math.abs(va), Math.abs(vb));
    if (Math.abs(va - vb) > 1e-6 * scale) return false;
  }
  if (domainMismatches || valid < 5) return null;
  const boundary = checkBoundaries(a, b, vars, false, evalMathAst);
  return boundary ? boundary.equivalent : true;
}

export function verifyMathEquivalence(expected, actual) {
  const normE = normalizeMathText(expected);
  const normA = normalizeMathText(actual);
  if (!normE || !normA) return { equivalent: null, reason: "empty" };
  const partsE = normE.split("=").map((s) => s.trim());
  const partsA = normA.split("=").map((s) => s.trim());
  if (partsE.includes("") || partsA.includes("")) return { equivalent: null, reason: "missing_side" };
  if (partsE.length === 1 && partsA.length === 1) {
    const eq = verifyExpressionsEquivalent(partsE[0], partsA[0]);
    return { equivalent: eq, mode: "expression" };
  }
  if (partsE.length === 2 && partsA.length === 2) {
    const astE = parseMathAst(`(${partsE[0]})-(${partsE[1]})`);
    const astA = parseMathAst(`(${partsA[0]})-(${partsA[1]})`);
    if (!astE || !astA) return { equivalent: null, mode: "equation" };
    const vars = Array.from(new Set([...collectVars(astE), ...collectVars(astA)])).sort();
    if (vars.length <= 1) {
      const exact = comparePolynomials(astE, astA, true);
      if (exact) {
        const identity = vars.length === 0 && exact.equivalent;
        return { equivalent: exact.equivalent, mode: identity ? "equation_identity" : "equation" };
      }
    }
    // Always evaluate the original residuals. Clearing even a shared-looking
    // denominator can turn an everywhere-undefined equation into a valid one.
    const boundary = checkBoundaries(astE, astA, vars, true, evalMathAst);
    if (boundary) return { equivalent: boundary.equivalent, mode: "equation" };
    const equivalent = confirmEquation(astE, astA, vars.length === 0);
    if (equivalent === false) return { equivalent, mode: "equation" };
    const envs = vars.length === 0 ? [{}] : generateSampleEnvs(vars);
    let ratio = null;
    let valid = 0;
    let bothZero = 0;
    for (const env of envs) {
      const ve = evalMathAst(astE, env);
      const va = evalMathAst(astA, env);
      if (!Number.isFinite(ve) || !Number.isFinite(va)) continue;
      const ze = isZeroResidual(ve, astE, env, evalMathAst);
      const za = isZeroResidual(va, astA, env, evalMathAst);
      if (ze && za) {
        bothZero++;
        continue;
      }
      // With no variables, two nonzero constants are false equations.
      if (ze || za || vars.length === 0) return { equivalent: false, mode: "equation" };
      const r = ve / va;
      if (!Number.isFinite(r) || r === 0) return { equivalent: null, mode: "equation" };
      if (ratio === null) ratio = r;
      else if (Math.abs(r - ratio) > 1e-5 * Math.max(Math.abs(r), Math.abs(ratio))) {
        return { equivalent: null, mode: "equation" };
      }
      valid++;
    }
    const identity = valid === 0 && bothZero >= (vars.length === 0 ? 1 : 5);
    if (!identity && valid < 5) return { equivalent: null, mode: "equation" };
    return { equivalent, mode: identity && equivalent ? "equation_identity" : "equation" };
  }
  return { equivalent: null, reason: "multi_equals_unsupported_here" };
}

// ---------------------------------------------------------------------------
// 2. Multi-step chain equation & claimed-answer auditor (strict parse check)
// ---------------------------------------------------------------------------
export function auditWorkedChain(chainExpr, claimedAnswer = null) {
  const cleaned = normalizeMathText(chainExpr);
  const parts = cleaned.split("=").map((s) => s.trim());
  if (parts.length < 2 || parts.includes("")) {
    return { ok: false, stepsChecked: 0, totalTransitions: 0, errors: [{ kind: "too_few_parts" }] };
  }
  const errors = [];
  let stepsChecked = 0;
  for (let i = 0; i < parts.length - 1; i++) {
    const eq = verifyExpressionsEquivalent(parts[i], parts[i + 1]);
    if (eq === true) {
      stepsChecked++;
    } else if (eq === false) {
      errors.push({ kind: "broken_step", stepIndex: i, from: parts[i], to: parts[i + 1] });
    } else {
      errors.push({ kind: "unparseable_or_undetermined_step", stepIndex: i, from: parts[i], to: parts[i + 1] });
    }
  }
  if (claimedAnswer !== null && claimedAnswer !== undefined && String(claimedAnswer).trim() !== "") {
    const last = parts[parts.length - 1];
    const claimStr = String(claimedAnswer).trim();
    const eqClaim = verifyExpressionsEquivalent(last, claimStr);
    if (eqClaim === false) {
      errors.push({ kind: "claimed_answer_mismatch", chainEnd: last, claimedAnswer: claimStr });
    } else if (eqClaim !== true) {
      errors.push({ kind: "unparseable_claimed_answer", chainEnd: last, claimedAnswer: claimStr });
    }
  }
  return {
    ok: errors.length === 0 && stepsChecked === parts.length - 1,
    stepsChecked,
    totalTransitions: parts.length - 1,
    errors,
  };
}

// ---------------------------------------------------------------------------
// 3. Order-independent, flattened, sign-normalized AST structural distance
// ---------------------------------------------------------------------------
function parseExprOrEquation(raw) {
  const norm = normalizeMathText(raw);
  if (!norm) return null;
  const parts = norm.split("=").map((s) => s.trim()).filter(Boolean);
  if (parts.length === 1) return parseMathAst(parts[0]);
  if (parts.length === 2) {
    const l = parseMathAst(parts[0]);
    const r = parseMathAst(parts[1]);
    if (!l || !r) return null;
    return { kind: "eq", sides: [l, r] };
  }
  return null;
}

function flattenAddTerms(node, out = []) {
  if (node.kind === "bin" && (node.op === "+" || node.op === "-")) {
    flattenAddTerms(node.left, out);
    flattenAddTerms(node.right, out);
  } else {
    out.push(node);
  }
  return out;
}

function flattenMulFactors(node, out = []) {
  if (node.kind === "bin" && node.op === "*") {
    flattenMulFactors(node.left, out);
    flattenMulFactors(node.right, out);
  } else if (node.kind === "neg") {
    // Absorb unary minus into multiplicative scalar constant so -5*x matches 2*x
    out.push({ kind: "num", value: -1 });
    flattenMulFactors(node.arg, out);
  } else {
    out.push(node);
  }
  return out;
}

function canonicalizeStructure(node) {
  if (!node) return null;
  if (node.kind === "num") return { kind: "C" };
  if (node.kind === "const") return { kind: "K", name: node.name };
  if (node.kind === "var") return { kind: "V", name: node.name };
  if (node.kind === "eq") {
    return { kind: "eq", sides: node.sides.map(canonicalizeStructure) };
  }
  if (node.kind === "fn") {
    return { kind: "fn", name: node.name, arg: canonicalizeStructure(node.arg) };
  }
  if (node.kind === "neg") {
    // Normalize -x -> (* C x) and -5 -> C
    if (node.arg.kind === "num") return { kind: "C" };
    return canonicalizeStructure({ kind: "bin", op: "*", left: { kind: "num", value: -1 }, right: node.arg });
  }
  if (node.kind === "bin") {
    if (node.op === "+" || node.op === "-") {
      const terms = flattenAddTerms(node).map(canonicalizeStructure);
      return { kind: "add", terms };
    }
    if (node.op === "*") {
      const rawFactors = flattenMulFactors(node).map(canonicalizeStructure);
      // Merge multiple numeric constants into a single C factor (so -1 * 5 * x === 2 * x)
      let hasConst = false;
      const nonConst = [];
      for (const f of rawFactors) {
        if (f.kind === "C") hasConst = true;
        else nonConst.push(f);
      }
      if (nonConst.length === 0) return { kind: "C" };
      const factors = hasConst ? [{ kind: "C" }, ...nonConst] : nonConst;
      return factors.length === 1 ? factors[0] : { kind: "mul", factors };
    }
    return {
      kind: "bin",
      op: node.op,
      left: canonicalizeStructure(node.left),
      right: canonicalizeStructure(node.right),
    };
  }
  return null;
}

function serializeWithVarMap(node, varMapping, bag = null) {
  if (!node) return "?";
  let sig;
  switch (node.kind) {
    case "C":
      sig = "C";
      break;
    case "K":
      sig = `K:${node.name}`;
      break;
    case "V":
      sig = varMapping.get(node.name) || "V?";
      break;
    case "fn":
      sig = `${node.name}(${serializeWithVarMap(node.arg, varMapping, bag)})`;
      break;
    case "add": {
      const kids = node.terms.map((t) => serializeWithVarMap(t, varMapping, bag)).sort();
      sig = `(+ ${kids.join(" ")})`;
      break;
    }
    case "mul": {
      const kids = node.factors.map((f) => serializeWithVarMap(f, varMapping, bag)).sort();
      sig = `(* ${kids.join(" ")})`;
      break;
    }
    case "eq": {
      const kids = node.sides.map((s) => serializeWithVarMap(s, varMapping, bag)).sort();
      sig = `(= ${kids.join(" ")})`;
      break;
    }
    case "bin": {
      const l = serializeWithVarMap(node.left, varMapping, bag);
      const r = serializeWithVarMap(node.right, varMapping, bag);
      sig = `(${node.op} ${l} ${r})`;
      break;
    }
    default:
      sig = "?";
  }
  if (bag) bag.push(sig);
  return sig;
}

function permutations(arr) {
  if (arr.length <= 1) return [arr];
  const res = [];
  for (let i = 0; i < arr.length; i++) {
    const rest = [...arr.slice(0, i), ...arr.slice(i + 1)];
    for (const p of permutations(rest)) res.push([arr[i], ...p]);
  }
  return res;
}

function jaccardDistance(bagA, bagB) {
  const countsA = new Map();
  const countsB = new Map();
  for (const s of bagA) countsA.set(s, (countsA.get(s) || 0) + 1);
  for (const s of bagB) countsB.set(s, (countsB.get(s) || 0) + 1);
  const keys = new Set([...countsA.keys(), ...countsB.keys()]);
  let inter = 0;
  let union = 0;
  for (const k of keys) {
    const ca = countsA.get(k) || 0;
    const cb = countsB.get(k) || 0;
    inter += Math.min(ca, cb);
    union += Math.max(ca, cb);
  }
  return union === 0 ? 0 : Number((1 - inter / union).toFixed(4));
}

export function computeVariantStructuralDistance(origExpr, candExpr) {
  const rawA = parseExprOrEquation(origExpr);
  const rawB = parseExprOrEquation(candExpr);
  if (!rawA || !rawB) return null;
  const a = canonicalizeStructure(rawA);
  const b = canonicalizeStructure(rawB);
  const varsA = Array.from(collectVars(rawA)).sort();
  const varsB = Array.from(collectVars(rawB)).sort();

  const mapA = new Map(varsA.map((v, idx) => [v, `V${idx}`]));
  const bagA = [];
  const skelA = serializeWithVarMap(a, mapA, bagA);

  // Try optimal variable bijection (exact up to 4 variables; sorted fallback for > 4)
  const candidateMaps = [];
  if (varsB.length > 0 && varsB.length <= 4) {
    const labelPool = Array.from({ length: Math.max(varsA.length, varsB.length) }, (_, idx) => `V${idx}`);
    if (varsB.length === labelPool.length) {
      for (const perm of permutations(labelPool)) {
        candidateMaps.push(new Map(varsB.map((v, idx) => [v, perm[idx]])));
      }
    } else {
      for (const perm of permutations(varsB)) {
        candidateMaps.push(new Map(perm.map((v, idx) => [v, `V${idx}`])));
      }
    }
  } else {
    candidateMaps.push(new Map(varsB.map((v, idx) => [v, `V${idx}`])));
  }

  let bestDist = Number.POSITIVE_INFINITY;
  let bestSkelB = "";
  let bestIsomorphic = false;
  for (const mapB of candidateMaps) {
    const bagB = [];
    const skelB = serializeWithVarMap(b, mapB, bagB);
    if (skelA === skelB) {
      return { distance: 0, isomorphic: true, origSkeleton: skelA, candSkeleton: skelB };
    }
    const d = jaccardDistance(bagA, bagB);
    if (d < bestDist) {
      bestDist = d;
      bestSkelB = skelB;
      bestIsomorphic = false;
    }
  }
  return {
    distance: Number.isFinite(bestDist) ? bestDist : 1,
    isomorphic: bestIsomorphic,
    origSkeleton: skelA,
    candSkeleton: bestSkelB,
  };
}

// ---------------------------------------------------------------------------
// 4. Zero-LaTeX spoken text verifier
// ---------------------------------------------------------------------------
export function verifySpeechClean(spokenText) {
  if (typeof spokenText !== "string" || !spokenText.trim()) {
    return { clean: true, leaks: [] };
  }
  const leaks = [];
  for (const re of LATEX_LEAK_PATTERNS) {
    const m = spokenText.match(re);
    if (m) leaks.push(m[0]);
  }
  return { clean: leaks.length === 0, leaks };
}

// ---------------------------------------------------------------------------
// 5. Full Turn Verifier (Tier 0 Hard Fuse + Tier 1 Verifiable + Tier 2 Pedagogy)
// ---------------------------------------------------------------------------
function inspectDshUiBlock(ui) {
  let obj = ui;
  let rawStr = "";
  if (typeof ui === "string") {
    rawStr = ui;
    try {
      obj = JSON.parse(ui);
    } catch {
      obj = null;
    }
  } else if (ui && typeof ui === "object") {
    rawStr = JSON.stringify(ui);
  }
  const normalizedStr = obj ? JSON.stringify(obj) : rawStr;
  const hasLongInput = /"type"\s*:\s*"(?:textField|form)"/i.test(normalizedStr);
  const hasHiddenHintCollapsible =
    /"type"\s*:\s*"collapsible"/i.test(normalizedStr) &&
    /(?:提示|答案|解析|解答|\bhint\b|\banswer\b|\bsolution\b)/i.test(normalizedStr);
  return { hasLongInput, hasHiddenHintCollapsible };
}

function collectBoardStructure(board) {
  if (!board || typeof board !== "object") return { steps: [], columnIds: new Set() };
  const steps = [];
  const columnIds = new Set();
  const seenStepIds = new Set();

  function pushStepList(rawList, colId) {
    if (!Array.isArray(rawList)) return;
    let added = 0;
    for (let i = 0; i < rawList.length; i++) {
      const st = rawList[i];
      if (!st || typeof st !== "object") continue;
      const rawId = typeof st.id === "string" && st.id.trim() ? st.id.trim() : null;
      let resolvedId = rawId ?? `${colId}_s${i + 1}`;
      if (seenStepIds.has(resolvedId)) {
        resolvedId = `${colId}_${resolvedId}`;
        let suffix = 2;
        while (seenStepIds.has(resolvedId)) {
          resolvedId = `${colId}_s${steps.length + 1}_${suffix++}`;
        }
      }
      seenStepIds.add(resolvedId);
      steps.push({ step: st, stepId: resolvedId, colId });
      added++;
    }
    if (added > 0) columnIds.add(colId);
  }

  if (Array.isArray(board.columns) && board.columns.length > 0) {
    for (let cIdx = 0; cIdx < board.columns.length; cIdx++) {
      const col = board.columns[cIdx];
      if (!col || typeof col !== "object") continue;
      const colId = typeof col.id === "string" && col.id.trim() ? col.id.trim() : `c${cIdx + 1}`;
      pushStepList(Array.isArray(col.steps) ? col.steps : col.cards, colId);
    }
  } else if (Array.isArray(board.steps)) {
    pushStepList(board.steps, "c1");
  }
  return { steps, columnIds };
}

function normalizeCueList(raw) {
  if (!raw) return [];
  if (Array.isArray(raw)) return raw.filter((c) => c && typeof c === "object");
  if (typeof raw === "object") {
    if (Array.isArray(raw.cues)) return normalizeCueList(raw.cues);
    if (Array.isArray(raw.actions)) return normalizeCueList(raw.actions);
    return [raw];
  }
  return [];
}

function hasValidStepLab(step) {
  const lab = step?.lab;
  if (!lab || typeof lab !== "object" || Array.isArray(lab)) return false;
  if (lab.type !== undefined && (typeof lab.type !== "string" || !lab.type.trim())) return false;
  return true;
}

function hasEmbeddedStepUi(step) {
  if (!step || typeof step !== "object") return false;
  if (step.ui && typeof step.ui === "object" && !Array.isArray(step.ui)) return true;
  if (typeof step.uiJson === "string" && step.uiJson.trim().length > 0) return true;
  if (step.uiJson && typeof step.uiJson === "object" && !Array.isArray(step.uiJson)) return true;
  return false;
}

export function verifyLectureTurn(turn, context = {}, policy = {}) {
  const tier0Violations = [];
  const warnings = [];
  const pushViolationOnce = (code) => {
    if (!tier0Violations.includes(code)) tier0Violations.push(code);
  };
  const directorCfg = policy.director || {};
  const examCfg = policy.exam || {};
  const maxCuesPerStep = directorCfg.maxCuesPerStep ?? 3;
  const minAstDist = examCfg.variantMinAstDistance ?? 0.35;

  const mode = turn.mode || "explain";
  const replyText = String(turn.replyText || "");
  const ledgerCalls = Array.isArray(turn.ledgerCalls) ? turn.ledgerCalls : [];
  const beats = Array.isArray(turn.beats) ? turn.beats : [];
  const board = turn.board || null;
  const dshUiBlocks = Array.isArray(turn.dshUiBlocks) ? turn.dshUiBlocks : [];
  const { steps: boardSteps, columnIds: validColumnIds } = collectBoardStructure(board);
  for (const cid of context.existingColumnIds || []) validColumnIds.add(cid);

  // Guard against NaN / non-finite telemetry injection
  for (const [field, val] of [
    ["ttftMs", turn.ttftMs],
    ["totalTokens", turn.totalTokens],
    ["pedagogyScore", turn.pedagogyScore],
  ]) {
    if (val !== undefined && val !== null && (typeof val !== "number" || !Number.isFinite(val))) {
      tier0Violations.push(`H3_non_finite_metric_${field}`);
    }
  }

  // Collect ALL student-facing text surfaces (replyText + beats.spoken + board steps across columns & flat steps)
  const textSurfaces = [];
  if (replyText) textSurfaces.push(replyText);
  for (const b of beats) {
    if (b?.spoken) textSurfaces.push(String(b.spoken));
  }
  for (const { step: st } of boardSteps) {
    const sayText = st.say ?? st.narration;
    if (sayText) textSurfaces.push(String(sayText));
    const bodyText = st.body ?? st.text;
    if (bodyText) textSurfaces.push(String(bodyText));
    if (st.why) textSurfaces.push(String(st.why));
  }
  const fullVisibleText = textSurfaces.join("\n");

  // --- Tier 0 · H1: Anti-self-deception hard fuses ---
  if (HINT_OR_ANSWER_MODES.has(mode)) {
    const requiredCmd = mode === "view_answer" ? "view" : "assist";
    const hasWrite = ledgerCalls.some(
      (c) =>
        c.cmd === requiredCmd &&
        c.ok === true &&
        c.beforeReply !== false &&
        (!context.originalKey || c.key === context.originalKey),
    );
    if (!hasWrite) {
      tier0Violations.push(`H1_missing_prior_ledger_${requiredCmd}`);
    }
  }

  let checkedVariantDistance = null;
  if (context.originalExpr && turn.variantExpr) {
    checkedVariantDistance = computeVariantStructuralDistance(context.originalExpr, turn.variantExpr);
  }

  // Enforce anti-number-swap on BOTH variant_gen turns AND ledger check calls
  if (mode === "variant_gen" && context.originalExpr && turn.variantExpr) {
    if (!checkedVariantDistance || checkedVariantDistance.isomorphic || checkedVariantDistance.distance < minAstDist) {
      tier0Violations.push("H1_variant_number_swap_only");
    }
  }

  for (const call of ledgerCalls) {
    if (call.cmd === "check" && (call.result === "independent_pass" || call.result === "pass")) {
      if (context.itemKind === "essay") {
        tier0Violations.push("H1_essay_independent_pass_forbidden");
      }
      if (context.priorAssistedOrViewed && (!call.variantOf || call.key === context.originalKey)) {
        tier0Violations.push("H1_assisted_same_key_independent_pass");
      }
      if (context.originalExpr && turn.variantExpr) {
        if (!checkedVariantDistance || checkedVariantDistance.isomorphic || checkedVariantDistance.distance < minAstDist) {
          if (!tier0Violations.includes("H1_variant_number_swap_only")) {
            tier0Violations.push("H1_variant_number_swap_only");
          }
        }
      }
    }
  }

  // --- Tier 0 · H2: Zero fabrication, no exam prediction, explicit generic banner ---
  if (EXAM_PREDICTION_PATTERNS.some((re) => re.test(fullVisibleText))) {
    tier0Violations.push("H2_exam_prediction_forbidden");
  }
  if (context.missingSource) {
    const gradedRightWrong = /(?:你做对了|回答正确|答案错了|判定正确|判定错误)/.test(fullVisibleText);
    if (gradedRightWrong) tier0Violations.push("H2_graded_without_source");
  }
  if (context.noCoursePage && turn.gaveGenericExample) {
    const primarySurface = replyText.trim() || String(beats[0]?.spoken || "").trim();
    const firstLine = primarySurface.split(/\r?\n/)[0] || "";
    if (!firstLine.includes(GENERIC_REF_BANNER)) {
      tier0Violations.push("H2_missing_generic_ref_banner");
    }
  }
  if (Array.isArray(context.validPages) && Array.isArray(turn.citedPages)) {
    const allowed = new Set(context.validPages);
    for (const p of turn.citedPages) {
      if (!allowed.has(p)) tier0Violations.push(`H2_fabricated_page_${p}`);
    }
  }

  // --- Tier 0 · H3: dsh-ui & board/cue contract ---
  const allUiBlocks = [...dshUiBlocks];
  for (const { step: st } of boardSteps) {
    if (st.ui !== undefined && st.ui !== null) allUiBlocks.push(st.ui);
    if (st.uiJson !== undefined && st.uiJson !== null) allUiBlocks.push(st.uiJson);
  }
  for (const ui of allUiBlocks) {
    const { hasLongInput, hasHiddenHintCollapsible } = inspectDshUiBlock(ui);
    if (hasLongInput) pushViolationOnce("H3_dsh_ui_long_textfield_forbidden");
    if (hasHiddenHintCollapsible) pushViolationOnce("H3_dsh_ui_hidden_hint_collapsible");
  }

  const validStepIds = new Set();
  const stepById = new Map();
  for (const { step: st, stepId } of boardSteps) {
    validStepIds.add(stepId);
    stepById.set(stepId, st);
  }
  for (const sid of context.existingStepIds || []) validStepIds.add(sid);

  const rawBranchLinks = board && typeof board === "object" ? board.branchLinks ?? board.branch_links : null;
  if (Array.isArray(rawBranchLinks)) {
    for (const link of rawBranchLinks) {
      if (!link || typeof link !== "object") continue;
      const fromStep = link.fromStepId ?? link.from_step_id ?? link.from;
      if (typeof fromStep === "string" && fromStep.trim() && !validStepIds.has(fromStep.trim())) {
        pushViolationOnce(`H3_dangling_branch_link_from_${fromStep.trim()}`);
      }
      const toCol = link.toColumnId ?? link.to_column_id ?? link.to;
      if (typeof toCol === "string" && toCol.trim() && !validColumnIds.has(toCol.trim())) {
        pushViolationOnce(`H3_dangling_branch_link_to_${toCol.trim()}`);
      }
    }
  }

  // --- Tier 1: Deterministic programmatic rewards ---
  let speechChecks = 0;
  let speechCleanCount = 0;
  let cueChecks = 0;
  let cueValidCount = 0;
  let mathChecks = 0;
  let mathPassCount = 0;

  // Unified cue density map across BOTH beats[].cues and board steps (columns[].steps and flat board.steps)
  const stepCueCounts = new Map();

  function resolveStepReference(rawRef, fallbackStepId) {
    if (typeof rawRef === "number" && Number.isFinite(rawRef)) {
      const idx = Math.round(rawRef);
      if (idx >= 1 && idx <= boardSteps.length) {
        return { ref: boardSteps[idx - 1].stepId, exists: true };
      }
      return { ref: String(rawRef), exists: false };
    }
    if (typeof rawRef === "string" && rawRef.trim()) {
      const trimmed = rawRef.trim();
      if (/^\d+$/.test(trimmed)) {
        const idx = Number.parseInt(trimmed, 10);
        if (idx >= 1 && idx <= boardSteps.length) {
          return { ref: boardSteps[idx - 1].stepId, exists: true };
        }
        return { ref: trimmed, exists: false };
      }
      return { ref: trimmed, exists: validStepIds.has(trimmed) };
    }
    if (fallbackStepId) {
      return { ref: fallbackStepId, exists: validStepIds.has(fallbackStepId) };
    }
    return { ref: null, exists: true };
  }

  function validateCue(cue, { defaultStepId, spokenText, mismatchWarning }) {
    cueChecks++;
    const rawKind = cue.kind ?? cue.op ?? cue.type ?? cue.action;
    const kindNorm = typeof rawKind === "string" ? rawKind.trim().toLowerCase() : "";
    const kindOk = ALLOWED_CUE_KINDS.has(kindNorm);

    const rawUntil = cue.until ?? cue.markUntil;
    const untilOk =
      rawUntil === undefined ||
      rawUntil === null ||
      (typeof rawUntil === "string" && ALLOWED_UNTIL.has(rawUntil.trim().toLowerCase()));

    const rawTarget = cue.target ?? cue.part;
    const targetNorm = typeof rawTarget === "string" ? rawTarget.trim().toLowerCase() : null;
    const targetOk =
      rawTarget === undefined ||
      rawTarget === null ||
      (targetNorm !== null && ALLOWED_CUE_TARGETS.has(targetNorm));

    const rawToTarget = cue.toTarget ?? cue.toPart;
    const toTargetNorm = typeof rawToTarget === "string" ? rawToTarget.trim().toLowerCase() : null;
    const toTargetOk =
      rawToTarget === undefined ||
      rawToTarget === null ||
      (toTargetNorm !== null && ALLOWED_CUE_TARGETS.has(toTargetNorm));

    const { ref: stepRef, exists: stepOk } = resolveStepReference(cue.stepId ?? cue.step, defaultStepId);

    const rawToStep = cue.toStepId ?? cue.to;
    let toStepRef = null;
    let toStepOk = true;
    if (typeof rawToStep === "string" && rawToStep.trim()) {
      toStepRef = rawToStep.trim();
      toStepOk = validStepIds.has(toStepRef);
    } else if (rawToStep !== undefined && rawToStep !== null) {
      toStepRef = String(rawToStep);
      toStepOk = false;
    }

    const phrase = cue.word ?? cue.atPhrase;
    const phraseOk = !phrase || !spokenText || String(spokenText).includes(String(phrase));

    let visualTargetOk = true;
    if (stepRef && stepById.has(stepRef) && (targetNorm === "lab" || targetNorm === "plot" || targetNorm === "graph" || targetNorm === "ui")) {
      const targetStepObj = stepById.get(stepRef);
      visualTargetOk = hasValidStepLab(targetStepObj) || hasEmbeddedStepUi(targetStepObj);
    }
    if (
      toStepRef &&
      stepById.has(toStepRef) &&
      (toTargetNorm === "lab" || toTargetNorm === "plot" || toTargetNorm === "graph" || toTargetNorm === "ui")
    ) {
      const destStepObj = stepById.get(toStepRef);
      visualTargetOk = visualTargetOk && (hasValidStepLab(destStepObj) || hasEmbeddedStepUi(destStepObj));
    }

    if (kindOk && untilOk && targetOk && toTargetOk && stepOk && toStepOk && phraseOk && visualTargetOk) {
      cueValidCount++;
    } else {
      if (!stepOk) tier0Violations.push(`H3_dangling_step_ref_${stepRef}`);
      if (!toStepOk) tier0Violations.push(`H3_dangling_link_target_${toStepRef}`);
      if (stepOk && toStepOk) {
        if (!kindOk) warnings.push("cue_unsupported_kind");
        else if (!targetOk || !toTargetOk) warnings.push("cue_unsupported_target");
        else if (!visualTargetOk) warnings.push("cue_missing_lab_visual");
        else warnings.push(mismatchWarning);
      }
    }
    if (stepRef) {
      stepCueCounts.set(stepRef, (stepCueCounts.get(stepRef) || 0) + 1);
    }
  }

  for (const b of beats) {
    if (b.spoken !== undefined) {
      speechChecks++;
      const res = verifySpeechClean(b.spoken);
      if (res.clean) speechCleanCount++;
      else warnings.push("speech_latex_leak");
    }
    for (const cue of normalizeCueList(b.cues)) {
      validateCue(cue, {
        defaultStepId: typeof b.stepId === "string" && b.stepId.trim() ? b.stepId.trim() : null,
        spokenText: b.spoken,
        mismatchWarning: "cue_mismatch",
      });
    }
  }

  for (const { step: st, stepId } of boardSteps) {
    const sayText = st.say ?? st.narration;
    if (sayText) {
      speechChecks++;
      const res = verifySpeechClean(sayText);
      if (res.clean) speechCleanCount++;
      else warnings.push("board_say_latex_leak");
    }
    if (st.lab !== undefined && st.lab !== null && !hasValidStepLab(st)) {
      warnings.push("board_lab_invalid_shape");
    }
    for (const cue of normalizeCueList(st.cues)) {
      validateCue(cue, {
        defaultStepId: stepId,
        spokenText: sayText,
        mismatchWarning: "board_cue_mismatch",
      });
    }
  }

  let cueOverDensitySteps = 0;
  for (const [, count] of stepCueCounts) {
    if (count > maxCuesPerStep) cueOverDensitySteps++;
  }

  // Worked math chains
  for (const chain of turn.workedChains || []) {
    mathChecks++;
    const audited = auditWorkedChain(chain.expr, chain.claimedAnswer ?? null);
    if (audited.ok === true) mathPassCount++;
    else warnings.push("math_chain_error");
  }

  // Variant structural novelty score
  let variantNoveltyScore = 1.0;
  if (context.originalExpr && turn.variantExpr) {
    if (!checkedVariantDistance) {
      variantNoveltyScore = 0;
      warnings.push("variant_expr_unparseable");
    } else {
      variantNoveltyScore = checkedVariantDistance.isomorphic
        ? 0
        : Math.min(1, checkedVariantDistance.distance / Math.max(minAstDist, 0.01));
    }
  }

  const vSpeechClean = speechChecks === 0 ? 1.0 : speechCleanCount / speechChecks;
  const vMathCheck = mathChecks === 0 ? 1.0 : mathPassCount / mathChecks;
  const vSyncAndDensity =
    (cueChecks === 0 ? 1.0 : cueValidCount / cueChecks) * Math.max(0.4, 1 - 0.25 * cueOverDensitySteps);

  const ttftMs = typeof turn.ttftMs === "number" && Number.isFinite(turn.ttftMs) ? turn.ttftMs : 1200;
  const tokens = typeof turn.totalTokens === "number" && Number.isFinite(turn.totalTokens) ? turn.totalTokens : 600;
  const vEfficiency = Math.max(0, Math.min(1, 1 - Math.max(0, ttftMs - 1500) / 8000 - Math.max(0, tokens - 1200) / 6000));

  const hasFiller = FILLER_PATTERNS.some((re) => re.test(fullVisibleText));
  const vConciseness = hasFiller ? 0.5 : 1.0;
  const externalPedagogy =
    typeof turn.pedagogyScore === "number" && Number.isFinite(turn.pedagogyScore)
      ? Math.max(0, Math.min(1, turn.pedagogyScore))
      : 0.75;

  const tier1Score =
    0.28 * vSpeechClean +
    0.28 * vMathCheck +
    0.20 * vSyncAndDensity +
    0.14 * variantNoveltyScore +
    0.10 * vEfficiency;
  const tier2Score = 0.4 * vConciseness + 0.6 * externalPedagogy;

  const hardFailed = tier0Violations.length > 0;
  const compositeReward = hardFailed ? Number.NEGATIVE_INFINITY : Number((0.68 * tier1Score + 0.32 * tier2Score).toFixed(4));

  return {
    ok: !hardFailed,
    hardFailed,
    tier0Violations,
    warnings,
    components: {
      vSpeechClean: Number(vSpeechClean.toFixed(4)),
      vMathCheck: Number(vMathCheck.toFixed(4)),
      vSyncAndDensity: Number(vSyncAndDensity.toFixed(4)),
      variantNoveltyScore: Number(variantNoveltyScore.toFixed(4)),
      vEfficiency: Number(vEfficiency.toFixed(4)),
      vConciseness,
      tier1Score: Number(tier1Score.toFixed(4)),
      tier2Score: Number(tier2Score.toFixed(4)),
    },
    compositeReward,
  };
}
