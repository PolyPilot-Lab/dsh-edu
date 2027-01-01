// Shared by the skill and the lecture auditor. The skill ships as a single
// script, so this module must stay self-contained (see sync.mjs).
const polynomialLimit = Symbol("polynomial limit");
const maxDegree = 12;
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

function asPolynomial(node) {
  const type = node.type ?? node.kind;
  if (type === "num") {
    // Keep the input digits. Number() alone can erase the only differing term.
    const [mantissa, power = "0"] = node.raw.split(/[eE]/);
    const exp = Number(power) - (mantissa.split(".")[1]?.length ?? 0);
    if (Math.abs(exp) > 200 || mantissa.length > 512) throw polynomialLimit;
    const n = BigInt(mantissa.replace(".", ""));
    return exp < 0 ? polynomial([n], 10n ** BigInt(-exp)) : polynomial([n * 10n ** BigInt(exp)]);
  }
  if (type === "var") return polynomial([0n, 1n]);
  if (type === "neg" || type === "pct") {
    const a = asPolynomial(node.arg);
    if (!a) return null;
    return polynomial(a.nums, a.den * (type === "neg" ? -1n : 100n));
  }
  if (type !== "bin") return null;
  const a = asPolynomial(node.left);
  const b = asPolynomial(node.right);
  if (!a || !b) return null;
  switch (node.op) {
    case "-":
    case "+": {
      const sign = node.op === "+" ? 1n : -1n;
      const out = Array.from({ length: Math.max(a.nums.length, b.nums.length) }, (_, i) =>
        (a.nums[i] ?? 0n) * b.den + sign * (b.nums[i] ?? 0n) * a.den);
      return polynomial(out, a.den * b.den);
    }
    case "*": return product(a, b);
    case "/":
      if (b.nums.length !== 1) return null; // Keep variable poles in the original tree.
      return polynomial(a.nums.map(n => n * b.den), a.den * b.nums[0]);
    case "^": {
      if (b.nums.length > 1 || b.den !== 1n || b.nums[0] < 0n) return null;
      const exp = b.nums[0] ?? 0n;
      if (exp > 64n) throw polynomialLimit;
      let result = polynomial([1n]);
      for (let i = 0; i < exp; i++) result = product(result, a);
      return result;
    }
    default: return null;
  }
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

// Only an exact zero on the opposite side lets us replace sqrt(P) by P
// without squaring an equation or admitting extraneous solutions.
function zeroOperand({ left, right }) {
  if (right.value === 0 && asPolynomial(right)?.nums.length === 0) return left;
  if (left.value === 0 && asPolynomial(left)?.nums.length === 0) return right;
  return null;
}

// Polynomial numerator factors can introduce roots arbitrarily far outside
// the samples. Agreement alone proves nothing about the remaining factors.
function polynomialFactors(node) {
  if (node.op === "*") return product(polynomialFactors(node.left), polynomialFactors(node.right));
  if (node.op === "/") return polynomialFactors(node.left);
  if ((node.type ?? node.kind) === "neg") return polynomialFactors(node.arg);
  return asPolynomial(node) ?? polynomial([1n]);
}

// undefined means outside the polynomial grammar. A budget exhaustion instead
// returns an explicit undecided result and cannot fall back to a numeric pass.
export function comparePolynomials(left, right, equation) {
  try {
    const lhs = equation ? zeroOperand(left) : null;
    const rhs = equation ? zeroOperand(right) : null;
    const a = asPolynomial(lhs?.name === "sqrt" ? lhs.arg : left);
    const b = asPolynomial(rhs?.name === "sqrt" ? rhs.arg : right);
    if (!a || !b) {
      if (!a && !b && lhs && rhs && !sameRealRoots(polynomialFactors(lhs).nums, polynomialFactors(rhs).nums)) {
        return { ok: true, equivalent: null, reason: "unresolved_equation_factors" };
      }
      return undefined;
    }
    if (equation && a.nums.length === 1 && b.nums.length === 1) {
      return { ok: true, equivalent: false, reason: "equation_false_constants" };
    }
    const same = a.den === b.den && a.nums.length === b.nums.length && a.nums.every((n, i) => n === b.nums[i]);
    const equivalent = same || (equation && sameRealRoots(a.nums, b.nums));
    return { ok: true, equivalent, reason: equation ? "real_root_sets" : "polynomial_coefficients" };
  } catch (err) {
    if (err !== polynomialLimit) throw err;
    return { ok: true, equivalent: null, reason: "polynomial_limit" };
  }
}

// Mirrors edu_math_boundaries.dart. Ordinary sample points deliberately avoid
// singularities and cannot on their own confirm a cancellation or branch change.
function domainGuards(root, evaluate) {
  const guards = new Map();
  const constants = Object.create(null);
  function guard(kind, operand) {
    if (Number.isFinite(evaluate(operand, constants))) return;
    if (kind === "pole" && (operand.name === "cos" || operand.name === "sin") && operand.arg) {
      return guard(operand.name, operand.arg);
    }
    if ((operand.type ?? operand.kind) === "bin") {
      const { left, right, op } = operand;
      const r = evaluate(right, constants);
      if (op === "^") {
        if (kind === "pole" && r > 0) return guard("pole", left);
        if (kind === "sqrt" && r === 2) return guard("abs", left);
      }
      if (op === "*" && kind === "pole") {
        guard(kind, left);
        return guard(kind, right);
      }
      if (op === "*" && kind === "positive") {
        if (r > 0) return guard(kind, left);
        if (evaluate(left, constants) > 0) return guard(kind, right);
      }
    }
    const key = JSON.stringify(operand, (key, value) => key === "raw" ? undefined : value);
    guards.set(kind + ":" + key, operand);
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
    if (err !== polynomialLimit) throw err;
    return true;
  }
}

export function checkBoundaries(expected, actual, vars, equation, evaluate, refRatio) {
  if (equation && (unstableConstant(expected, evaluate) || unstableConstant(actual, evaluate))) {
    return { ok: true, equivalent: null, reason: "equation_constant_cancellation" };
  }
  const reference = domainGuards(expected, evaluate);
  const answer = domainGuards(actual, evaluate);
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
  return uncertain ? { ok: true, equivalent: null, reason: "unresolved_domain_or_branch" } : null;
}
