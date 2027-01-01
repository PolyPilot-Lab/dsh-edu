part of 'edu_math_expr.dart';

// A finite sample away from singularities cannot establish that cancelling a
// factor preserves a solution, or that an absolute value never changes sign.
// Compare the *operands* that impose restrictions, before any cancellation.
Map<String, _AstNode>? _domainGuards(_AstNode root) {
  final guards = <String, _AstNode>{};
  final keys = <_AstNode, String>{};
  final proof = _EquationProof();
  var unresolved = false;

  void guard(String kind, _AstNode operand) {
    if (kind == 'pole') {
      if (operand case _BinNode(op: _BinOp.mul, :final left, :final right)) {
        guard(kind, left);
        return guard(kind, right);
      }
      // Even a shared pole cannot rescue an identically zero denominator.
      // Keep variable names distinct when checking cancellations such as x-y.
      final exact = proof.constantValue(operand);
      if (exact?.isZero == true) {
        unresolved = true;
        return;
      }
      if (_evalNode(operand, const {}) != null) {
        if ((exact == null && !_nonzeroConstant(operand)) || _unstableConstant(operand)) unresolved = true;
        return;
      }
      if (operand is _FuncNode && (operand.name == 'cos' || operand.name == 'sin')) {
        return guard('pole:${operand.name}', operand.arg);
      }
    } else if (_evalNode(operand, const {}) != null) {
      if (_unstableConstant(operand)) unresolved = true;
      return;
    }
    if (operand case _BinNode(:final op, :final left, :final right)) {
      final r = _evalNode(right, const {});
      if (op == _BinOp.pow) {
        if (kind == 'pole' && r != null && r > 0) return guard('pole', left);
        if (kind == 'sqrt' && r == 2) return guard('abs', left);
      }
      if (op == _BinOp.mul && kind == 'positive') {
        if (r != null && r > 0) return guard(kind, left);
        if ((_evalNode(left, const {}) ?? 0) > 0) return guard(kind, right);
      }
    }
    guards['$kind:${keys[operand]}'] = operand;
  }

  String visit(_AstNode node) {
    final key = switch (node) {
      _NumNode(:final exactText) => '${_Polynomial.parse(node)?.leading ?? exactText}',
      _ConstNode(:final name) || _VarNode(:final name) => name,
      _NegNode(:final operand) => '-(${visit(operand)})',
      _FuncNode(:final name, :final arg) => '$name(${visit(arg)})',
      _NthRootNode(:final degree, :final radicand) => 'root(${visit(degree)},${visit(radicand)})',
      _BinNode(:final op, :final left, :final right) => '${op.name}(${visit(left)},${visit(right)})',
    };
    keys[node] = key;
    switch (node) {
      case _BinNode(op: _BinOp.div, :final right):
        guard('pole', right);
      case _BinNode(op: _BinOp.pow, :final left, :final right):
        final exponent = _evalNode(right, const {});
        if (exponent != null && exponent < 0) guard('pole', left);
        if (exponent == null || exponent.truncateToDouble() != exponent) guard('sqrt', left);
      case _FuncNode(:final name, :final arg):
        switch (name) {
          case 'tan' || 'sec':
            guard('pole:cos', arg);
          case 'cot' || 'csc':
            guard('pole:sin', arg);
          case 'ln' || 'log' || 'log2' || 'log10':
            guard('positive', arg);
          case 'abs' || 'floor' || 'ceil' || 'sqrt' || 'asin' || 'acos':
            guard(name, arg);
        }
      case _NthRootNode(:final degree, :final radicand):
        guard('root:${keys[degree]}', radicand);
      default:
        break;
    }
    return key;
  }

  try {
    visit(root);
    return unresolved ? null : guards;
  } on _PolynomialLimit {
    return null;
  }
}

// In particular, changing a logarithm's base divides by ln(base).
bool _nonzeroConstant(_AstNode node) {
  if (node is _ConstNode) return true;
  if (node is! _FuncNode) return false;
  final arg = _evalExactNode(node.arg);
  if (arg == null) return false;
  if (node.name == 'exp') return true;
  if (arg.isZero || arg.isNegative) return false;
  return switch (node.name) {
    'ln' || 'log' || 'log2' || 'log10' => arg != ExactRational.one,
    'sqrt' => true,
    _ => false,
  };
}

// A rounded constant such as 0.1 + 0.2 - 0.3 can supply a spurious
// nonzero scale at every sample. Compare cancellation with the operands,
// never with a fixed floor that would also reject tiny literal coefficients.
bool _unstableConstant(_AstNode node) {
  switch (node) {
    case _NumNode() || _ConstNode() || _VarNode():
      return false;
    case _NegNode(:final operand):
      return _unstableConstant(operand);
    case _FuncNode(:final arg):
      return _unstableConstant(arg);
    case _NthRootNode(:final degree, :final radicand):
      return _unstableConstant(degree) || _unstableConstant(radicand);
    case _BinNode(:final op, :final left, :final right):
      if (_unstableConstant(left) || _unstableConstant(right)) return true;
      if (op != _BinOp.add && op != _BinOp.sub) return false;
      final a = _evalNode(left, const {});
      final b = _evalNode(right, const {});
      if (a == null || b == null) return false;
      final scale = math.max(a.abs(), b.abs());
      if (scale == 0) return false;
      final sum = op == _BinOp.add ? a + b : a - b;
      if (sum != 0) return sum.abs() <= 1e-12 * scale;
      // Conversely, rounding can erase a genuine difference. Preserve exact zeros.
      try {
        return _Polynomial.parse(node)?.isZero != true;
      } on _PolynomialLimit {
        return true;
      }
  }
}

/// A probe can disprove equivalence, never prove it. For an affine operand
/// a*x+b, evaluation at 0 and 1 locates the exact candidate -b/a. Nonlinear
/// operands or multiple variables can leave a guard unresolved, so an
/// unmatched restriction still goes to self-check even if every probe agrees.
EduMathCheckResult? _checkBoundaries(
  _AstNode expected,
  _AstNode actual,
  List<String> vars,
  double tolerance, {
  bool equation = false,
}) {
  if (equation && (_unstableConstant(expected) || _unstableConstant(actual))) {
    return const EduMathCheckResult(equivalent: null, reason: 'equation constant cancellation');
  }
  final reference = _domainGuards(expected);
  final answer = _domainGuards(actual);
  if (reference == null || answer == null) {
    return const EduMathCheckResult(equivalent: null, reason: 'undefined or unproven domain');
  }
  final zero = {for (final v in vars) v: 0.0};
  final one = {for (final v in vars) v: 1.0};
  var uncertain = false;
  for (final entry in {...reference, ...answer}.entries) {
    final pole = entry.key.startsWith('pole:');
    // An expression may be simplified on the given domain. An equation must
    // preserve solutions in *both* directions, including at excluded points.
    if (pole && !equation && !answer.containsKey(entry.key)) continue;
    final shared = reference.containsKey(entry.key) && answer.containsKey(entry.key);
    if (!shared) uncertain = true;
    if (shared && pole) continue;
    final b = _evalNode(entry.value, zero);
    final atOne = _evalNode(entry.value, one);
    if (b == null || atOne == null || b == atOne) continue;
    final center = -b / (atOne - b);
    final delta = math.max(1.0, center.abs());
    // A trig denominator vanishes at phases kπ or (k+½)π. Probe both
    // signs because sin(x)=1 and sin(x)=-1 lose different solutions.
    final cosine = entry.key.startsWith('pole:cos:');
    final trig = cosine || entry.key.startsWith('pole:sin:');
    final phases = cosine ? [math.pi / 2, -math.pi / 2] : [0.0, math.pi, -math.pi];
    final candidates = trig
        ? [for (final phase in phases) (phase - b) / (atOne - b)]
        : [center, center - delta, center + delta];
    for (final x in candidates) {
      if (!x.isFinite) continue;
      final point = {for (final v in vars) v: x};
      // Direct division sees cos(π/2) as a tiny nonzero float. Apply the
      // same pole convention as the built-in tan/sec and cot/csc evaluators.
      final angle = trig ? _evalNode(entry.value, point) : null;
      final atPole = angle != null && (cosine ? math.cos(angle) : math.sin(angle)).abs() < 1e-14;
      final a = atPole && reference.containsKey(entry.key) ? null : _evalNode(expected, point);
      final b = atPole && answer.containsKey(entry.key) ? null : _evalNode(actual, point);
      if (equation) {
        if ((a == 0) != (b == 0) && (a == null || b == null || (a - b).abs() > tolerance)) {
          return const EduMathCheckResult(equivalent: false, reason: 'equation solution lost at domain boundary');
        }
      } else if (pole && a != null && b == null) {
        return const EduMathCheckResult(equivalent: false, reason: 'answer excludes a point in the original domain');
      } else if (a != null && b != null && !EduMathVerifier._nearlyEqual(a, b, tolerance)) {
        return const EduMathCheckResult(equivalent: false, reason: 'expressions differ across branch boundary');
      }
    }
  }
  return uncertain ? const EduMathCheckResult(equivalent: null, reason: 'unresolved domain or branch') : null;
}

// A large scale or a fine rational increment can hide a whole term within
// the sampling tolerance. Inspect exact input digits even inside opaque calls.
final _precisionLimit = BigInt.from(1 / EduMathVerifier.defaultTolerance);

bool _precisionRisk(_AstNode node) {
  final nested = switch (node) {
    _NegNode(:final operand) => _precisionRisk(operand),
    _FuncNode(:final arg) => _precisionRisk(arg),
    _NthRootNode(:final degree, :final radicand) => _precisionRisk(degree) || _precisionRisk(radicand),
    _BinNode(:final left, :final right) => _precisionRisk(left) || _precisionRisk(right),
    _ => false,
  };
  if (nested) return true;
  final value = _evalExactNode(node);
  return value != null && (value.denominator >= _precisionLimit || value.numerator.abs() >= _precisionLimit);
}

// Only run after domain checks. A single exact counterexample suffices, but
// agreeing probes cannot certify a high-risk expression or cancel a pole.
EduMathCheckResult? _checkExpression(_AstNode left, _AstNode right, List<String> vars) {
  final rootA = left is _FuncNode && left.name == 'sqrt';
  final rootB = right is _FuncNode && right.name == 'sqrt';
  if (rootA || rootB) {
    final a = _evalExactNode(rootA ? left.arg : left);
    final b = _evalExactNode(rootB ? right.arg : right);
    if (a != null && b != null) {
      if ((rootA && a.isNegative) || (rootB && b.isNegative)) {
        return const EduMathCheckResult(equivalent: null, reason: 'negative radicand');
      }
      final sameSquare = (rootA ? a : a * a) == (rootB ? b : b * b);
      return EduMathCheckResult(
        equivalent: sameSquare && !a.isNegative && !b.isNegative,
        exactRational: true,
        reason: 'exact radicands',
      );
    }
  }
  final difference = _BinNode(_BinOp.sub, left, right);
  try {
    // Compare products only on the already checked domain. Unlike the pole
    // set, these products retain every occurrence of a repeated factor.
    final cross = left is _BinNode && left.op == _BinOp.div && right is _BinNode && right.op == _BinOp.div
        ? _BinNode(
            _BinOp.sub,
            _BinNode(_BinOp.mul, left.left, right.right),
            _BinNode(_BinOp.mul, right.left, left.right),
          )
        : difference;
    if (cross != difference && vars.length == 1) {
      final exact = _checkPolynomials(cross.left, cross.right);
      if (exact?.equivalent != null) return exact;
    }
    final proof = _EquationProof();
    final constant = proof.constantValue(cross);
    if (constant != null) {
      return EduMathCheckResult(
        equivalent: constant.isZero,
        exactRational: true,
        reason: 'exact expression difference',
      );
    }
    // Only independent variables may witness a nonzero polynomial coefficient.
    // Opaque calls and reciprocals can have identities between their symbols.
    if (vars.length > 1 && proof._symbols.keys.every(vars.contains)) {
      return const EduMathCheckResult(
        equivalent: false,
        exactRational: true,
        reason: 'nonzero multivariate polynomial',
      );
    }
  } on _PolynomialLimit {
    return const EduMathCheckResult(equivalent: null, reason: 'expression expansion undefined or over budget');
  }
  if (vars.isNotEmpty) {
    const seeds = [1, -1, 2, -2, 0];
    for (var i = 0; i < seeds.length; i++) {
      final point = {
        for (var j = 0; j < vars.length; j++) vars[j]: ExactRational.fromInt(seeds[(i + j) % seeds.length]),
      };
      final value = _evalExactNode(difference, null, point);
      if (value != null && !value.isZero) {
        return const EduMathCheckResult(equivalent: false, exactRational: true, reason: 'exact counterexample');
      }
    }
  }
  // A finite probe set can disprove, but never certify, a remaining
  // multivariate residual. Tiny coefficients can arise from small literals.
  if (vars.length > 1) {
    return const EduMathCheckResult(equivalent: null, reason: 'unproven multivariate expression');
  }
  if (_precisionRisk(left) || _precisionRisk(right)) {
    return const EduMathCheckResult(equivalent: null, reason: 'unresolved expression precision');
  }
  return null;
}
