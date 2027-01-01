// Pure-Dart direct-manipulation live scrubbable equations engine for DSH-EDU.
//
// Models Bret Victor-style scrubbable parameter pills coupled to an arbitrary
// mathematical expression parsed by [EduMathExpr], plus numerical analysis:
// - Discontinuity- and asymptote-aware curve segmentation
// - Real-root bracketing + bisection refinement (and touching-root search)
// - Automatic-differentiation tangent probe & local extrema detection
// - Definite integral evaluation & shaded-region slicing
// - Automatic formula-to-scrub-spec extraction for free params & numeric literals
//
// Strictly pure Dart (dart:math + edu_math_expr.dart only; zero Flutter or
// lib/ui/ imports) to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;

import 'edu_math_expr.dart';

// ---------------------------------------------------------------------------
// Scrubbable Parameter Model
// ---------------------------------------------------------------------------

/// A single direct-manipulation parameter that can be scrubbed horizontally
/// inline inside an equation.
final class EduScrubParam {
  const EduScrubParam({
    required this.name,
    String? label,
    required this.value,
    required this.min,
    required this.max,
    this.step = 0.1,
    double? defaultValue,
    this.unit,
    this.description,
  }) : label = label ?? name,
       defaultValue = defaultValue ?? value;

  /// Identifier matching the variable name inside [EduLiveEquationSpec.expression].
  final String name;

  /// Display symbol rendered on the scrub pill (e.g. `ω`, `φ`, `a`).
  final String label;

  /// Current numeric value.
  final double value;

  /// Minimum allowed scrub value.
  final double min;

  /// Maximum allowed scrub value.
  final double max;

  /// Quantization step size (> 0).
  final double step;

  /// Default value restored on double-tap or reset.
  final double defaultValue;

  /// Optional physical unit suffix (e.g. `rad/s`, `m/s²`, `s⁻¹`).
  final String? unit;

  /// Optional concise meaning shown in fine-adjustment tooltips/drawers.
  final String? description;

  /// Lower bound regardless of whether [min] <= [max].
  double get lowerBound => math.min(min, max);

  /// Upper bound regardless of whether [min] <= [max].
  double get upperBound => math.max(min, max);

  /// Effective positive quantization step.
  double get effectiveStep => (step.isFinite && step > 0) ? step : 0.1;

  /// Normalized `[0, 1]` position of [value] within `[min, max]`.
  double get normalizedFraction {
    final span = upperBound - lowerBound;
    if (!span.isFinite || span <= 0) return 0.0;
    return ((value - lowerBound) / span).clamp(0.0, 1.0);
  }

  /// Whether [value] currently differs meaningfully from [defaultValue].
  bool get isModified => (value - defaultValue).abs() > math.max(1e-9, effectiveStep * 0.01);

  /// Clamps [raw] into `[min, max]` and snaps cleanly onto the [step] grid
  /// without IEEE-754 decimal drift or `-0.0`.
  double clampAndQuantize(double raw) {
    final lo = lowerBound;
    final hi = upperBound;
    if (!lo.isFinite || !hi.isFinite) return 0.0;
    if (!raw.isFinite) return defaultValue.clamp(lo, hi);

    final clamped = raw.clamp(lo, hi);
    if (!step.isFinite || step <= 0) {
      return clamped.abs() < 1e-12 ? 0.0 : clamped;
    }

    final anchor = (lo <= 0.0 && hi >= 0.0) ? 0.0 : lo;
    final count = ((clamped - anchor) / step).round();
    var snapped = (anchor + count * step).clamp(lo, hi);
    final decimals = _stepDecimals(step);
    if (decimals >= 0 && decimals <= 8) {
      final scale = math.pow(10, decimals).toDouble();
      snapped = (snapped * scale).roundToDouble() / scale;
    }
    snapped = snapped.clamp(lo, hi);
    return snapped.abs() < 1e-12 ? 0.0 : snapped;
  }

  /// Returns a copy whose [value] is clamped and quantized from [raw].
  EduScrubParam withValue(double raw) => copyWith(value: clampAndQuantize(raw));

  /// Adjusts [value] by [deltaSteps] multiples of [effectiveStep].
  EduScrubParam stepBy(int deltaSteps) => withValue(value + deltaSteps * effectiveStep);

  /// Restores [value] to [defaultValue] (clamped & quantized).
  EduScrubParam reset() => withValue(defaultValue);

  /// Formats [value] with steady decimal width matched to [effectiveStep].
  String formatValue({bool compact = false}) {
    final v = value.abs() < 1e-12 ? 0.0 : value;
    final decimals = _stepDecimals(effectiveStep);
    if (compact) {
      return EduLiveEquationEvaluator.formatNumber(v, maxDecimals: math.max(1, decimals));
    }
    if (decimals == 0) {
      return v.round().toString();
    }
    final fixed = v.toStringAsFixed(decimals);
    if (decimals >= 2 && fixed.endsWith('0')) {
      // Keep at least 1 decimal digit when step < 1 so pills stay visually steady
      // while avoiding ugly trailing zeros like `1.50` -> `1.5`.
      var trimmed = fixed;
      final dotIdx = trimmed.indexOf('.');
      while (trimmed.length > dotIdx + 2 && trimmed.endsWith('0')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      return trimmed == '-0.0' ? '0.0' : trimmed;
    }
    return fixed == '-0.0' ? '0.0' : fixed;
  }

  EduScrubParam copyWith({
    String? name,
    String? label,
    double? value,
    double? min,
    double? max,
    double? step,
    double? defaultValue,
    String? unit,
    bool clearUnit = false,
    String? description,
    bool clearDescription = false,
  }) => EduScrubParam(
    name: name ?? this.name,
    label: label ?? this.label,
    value: value ?? this.value,
    min: min ?? this.min,
    max: max ?? this.max,
    step: step ?? this.step,
    defaultValue: defaultValue ?? this.defaultValue,
    unit: clearUnit ? null : (unit ?? this.unit),
    description: clearDescription ? null : (description ?? this.description),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'label': label,
    'value': value,
    'min': min,
    'max': max,
    'step': step,
    'defaultValue': defaultValue,
    if (unit != null) 'unit': unit,
    if (description != null) 'description': description,
  };

  static EduScrubParam? tryParse(Map<Object?, Object?> json) {
    final name = _asNonEmptyString(json['name']);
    if (name == null) return null;

    final rawMin = _asFiniteDouble(json['min']) ?? -5.0;
    final rawMax = _asFiniteDouble(json['max']) ?? 5.0;
    final lo = math.min(rawMin, rawMax);
    final hi = math.max(rawMin, rawMax);
    final span = hi - lo;
    final rawStep = _asFiniteDouble(json['step']);
    final step = (rawStep != null && rawStep > 0) ? rawStep : (span > 0 ? _niceStep(span / 40.0) : 0.1);
    final rawDefault = _asFiniteDouble(json['defaultValue']) ?? _asFiniteDouble(json['value']) ?? 1.0;
    final rawValue = _asFiniteDouble(json['value']) ?? rawDefault;

    final base = EduScrubParam(
      name: name,
      label: _asNonEmptyString(json['label']) ?? _prettySymbolName(name),
      value: rawValue,
      min: lo,
      max: hi,
      step: step,
      defaultValue: rawDefault,
      unit: _asNonEmptyString(json['unit']),
      description: _asNonEmptyString(json['description']),
    );
    final normDefault = base.clampAndQuantize(rawDefault);
    final normValue = base.clampAndQuantize(rawValue);
    return base.copyWith(value: normValue, defaultValue: normDefault);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EduScrubParam &&
          name == other.name &&
          label == other.label &&
          value == other.value &&
          min == other.min &&
          max == other.max &&
          step == other.step &&
          defaultValue == other.defaultValue &&
          unit == other.unit &&
          description == other.description);

  @override
  int get hashCode => Object.hash(name, label, value, min, max, step, defaultValue, unit, description);

  @override
  String toString() => 'EduScrubParam($name=$value [$min..$max, step=$step])';
}

// ---------------------------------------------------------------------------
// Formula Display Segments (for Inline Scrub Pills)
// ---------------------------------------------------------------------------

/// A piece of the displayed live equation: either static math text or an
/// interactive inline scrub-pill bound to a named parameter.
sealed class EduFormulaSegment {
  const EduFormulaSegment();
}

/// Static mathematical text fragment inside the live equation banner.
final class EduFormulaTextSegment extends EduFormulaSegment {
  const EduFormulaTextSegment(this.text);

  final String text;

  @override
  bool operator ==(Object other) => identical(this, other) || (other is EduFormulaTextSegment && text == other.text);

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => 'EduFormulaTextSegment("$text")';
}

/// Interactive parameter placeholder referencing [EduScrubParam.name].
final class EduFormulaParamSegment extends EduFormulaSegment {
  const EduFormulaParamSegment(this.paramName);

  final String paramName;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is EduFormulaParamSegment && paramName == other.paramName);

  @override
  int get hashCode => paramName.hashCode;

  @override
  String toString() => 'EduFormulaParamSegment($paramName)';
}

// ---------------------------------------------------------------------------
// Live Equation Specification
// ---------------------------------------------------------------------------

/// Complete immutable specification of a Bret Victor-style scrubbable equation.
final class EduLiveEquationSpec {
  const EduLiveEquationSpec({
    required this.title,
    required this.expression,
    this.lhs = 'y',
    this.independentVar = 'x',
    this.params = const <EduScrubParam>[],
    this.xMin = -6.0,
    this.xMax = 6.0,
    this.yMin = -6.0,
    this.yMax = 6.0,
    this.probeX = 0.0,
    this.integralRange,
    this.presets = const <EduLiveEquationSpec>[],
  });

  /// Display title shown in the Academic Studio card header.
  final String title;

  /// Right-hand-side mathematical expression parsed by [EduMathExpr.parse].
  final String expression;

  /// Left-hand-side notation shown before `=` (e.g. `y`, `f(x)`, `x(t)`).
  final String lhs;

  /// Independent axis variable (default `'x'`).
  final String independentVar;

  /// Ordered list of scrubbable parameters referenced in [expression].
  final List<EduScrubParam> params;

  /// Horizontal plot viewport bounds.
  final double xMin;
  final double xMax;

  /// Vertical plot viewport bounds.
  final double yMin;
  final double yMax;

  /// X-coordinate of the draggable tangent/derivative probe.
  final double probeX;

  /// Optional definite integral interval `(lower, upper)`.
  final (double, double)? integralRange;

  /// Optional curated or custom presets selectable from the widget footer.
  final List<EduLiveEquationSpec> presets;

  /// Current parameter values keyed by [EduScrubParam.name].
  Map<String, double> get paramValues =>
      Map<String, double>.unmodifiable(<String, double>{for (final p in params) p.name: p.value});

  /// Looks up a parameter by [name], or returns `null`.
  EduScrubParam? paramByName(String name) {
    for (final p in params) {
      if (p.name == name) return p;
    }
    return null;
  }

  /// Whether any parameter has been scrubbed away from its default value.
  bool get isModified => params.any((p) => p.isModified);

  /// Parsed AST (returns `null` if [expression] is malformed).
  EduMathExpr? parseExpression() => EduMathExpr.parse(expression);

  /// Returns an updated spec with parameter [name] scrubbed to [rawValue].
  EduLiveEquationSpec withParamValue(String name, double rawValue) {
    var changed = false;
    final next = <EduScrubParam>[
      for (final p in params)
        if (p.name == name)
          () {
            final updated = p.withValue(rawValue);
            if (updated.value != p.value) changed = true;
            return updated;
          }()
        else
          p,
    ];
    return changed ? copyWith(params: next) : this;
  }

  /// Resets a single parameter [name] back to its default value.
  EduLiveEquationSpec withParamReset(String name) {
    final target = paramByName(name);
    if (target == null) return this;
    return withParamValue(name, target.defaultValue);
  }

  /// Returns an updated spec with [probeX] clamped to `[xMin, xMax]`.
  EduLiveEquationSpec withProbeX(double rawX) {
    final lo = math.min(xMin, xMax);
    final hi = math.max(xMin, xMax);
    final clamped = rawX.isFinite ? rawX.clamp(lo, hi) : lo;
    final clean = clamped.abs() < 1e-12 ? 0.0 : clamped;
    return clean == probeX ? this : copyWith(probeX: clean);
  }

  /// Resets every parameter to its `defaultValue` and optionally resets `probeX`.
  EduLiveEquationSpec resetAll({double? initialProbeX}) {
    final resetParams = <EduScrubParam>[for (final p in params) p.reset()];
    final lo = math.min(xMin, xMax);
    final hi = math.max(xMin, xMax);
    final nextProbe = initialProbeX != null ? initialProbeX.clamp(lo, hi) : probeX.clamp(lo, hi);
    return copyWith(params: resetParams, probeX: nextProbe);
  }

  EduLiveEquationSpec copyWith({
    String? title,
    String? expression,
    String? lhs,
    String? independentVar,
    List<EduScrubParam>? params,
    double? xMin,
    double? xMax,
    double? yMin,
    double? yMax,
    double? probeX,
    (double, double)? integralRange,
    bool clearIntegralRange = false,
    List<EduLiveEquationSpec>? presets,
  }) => EduLiveEquationSpec(
    title: title ?? this.title,
    expression: expression ?? this.expression,
    lhs: lhs ?? this.lhs,
    independentVar: independentVar ?? this.independentVar,
    params: params ?? this.params,
    xMin: xMin ?? this.xMin,
    xMax: xMax ?? this.xMax,
    yMin: yMin ?? this.yMin,
    yMax: yMax ?? this.yMax,
    probeX: probeX ?? this.probeX,
    integralRange: clearIntegralRange ? null : (integralRange ?? this.integralRange),
    presets: presets ?? this.presets,
  );

  Map<String, Object?> toJson() => _toJson(includePresets: true);

  Map<String, Object?> _toJson({required bool includePresets}) => <String, Object?>{
    'title': title,
    'lhs': lhs,
    'expression': expression,
    'independentVar': independentVar,
    'params': <Map<String, Object?>>[for (final p in params) p.toJson()],
    'xMin': xMin,
    'xMax': xMax,
    'yMin': yMin,
    'yMax': yMax,
    'probeX': probeX,
    if (integralRange case (final a, final b)) 'integralRange': <double>[a, b],
    if (includePresets && presets.isNotEmpty)
      'presets': <Map<String, Object?>>[for (final preset in presets) preset._toJson(includePresets: false)],
  };

  static EduLiveEquationSpec? tryParse(Map<Object?, Object?> json) => _tryParseInternal(json, allowPresets: true);

  static EduLiveEquationSpec? _tryParseInternal(Map<Object?, Object?> json, {required bool allowPresets}) {
    final exprRaw = _asNonEmptyString(json['expression']) ?? _asNonEmptyString(json['expr']);
    if (exprRaw == null) return null;

    // Accept either a bare expression or a full `lhs = rhs` formula string.
    final split = _splitLhsRhs(exprRaw);
    if (split == null) return null;
    final exprText = split.rhs;
    final parsed = EduMathExpr.parse(exprText);
    if (parsed == null) return null;

    final indep =
        _asNonEmptyString(json['independentVar']) ??
        _asNonEmptyString(json['var']) ??
        split.inferredVar ??
        _inferIndependentVar(parsed.variables);
    final lhs = _asNonEmptyString(json['lhs']) ?? split.lhs ?? (indep == 'x' ? 'y' : 'f($indep)');
    final title = _asNonEmptyString(json['title']) ?? '$lhs = $exprText';

    final params = <EduScrubParam>[];
    final rawParams = json['params'];
    if (rawParams is List) {
      for (final item in rawParams) {
        if (item is Map) {
          final p = EduScrubParam.tryParse(item);
          if (p != null) params.add(p);
        }
      }
    }

    var xMin = _asFiniteDouble(json['xMin']) ?? -6.0;
    var xMax = _asFiniteDouble(json['xMax']) ?? 6.0;
    if (xMin == xMax) {
      xMin -= 5.0;
      xMax += 5.0;
    } else if (xMin > xMax) {
      final tmp = xMin;
      xMin = xMax;
      xMax = tmp;
    }

    var yMin = _asFiniteDouble(json['yMin']) ?? -6.0;
    var yMax = _asFiniteDouble(json['yMax']) ?? 6.0;
    if (yMin == yMax) {
      yMin -= 5.0;
      yMax += 5.0;
    } else if (yMin > yMax) {
      final tmp = yMin;
      yMin = yMax;
      yMax = tmp;
    }

    final rawProbe = _asFiniteDouble(json['probeX']) ?? (0.5 * (xMin + xMax));
    final probeX = rawProbe.clamp(xMin, xMax);
    final integralRange = _parseRange(json['integralRange']);

    final parsedPresets = <EduLiveEquationSpec>[];
    if (allowPresets && json['presets'] is List) {
      for (final item in json['presets']! as List<Object?>) {
        if (item is Map) {
          final preset = _tryParseInternal(item, allowPresets: false);
          if (preset != null) parsedPresets.add(preset);
        }
      }
    }

    return EduLiveEquationSpec(
      title: title,
      expression: exprText,
      lhs: lhs,
      independentVar: indep,
      params: params,
      xMin: xMin,
      xMax: xMax,
      yMin: yMin,
      yMax: yMax,
      probeX: probeX,
      integralRange: integralRange,
      presets: parsedPresets,
    );
  }

  /// Automatically constructs a scrubbable [EduLiveEquationSpec] from a raw
  /// formula such as:
  /// - `'y = a*x^2 + b*x + c'` (detects free parameters `a`, `b`, `c`)
  /// - `'f(x) = A*sin(w*x + p)'` (detects `A`, `w`, `p`)
  /// - `'y = 2*x^2 - 3*x + 1'` (extracts numeric literals into scrub params!)
  /// - `'x^2 - 4'` or `'1/x'` or `'sin(x)'`
  ///
  /// Returns `null` if [formula] cannot be parsed as a valid math expression.
  static EduLiveEquationSpec? fromFormula(
    String formula, {
    String? title,
    String? independentVar,
    double? xMin,
    double? xMax,
    double? yMin,
    double? yMax,
    double? probeX,
    (double, double)? integralRange,
  }) {
    final trimmed = formula.trim();
    if (trimmed.isEmpty || trimmed.length > EduMathExpr.maxInputLength) return null;

    final split = _splitLhsRhs(trimmed);
    if (split == null) return null;
    final rhsNormalized = _normalizeFormulaSyntax(split.rhs);
    final parsed = EduMathExpr.parse(rhsNormalized);
    if (parsed == null) return null;

    final indep = independentVar ?? split.inferredVar ?? _inferIndependentVar(parsed.variables);
    final lhs = split.lhs ?? (indep == 'x' ? 'y' : 'f($indep)');

    // Collect free parameters in left-to-right appearance order.
    final orderedFreeVars = _extractOrderedIdentifiers(rhsNormalized, exclude: <String>{indep, 'pi', 'e'});
    final freeParams = <String>[
      for (final v in orderedFreeVars)
        if (parsed.variables.contains(v)) v,
    ];

    late final String finalExpression;
    late final List<EduScrubParam> params;

    if (freeParams.isNotEmpty) {
      finalExpression = rhsNormalized;
      params = <EduScrubParam>[for (final name in freeParams) _buildHeuristicParam(name)];
    } else {
      // No symbolic free parameters: extract numeric literals into scrubbable
      // parameters (Bret Victor-style direct manipulation of concrete numbers).
      final extracted = _extractNumericLiteralParams(rhsNormalized, independentVar: indep);
      finalExpression = extracted.expression;
      params = extracted.params;
    }

    // Re-verify rewritten expression parses cleanly.
    final verified = EduMathExpr.parse(finalExpression);
    if (verified == null) return null;

    final isTimeDomain = indep == 't';
    final resolvedXMin = xMin ?? (isTimeDomain ? 0.0 : -6.0);
    final resolvedXMax = xMax ?? (isTimeDomain ? 10.0 : 6.0);
    final loX = math.min(resolvedXMin, resolvedXMax);
    final hiX = math.max(resolvedXMin, resolvedXMax);

    final paramMap = <String, double>{for (final p in params) p.name: p.value};
    final autoY = _estimateYRange(verified, loX, hiX, indep, paramMap);
    final resolvedYMin = yMin ?? autoY.$1;
    final resolvedYMax = yMax ?? autoY.$2;
    final loY = math.min(resolvedYMin, resolvedYMax);
    final hiY = math.max(resolvedYMin, resolvedYMax);

    final defaultProbe = probeX ?? (loX <= 1.0 && hiX >= 1.0 ? 1.0 : 0.5 * (loX + hiX));
    final resolvedTitle = title ?? '$lhs = ${split.rhs}';

    return EduLiveEquationSpec(
      title: resolvedTitle,
      expression: finalExpression,
      lhs: lhs,
      independentVar: indep,
      params: params,
      xMin: loX,
      xMax: hiX,
      yMin: loY,
      yMax: hiY,
      probeX: defaultProbe.clamp(loX, hiX),
      integralRange: integralRange,
    );
  }

  // ── Built-in Curated Academic Presets ───────────────────────────────────

  /// 二次函数顶点与判别式: `y = a*x^2 + b*x + c`
  static const EduLiveEquationSpec quadraticPreset = EduLiveEquationSpec(
    title: '二次函数 · 顶点与判别式',
    lhs: 'y',
    expression: 'a*x^2 + b*x + c',
    independentVar: 'x',
    params: <EduScrubParam>[
      EduScrubParam(
        name: 'a',
        label: 'a',
        value: 1.0,
        min: -4.0,
        max: 4.0,
        step: 0.1,
        defaultValue: 1.0,
        description: '二次项系数（开口方向与宽窄）',
      ),
      EduScrubParam(
        name: 'b',
        label: 'b',
        value: -2.0,
        min: -6.0,
        max: 6.0,
        step: 0.1,
        defaultValue: -2.0,
        description: '一次项系数（对称轴位置）',
      ),
      EduScrubParam(
        name: 'c',
        label: 'c',
        value: -3.0,
        min: -6.0,
        max: 6.0,
        step: 0.1,
        defaultValue: -3.0,
        description: '常数项（y 轴截距）',
      ),
    ],
    xMin: -5.0,
    xMax: 7.0,
    yMin: -6.0,
    yMax: 8.0,
    probeX: 2.0,
    integralRange: (0.0, 3.0),
  );

  /// 阻尼简谐振动: `x(t) = A*exp(-g*t)*cos(w*t + p)`
  static const EduLiveEquationSpec dampedOscillationPreset = EduLiveEquationSpec(
    title: '阻尼简谐振动',
    lhs: 'x(t)',
    expression: 'A*exp(-g*t)*cos(w*t + p)',
    independentVar: 't',
    params: <EduScrubParam>[
      EduScrubParam(
        name: 'A',
        label: 'A',
        value: 2.5,
        min: 0.2,
        max: 4.0,
        step: 0.1,
        defaultValue: 2.5,
        unit: 'm',
        description: '初始振幅',
      ),
      EduScrubParam(
        name: 'g',
        label: 'γ',
        value: 0.3,
        min: 0.0,
        max: 1.5,
        step: 0.05,
        defaultValue: 0.3,
        unit: 's⁻¹',
        description: '阻尼衰减系数',
      ),
      EduScrubParam(
        name: 'w',
        label: 'ω',
        value: 2.6,
        min: 0.5,
        max: 6.0,
        step: 0.1,
        defaultValue: 2.6,
        unit: 'rad/s',
        description: '角频率',
      ),
      EduScrubParam(
        name: 'p',
        label: 'φ',
        value: 0.0,
        min: -3.14,
        max: 3.14,
        step: 0.05,
        defaultValue: 0.0,
        unit: 'rad',
        description: '初相位',
      ),
    ],
    xMin: 0.0,
    xMax: 10.0,
    yMin: -3.5,
    yMax: 3.5,
    probeX: 1.5,
    integralRange: (0.0, 4.0),
  );

  /// 指数增长与衰减: `y = N*exp(k*x) + c`
  static const EduLiveEquationSpec exponentialPreset = EduLiveEquationSpec(
    title: '指数增长与衰减',
    lhs: 'y',
    expression: 'N*exp(k*x) + c',
    independentVar: 'x',
    params: <EduScrubParam>[
      EduScrubParam(
        name: 'N',
        label: 'N₀',
        value: 1.5,
        min: -4.0,
        max: 4.0,
        step: 0.1,
        defaultValue: 1.5,
        description: '初始规模系数',
      ),
      EduScrubParam(
        name: 'k',
        label: 'k',
        value: 0.45,
        min: -1.5,
        max: 1.5,
        step: 0.05,
        defaultValue: 0.45,
        unit: 's⁻¹',
        description: '增长/衰减率',
      ),
      EduScrubParam(
        name: 'c',
        label: 'c',
        value: 0.0,
        min: -4.0,
        max: 4.0,
        step: 0.1,
        defaultValue: 0.0,
        description: '水平渐近线偏置',
      ),
    ],
    xMin: -4.0,
    xMax: 5.0,
    yMin: -3.0,
    yMax: 10.0,
    probeX: 1.0,
    integralRange: (0.0, 2.0),
  );

  /// 正弦波振幅频率相位: `f(x) = A*sin(w*x + p) + d`
  static const EduLiveEquationSpec sineWavePreset = EduLiveEquationSpec(
    title: '正弦波 · 振幅频率相位',
    lhs: 'f(x)',
    expression: 'A*sin(w*x + p) + d',
    independentVar: 'x',
    params: <EduScrubParam>[
      EduScrubParam(
        name: 'A',
        label: 'A',
        value: 2.0,
        min: -4.0,
        max: 4.0,
        step: 0.1,
        defaultValue: 2.0,
        description: '振幅',
      ),
      EduScrubParam(
        name: 'w',
        label: 'ω',
        value: 1.5,
        min: 0.2,
        max: 5.0,
        step: 0.1,
        defaultValue: 1.5,
        unit: 'rad/s',
        description: '角频率',
      ),
      EduScrubParam(
        name: 'p',
        label: 'φ',
        value: 0.0,
        min: -3.14,
        max: 3.14,
        step: 0.05,
        defaultValue: 0.0,
        unit: 'rad',
        description: '初相位',
      ),
      EduScrubParam(
        name: 'd',
        label: 'd',
        value: 0.0,
        min: -3.0,
        max: 3.0,
        step: 0.1,
        defaultValue: 0.0,
        description: '纵向偏置',
      ),
    ],
    xMin: -6.28,
    xMax: 6.28,
    yMin: -4.5,
    yMax: 4.5,
    probeX: 1.0,
    integralRange: (0.0, 3.14),
  );

  /// Curated showcase presets spanning algebra, physics, and calculus.
  static const List<EduLiveEquationSpec> curatedPresets = <EduLiveEquationSpec>[
    quadraticPreset,
    dampedOscillationPreset,
    exponentialPreset,
    sineWavePreset,
  ];

  /// Default Academic Studio preset bundle starting on [quadraticPreset].
  static EduLiveEquationSpec studioDefault() => quadraticPreset.copyWith(presets: curatedPresets);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduLiveEquationSpec) return false;
    if (title != other.title ||
        expression != other.expression ||
        lhs != other.lhs ||
        independentVar != other.independentVar ||
        xMin != other.xMin ||
        xMax != other.xMax ||
        yMin != other.yMin ||
        yMax != other.yMax ||
        probeX != other.probeX ||
        integralRange != other.integralRange ||
        params.length != other.params.length ||
        presets.length != other.presets.length) {
      return false;
    }
    for (var i = 0; i < params.length; i++) {
      if (params[i] != other.params[i]) return false;
    }
    for (var i = 0; i < presets.length; i++) {
      if (presets[i] != other.presets[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    title,
    expression,
    lhs,
    independentVar,
    xMin,
    xMax,
    yMin,
    yMax,
    probeX,
    integralRange,
    Object.hashAll(params),
    Object.hashAll(presets),
  );
}

// ---------------------------------------------------------------------------
// Numerical Analysis Data Structures
// ---------------------------------------------------------------------------

/// A single `(x, y)` point on a sampled function curve.
final class EduCurvePoint {
  const EduCurvePoint(this.x, this.y);

  final double x;
  final double y;

  @override
  bool operator ==(Object other) => identical(this, other) || (other is EduCurvePoint && x == other.x && y == other.y);

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => '($x, $y)';
}

/// A continuous polyline segment separated from neighboring segments by
/// domain gaps, poles, or jump discontinuities.
final class EduCurveSegment {
  const EduCurveSegment(this.points);

  final List<EduCurvePoint> points;
}

/// A real root `f(x) ≈ 0` found within `[xMin, xMax]`.
final class EduRootPoint {
  const EduRootPoint({required this.x, required this.residual});

  final double x;
  final double residual;

  @override
  String toString() => 'EduRootPoint(x=$x, residual=$residual)';
}

enum EduExtremumKind { localMax, localMin }

/// A local maximum or minimum detected via sign changes of `f'(x)`.
final class EduExtremumPoint {
  const EduExtremumPoint({required this.x, required this.y, required this.kind});

  final double x;
  final double y;
  final EduExtremumKind kind;

  @override
  String toString() => 'EduExtremumPoint(${kind.name}, x=$x, y=$y)';
}

/// Evaluation snapshot at the draggable tangent/readout probe `x = probeX`.
final class EduProbeSnapshot {
  const EduProbeSnapshot({required this.x, required this.y, required this.derivative, required this.tangentIntercept});

  final double x;
  final double? y;
  final double? derivative;
  final double? tangentIntercept;

  bool get isDefined => y != null;

  /// Evaluates the tangent line `T(evalX) = y + f'(x) * (evalX - x)`.
  double? evalTangent(double evalX) {
    final y0 = y;
    final m = derivative;
    if (y0 == null || m == null || !evalX.isFinite) return null;
    final res = y0 + m * (evalX - x);
    return res.isFinite ? res : null;
  }
}

/// Definite integral snapshot over `[lower, upper]` plus curve slices for area shading.
final class EduIntegralSnapshot {
  const EduIntegralSnapshot({
    required this.lower,
    required this.upper,
    required this.value,
    required this.shadedSegments,
  });

  final double lower;
  final double upper;
  final double? value;
  final List<EduCurveSegment> shadedSegments;
}

/// Full real-time analysis output consumed by the 120fps canvas painter and
/// numerical invariant strip.
final class EduLiveEquationAnalysis {
  const EduLiveEquationAnalysis({
    required this.spec,
    required this.isValid,
    this.errorMessage,
    required this.segments,
    required this.roots,
    required this.extrema,
    required this.probe,
    required this.integral,
    required this.interpolatedFormula,
  });

  final EduLiveEquationSpec spec;
  final bool isValid;
  final String? errorMessage;
  final List<EduCurveSegment> segments;
  final List<EduRootPoint> roots;
  final List<EduExtremumPoint> extrema;
  final EduProbeSnapshot probe;
  final EduIntegralSnapshot? integral;
  final String interpolatedFormula;
}

// ---------------------------------------------------------------------------
// Pure-Dart Numerical Evaluator
// ---------------------------------------------------------------------------

abstract final class EduLiveEquationEvaluator {
  static const int _maxRoots = 24;
  static const int _maxExtrema = 16;

  /// Performs a full synchronous evaluation of [spec]: curve segmentation,
  /// real root finding, tangent/derivative probe, local extrema, definite
  /// integral, and formatted interpolated formula.
  static EduLiveEquationAnalysis analyze(EduLiveEquationSpec spec, {int sampleCount = 320}) {
    final expr = spec.parseExpression();
    final interpolated = formatInterpolatedFormula(spec);
    if (expr == null) {
      return EduLiveEquationAnalysis(
        spec: spec,
        isValid: false,
        errorMessage: '表达式无法解析：${spec.expression}',
        segments: const <EduCurveSegment>[],
        roots: const <EduRootPoint>[],
        extrema: const <EduExtremumPoint>[],
        probe: EduProbeSnapshot(x: spec.probeX, y: null, derivative: null, tangentIntercept: null),
        integral: null,
        interpolatedFormula: interpolated,
      );
    }

    final paramMap = spec.paramValues;
    final xMin = math.min(spec.xMin, spec.xMax);
    final xMax = math.max(spec.xMin, spec.xMax);
    final yMin = math.min(spec.yMin, spec.yMax);
    final yMax = math.max(spec.yMin, spec.yMax);
    final clampedSamples = sampleCount.clamp(64, 1200);

    double? f(double x) => expr.evalAt(x, variable: spec.independentVar, extraVars: paramMap);
    double? df(double x) => expr.derivativeAt(x, variable: spec.independentVar, extraVars: paramMap);

    final segments = _sampleCurveSegments(
      f: f,
      xMin: xMin,
      xMax: xMax,
      yMin: yMin,
      yMax: yMax,
      sampleCount: clampedSamples,
    );

    final roots = _findRealRoots(
      f: f,
      xMin: xMin,
      xMax: xMax,
      ySpan: math.max(1.0, yMax - yMin),
      gridSteps: math.max(clampedSamples, 400),
    );

    final extrema = _findLocalExtrema(
      f: f,
      df: df,
      xMin: xMin,
      xMax: xMax,
      ySpan: math.max(1.0, yMax - yMin),
      gridSteps: 220,
    );

    final probeX = spec.probeX.clamp(xMin, xMax);
    final probeY = f(probeX);
    final probeSlope = df(probeX);
    final tangentIntercept = (probeY != null && probeSlope != null && (probeY - probeSlope * probeX).isFinite)
        ? (probeY - probeSlope * probeX)
        : null;
    final probe = EduProbeSnapshot(x: probeX, y: probeY, derivative: probeSlope, tangentIntercept: tangentIntercept);

    EduIntegralSnapshot? integral;
    if (spec.integralRange case (final a, final b)) {
      integral = _computeIntegral(
        expr: expr,
        spec: spec,
        paramMap: paramMap,
        f: f,
        lower: a,
        upper: b,
        yMin: yMin,
        yMax: yMax,
      );
    }

    return EduLiveEquationAnalysis(
      spec: spec,
      isValid: true,
      segments: segments,
      roots: roots,
      extrema: extrema,
      probe: probe,
      integral: integral,
      interpolatedFormula: interpolated,
    );
  }

  /// Splits [spec]'s equation into inline display segments alternating static
  /// math text and interactive [EduFormulaParamSegment] scrub-pills.
  static List<EduFormulaSegment> buildFormulaSegments(EduLiveEquationSpec spec) {
    final paramNames = <String>{for (final p in spec.params) p.name};
    final tokens = _lexDisplayTokens(spec.expression);
    final segments = <EduFormulaSegment>[];
    final textBuf = StringBuffer('${spec.lhs} = ');

    void flushText() {
      if (textBuf.isNotEmpty) {
        segments.add(EduFormulaTextSegment(textBuf.toString()));
        textBuf.clear();
      }
    }

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      final prev = i > 0 ? tokens[i - 1] : null;
      final next = i + 1 < tokens.length ? tokens[i + 1] : null;

      if (tok.kind == _DispTokKind.ident && paramNames.contains(tok.text)) {
        flushText();
        segments.add(EduFormulaParamSegment(tok.text));
        continue;
      }

      // Convert `^2` / `^3` into clean Unicode superscripts when followed by a
      // single integer digit and not another exponent.
      if (tok.kind == _DispTokKind.op && tok.text == '^' && next != null && next.kind == _DispTokKind.number) {
        if (next.text == '2') {
          textBuf.write('²');
          i++;
          continue;
        }
        if (next.text == '3') {
          textBuf.write('³');
          i++;
          continue;
        }
      }

      if (tok.kind == _DispTokKind.op && tok.text == '*') {
        // Omit explicit `*` for natural algebra (`a x²`, `2 sin(x)`), or use `·`
        // between two adjacent numeric/paren/function-call clusters.
        final prevIsParamOrNum =
            prev != null &&
            (prev.kind == _DispTokKind.number || (prev.kind == _DispTokKind.ident && paramNames.contains(prev.text)));
        final nextIsVarOrParen =
            next != null &&
            (next.kind == _DispTokKind.ident && !paramNames.contains(next.text) || next.kind == _DispTokKind.lparen);
        if (prevIsParamOrNum && nextIsVarOrParen) {
          continue;
        }
        textBuf.write('·');
        continue;
      }

      if (tok.kind == _DispTokKind.op && (tok.text == '+' || tok.text == '-')) {
        final isUnary = prev == null || prev.kind == _DispTokKind.lparen || prev.kind == _DispTokKind.op;
        if (isUnary) {
          textBuf.write(tok.text == '-' ? '−' : '+');
        } else {
          textBuf.write(tok.text == '-' ? ' − ' : ' + ');
        }
        continue;
      }

      if (tok.kind == _DispTokKind.op && tok.text == '/') {
        textBuf.write(' / ');
        continue;
      }

      if (tok.kind == _DispTokKind.ident) {
        textBuf.write(_prettySymbolName(tok.text));
        continue;
      }

      textBuf.write(tok.text);
    }

    flushText();
    return segments;
  }

  /// Generates a clean live-interpolated formula string with current parameter
  /// values substituted (e.g. `y = 2.0x² - 3.0x + 1.0`).
  static String formatInterpolatedFormula(EduLiveEquationSpec spec) {
    final paramByName = <String, EduScrubParam>{for (final p in spec.params) p.name: p};
    final tokens = _lexDisplayTokens(spec.expression);
    final parts = <String>[];

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      final prev = i > 0 ? tokens[i - 1] : null;
      final next = i + 1 < tokens.length ? tokens[i + 1] : null;

      if (tok.kind == _DispTokKind.ident && paramByName.containsKey(tok.text)) {
        final p = paramByName[tok.text]!;
        final val = p.value.abs() < 1e-12 ? 0.0 : p.value;
        final isNeg = val < 0;
        final absFormatted = p.copyWith(value: val.abs()).formatValue();
        final fullFormatted = p.formatValue();

        // Collapse binary `+ (-b)` into `- b`, and `- (-b)` into `+ b`.
        if (isNeg && parts.isNotEmpty && (parts.last == ' + ' || parts.last == ' - ')) {
          parts[parts.length - 1] = parts.last == ' + ' ? ' - ' : ' + ';
          parts.add(absFormatted);
          continue;
        }
        // Collapse unary `-(-b)` into `b`.
        if (isNeg && parts.isNotEmpty && parts.last == '-') {
          parts.removeLast();
          parts.add(absFormatted);
          continue;
        }
        // Parenthesize negative base of a power or divisor/factor.
        final needsParens =
            isNeg &&
            ((next != null && next.kind == _DispTokKind.op && next.text == '^') ||
                (prev != null && prev.kind == _DispTokKind.op && (prev.text == '*' || prev.text == '/')));
        parts.add(needsParens ? '($fullFormatted)' : fullFormatted);
        continue;
      }

      if (tok.kind == _DispTokKind.op && tok.text == '^' && next != null && next.kind == _DispTokKind.number) {
        if (next.text == '2') {
          parts.add('²');
          i++;
          continue;
        }
        if (next.text == '3') {
          parts.add('³');
          i++;
          continue;
        }
      }

      if (tok.kind == _DispTokKind.op && tok.text == '*') {
        final prevIsCoeff =
            prev != null &&
            (prev.kind == _DispTokKind.number ||
                (prev.kind == _DispTokKind.ident && paramByName.containsKey(prev.text)));
        final nextIsVar = next != null && next.kind == _DispTokKind.ident && !paramByName.containsKey(next.text);
        if (prevIsCoeff && nextIsVar) {
          continue;
        }
        parts.add('·');
        continue;
      }

      if (tok.kind == _DispTokKind.op && (tok.text == '+' || tok.text == '-')) {
        final isUnary = prev == null || prev.kind == _DispTokKind.lparen || prev.kind == _DispTokKind.op;
        parts.add(isUnary ? tok.text : ' ${tok.text} ');
        continue;
      }

      if (tok.kind == _DispTokKind.op && tok.text == '/') {
        parts.add('/');
        continue;
      }

      if (tok.kind == _DispTokKind.ident) {
        parts.add(_prettySymbolName(tok.text));
        continue;
      }

      parts.add(tok.text);
    }

    return '${spec.lhs} = ${parts.join()}';
  }

  /// Trims trailing zeros and keeps three significant digits for small values
  /// that would otherwise round to zero (unless [forceDecimal] is set).
  static String formatNumber(double value, {int maxDecimals = 2, bool forceDecimal = false}) {
    if (!value.isFinite) return '—';
    final clean = value.abs() < 1e-9 ? 0.0 : value;
    final fixed = clean.toStringAsFixed(maxDecimals);
    if (forceDecimal || maxDecimals == 0) {
      return fixed == '-0' || fixed.startsWith('-0.0') && clean == 0.0 ? fixed.substring(1) : fixed;
    }
    var trimmed = fixed;
    if (trimmed.contains('.')) {
      trimmed = trimmed.replaceFirst(RegExp(r'0+$'), '');
      if (trimmed.endsWith('.')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
    }
    if (clean != 0 && (trimmed == '0' || trimmed == '-0')) {
      return double.parse(clean.toStringAsPrecision(3)).toString();
    }
    return trimmed == '-0' ? '0' : trimmed;
  }

  // ── Internal: Curve Segmentation ────────────────────────────────────────

  static List<EduCurveSegment> _sampleCurveSegments({
    required double? Function(double x) f,
    required double xMin,
    required double xMax,
    required double yMin,
    required double yMax,
    required int sampleCount,
  }) {
    final segments = <EduCurveSegment>[];
    var current = <EduCurvePoint>[];

    final ySpan = math.max(1.0, (yMax - yMin).abs());
    final yCenter = 0.5 * (yMin + yMax);
    final blowupLimit = math.max(ySpan * 14.0, 1e4);
    final jumpThreshold = ySpan * 1.8;

    void flush() {
      if (current.isNotEmpty) {
        segments.add(EduCurveSegment(List<EduCurvePoint>.unmodifiable(current)));
        current = <EduCurvePoint>[];
      }
    }

    double? prevDeltaY;
    for (var i = 0; i <= sampleCount; i++) {
      final t = i / sampleCount;
      final x = xMin + (xMax - xMin) * t;
      final y = f(x);

      if (y == null || !y.isFinite || (y - yCenter).abs() > blowupLimit) {
        flush();
        prevDeltaY = null;
        continue;
      }

      if (current.isNotEmpty) {
        final prev = current.last;
        final dy = (y - prev.y).abs();
        if (_hasDiscontinuityBetween(
          f: f,
          x0: prev.x,
          y0: prev.y,
          x1: x,
          y1: y,
          yCenter: yCenter,
          ySpan: ySpan,
          blowupLimit: blowupLimit,
          jumpThreshold: jumpThreshold,
          prevDeltaY: prevDeltaY,
        )) {
          flush();
          prevDeltaY = null;
        } else {
          prevDeltaY = dy;
        }
      }

      current.add(EduCurvePoint(x, y));
    }

    flush();
    return segments;
  }

  static bool _hasDiscontinuityBetween({
    required double? Function(double x) f,
    required double x0,
    required double y0,
    required double x1,
    required double y1,
    required double yCenter,
    required double ySpan,
    required double blowupLimit,
    required double jumpThreshold,
    required double? prevDeltaY,
  }) {
    final dy = (y1 - y0).abs();
    final suspiciousJump =
        dy > jumpThreshold ||
        (prevDeltaY != null && dy > math.max(0.45, ySpan * 0.08) && dy > math.max(prevDeltaY * 12.0, 0.5));
    if (!suspiciousJump) return false;

    final xMid = 0.5 * (x0 + x1);
    final yMid = f(xMid);
    if (yMid == null || !yMid.isFinite || (yMid - yCenter).abs() > blowupLimit) {
      return true;
    }

    final lo = math.min(y0, y1);
    final hi = math.max(y0, y1);
    // Pole sign-flip (e.g. 1/(x - c) or tan(x)): midpoint overshoots outside [lo, hi].
    if (dy > jumpThreshold && (yMid < lo - 0.1 * ySpan || yMid > hi + 0.1 * ySpan)) {
      return true;
    }

    // Refine with two inner probes to separate vertical asymptotes / step jumps
    // from legitimately steep smooth curves.
    final xQ1 = x0 + 0.25 * (x1 - x0);
    final xQ3 = x0 + 0.75 * (x1 - x0);
    final yQ1 = f(xQ1);
    final yQ3 = f(xQ3);
    if (yQ1 == null || yQ3 == null || !yQ1.isFinite || !yQ3.isFinite) {
      return true;
    }
    if ((yQ1 - yCenter).abs() > blowupLimit || (yQ3 - yCenter).abs() > blowupLimit) {
      return true;
    }

    // Opposite-side giant blowup across the viewport (classic odd pole like 1/x).
    if (dy > jumpThreshold && ((y0 - yCenter) * (y1 - yCenter) < 0)) {
      final midLinear = 0.5 * (y0 + y1);
      final nonLinearity = (yMid - midLinear).abs();
      if (nonLinearity > 0.35 * dy) return true;
      // Also check slope explosion near the center vs endpoints.
      final centerSlope = (yQ3 - yQ1).abs() / (xQ3 - xQ1);
      final outerSlope = ((yQ1 - y0).abs() + (y1 - yQ3).abs()) / (0.5 * (x1 - x0));
      if (centerSlope > 3.5 * math.max(1.0, outerSlope)) return true;
    }

    // Step discontinuity (e.g. floor(x), ceil(x)): flat on both sides, jump in middle.
    final leftFlat = (yQ1 - y0).abs() <= 0.08 * dy;
    final rightFlat = (y1 - yQ3).abs() <= 0.08 * dy;
    final middleJump = (yQ3 - yQ1).abs() >= 0.8 * dy;
    if (dy >= 0.45 && leftFlat && rightFlat && middleJump) {
      return true;
    }

    return false;
  }

  // ── Internal: Real Root Finder ──────────────────────────────────────────

  static List<EduRootPoint> _findRealRoots({
    required double? Function(double x) f,
    required double xMin,
    required double xMax,
    required double ySpan,
    required int gridSteps,
  }) {
    final candidates = <EduRootPoint>[];
    final xs = List<double>.generate(gridSteps + 1, (i) => xMin + (xMax - xMin) * (i / gridSteps), growable: false);
    final ys = List<double?>.generate(gridSteps + 1, (i) => f(xs[i]), growable: false);

    for (var i = 0; i <= gridSteps; i++) {
      final y0 = ys[i];
      if (y0 == null || !y0.isFinite) continue;

      if (y0 == 0) {
        candidates.add(EduRootPoint(x: xs[i].abs() < 1e-12 ? 0.0 : xs[i], residual: 0));
        continue;
      }

      if (i < gridSteps) {
        final y1 = ys[i + 1];
        if (y1 != null && y1.isFinite && y0 * y1 < 0) {
          final refined = _bisectRoot(f, xs[i], y0, xs[i + 1], y1);
          if (refined != null) candidates.add(refined);
        }
      }

      // Touching / even-multiplicity root check (e.g. y = x^2 touching 0).
      if (i > 0 && i < gridSteps) {
        final yPrev = ys[i - 1];
        final yNext = ys[i + 1];
        if (yPrev != null &&
            yNext != null &&
            yPrev.isFinite &&
            yNext.isFinite &&
            y0.abs() < yPrev.abs() &&
            y0.abs() <= yNext.abs() &&
            y0.abs() <= math.max(0.08, ySpan * 0.02)) {
          final touched = _refineTouchingRoot(f, xs[i - 1], xs[i + 1]);
          if (touched != null) candidates.add(touched);
        }
      }
    }

    if (candidates.isEmpty) return const <EduRootPoint>[];
    candidates.sort((a, b) => a.x.compareTo(b.x));

    final dedupTol = math.max(1e-4, (xMax - xMin) * 5e-4);
    final deduped = <EduRootPoint>[];
    for (final r in candidates) {
      if (deduped.isEmpty || (r.x - deduped.last.x).abs() > dedupTol) {
        deduped.add(r);
      } else if (r.residual < deduped.last.residual) {
        deduped[deduped.length - 1] = r;
      }
      if (deduped.length >= _maxRoots) break;
    }
    return deduped;
  }

  static EduRootPoint? _bisectRoot(double? Function(double x) f, double a, double fa, double b, double fb) {
    var lo = a;
    var hi = b;
    var fLo = fa;
    var fHi = fb;
    final initialMag = math.max(fa.abs(), fb.abs());

    for (var iter = 0; iter < 54; iter++) {
      final mid = 0.5 * (lo + hi);
      final fMid = f(mid);
      if (fMid == null || !fMid.isFinite) return null;
      if (fMid == 0 || (hi - lo) <= 1e-10) {
        // Reject poles/asymptotes where |f(mid)| blows up instead of shrinking to 0.
        if (fMid.abs() > 1e-4 || fMid.abs() > initialMag * 0.5 + 1e-6) return null;
        final xClean = mid.abs() < 1e-10 ? 0.0 : mid;
        return EduRootPoint(x: xClean, residual: fMid.abs());
      }
      if (fLo * fMid <= 0) {
        hi = mid;
        fHi = fMid;
      } else if (fMid * fHi <= 0) {
        lo = mid;
        fLo = fMid;
      } else {
        return null;
      }
    }

    final mid = 0.5 * (lo + hi);
    final fMid = f(mid);
    if (fMid == null || !fMid.isFinite || fMid.abs() > 1e-4) return null;
    return EduRootPoint(x: mid.abs() < 1e-10 ? 0.0 : mid, residual: fMid.abs());
  }

  static EduRootPoint? _refineTouchingRoot(double? Function(double x) f, double a, double b) {
    const phi = 0.6180339887498949; // (sqrt(5) - 1) / 2
    var lo = a;
    var hi = b;
    var x1 = hi - phi * (hi - lo);
    var x2 = lo + phi * (hi - lo);
    var f1 = f(x1)?.abs();
    var f2 = f(x2)?.abs();
    if (f1 == null || f2 == null) return null;

    for (var iter = 0; iter < 46 && (hi - lo) > 1e-10; iter++) {
      if (f1! <= f2!) {
        hi = x2;
        x2 = x1;
        f2 = f1;
        x1 = hi - phi * (hi - lo);
        f1 = f(x1)?.abs();
        if (f1 == null) return null;
      } else {
        lo = x1;
        x1 = x2;
        f1 = f2;
        x2 = lo + phi * (hi - lo);
        f2 = f(x2)?.abs();
        if (f2 == null) return null;
      }
    }

    final xBest = 0.5 * (lo + hi);
    final yBest = f(xBest);
    if (yBest == null || !yBest.isFinite || yBest.abs() > 1e-6) return null;
    // A nonzero minimum levels off across the final bracket, even if tiny.
    final yLo = f(lo)?.abs();
    final yHi = f(hi)?.abs();
    if (yLo == null || yHi == null || yBest.abs() > 0.5 * math.max(yLo, yHi)) return null;
    return EduRootPoint(x: xBest.abs() < 1e-10 ? 0.0 : xBest, residual: yBest.abs());
  }

  // ── Internal: Local Extrema Finder ──────────────────────────────────────

  static List<EduExtremumPoint> _findLocalExtrema({
    required double? Function(double x) f,
    required double? Function(double x) df,
    required double xMin,
    required double xMax,
    required double ySpan,
    required int gridSteps,
  }) {
    final candidates = <EduExtremumPoint>[];
    final dx = (xMax - xMin) / gridSteps;
    final eps = math.min(dx * 0.15, 1e-4);

    double? prevX;
    double? prevD;

    for (var i = 1; i < gridSteps; i++) {
      final x = xMin + dx * i;
      final d = df(x);
      if (d == null || !d.isFinite) {
        prevX = null;
        prevD = null;
        continue;
      }

      if (d.abs() <= 1e-10) {
        final dL = df(x - eps);
        final dR = df(x + eps);
        final y = f(x);
        if (dL != null && dR != null && y != null && dL * dR < 0) {
          final kind = dL > 0 ? EduExtremumKind.localMax : EduExtremumKind.localMin;
          if (_verifyExtremumShape(f, x, y, eps, kind, ySpan)) {
            candidates.add(EduExtremumPoint(x: x.abs() < 1e-10 ? 0.0 : x, y: y.abs() < 1e-10 ? 0.0 : y, kind: kind));
          }
        }
      } else if (prevX != null && prevD != null && prevD * d < 0) {
        final kind = prevD > 0 ? EduExtremumKind.localMax : EduExtremumKind.localMin;
        final refined = _bisectExtremum(f, df, prevX, prevD, x, d, kind, ySpan);
        if (refined != null) candidates.add(refined);
      }

      prevX = x;
      prevD = d;
    }

    if (candidates.isEmpty) return const <EduExtremumPoint>[];
    candidates.sort((a, b) => a.x.compareTo(b.x));

    final dedupTol = math.max(1e-3, (xMax - xMin) * 2e-3);
    final deduped = <EduExtremumPoint>[];
    for (final e in candidates) {
      if (deduped.isEmpty || (e.x - deduped.last.x).abs() > dedupTol) {
        deduped.add(e);
      }
      if (deduped.length >= _maxExtrema) break;
    }
    return deduped;
  }

  static EduExtremumPoint? _bisectExtremum(
    double? Function(double x) f,
    double? Function(double x) df,
    double a,
    double da,
    double b,
    double db,
    EduExtremumKind kind,
    double ySpan,
  ) {
    var lo = a;
    var hi = b;
    var dLo = da;
    var dHi = db;

    for (var iter = 0; iter < 42; iter++) {
      final mid = 0.5 * (lo + hi);
      final dMid = df(mid);
      if (dMid == null || !dMid.isFinite) return null;
      if (dMid.abs() <= 1e-10 || (hi - lo) <= 1e-8) break;
      if (dLo * dMid <= 0) {
        hi = mid;
        dHi = dMid;
      } else if (dMid * dHi <= 0) {
        lo = mid;
        dLo = dMid;
      } else {
        return null;
      }
    }

    final x = 0.5 * (lo + hi);
    final d = df(x);
    final y = f(x);
    if (d == null || y == null || !d.isFinite || !y.isFinite || d.abs() > 1e-3) return null;
    final eps = math.max(1e-4, (b - a) * 0.05);
    if (!_verifyExtremumShape(f, x, y, eps, kind, ySpan)) return null;
    return EduExtremumPoint(x: x.abs() < 1e-10 ? 0.0 : x, y: y.abs() < 1e-10 ? 0.0 : y, kind: kind);
  }

  static bool _verifyExtremumShape(
    double? Function(double x) f,
    double x,
    double y,
    double eps,
    EduExtremumKind kind,
    double ySpan,
  ) {
    final yL = f(x - eps);
    final yR = f(x + eps);
    if (yL == null || yR == null || !yL.isFinite || !yR.isFinite) return false;
    // Guard against asymptotic singularities masquerading as sign changes of f'.
    if ((yL - y).abs() > ySpan * 4.0 || (yR - y).abs() > ySpan * 4.0) return false;
    const tol = 1e-7;
    return switch (kind) {
      EduExtremumKind.localMax => y >= yL - tol && y >= yR - tol,
      EduExtremumKind.localMin => y <= yL + tol && y <= yR + tol,
    };
  }

  // ── Internal: Definite Integral & Shaded Region ─────────────────────────

  static EduIntegralSnapshot _computeIntegral({
    required EduMathExpr expr,
    required EduLiveEquationSpec spec,
    required Map<String, double> paramMap,
    required double? Function(double x) f,
    required double lower,
    required double upper,
    required double yMin,
    required double yMax,
  }) {
    final a = math.min(lower, upper);
    final b = math.max(lower, upper);
    final shadedSegments = (a == b)
        ? const <EduCurveSegment>[]
        : _sampleCurveSegments(f: f, xMin: a, xMax: b, yMin: yMin, yMax: yMax, sampleCount: 120);

    // If the integration interval splits into >1 segment (discontinuity/pole)
    // or is completely undefined, do not report a spurious integral value.
    final hasGap =
        a != b &&
        (shadedSegments.length != 1 ||
            shadedSegments.first.points.length < 2 ||
            (shadedSegments.first.points.first.x - a).abs() > (b - a) * 0.05 ||
            (shadedSegments.first.points.last.x - b).abs() > (b - a) * 0.05);

    final integralVal = hasGap
        ? null
        : expr.definiteIntegral(lower, upper, subdivisions: 128, variable: spec.independentVar, extraVars: paramMap);

    return EduIntegralSnapshot(lower: lower, upper: upper, value: integralVal, shadedSegments: shadedSegments);
  }
}

// ---------------------------------------------------------------------------
// Internal: Formula Parsing, Literal Extraction & Display Lexing Helpers
// ---------------------------------------------------------------------------

final class _SplitFormula {
  const _SplitFormula({this.lhs, required this.rhs, this.inferredVar});

  final String? lhs;
  final String rhs;
  final String? inferredVar;
}

_SplitFormula? _splitLhsRhs(String raw) {
  final stripped = _stripOuterDelimiters(raw.trim()).replaceAll('＝', '=');
  if (stripped.isEmpty) return null;

  final eqFirst = stripped.indexOf('=');
  if (eqFirst < 0) {
    return _SplitFormula(rhs: stripped);
  }
  if (stripped.indexOf('=', eqFirst + 1) >= 0) {
    return null; // Multiple `=` signs.
  }

  final lhsRaw = stripped.substring(0, eqFirst).trim();
  final rhsRaw = stripped.substring(eqFirst + 1).trim();
  if (lhsRaw.isEmpty || rhsRaw.isEmpty) return null;

  String? inferredVar;
  final fnCallMatch = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*\s*\(\s*([A-Za-z](?:_[A-Za-z0-9]+)?|theta|omega|phi|tau)\s*\)$')
      .firstMatch(lhsRaw);
  if (fnCallMatch != null) {
    inferredVar = fnCallMatch.group(1);
  }
  return _SplitFormula(lhs: lhsRaw, rhs: rhsRaw, inferredVar: inferredVar);
}

String _stripOuterDelimiters(String s) {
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

String _normalizeFormulaSyntax(String s) {
  return s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('×', '*')
      .replaceAll('·', '*')
      .replaceAll('÷', '/')
      .replaceAll('²', '^2')
      .replaceAll('³', '^3')
      .replaceAll('**', '^')
      .trim();
}

String _inferIndependentVar(Set<String> vars) {
  if (vars.contains('x')) return 'x';
  if (vars.contains('t')) return 't';
  if (vars.contains('theta')) return 'theta';
  if (vars.length == 1) return vars.first;
  return 'x';
}

const Set<String> _displayFunctionNames = <String>{
  'sin',
  'cos',
  'tan',
  'sec',
  'csc',
  'cot',
  'asin',
  'acos',
  'atan',
  'arcsin',
  'arccos',
  'arctan',
  'sinh',
  'cosh',
  'tanh',
  'exp',
  'ln',
  'log',
  'log10',
  'lg',
  'log2',
  'sqrt',
  'cbrt',
  'abs',
  'floor',
  'ceil',
};

const Map<String, String> _greekDisplayMap = <String, String>{
  'pi': 'π',
  'alpha': 'α',
  'beta': 'β',
  'gamma': 'γ',
  'delta': 'δ',
  'theta': 'θ',
  'lambda': 'λ',
  'mu': 'μ',
  'sigma': 'σ',
  'tau': 'τ',
  'phi': 'φ',
  'psi': 'ψ',
  'omega': 'ω',
};

String _prettySymbolName(String name) => _greekDisplayMap[name] ?? name;

enum _DispTokKind { number, ident, func, op, lparen, rparen, other }

final class _DispTok {
  const _DispTok(this.kind, this.text, this.start, this.end);

  final _DispTokKind kind;
  final String text;
  final int start;
  final int end;
}

List<_DispTok> _lexDisplayTokens(String src) {
  final out = <_DispTok>[];
  var i = 0;
  final n = src.length;
  while (i < n) {
    final c = src.codeUnitAt(i);
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
      i++;
      continue;
    }

    // Number (including uppercase scientific notation like 1E-3).
    if (_isDigit(c) || (c == 0x2E && i + 1 < n && _isDigit(src.codeUnitAt(i + 1)))) {
      final start = i;
      var hasDot = false;
      while (i < n) {
        final ch = src.codeUnitAt(i);
        if (_isDigit(ch)) {
          i++;
        } else if (ch == 0x2E && !hasDot) {
          hasDot = true;
          i++;
        } else {
          break;
        }
      }
      if (i < n && src.codeUnitAt(i) == 0x45 /* E */ ) {
        var k = i + 1;
        if (k < n && (src.codeUnitAt(k) == 0x2B || src.codeUnitAt(k) == 0x2D)) k++;
        final expStart = k;
        while (k < n && _isDigit(src.codeUnitAt(k))) {
          k++;
        }
        if (k > expStart) i = k;
      }
      out.add(_DispTok(_DispTokKind.number, src.substring(start, i), start, i));
      continue;
    }

    // Identifiers & functions (including optional `_1` / `_{0}` subscripts).
    if (_isLetter(c)) {
      final start = i;
      while (i < n && _isLetter(src.codeUnitAt(i))) {
        i++;
      }
      var word = src.substring(start, i);
      if (word == 'log' && i < n) {
        if (src.startsWith('10', i)) {
          word = 'log10';
          i += 2;
        } else if (src.startsWith('2', i)) {
          word = 'log2';
          i += 1;
        }
      }
      if (_displayFunctionNames.contains(word)) {
        out.add(_DispTok(_DispTokKind.func, word, start, i));
        continue;
      }
      if (word.length == 1 && i < n && src.codeUnitAt(i) == 0x5F /* _ */ ) {
        var k = i + 1;
        if (k < n && src.codeUnitAt(k) == 0x7B) {
          final close = src.indexOf('}', k + 1);
          if (close > k + 1) {
            final sub = src.substring(k + 1, close);
            i = close + 1;
            out.add(_DispTok(_DispTokKind.ident, '${word}_$sub', start, i));
            continue;
          }
        } else {
          final subStart = k;
          while (k < n && (_isDigit(src.codeUnitAt(k)) || _isLetter(src.codeUnitAt(k)))) {
            k++;
          }
          if (k > subStart) {
            final sub = src.substring(subStart, k);
            i = k;
            out.add(_DispTok(_DispTokKind.ident, '${word}_$sub', start, i));
            continue;
          }
        }
      }
      out.add(_DispTok(_DispTokKind.ident, word, start, i));
      continue;
    }

    // Unicode Greek single characters.
    final unicodeGreek = _unicodeGreekName(c);
    if (unicodeGreek != null) {
      out.add(_DispTok(_DispTokKind.ident, unicodeGreek, i, i + 1));
      i++;
      continue;
    }

    final chStr = src[i];
    if (chStr == '+' || chStr == '-' || chStr == '*' || chStr == '/' || chStr == '^') {
      out.add(_DispTok(_DispTokKind.op, chStr, i, i + 1));
    } else if (chStr == '(' || chStr == '[' || chStr == '{') {
      out.add(_DispTok(_DispTokKind.lparen, chStr, i, i + 1));
    } else if (chStr == ')' || chStr == ']' || chStr == '}') {
      out.add(_DispTok(_DispTokKind.rparen, chStr, i, i + 1));
    } else {
      out.add(_DispTok(_DispTokKind.other, chStr, i, i + 1));
    }
    i++;
  }
  return out;
}

List<String> _extractOrderedIdentifiers(String src, {required Set<String> exclude}) {
  final seen = <String>{};
  final ordered = <String>[];
  for (final tok in _lexDisplayTokens(src)) {
    if (tok.kind == _DispTokKind.ident && !exclude.contains(tok.text) && seen.add(tok.text)) {
      ordered.add(tok.text);
    }
  }
  return ordered;
}

EduScrubParam _buildHeuristicParam(String name) {
  final pretty = _prettySymbolName(name);
  return switch (name) {
    'A' => EduScrubParam(name: name, label: pretty, value: 2.0, min: -5.0, max: 5.0, step: 0.1, defaultValue: 2.0),
    'w' || 'omega' => EduScrubParam(
      name: name,
      label: pretty,
      value: 1.5,
      min: 0.1,
      max: 6.0,
      step: 0.1,
      defaultValue: 1.5,
      unit: 'rad/s',
    ),
    'p' || 'phi' || 'theta' => EduScrubParam(
      name: name,
      label: pretty,
      value: 0.0,
      min: -3.14,
      max: 3.14,
      step: 0.05,
      defaultValue: 0.0,
      unit: 'rad',
    ),
    'g' ||
    'gamma' ||
    'lambda' => EduScrubParam(name: name, label: pretty, value: 0.3, min: 0.0, max: 3.0, step: 0.05, defaultValue: 0.3),
    'c' ||
    'd' ||
    'h' => EduScrubParam(name: name, label: pretty, value: 0.0, min: -5.0, max: 5.0, step: 0.1, defaultValue: 0.0),
    _ => EduScrubParam(name: name, label: pretty, value: 1.0, min: -5.0, max: 5.0, step: 0.1, defaultValue: 1.0),
  };
}

final class _LiteralExtractionResult {
  const _LiteralExtractionResult({required this.expression, required this.params});

  final String expression;
  final List<EduScrubParam> params;
}

const List<String> _autoParamNames = <String>['a', 'b', 'c', 'd', 'k', 'm'];

_LiteralExtractionResult _extractNumericLiteralParams(String src, {required String independentVar}) {
  final tokens = _lexDisplayTokens(src);
  final nonExpIndices = <int>[];
  final expIndices = <int>[];

  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i].kind != _DispTokKind.number) continue;
    final prev = i > 0 ? tokens[i - 1] : null;
    final prevPrev = i > 1 ? tokens[i - 2] : null;
    final isExponent =
        (prev != null && prev.kind == _DispTokKind.op && prev.text == '^') ||
        (prev != null &&
            prev.kind == _DispTokKind.op &&
            prev.text == '-' &&
            prevPrev != null &&
            prevPrev.kind == _DispTokKind.op &&
            prevPrev.text == '^');
    if (isExponent) {
      expIndices.add(i);
    } else {
      nonExpIndices.add(i);
    }
  }

  final chosen = nonExpIndices.isNotEmpty ? nonExpIndices : expIndices;
  if (chosen.isEmpty) {
    return _LiteralExtractionResult(expression: src, params: const <EduScrubParam>[]);
  }

  final availableNames = <String>[
    for (final candidate in _autoParamNames)
      if (candidate != independentVar) candidate,
  ];

  final maxExtract = math.min(chosen.length, availableNames.length);
  final selectedIndices = chosen.take(maxExtract).toList(growable: false);
  final replacementByIndex = <int, EduScrubParam>{};

  for (var k = 0; k < selectedIndices.length; k++) {
    final tokIdx = selectedIndices[k];
    final val = double.tryParse(tokens[tokIdx].text);
    if (val == null || !val.isFinite) continue;
    final name = availableNames[k];
    final isExp = nonExpIndices.isEmpty;
    var param = _buildLiteralParam(name, val, isExponent: isExp);
    if (param.clampAndQuantize(val) != val) {
      // Never rewrite a literal if the scrub grid would change its value on reset.
      param = param.copyWith(step: 1.0 / math.pow(10, _stepDecimals(val)));
      if (param.clampAndQuantize(val) != val) continue;
    }
    replacementByIndex[tokIdx] = param;
  }

  if (replacementByIndex.isEmpty) {
    return _LiteralExtractionResult(expression: src, params: const <EduScrubParam>[]);
  }

  // Rebuild expression string replacing chosen numeric literals safely with
  // explicit `*` boundaries where implicit multiplication (`2x` -> `a*x`) would
  // otherwise merge identifiers.
  final buf = StringBuffer();
  var cursor = 0;
  final params = <EduScrubParam>[];
  for (final tokIdx in selectedIndices) {
    final param = replacementByIndex[tokIdx];
    if (param == null) continue;
    final tok = tokens[tokIdx];
    buf.write(src.substring(cursor, tok.start));

    if (tok.start > 0) {
      final before = src.codeUnitAt(tok.start - 1);
      if (_isLetter(before) || _isDigit(before) || before == 0x29 /* ) */ ) {
        buf.write('*');
      }
    }
    buf.write(param.name);
    if (tok.end < src.length) {
      final after = src.codeUnitAt(tok.end);
      if (_isLetter(after) || after == 0x28 /* ( */ || _unicodeGreekName(after) != null) {
        buf.write('*');
      }
    }

    params.add(param);
    cursor = tok.end;
  }
  buf.write(src.substring(cursor));

  return _LiteralExtractionResult(expression: buf.toString(), params: params);
}

EduScrubParam _buildLiteralParam(String name, double value, {required bool isExponent}) {
  if (isExponent) {
    final lo = math.min(0.0, value - 2.0);
    final hi = math.max(5.0, value + 3.0);
    return EduScrubParam(name: name, label: name, value: value, min: lo, max: hi, step: 0.5, defaultValue: value);
  }

  final mag = value.abs();
  double step;
  double span;
  if (mag == 0.0) {
    step = 0.1;
    span = 5.0;
  } else if (mag <= 1.0) {
    step = 0.05;
    span = 3.0;
  } else if (mag <= 10.0) {
    step = 0.1;
    span = math.max(6.0, (mag * 2.5).ceilToDouble());
  } else if (mag <= 100.0) {
    step = 1.0;
    span = (mag * 2.0).ceilToDouble();
  } else {
    final order = math.pow(10, (math.log(mag) / math.ln10).floor() - 1).toDouble();
    step = math.max(1.0, order);
    span = (mag * 2.0).ceilToDouble();
  }

  return EduScrubParam(name: name, label: name, value: value, min: -span, max: span, step: step);
}

(double, double) _estimateYRange(
  EduMathExpr expr,
  double xMin,
  double xMax,
  String indep,
  Map<String, double> paramMap,
) {
  final values = <double>[];
  const probes = 64;
  for (var i = 0; i <= probes; i++) {
    final x = xMin + (xMax - xMin) * (i / probes);
    final y = expr.evalAt(x, variable: indep, extraVars: paramMap);
    if (y != null && y.isFinite && y.abs() < 1e4) {
      values.add(y);
    }
  }
  if (values.isEmpty) return (-6.0, 6.0);
  values.sort();
  // Use 5th..95th percentile so vertical asymptotes (like 1/x) don't ruin y-scale.
  final loIdx = (values.length * 0.05).floor().clamp(0, values.length - 1);
  final hiIdx = (values.length * 0.95).ceil().clamp(0, values.length - 1);
  var lo = values[loIdx];
  var hi = values[hiIdx];
  if ((hi - lo).abs() < 1.0) {
    final center = 0.5 * (lo + hi);
    lo = center - 3.0;
    hi = center + 3.0;
  } else {
    final pad = (hi - lo) * 0.22;
    lo -= pad;
    hi += pad;
  }
  // Include y = 0 when reasonably close so roots stay visible.
  if (lo > 0 && lo < (hi - lo) * 0.5) lo = -0.15 * (hi - lo);
  if (hi < 0 && hi.abs() < (hi - lo) * 0.5) hi = 0.15 * (hi - lo);
  return (lo.clamp(-50.0, 49.0), hi.clamp(-49.0, 50.0));
}

(double, double)? _parseRange(Object? raw) {
  if (raw is List && raw.length >= 2) {
    final a = _asFiniteDouble(raw[0]);
    final b = _asFiniteDouble(raw[1]);
    if (a != null && b != null) return (a, b);
  }
  if (raw is Map) {
    final a = _asFiniteDouble(raw['lower']) ?? _asFiniteDouble(raw['a']) ?? _asFiniteDouble(raw['min']);
    final b = _asFiniteDouble(raw['upper']) ?? _asFiniteDouble(raw['b']) ?? _asFiniteDouble(raw['max']);
    if (a != null && b != null) return (a, b);
  }
  return null;
}

int _stepDecimals(double step) {
  if (!step.isFinite || step <= 0) return 2;
  final s = step.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
  final dot = s.indexOf('.');
  if (dot < 0 || dot == s.length - 1) return 0;
  return (s.length - dot - 1).clamp(0, 6);
}

double _niceStep(double raw) {
  if (!raw.isFinite || raw <= 0) return 0.1;
  final exp = (math.log(raw) / math.ln10).floor();
  final base = math.pow(10, exp).toDouble();
  final frac = raw / base;
  if (frac <= 1.5) return base;
  if (frac <= 3.5) return 2.0 * base;
  if (frac <= 7.5) return 5.0 * base;
  return 10.0 * base;
}

String? _asNonEmptyString(Object? v) {
  if (v is String) {
    final t = v.trim();
    if (t.isNotEmpty) return t;
  }
  return null;
}

double? _asFiniteDouble(Object? v) {
  if (v is num) {
    final d = v.toDouble();
    return d.isFinite ? d : null;
  }
  if (v is String) {
    final d = double.tryParse(v.trim());
    return (d != null && d.isFinite) ? d : null;
  }
  return null;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isLetter(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

String? _unicodeGreekName(int c) => switch (c) {
  0x03C0 => 'pi',
  0x03B1 => 'alpha',
  0x03B2 => 'beta',
  0x03B3 => 'gamma',
  0x03B4 => 'delta',
  0x03B8 => 'theta',
  0x03BB => 'lambda',
  0x03BC => 'mu',
  0x03C3 => 'sigma',
  0x03C4 => 'tau',
  0x03C6 || 0x03D5 => 'phi',
  0x03C8 => 'psi',
  0x03C9 => 'omega',
  _ => null,
};
