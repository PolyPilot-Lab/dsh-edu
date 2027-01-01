part of 'edu_math_expr.dart';

// Adjacent integers can have the same double representation. Combine rational
// terms exactly once, before evaluating the remaining terms at each probe.
typedef _ResidualTerms = ({double constant, List<(_AstNode, int)> remaining});

_ResidualTerms? _residualTerms(_BinNode equation) {
  final remaining = <(_AstNode, int)>[];
  var sum = ExactRational.zero;
  bool collect(_AstNode node, int sign) {
    if (node is _NegNode) return collect(node.operand, -sign);
    if (node is _BinNode && (node.op == _BinOp.add || node.op == _BinOp.sub)) {
      return collect(node.left, sign) && collect(node.right, node.op == _BinOp.add ? sign : -sign);
    }
    final value = _evalExactNode(node);
    if (value == null) {
      remaining.add((node, sign));
      return true;
    }
    sum = sign > 0 ? sum + value : sum - value;
    return _checkExactSize(sum) != null;
  }

  return collect(equation, 1) ? (constant: sum.toDouble(), remaining: remaining) : null;
}

// A residual is a sum of products with exact rational coefficients. Variables
// and function calls are independent symbols: a formal identity then holds on
// *every* branch, even if a common factor vanishes at every probe on one side.
// The empty product is 1 and the empty sum is 0.
typedef _Terms = Map<String, ExactRational>;

final class _EquationProof {
  final _symbols = <String, String>{};
  final _restrictions = <String>{};
  final _cosineOf = <String, String>{};

  // Intern calls so a product of nested functions never expands their keys.
  String _id(String name) => _symbols.putIfAbsent(name, () => '${_symbols.length}');

  _Terms _symbol(String name, {bool restricted = false}) {
    final id = _id(name);
    if (restricted) _restrictions.add(id);
    return {id: ExactRational.one};
  }

  static _Terms _constant(ExactRational c) => c.isZero ? {} : {'': c};

  static void _add(_Terms sum, String key, ExactRational value) {
    final coefficient = _boundedCoefficient((sum[key] ?? ExactRational.zero) + value);
    if (coefficient.isZero) {
      sum.remove(key);
    } else {
      sum[key] = coefficient;
      if (sum.length > EduMathExpr.maxAstNodes) throw const _PolynomialLimit();
    }
  }

  _Terms _multiply(_Terms a, _Terms b) {
    if (a.length * b.length > EduMathExpr.maxAstNodes) throw const _PolynomialLimit();
    final product = <String, ExactRational>{};
    for (final x in a.entries) {
      for (final y in b.entries) {
        // Reduce sin(u)^2 to 1-cos(u)^2 for the same exact argument.
        final cosine = _cosineOf[x.key];
        if (cosine != null && x.key == y.key) {
          _add(product, '', x.value * y.value);
          _add(product, '$cosine*$cosine', -x.value * y.value);
          continue;
        }
        final factors = [if (x.key.isNotEmpty) ...x.key.split('*'), if (y.key.isNotEmpty) ...y.key.split('*')];
        if (factors.length > _Polynomial._maxDegree) throw const _PolynomialLimit();
        _add(product, (factors..sort()).join('*'), x.value * y.value);
      }
    }
    return product;
  }

  // Products contain only symbol IDs and '*'. Sorting fixes a unique order
  // for sums, both in function arguments and when factoring out a scale.
  static String _key(_Terms terms, {bool monic = false}) {
    if (terms.isEmpty) return '0';
    final keys = terms.keys.toList()..sort();
    final scale = monic ? terms[keys.first]! : ExactRational.one;
    return [for (final k in keys) '$k=${_boundedCoefficient(terms[k]!.tryDivide(scale)!)}'].join(',');
  }

  _Terms _inverse(_Terms denominator) {
    if (denominator.isEmpty) throw const _PolynomialLimit();
    final scale = denominator[(denominator.keys.toList()..sort()).first]!;
    final reciprocal = _boundedCoefficient(ExactRational.one.tryDivide(scale)!);
    if (denominator.length == 1 && denominator.containsKey('')) return _constant(reciprocal);
    final pole = _symbol('1/(${_key(denominator, monic: true)})', restricted: true);
    return _multiply(_constant(reciprocal), pole);
  }

  static ExactRational? _constantValue(_Terms terms) {
    if (terms.isEmpty) return ExactRational.zero;
    return terms.length == 1 ? terms[''] : null;
  }

  // Includes exact cancellations in expressions with variables or function
  // calls. A nonconstant formal sum does not prove a nonzero value.
  ExactRational? constantValue(_AstNode node) => _evalExactNode(node) ?? _constantValue(_expand(node));

  _Terms _expand(_AstNode node) {
    switch (node) {
      case _NumNode():
        final value = _Polynomial.parse(node)?.leading;
        if (value == null) throw const _PolynomialLimit();
        return _constant(value);
      case _VarNode(:final name) || _ConstNode(:final name):
        return _symbol(name);
      case _NegNode(:final operand):
        return _expand(operand).map((k, v) => MapEntry(k, -v));
      case _BinNode(:final op, :final left, :final right):
        final a = _expand(left);
        final b = _expand(right);
        switch (op) {
          case _BinOp.add || _BinOp.sub:
            for (final term in b.entries) {
              _add(a, term.key, op == _BinOp.add ? term.value : -term.value);
            }
            return a;
          case _BinOp.mul:
            return _multiply(a, b);
          case _BinOp.div:
            return _multiply(a, _inverse(b));
          case _BinOp.pow:
            final exponent = _constantValue(b);
            if (exponent == null || !exponent.isInteger) {
              return _symbol('pow(${_key(a)};${_key(b)})', restricted: true);
            }
            final n = exponent.numerator.abs();
            if (n > BigInt.from(64)) throw const _PolynomialLimit();
            var power = _constant(ExactRational.one);
            for (var i = 0; i < n.toInt(); i++) {
              power = _multiply(power, a);
            }
            return exponent.isNegative ? _inverse(power) : power;
        }
      case _FuncNode(name: 'sqrt', arg: _BinNode(op: _BinOp.pow, :final left, :final right))
          when _evalExactNode(right) == ExactRational.fromInt(2):
        return _expand(_FuncNode('abs', left));
      case _FuncNode(:final name, :final arg):
        final argument = _expand(arg);
        if (argument.isEmpty) {
          if (name == 'sin') return {};
          if (name == 'cos') return _constant(ExactRational.one);
        }
        final key = _key(argument);
        if (name == 'sin') _cosineOf[_id('sin($key)')] = _id('cos($key)');
        if (name == 'tan' || name == 'cot' || name == 'sec' || name == 'csc') {
          final cosine = name == 'tan' || name == 'sec';
          final numerator = name == 'sec' || name == 'csc'
              ? _constant(ExactRational.one)
              : _symbol(cosine ? 'sin($key)' : 'cos($key)');
          return _multiply(numerator, _inverse(_symbol(cosine ? 'cos($key)' : 'sin($key)')));
        }
        final restricted = switch (name) {
          'asin' || 'acos' || 'sqrt' || 'ln' || 'log' || 'log2' || 'log10' => true,
          _ => false,
        };
        return _symbol('$name($key)', restricted: restricted);
      case _NthRootNode(:final degree, :final radicand):
        return _symbol('root(${_key(_expand(degree))};${_key(_expand(radicand))})', restricted: true);
    }
  }

  EduMathCheckResult compare(_AstNode expected, _AstNode actual) {
    try {
      final a = _expand(expected);
      final domain = _restrictions.toSet();
      _restrictions.clear();
      final b = _expand(actual);
      // As for plain polynomials, two constant contradictions cannot earn credit.
      if (_constantValue(a)?.isZero == false && _constantValue(b)?.isZero == false) {
        return const EduMathCheckResult(equivalent: false, reason: 'both equations reduce to false constants');
      }
      // Preserve domain restrictions even when their coefficients cancelled.
      if (domain.length == _restrictions.length &&
          domain.containsAll(_restrictions) &&
          _key(a, monic: true) == _key(b, monic: true)) {
        return const EduMathCheckResult(equivalent: true, reason: 'exactly proportional equation residuals');
      }
      return const EduMathCheckResult(equivalent: null, reason: 'unproven equation equivalence');
    } on _PolynomialLimit {
      return const EduMathCheckResult(equivalent: null, reason: 'equation expansion undefined or over budget');
    }
  }
}
