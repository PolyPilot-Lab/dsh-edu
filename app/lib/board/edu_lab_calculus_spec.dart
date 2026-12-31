// Pure-Dart mathematical specifications and evaluators for DSH-EDU interactive labs:
// - EduLabExprCalculusSpec: universal arbitrary-expression calculus lab
//   (tangent/secant, Riemann sums, Taylor expansion up to order 6, discovery goals)
// - EduLabSignalWaveSpec: signal & wave interactive lab
//   (Fourier harmonic synthesis, Nyquist sampling & aliasing, sliding convolution)
//
// Kept outside lib/ui/ with zero Flutter/UI imports to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;

// ── Self-Contained Math Expression Parser & Exact Taylor-Jet Evaluator ──────

/// Parsed mathematical expression of one variable (`x` or `t`).
///
/// Supports polynomials, `+ - * / ^`, implicit multiplication (`2x`, `3sin(x)`),
/// constants (`pi`, `e`, `tau`), and functions (`sin`, `cos`, `tan`, `asin`,
/// `acos`, `atan`, `sinh`, `cosh`, `tanh`, `exp`, `ln`, `log`, `log10`, `log2`,
/// `sqrt`, `cbrt`, `abs`, `sign`, `floor`, `ceil`).
final class EduMathExpr {
  EduMathExpr._(this.source, this._root);

  final String source;
  final _ExprNode _root;

  /// Parses [raw] into an [EduMathExpr], or returns `null` if invalid.
  static EduMathExpr? tryParse(String raw) {
    final cleaned = _normalizeSource(raw);
    if (cleaned.isEmpty || cleaned.length > 240) return null;
    final tokens = _tokenize(cleaned);
    if (tokens == null || tokens.isEmpty) return null;
    final parser = _ExprParser(tokens);
    final node = parser.parseExpression();
    if (node == null || !parser.isAtEnd) return null;
    return EduMathExpr._(raw.trim(), node);
  }

  /// Evaluates $f(x)$. Returns `double.nan` when undefined or non-finite.
  double eval(double x) {
    if (!x.isFinite) return double.nan;
    final v = _root.eval(x);
    return v.isFinite ? v : double.nan;
  }

  /// Computes exact Taylor coefficients $[c_0, c_1, \dots, c_{\text{order}}]$ at [center]
  /// such that $f(x) \approx \sum_{k=0}^{\text{order}} c_k (x - \text{center})^k$,
  /// using forward-mode truncated Taylor-jet arithmetic (with numerical fallback
  /// at non-smooth corners).
  List<double> taylorCoefficients(double center, int order) {
    final n = order.clamp(0, 6);
    if (!center.isFinite) return List<double>.filled(n + 1, double.nan);
    final jet = _root.evalJet(center, n);
    if (jet != null && jet.every((v) => v.isFinite)) {
      return jet;
    }
    return _numericalTaylorFallback(center, n);
  }

  /// Evaluates the $k$-th derivative $f^{(k)}(x)$ for $k \in [0, 6]$.
  double derivativeAt(double x, {int order = 1}) {
    final k = order.clamp(0, 6);
    if (k == 0) return eval(x);
    final coeffs = taylorCoefficients(x, k);
    if (coeffs.length <= k || !coeffs[k].isFinite) return double.nan;
    return coeffs[k] * _factorial(k);
  }

  List<double> _numericalTaylorFallback(double x0, int order) {
    final y0 = eval(x0);
    if (!y0.isFinite) return List<double>.filled(order + 1, double.nan);
    final coeffs = List<double>.filled(order + 1, double.nan);
    coeffs[0] = y0;
    if (order >= 1) {
      const h = 1e-4;
      final d1 = (-eval(x0 + 2 * h) + 8 * eval(x0 + h) - 8 * eval(x0 - h) + eval(x0 - 2 * h)) / (12 * h);
      coeffs[1] = d1.isFinite ? d1 : double.nan;
    }
    for (var k = 2; k <= order; k++) {
      final h = math.pow(1e-3, 1.0 / k).toDouble().clamp(1e-3, 0.08);
      var sum = 0.0;
      var ok = true;
      for (var j = 0; j <= k; j++) {
        final sign = (k - j).isEven ? 1.0 : -1.0;
        final binom = _binomial(k, j);
        final sample = eval(x0 + (j - k / 2.0) * h);
        if (!sample.isFinite) {
          ok = false;
          break;
        }
        sum += sign * binom * sample;
      }
      if (!ok) break;
      final deriv = sum / math.pow(h, k).toDouble();
      final c = deriv / _factorial(k);
      if (!c.isFinite) break;
      coeffs[k] = c;
    }
    return coeffs;
  }

  static String _normalizeSource(String raw) {
    return raw
        .trim()
        .replaceAll('−', '-')
        .replaceAll('–', '-')
        .replaceAll('×', '*')
        .replaceAll('·', '*')
        .replaceAll('÷', '/')
        .replaceAll('π', 'pi')
        .replaceAll('²', '^2')
        .replaceAll('³', '^3')
        .replaceAll('**', '^');
  }
}

enum _TokKind { number, ident, plus, minus, star, slash, caret, lParen, rParen }

final class _Token {
  const _Token(this.kind, this.text, [this.numValue = 0]);
  final _TokKind kind;
  final String text;
  final double numValue;
}

List<_Token>? _tokenize(String src) {
  final tokens = <_Token>[];
  var i = 0;
  final len = src.length;
  while (i < len) {
    final cu = src.codeUnitAt(i);
    if (cu == 0x20 || cu == 0x09 || cu == 0x0A || cu == 0x0D) {
      i++;
      continue;
    }
    // Number (including scientific notation like 1e-3, but NOT `2e` followed by `^` or end — `2e` is `2 * e`).
    if (_isDigit(cu) || (cu == 0x2E && i + 1 < len && _isDigit(src.codeUnitAt(i + 1)))) {
      final start = i;
      var hasDot = false;
      while (i < len) {
        final c = src.codeUnitAt(i);
        if (_isDigit(c)) {
          i++;
        } else if (c == 0x2E && !hasDot) {
          hasDot = true;
          i++;
        } else {
          break;
        }
      }
      final val = double.tryParse(src.substring(start, i));
      if (val == null || !val.isFinite) return null;
      tokens.add(_Token(_TokKind.number, src.substring(start, i), val));
      continue;
    }
    // Identifier
    if (_isAlpha(cu)) {
      final start = i;
      while (i < len && (_isAlpha(src.codeUnitAt(i)) || _isDigit(src.codeUnitAt(i)))) {
        i++;
      }
      tokens.add(_Token(_TokKind.ident, src.substring(start, i).toLowerCase()));
      continue;
    }
    switch (cu) {
      case 0x2B:
        tokens.add(const _Token(_TokKind.plus, '+'));
      case 0x2D:
        tokens.add(const _Token(_TokKind.minus, '-'));
      case 0x2A:
        tokens.add(const _Token(_TokKind.star, '*'));
      case 0x2F:
        tokens.add(const _Token(_TokKind.slash, '/'));
      case 0x5E:
        tokens.add(const _Token(_TokKind.caret, '^'));
      case 0x28:
        tokens.add(const _Token(_TokKind.lParen, '('));
      case 0x29:
        tokens.add(const _Token(_TokKind.rParen, ')'));
      default:
        return null;
    }
    i++;
  }
  return tokens;
}

bool _isDigit(int cu) => cu >= 0x30 && cu <= 0x39;
bool _isAlpha(int cu) => (cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A) || cu == 0x5F;

const _knownFunctions = {
  'sin',
  'cos',
  'tan',
  'asin',
  'acos',
  'atan',
  'sinh',
  'cosh',
  'tanh',
  'exp',
  'ln',
  'log',
  'log10',
  'log2',
  'sqrt',
  'cbrt',
  'abs',
  'sign',
  'floor',
  'ceil',
};

final class _ExprParser {
  _ExprParser(this._tokens);

  final List<_Token> _tokens;
  int _pos = 0;
  int _depth = 0;
  static const _maxDepth = 36;

  bool get isAtEnd => _pos >= _tokens.length;
  _Token? get _peek => _pos < _tokens.length ? _tokens[_pos] : null;

  bool _match(_TokKind kind) {
    if (_peek?.kind == kind) {
      _pos++;
      return true;
    }
    return false;
  }

  _ExprNode? parseExpression() {
    if (++_depth > _maxDepth) return null;
    final first = _parseTerm();
    if (first == null) return null;
    var left = first;
    while (!isAtEnd) {
      if (_match(_TokKind.plus)) {
        final right = _parseTerm();
        if (right == null) return null;
        left = _BinaryNode(_BinOp.add, left, right);
      } else if (_match(_TokKind.minus)) {
        final right = _parseTerm();
        if (right == null) return null;
        left = _BinaryNode(_BinOp.sub, left, right);
      } else {
        break;
      }
    }
    _depth--;
    return left;
  }

  _ExprNode? _parseTerm() {
    final first = _parseUnary();
    if (first == null) return null;
    var left = first;
    while (!isAtEnd) {
      if (_match(_TokKind.star)) {
        final right = _parseUnary();
        if (right == null) return null;
        left = _BinaryNode(_BinOp.mul, left, right);
      } else if (_match(_TokKind.slash)) {
        final right = _parseUnary();
        if (right == null) return null;
        left = _BinaryNode(_BinOp.div, left, right);
      } else if (_startsImplicitFactor(_peek)) {
        final right = _parseUnary();
        if (right == null) return null;
        left = _BinaryNode(_BinOp.mul, left, right);
      } else {
        break;
      }
    }
    return left;
  }

  bool _startsImplicitFactor(_Token? tok) =>
      tok != null && (tok.kind == _TokKind.lParen || tok.kind == _TokKind.ident);

  _ExprNode? _parseUnary() {
    if (_match(_TokKind.plus)) return _parseUnary();
    if (_match(_TokKind.minus)) {
      final inner = _parseUnary();
      if (inner == null) return null;
      return _NegNode(inner);
    }
    return _parsePower();
  }

  _ExprNode? _parsePower() {
    final base = _parsePrimary();
    if (base == null) return null;
    if (_match(_TokKind.caret)) {
      final exp = _parseUnary();
      if (exp == null) return null;
      return _BinaryNode(_BinOp.pow, base, exp);
    }
    return base;
  }

  _ExprNode? _parsePrimary() {
    final tok = _peek;
    if (tok == null) return null;
    if (tok.kind == _TokKind.number) {
      _pos++;
      return _ConstNode(tok.numValue);
    }
    if (tok.kind == _TokKind.lParen) {
      _pos++;
      final inner = parseExpression();
      if (inner == null || !_match(_TokKind.rParen)) return null;
      return inner;
    }
    if (tok.kind == _TokKind.ident) {
      _pos++;
      final name = tok.text;
      if (name == 'x' || name == 't') return const _VarNode();
      if (name == 'pi') return const _ConstNode(math.pi);
      if (name == 'e') return const _ConstNode(math.e);
      if (name == 'tau') return const _ConstNode(math.pi * 2);
      if (_knownFunctions.contains(name)) {
        if (!_match(_TokKind.lParen)) return null;
        final arg = parseExpression();
        if (arg == null || !_match(_TokKind.rParen)) return null;
        return _FuncNode(name, arg);
      }
      return null;
    }
    return null;
  }
}

sealed class _ExprNode {
  const _ExprNode();
  double eval(double x);

  /// Evaluates Taylor jet `[c_0, ..., c_order]` around `x0`, or `null` if non-smooth/undefined.
  List<double>? evalJet(double x0, int order);
}

final class _ConstNode extends _ExprNode {
  const _ConstNode(this.value);
  final double value;

  @override
  double eval(double x) => value;

  @override
  List<double> evalJet(double x0, int order) {
    final res = List<double>.filled(order + 1, 0.0);
    res[0] = value;
    return res;
  }
}

final class _VarNode extends _ExprNode {
  const _VarNode();

  @override
  double eval(double x) => x;

  @override
  List<double> evalJet(double x0, int order) {
    final res = List<double>.filled(order + 1, 0.0);
    res[0] = x0;
    if (order >= 1) res[1] = 1.0;
    return res;
  }
}

final class _NegNode extends _ExprNode {
  const _NegNode(this.inner);
  final _ExprNode inner;

  @override
  double eval(double x) => -inner.eval(x);

  @override
  List<double>? evalJet(double x0, int order) {
    final a = inner.evalJet(x0, order);
    if (a == null) return null;
    return [for (final v in a) -v];
  }
}

enum _BinOp { add, sub, mul, div, pow }

final class _BinaryNode extends _ExprNode {
  const _BinaryNode(this.op, this.left, this.right);
  final _BinOp op;
  final _ExprNode left;
  final _ExprNode right;

  @override
  double eval(double x) {
    final a = left.eval(x);
    final b = right.eval(x);
    if (!a.isFinite || !b.isFinite) return double.nan;
    return switch (op) {
      _BinOp.add => a + b,
      _BinOp.sub => a - b,
      _BinOp.mul => a * b,
      _BinOp.div => b == 0 ? double.nan : a / b,
      _BinOp.pow => _safePow(a, b),
    };
  }

  @override
  List<double>? evalJet(double x0, int order) {
    final a = left.evalJet(x0, order);
    final b = right.evalJet(x0, order);
    if (a == null || b == null) return null;
    return switch (op) {
      _BinOp.add => [for (var i = 0; i <= order; i++) a[i] + b[i]],
      _BinOp.sub => [for (var i = 0; i <= order; i++) a[i] - b[i]],
      _BinOp.mul => _jetMul(a, b),
      _BinOp.div => _jetDiv(a, b),
      _BinOp.pow => _jetPow(a, b),
    };
  }
}

final class _FuncNode extends _ExprNode {
  const _FuncNode(this.name, this.arg);
  final String name;
  final _ExprNode arg;

  @override
  double eval(double x) {
    final a = arg.eval(x);
    if (!a.isFinite) return double.nan;
    return switch (name) {
      'sin' => math.sin(a),
      'cos' => math.cos(a),
      'tan' => math.tan(a),
      'asin' => a.abs() <= 1.0 ? math.asin(a) : double.nan,
      'acos' => a.abs() <= 1.0 ? math.acos(a) : double.nan,
      'atan' => math.atan(a),
      'sinh' => (math.exp(a) - math.exp(-a)) * 0.5,
      'cosh' => (math.exp(a) + math.exp(-a)) * 0.5,
      'tanh' => _tanh(a),
      'exp' => math.exp(a),
      'ln' || 'log' => a > 0 ? math.log(a) : double.nan,
      'log10' => a > 0 ? math.log(a) / math.ln10 : double.nan,
      'log2' => a > 0 ? math.log(a) / math.ln2 : double.nan,
      'sqrt' => a >= 0 ? math.sqrt(a) : double.nan,
      'cbrt' => a < 0 ? -math.pow(-a, 1.0 / 3.0).toDouble() : math.pow(a, 1.0 / 3.0).toDouble(),
      'abs' => a.abs(),
      'sign' => a > 0 ? 1.0 : (a < 0 ? -1.0 : 0.0),
      'floor' => a.floorToDouble(),
      'ceil' => a.ceilToDouble(),
      _ => double.nan,
    };
  }

  @override
  List<double>? evalJet(double x0, int order) {
    final a = arg.evalJet(x0, order);
    if (a == null) return null;
    switch (name) {
      case 'sin':
        return _jetSinCos(a).$1;
      case 'cos':
        return _jetSinCos(a).$2;
      case 'tan':
        final (s, c) = _jetSinCos(a);
        return _jetDiv(s, c);
      case 'sinh':
        return _jetSinhCosh(a).$1;
      case 'cosh':
        return _jetSinhCosh(a).$2;
      case 'tanh':
        final (s, c) = _jetSinhCosh(a);
        return _jetDiv(s, c);
      case 'exp':
        return _jetExp(a);
      case 'ln':
      case 'log':
        return _jetLn(a);
      case 'log10':
        final j = _jetLn(a);
        return j == null ? null : [for (final v in j) v / math.ln10];
      case 'log2':
        final j = _jetLn(a);
        return j == null ? null : [for (final v in j) v / math.ln2];
      case 'sqrt':
        return _jetSqrt(a);
      case 'atan':
        return _jetAtan(a);
      case 'asin':
        return _jetAsin(a);
      case 'acos':
        final j = _jetAsin(a);
        if (j == null) return null;
        final res = [for (final v in j) -v];
        res[0] = math.pi / 2 - j[0];
        return res;
      case 'abs':
        if (a[0] > 1e-12) return a;
        if (a[0] < -1e-12) return [for (final v in a) -v];
        return null;
      default:
        return null;
    }
  }
}

double _safePow(double a, double b) {
  if (a < 0) {
    final r = b.roundToDouble();
    if ((b - r).abs() < 1e-12) {
      final intExp = r.toInt();
      final p = math.pow(-a, intExp).toDouble();
      return intExp.isOdd ? -p : p;
    }
    return double.nan;
  }
  if (a == 0 && b < 0) return double.nan;
  return math.pow(a, b).toDouble();
}

double _tanh(double a) {
  if (a > 20) return 1.0;
  if (a < -20) return -1.0;
  final e2 = math.exp(2 * a);
  return (e2 - 1) / (e2 + 1);
}

List<double> _jetMul(List<double> a, List<double> b) {
  final n = a.length - 1;
  final c = List<double>.filled(n + 1, 0.0);
  for (var k = 0; k <= n; k++) {
    var sum = 0.0;
    for (var j = 0; j <= k; j++) {
      sum += a[j] * b[k - j];
    }
    c[k] = sum;
  }
  return c;
}

List<double>? _jetDiv(List<double> a, List<double> b) {
  if (b[0].abs() < 1e-14) return null;
  final n = a.length - 1;
  final c = List<double>.filled(n + 1, 0.0);
  for (var k = 0; k <= n; k++) {
    var sum = a[k];
    for (var j = 1; j <= k; j++) {
      sum -= b[j] * c[k - j];
    }
    c[k] = sum / b[0];
  }
  return c;
}

List<double> _jetExp(List<double> a) {
  final n = a.length - 1;
  final c = List<double>.filled(n + 1, 0.0);
  c[0] = math.exp(a[0]);
  for (var k = 1; k <= n; k++) {
    var sum = 0.0;
    for (var j = 1; j <= k; j++) {
      sum += j * a[j] * c[k - j];
    }
    c[k] = sum / k;
  }
  return c;
}

List<double>? _jetLn(List<double> a) {
  if (a[0] <= 1e-14) return null;
  final n = a.length - 1;
  final c = List<double>.filled(n + 1, 0.0);
  c[0] = math.log(a[0]);
  for (var k = 1; k <= n; k++) {
    var sum = k * a[k];
    for (var j = 1; j < k; j++) {
      sum -= j * c[j] * a[k - j];
    }
    c[k] = sum / (k * a[0]);
  }
  return c;
}

(List<double>, List<double>) _jetSinCos(List<double> a) {
  final n = a.length - 1;
  final s = List<double>.filled(n + 1, 0.0);
  final c = List<double>.filled(n + 1, 0.0);
  s[0] = math.sin(a[0]);
  c[0] = math.cos(a[0]);
  for (var k = 1; k <= n; k++) {
    var sumS = 0.0;
    var sumC = 0.0;
    for (var j = 1; j <= k; j++) {
      sumS += j * a[j] * c[k - j];
      sumC -= j * a[j] * s[k - j];
    }
    s[k] = sumS / k;
    c[k] = sumC / k;
  }
  return (s, c);
}

(List<double>, List<double>) _jetSinhCosh(List<double> a) {
  final n = a.length - 1;
  final s = List<double>.filled(n + 1, 0.0);
  final c = List<double>.filled(n + 1, 0.0);
  final ep = math.exp(a[0]);
  final em = math.exp(-a[0]);
  s[0] = (ep - em) * 0.5;
  c[0] = (ep + em) * 0.5;
  for (var k = 1; k <= n; k++) {
    var sumS = 0.0;
    var sumC = 0.0;
    for (var j = 1; j <= k; j++) {
      sumS += j * a[j] * c[k - j];
      sumC += j * a[j] * s[k - j];
    }
    s[k] = sumS / k;
    c[k] = sumC / k;
  }
  return (s, c);
}

List<double>? _jetSqrt(List<double> a) {
  if (a[0] <= 1e-14) return null;
  final n = a.length - 1;
  final c = List<double>.filled(n + 1, 0.0);
  c[0] = math.sqrt(a[0]);
  for (var k = 1; k <= n; k++) {
    var sum = a[k];
    for (var j = 1; j < k; j++) {
      sum -= c[j] * c[k - j];
    }
    c[k] = sum / (2 * c[0]);
  }
  return c;
}

List<double>? _jetAtan(List<double> a) {
  final n = a.length - 1;
  final a2 = _jetMul(a, a);
  final denom = [for (var i = 0; i <= n; i++) a2[i] + (i == 0 ? 1.0 : 0.0)];
  final da = [for (var i = 1; i <= n; i++) i * a[i], 0.0];
  final q = _jetDiv(da, denom);
  if (q == null) return null;
  final res = List<double>.filled(n + 1, 0.0);
  res[0] = math.atan(a[0]);
  for (var k = 1; k <= n; k++) {
    res[k] = q[k - 1] / k;
  }
  return res;
}

List<double>? _jetAsin(List<double> a) {
  if (a[0].abs() >= 1.0 - 1e-12) return null;
  final n = a.length - 1;
  final a2 = _jetMul(a, a);
  final oneMinusA2 = [for (var i = 0; i <= n; i++) (i == 0 ? 1.0 : 0.0) - a2[i]];
  final denom = _jetSqrt(oneMinusA2);
  if (denom == null) return null;
  final da = [for (var i = 1; i <= n; i++) i * a[i], 0.0];
  final q = _jetDiv(da, denom);
  if (q == null) return null;
  final res = List<double>.filled(n + 1, 0.0);
  res[0] = math.asin(a[0]);
  for (var k = 1; k <= n; k++) {
    res[k] = q[k - 1] / k;
  }
  return res;
}

List<double>? _jetPow(List<double> a, List<double> b) {
  final n = a.length - 1;
  final bIsConst = b.skip(1).every((v) => v == 0.0);
  if (bIsConst) {
    final alpha = b[0];
    final rounded = alpha.roundToDouble();
    if ((alpha - rounded).abs() < 1e-12 && rounded.abs() <= 64) {
      final exp = rounded.toInt();
      if (exp == 0) {
        final one = List<double>.filled(n + 1, 0.0);
        one[0] = 1.0;
        return one;
      }
      final pos = _jetPowInt(a, exp.abs());
      if (exp > 0) return pos;
      final one = List<double>.filled(n + 1, 0.0)..[0] = 1.0;
      return _jetDiv(one, pos);
    }
    if (a[0] <= 1e-14) return null;
    final c = List<double>.filled(n + 1, 0.0);
    c[0] = math.pow(a[0], alpha).toDouble();
    for (var k = 1; k <= n; k++) {
      var sum = 0.0;
      for (var j = 1; j <= k; j++) {
        sum += (alpha * j - (k - j)) * a[j] * c[k - j];
      }
      c[k] = sum / (k * a[0]);
    }
    return c;
  }
  final lnA = _jetLn(a);
  if (lnA == null) return null;
  return _jetExp(_jetMul(b, lnA));
}

List<double> _jetPowInt(List<double> base, int exp) {
  final n = base.length - 1;
  var result = List<double>.filled(n + 1, 0.0)..[0] = 1.0;
  var cur = base;
  var e = exp;
  while (e > 0) {
    if (e.isOdd) result = _jetMul(result, cur);
    e >>= 1;
    if (e > 0) cur = _jetMul(cur, cur);
  }
  return result;
}

double _factorial(int k) {
  var res = 1.0;
  for (var i = 2; i <= k; i++) {
    res *= i;
  }
  return res;
}

double _binomial(int n, int k) {
  if (k < 0 || k > n) return 0;
  var r = 1.0;
  for (var i = 1; i <= k; i++) {
    r = r * (n - i + 1) / i;
  }
  return r;
}

// ── 1. Universal Calculus Lab Spec ──────────────────────────────────────────

/// Interactive visualization mode of [EduLabExprCalculusSpec].
enum EduCalculusMode {
  tangent('切线'),
  integral('积分'),
  taylor('泰勒展开');

  const EduCalculusMode(this.label);
  final String label;

  static EduCalculusMode parse(Object? raw, {EduCalculusMode fallback = EduCalculusMode.tangent}) {
    if (raw is! String) return fallback;
    return switch (raw.trim().toLowerCase()) {
      'tangent' || 'derivative' || 'slope' => EduCalculusMode.tangent,
      'integral' || 'riemann' || 'area' => EduCalculusMode.integral,
      'taylor' || 'maclaurin' || 'series' || 'expansion' => EduCalculusMode.taylor,
      _ => fallback,
    };
  }
}

/// Riemann sum sampling point inside each sub-interval.
enum EduRiemannRule {
  left('左'),
  mid('中'),
  right('右');

  const EduRiemannRule(this.label);
  final String label;

  double get sampleT => switch (this) {
    EduRiemannRule.left => 0.0,
    EduRiemannRule.mid => 0.5,
    EduRiemannRule.right => 1.0,
  };
}

/// Universal arbitrary-expression calculus interactive lab spec.
///
/// Supports tangent/secant exploration, Riemann sum integration, Taylor
/// polynomial convergence up to order 6, and optional Predict-Observe-Explain
/// discovery goals (`goalPrompt` + `goalTargetX` ± `goalTolerance`).
final class EduLabExprCalculusSpec {
  EduLabExprCalculusSpec({
    required this.expr,
    this.mode = EduCalculusMode.tangent,
    this.xMin = -4.0,
    this.xMax = 4.0,
    this.at = 1.0,
    this.lower = 0.0,
    this.upper = 2.0,
    int taylorOrder = 3,
    int divisions = 8,
    this.label,
    this.goalPrompt,
    this.goalTargetX,
    double goalTolerance = 0.15,
    this.goalSuccessText,
  })  : assert(xMax > xMin, 'xMax must exceed xMin'),
        taylorOrder = taylorOrder.clamp(1, 6),
        divisions = divisions.clamp(1, 32),
        goalTolerance = goalTolerance.clamp(0.01, 2.0),
        _parsed = EduMathExpr.tryParse(expr);

  final String expr;
  final EduCalculusMode mode;
  final double xMin;
  final double xMax;
  final double at;
  final double lower;
  final double upper;
  final int taylorOrder;
  final int divisions;
  final String? label;
  final String? goalPrompt;
  final double? goalTargetX;
  final double goalTolerance;
  final String? goalSuccessText;

  final EduMathExpr? _parsed;

  String get typeLabel => switch (mode) {
    EduCalculusMode.tangent => '通用微积分 · 切线实验',
    EduCalculusMode.integral => '通用微积分 · 定积分实验',
    EduCalculusMode.taylor => '通用微积分 · 泰勒展开实验',
  };

  bool get isValidExpr => _parsed != null;

  /// Evaluates $f(x)$. Returns `double.nan` when undefined or non-finite.
  double evalY(double x) => _parsed?.eval(x) ?? double.nan;

  /// Evaluates the $k$-th derivative $f^{(k)}(x)$ ($k \in [0, 6]$).
  double derivativeAt(double x, {int order = 1}) => _parsed?.derivativeAt(x, order: order) ?? double.nan;

  /// Evaluates the first derivative $f'(x)$.
  double evalSlope(double x) => derivativeAt(x, order: 1);

  /// Evaluates secant slope $\frac{f(x+h) - f(x)}{h}$.
  double secantSlope(double x, {double h = 0.6}) {
    if (h.abs() < 1e-9) return double.nan;
    final y1 = evalY(x);
    final y2 = evalY(x + h);
    if (!y1.isFinite || !y2.isFinite) return double.nan;
    return (y2 - y1) / h;
  }

  /// Computes Taylor coefficients $[c_0, c_1, \dots, c_n]$ around [center],
  /// where $P_n(x) = \sum_{k=0}^n c_k (x - \text{center})^k$.
  List<double> taylorCoefficients({double? center, int? order}) {
    final p = _parsed;
    if (p == null) return const [];
    return p.taylorCoefficients(center ?? at, (order ?? taylorOrder).clamp(1, 6));
  }

  /// Evaluates the Taylor polynomial $P_{\text{order}}(x)$ expanded around [center].
  double evalTaylor(double x, {double? center, int? order, List<double>? cachedCoeffs}) {
    final c0 = center ?? at;
    final coeffs = cachedCoeffs ?? taylorCoefficients(center: c0, order: order);
    if (coeffs.isEmpty || !coeffs.first.isFinite) return double.nan;
    final dx = x - c0;
    var acc = 0.0;
    for (var k = coeffs.length - 1; k >= 0; k--) {
      final ck = coeffs[k];
      if (!ck.isFinite) return double.nan;
      acc = acc * dx + ck;
    }
    return acc.isFinite ? acc : double.nan;
  }

  /// Formats the Taylor polynomial $P_n(x)$ into a compact display string.
  String formatTaylorPolynomial({double? center, int? order}) {
    final c0 = center ?? at;
    final coeffs = taylorCoefficients(center: c0, order: order);
    if (coeffs.isEmpty || !coeffs.first.isFinite) return '无法展开';
    final nearZeroCenter = c0.abs() < 1e-4;
    final baseVar = nearZeroCenter
        ? 'x'
        : (c0 > 0 ? '(x−${_fmtNum(c0)})' : '(x+${_fmtNum(c0.abs())})');
    final buf = StringBuffer();
    for (var k = 0; k < coeffs.length; k++) {
      final c = coeffs[k];
      if (!c.isFinite || c.abs() < 1e-5) continue;
      final isFirst = buf.isEmpty;
      final sign = c < 0 ? (isFirst ? '−' : ' − ') : (isFirst ? '' : ' + ');
      final mag = c.abs();
      final showCoeff = k == 0 || (mag - 1.0).abs() > 1e-4;
      final coeffStr = showCoeff ? _fmtNum(mag, digits: 2) : '';
      final powerStr = switch (k) {
        0 => '',
        1 => baseVar,
        2 => '$baseVar²',
        3 => '$baseVar³',
        _ => '$baseVar^$k',
      };
      buf.write('$sign$coeffStr$powerStr');
    }
    return buf.isEmpty ? '0' : buf.toString();
  }

  /// Computes a Riemann sum estimate of $\int_{\text{lower}}^{\text{upper}} f(x)\,dx$.
  double riemannSum({
    int? divisions,
    EduRiemannRule rule = EduRiemannRule.mid,
    double? lower,
    double? upper,
  }) {
    final a = lower ?? this.lower;
    final b = upper ?? this.upper;
    if ((b - a).abs() < 1e-12) return 0.0;
    final n = (divisions ?? this.divisions).clamp(1, 32);
    final dx = (b - a) / n;
    final t = rule.sampleT;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final y = evalY(a + (i + t) * dx);
      if (!y.isFinite) return double.nan;
      sum += y * dx;
    }
    return sum;
  }

  /// High-accuracy numerical reference integral via composite Simpson's rule.
  double referenceIntegral({double? lower, double? upper, int panels = 200}) {
    final a = lower ?? this.lower;
    final b = upper ?? this.upper;
    if ((b - a).abs() < 1e-12) return 0.0;
    final m = panels.isEven ? panels.clamp(4, 1000) : (panels + 1).clamp(4, 1000);
    final h = (b - a) / m;
    final fa = evalY(a);
    final fb = evalY(b);
    if (!fa.isFinite || !fb.isFinite) return double.nan;
    var sum = fa + fb;
    for (var i = 1; i < m; i++) {
      final y = evalY(a + i * h);
      if (!y.isFinite) return double.nan;
      sum += (i.isOdd ? 4.0 : 2.0) * y;
    }
    return sum * h / 3.0;
  }

  /// Returns `true` when [currentX] falls within [goalTolerance] of [goalTargetX].
  bool isGoalSatisfied(double currentX) {
    final target = goalTargetX;
    if (target == null || !currentX.isFinite) return false;
    return (currentX - target).abs() <= goalTolerance;
  }

  /// Display text for the achievement badge once the discovery goal is reached.
  String get resolvedGoalSuccessText {
    if (goalSuccessText != null && goalSuccessText!.trim().isNotEmpty) {
      return goalSuccessText!.trim();
    }
    final prompt = goalPrompt ?? '';
    if (prompt.contains('驻点')) return '找到驻点！';
    if (prompt.contains('极值')) return '找到极值点！';
    if (prompt.contains('拐点')) return '找到拐点！';
    if (prompt.contains('零点') || prompt.contains('根')) return '找到零点！';
    return '达成探索目标！';
  }

  /// Parses JSON/Map specification accepting `type: "expr_calculus" | "taylor" | "calculus"`.
  static EduLabExprCalculusSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase() ?? '';
    if (rawType.isNotEmpty &&
        rawType != 'expr_calculus' &&
        rawType != 'taylor' &&
        rawType != 'calculus') {
      return null;
    }
    final expr = _str(map['expr'] ?? map['fn'] ?? map['function'] ?? map['f']);
    if (expr == null || EduMathExpr.tryParse(expr) == null) return null;

    final defaultMode = rawType == 'taylor' ? EduCalculusMode.taylor : EduCalculusMode.tangent;
    final mode = EduCalculusMode.parse(map['mode'], fallback: defaultMode);

    final defaultAt = mode == EduCalculusMode.taylor ? 0.0 : 1.0;
    final atRaw = _num(map['at'] ?? map['x0'] ?? map['center'] ?? map['x'], fallback: defaultAt).clamp(-20.0, 20.0);
    final lowerRaw = _num(map['lower'] ?? map['a'], fallback: 0.0).clamp(-20.0, 20.0);
    final upperRaw = _num(map['upper'] ?? map['b'], fallback: 2.0).clamp(-20.0, 20.0);

    var xMin = _num(map['xMin'] ?? map['x_min'] ?? map['minX'], fallback: -4.0).clamp(-50.0, 50.0);
    var xMax = _num(map['xMax'] ?? map['x_max'] ?? map['maxX'], fallback: 4.0).clamp(-50.0, 50.0);
    if (xMax < xMin) {
      final tmp = xMin;
      xMin = xMax;
      xMax = tmp;
    }
    if ((xMax - xMin).abs() < 0.5) {
      xMin -= 2.0;
      xMax += 2.0;
    }

    // Ensure initial focal points stay inside [xMin, xMax].
    final goalTargetX = _optNum(
      map['goalTargetX'] ?? map['goal_target_x'] ?? map['targetX'] ?? map['target_x'],
    );
    final pointsToCover = [
      atRaw,
      lowerRaw,
      upperRaw,
      ?goalTargetX,
    ];
    for (final p in pointsToCover) {
      if (p < xMin) xMin = (p - 1.0).floorToDouble();
      if (p > xMax) xMax = (p + 1.0).ceilToDouble();
    }

    final taylorOrder = _num(
      map['taylorOrder'] ?? map['taylor_order'] ?? map['order'] ?? map['degree'],
      fallback: 3,
    ).round().clamp(1, 6);
    final divisions = _num(map['divisions'] ?? map['n'], fallback: 8).round().clamp(1, 32);
    final goalTolerance = _num(
      map['goalTolerance'] ?? map['goal_tolerance'] ?? map['tolerance'],
      fallback: 0.15,
    ).clamp(0.01, 2.0);

    return EduLabExprCalculusSpec(
      expr: expr,
      mode: mode,
      xMin: xMin,
      xMax: xMax,
      at: atRaw.clamp(xMin, xMax),
      lower: lowerRaw.clamp(xMin, xMax),
      upper: upperRaw.clamp(xMin, xMax),
      taylorOrder: taylorOrder,
      divisions: divisions,
      label: _str(map['label'] ?? map['title']),
      goalPrompt: _str(map['goalPrompt'] ?? map['goal_prompt'] ?? map['goal']),
      goalTargetX: goalTargetX,
      goalTolerance: goalTolerance,
      goalSuccessText: _str(map['goalSuccessText'] ?? map['goal_success_text']),
    );
  }
}

// ── 2. Signal & Wave Interactive Lab Spec ───────────────────────────────────

/// Interactive mode of [EduLabSignalWaveSpec].
enum EduSignalWaveMode {
  fourier('傅里叶合成'),
  sampling('采样与混叠'),
  convolution('滑动卷积');

  const EduSignalWaveMode(this.label);
  final String label;

  static EduSignalWaveMode parse(Object? raw, {EduSignalWaveMode fallback = EduSignalWaveMode.fourier}) {
    if (raw is! String) return fallback;
    return switch (raw.trim().toLowerCase()) {
      'fourier' || 'harmonic' || 'harmonics' || 'synthesis' => EduSignalWaveMode.fourier,
      'sampling' || 'nyquist' || 'aliasing' || 'alias' => EduSignalWaveMode.sampling,
      'convolution' || 'conv' || 'slide' => EduSignalWaveMode.convolution,
      _ => fallback,
    };
  }
}

/// Target periodic waveform for Fourier harmonic synthesis.
enum EduFourierWaveform {
  square('方波'),
  sawtooth('锯齿波'),
  triangle('三角波');

  const EduFourierWaveform(this.label);
  final String label;

  static EduFourierWaveform parse(Object? raw) {
    if (raw is! String) return EduFourierWaveform.square;
    return switch (raw.trim().toLowerCase()) {
      'sawtooth' || 'saw' => EduFourierWaveform.sawtooth,
      'triangle' || 'tri' => EduFourierWaveform.triangle,
      _ => EduFourierWaveform.square,
    };
  }
}

/// Compactly supported pulse kernel shape for sliding convolution.
enum EduPulseShape {
  rect('矩形'),
  triangle('三角'),
  expDecay('指数');

  const EduPulseShape(this.label);
  final String label;

  static EduPulseShape parse(Object? raw) {
    if (raw is! String) return EduPulseShape.rect;
    return switch (raw.trim().toLowerCase()) {
      'triangle' || 'tri' => EduPulseShape.triangle,
      'exp' || 'exp_decay' || 'expdecay' || 'decay' => EduPulseShape.expDecay,
      _ => EduPulseShape.rect,
    };
  }
}

/// Signal & Wave interactive lab spec supporting:
/// - `fourier`: harmonic synthesis of square/sawtooth/triangle waves ($N = 1..15$)
/// - `sampling`: Nyquist sampling rate vs signal frequency with real-time aliasing detection
/// - `convolution`: two pulses sliding with exact overlap area & output trace
final class EduLabSignalWaveSpec {
  const EduLabSignalWaveSpec({
    this.mode = EduSignalWaveMode.fourier,
    this.waveform = EduFourierWaveform.square,
    int harmonics = 5,
    double signalFreq = 2.0,
    double sampleRate = 3.0,
    this.kernelA = EduPulseShape.rect,
    this.kernelB = EduPulseShape.rect,
    double pulseWidthA = 2.0,
    double pulseWidthB = 2.0,
    double initialShift = 0.0,
    this.label,
    this.goalPrompt,
  })  : harmonics = harmonics < 1 ? 1 : (harmonics > 15 ? 15 : harmonics),
        signalFreq = signalFreq < 0.5 ? 0.5 : (signalFreq > 10.0 ? 10.0 : signalFreq),
        sampleRate = sampleRate < 1.0 ? 1.0 : (sampleRate > 24.0 ? 24.0 : sampleRate),
        pulseWidthA = pulseWidthA < 0.5 ? 0.5 : (pulseWidthA > 4.0 ? 4.0 : pulseWidthA),
        pulseWidthB = pulseWidthB < 0.5 ? 0.5 : (pulseWidthB > 4.0 ? 4.0 : pulseWidthB),
        initialShift = initialShift < -4.0 ? -4.0 : (initialShift > 4.0 ? 4.0 : initialShift);

  final EduSignalWaveMode mode;
  final EduFourierWaveform waveform;
  final int harmonics;
  final double signalFreq;
  final double sampleRate;
  final EduPulseShape kernelA;
  final EduPulseShape kernelB;
  final double pulseWidthA;
  final double pulseWidthB;
  final double initialShift;
  final String? label;
  final String? goalPrompt;

  String get typeLabel => switch (mode) {
    EduSignalWaveMode.fourier => '傅里叶谐波合成实验',
    EduSignalWaveMode.sampling => '奈奎斯特采样与混叠实验',
    EduSignalWaveMode.convolution => '滑动卷积可视化实验',
  };

  // ── Fourier Synthesis Math ────────────────────────────────────────────────

  /// Ideal periodic waveform value at angle [t] (period $2\pi$).
  double idealWaveform(double t, {EduFourierWaveform? form}) {
    final w = form ?? waveform;
    // Wrap t to (-pi, pi].
    var phase = (t + math.pi) % (2 * math.pi);
    if (phase < 0) phase += 2 * math.pi;
    phase -= math.pi;
    return switch (w) {
      EduFourierWaveform.square => phase.abs() < 1e-9 || (phase.abs() - math.pi).abs() < 1e-9
          ? 0.0
          : (phase > 0 ? 1.0 : -1.0),
      EduFourierWaveform.sawtooth => phase / math.pi,
      EduFourierWaveform.triangle => (2.0 / math.pi) * math.asin(math.sin(t)),
    };
  }

  /// Evaluates the $N$-term Fourier partial sum $S_N(t)$ for [form].
  double fourierSum(double t, {int? n, EduFourierWaveform? form}) {
    final terms = (n ?? harmonics).clamp(1, 15);
    final w = form ?? waveform;
    var sum = 0.0;
    switch (w) {
      case EduFourierWaveform.square:
        for (var k = 1; k <= terms; k++) {
          final m = 2 * k - 1;
          sum += math.sin(m * t) / m;
        }
        return (4.0 / math.pi) * sum;
      case EduFourierWaveform.sawtooth:
        for (var k = 1; k <= terms; k++) {
          final sign = k.isOdd ? 1.0 : -1.0;
          sum += sign * math.sin(k * t) / k;
        }
        return (2.0 / math.pi) * sum;
      case EduFourierWaveform.triangle:
        for (var k = 1; k <= terms; k++) {
          final m = 2 * k - 1;
          final sign = k.isOdd ? 1.0 : -1.0;
          sum += sign * math.sin(m * t) / (m * m);
        }
        return (8.0 / (math.pi * math.pi)) * sum;
    }
  }

  /// Highest harmonic multiple included in an $N$-term sum.
  int maxHarmonicOrder({int? n, EduFourierWaveform? form}) {
    final terms = (n ?? harmonics).clamp(1, 15);
    return switch (form ?? waveform) {
      EduFourierWaveform.sawtooth => terms,
      EduFourierWaveform.square || EduFourierWaveform.triangle => 2 * terms - 1,
    };
  }

  /// RMS error between $S_N(t)$ and the ideal waveform over $[-\pi, \pi]$.
  double fourierRmsError({int? n, EduFourierWaveform? form, int samples = 240}) {
    var sqSum = 0.0;
    for (var i = 0; i < samples; i++) {
      final t = -math.pi + (i + 0.5) * (2 * math.pi / samples);
      final diff = fourierSum(t, n: n, form: form) - idealWaveform(t, form: form);
      sqSum += diff * diff;
    }
    return math.sqrt(sqSum / samples);
  }

  // ── Nyquist Sampling & Aliasing Math ──────────────────────────────────────

  /// Minimum Nyquist rate $2 f_m$ required to avoid aliasing.
  double nyquistRate({double? fSignal}) => 2.0 * (fSignal ?? signalFreq);

  /// Returns `true` when sampling violates Nyquist ($f_s < 2 f_m$).
  bool isAliased({double? fSignal, double? fSample}) {
    final fm = fSignal ?? signalFreq;
    final fs = fSample ?? sampleRate;
    return fs < 2.0 * fm - 1e-9;
  }

  /// Apparent reconstructed frequency $f_{\text{alias}} \in [0, f_s / 2]$
  /// produced by sampling $\cos(2\pi f_m t)$ at rate $f_s$.
  double aliasedFrequency({double? fSignal, double? fSample}) {
    final fm = fSignal ?? signalFreq;
    final fs = fSample ?? sampleRate;
    if (fs <= 0) return 0.0;
    final r = fm % fs;
    return r <= fs * 0.5 ? r : fs - r;
  }

  /// Evaluates the continuous original signal $\cos(2\pi f_m t)$.
  double evalSignal(double t, {double? fSignal}) => math.cos(2 * math.pi * (fSignal ?? signalFreq) * t);

  /// Evaluates the aliased reconstructed wave $\cos(2\pi f_{\text{alias}} t)$.
  double evalAliasedSignal(double t, {double? fSignal, double? fSample}) {
    final fa = aliasedFrequency(fSignal: fSignal, fSample: fSample);
    return math.cos(2 * math.pi * fa * t);
  }

  /// Generates sample timestamps $t_k = k / f_s$ inside `[0, duration]`.
  List<double> sampleTimes({double? fSample, double duration = 1.0}) {
    final fs = (fSample ?? sampleRate).clamp(0.5, 64.0);
    final count = (duration * fs).floor() + 1;
    return [
      for (var k = 0; k < count; k++)
        if (k / fs <= duration + 1e-9) k / fs,
    ];
  }

  // ── Sliding Convolution Math ──────────────────────────────────────────────

  /// Evaluates pulse kernel [shape] of width [width] at [t].
  static double evalPulse(double t, EduPulseShape shape, double width) {
    final w = width.clamp(0.5, 4.0);
    final half = w * 0.5;
    return switch (shape) {
      EduPulseShape.rect => t.abs() <= half + 1e-12 ? 1.0 : 0.0,
      EduPulseShape.triangle => t.abs() <= half ? math.max(0.0, 1.0 - t.abs() / half) : 0.0,
      EduPulseShape.expDecay => (t >= -1e-12 && t <= w + 1e-12) ? math.exp(-3.0 * t.clamp(0.0, w) / w) : 0.0,
    };
  }

  static List<double> _pulseBreakpoints(EduPulseShape shape, double width) {
    final half = width * 0.5;
    return switch (shape) {
      EduPulseShape.rect => [-half, half],
      EduPulseShape.triangle => [-half, 0.0, half],
      EduPulseShape.expDecay => [0.0, width],
    };
  }

  /// Evaluates $f(u)$ (fixed pulse `kernelA`).
  double evalKernelA(double u, {EduPulseShape? shapeA, double? widthA}) =>
      evalPulse(u, shapeA ?? kernelA, widthA ?? pulseWidthA);

  /// Evaluates $g(\tau - u)$ (flipped & shifted pulse `kernelB`).
  double evalShiftedKernelB(double u, double tau, {EduPulseShape? shapeB, double? widthB}) =>
      evalPulse(tau - u, shapeB ?? kernelB, widthB ?? pulseWidthB);

  /// Evaluates exact convolution overlap integral $(f * g)(\tau) = \int f(u) g(\tau - u)\,du$
  /// by splitting integration at all piecewise breakpoints and applying composite Simpson's rule.
  double convolutionAt(
    double tau, {
    EduPulseShape? shapeA,
    EduPulseShape? shapeB,
    double? widthA,
    double? widthB,
  }) {
    final sA = shapeA ?? kernelA;
    final sB = shapeB ?? kernelB;
    final wA = (widthA ?? pulseWidthA).clamp(0.5, 4.0);
    final wB = (widthB ?? pulseWidthB).clamp(0.5, 4.0);

    final bpA = _pulseBreakpoints(sA, wA);
    final bpB = _pulseBreakpoints(sB, wB);
    final loA = bpA.first;
    final hiA = bpA.last;
    final loB = tau - bpB.last;
    final hiB = tau - bpB.first;

    final start = math.max(loA, loB);
    final end = math.min(hiA, hiB);
    if (end <= start + 1e-12) return 0.0;

    // Closed-form exact overlap for rect * rect.
    if (sA == EduPulseShape.rect && sB == EduPulseShape.rect) {
      return end - start;
    }

    // Collect interior breakpoints so every sub-segment is smooth C^infinity.
    final cuts = <double>[start, end];
    for (final p in bpA) {
      if (p > start + 1e-12 && p < end - 1e-12) cuts.add(p);
    }
    for (final p in bpB) {
      final mapped = tau - p;
      if (mapped > start + 1e-12 && mapped < end - 1e-12) cuts.add(mapped);
    }
    cuts.sort();

    // Evaluate integrand safely inside the open segment (avoiding jump edges).
    double integrand(double u) => evalPulse(u, sA, wA) * evalPulse(tau - u, sB, wB);

    var total = 0.0;
    const subPanels = 16; // Even integer for Simpson's rule.
    for (var seg = 0; seg < cuts.length - 1; seg++) {
      final a = cuts[seg];
      final b = cuts[seg + 1];
      if (b - a < 1e-12) continue;
      final h = (b - a) / subPanels;
      // Nudge endpoints inward by 1e-11 so piecewise jump endpoints stay inside [a, b].
      final eps = math.min(1e-11, h * 0.01);
      var sum = integrand(a + eps) + integrand(b - eps);
      for (var i = 1; i < subPanels; i++) {
        sum += (i.isOdd ? 4.0 : 2.0) * integrand(a + i * h);
      }
      total += sum * h / 3.0;
    }
    return total;
  }

  /// Parses JSON/Map specification accepting `type: "signal_wave" | "fourier" | "sampling" | "convolution"`.
  static EduLabSignalWaveSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase() ?? '';
    if (rawType.isNotEmpty &&
        rawType != 'signal_wave' &&
        rawType != 'fourier' &&
        rawType != 'sampling' &&
        rawType != 'convolution') {
      return null;
    }
    final fallbackMode = switch (rawType) {
      'sampling' => EduSignalWaveMode.sampling,
      'convolution' => EduSignalWaveMode.convolution,
      _ => EduSignalWaveMode.fourier,
    };
    final mode = EduSignalWaveMode.parse(map['mode'], fallback: fallbackMode);
    final waveform = EduFourierWaveform.parse(map['waveform'] ?? map['wave'] ?? map['shape']);
    final harmonics = _num(map['harmonics'] ?? map['n'] ?? map['N'], fallback: 5).round().clamp(1, 15);
    final signalFreq = _num(
      map['fSignal'] ?? map['signalFreq'] ?? map['f_signal'] ?? map['fm'] ?? map['f_m'],
      fallback: 2.0,
    ).clamp(0.5, 10.0);
    final sampleRate = _num(
      map['fSample'] ?? map['sampleRate'] ?? map['f_sample'] ?? map['fs'] ?? map['f_s'],
      fallback: 3.0,
    ).clamp(1.0, 24.0);
    final kernelA = EduPulseShape.parse(map['kernelA'] ?? map['pulseA'] ?? map['f']);
    final kernelB = EduPulseShape.parse(map['kernelB'] ?? map['pulseB'] ?? map['g']);
    final widthA = _num(map['pulseWidthA'] ?? map['widthA'], fallback: 2.0).clamp(0.5, 4.0);
    final widthB = _num(map['pulseWidthB'] ?? map['widthB'], fallback: 2.0).clamp(0.5, 4.0);
    final initialShift = _num(
      map['initialShift'] ?? map['shift'] ?? map['tau'],
      fallback: 0.0,
    ).clamp(-4.0, 4.0);

    return EduLabSignalWaveSpec(
      mode: mode,
      waveform: waveform,
      harmonics: harmonics,
      signalFreq: signalFreq,
      sampleRate: sampleRate,
      kernelA: kernelA,
      kernelB: kernelB,
      pulseWidthA: widthA,
      pulseWidthB: widthB,
      initialShift: initialShift,
      label: _str(map['label'] ?? map['title']),
      goalPrompt: _str(map['goalPrompt'] ?? map['goal_prompt'] ?? map['goal']),
    );
  }
}

// ── Shared Parsing / Formatting Helpers ─────────────────────────────────────

String? _str(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

double _num(Object? raw, {required double fallback}) {
  if (raw is num && raw.isFinite) return raw.toDouble();
  if (raw is String) {
    final parsed = double.tryParse(raw.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return fallback;
}

double? _optNum(Object? raw) {
  if (raw is num && raw.isFinite) return raw.toDouble();
  if (raw is String) {
    final parsed = double.tryParse(raw.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

String _fmtNum(double v, {int digits = 2}) {
  if ((v - v.roundToDouble()).abs() < 1e-6) return v.round().toString();
  final fixed = v.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}
