part of 'edu_math_expr.dart';

// Only an exact zero on the opposite side lets us replace sqrt(P) by P
// without squaring an equation or admitting extraneous solutions.
_AstNode? _zeroOperand(_AstNode difference) {
  if (difference case _BinNode(op: _BinOp.sub, :final left, :final right)) {
    if (right is _NumNode && right.value == 0 && _Polynomial.parse(right)?.isZero == true) return left;
    if (left is _NumNode && left.value == 0 && _Polynomial.parse(left)?.isZero == true) return right;
  }
  return null;
}

// Polynomial numerator factors can introduce roots arbitrarily far outside
// the samples. Agreement alone proves nothing about the remaining factors.
_Polynomial _polynomialFactors(_AstNode node) => switch (node) {
  _BinNode(op: _BinOp.mul, :final left, :final right) => _polynomialFactors(left) * _polynomialFactors(right),
  _BinNode(op: _BinOp.div, :final left) => _polynomialFactors(left),
  _NegNode(:final operand) => _polynomialFactors(operand),
  _ => _Polynomial.parse(node) ?? _Polynomial([ExactRational.one]),
};

// A small leading term can hide an arbitrarily distant root from sampling.
// Compare low-degree polynomials exactly, preserving the parser's bit budget.
// Non-polynomial syntax falls through to domain checks. Budget exhaustion must
// instead require self-check, since rounding could erase that same term.
EduMathCheckResult? _checkPolynomials(_AstNode expected, _AstNode actual, {bool equation = false}) {
  try {
    final lhs = equation ? _zeroOperand(expected) : null;
    final rhs = equation ? _zeroOperand(actual) : null;
    final a = _Polynomial.parse(lhs is _FuncNode && lhs.name == 'sqrt' ? lhs.arg : expected);
    final b = _Polynomial.parse(rhs is _FuncNode && rhs.name == 'sqrt' ? rhs.arg : actual);
    if (a == null || b == null) {
      if (a == null && b == null && lhs != null && rhs != null) {
        final f = _polynomialFactors(lhs);
        final g = _polynomialFactors(rhs);
        if ((f.degree > 0 || g.degree > 0) && !f.sameRealRoots(g)) {
          return const EduMathCheckResult(equivalent: null, reason: 'unresolved equation factors');
        }
      }
      return null;
    }
    final equal = equation ? a.sameRealRoots(b) : a.sameCoefficients(b);
    return EduMathCheckResult(
      equivalent: equal,
      exactRational: true,
      reason: equation ? 'exact real root set comparison' : 'exact polynomial coefficient comparison',
    );
  } on _PolynomialLimit {
    return const EduMathCheckResult(equivalent: null, reason: 'exact polynomial budget exceeded');
  }
}

final class _PolynomialLimit implements Exception {
  const _PolynomialLimit();
}

ExactRational _boundedCoefficient(ExactRational x) => _checkExactSize(x) ?? (throw const _PolynomialLimit());

/// Coefficients in ascending powers of the single variable. Zero is `[0]`.
final class _Polynomial {
  _Polynomial(this.coefficients) {
    while (coefficients.length > 1 && coefficients.last.isZero) {
      coefficients.removeLast();
    }
  }

  final List<ExactRational> coefficients;
  static const _maxDegree = 12;
  int get degree => coefficients.length - 1;
  ExactRational get leading => coefficients.last;
  bool get isZero => degree == 0 && leading.isZero;

  static _Polynomial? parse(_AstNode node) {
    switch (node) {
      case _NumNode(:final exactText):
        if (exactText == null) return null;
        final parts = exactText.split('E');
        var number = ExactRational.tryParse(parts.first);
        if (number == null) return null;
        if (parts.length == 2) {
          final exponent = int.tryParse(parts.last);
          if (exponent == null || exponent < -_maxExactBitLength || exponent > _maxExactBitLength) {
            throw const _PolynomialLimit();
          }
          number *= ExactRational.fromInt(10).tryPowInt(exponent)!;
        }
        return _Polynomial([_boundedCoefficient(number)]);
      case _VarNode():
        return _Polynomial([ExactRational.zero, ExactRational.one]);
      case _NegNode(:final operand):
        final p = parse(operand);
        return p == null ? null : -p;
      case _BinNode(:final op, :final left, :final right):
        final a = parse(left);
        final b = parse(right);
        if (a == null || b == null) return null;
        switch (op) {
          case _BinOp.add:
            return a + b;
          case _BinOp.sub:
            return a - b;
          case _BinOp.mul:
            return a * b;
          case _BinOp.div:
            if (b.degree != 0 || b.isZero) return null;
            return _Polynomial([for (final c in a.coefficients) _boundedCoefficient(c.tryDivide(b.leading)!)]);
          case _BinOp.pow:
            if (b.degree != 0 || !b.leading.isInteger || b.leading.isNegative) return null;
            if (b.leading.numerator > BigInt.from(64)) throw const _PolynomialLimit();
            final n = b.leading.numerator.toInt();
            if (a.degree * n > _maxDegree) throw const _PolynomialLimit();
            var result = _Polynomial([ExactRational.one]);
            for (var i = 0; i < n; i++) {
              result *= a;
            }
            return result;
        }
      default:
        return null;
    }
  }

  _Polynomial operator -() => _Polynomial([for (final c in coefficients) -c]);
  _Polynomial operator -(_Polynomial other) => this + (-other);

  _Polynomial operator +(_Polynomial other) {
    final sum = List.filled(math.max(degree, other.degree) + 1, ExactRational.zero, growable: true);
    sum.setAll(0, coefficients);
    for (var i = 0; i <= other.degree; i++) {
      sum[i] = _boundedCoefficient(sum[i] + other.coefficients[i]);
    }
    return _Polynomial(sum);
  }

  _Polynomial operator *(_Polynomial other) {
    if (degree + other.degree > _maxDegree) throw const _PolynomialLimit();
    final product = List.filled(degree + other.degree + 1, ExactRational.zero, growable: true);
    for (var i = 0; i <= degree; i++) {
      for (var j = 0; j <= other.degree; j++) {
        product[i + j] = _boundedCoefficient(product[i + j] + coefficients[i] * other.coefficients[j]);
      }
    }
    return _Polynomial(product);
  }

  bool sameCoefficients(_Polynomial other) {
    if (degree != other.degree) return false;
    for (var i = 0; i <= degree; i++) {
      if (coefficients[i] != other.coefficients[i]) return false;
    }
    return true;
  }

  _Polynomial _remainder(_Polynomial divisor) {
    final r = coefficients.toList();
    for (var i = degree; i >= divisor.degree; i--) {
      final scale = r.removeLast().tryDivide(divisor.leading)!;
      for (var j = 0; j < divisor.degree; j++) {
        final k = i - divisor.degree + j;
        r[k] = _boundedCoefficient(r[k] - scale * divisor.coefficients[j]);
      }
    }
    // Dense remainders can grow exponentially. Positive rescaling preserves
    // both the common roots and the signs needed for the next Sturm step.
    final result = _Polynomial(r.isEmpty ? [ExactRational.zero] : r);
    if (!result.isZero) {
      final scale = result.leading.isNegative ? -result.leading : result.leading;
      for (var i = 0; i < r.length; i++) {
        r[i] = _boundedCoefficient(r[i].tryDivide(scale)!);
      }
    }
    return result;
  }

  // The last term is a GCD up to a nonzero scale. Starting with p and p'
  // gives a Sturm chain, where sign changes at ±infinity count distinct roots.
  Iterable<_Polynomial> _chain(_Polynomial next) sync* {
    var p = this;
    yield p;
    while (!next.isZero) {
      yield next;
      (p, next) = (next, -p._remainder(next));
    }
  }

  int _realRootCount() {
    if (degree == 0) return 0;
    final derivative = _Polynomial([
      for (var i = 1; i <= degree; i++) _boundedCoefficient(coefficients[i] * ExactRational.fromInt(i)),
    ]);
    final chain = _chain(derivative).toList();
    int changes({required bool negativeInfinity}) {
      bool? previous;
      var count = 0;
      for (final term in chain) {
        final negative = term.leading.isNegative != (negativeInfinity && term.degree.isOdd);
        if (previous != null && previous != negative) count++;
        previous = negative;
      }
      return count;
    }

    return changes(negativeInfinity: true) - changes(negativeInfinity: false);
  }

  bool sameRealRoots(_Polynomial other) {
    if (isZero || other.isZero) return isZero && other.isZero;
    // A redundant 0*x must not turn contradictory constants into a pass.
    if (degree == 0 && other.degree == 0) return false;
    final gcd = _chain(other).last;
    if (gcd.degree == degree && gcd.degree == other.degree) return true;
    final common = gcd._realRootCount();
    return common == _realRootCount() && common == other._realRootCount();
  }
}
