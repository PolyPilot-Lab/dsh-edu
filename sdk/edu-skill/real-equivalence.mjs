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
