// Pure-Dart math expression parser, symbolic/numeric calculus engine, and local
// algebraic equivalence verifier for DSH-EDU.
//
// Zero external dependencies (dart:math only, zero lib/ui/ or Flutter imports)
// so it obeys test/arch/import_direction_test.dart and runs identically in
// headless tests, isolates, and whiteboard labs.

import 'dart:math' as math;

part 'edu_math_boundaries.dart';
part 'edu_math_equation.dart';
part 'edu_math_polynomial.dart';

// ---------------------------------------------------------------------------
// Public API: Top-level convenience
// ---------------------------------------------------------------------------

/// Evaluates a Taylor polynomial $\sum_{k=0}^{n} c_k (x - \text{center})^k$
/// using Horner's method.
double evalTaylor(double x, double center, List<double> coeffs) => EduMathExpr.evalTaylor(x, center, coeffs);

// ---------------------------------------------------------------------------
// Public API: Exact arbitrary-precision rational numbers
// ---------------------------------------------------------------------------

/// Exact rational number backed by [BigInt], always normalized in lowest terms
/// with a strictly positive [denominator].
final class ExactRational implements Comparable<ExactRational> {
  ExactRational._(this.numerator, this.denominator);

  /// Constructs a reduced [ExactRational]. Throws [ArgumentError] if
  /// [denominator] is zero.
  factory ExactRational(BigInt numerator, BigInt denominator) {
    if (denominator == BigInt.zero) {
      throw ArgumentError.value(denominator, 'denominator', 'Denominator must not be zero');
    }
    if (numerator == BigInt.zero) {
      return ExactRational._(BigInt.zero, BigInt.one);
    }
    var n = numerator;
    var d = denominator;
    if (d.isNegative) {
      n = -n;
      d = -d;
    }
    final g = n.abs().gcd(d);
    return ExactRational._(n ~/ g, d ~/ g);
  }

  /// Constructs an [ExactRational] from an integer.
  factory ExactRational.fromInt(int value) => ExactRational._(BigInt.from(value), BigInt.one);

  static final ExactRational zero = ExactRational._(BigInt.zero, BigInt.one);
  static final ExactRational one = ExactRational._(BigInt.one, BigInt.one);
  static final BigInt _hundred = BigInt.from(100);

  /// Reduced numerator (carries the sign; zero iff the value is zero).
  final BigInt numerator;

  /// Reduced denominator (always strictly positive; `1` when [numerator] is 0).
  final BigInt denominator;

  bool get isZero => numerator == BigInt.zero;
  bool get isInteger => denominator == BigInt.one;
  bool get isNegative => numerator.isNegative;

  /// Parses an exact integer, decimal, simple fraction (`12/32`, `\frac{12}{32}`),
  /// or percentage (`37.5%`) into a canonical [ExactRational].
  ///
  /// Never throws; returns `null` for non-rational, malformed, or oversized inputs.
  static ExactRational? tryParse(String raw) {
    if (raw.isEmpty || raw.length > EduMathExpr.maxInputLength) return null;
    final cleaned = _normalizeScalarText(raw);
    if (cleaned == null || cleaned.isEmpty) return null;
    return _parseRationalExpr(cleaned, depth: 0);
  }

  static ExactRational? _parseRationalExpr(String s, {required int depth}) {
    if (depth > 8 || s.isEmpty) return null;
    var text = s.trim();
    if (text.isEmpty) return null;

    // Strip redundant outer balanced parentheses.
    while (text.length >= 2 && text.startsWith('(') && text.endsWith(')') && _wrapsEntire(text, '(', ')')) {
      text = text.substring(1, text.length - 1).trim();
    }
    if (text.isEmpty) return null;

    // Leading unary sign.
    var negative = false;
    while (text.startsWith('+') || text.startsWith('-')) {
      if (text.startsWith('-')) negative = !negative;
      text = text.substring(1).trim();
      while (text.length >= 2 && text.startsWith('(') && text.endsWith(')') && _wrapsEntire(text, '(', ')')) {
        text = text.substring(1, text.length - 1).trim();
      }
    }
    if (text.isEmpty) return null;

    // Trailing percentage (single `%` only).
    var isPercent = false;
    if (text.endsWith('%')) {
      isPercent = true;
      text = text.substring(0, text.length - 1).trim();
      if (text.isEmpty || text.endsWith('%')) return null;
      while (text.length >= 2 && text.startsWith('(') && text.endsWith(')') && _wrapsEntire(text, '(', ')')) {
        text = text.substring(1, text.length - 1).trim();
      }
      if (text.isEmpty) return null;
    }

    ExactRational? base;

    // LaTeX fraction: \frac{a}{b}, \dfrac{a}{b}, \tfrac{a}{b}, \cfrac{a}{b}.
    final latexFrac = _splitLatexFrac(text);
    if (latexFrac != null) {
      final numR = _parseRationalExpr(latexFrac.$1, depth: depth + 1);
      final denR = _parseRationalExpr(latexFrac.$2, depth: depth + 1);
      if (numR == null || denR == null || denR.isZero) return null;
      base = numR.tryDivide(denR);
    } else {
      // Single top-level `/` fraction.
      final slashIdx = _findSingleTopLevelSlash(text);
      if (slashIdx == -2) return null; // Multiple top-level slashes (ambiguous).
      if (slashIdx >= 0) {
        final left = text.substring(0, slashIdx).trim();
        final right = text.substring(slashIdx + 1).trim();
        if (left.isEmpty || right.isEmpty) return null;
        final numR = _parseSimpleDecimal(left);
        final denR = _parseSimpleDecimal(right);
        if (numR == null || denR == null || denR.isZero) return null;
        base = numR.tryDivide(denR);
      } else {
        base = _parseSimpleDecimal(text);
      }
    }

    if (base == null) return null;
    if (isPercent) {
      base = ExactRational(base.numerator, base.denominator * _hundred);
    }
    return negative ? -base : base;
  }

  /// Parses an optionally signed, optionally parenthesized integer or decimal.
  static ExactRational? _parseSimpleDecimal(String raw) {
    var text = raw.trim();
    while (text.length >= 2 && text.startsWith('(') && text.endsWith(')') && _wrapsEntire(text, '(', ')')) {
      text = text.substring(1, text.length - 1).trim();
    }
    if (text.isEmpty) return null;

    var negative = false;
    if (text.startsWith('+')) {
      text = text.substring(1).trim();
    } else if (text.startsWith('-')) {
      negative = true;
      text = text.substring(1).trim();
    }
    if (text.isEmpty) return null;

    final dotIdx = text.indexOf('.');
    if (dotIdx < 0) {
      if (!_isAllAsciiDigits(text)) return null;
      final n = BigInt.tryParse(text);
      if (n == null) return null;
      return ExactRational(negative ? -n : n, BigInt.one);
    }

    // Must contain only one decimal point and at least one digit after it.
    if (text.indexOf('.', dotIdx + 1) >= 0) return null;
    final intPart = text.substring(0, dotIdx);
    final fracPart = text.substring(dotIdx + 1);
    if (fracPart.isEmpty) return null;
    if (intPart.isNotEmpty && !_isAllAsciiDigits(intPart)) return null;
    if (!_isAllAsciiDigits(fracPart)) return null;

    final combined = BigInt.tryParse('$intPart$fracPart');
    if (combined == null) return null;
    final denom = BigInt.from(10).pow(fracPart.length);
    return ExactRational(negative ? -combined : combined, denom);
  }

  static (String, String)? _splitLatexFrac(String text) {
    const prefixes = <String>[r'\frac', r'\dfrac', r'\tfrac', r'\cfrac'];
    String? rest;
    for (final p in prefixes) {
      if (text.startsWith(p)) {
        final after = text.substring(p.length);
        if (after.isEmpty || _isAsciiLetter(after.codeUnitAt(0))) continue;
        rest = after.trimLeft();
        break;
      }
    }
    if (rest == null) return null;
    final first = _extractBracedGroup(rest);
    if (first == null) return null;
    final secondRest = first.$2.trimLeft();
    final second = _extractBracedGroup(secondRest);
    if (second == null || second.$2.trim().isNotEmpty) return null;
    return (first.$1, second.$1);
  }

  static (String, String)? _extractBracedGroup(String s) {
    if (!s.startsWith('{')) return null;
    var depth = 0;
    for (var i = 0; i < s.length; i++) {
      final ch = s.codeUnitAt(i);
      if (ch == 0x7B /* { */ ) {
        depth++;
      } else if (ch == 0x7D /* } */ ) {
        depth--;
        if (depth == 0) {
          return (s.substring(1, i), s.substring(i + 1));
        }
      }
    }
    return null;
  }

  /// Returns the index of the single top-level `/`, `-1` if none, or `-2` if
  /// multiple top-level `/` appear.
  static int _findSingleTopLevelSlash(String s) {
    var parenDepth = 0;
    var braceDepth = 0;
    var found = -1;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x28 /* ( */ ) {
        parenDepth++;
      } else if (c == 0x29 /* ) */ ) {
        parenDepth--;
        if (parenDepth < 0) return -2;
      } else if (c == 0x7B /* { */ ) {
        braceDepth++;
      } else if (c == 0x7D /* } */ ) {
        braceDepth--;
        if (braceDepth < 0) return -2;
      } else if (c == 0x2F /* / */ && parenDepth == 0 && braceDepth == 0) {
        if (found >= 0) return -2;
        found = i;
      }
    }
    return (parenDepth == 0 && braceDepth == 0) ? found : -2;
  }

  static bool _wrapsEntire(String s, String open, String close) {
    if (!s.startsWith(open) || !s.endsWith(close)) return false;
    final openCode = open.codeUnitAt(0);
    final closeCode = close.codeUnitAt(0);
    var depth = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c == openCode) {
        depth++;
      } else if (c == closeCode) {
        depth--;
        if (depth == 0 && i < s.length - 1) return false;
      }
    }
    return depth == 0;
  }

  ExactRational operator -() => ExactRational._(-numerator, denominator);

  ExactRational operator +(ExactRational other) =>
      ExactRational(numerator * other.denominator + other.numerator * denominator, denominator * other.denominator);

  ExactRational operator -(ExactRational other) =>
      ExactRational(numerator * other.denominator - other.numerator * denominator, denominator * other.denominator);

  ExactRational operator *(ExactRational other) =>
      ExactRational(numerator * other.numerator, denominator * other.denominator);

  /// Returns `this / other`, or `null` when [other] is zero.
  ExactRational? tryDivide(ExactRational other) {
    if (other.isZero) return null;
    return ExactRational(numerator * other.denominator, denominator * other.numerator);
  }

  /// Raises this rational to an integer power, returning `null` if zero is
  /// raised to a negative power.
  ExactRational? tryPowInt(int exponent) {
    if (exponent == 0) return ExactRational.one;
    if (exponent > 0) {
      return ExactRational._(numerator.pow(exponent), denominator.pow(exponent));
    }
    if (isZero) return null;
    final p = -exponent;
    return ExactRational(denominator.pow(p), numerator.pow(p));
  }

  /// Converts to IEEE-754 double, scaling huge bit-lengths cleanly to avoid
  /// spurious `Infinity / Infinity` NaNs.
  double toDouble() {
    if (isZero) return 0.0;
    final maxBits = math.max(numerator.bitLength, denominator.bitLength);
    if (maxBits > 1000) {
      final shift = maxBits - 1000;
      return (numerator >> shift).toDouble() / (denominator >> shift).toDouble();
    }
    return numerator.toDouble() / denominator.toDouble();
  }

  @override
  int compareTo(ExactRational other) => (numerator * other.denominator).compareTo(other.numerator * denominator);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ExactRational && numerator == other.numerator && denominator == other.denominator);

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => denominator == BigInt.one ? numerator.toString() : '$numerator/$denominator';
}

// ---------------------------------------------------------------------------
// Public API: Parsed math expression & calculus engine
// ---------------------------------------------------------------------------

/// Immutable parsed AST of an undergraduate math expression with evaluation,
/// differentiation, Taylor expansion, and numerical integration.
final class EduMathExpr {
  EduMathExpr._(
    this._root, {
    required this.source,
    required Set<String> variables,
    required this.nodeCount,
    required this.depth,
  }) : variables = Set<String>.unmodifiable(variables);

  /// Maximum allowed raw input length (DoS guard).
  static const int maxInputLength = 512;

  /// Maximum allowed AST nesting depth (stack-overflow guard).
  static const int maxAstDepth = 40;

  /// Maximum allowed AST node count (memory/CPU DoS guard).
  static const int maxAstNodes = 256;

  /// Original trimmed source string.
  final String source;

  /// Free variable names referenced in this expression (constants `pi` and `e`
  /// are excluded).
  final Set<String> variables;

  /// Total number of nodes in the parsed AST.
  final int nodeCount;

  /// Maximum depth of the parsed AST.
  final int depth;

  final _AstNode _root;

  /// Parses [input] into an [EduMathExpr], or returns `null` if the input is
  /// empty, malformed, ambiguous, contains an equation (`=`), or exceeds
  /// safety limits. Never throws.
  static EduMathExpr? parse(String input) {
    if (input.isEmpty || input.length > maxInputLength) return null;
    final stripped = _stripOuterMathDelimiters(input.trim());
    if (stripped.isEmpty || stripped.length > maxInputLength) return null;

    final tokens = _tokenize(stripped);
    if (tokens == null || tokens.isEmpty) return null;

    final parser = _Parser(tokens);
    final root = parser.parseExpression();
    if (root == null) return null;

    final vars = <String>{};
    final stats = _collectStats(root, vars);
    if (stats.depth > maxAstDepth || stats.nodes > maxAstNodes) return null;

    return EduMathExpr._(root, source: stripped, variables: vars, nodeCount: stats.nodes, depth: stats.depth);
  }

  /// Evaluates the expression with the given variable bindings.
  ///
  /// Returns `null` if any required variable is missing or non-finite, or if
  /// evaluation produces `NaN`, infinity, or an out-of-domain operation.
  double? eval([Map<String, double> vars = const {}]) {
    final v = _evalNode(_root, vars);
    if (v == null || !v.isFinite) return null;
    return v == 0.0 ? 0.0 : v;
  }

  /// Convenience single-variable evaluation at [x].
  double? evalAt(double x, {String variable = 'x', Map<String, double> extraVars = const {}}) {
    if (!x.isFinite) return null;
    if (extraVars.isEmpty) return eval(<String, double>{variable: x});
    return eval(<String, double>{...extraVars, variable: x});
  }

  /// Attempts exact [ExactRational] evaluation when this expression contains no
  /// variables, transcendental constants/functions, or oversized intermediates.
  ExactRational? tryEvalExactRational() {
    if (variables.isNotEmpty) return null;
    return _evalExactNode(_root);
  }

  /// Computes the first derivative $f'(x)$ with respect to [variable].
  ///
  /// Uses exact forward-mode Taylor-jet automatic differentiation (~1e-15
  /// accuracy) and falls back to guarded 5-point central stencil Richardson
  /// extrapolation (~1e-12 accuracy) on edge points where piecewise expressions
  /// remain smooth. Returns `null` when undefined or non-differentiable.
  double? derivativeAt(double x, {String variable = 'x', Map<String, double> extraVars = const {}}) {
    if (!x.isFinite) return null;
    final jet = _evalJet(_root, variable, x, extraVars, 1);
    if (jet != null && jet[1].isFinite) {
      return jet[1] == 0.0 ? 0.0 : jet[1];
    }
    // Only fall back to numeric stencil when the point itself is in-domain.
    if (evalAt(x, variable: variable, extraVars: extraVars) == null) return null;
    return _guardedNumericDerivativeAt(x, variable: variable, extraVars: extraVars);
  }

  /// Computes the first derivative $f'(x)$ using a 5-point central finite
  /// difference stencil with one step of Richardson extrapolation (~1e-11
  /// accuracy on smooth functions).
  double? numericDerivativeAt(double x, {String variable = 'x', Map<String, double> extraVars = const {}}) {
    if (!x.isFinite) return null;
    if (evalAt(x, variable: variable, extraVars: extraVars) == null) return null;
    return _numericFivePointRichardson(x, variable: variable, extraVars: extraVars);
  }

  /// Computes the [order]-th derivative $f^{(n)}(x)$ with respect to [variable].
  ///
  /// Supports `0 <= order <= 12` (including Taylor orders up to 6 and beyond)
  /// with exact truncated Taylor-jet propagation to avoid finite-difference
  /// catastrophic cancellation.
  double? nthDerivativeAt(double x, int order, {String variable = 'x', Map<String, double> extraVars = const {}}) {
    if (!x.isFinite || order < 0 || order > 12) return null;
    if (order == 0) return evalAt(x, variable: variable, extraVars: extraVars);
    if (order == 1) return derivativeAt(x, variable: variable, extraVars: extraVars);

    final jet = _evalJet(_root, variable, x, extraVars, order);
    if (jet == null) return null;
    final raw = jet[order] * _factorial(order);
    if (!raw.isFinite) return null;
    return raw == 0.0 ? 0.0 : raw;
  }

  /// Computes Taylor series coefficients $[c_0, c_1, \dots, c_{\text{maxOrder}}]$
  /// around [center] such that $f(x) \approx \sum_{k=0}^{\text{maxOrder}} c_k (x - \text{center})^k$,
  /// where $c_k = f^{(k)}(\text{center}) / k!$.
  ///
  /// Supports `0 <= maxOrder <= 16`. Returns `null` if undefined at [center].
  List<double>? taylorCoefficients(
    double center,
    int maxOrder, {
    String variable = 'x',
    Map<String, double> extraVars = const {},
  }) {
    if (!center.isFinite || maxOrder < 0 || maxOrder > 16) return null;
    final jet = _evalJet(_root, variable, center, extraVars, maxOrder);
    if (jet == null) return null;
    final result = List<double>.filled(maxOrder + 1, 0.0);
    for (var i = 0; i <= maxOrder; i++) {
      final c = jet[i];
      if (!c.isFinite) return null;
      result[i] = c == 0.0 ? 0.0 : c;
    }
    return result;
  }

  /// Evaluates a Taylor polynomial $\sum_{k=0}^{n} c_k (x - \text{center})^k$
  /// via Horner's method.
  static double evalTaylor(double x, double center, List<double> coeffs) {
    if (coeffs.isEmpty) return 0.0;
    final dx = x - center;
    var acc = 0.0;
    for (var i = coeffs.length - 1; i >= 0; i--) {
      acc = acc * dx + coeffs[i];
    }
    return acc == 0.0 ? 0.0 : acc;
  }

  /// Approximates the definite integral $\int_{\text{lower}}^{\text{upper}} f(x)\,dx$
  /// using Composite Simpson's rule with [subdivisions] panels (rounded up to
  /// an even integer in `[2, 10000]`).
  ///
  /// Returns `null` if any evaluation point is undefined or non-finite.
  double? definiteIntegral(
    double lower,
    double upper, {
    int subdivisions = 64,
    String variable = 'x',
    Map<String, double> extraVars = const {},
  }) {
    if (!lower.isFinite || !upper.isFinite || subdivisions <= 0 || subdivisions > 10000) {
      return null;
    }
    if (lower == upper) {
      return evalAt(lower, variable: variable, extraVars: extraVars) == null ? null : 0.0;
    }

    var n = subdivisions < 2 ? 2 : subdivisions;
    if (n.isOdd) n += 1;

    final h = (upper - lower) / n;
    final fa = evalAt(lower, variable: variable, extraVars: extraVars);
    final fb = evalAt(upper, variable: variable, extraVars: extraVars);
    if (fa == null || fb == null) return null;

    var sumOdd = 0.0;
    var sumEven = 0.0;
    for (var i = 1; i < n; i++) {
      final y = evalAt(lower + i * h, variable: variable, extraVars: extraVars);
      if (y == null) return null;
      if (i.isOdd) {
        sumOdd += y;
      } else {
        sumEven += y;
      }
    }

    final total = (h / 3.0) * (fa + fb + 4.0 * sumOdd + 2.0 * sumEven);
    if (!total.isFinite) return null;
    return total == 0.0 ? 0.0 : total;
  }

  /// Computes a Riemann sum over `[lower, upper]` with [divisions] uniform
  /// subintervals using [mode] (`'left'`, `'midpoint'`, or `'right'`).
  double? riemannSum(
    double lower,
    double upper,
    int divisions, {
    String mode = 'midpoint',
    String variable = 'x',
    Map<String, double> extraVars = const {},
  }) {
    if (!lower.isFinite || !upper.isFinite || divisions <= 0 || divisions > 100000) {
      return null;
    }
    final offset = switch (mode.trim().toLowerCase()) {
      'left' => 0.0,
      'midpoint' || 'mid' => 0.5,
      'right' => 1.0,
      _ => null,
    };
    if (offset == null) return null;

    final dx = (upper - lower) / divisions;
    var sum = 0.0;
    for (var i = 0; i < divisions; i++) {
      final y = evalAt(lower + (i + offset) * dx, variable: variable, extraVars: extraVars);
      if (y == null) return null;
      sum += y * dx;
    }
    if (!sum.isFinite) return null;
    return sum == 0.0 ? 0.0 : sum;
  }

  double? _numericFivePointRichardson(double x, {required String variable, required Map<String, double> extraVars}) {
    double? f(double t) => evalAt(t, variable: variable, extraVars: extraVars);

    double? stencil5(double h) {
      final fm2 = f(x - 2 * h);
      final fm1 = f(x - h);
      final fp1 = f(x + h);
      final fp2 = f(x + 2 * h);
      if (fm2 == null || fm1 == null || fp1 == null || fp2 == null) return null;
      final d = (fm2 - 8.0 * fm1 + 8.0 * fp1 - fp2) / (12.0 * h);
      return d.isFinite ? d : null;
    }

    final scale = math.max(1.0, x.abs());
    var h = 2e-3 * scale;
    for (var attempt = 0; attempt < 10; attempt++) {
      final d1 = stencil5(h);
      final d2 = stencil5(h * 0.5);
      if (d1 != null && d2 != null) {
        final rich = (16.0 * d2 - d1) / 15.0;
        if (rich.isFinite) return rich == 0.0 ? 0.0 : rich;
      }
      h *= 0.5;
      if (h < 1e-7 * scale) break;
    }
    return null;
  }

  /// Guarded numeric derivative that rejects non-differentiable corners (such
  /// as `|x|` at `x = 0`) by comparing Richardson-extrapolated left and right
  /// one-sided derivatives.
  double? _guardedNumericDerivativeAt(double x, {required String variable, required Map<String, double> extraVars}) {
    final fx = evalAt(x, variable: variable, extraVars: extraVars);
    if (fx == null) return null;
    final scale = math.max(1.0, x.abs());
    final h = 1e-5 * scale;
    final h2 = 0.5 * h;
    final fl1 = evalAt(x - h, variable: variable, extraVars: extraVars);
    final fl2 = evalAt(x - h2, variable: variable, extraVars: extraVars);
    final fr1 = evalAt(x + h, variable: variable, extraVars: extraVars);
    final fr2 = evalAt(x + h2, variable: variable, extraVars: extraVars);
    if (fl1 == null || fl2 == null || fr1 == null || fr2 == null) return null;

    final dLeft = 2.0 * ((fx - fl2) / h2) - ((fx - fl1) / h);
    final dRight = 2.0 * ((fr2 - fx) / h2) - ((fr1 - fx) / h);
    if (!dLeft.isFinite || !dRight.isFinite) return null;
    final slopeScale = math.max(1.0, math.max(dLeft.abs(), dRight.abs()));
    if ((dLeft - dRight).abs() > 1e-4 * slopeScale) return null;
    final avg = 0.5 * (dLeft + dRight);
    return avg == 0.0 ? 0.0 : avg;
  }

  static double _factorial(int n) {
    var acc = 1.0;
    for (var i = 2; i <= n; i++) {
      acc *= i;
    }
    return acc;
  }

  @override
  String toString() => 'EduMathExpr($source)';
}

// ---------------------------------------------------------------------------
// Public API: Local Algebraic Equivalence Verifier
// ---------------------------------------------------------------------------

/// Result of [EduMathVerifier.checkEquivalence].
final class EduMathCheckResult {
  const EduMathCheckResult({required this.equivalent, required this.reason, this.exactRational = false});

  /// `true` when verified equivalent, `false` when verified non-equivalent, or
  /// `null` when unparseable / undecidable.
  final bool? equivalent;

  /// Human-readable explanation of how the verdict was determined.
  final String reason;

  /// Whether the decision was made via exact [ExactRational] arithmetic.
  final bool exactRational;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EduMathCheckResult &&
          equivalent == other.equivalent &&
          reason == other.reason &&
          exactRational == other.exactRational);

  @override
  int get hashCode => Object.hash(equivalent, reason, exactRational);

  @override
  String toString() => 'EduMathCheckResult(equivalent: $equivalent, exactRational: $exactRational, reason: $reason)';
}

/// Zero-LLM local verifier for exact rational equality, algebraic expression
/// equivalence, and equation equivalence.
abstract final class EduMathVerifier {
  static const double defaultTolerance = 1e-7;

  /// 17 deterministic non-special sample values covering `(-1, 0)`, `(0, 1)`,
  /// `(-5, -1)`, and `(1, 6)` while avoiding integers, halves, and multiples of
  /// $\pi/4$.
  static const List<double> _sampleSeeds = <double>[
    0.13729,
    -0.19483,
    0.31847,
    -0.42719,
    0.58391,
    -0.67123,
    0.84267,
    -0.91357,
    1.23719,
    -1.38491,
    1.79243,
    -2.14837,
    2.61729,
    -2.93147,
    3.47183,
    -4.18293,
    5.29417,
  ];

  static const int _minValidSamples = 4;

  /// Checks whether [expected] and [actual] are mathematically equivalent.
  ///
  /// 1. Tries direct exact rational comparison (`12/32 == 3/8 == 0.375 == 37.5%`).
  /// 2. Compares univariate rational-coefficient polynomials exactly. For
  ///    equations, compares the real roots of each `lhs - rhs`, ignoring multiplicity.
  /// 3. For other inputs, uses domain guards and numerical probes with
  ///    combined relative+absolute tolerance [tolerance]. Equations also
  ///    require a proof before numerical agreement can earn credit.
  ///
  /// Never throws; returns `equivalent: null` whenever an input is unparseable,
  /// ambiguous, or undecidable.
  static EduMathCheckResult checkEquivalence(String expected, String actual, {double tolerance = defaultTolerance}) {
    if (expected.trim().isEmpty || actual.trim().isEmpty) {
      return const EduMathCheckResult(equivalent: null, reason: 'empty input');
    }
    if (expected.length > EduMathExpr.maxInputLength || actual.length > EduMathExpr.maxInputLength) {
      return const EduMathCheckResult(equivalent: null, reason: 'input exceeds max length');
    }

    // 1. Direct exact rational match (zero floating-point drift).
    final rExp = ExactRational.tryParse(expected);
    final rAct = ExactRational.tryParse(actual);
    if (rExp != null && rAct != null) {
      final eq = rExp == rAct;
      return EduMathCheckResult(
        equivalent: eq,
        reason: eq ? 'exact rational match ($rExp)' : 'exact rational mismatch ($rExp != $rAct)',
        exactRational: true,
      );
    }

    // Normalize delimiters and full-width `＝` so equation detection works cleanly.
    final normExp = _normalizeEqualsSign(_stripOuterMathDelimiters(expected.trim()));
    final normAct = _normalizeEqualsSign(_stripOuterMathDelimiters(actual.trim()));

    final eqCountExp = _countChar(normExp, 0x3D /* = */);
    final eqCountAct = _countChar(normAct, 0x3D /* = */);

    if (eqCountExp > 1 || eqCountAct > 1) {
      return const EduMathCheckResult(equivalent: null, reason: 'multiple equals signs are undecidable');
    }
    if ((eqCountExp == 1) != (eqCountAct == 1)) {
      return const EduMathCheckResult(equivalent: null, reason: 'equation vs expression format mismatch');
    }

    // 2. Equation equivalence (`lhs = rhs`).
    if (eqCountExp == 1 && eqCountAct == 1) {
      return _checkEquations(normExp, normAct, tolerance);
    }

    // 3. Expression equivalence.
    final exprExp = EduMathExpr.parse(normExp);
    final exprAct = EduMathExpr.parse(normAct);
    if (exprExp == null || exprAct == null) {
      return const EduMathCheckResult(equivalent: null, reason: 'unparseable expression');
    }

    // Variable-free expressions: try exact rational AST evaluation first.
    if (exprExp.variables.isEmpty && exprAct.variables.isEmpty) {
      final expOverflow = _ExactOverflowFlag();
      final actOverflow = _ExactOverflowFlag();
      final er = _evalExactNode(exprExp._root, expOverflow);
      final ar = _evalExactNode(exprAct._root, actOverflow);
      if (er != null && ar != null) {
        final eq = er == ar;
        return EduMathCheckResult(
          equivalent: eq,
          reason: eq ? 'exact rational expression match ($er)' : 'exact rational expression mismatch ($er != $ar)',
          exactRational: true,
        );
      }
      if (expOverflow.overflowed || actOverflow.overflowed) {
        return const EduMathCheckResult(equivalent: null, reason: 'exact rational precision cap exceeded');
      }
      final ev = exprExp.eval();
      final av = exprAct.eval();
      if (ev == null || av == null || _domainGuards(exprExp._root) == null || _domainGuards(exprAct._root) == null) {
        return const EduMathCheckResult(equivalent: null, reason: 'undefined or unproven constant expression');
      }
      final eq = _nearlyEqual(ev, av, tolerance);
      if (eq && normExp != normAct) {
        final evidence = _checkExpression(exprExp._root, exprAct._root, const []);
        if (evidence != null) return evidence;
      }
      return EduMathCheckResult(equivalent: eq, reason: eq ? 'numeric constant match' : 'numeric constant mismatch');
    }

    // Multi-point deterministic sampling across union of variables.
    final vars = <String>{...exprExp.variables, ...exprAct.variables}.toList()..sort();
    if (vars.length == 1) {
      final exact = _checkPolynomials(exprExp._root, exprAct._root);
      if (exact != null) return exact;
    }
    final hasPow = _containsPow(exprExp._root) || _containsPow(exprAct._root);
    var bothValid = 0;
    var oneValidOnly = 0;
    var anyOverflowed = false;
    var anyUnderflowed = false;
    var allValidNearZero = true;

    for (var i = 0; i < _sampleSeeds.length; i++) {
      final point = _samplePoint(vars, i);
      final expTracker = _EvalTracker();
      final actTracker = _EvalTracker();
      final ev = _evalNodeTracked(exprExp._root, point, expTracker);
      final av = _evalNodeTracked(exprAct._root, point, actTracker);
      if (expTracker.overflowed || actTracker.overflowed) anyOverflowed = true;
      if (expTracker.underflowed || actTracker.underflowed) anyUnderflowed = true;
      if (ev != null && av != null) {
        bothValid++;
        if (ev.abs() > tolerance || av.abs() > tolerance) {
          allValidNearZero = false;
        }
        if (!_nearlyEqual(ev, av, tolerance)) {
          return const EduMathCheckResult(equivalent: false, reason: 'expression values differ at sample point');
        }
      } else if ((ev == null) != (av == null)) {
        oneValidOnly++;
      }
    }

    if (bothValid < _minValidSamples) {
      return const EduMathCheckResult(equivalent: null, reason: 'insufficient valid domain sample points');
    }
    if (oneValidOnly > 0) {
      return const EduMathCheckResult(equivalent: null, reason: 'domain mismatch across real sample points');
    }
    if (allValidNearZero && (anyOverflowed || (hasPow && anyUnderflowed))) {
      return const EduMathCheckResult(
        equivalent: null,
        reason: 'overflow or power underflow makes equivalence undecidable',
      );
    }

    final evidence =
        _checkBoundaries(exprExp._root, exprAct._root, vars, tolerance) ??
        (normExp == normAct ? null : _checkExpression(exprExp._root, exprAct._root, vars));
    if (evidence != null) return evidence;
    return EduMathCheckResult(
      equivalent: true,
      reason: 'matched across $bothValid/${_sampleSeeds.length} deterministic sample points',
    );
  }

  static EduMathCheckResult _checkEquations(String expEq, String actEq, double tolerance) {
    final expIdx = expEq.indexOf('=');
    final actIdx = actEq.indexOf('=');
    final expLhs = EduMathExpr.parse(expEq.substring(0, expIdx));
    final expRhs = EduMathExpr.parse(expEq.substring(expIdx + 1));
    final actLhs = EduMathExpr.parse(actEq.substring(0, actIdx));
    final actRhs = EduMathExpr.parse(actEq.substring(actIdx + 1));
    if (expLhs == null || expRhs == null || actLhs == null || actRhs == null) {
      return const EduMathCheckResult(equivalent: null, reason: 'unparseable equation side');
    }

    final vars = <String>{...expLhs.variables, ...expRhs.variables, ...actLhs.variables, ...actRhs.variables}.toList()
      ..sort();

    final expected = _BinNode(_BinOp.sub, expLhs._root, expRhs._root);
    final actual = _BinNode(_BinOp.sub, actLhs._root, actRhs._root);

    // Variable-free equations (e.g. `2 + 2 = 4` vs `1 + 3 = 4`).
    if (vars.isEmpty) {
      final overflow = _ExactOverflowFlag();
      final elExact = _evalExactNode(expLhs._root, overflow);
      final erExact = _evalExactNode(expRhs._root, overflow);
      final alExact = _evalExactNode(actLhs._root, overflow);
      final arExact = _evalExactNode(actRhs._root, overflow);
      if (elExact != null && erExact != null && alExact != null && arExact != null) {
        final expTrue = elExact == erExact;
        final actTrue = alExact == arExact;
        if (!expTrue && !actTrue) {
          return const EduMathCheckResult(
            equivalent: false,
            reason: 'both constant equations are false',
            exactRational: true,
          );
        }
        final eq = expTrue && actTrue;
        return EduMathCheckResult(
          equivalent: eq,
          reason: eq ? 'constant equation truth value match' : 'constant equation truth value mismatch',
          exactRational: true,
        );
      }
      if (overflow.overflowed) {
        return const EduMathCheckResult(equivalent: null, reason: 'exact rational precision cap exceeded');
      }
    } else if (vars.length == 1) {
      final exact = _checkPolynomials(_polynomialForm(expected), _polynomialForm(actual), equation: true);
      if (exact != null) return exact;
    }

    final expTerms = _residualTerms(expected);
    final actTerms = _residualTerms(actual);
    if (expTerms == null || actTerms == null) {
      return const EduMathCheckResult(equivalent: null, reason: 'exact residual precision cap exceeded');
    }
    if (vars.isEmpty) {
      final tracker = _EvalTracker();
      final f = _equationResidual(expTerms, const {}, tracker, absoluteTolerance: tolerance);
      final g = _equationResidual(actTerms, const {}, tracker, absoluteTolerance: tolerance);
      if (f == null ||
          g == null ||
          tracker.overflowed ||
          tracker.underflowed ||
          _domainGuards(expected) == null ||
          _domainGuards(actual) == null) {
        return const EduMathCheckResult(equivalent: null, reason: 'undefined constant equation');
      }
      // Numeric agreement is insufficient even for a single equation. Two
      // different arguments of sqrt, for instance, can round to the same double.
      try {
        final proof = _EquationProof();
        bool? holds(_BinNode equation, double residual) {
          final exact = proof.constantValue(equation);
          if (exact != null) return exact.isZero;
          return residual == 0 ? null : false;
        }

        final expTrue = holds(expected, f);
        final actTrue = holds(actual, g);
        if (expTrue == false || actTrue == false) {
          return const EduMathCheckResult(equivalent: false, reason: 'false constant equation');
        }
        if (expTrue == true && actTrue == true) {
          return const EduMathCheckResult(equivalent: true, reason: 'constant equations reduce to identities');
        }
        return const EduMathCheckResult(equivalent: null, reason: 'unproven constant equation');
      } on _PolynomialLimit {
        return const EduMathCheckResult(equivalent: null, reason: 'equation expansion undefined or over budget');
      }
    }

    final ratios = <double>[];
    var valid = 0;
    var domainMismatch = false;
    var differentRoots = false;
    final tracker = _EvalTracker();
    for (var i = 0; i < _sampleSeeds.length; i++) {
      final point = _samplePoint(vars, i);
      final f = _equationResidual(expTerms, point, tracker);
      final g = _equationResidual(actTerms, point, tracker);
      if (f == null || g == null) {
        if (f != g) domainMismatch = true;
        continue;
      }
      valid++;
      if (f == 0 || g == 0) {
        if (f != g) differentRoots = true;
      } else {
        ratios.add(f / g);
      }
    }

    if (valid < _minValidSamples) {
      return const EduMathCheckResult(equivalent: null, reason: 'insufficient valid sample points for equation');
    }
    if (tracker.overflowed || tracker.underflowed) {
      return const EduMathCheckResult(equivalent: null, reason: 'equation overflow or underflow');
    }
    if (domainMismatch) {
      return const EduMathCheckResult(equivalent: null, reason: 'equation domain mismatch');
    }
    if (differentRoots) {
      return const EduMathCheckResult(equivalent: false, reason: 'equation zero-sets disagree at sample point');
    }
    EduMathCheckResult confirm() =>
        _checkBoundaries(expected, actual, vars, tolerance, equation: true) ??
        _EquationProof().compare(expected, actual);

    if (ratios.isEmpty) return confirm();

    ratios.sort();
    final medianRatio = ratios[ratios.length ~/ 2];
    final proportional = ratios.every(
      (r) => r.isFinite && r != 0 && (r - medianRatio).abs() <= tolerance * math.max(r.abs(), medianRatio.abs()),
    );
    if (!proportional) {
      // A nonconstant factor (even a change of sign) can preserve every root.
      // Look for a solution on the integer axes and diagonal avoided by the seeds.
      for (final point in _solutionProbes(vars)) {
        final probe = _EvalTracker();
        final f = _equationResidual(expTerms, point, probe);
        final g = _equationResidual(actTerms, point, probe);
        if (f == null || g == null || probe.overflowed || probe.underflowed) continue;
        if ((f == 0) != (g == 0) && (f - g).abs() > tolerance) {
          return const EduMathCheckResult(equivalent: false, reason: 'only one equation holds at a solution probe');
        }
      }
    }
    return confirm();
  }

  // Use these real equivalences only for the exact polynomial path. If it
  // cannot prove the result, the original equations retain all domain checks.
  static _AstNode _polynomialForm(_BinNode equation) {
    for (final (lhs, rhs) in [(equation.left, equation.right), (equation.right, equation.left)]) {
      if (lhs is! _FuncNode || (lhs.name != 'abs' && lhs.name != 'exp')) continue;
      final c = _evalExactNode(rhs);
      if (c == null) continue;
      if (lhs.name == 'exp' && c == ExactRational.one) return lhs.arg;
      if (lhs.name == 'abs' && !c.isNegative) {
        _AstNode square(_AstNode x) => _BinNode(_BinOp.mul, x, x);
        return _BinNode(_BinOp.sub, square(lhs.arg), square(rhs));
      }
    }
    return equation;
  }

  // Cancel matching additive terms before measuring roundoff. A shared
  // 10^20 can erase sin(x) before the two sides are even subtracted, and a
  // shared tiny term should not set the precision of a trig identity.
  static double? _equationResidual(
    _ResidualTerms equation,
    Map<String, double> point,
    _EvalTracker tracker, {
    double? absoluteTolerance,
  }) {
    final terms = <double, int>{};
    for (final (node, sign) in equation.remaining) {
      final value = _evalNodeTracked(node, point, tracker);
      if (value == null) return null;
      final magnitude = value.abs();
      terms[magnitude] = (terms[magnitude] ?? 0) + (value < 0 ? -sign : sign);
    }
    // Neumaier summation retains small terms between unlike large offsets.
    var sum = equation.constant;
    var correction = 0.0;
    var scale = sum.abs();
    for (final entry in terms.entries) {
      if (entry.value == 0) continue;
      final term = entry.key * entry.value;
      final next = sum + term;
      correction += sum.abs() >= term.abs() ? (sum - next) + term : (term - next) + sum;
      sum = next;
      scale = math.max(scale, term.abs());
    }
    final residual = sum + correction;
    if (!residual.isFinite) {
      tracker.overflowed = true;
      return null;
    }
    // Require both absolute and relative agreement, including for tiny scales.
    return residual.abs() <= (absoluteTolerance ?? 1e-9 * math.min(1.0, scale)) ? 0 : residual;
  }

  static Iterable<Map<String, double>> _solutionProbes(List<String> vars) sync* {
    final origin = {for (final v in vars) v: 0.0};
    yield origin;
    for (final x in [-2.0, -1.0, 1.0, 2.0]) {
      yield {for (final v in vars) v: x};
      if (vars.length > 1) {
        for (final v in vars) {
          yield {...origin, v: x};
        }
      }
    }
  }

  static Map<String, double> _samplePoint(List<String> vars, int sampleIndex) {
    final map = <String, double>{};
    final n = _sampleSeeds.length; // 17 (prime)
    for (var j = 0; j < vars.length; j++) {
      final stride = (j % (n - 1)) + 1;
      final seedIdx = (sampleIndex * stride + j * 3) % n;
      var value = _sampleSeeds[seedIdx];
      if (j >= n - 1) {
        value *= 1.0 + 0.031 * (j ~/ (n - 1));
      }
      map[vars[j]] = value;
    }
    return map;
  }

  static bool _nearlyEqual(double a, double b, double tolerance) {
    final diff = (a - b).abs();
    final scale = math.max(1.0, math.max(a.abs(), b.abs()));
    return diff <= tolerance * scale;
  }

  static String _normalizeEqualsSign(String s) => s.replaceAll('＝', '=');

  static int _countChar(String s, int codeUnit) {
    var count = 0;
    for (var i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) == codeUnit) count++;
    }
    return count;
  }
}

// ---------------------------------------------------------------------------
// Internal: Unicode normalization & Tokenizer
// ---------------------------------------------------------------------------

String _stripOuterMathDelimiters(String s) {
  var out = s.trim();
  while (true) {
    if (out.length >= 4 && out.startsWith(r'$$') && out.endsWith(r'$$')) {
      out = out.substring(2, out.length - 2).trim();
    } else if (out.length >= 2 &&
        out.startsWith(r'$') &&
        out.endsWith(r'$') &&
        !out.substring(1, out.length - 1).contains(r'$')) {
      out = out.substring(1, out.length - 1).trim();
    } else if (out.length >= 4 && out.startsWith(r'\(') && out.endsWith(r'\)')) {
      out = out.substring(2, out.length - 2).trim();
    } else if (out.length >= 4 && out.startsWith(r'\[') && out.endsWith(r'\]')) {
      out = out.substring(2, out.length - 2).trim();
    } else {
      break;
    }
  }
  return out;
}

String? _normalizeScalarText(String raw) {
  final stripped = _stripOuterMathDelimiters(raw);
  final buf = StringBuffer();
  for (var i = 0; i < stripped.length; i++) {
    final c = stripped.codeUnitAt(i);
    if (c >= 0xFF10 && c <= 0xFF19) {
      // Full-width digits ０-９.
      buf.writeCharCode(c - 0xFF10 + 0x30);
    } else if (c >= 0xFF21 && c <= 0xFF3A) {
      // Full-width A-Z.
      buf.writeCharCode(c - 0xFF21 + 0x41);
    } else if (c >= 0xFF41 && c <= 0xFF5A) {
      // Full-width a-z.
      buf.writeCharCode(c - 0xFF41 + 0x61);
    } else {
      switch (c) {
        case 0xFF0B: // ＋
          buf.write('+');
        case 0xFF0D: // －
        case 0x2212: // −
        case 0x2013: // –
        case 0x2014: // —
          buf.write('-');
        case 0x00F7: // ÷
        case 0xFF0F: // ／
        case 0x2044: // ⁄
          buf.write('/');
        case 0xFF08: // （
          buf.write('(');
        case 0xFF09: // ）
          buf.write(')');
        case 0xFF05: // ％
          buf.write('%');
        case 0xFF0E: // ．
          buf.write('.');
        case 0x3000: // ideographic space
        case 0x00A0: // NBSP
          buf.write(' ');
        default:
          buf.writeCharCode(c);
      }
    }
  }
  // Strip harmless LaTeX sizing commands in scalars.
  return buf
      .toString()
      .replaceAll(r'\left', '')
      .replaceAll(r'\right', '')
      .replaceAll(r'\displaystyle', '')
      .replaceAll(r'\textstyle', '')
      .trim();
}

enum _TokKind {
  number,
  ident, // variable or constant (`pi`, `e`)
  func, // sin, cos, ln, ...
  frac, // \frac
  sqrt, // \sqrt or √
  plus,
  minus,
  star,
  slash,
  caret,
  percent,
  underscore,
  lparen,
  rparen,
  lbracket,
  rbracket,
  lbrace,
  rbrace,
  pipe,
}

final class _Token {
  const _Token(this.kind, this.text, {this.numValue, this.exactText});

  final _TokKind kind;
  final String text;
  final double? numValue;
  final String? exactText;
}

const Map<String, String> _knownFunctions = <String, String>{
  'sin': 'sin',
  'cos': 'cos',
  'tan': 'tan',
  'sec': 'sec',
  'csc': 'csc',
  'cot': 'cot',
  'asin': 'asin',
  'acos': 'acos',
  'atan': 'atan',
  'arcsin': 'asin',
  'arccos': 'acos',
  'arctan': 'atan',
  'sinh': 'sinh',
  'cosh': 'cosh',
  'tanh': 'tanh',
  'exp': 'exp',
  'ln': 'ln',
  'log': 'log',
  'log10': 'log10',
  'lg': 'log10',
  'log2': 'log2',
  'sqrt': 'sqrt',
  'cbrt': 'cbrt',
  'abs': 'abs',
  'floor': 'floor',
  'ceil': 'ceil',
};

/// Sorted longest-first so suffix matching (e.g. `xasin(x)` vs `xsin(x)`)
/// picks the longest function name first.
final List<String> _functionNamesLongestFirst = _knownFunctions.keys.toList()
  ..sort((a, b) => b.length.compareTo(a.length));

const Set<String> _knownGreekVars = <String>{
  'alpha',
  'beta',
  'gamma',
  'delta',
  'theta',
  'lambda',
  'mu',
  'sigma',
  'tau',
  'phi',
  'psi',
  'omega',
};

const Map<int, String> _unicodeGreekMap = <int, String>{
  0x03C0: 'pi', // π
  0x03B1: 'alpha', // α
  0x03B2: 'beta', // β
  0x03B3: 'gamma', // γ
  0x03B4: 'delta', // δ
  0x03B8: 'theta', // θ
  0x03BB: 'lambda', // λ
  0x03BC: 'mu', // μ
  0x03C3: 'sigma', // σ
  0x03C4: 'tau', // τ
  0x03C6: 'phi', // φ
  0x03D5: 'phi', // ϕ
  0x03C8: 'psi', // ψ
  0x03C9: 'omega', // ω
};

const Map<int, String> _unicodeSuperscriptDigits = <int, String>{
  0x2070: '0',
  0x00B9: '1',
  0x00B2: '2',
  0x00B3: '3',
  0x2074: '4',
  0x2075: '5',
  0x2076: '6',
  0x2077: '7',
  0x2078: '8',
  0x2079: '9',
};

const Set<String> _ignoredLatexCommands = <String>{
  'left',
  'right',
  'big',
  'Big',
  'bigg',
  'Bigg',
  'bigl',
  'bigr',
  'Bigl',
  'Bigr',
  'displaystyle',
  'textstyle',
  'scriptstyle',
  'limits',
  'nolimits',
  'quad',
  'qquad',
};

List<_Token>? _tokenize(String raw) {
  // Normalize full-width characters to ASCII while preserving Unicode symbols
  // like π and √ for direct tokenization.
  final buf = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final c = raw.codeUnitAt(i);
    if (c >= 0xFF10 && c <= 0xFF19) {
      buf.writeCharCode(c - 0xFF10 + 0x30);
    } else if (c >= 0xFF21 && c <= 0xFF3A) {
      buf.writeCharCode(c - 0xFF21 + 0x41);
    } else if (c >= 0xFF41 && c <= 0xFF5A) {
      buf.writeCharCode(c - 0xFF41 + 0x61);
    } else {
      switch (c) {
        case 0xFF0B: // ＋
          buf.write('+');
        case 0xFF0D: // －
        case 0x2212: // −
        case 0x2013: // –
        case 0x2014: // —
          buf.write('-');
        case 0x00D7: // ×
        case 0x00B7: // ·
        case 0x22C5: // ⋅
        case 0x2219: // ∙
        case 0x2217: // ∗
        case 0xFF0A: // ＊
          buf.write('*');
        case 0x00F7: // ÷
        case 0xFF0F: // ／
        case 0x2044: // ⁄
          buf.write('/');
        case 0xFF08: // （
          buf.write('(');
        case 0xFF09: // ）
          buf.write(')');
        case 0xFF3B: // ［
          buf.write('[');
        case 0xFF3D: // ］
          buf.write(']');
        case 0xFF05: // ％
          buf.write('%');
        case 0xFF0E: // ．
          buf.write('.');
        case 0xFF3E: // ＾
          buf.write('^');
        case 0xFF1D: // ＝
          buf.write('=');
        case 0x3000: // ideographic space
        case 0x00A0: // NBSP
          buf.write(' ');
        default:
          buf.writeCharCode(c);
      }
    }
  }

  final s = buf.toString();
  final tokens = <_Token>[];
  var i = 0;

  while (i < s.length) {
    final c = s.codeUnitAt(i);

    // Whitespace (and TeX non-breaking space `~`).
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x7E) {
      i++;
      continue;
    }

    // Reject `=` inside bare expressions (equations are split by EduMathVerifier).
    if (c == 0x3D /* = */ ) return null;

    // Single-character operators and delimiters.
    switch (c) {
      case 0x2B: // +
        tokens.add(const _Token(_TokKind.plus, '+'));
        i++;
        continue;
      case 0x2D: // -
        tokens.add(const _Token(_TokKind.minus, '-'));
        i++;
        continue;
      case 0x2A: // *
        tokens.add(const _Token(_TokKind.star, '*'));
        i++;
        continue;
      case 0x2F: // /
        tokens.add(const _Token(_TokKind.slash, '/'));
        i++;
        continue;
      case 0x5E: // ^
        tokens.add(const _Token(_TokKind.caret, '^'));
        i++;
        continue;
      case 0x25: // %
        tokens.add(const _Token(_TokKind.percent, '%'));
        i++;
        continue;
      case 0x5F: // _
        tokens.add(const _Token(_TokKind.underscore, '_'));
        i++;
        continue;
      case 0x28: // (
        tokens.add(const _Token(_TokKind.lparen, '('));
        i++;
        continue;
      case 0x29: // )
        tokens.add(const _Token(_TokKind.rparen, ')'));
        i++;
        continue;
      case 0x5B: // [
        tokens.add(const _Token(_TokKind.lbracket, '['));
        i++;
        continue;
      case 0x5D: // ]
        tokens.add(const _Token(_TokKind.rbracket, ']'));
        i++;
        continue;
      case 0x7B: // {
        tokens.add(const _Token(_TokKind.lbrace, '{'));
        i++;
        continue;
      case 0x7D: // }
        tokens.add(const _Token(_TokKind.rbrace, '}'));
        i++;
        continue;
      case 0x7C: // |
        tokens.add(const _Token(_TokKind.pipe, '|'));
        i++;
        continue;
      case 0x221A: // √
        tokens.add(const _Token(_TokKind.sqrt, 'sqrt'));
        i++;
        continue;
    }

    // Unicode superscript exponent (e.g. x², x⁻¹, x¹²).
    if (c == 0x207B /* ⁻ */ || _unicodeSuperscriptDigits.containsKey(c)) {
      tokens.add(const _Token(_TokKind.caret, '^'));
      if (c == 0x207B) {
        tokens.add(const _Token(_TokKind.minus, '-'));
        i++;
      }
      final digits = StringBuffer();
      while (i < s.length && _unicodeSuperscriptDigits.containsKey(s.codeUnitAt(i))) {
        digits.write(_unicodeSuperscriptDigits[s.codeUnitAt(i)]);
        i++;
      }
      if (digits.isEmpty) return null;
      final dStr = digits.toString();
      final val = double.tryParse(dStr);
      if (val == null || !val.isFinite) return null;
      tokens.add(_Token(_TokKind.number, dStr, numValue: val, exactText: dStr));
      continue;
    }

    // Unicode Greek letters (e.g. π, θ, α).
    final greek = _unicodeGreekMap[c];
    if (greek != null) {
      tokens.add(_Token(_TokKind.ident, greek));
      i++;
      continue;
    }

    // Backslash LaTeX commands.
    if (c == 0x5C /* \ */ ) {
      i++;
      if (i >= s.length) return null;
      final next = s.codeUnitAt(i);
      // Spacing shorthands: \, \; \: \! \  (backslash-space).
      if (next == 0x2C || next == 0x3B || next == 0x3A || next == 0x21 || next == 0x20) {
        i++;
        continue;
      }
      if (!_isAsciiLetter(next)) return null;
      final start = i;
      while (i < s.length && _isAsciiLetter(s.codeUnitAt(i))) {
        i++;
      }
      final cmd = s.substring(start, i);

      if (_ignoredLatexCommands.contains(cmd)) continue;
      if (cmd == 'cdot' || cmd == 'times' || cmd == 'ast') {
        tokens.add(const _Token(_TokKind.star, '*'));
        continue;
      }
      if (cmd == 'div') {
        tokens.add(const _Token(_TokKind.slash, '/'));
        continue;
      }
      if (cmd == 'frac' || cmd == 'dfrac' || cmd == 'tfrac' || cmd == 'cfrac') {
        tokens.add(const _Token(_TokKind.frac, 'frac'));
        // Support TeX single-character digit shorthand `\frac12` when two
        // unbraced ASCII digits immediately follow without a decimal point.
        if (i + 1 < s.length &&
            _isAsciiDigit(s.codeUnitAt(i)) &&
            _isAsciiDigit(s.codeUnitAt(i + 1)) &&
            (i + 2 >= s.length || (s.codeUnitAt(i + 2) != 0x2E && !_isAsciiDigit(s.codeUnitAt(i + 2))))) {
          final d1 = s[i];
          final d2 = s[i + 1];
          tokens.add(_Token(_TokKind.number, d1, numValue: double.parse(d1), exactText: d1));
          tokens.add(_Token(_TokKind.number, d2, numValue: double.parse(d2), exactText: d2));
          i += 2;
        }
        continue;
      }
      if (cmd == 'sqrt') {
        tokens.add(const _Token(_TokKind.sqrt, 'sqrt'));
        continue;
      }
      if (cmd == 'pi') {
        tokens.add(const _Token(_TokKind.ident, 'pi'));
        continue;
      }
      if (cmd == 'mathrm') {
        // Allow `\mathrm{e}` or single variable `\mathrm{x}`.
        if (i < s.length && s.codeUnitAt(i) == 0x7B) {
          final close = s.indexOf('}', i + 1);
          if (close < 0) return null;
          final inner = s.substring(i + 1, close).trim();
          if (inner.length == 1 && _isAsciiLetter(inner.codeUnitAt(0))) {
            tokens.add(_Token(_TokKind.ident, inner));
            i = close + 1;
            continue;
          }
        }
        return null;
      }
      if (_knownGreekVars.contains(cmd)) {
        tokens.add(_Token(_TokKind.ident, cmd));
        continue;
      }
      var fnCmd = cmd;
      if (fnCmd == 'log' && i < s.length) {
        if (s.startsWith('10', i) && i + 2 < s.length && _isLogBaseBoundary(s.codeUnitAt(i + 2))) {
          fnCmd = 'log10';
          i += 2;
        } else if (s.startsWith('2', i) && i + 1 < s.length && _isLogBaseBoundary(s.codeUnitAt(i + 1))) {
          fnCmd = 'log2';
          i += 1;
        }
      }
      final fn = _knownFunctions[fnCmd];
      if (fn != null) {
        tokens.add(_Token(_TokKind.func, fn));
        continue;
      }
      // Unknown LaTeX command: fail safely so prose/unsupported LaTeX returns null.
      return null;
    }

    // Numbers: integer, decimal (`.5` or `3.14`), optional uppercase `E[+-]?\d+`.
    // Lowercase `e` is NEVER consumed into a number so `2e^x` and `2e-1` mean
    // `2 * e^x` and `2 * e - 1`.
    if (_isAsciiDigit(c) || c == 0x2E /* . */ ) {
      final start = i;
      var seenDot = false;
      var seenDigit = false;
      while (i < s.length) {
        final ch = s.codeUnitAt(i);
        if (_isAsciiDigit(ch)) {
          seenDigit = true;
          i++;
        } else if (ch == 0x2E && !seenDot) {
          seenDot = true;
          i++;
        } else {
          break;
        }
      }
      if (!seenDigit) return null;
      // Reject trailing dot without fractional digits (e.g. `3.` or `2..3`).
      if (s.codeUnitAt(i - 1) == 0x2E) return null;
      if (i < s.length && s.codeUnitAt(i) == 0x2E) return null;

      if (i < s.length && s.codeUnitAt(i) == 0x45 /* E */ ) {
        var k = i + 1;
        if (k < s.length && (s.codeUnitAt(k) == 0x2B || s.codeUnitAt(k) == 0x2D)) k++;
        final expStart = k;
        while (k < s.length && _isAsciiDigit(s.codeUnitAt(k))) {
          k++;
        }
        if (k > expStart) {
          i = k;
        }
      }

      final text = s.substring(start, i);
      final val = double.tryParse(text);
      if (val == null || !val.isFinite) return null;
      tokens.add(_Token(_TokKind.number, text, numValue: val, exactText: text));
      continue;
    }

    // ASCII identifiers: functions (`sin`, `log10`, `log2`), constants (`pi`, `e`),
    // Greek names (`theta`), single-letter variables (with optional `_1` / `_{1}`),
    // or `<single-var><func>(` (e.g. `xsin(x)`).
    if (_isAsciiLetter(c)) {
      final start = i;
      while (i < s.length && _isAsciiLetter(s.codeUnitAt(i))) {
        i++;
      }
      var word = s.substring(start, i);

      // Recognize `log10` and `log2` only when followed by grouping/space/`^`
      // so `log2x` parses as `log(2*x)` while `log2(x)` / `log2 x` stay base-2.
      if (word == 'log' && i < s.length) {
        if (s.startsWith('10', i) && i + 2 < s.length && _isLogBaseBoundary(s.codeUnitAt(i + 2))) {
          word = 'log10';
          i += 2;
        } else if (s.startsWith('2', i) && i + 1 < s.length && _isLogBaseBoundary(s.codeUnitAt(i + 1))) {
          word = 'log2';
          i += 1;
        }
      }

      final exactFn = _knownFunctions[word];
      if (exactFn != null) {
        tokens.add(_Token(_TokKind.func, exactFn));
        continue;
      }

      if (word == 'pi' || _knownGreekVars.contains(word)) {
        tokens.add(_Token(_TokKind.ident, word));
        continue;
      }

      // Single ASCII letter (constants `e` or variable `x`, optionally subscripted).
      if (word.length == 1) {
        if (word != 'e' && i < s.length && s.codeUnitAt(i) == 0x5F /* _ */ ) {
          final sub = _readSubscript(s, i + 1);
          if (sub == null) return null;
          tokens.add(_Token(_TokKind.ident, '${word}_${sub.$1}'));
          i = sub.$2;
        } else {
          tokens.add(_Token(_TokKind.ident, word));
        }
        continue;
      }

      // Support single-letter/pi prefix glued to a known function call when
      // followed by `(`, `[`, `{`, or `^` (e.g. `xsin(x)`, `tsin(t)`, `picos(x)`).
      final nextChar = i < s.length ? s.codeUnitAt(i) : -1;
      if (nextChar == 0x28 || nextChar == 0x5B || nextChar == 0x7B || nextChar == 0x5E) {
        var matched = false;
        for (final fnName in _functionNamesLongestFirst) {
          if (word.length > fnName.length && word.endsWith(fnName)) {
            final prefix = word.substring(0, word.length - fnName.length);
            if (prefix.length == 1 || prefix == 'pi') {
              tokens.add(_Token(_TokKind.ident, prefix));
              tokens.add(_Token(_TokKind.func, _knownFunctions[fnName]!));
              matched = true;
              break;
            }
          }
        }
        if (matched) continue;
      }

      // Any other multi-letter unknown identifier (e.g. `hello`, `invalid`,
      // `foo`, `NaN`, `no`) fails safely so prose is never misparsed as math.
      return null;
    }

    // Any unrecognized character fails safely.
    return null;
  }

  return tokens;
}

/// Reads an alphanumeric or braced subscript starting right after `_`.
(String, int)? _readSubscript(String s, int pos) {
  if (pos >= s.length) return null;
  if (s.codeUnitAt(pos) == 0x7B /* { */ ) {
    final start = pos + 1;
    var k = start;
    while (k < s.length && (_isAsciiDigit(s.codeUnitAt(k)) || _isAsciiLetter(s.codeUnitAt(k)))) {
      k++;
    }
    if (k == start || k >= s.length || s.codeUnitAt(k) != 0x7D /* } */ ) return null;
    return (s.substring(start, k), k + 1);
  }
  final c = s.codeUnitAt(pos);
  if (_isAsciiDigit(c)) {
    var k = pos;
    while (k < s.length && _isAsciiDigit(s.codeUnitAt(k))) {
      k++;
    }
    return (s.substring(pos, k), k);
  }
  if (_isAsciiLetter(c)) {
    return (s[pos], pos + 1);
  }
  return null;
}

bool _isAsciiDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isAsciiLetter(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
bool _isLogBaseBoundary(int c) =>
    c == 0x28 /* ( */ ||
    c == 0x5B /* [ */ ||
    c == 0x7B /* { */ ||
    c == 0x5E /* ^ */ ||
    c == 0x20 ||
    c == 0x09 ||
    c == 0x0A ||
    c == 0x0D ||
    c == 0x7E;
bool _isAllAsciiDigits(String s) {
  if (s.isEmpty) return false;
  for (var i = 0; i < s.length; i++) {
    if (!_isAsciiDigit(s.codeUnitAt(i))) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Internal: AST & Recursive-Descent Parser
// ---------------------------------------------------------------------------

sealed class _AstNode {
  const _AstNode();
}

final class _NumNode extends _AstNode {
  const _NumNode(this.value, {this.exactText});
  final double value;
  final String? exactText;
}

final class _ConstNode extends _AstNode {
  const _ConstNode(this.name, this.value);
  final String name;
  final double value;
}

final class _VarNode extends _AstNode {
  const _VarNode(this.name);
  final String name;
}

final class _NegNode extends _AstNode {
  const _NegNode(this.operand);
  final _AstNode operand;
}

enum _BinOp { add, sub, mul, div, pow }

final class _BinNode extends _AstNode {
  const _BinNode(this.op, this.left, this.right);
  final _BinOp op;
  final _AstNode left;
  final _AstNode right;
}

final class _FuncNode extends _AstNode {
  const _FuncNode(this.name, this.arg);
  final String name;
  final _AstNode arg;
}

final class _NthRootNode extends _AstNode {
  const _NthRootNode(this.degree, this.radicand);
  final _AstNode degree;
  final _AstNode radicand;
}

final class _ParseAbort implements Exception {
  const _ParseAbort();
}

final class _Parser {
  _Parser(this._tokens);

  final List<_Token> _tokens;
  int _pos = 0;
  int _nodes = 0;
  int _absDepth = 0;

  bool get _atEnd => _pos >= _tokens.length;
  _Token? get _peek => _atEnd ? null : _tokens[_pos];

  _Token _advance() => _tokens[_pos++];

  T _makeNode<T extends _AstNode>(T node) {
    _nodes++;
    if (_nodes > EduMathExpr.maxAstNodes) throw const _ParseAbort();
    return node;
  }

  void _checkDepth(int depth) {
    if (depth > EduMathExpr.maxAstDepth) throw const _ParseAbort();
  }

  _AstNode? parseExpression() {
    try {
      final node = _parseAdd(1);
      if (!_atEnd) return null;
      return node;
    } on _ParseAbort {
      return null;
    }
  }

  _AstNode _parseAdd(int depth) {
    _checkDepth(depth);
    var left = _parseMul(depth);
    while (!_atEnd) {
      final k = _peek!.kind;
      if (k == _TokKind.plus) {
        _advance();
        final right = _parseMul(depth);
        left = _makeNode(_BinNode(_BinOp.add, left, right));
      } else if (k == _TokKind.minus) {
        _advance();
        final right = _parseMul(depth);
        left = _makeNode(_BinNode(_BinOp.sub, left, right));
      } else {
        break;
      }
    }
    return left;
  }

  _AstNode _parseMul(int depth) {
    _checkDepth(depth);
    var left = _parseUnary(depth);
    while (!_atEnd) {
      final k = _peek!.kind;
      if (k == _TokKind.star) {
        _advance();
        final right = _parseUnary(depth);
        left = _makeNode(_BinNode(_BinOp.mul, left, right));
      } else if (k == _TokKind.slash) {
        _advance();
        final right = _parseUnary(depth);
        left = _makeNode(_BinNode(_BinOp.div, left, right));
      } else if (_canImplicitMultiply()) {
        final right = _parseUnary(depth);
        left = _makeNode(_BinNode(_BinOp.mul, left, right));
      } else {
        break;
      }
    }
    return left;
  }

  bool _canImplicitMultiply() {
    if (_atEnd || _pos == 0) return false;
    final next = _peek!.kind;
    final prev = _tokens[_pos - 1].kind;

    // Next token starts a primary factor that can implicitly multiply.
    switch (next) {
      case _TokKind.ident:
      case _TokKind.func:
      case _TokKind.frac:
      case _TokKind.sqrt:
      case _TokKind.lparen:
      case _TokKind.lbracket:
      case _TokKind.lbrace:
        return true;
      case _TokKind.pipe:
        // Only start an implicit-mul `|...|` when not currently closing an open `|`.
        return _absDepth == 0;
      case _TokKind.number:
        // Allow `(x+1)2` or `50% 2`, but forbid `2 3` and `x 2` (ambiguous/malformed).
        return prev == _TokKind.rparen ||
            prev == _TokKind.rbracket ||
            prev == _TokKind.rbrace ||
            prev == _TokKind.percent;
      default:
        return false;
    }
  }

  _AstNode _parseUnary(int depth) {
    _checkDepth(depth);
    if (_atEnd) throw const _ParseAbort();
    final k = _peek!.kind;
    if (k == _TokKind.plus) {
      _advance();
      return _parseUnary(depth + 1);
    }
    if (k == _TokKind.minus) {
      _advance();
      final operand = _parseUnary(depth + 1);
      return _makeNode(_NegNode(operand));
    }
    return _parsePower(depth);
  }

  _AstNode _parsePower(int depth) {
    _checkDepth(depth);
    final base = _parsePostfix(depth);
    if (!_atEnd && _peek!.kind == _TokKind.caret) {
      _advance();
      final exponent = _parseUnary(depth + 1); // right-associative and permits x^-2
      return _makeNode(_BinNode(_BinOp.pow, base, exponent));
    }
    return base;
  }

  _AstNode _parsePostfix(int depth) {
    _checkDepth(depth);
    var node = _parsePrimary(depth);
    while (!_atEnd && _peek!.kind == _TokKind.percent) {
      _advance();
      final hundred = _makeNode(const _NumNode(100.0, exactText: '100'));
      node = _makeNode(_BinNode(_BinOp.div, node, hundred));
    }
    return node;
  }

  _AstNode _parsePrimary(int depth) {
    _checkDepth(depth);
    if (_atEnd) throw const _ParseAbort();
    final tok = _peek!;

    switch (tok.kind) {
      case _TokKind.number:
        _advance();
        return _makeNode(_NumNode(tok.numValue!, exactText: tok.exactText));

      case _TokKind.ident:
        _advance();
        if (tok.text == 'pi') return _makeNode(const _ConstNode('pi', math.pi));
        if (tok.text == 'e') return _makeNode(const _ConstNode('e', math.e));
        return _makeNode(_VarNode(tok.text));

      case _TokKind.lparen:
        return _parseGrouped(_TokKind.lparen, _TokKind.rparen, depth + 1);

      case _TokKind.lbracket:
        return _parseGrouped(_TokKind.lbracket, _TokKind.rbracket, depth + 1);

      case _TokKind.lbrace:
        return _parseGrouped(_TokKind.lbrace, _TokKind.rbrace, depth + 1);

      case _TokKind.pipe:
        _advance();
        _absDepth++;
        try {
          final inner = _parseAdd(depth + 1);
          if (_atEnd || _peek!.kind != _TokKind.pipe) throw const _ParseAbort();
          _advance();
          return _makeNode(_FuncNode('abs', inner));
        } finally {
          _absDepth--;
        }

      case _TokKind.frac:
        _advance();
        final numNode = _parseTexArg(depth + 1);
        final denNode = _parseTexArg(depth + 1);
        return _makeNode(_BinNode(_BinOp.div, numNode, denNode));

      case _TokKind.sqrt:
        _advance();
        if (!_atEnd && _peek!.kind == _TokKind.lbracket) {
          final degree = _parseGrouped(_TokKind.lbracket, _TokKind.rbracket, depth + 1);
          final rad = _parseTexArg(depth + 1);
          return _makeNode(_NthRootNode(degree, rad));
        }
        final arg = _parseTexArg(depth + 1);
        return _makeNode(_FuncNode('sqrt', arg));

      case _TokKind.func:
        return _parseFuncCall(depth + 1);

      default:
        throw const _ParseAbort();
    }
  }

  _AstNode _parseGrouped(_TokKind open, _TokKind close, int depth) {
    _checkDepth(depth);
    if (_atEnd || _peek!.kind != open) throw const _ParseAbort();
    _advance();
    if (_atEnd || _peek!.kind == close) throw const _ParseAbort(); // reject empty `()`
    final inner = _parseAdd(depth + 1);
    if (_atEnd || _peek!.kind != close) throw const _ParseAbort();
    _advance();
    return inner;
  }

  /// Parses one TeX macro argument (`{expr}`, `(expr)`, or a single atomic token).
  _AstNode _parseTexArg(int depth) {
    _checkDepth(depth);
    if (_atEnd) throw const _ParseAbort();
    final k = _peek!.kind;
    if (k == _TokKind.lbrace) return _parseGrouped(_TokKind.lbrace, _TokKind.rbrace, depth + 1);
    if (k == _TokKind.lparen) return _parseGrouped(_TokKind.lparen, _TokKind.rparen, depth + 1);
    if (k == _TokKind.lbracket) return _parseGrouped(_TokKind.lbracket, _TokKind.rbracket, depth + 1);
    if (k == _TokKind.number || k == _TokKind.ident || k == _TokKind.frac || k == _TokKind.sqrt) {
      return _parsePrimary(depth + 1);
    }
    throw const _ParseAbort();
  }

  _AstNode _parseFuncCall(int depth) {
    _checkDepth(depth);
    final fnTok = _advance();
    final fnName = fnTok.text;

    // Optional base subscript for `\log_{b}(x)` / `log_2(x)`.
    _AstNode? logBase;
    if (fnName == 'log' && !_atEnd && _peek!.kind == _TokKind.underscore) {
      _advance();
      logBase = _parseTexArg(depth + 1);
    }

    // Optional exponent before argument, e.g. `\sin^2(x)`, `\cos^{2} x`, `\ln^2(x)`.
    _AstNode? preExponent;
    if (!_atEnd && _peek!.kind == _TokKind.caret && _allowsPreExponent(fnName)) {
      _advance();
      preExponent = _parseUnary(depth + 1);
    }

    // Parse argument: explicit grouping `(expr)` / `[expr]` / `{expr}`, or
    // parentheseless monomial argument (e.g. `\sin 2x`, `\cos x^2`, `\ln x`).
    if (_atEnd) throw const _ParseAbort();
    final _AstNode arg;
    final next = _peek!.kind;
    if (next == _TokKind.lparen) {
      arg = _parseGrouped(_TokKind.lparen, _TokKind.rparen, depth + 1);
    } else if (next == _TokKind.lbracket) {
      arg = _parseGrouped(_TokKind.lbracket, _TokKind.rbracket, depth + 1);
    } else if (next == _TokKind.lbrace) {
      arg = _parseGrouped(_TokKind.lbrace, _TokKind.rbrace, depth + 1);
    } else {
      arg = _parseBareFuncArg(depth + 1);
    }

    // Recognize standard inverse trig notation `sin^-1(x)` / `\sin^{-1}(x)`
    // (`cos^-1` -> `acos`, `tan^-1` -> `atan`) rather than reciprocal `1/sin(x)`.
    var effectiveFn = fnName;
    if (preExponent != null && _isNegativeOne(preExponent)) {
      final inverse = switch (fnName) {
        'sin' => 'asin',
        'cos' => 'acos',
        'tan' => 'atan',
        _ => null,
      };
      if (inverse != null) {
        effectiveFn = inverse;
        preExponent = null;
      }
    }

    _AstNode call;
    if (logBase != null) {
      final lnArg = _makeNode(_FuncNode('ln', arg));
      final lnBase = _makeNode(_FuncNode('ln', logBase));
      call = _makeNode(_BinNode(_BinOp.div, lnArg, lnBase));
    } else {
      call = _makeNode(_FuncNode(effectiveFn, arg));
    }

    if (preExponent != null) {
      call = _makeNode(_BinNode(_BinOp.pow, call, preExponent));
    }
    return call;
  }

  static bool _isNegativeOne(_AstNode node) =>
      node is _NegNode && node.operand is _NumNode && (node.operand as _NumNode).value == 1.0;

  static bool _allowsPreExponent(String fnName) => switch (fnName) {
    'sin' ||
    'cos' ||
    'tan' ||
    'sec' ||
    'csc' ||
    'cot' ||
    'sinh' ||
    'cosh' ||
    'tanh' ||
    'ln' ||
    'log' ||
    'log10' ||
    'log2' => true,
    _ => false,
  };

  /// Parses a parentheseless argument to a function such as `\sin 2x`,
  /// `\sin x^2`, `\sin \pi x`, `\sin -x`, stopping before `+`, `-`, `*`, `/`,
  /// or another function call (so `\sin x \cos x` parses as `sin(x) * cos(x)`).
  _AstNode _parseBareFuncArg(int depth) {
    _checkDepth(depth);
    if (_atEnd) throw const _ParseAbort();

    if (_peek!.kind == _TokKind.plus) {
      _advance();
      return _parseBareFuncArg(depth + 1);
    }
    if (_peek!.kind == _TokKind.minus) {
      _advance();
      return _makeNode(_NegNode(_parseBareFuncArg(depth + 1)));
    }

    var node = _parsePower(depth + 1);
    while (!_atEnd) {
      final next = _peek!.kind;
      // Stop before another function call so `\sin x \cos x` => `sin(x)*cos(x)`.
      if (next == _TokKind.ident ||
          next == _TokKind.frac ||
          next == _TokKind.sqrt ||
          next == _TokKind.lparen ||
          next == _TokKind.lbracket ||
          next == _TokKind.lbrace) {
        final factor = _parsePower(depth + 1);
        node = _makeNode(_BinNode(_BinOp.mul, node, factor));
      } else {
        break;
      }
    }
    return node;
  }
}

({int nodes, int depth}) _collectStats(_AstNode node, Set<String> vars) {
  switch (node) {
    case _NumNode() || _ConstNode():
      return (nodes: 1, depth: 1);
    case _VarNode(:final name):
      vars.add(name);
      return (nodes: 1, depth: 1);
    case _NegNode(:final operand):
      final s = _collectStats(operand, vars);
      return (nodes: s.nodes + 1, depth: s.depth + 1);
    case _FuncNode(:final arg):
      final s = _collectStats(arg, vars);
      return (nodes: s.nodes + 1, depth: s.depth + 1);
    case _BinNode(:final left, :final right):
      final l = _collectStats(left, vars);
      final r = _collectStats(right, vars);
      return (nodes: l.nodes + r.nodes + 1, depth: math.max(l.depth, r.depth) + 1);
    case _NthRootNode(:final degree, :final radicand):
      final d = _collectStats(degree, vars);
      final r = _collectStats(radicand, vars);
      return (nodes: d.nodes + r.nodes + 1, depth: math.max(d.depth, r.depth) + 1);
  }
}

// ---------------------------------------------------------------------------
// Internal: Floating-Point & Exact-Rational AST Evaluators
// ---------------------------------------------------------------------------

final class _EvalTracker {
  bool overflowed = false;
  bool underflowed = false;
}

final class _ExactOverflowFlag {
  bool overflowed = false;
}

bool _containsPow(_AstNode node) {
  switch (node) {
    case _NumNode() || _ConstNode() || _VarNode():
      return false;
    case _NegNode(:final operand):
      return _containsPow(operand);
    case _FuncNode(:final arg):
      return _containsPow(arg);
    case _NthRootNode(:final degree, :final radicand):
      return _containsPow(degree) || _containsPow(radicand);
    case _BinNode(:final op, :final left, :final right):
      return op == _BinOp.pow || _containsPow(left) || _containsPow(right);
  }
}

double? _evalNode(_AstNode node, Map<String, double> vars) => _evalNodeTracked(node, vars, null);

double? _evalNodeTracked(_AstNode node, Map<String, double> vars, _EvalTracker? tracker) {
  switch (node) {
    case _NumNode(:final value):
      return value;

    case _ConstNode(:final value):
      return value;

    case _VarNode(:final name):
      final v = vars[name];
      if (v == null || !v.isFinite) return null;
      return v;

    case _NegNode(:final operand):
      final v = _evalNodeTracked(operand, vars, tracker);
      return v == null ? null : -v;

    case _BinNode(:final op, :final left, :final right):
      final l = _evalNodeTracked(left, vars, tracker);
      if (l == null) return null;
      final r = _evalNodeTracked(right, vars, tracker);
      if (r == null) return null;
      final double res;
      switch (op) {
        case _BinOp.add:
          res = l + r;
        case _BinOp.sub:
          res = l - r;
        case _BinOp.mul:
          res = l * r;
        case _BinOp.div:
          if (r == 0.0) return null;
          res = l / r;
        case _BinOp.pow:
          res = math.pow(l, r).toDouble();
      }
      if (res == 0 && l != 0 && r != 0 && (op == _BinOp.mul || op == _BinOp.div || op == _BinOp.pow)) {
        tracker?.underflowed = true;
      }
      if (res.isInfinite) {
        tracker?.overflowed = true;
        return null;
      }
      return res.isFinite ? res : null;

    case _NthRootNode(:final degree, :final radicand):
      final n = _evalNodeTracked(degree, vars, tracker);
      final x = _evalNodeTracked(radicand, vars, tracker);
      if (n == null || x == null || n == 0.0) return null;
      if (x >= 0.0) {
        final res = math.pow(x, 1.0 / n).toDouble();
        if (res.isInfinite) {
          tracker?.overflowed = true;
          return null;
        }
        return res.isFinite ? res : null;
      }
      // Allow real odd integer roots of negative numbers, e.g. `\sqrt[3]{-8} = -2`.
      final rounded = n.roundToDouble();
      if ((n - rounded).abs() <= 1e-12 && rounded.abs() <= 1e9 && rounded.toInt().isOdd) {
        final res = -math.pow(-x, 1.0 / rounded).toDouble();
        if (res.isInfinite) {
          tracker?.overflowed = true;
          return null;
        }
        return res.isFinite ? res : null;
      }
      return null;

    case _FuncNode(:final name, :final arg):
      final x = _evalNodeTracked(arg, vars, tracker);
      if (x == null) return null;
      final res = _evalFunc(name, x);
      if (res == null) return null;
      if (name == 'exp' && res == 0) tracker?.underflowed = true;
      if (res.isInfinite) {
        tracker?.overflowed = true;
        return null;
      }
      return res.isFinite ? res : null;
  }
}

double? _evalFunc(String name, double x) {
  switch (name) {
    case 'sin':
      return math.sin(x);
    case 'cos':
      return math.cos(x);
    case 'tan':
      final c = math.cos(x);
      if (c.abs() < 1e-14) return null;
      return math.sin(x) / c;
    case 'sec':
      final c = math.cos(x);
      if (c.abs() < 1e-14) return null;
      return 1.0 / c;
    case 'csc':
      final s = math.sin(x);
      if (s.abs() < 1e-14) return null;
      return 1.0 / s;
    case 'cot':
      final s = math.sin(x);
      if (s.abs() < 1e-14) return null;
      return math.cos(x) / s;
    case 'asin':
      if (x < -1.0 || x > 1.0) return null;
      return math.asin(x);
    case 'acos':
      if (x < -1.0 || x > 1.0) return null;
      return math.acos(x);
    case 'atan':
      return math.atan(x);
    case 'sinh':
      return _sinh(x);
    case 'cosh':
      return _cosh(x);
    case 'tanh':
      return _tanh(x);
    case 'exp':
      return math.exp(x);
    case 'ln' || 'log':
      if (x <= 0.0) return null;
      return math.log(x);
    case 'log10':
      if (x <= 0.0) return null;
      return math.log(x) / math.ln10;
    case 'log2':
      if (x <= 0.0) return null;
      return math.log(x) / math.ln2;
    case 'sqrt':
      if (x < 0.0) return null;
      return math.sqrt(x);
    case 'cbrt':
      return x < 0.0 ? -math.pow(-x, 1.0 / 3.0).toDouble() : math.pow(x, 1.0 / 3.0).toDouble();
    case 'abs':
      return x.abs();
    case 'floor':
      return x.floorToDouble();
    case 'ceil':
      return x.ceilToDouble();
    default:
      return null;
  }
}

double _sinh(double x) {
  if (x.abs() < 1e-3) {
    final x2 = x * x;
    return x * (1.0 + x2 * (1.0 / 6.0 + x2 / 120.0));
  }
  return 0.5 * (math.exp(x) - math.exp(-x));
}

double _cosh(double x) => 0.5 * (math.exp(x) + math.exp(-x));

double _tanh(double x) {
  if (x > 20.0) return 1.0;
  if (x < -20.0) return -1.0;
  if (x.abs() < 1e-3) return _sinh(x) / _cosh(x);
  final e2x = math.exp(2.0 * x);
  return (e2x - 1.0) / (e2x + 1.0);
}

const int _maxExactBitLength = 512;

ExactRational? _checkExactSize(ExactRational? r, [_ExactOverflowFlag? flag]) {
  if (r == null) return null;
  if (r.numerator.bitLength > _maxExactBitLength || r.denominator.bitLength > _maxExactBitLength) {
    flag?.overflowed = true;
    return null;
  }
  return r;
}

ExactRational? _evalExactNode(_AstNode node, [_ExactOverflowFlag? flag, Map<String, ExactRational>? point]) {
  switch (node) {
    case _NumNode():
      // Share the bounded literal parser, including scientific notation.
      try {
        return _Polynomial.parse(node)?.leading;
      } on _PolynomialLimit {
        flag?.overflowed = true;
        return null;
      }

    case _ConstNode():
      return null;
    case _VarNode(:final name):
      return point?[name];

    case _NegNode(:final operand):
      final v = _evalExactNode(operand, flag, point);
      return v == null ? null : -v;

    case _BinNode(:final op, :final left, :final right):
      final l = _evalExactNode(left, flag, point);
      if (l == null) return null;
      final r = _evalExactNode(right, flag, point);
      if (r == null) return null;
      switch (op) {
        case _BinOp.add:
          return _checkExactSize(l + r, flag);
        case _BinOp.sub:
          return _checkExactSize(l - r, flag);
        case _BinOp.mul:
          return _checkExactSize(l * r, flag);
        case _BinOp.div:
          return _checkExactSize(l.tryDivide(r), flag);
        case _BinOp.pow:
          if (!r.isInteger) return null;
          if (r.numerator.abs() > BigInt.from(64)) {
            flag?.overflowed = true;
            return null;
          }
          return _checkExactSize(l.tryPowInt(r.numerator.toInt()), flag);
      }

    case _NthRootNode():
      return null;

    case _FuncNode(:final name, :final arg):
      final v = _evalExactNode(arg, flag, point);
      if (v == null) return null;
      switch (name) {
        case 'abs':
          return v.isNegative ? -v : v;
        case 'floor':
          final q = v.numerator ~/ v.denominator;
          final rem = v.numerator.remainder(v.denominator);
          final floored = (v.isNegative && rem != BigInt.zero) ? q - BigInt.one : q;
          return ExactRational(floored, BigInt.one);
        case 'ceil':
          final q = v.numerator ~/ v.denominator;
          final rem = v.numerator.remainder(v.denominator);
          final ceiled = (!v.isNegative && rem != BigInt.zero) ? q + BigInt.one : q;
          return ExactRational(ceiled, BigInt.one);
        default:
          return null;
      }
  }
}

// ---------------------------------------------------------------------------
// Internal: Forward-Mode Truncated Taylor-Jet Automatic Differentiation
// ---------------------------------------------------------------------------
//
// A jet of order N is a List<double> of length N+1 storing Taylor coefficients
// [a_0, a_1, ..., a_N] where f(x0 + t) = sum_{k=0}^N a_k t^k + O(t^{N+1}),
// i.e. a_k = f^(k)(x0) / k!.

List<double>? _evalJet(_AstNode node, String variable, double x0, Map<String, double> extraVars, int order) {
  final jet = _evalJetRaw(node, variable, x0, extraVars, order);
  if (jet == null) return null;
  for (var i = 0; i <= order; i++) {
    if (!jet[i].isFinite) return null;
  }
  return jet;
}

List<double>? _evalJetRaw(_AstNode node, String variable, double x0, Map<String, double> extraVars, int order) {
  switch (node) {
    case _NumNode(:final value):
      return _jetConst(value, order);

    case _ConstNode(:final value):
      return _jetConst(value, order);

    case _VarNode(:final name):
      if (name == variable) {
        final j = List<double>.filled(order + 1, 0.0);
        j[0] = x0;
        if (order >= 1) j[1] = 1.0;
        return j;
      }
      final v = extraVars[name];
      if (v == null || !v.isFinite) return null;
      return _jetConst(v, order);

    case _NegNode(:final operand):
      final u = _evalJetRaw(operand, variable, x0, extraVars, order);
      if (u == null) return null;
      return List<double>.generate(order + 1, (i) => -u[i]);

    case _BinNode(:final op, :final left, :final right):
      final u = _evalJetRaw(left, variable, x0, extraVars, order);
      if (u == null) return null;
      final v = _evalJetRaw(right, variable, x0, extraVars, order);
      if (v == null) return null;
      switch (op) {
        case _BinOp.add:
          return List<double>.generate(order + 1, (i) => u[i] + v[i]);
        case _BinOp.sub:
          return List<double>.generate(order + 1, (i) => u[i] - v[i]);
        case _BinOp.mul:
          return _jetMul(u, v, order);
        case _BinOp.div:
          return _jetDiv(u, v, order);
        case _BinOp.pow:
          return _jetPow(u, v, order);
      }

    case _NthRootNode(:final degree, :final radicand):
      final d = _evalJetRaw(degree, variable, x0, extraVars, order);
      final u = _evalJetRaw(radicand, variable, x0, extraVars, order);
      if (d == null || u == null || d[0] == 0.0) return null;
      final invD = _jetDiv(_jetConst(1.0, order), d, order);
      if (invD == null) return null;
      if (_jetIsConst(d)) {
        final n = d[0];
        final rounded = n.roundToDouble();
        if (u[0] < 0.0 && (n - rounded).abs() <= 1e-12 && rounded.abs() <= 1e9 && rounded.toInt().isOdd) {
          final p = 1.0 / rounded;
          return _jetConstPowerSigned(u, p, -math.pow(-u[0], p).toDouble(), order);
        }
      }
      return _jetPow(u, invD, order);

    case _FuncNode(:final name, :final arg):
      final u = _evalJetRaw(arg, variable, x0, extraVars, order);
      if (u == null) return null;
      return _jetFunc(name, u, order);
  }
}

List<double> _jetConst(double c, int order) {
  final j = List<double>.filled(order + 1, 0.0);
  j[0] = c;
  return j;
}

bool _jetIsConst(List<double> u) {
  for (var i = 1; i < u.length; i++) {
    if (u[i] != 0.0) return false;
  }
  return true;
}

List<double> _jetMul(List<double> u, List<double> v, int order) {
  final c = List<double>.filled(order + 1, 0.0);
  for (var k = 0; k <= order; k++) {
    var sum = 0.0;
    for (var j = 0; j <= k; j++) {
      sum += u[j] * v[k - j];
    }
    c[k] = sum;
  }
  return c;
}

List<double>? _jetDiv(List<double> u, List<double> v, int order) {
  if (v[0] == 0.0) return null;
  final c = List<double>.filled(order + 1, 0.0);
  final invV0 = 1.0 / v[0];
  c[0] = u[0] * invV0;
  for (var k = 1; k <= order; k++) {
    var sum = u[k];
    for (var j = 1; j <= k; j++) {
      sum -= v[j] * c[k - j];
    }
    c[k] = sum * invV0;
  }
  return c;
}

List<double>? _jetPow(List<double> u, List<double> v, int order) {
  if (_jetIsConst(v)) {
    final p = v[0];
    // Constant integer exponent works at u[0] == 0 and u[0] < 0 via repeated squaring.
    final rounded = p.roundToDouble();
    if ((p - rounded).abs() <= 1e-14 && rounded.abs() <= 1e9) {
      final n = rounded.toInt();
      if (n == 0) return _jetConst(1.0, order);
      if (n > 0) return _jetIntPow(u, n, order);
      if (u[0] == 0.0) return null;
      final pos = _jetIntPow(u, -n, order);
      if (pos == null) return null;
      return _jetDiv(_jetConst(1.0, order), pos, order);
    }
    // Non-integer constant exponent requires u[0] > 0 (or u[0] == 0 only for order 0 and p > 0).
    if (u[0] == 0.0) {
      if (order == 0 && p > 0.0) return _jetConst(0.0, 0);
      return null;
    }
    if (u[0] < 0.0) return null;
    return _jetConstPowerSigned(u, p, math.pow(u[0], p).toDouble(), order);
  }

  // General u(t)^v(t) = exp(v(t) * ln(u(t))).
  if (u[0] <= 0.0) return null;
  final lnu = _jetLn(u, order);
  if (lnu == null) return null;
  return _jetExp(_jetMul(v, lnu, order), order);
}

List<double>? _jetIntPow(List<double> base, int exp, int order) {
  var result = _jetConst(1.0, order);
  var factor = base;
  var n = exp;
  while (n > 0) {
    if (n.isOdd) {
      result = _jetMul(result, factor, order);
      if (!result[0].isFinite) return null;
    }
    n >>= 1;
    if (n > 0) {
      factor = _jetMul(factor, factor, order);
      if (!factor[0].isFinite) return null;
    }
  }
  return result;
}

List<double>? _jetConstPowerSigned(List<double> u, double p, double c0, int order) {
  if (!c0.isFinite || u[0] == 0.0) return null;
  final c = List<double>.filled(order + 1, 0.0);
  c[0] = c0;
  for (var k = 1; k <= order; k++) {
    var sum = 0.0;
    for (var j = 1; j <= k; j++) {
      sum += (p * j - (k - j)) * u[j] * c[k - j];
    }
    c[k] = sum / (k * u[0]);
  }
  return c;
}

List<double>? _jetExp(List<double> u, int order) {
  final c0 = math.exp(u[0]);
  if (!c0.isFinite) return null;
  final c = List<double>.filled(order + 1, 0.0);
  c[0] = c0;
  for (var k = 1; k <= order; k++) {
    var sum = 0.0;
    for (var j = 1; j <= k; j++) {
      sum += j * u[j] * c[k - j];
    }
    c[k] = sum / k;
  }
  return c;
}

List<double>? _jetLn(List<double> u, int order) {
  if (u[0] <= 0.0) return null;
  final c = List<double>.filled(order + 1, 0.0);
  c[0] = math.log(u[0]);
  for (var k = 1; k <= order; k++) {
    var sum = 0.0;
    for (var j = 1; j < k; j++) {
      sum += j * c[j] * u[k - j];
    }
    c[k] = (u[k] - sum / k) / u[0];
  }
  return c;
}

(List<double>, List<double>) _jetSinCos(List<double> u, int order) {
  final s = List<double>.filled(order + 1, 0.0);
  final c = List<double>.filled(order + 1, 0.0);
  s[0] = math.sin(u[0]);
  c[0] = math.cos(u[0]);
  for (var k = 1; k <= order; k++) {
    var sumS = 0.0;
    var sumC = 0.0;
    for (var j = 1; j <= k; j++) {
      final juj = j * u[j];
      sumS += juj * c[k - j];
      sumC -= juj * s[k - j];
    }
    s[k] = sumS / k;
    c[k] = sumC / k;
  }
  return (s, c);
}

(List<double>, List<double>)? _jetSinhCosh(List<double> u, int order) {
  final s0 = _sinh(u[0]);
  final c0 = _cosh(u[0]);
  if (!s0.isFinite || !c0.isFinite) return null;
  final s = List<double>.filled(order + 1, 0.0);
  final c = List<double>.filled(order + 1, 0.0);
  s[0] = s0;
  c[0] = c0;
  for (var k = 1; k <= order; k++) {
    var sumS = 0.0;
    var sumC = 0.0;
    for (var j = 1; j <= k; j++) {
      final juj = j * u[j];
      sumS += juj * c[k - j];
      sumC += juj * s[k - j];
    }
    s[k] = sumS / k;
    c[k] = sumC / k;
  }
  return (s, c);
}

List<double> _jetDeriv(List<double> u, int order) {
  // Returns derivative jet of order `order - 1` (length `order`).
  return List<double>.generate(order, (k) => (k + 1) * u[k + 1]);
}

List<double> _jetIntegrate(double c0, List<double> derivJet, int order) {
  final c = List<double>.filled(order + 1, 0.0);
  c[0] = c0;
  for (var k = 1; k <= order; k++) {
    c[k] = derivJet[k - 1] / k;
  }
  return c;
}

List<double>? _jetFunc(String name, List<double> u, int order) {
  switch (name) {
    case 'sin':
      return _jetSinCos(u, order).$1;

    case 'cos':
      return _jetSinCos(u, order).$2;

    case 'tan':
      final (s, c) = _jetSinCos(u, order);
      if (c[0].abs() < 1e-14) return null;
      return _jetDiv(s, c, order);

    case 'sec':
      final c = _jetSinCos(u, order).$2;
      if (c[0].abs() < 1e-14) return null;
      return _jetDiv(_jetConst(1.0, order), c, order);

    case 'csc':
      final s = _jetSinCos(u, order).$1;
      if (s[0].abs() < 1e-14) return null;
      return _jetDiv(_jetConst(1.0, order), s, order);

    case 'cot':
      final (s, c) = _jetSinCos(u, order);
      if (s[0].abs() < 1e-14) return null;
      return _jetDiv(c, s, order);

    case 'sinh':
      return _jetSinhCosh(u, order)?.$1;

    case 'cosh':
      return _jetSinhCosh(u, order)?.$2;

    case 'tanh':
      if (u[0] > 20.0) return _jetConst(1.0, order);
      if (u[0] < -20.0) return _jetConst(-1.0, order);
      final sc = _jetSinhCosh(u, order);
      if (sc == null) return null;
      return _jetDiv(sc.$1, sc.$2, order);

    case 'exp':
      return _jetExp(u, order);

    case 'ln' || 'log':
      return _jetLn(u, order);

    case 'log10':
      final lnU = _jetLn(u, order);
      if (lnU == null) return null;
      return List<double>.generate(order + 1, (i) => lnU[i] / math.ln10);

    case 'log2':
      final lnU = _jetLn(u, order);
      if (lnU == null) return null;
      return List<double>.generate(order + 1, (i) => lnU[i] / math.ln2);

    case 'sqrt':
      if (u[0] < 0.0) return null;
      if (u[0] == 0.0) {
        if (order == 0 || _jetIsConst(u)) return _jetConst(0.0, order);
        return null;
      }
      return _jetConstPowerSigned(u, 0.5, math.sqrt(u[0]), order);

    case 'cbrt':
      if (u[0] == 0.0) {
        if (order == 0 || _jetIsConst(u)) return _jetConst(0.0, order);
        return null;
      }
      final c0 = u[0] < 0.0 ? -math.pow(-u[0], 1.0 / 3.0).toDouble() : math.pow(u[0], 1.0 / 3.0).toDouble();
      return _jetConstPowerSigned(u, 1.0 / 3.0, c0, order);

    case 'atan':
      final c0 = math.atan(u[0]);
      if (order == 0) return <double>[c0];
      final m = order - 1;
      final uTrunc = u.sublist(0, m + 1);
      final du = _jetDeriv(u, order);
      final denom = _jetMul(uTrunc, uTrunc, m);
      denom[0] += 1.0;
      final q = _jetDiv(du, denom, m);
      if (q == null) return null;
      return _jetIntegrate(c0, q, order);

    case 'asin' || 'acos':
      if (u[0] < -1.0 || u[0] > 1.0) return null;
      final c0 = name == 'asin' ? math.asin(u[0]) : math.acos(u[0]);
      if (order == 0) return <double>[c0];
      if (u[0].abs() >= 1.0) {
        return _jetIsConst(u) ? _jetConst(c0, order) : null;
      }
      final m = order - 1;
      final uTrunc = u.sublist(0, m + 1);
      final du = _jetDeriv(u, order);
      final u2 = _jetMul(uTrunc, uTrunc, m);
      final oneMinusU2 = List<double>.generate(m + 1, (i) => (i == 0 ? 1.0 : 0.0) - u2[i]);
      if (oneMinusU2[0] <= 0.0) return null;
      final root = _jetConstPowerSigned(oneMinusU2, 0.5, math.sqrt(oneMinusU2[0]), m);
      if (root == null) return null;
      final q = _jetDiv(du, root, m);
      if (q == null) return null;
      if (name == 'acos') {
        for (var i = 0; i <= m; i++) {
          q[i] = -q[i];
        }
      }
      return _jetIntegrate(c0, q, order);

    case 'abs':
      if (u[0] > 0.0) return List<double>.of(u);
      if (u[0] < 0.0) return List<double>.generate(order + 1, (i) => -u[i]);
      if (order == 0 || _jetIsConst(u)) return _jetConst(0.0, order);
      return null; // Corner at u(x0) == 0.

    case 'floor' || 'ceil':
      final v = name == 'floor' ? u[0].floorToDouble() : u[0].ceilToDouble();
      if (order == 0 || _jetIsConst(u)) return _jetConst(v, order);
      // Discontinuous at integer jumps.
      if ((u[0] - u[0].roundToDouble()).abs() < 1e-12) return null;
      return _jetConst(v, order);

    default:
      return null;
  }
}
