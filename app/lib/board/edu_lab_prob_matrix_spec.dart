// Pure Dart data models & exact math engines for the DSH-EDU Probability &
// Statistics Lab (`EduLabProbabilitySpec`) and Linear Algebra Gaussian
// Elimination Lab (`EduLabMatrixStepsSpec`).
//
// Kept outside lib/ui/ with ZERO Flutter / lib/ui/ imports to obey
// test/arch/import_direction_test.dart.

import 'dart:math' as math;

// ── 1. Probability & Statistics Lab Spec ────────────────────────────────────

/// Mode of [EduLabProbabilitySpec].
enum EduProbabilityMode {
  /// Visual 2x2 unit-square area partition for Bayes' theorem & P(A|B).
  bayes,

  /// Interactive parametric distribution (Normal, Binomial, or Poisson).
  distribution;

  static EduProbabilityMode parse(Object? raw) {
    if (raw is! String) return EduProbabilityMode.bayes;
    return switch (raw.trim().toLowerCase()) {
      'distribution' || 'dist' || 'normal' || 'gaussian' || 'binomial' || 'poisson' => EduProbabilityMode.distribution,
      _ => EduProbabilityMode.bayes,
    };
  }
}

/// Parametric distribution family when [EduLabProbabilitySpec.mode] is
/// [EduProbabilityMode.distribution].
enum EduDistributionKind {
  normal,
  binomial,
  poisson;

  static EduDistributionKind parse(Object? raw) {
    if (raw is! String) return EduDistributionKind.normal;
    return switch (raw.trim().toLowerCase()) {
      'binomial' || 'bin' || 'b' => EduDistributionKind.binomial,
      'poisson' || 'pois' || 'p' => EduDistributionKind.poisson,
      _ => EduDistributionKind.normal,
    };
  }

  String get label => switch (this) {
    EduDistributionKind.normal => '正态分布',
    EduDistributionKind.binomial => '二项分布',
    EduDistributionKind.poisson => '泊松分布',
  };

  String get shortLabel => switch (this) {
    EduDistributionKind.normal => '正态',
    EduDistributionKind.binomial => '二项',
    EduDistributionKind.poisson => '泊松',
  };
}

/// Exact breakdown of a 2x2 Bayes conditional probability partition.
final class EduBayesBreakdown {
  const EduBayesBreakdown({
    required this.pA,
    required this.pNotA,
    required this.pBGivenA,
    required this.pBGivenNotA,
    required this.pAAndB,
    required this.pAAndNotB,
    required this.pNotAAndB,
    required this.pNotAAndNotB,
    required this.pB,
    required this.pNotB,
    required this.pAGivenB,
    required this.pNotAGivenB,
  });

  final double pA;
  final double pNotA;
  final double pBGivenA;
  final double pBGivenNotA;

  /// Joint probability P(A ∩ B) = P(A) * P(B|A).
  final double pAAndB;

  /// Joint probability P(A ∩ ¬B) = P(A) * (1 - P(B|A)).
  final double pAAndNotB;

  /// Joint probability P(¬A ∩ B) = P(¬A) * P(B|¬A).
  final double pNotAAndB;

  /// Joint probability P(¬A ∩ ¬B) = P(¬A) * (1 - P(B|¬A)).
  final double pNotAAndNotB;

  /// Marginal probability P(B) = P(A ∩ B) + P(¬A ∩ B).
  final double pB;

  /// Marginal probability P(¬B) = 1 - P(B).
  final double pNotB;

  /// Posterior probability P(A|B) = P(A ∩ B) / P(B), or 0 if P(B) == 0.
  final double pAGivenB;

  /// Posterior probability P(¬A|B) = P(¬A ∩ B) / P(B), or 0 if P(B) == 0.
  final double pNotAGivenB;
}

/// Specification & exact probability engine for the Probability & Statistics lab.
final class EduLabProbabilitySpec {
  const EduLabProbabilitySpec({
    this.mode = EduProbabilityMode.bayes,
    this.pA = 0.3,
    this.pBGivenA = 0.9,
    this.pBGivenNotA = 0.15,
    this.eventALabel = 'A',
    this.eventBLabel = 'B',
    this.distribution = EduDistributionKind.normal,
    this.mean = 0.0,
    this.stdDev = 1.0,
    this.n = 10,
    this.p = 0.5,
    this.lambda = 4.0,
    this.intervalLow = -1.0,
    this.intervalHigh = 1.0,
    this.label,
  });

  final EduProbabilityMode mode;

  // Bayes / conditional probability parameters
  final double pA;
  final double pBGivenA;
  final double pBGivenNotA;
  final String eventALabel;
  final String eventBLabel;

  // Distribution parameters
  final EduDistributionKind distribution;
  final double mean;
  final double stdDev;
  final int n;
  final double p;
  final double lambda;

  /// Shaded interval [intervalLow, intervalHigh] for probability evaluation.
  final double intervalLow;
  final double intervalHigh;

  final String? label;

  String get typeLabel => mode == EduProbabilityMode.bayes ? '条件概率与贝叶斯面积实验' : '${distribution.label}交互实验';

  EduLabProbabilitySpec copyWith({
    EduProbabilityMode? mode,
    double? pA,
    double? pBGivenA,
    double? pBGivenNotA,
    String? eventALabel,
    String? eventBLabel,
    EduDistributionKind? distribution,
    double? mean,
    double? stdDev,
    int? n,
    double? p,
    double? lambda,
    double? intervalLow,
    double? intervalHigh,
    String? label,
  }) => EduLabProbabilitySpec(
    mode: mode ?? this.mode,
    pA: pA ?? this.pA,
    pBGivenA: pBGivenA ?? this.pBGivenA,
    pBGivenNotA: pBGivenNotA ?? this.pBGivenNotA,
    eventALabel: eventALabel ?? this.eventALabel,
    eventBLabel: eventBLabel ?? this.eventBLabel,
    distribution: distribution ?? this.distribution,
    mean: mean ?? this.mean,
    stdDev: stdDev ?? this.stdDev,
    n: n ?? this.n,
    p: p ?? this.p,
    lambda: lambda ?? this.lambda,
    intervalLow: intervalLow ?? this.intervalLow,
    intervalHigh: intervalHigh ?? this.intervalHigh,
    label: label ?? this.label,
  );

  // ── Bayes computations ───────────────────────────────────────────────────

  /// Exact 2x2 Bayes partition breakdown for this spec's parameters.
  EduBayesBreakdown get bayes => computeBayes(
    pA: pA,
    pBGivenA: pBGivenA,
    pBGivenNotA: pBGivenNotA,
  );

  double get pAAndB => bayes.pAAndB;
  double get pNotAAndB => bayes.pNotAAndB;
  double get pB => bayes.pB;
  double get pAGivenB => bayes.pAGivenB;

  /// Computes exact joint, marginal, and posterior probabilities for Bayes' theorem.
  static EduBayesBreakdown computeBayes({
    required double pA,
    required double pBGivenA,
    required double pBGivenNotA,
  }) {
    final a = pA.clamp(0.0, 1.0);
    final notA = 1.0 - a;
    final bA = pBGivenA.clamp(0.0, 1.0);
    final bNotA = pBGivenNotA.clamp(0.0, 1.0);
    final aAndB = a * bA;
    final aAndNotB = a * (1.0 - bA);
    final notAAndB = notA * bNotA;
    final notAAndNotB = notA * (1.0 - bNotA);
    final pb = (aAndB + notAAndB).clamp(0.0, 1.0);
    final pNotB = (1.0 - pb).clamp(0.0, 1.0);
    final posteriorA = pb > 1e-12 ? (aAndB / pb).clamp(0.0, 1.0) : 0.0;
    final posteriorNotA = pb > 1e-12 ? (notAAndB / pb).clamp(0.0, 1.0) : 0.0;
    return EduBayesBreakdown(
      pA: a,
      pNotA: notA,
      pBGivenA: bA,
      pBGivenNotA: bNotA,
      pAAndB: aAndB,
      pAAndNotB: aAndNotB,
      pNotAAndB: notAAndB,
      pNotAAndNotB: notAAndNotB,
      pB: pb,
      pNotB: pNotB,
      pAGivenB: posteriorA,
      pNotAGivenB: posteriorNotA,
    );
  }

  // ── Distribution exact math ──────────────────────────────────────────────

  static const double _invSqrt2Pi = 0.3989422804014327;

  /// Error function erf(x) via Abramowitz & Stegun 7.1.26 (max error < 1.5e-7).
  static double erf(double x) {
    if (x == 0.0) return 0.0;
    final sign = x < 0 ? -1.0 : 1.0;
    final ax = x.abs();
    const a1 = 0.254829592;
    const a2 = -0.284496736;
    const a3 = 1.421413741;
    const a4 = -1.453152027;
    const a5 = 1.061405429;
    const p = 0.3275911;
    final t = 1.0 / (1.0 + p * ax);
    final poly = ((((a5 * t + a4) * t + a3) * t + a2) * t + a1) * t;
    final y = 1.0 - poly * math.exp(-ax * ax);
    return sign * y;
  }

  /// Gaussian probability density function f(x; mean, stdDev).
  static double normalPdf(double x, {double mean = 0.0, double stdDev = 1.0}) {
    final s = stdDev <= 1e-9 ? 1e-9 : stdDev;
    final z = (x - mean) / s;
    return (_invSqrt2Pi / s) * math.exp(-0.5 * z * z);
  }

  /// Gaussian cumulative distribution function Φ((x - mean) / stdDev).
  static double normalCdf(double x, {double mean = 0.0, double stdDev = 1.0}) {
    final s = stdDev <= 1e-9 ? 1e-9 : stdDev;
    final z = (x - mean) / (s * math.sqrt2);
    return (0.5 * (1.0 + erf(z))).clamp(0.0, 1.0);
  }

  /// Exact Normal interval probability P(a <= X <= b).
  static double normalIntervalProbability(
    double a,
    double b, {
    double mean = 0.0,
    double stdDev = 1.0,
  }) {
    if (b <= a) return 0.0;
    return (normalCdf(b, mean: mean, stdDev: stdDev) - normalCdf(a, mean: mean, stdDev: stdDev)).clamp(0.0, 1.0);
  }

  /// Natural logarithm of k! computed accurately without overflow.
  static double logFactorial(int k) {
    if (k <= 1) return 0.0;
    var sum = 0.0;
    for (var i = 2; i <= k; i++) {
      sum += math.log(i);
    }
    return sum;
  }

  /// Binomial probability mass function P(X = k) for X ~ Bin(n, p).
  static double binomialPmf(int k, {required int n, required double p}) {
    if (n < 0 || k < 0 || k > n) return 0.0;
    if (p <= 0.0) return k == 0 ? 1.0 : 0.0;
    if (p >= 1.0) return k == n ? 1.0 : 0.0;
    final logProb =
        logFactorial(n) - logFactorial(k) - logFactorial(n - k) + k * math.log(p) + (n - k) * math.log(1.0 - p);
    return math.exp(logProb).clamp(0.0, 1.0);
  }

  /// Binomial cumulative distribution function P(X <= k) for X ~ Bin(n, p).
  static double binomialCdf(int k, {required int n, required double p}) {
    if (k < 0) return 0.0;
    if (k >= n) return 1.0;
    var sum = 0.0;
    for (var i = 0; i <= k; i++) {
      sum += binomialPmf(i, n: n, p: p);
    }
    return sum.clamp(0.0, 1.0);
  }

  /// Binomial interval probability P(a <= X <= b) for integer bounds.
  static double binomialIntervalProbability(int a, int b, {required int n, required double p}) {
    final lo = math.max(0, a);
    final hi = math.min(n, b);
    if (hi < lo) return 0.0;
    var sum = 0.0;
    for (var k = lo; k <= hi; k++) {
      sum += binomialPmf(k, n: n, p: p);
    }
    return sum.clamp(0.0, 1.0);
  }

  /// Poisson probability mass function P(X = k) for X ~ Pois(lambda).
  static double poissonPmf(int k, {required double lambda}) {
    if (k < 0) return 0.0;
    if (lambda <= 0.0) return k == 0 ? 1.0 : 0.0;
    final logProb = -lambda + k * math.log(lambda) - logFactorial(k);
    return math.exp(logProb).clamp(0.0, 1.0);
  }

  /// Poisson cumulative distribution function P(X <= k) for X ~ Pois(lambda).
  static double poissonCdf(int k, {required double lambda}) {
    if (k < 0) return 0.0;
    var sum = 0.0;
    for (var i = 0; i <= k; i++) {
      sum += poissonPmf(i, lambda: lambda);
    }
    return sum.clamp(0.0, 1.0);
  }

  /// Poisson interval probability P(a <= X <= b) for integer bounds.
  static double poissonIntervalProbability(int a, int b, {required double lambda}) {
    final lo = math.max(0, a);
    if (b < lo) return 0.0;
    var sum = 0.0;
    for (var k = lo; k <= b; k++) {
      sum += poissonPmf(k, lambda: lambda);
    }
    return sum.clamp(0.0, 1.0);
  }

  /// Upper support bound kMax for visualizing a Poisson PMF bar chart.
  int get poissonDisplayMax => math.max(12, (lambda + 4.0 * math.sqrt(lambda)).ceil()).clamp(12, 40);

  /// Expected value E[X] of the active distribution.
  double get expectedValue => switch (distribution) {
    EduDistributionKind.normal => mean,
    EduDistributionKind.binomial => n * p,
    EduDistributionKind.poisson => lambda,
  };

  /// Variance Var(X) of the active distribution.
  double get variance => switch (distribution) {
    EduDistributionKind.normal => stdDev * stdDev,
    EduDistributionKind.binomial => n * p * (1.0 - p),
    EduDistributionKind.poisson => lambda,
  };

  /// Standard deviation SD(X) of the active distribution.
  double get standardDeviation => math.sqrt(math.max(0.0, variance));

  /// Shaded interval probability P(intervalLow <= X <= intervalHigh) for the active distribution.
  double intervalProbability() {
    final lo = math.min(intervalLow, intervalHigh);
    final hi = math.max(intervalLow, intervalHigh);
    return switch (distribution) {
      EduDistributionKind.normal => normalIntervalProbability(lo, hi, mean: mean, stdDev: stdDev),
      EduDistributionKind.binomial => binomialIntervalProbability(lo.ceil(), hi.floor(), n: n, p: p),
      EduDistributionKind.poisson => poissonIntervalProbability(lo.ceil(), hi.floor(), lambda: lambda),
    };
  }

  /// Parses JSON/map payloads with `type: "probability_area"` / `"bayes"` / `"distribution"`
  /// (and distribution family shortcuts `"normal"` / `"binomial"` / `"poisson"`).
  static EduLabProbabilitySpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const acceptedTypes = {
      'probability_area',
      'bayes',
      'distribution',
      'probability',
      'conditional_probability',
      'normal',
      'gaussian',
      'binomial',
      'poisson',
    };
    if (rawType != null && !acceptedTypes.contains(rawType)) return null;

    final rawDist = _str(map['distribution'] ?? map['dist'] ?? map['family'] ?? map['kind']);
    final rawMode = _str(map['mode']);

    final EduProbabilityMode mode;
    if (rawType == 'bayes' || rawType == 'conditional_probability') {
      mode = EduProbabilityMode.bayes;
    } else if (rawType == 'distribution' ||
        rawType == 'normal' ||
        rawType == 'gaussian' ||
        rawType == 'binomial' ||
        rawType == 'poisson') {
      mode = EduProbabilityMode.distribution;
    } else if (rawMode != null) {
      mode = EduProbabilityMode.parse(rawMode);
    } else if (rawDist != null ||
        map.containsKey('mean') ||
        map.containsKey('mu') ||
        map.containsKey('sigma') ||
        map.containsKey('stdDev') ||
        map.containsKey('lambda') ||
        (map.containsKey('n') && map.containsKey('p'))) {
      mode = EduProbabilityMode.distribution;
    } else {
      mode = EduProbabilityMode.bayes;
    }

    final dist = EduDistributionKind.parse(
      rawDist ??
          (rawType == 'binomial' || rawType == 'poisson' || rawType == 'normal' || rawType == 'gaussian'
              ? rawType
              : (map.containsKey('lambda')
                  ? 'poisson'
                  : (map.containsKey('n') && map.containsKey('p') ? 'binomial' : 'normal'))),
    );

    final pA = _num(map['pA'] ?? map['p_a'] ?? map['prior'] ?? map['priorA'], fallback: 0.3).clamp(0.01, 0.99);
    final pBGivenA =
        _num(map['pBGivenA'] ?? map['p_b_given_a'] ?? map['sensitivity'] ?? map['truePositive'], fallback: 0.9)
            .clamp(0.0, 1.0);
    final pBGivenNotA =
        _num(map['pBGivenNotA'] ?? map['p_b_given_not_a'] ?? map['falsePositive'] ?? map['pBGivenNot'], fallback: 0.15)
            .clamp(0.0, 1.0);

    final mean = _num(map['mean'] ?? map['mu'], fallback: 0.0).clamp(-50.0, 50.0);
    final stdDev = _num(map['stdDev'] ?? map['sigma'] ?? map['sd'] ?? map['std'], fallback: 1.0).clamp(0.1, 20.0);
    final n = _num(map['n'] ?? map['trials'], fallback: 10).round().clamp(1, 40);
    final p = _num(map['p'] ?? map['prob'] ?? map['successProb'], fallback: 0.5).clamp(0.0, 1.0);
    final lambda = _num(map['lambda'] ?? map['rate'] ?? map['lam'], fallback: 4.0).clamp(0.1, 25.0);

    final (defaultLow, defaultHigh) = switch (dist) {
      EduDistributionKind.normal => (mean - stdDev, mean + stdDev),
      EduDistributionKind.binomial => (
        math.max(0, (n * p - 1).floor()).toDouble(),
        math.min(n, (n * p + 1).ceil()).toDouble(),
      ),
      EduDistributionKind.poisson => (
        math.max(0, lambda.floor() - 1).toDouble(),
        (lambda.ceil() + 1).toDouble(),
      ),
    };

    var low = _num(map['intervalLow'] ?? map['low'] ?? map['lower'] ?? map['a'] ?? map['from'], fallback: defaultLow);
    var high = _num(map['intervalHigh'] ?? map['high'] ?? map['upper'] ?? map['b'] ?? map['to'], fallback: defaultHigh);
    if (low > high) {
      final tmp = low;
      low = high;
      high = tmp;
    }

    return EduLabProbabilitySpec(
      mode: mode,
      pA: pA,
      pBGivenA: pBGivenA,
      pBGivenNotA: pBGivenNotA,
      eventALabel: _str(map['eventALabel'] ?? map['eventA'] ?? map['labelA']) ?? 'A',
      eventBLabel: _str(map['eventBLabel'] ?? map['eventB'] ?? map['labelB']) ?? 'B',
      distribution: dist,
      mean: mean,
      stdDev: stdDev,
      n: n,
      p: p,
      lambda: lambda,
      intervalLow: low,
      intervalHigh: high,
      label: _str(map['label'] ?? map['title']),
    );
  }
}

// ── 2. Linear Algebra Gaussian Elimination Lab Spec ─────────────────────────

/// Elementary row operation kind.
enum EduRowOpKind {
  swap,
  scale,
  addMultiple,
}

/// Record of one elementary row operation with human-readable Chinese explanation.
final class EduMatrixRowOp {
  const EduMatrixRowOp({
    required this.kind,
    required this.targetRow,
    this.sourceRow,
    this.factor,
    this.pivotRow,
    this.pivotCol,
    required this.description,
    required this.shortNotation,
  });

  final EduRowOpKind kind;
  final int targetRow;
  final int? sourceRow;
  final double? factor;
  final int? pivotRow;
  final int? pivotCol;

  /// Full Chinese pedagogical explanation, e.g. "R2 ← R2 − 2·R1，消去第1列下方元素".
  final String description;

  /// Compact chip notation, e.g. "R2←R2−2R1".
  final String shortNotation;
}

/// Immutable result of executing one Gauss-Jordan step via [EduLabMatrixStepsSpec.stepTowardRref].
final class EduMatrixStepResult {
  const EduMatrixStepResult({
    required this.next,
    required this.operation,
    this.pivotRow,
    this.pivotCol,
  });

  final EduLabMatrixStepsSpec next;
  final EduMatrixRowOp operation;
  final int? pivotRow;
  final int? pivotCol;
}

/// Solution classification for an augmented linear system [A | b].
enum EduLinearSystemStatus {
  unique,
  infinite,
  inconsistent,
}

/// Pure immutable Gaussian / Gauss-Jordan elimination matrix specification & engine.
///
/// Supports 2x2, 2x3, 3x3, and 3x4 (including augmented `[A | b]`) matrices of doubles.
final class EduLabMatrixStepsSpec {
  EduLabMatrixStepsSpec({
    required List<List<double>> entries,
    this.augmented = false,
    this.label,
  }) : assert(entries.isNotEmpty, 'Matrix must have at least one row'),
       assert(
         entries.every((r) => r.length == entries.first.length && r.isNotEmpty),
         'Matrix must be rectangular and non-empty',
       ),
       entries = List<List<double>>.unmodifiable([
         for (final row in entries) List<double>.unmodifiable([for (final v in row) _clean(v)]),
       ]);

  static const double _eps = 1e-9;

  final List<List<double>> entries;
  final bool augmented;
  final String? label;

  String get typeLabel => augmented ? '增广矩阵高斯消元实验' : '矩阵初等行变换实验';

  int get rowCount => entries.length;
  int get colCount => entries.first.length;

  /// Number of columns participating in pivot selection (for augmented `[A | b]`,
  /// this is the coefficient matrix A; otherwise all columns).
  int get coefficientColCount => augmented && colCount > 1 ? colCount - 1 : colCount;

  bool get isSquare => rowCount == colCount;

  double at(int r, int c) => entries[r][c];

  // ── Pure immutable elementary row operations ─────────────────────────────

  /// Returns a new matrix with row [i] and row [j] swapped (`R(i+1) ↔ R(j+1)`).
  EduLabMatrixStepsSpec swapRows(int i, int j) {
    RangeError.checkValidIndex(i, entries, 'i');
    RangeError.checkValidIndex(j, entries, 'j');
    if (i == j) return this;
    final next = [for (final row in entries) List<double>.from(row)];
    final tmp = next[i];
    next[i] = next[j];
    next[j] = tmp;
    return EduLabMatrixStepsSpec(entries: next, augmented: augmented, label: label);
  }

  /// Returns a new matrix with row [i] scaled by non-zero factor [k] (`R(i+1) ← k·R(i+1)`).
  EduLabMatrixStepsSpec scaleRow(int i, double k) {
    RangeError.checkValidIndex(i, entries, 'i');
    if (!k.isFinite || k.abs() <= _eps) {
      throw ArgumentError.value(k, 'k', 'Scale factor must be finite and non-zero');
    }
    final next = [for (final row in entries) List<double>.from(row)];
    for (var c = 0; c < colCount; c++) {
      next[i][c] = _clean(next[i][c] * k);
    }
    return EduLabMatrixStepsSpec(entries: next, augmented: augmented, label: label);
  }

  /// Returns a new matrix with `R(target+1) ← R(target+1) + k·R(source+1)`.
  EduLabMatrixStepsSpec addMultiple(int target, int source, double k) {
    RangeError.checkValidIndex(target, entries, 'target');
    RangeError.checkValidIndex(source, entries, 'source');
    if (target == source) {
      throw ArgumentError('target and source rows must be distinct');
    }
    if (!k.isFinite) {
      throw ArgumentError.value(k, 'k', 'Multiplier must be finite');
    }
    if (k.abs() <= _eps) return this;
    final next = [for (final row in entries) List<double>.from(row)];
    for (var c = 0; c < colCount; c++) {
      next[target][c] = _clean(next[target][c] + k * next[source][c]);
    }
    return EduLabMatrixStepsSpec(entries: next, augmented: augmented, label: label);
  }

  // ── Live linear-algebra invariants ───────────────────────────────────────

  /// Exact matrix rank across all columns (computed via partial-pivoting Gaussian elimination).
  int get rank => _computeRank(colCount);

  /// Rank of the coefficient submatrix A (equals [rank] when not augmented).
  int get coefficientRank => _computeRank(coefficientColCount);

  int _computeRank(int maxCols) {
    final m = [for (final row in entries) List<double>.from(row)];
    var r = 0;
    for (var c = 0; c < maxCols && r < rowCount; c++) {
      var pivot = r;
      var maxVal = m[r][c].abs();
      for (var i = r + 1; i < rowCount; i++) {
        final v = m[i][c].abs();
        if (v > maxVal) {
          maxVal = v;
          pivot = i;
        }
      }
      if (maxVal <= _eps) continue;
      if (pivot != r) {
        final tmp = m[r];
        m[r] = m[pivot];
        m[pivot] = tmp;
      }
      final pivVal = m[r][c];
      for (var i = r + 1; i < rowCount; i++) {
        final factor = m[i][c] / pivVal;
        if (factor.abs() <= _eps) continue;
        for (var j = c; j < maxCols; j++) {
          m[i][j] -= factor * m[r][j];
        }
      }
      r++;
    }
    return r;
  }

  /// Exact determinant for square matrices (`rowCount == colCount`), or `null` for non-square matrices.
  double? get determinant {
    if (!isSquare) return null;
    return _computeDeterminant(rowCount);
  }

  /// Determinant of the square coefficient submatrix A when `augmented` and `coefficientColCount == rowCount`.
  double? get coefficientDeterminant {
    if (coefficientColCount != rowCount) return null;
    return _computeDeterminant(rowCount);
  }

  double _computeDeterminant(int dim) {
    final m = [for (var i = 0; i < dim; i++) entries[i].sublist(0, dim)];
    var det = 1.0;
    for (var c = 0; c < dim; c++) {
      var pivot = c;
      var maxVal = m[c][c].abs();
      for (var i = c + 1; i < dim; i++) {
        final v = m[i][c].abs();
        if (v > maxVal) {
          maxVal = v;
          pivot = i;
        }
      }
      if (maxVal <= _eps) return 0.0;
      if (pivot != c) {
        final tmp = m[c];
        m[c] = m[pivot];
        m[pivot] = tmp;
        det = -det;
      }
      final pivVal = m[c][c];
      det *= pivVal;
      for (var i = c + 1; i < dim; i++) {
        final factor = m[i][c] / pivVal;
        if (factor.abs() <= _eps) continue;
        for (var j = c + 1; j < dim; j++) {
          m[i][j] -= factor * m[c][j];
        }
      }
    }
    return _clean(det);
  }

  /// Solution status when this matrix represents an augmented linear system `[A | b]`.
  EduLinearSystemStatus? get linearSystemStatus {
    if (!augmented) return null;
    final rA = coefficientRank;
    final rAb = rank;
    if (rA < rAb) return EduLinearSystemStatus.inconsistent;
    if (rA == coefficientColCount) return EduLinearSystemStatus.unique;
    return EduLinearSystemStatus.infinite;
  }

  /// Whether the matrix is currently in Row Echelon Form (REF) over its pivot columns.
  bool get isRef {
    final limit = coefficientColCount;
    var lastPivotCol = -1;
    var sawZeroRow = false;
    for (var r = 0; r < rowCount; r++) {
      var firstNonZero = -1;
      for (var c = 0; c < limit; c++) {
        if (entries[r][c].abs() > _eps) {
          firstNonZero = c;
          break;
        }
      }
      if (firstNonZero == -1) {
        sawZeroRow = true;
      } else {
        if (sawZeroRow || firstNonZero <= lastPivotCol) return false;
        lastPivotCol = firstNonZero;
      }
    }
    return true;
  }

  /// Whether the matrix is currently in Reduced Row Echelon Form (RREF) over its pivot columns.
  bool get isRref {
    final limit = coefficientColCount;
    var lastPivotCol = -1;
    var sawZeroRow = false;
    final pivots = <(int, int)>[];
    for (var r = 0; r < rowCount; r++) {
      var firstNonZero = -1;
      for (var c = 0; c < limit; c++) {
        if (entries[r][c].abs() > _eps) {
          firstNonZero = c;
          break;
        }
      }
      if (firstNonZero == -1) {
        sawZeroRow = true;
      } else {
        if (sawZeroRow || firstNonZero <= lastPivotCol) return false;
        if ((entries[r][firstNonZero] - 1.0).abs() > 1e-6) return false;
        lastPivotCol = firstNonZero;
        pivots.add((r, firstNonZero));
      }
    }
    for (final (pr, pc) in pivots) {
      for (var r = 0; r < rowCount; r++) {
        if (r != pr && entries[r][pc].abs() > 1e-6) return false;
      }
    }
    return true;
  }

  /// Current leading non-zero pivot positions `(row, col)` when rows are scanned top-down.
  List<(int row, int col)> get leadingPositions {
    final limit = coefficientColCount;
    final result = <(int, int)>[];
    for (var r = 0; r < rowCount; r++) {
      for (var c = 0; c < limit; c++) {
        if (entries[r][c].abs() > _eps) {
          result.add((r, c));
          break;
        }
      }
    }
    return result;
  }

  /// Pivot cell `(row, col)` that [stepTowardRref] will act on next, or `null` if already RREF.
  (int row, int col)? get nextPivot {
    final step = stepTowardRref();
    if (step == null || step.pivotRow == null || step.pivotCol == null) return null;
    return (step.pivotRow!, step.pivotCol!);
  }

  // ── Auto-guided Gauss-Jordan step engine ─────────────────────────────────

  /// Suggests and executes the next single elementary row operation toward RREF,
  /// returning `null` if the matrix is already in RREF.
  ///
  /// Phase 1 (Forward elimination): swap zero pivots & clear entries below each pivot (→ REF).
  /// Phase 2 (Backward Gauss-Jordan): normalize each pivot to 1 & clear entries above (→ RREF).
  EduMatrixStepResult? stepTowardRref() {
    final limit = coefficientColCount;
    var pivotRow = 0;
    final pivots = <(int, int)>[];

    // Phase 1: Forward elimination to Row Echelon Form (REF)
    for (var col = 0; col < limit && pivotRow < rowCount; col++) {
      var bestRow = -1;
      var bestAbs = 0.0;
      for (var r = pivotRow; r < rowCount; r++) {
        final v = entries[r][col].abs();
        if (v > _eps && v > bestAbs) {
          bestAbs = v;
          bestRow = r;
        }
      }
      if (bestRow == -1) continue;

      if (entries[pivotRow][col].abs() <= _eps) {
        final next = swapRows(pivotRow, bestRow);
        final notation = 'R${pivotRow + 1}↔R${bestRow + 1}';
        return EduMatrixStepResult(
          next: next,
          pivotRow: pivotRow,
          pivotCol: col,
          operation: EduMatrixRowOp(
            kind: EduRowOpKind.swap,
            targetRow: pivotRow,
            sourceRow: bestRow,
            pivotRow: pivotRow,
            pivotCol: col,
            shortNotation: notation,
            description: 'R${pivotRow + 1} ↔ R${bestRow + 1}，将第${col + 1}列非零元素换到主元位置',
          ),
        );
      }

      final pivVal = entries[pivotRow][col];
      for (var r = pivotRow + 1; r < rowCount; r++) {
        if (entries[r][col].abs() > _eps) {
          final factor = -entries[r][col] / pivVal;
          final next = addMultiple(r, pivotRow, factor);
          final expr = _formatAddMultiple(r, pivotRow, factor);
          return EduMatrixStepResult(
            next: next,
            pivotRow: pivotRow,
            pivotCol: col,
            operation: EduMatrixRowOp(
              kind: EduRowOpKind.addMultiple,
              targetRow: r,
              sourceRow: pivotRow,
              factor: factor,
              pivotRow: pivotRow,
              pivotCol: col,
              shortNotation: expr.replaceAll(' ', ''),
              description: '$expr，消去第${col + 1}列下方元素',
            ),
          );
        }
      }

      pivots.add((pivotRow, col));
      pivotRow++;
    }

    // Phase 2: Backward normalization & clearing above each pivot (→ RREF)
    for (final (pr, pc) in pivots.reversed) {
      final pivVal = entries[pr][pc];
      if ((pivVal - 1.0).abs() > 1e-6) {
        final factor = 1.0 / pivVal;
        final next = scaleRow(pr, factor);
        final expr = _formatScale(pr, factor);
        return EduMatrixStepResult(
          next: next,
          pivotRow: pr,
          pivotCol: pc,
          operation: EduMatrixRowOp(
            kind: EduRowOpKind.scale,
            targetRow: pr,
            factor: factor,
            pivotRow: pr,
            pivotCol: pc,
            shortNotation: expr.replaceAll(' ', ''),
            description: '$expr，将第${pc + 1}列主元化为 1',
          ),
        );
      }

      for (var r = pr - 1; r >= 0; r--) {
        if (entries[r][pc].abs() > 1e-6) {
          final factor = -entries[r][pc];
          final next = addMultiple(r, pr, factor);
          final expr = _formatAddMultiple(r, pr, factor);
          return EduMatrixStepResult(
            next: next,
            pivotRow: pr,
            pivotCol: pc,
            operation: EduMatrixRowOp(
              kind: EduRowOpKind.addMultiple,
              targetRow: r,
              sourceRow: pr,
              factor: factor,
              pivotRow: pr,
              pivotCol: pc,
              shortNotation: expr.replaceAll(' ', ''),
              description: '$expr，消去第${pc + 1}列上方元素',
            ),
          );
        }
      }
    }

    return null;
  }

  /// Runs [stepTowardRref] to completion and returns the resulting RREF matrix.
  EduLabMatrixStepsSpec toRref() {
    var cur = this;
    for (var guard = 0; guard < 32; guard++) {
      final step = cur.stepTowardRref();
      if (step == null) break;
      cur = step.next;
    }
    return cur;
  }

  /// Formats a numeric matrix entry cleanly (integers, simple fractions like `1/2`,
  /// or compact decimals, never `-0`).
  static String formatEntry(double value) {
    final v = _clean(value);
    if (v == 0.0) return '0';
    final rounded = v.roundToDouble();
    if ((v - rounded).abs() < 1e-6) return rounded.round().toString();
    final frac = _asSimpleFraction(v);
    if (frac != null) return frac;
    final fixed = v.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// Parses JSON/map payloads with `type: "matrix_steps"` / `"gaussian"` / `"matrix"`.
  ///
  /// Accepts 2x2, 2x3, 3x3, or 3x4 numeric matrices (rows in `[2, 3]`, cols in `[2, 4]`),
  /// with optional `augmented: true` or separate `rhs`/`b` column vector.
  static EduLabMatrixStepsSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const acceptedTypes = {'matrix_steps', 'gaussian', 'matrix', 'gauss', 'rref'};
    if (rawType != null && !acceptedTypes.contains(rawType)) return null;

    final rawMatrix = map['matrix'] ?? map['rows'] ?? map['entries'] ?? map['data'];
    if (rawMatrix is! List || rawMatrix.length < 2 || rawMatrix.length > 3) return null;

    final rows = <List<double>>[];
    int? expectedCols;
    for (final rawRow in rawMatrix) {
      if (rawRow is! List || rawRow.length < 2 || rawRow.length > 4) return null;
      expectedCols ??= rawRow.length;
      if (rawRow.length != expectedCols) return null;
      final row = <double>[];
      for (final cell in rawRow) {
        if (cell is! num || !cell.isFinite || cell.abs() > 1e6) return null;
        row.add(cell.toDouble());
      }
      rows.add(row);
    }

    var augmented = map['augmented'] == true;
    final rawRhs = map['rhs'] ?? map['b'];
    if (rawRhs is List && rawRhs.length == rows.length && expectedCols! <= 3) {
      final rhsVals = <double>[];
      var validRhs = true;
      for (final cell in rawRhs) {
        if (cell is! num || !cell.isFinite || cell.abs() > 1e6) {
          validRhs = false;
          break;
        }
        rhsVals.add(cell.toDouble());
      }
      if (validRhs) {
        for (var i = 0; i < rows.length; i++) {
          rows[i].add(rhsVals[i]);
        }
        augmented = true;
      }
    }

    return EduLabMatrixStepsSpec(
      entries: rows,
      augmented: augmented,
      label: _str(map['label'] ?? map['title']),
    );
  }

  // ── Formatting helpers ───────────────────────────────────────────────────

  static double _clean(double v) {
    if (!v.isFinite || v.abs() < 1e-10) return 0.0;
    final rounded = v.roundToDouble();
    if ((v - rounded).abs() < 1e-10) return rounded == 0.0 ? 0.0 : rounded;
    return v;
  }

  static int _gcd(int a, int b) {
    var x = a.abs();
    var y = b.abs();
    while (y != 0) {
      final t = x % y;
      x = y;
      y = t;
    }
    return x == 0 ? 1 : x;
  }

  static String? _asSimpleFraction(double v) {
    for (var d = 2; d <= 12; d++) {
      final scaled = v * d;
      final n = scaled.round();
      if ((scaled - n).abs() < 1e-5) {
        final g = _gcd(n, d);
        final p = n ~/ g;
        final q = d ~/ g;
        if (q == 1) return '$p';
        return '$p/$q';
      }
    }
    return null;
  }

  static String _formatMagnitude(double absVal) {
    final rounded = absVal.roundToDouble();
    if ((absVal - rounded).abs() < 1e-6) return rounded.round().toString();
    final frac = _asSimpleFraction(absVal);
    if (frac != null) return '($frac)';
    return absVal.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static String _formatAddMultiple(int target, int source, double factor) {
    final t = 'R${target + 1}';
    final s = 'R${source + 1}';
    final sign = factor < 0 ? '−' : '+';
    final absF = factor.abs();
    if ((absF - 1.0).abs() < 1e-6) {
      return '$t ← $t $sign $s';
    }
    return '$t ← $t $sign ${_formatMagnitude(absF)}·$s';
  }

  static String _formatScale(int row, double factor) {
    final r = 'R${row + 1}';
    if ((factor + 1.0).abs() < 1e-6) return '$r ← −$r';
    final neg = factor < 0 ? '−' : '';
    return '$r ← $neg${_formatMagnitude(factor.abs())}·$r';
  }
}

// ── Shared parse helpers ────────────────────────────────────────────────────

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

double _num(Object? v, {required double fallback}) {
  if (v is num && v.isFinite) return v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return fallback;
}
