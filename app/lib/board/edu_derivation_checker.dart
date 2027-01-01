// Real-time offline (<5ms) step-by-step mathematical derivation verifier for DSH-EDU.
//
// Pure Dart ONLY (dart:math + edu_math_expr.dart; zero Flutter or lib/ui/ imports)
// so it obeys test/arch/import_direction_test.dart and executes deterministically
// in isolates, headless tests, and live whiteboard pads.

import 'dart:math' as math;

import 'edu_math_expr.dart';

/// Diagnostic classification for a single line in a mathematical derivation.
enum EduDerivationStatus {
  /// Step is mathematically equivalent to the previous anchor (or is the valid
  /// baseline step when no external problem expression is supplied).
  equivalent,

  /// Step differs from the previous line by an overall sign flip (expression
  /// `prev == -curr`, or equation single-side sign negation).
  signFlipSuspected,

  /// Step differs from the previous line by a non-zero additive constant across
  /// the domain (e.g. dropped constant term or transposition arithmetic slip).
  constantOffsetError,

  /// Equation transition altered the solution set (lost root from dividing by a
  /// variable factor, or spurious root introduced by multiplying/squaring).
  rootSetChanged,

  /// Step changed the real domain (e.g. cancelling a denominator pole without
  /// noting the restriction, trig pole mismatch, or shrinking log/sqrt domain).
  domainMismatch,

  /// Step is syntactically valid and parseable, but mathematically disagrees
  /// with the previous line without matching a narrower diagnostic pattern.
  notEquivalent,

  /// Step could not be decided locally (e.g. higher-order calculus/inequality
  /// symbols, numerical overflow/underflow, or unresolved nonlinear boundary).
  undecided,

  /// Step has malformed mathematical syntax (unbalanced delimiters, dangling
  /// operators, unknown tokens).
  syntaxError,

  /// Blank or whitespace-only step row.
  empty;

  /// Whether this step does not introduce an error.
  bool get isValid => this == equivalent || this == empty;

  /// Whether this step represents a confirmed local error or syntax problem.
  bool get isError =>
      this == signFlipSuspected ||
      this == constantOffsetError ||
      this == rootSetChanged ||
      this == domainMismatch ||
      this == notEquivalent ||
      this == syntaxError;

  /// Short Chinese status pill label for UI badges.
  String get badgeLabel => switch (this) {
    EduDerivationStatus.equivalent => '等价',
    EduDerivationStatus.signFlipSuspected => '符号有误',
    EduDerivationStatus.constantOffsetError => '常数偏差',
    EduDerivationStatus.rootSetChanged => '解集变化',
    EduDerivationStatus.domainMismatch => '定义域变化',
    EduDerivationStatus.notEquivalent => '不等价',
    EduDerivationStatus.undecided => '待确认',
    EduDerivationStatus.syntaxError => '语法有误',
    EduDerivationStatus.empty => '待填写',
  };
}

/// Verification result for one derivation step (`Line k -> Line k+1`).
final class EduDerivationStepResult {
  const EduDerivationStepResult({
    required this.lineIndex,
    required this.expression,
    required this.status,
    required this.message,
    this.isBaseline = false,
    this.comparedToIndex,
    this.counterexampleX,
    this.counterexampleVariable,
    this.counterexamplePrevValue,
    this.counterexampleCurrValue,
    this.constantOffset,
    this.engineReason,
  });

  /// 0-based index of this step in the submitted step list.
  final int lineIndex;

  /// Original text written by the student for this step.
  final String expression;

  /// Diagnosed transition status.
  final EduDerivationStatus status;

  /// Concise Chinese coaching message explaining what happened on this step.
  final String message;

  /// True when this step serves as the baseline (first valid step with no
  /// external `initialExpression`).
  final bool isBaseline;

  /// 0-based index of the anchor line this step was compared against, or `-1`
  /// when compared directly to `initialExpression`, or `null` for baseline/empty.
  final int? comparedToIndex;

  /// Concrete numeric value of the primary variable where the two steps
  /// disagree (different expression values, lost/spurious root, or domain pole).
  final double? counterexampleX;

  /// Variable name associated with [counterexampleX] (typically `'x'`).
  final String? counterexampleVariable;

  /// Evaluated value of the previous step at [counterexampleX] (`null` if
  /// undefined at that point or not applicable).
  final double? counterexamplePrevValue;

  /// Evaluated value of the current step at [counterexampleX] (`null` if
  /// undefined at that point or not applicable).
  final double? counterexampleCurrValue;

  /// Additive offset `curr - prev` when [status] is
  /// [EduDerivationStatus.constantOffsetError].
  final double? constantOffset;

  /// Underlying diagnostic reason from [EduMathVerifier] when available.
  final String? engineReason;

  @override
  String toString() =>
      'EduDerivationStepResult(line: $lineIndex, status: ${status.name}, '
      'counterexampleX: $counterexampleX, message: $message)';
}

/// Complete offline verification report for a multi-step derivation chain.
final class EduDerivationReport {
  const EduDerivationReport({
    required this.steps,
    this.initialExpression,
    this.targetAnswer,
    required this.firstErrorIndex,
    required this.allValid,
    required this.reachedTarget,
    this.lastStepMatchesTarget = false,
    this.elapsedMicros = 0,
  });

  /// Per-line verification results in original order.
  final List<EduDerivationStepResult> steps;

  /// Optional starting problem expression/equation provided alongside [steps].
  final String? initialExpression;

  /// Optional target final expression/equation to check completion against.
  final String? targetAnswer;

  /// 0-based index of the first step with an error status, or `null` if none.
  final int? firstErrorIndex;

  /// True when there is at least one non-empty step and every non-empty step is
  /// verified [EduDerivationStatus.equivalent].
  final bool allValid;

  /// True when [allValid] is true AND the final non-empty step is equivalent to
  /// [targetAnswer].
  final bool reachedTarget;

  /// True when the final non-empty step matches [targetAnswer], even if an
  /// earlier transition had an error.
  final bool lastStepMatchesTarget;

  /// Wall-clock verification duration in microseconds.
  final int elapsedMicros;

  /// First erroneous step, if any.
  EduDerivationStepResult? get firstError => firstErrorIndex == null ? null : steps[firstErrorIndex!];

  /// Whether at least one step has non-empty input.
  bool get hasNonEmptySteps => steps.any((s) => s.status != EduDerivationStatus.empty);

  /// Builds a compact, high-signal Chinese coaching prompt containing ONLY the
  /// broken transition (plus optional problem/target context) so the AI tutor
  /// can deliver focused Socratic guidance without scanning the whole chain.
  String buildCoachSummaryPrompt({int? focusStepIndex}) {
    final targetIdx =
        focusStepIndex ??
        firstErrorIndex ??
        steps.where((s) => s.status == EduDerivationStatus.undecided).firstOrNull?.lineIndex;
    final buf = StringBuffer();

    if (initialExpression != null && initialExpression!.trim().isNotEmpty) {
      buf.writeln('题目：${initialExpression!.trim()}');
    }

    if (targetIdx != null && targetIdx >= 0 && targetIdx < steps.length) {
      final step = steps[targetIdx];
      final stepNo = step.lineIndex + 1;
      final prevIdx = step.comparedToIndex;
      if (prevIdx != null && prevIdx >= 0 && prevIdx < steps.length) {
        buf.writeln('第 ${prevIdx + 1} 步：${steps[prevIdx].expression.trim()}');
      } else if (prevIdx == -1 && initialExpression != null && initialExpression!.trim().isNotEmpty) {
        buf.writeln('原式：${initialExpression!.trim()}');
      }
      buf.writeln('第 $stepNo 步：${step.expression.trim()}');
      buf.writeln('本地验算诊断（${step.status.badgeLabel}）：${step.message}');
      if (step.counterexampleX != null) {
        final v = step.counterexampleVariable ?? 'x';
        final xStr = EduDerivationChecker.formatNumber(step.counterexampleX!);
        final pStr = step.counterexamplePrevValue == null
            ? '无定义'
            : EduDerivationChecker.formatNumber(step.counterexamplePrevValue!);
        final cStr = step.counterexampleCurrValue == null
            ? '无定义'
            : EduDerivationChecker.formatNumber(step.counterexampleCurrValue!);
        buf.writeln('参考反例：当 $v = $xStr 时，前一步为 $pStr，本步为 $cStr。');
      }
      buf.write('请只针对这一步变形指出最可能出错的地方，用简短提示引导我自己修正，不要直接给出完整答案。');
      return buf.toString();
    }

    // All steps valid so far: ask for next-step coaching.
    EduDerivationStepResult? lastNonEmpty;
    for (var i = steps.length - 1; i >= 0; i--) {
      if (steps[i].status != EduDerivationStatus.empty) {
        lastNonEmpty = steps[i];
        break;
      }
    }
    if (lastNonEmpty != null) {
      buf.writeln('我目前推导到第 ${lastNonEmpty.lineIndex + 1} 步：${lastNonEmpty.expression.trim()}');
    }
    if (targetAnswer != null && targetAnswer!.trim().isNotEmpty && !reachedTarget) {
      buf.writeln('目标结果方向：尚未化简到最终形式。');
    }
    buf.write('前几步本地验算均等价，请给我下一步变形的小提示，不要直接写出完整解答。');
    return buf.toString();
  }
}

/// Pure-Dart offline step-by-step derivation verifier powered by [EduMathExpr]
/// and [EduMathVerifier].
abstract final class EduDerivationChecker {
  /// Clean human-readable probe coordinates checked first so counterexamples
  /// look intuitive to students (e.g. `x = 0`, `x = 1`, `x = -2`, `x = π/2`).
  static const List<double> _friendlyProbes = <double>[
    0.0,
    1.0,
    -1.0,
    2.0,
    -2.0,
    3.0,
    -3.0,
    4.0,
    -4.0,
    5.0,
    -5.0,
    0.5,
    -0.5,
    1.5,
    -1.5,
    0.25,
    -0.25,
    2.5,
    -2.5,
    1.0 / 3.0,
    -1.0 / 3.0,
    2.0 / 3.0,
    -2.0 / 3.0,
    math.pi / 2.0,
    -math.pi / 2.0,
    math.pi,
    -math.pi,
    math.pi / 4.0,
    -math.pi / 4.0,
    math.pi / 6.0,
    math.pi / 3.0,
  ];

  /// Non-special fallback seeds matching [EduMathVerifier] coverage.
  static const List<double> _fallbackSeeds = <double>[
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

  /// Leading logical/derivation connectives stripped before parsing a step.
  static const List<String> _leadingConnectives = <String>[
    r'\Leftrightarrow',
    r'\Rightarrow',
    r'\rightarrow',
    r'\implies',
    r'\iff',
    r'\to',
    '<=>',
    '==>',
    '-->',
    '=>',
    '->',
    '⟺',
    '⇔',
    '⇒',
    '→',
    '∴',
    '∵',
  ];

  /// Symbols valid in STEM derivation notation that [EduMathExpr] does not yet
  /// evaluate algebraically, classified as [EduDerivationStatus.undecided]
  /// rather than [EduDerivationStatus.syntaxError].
  static final RegExp _higherMathPattern = RegExp(
    r'(?:∫|∑|∞|≤|≥|≠|±|∂|\\int\b|\\sum\b|\\lim\b|\\infty\b|\\le\b|\\ge\b|\\ne\b|\\pm\b|\blim\s*(?:\(|_|\[))',
  );

  /// Verifies an entire derivation chain line by line.
  static EduDerivationReport check(
    List<String> lines, {
    String? initialExpression,
    String? targetAnswer,
    double tolerance = EduMathVerifier.defaultTolerance,
  }) {
    final sw = Stopwatch()..start();
    final results = <EduDerivationStepResult>[];

    _ParsedLine? anchor;
    int? anchorIndex;

    final trimmedInit = initialExpression?.trim();
    final hasProblem = trimmedInit != null && trimmedInit.isNotEmpty;
    if (hasProblem) {
      final parsedInit = _parseLine(trimmedInit, previousIsExpression: false);
      if (parsedInit != null && parsedInit.isParseable) {
        anchor = parsedInit;
        anchorIndex = -1;
      }
    }

    int? firstErrorIndex;
    var hasNonEmpty = false;
    var allNonEmptyValid = true;
    _ParsedLine? lastNonEmptyParsed;

    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i];
      if (raw.trim().isEmpty) {
        results.add(
          EduDerivationStepResult(
            lineIndex: i,
            expression: raw,
            status: EduDerivationStatus.empty,
            message: '空白步骤，可继续输入下一步推导',
          ),
        );
        continue;
      }

      hasNonEmpty = true;
      final prevIsExpr = anchor != null && !anchor.isEquation;
      final parsed = _parseLine(raw, previousIsExpression: prevIsExpr);

      if (parsed == null || parsed.isSyntaxError) {
        final step = EduDerivationStepResult(
          lineIndex: i,
          expression: raw,
          status: EduDerivationStatus.syntaxError,
          comparedToIndex: anchorIndex,
          message: '第 ${i + 1} 步表达式语法有误，请检查括号配对、运算符或等号是否完整',
        );
        results.add(step);
        firstErrorIndex ??= i;
        allNonEmptyValid = false;
        continue;
      }

      if (parsed.isHigherMathUnsupported) {
        final step = EduDerivationStepResult(
          lineIndex: i,
          expression: raw,
          status: EduDerivationStatus.undecided,
          comparedToIndex: anchorIndex,
          message: '第 ${i + 1} 步包含微积分、不等式或符号记法，本地代数引擎暂无法直接判定，可点「问老师这一步」核验',
          engineReason: 'higher-math notation outside local algebraic grammar',
        );
        results.add(step);
        allNonEmptyValid = false;
        continue;
      }

      if (parsed.isMultipleEquals) {
        final step = EduDerivationStepResult(
          lineIndex: i,
          expression: raw,
          status: EduDerivationStatus.undecided,
          comparedToIndex: anchorIndex,
          message: '第 ${i + 1} 步包含多个等号，建议拆成逐行等式以便精确检验',
          engineReason: 'multiple equals signs are undecidable',
        );
        results.add(step);
        allNonEmptyValid = false;
        continue;
      }

      // An unreadable problem still needs verification, even if later steps agree.
      if (anchor == null) {
        if (hasProblem) allNonEmptyValid = false;
        final label = parsed.isEquation ? '初始方程（基准步）' : '初始表达式（基准步）';
        results.add(
          EduDerivationStepResult(
            lineIndex: i,
            expression: raw,
            status: hasProblem ? EduDerivationStatus.undecided : EduDerivationStatus.equivalent,
            isBaseline: !hasProblem,
            comparedToIndex: hasProblem ? -1 : null,
            message: hasProblem ? '本地无法解析题目原式，暂无法验证第 ${i + 1} 步的等价性' : '第 ${i + 1} 步：$label',
          ),
        );
        anchor = parsed;
        anchorIndex = i;
        lastNonEmptyParsed = parsed;
        continue;
      }

      final stepResult = _compareParsed(
        prev: anchor,
        curr: parsed,
        rawCurr: raw,
        lineIndex: i,
        comparedToIndex: anchorIndex!,
        tolerance: tolerance,
      );
      results.add(stepResult);
      if (stepResult.status.isError) {
        firstErrorIndex ??= i;
      }
      if (stepResult.status != EduDerivationStatus.equivalent) {
        allNonEmptyValid = false;
      }

      // Advance anchor to this valid-syntax step so subsequent lines validate
      // follow-through transitions (`Line k -> Line k+1`) independently.
      anchor = parsed;
      anchorIndex = i;
      lastNonEmptyParsed = parsed;
    }

    final allValid = hasNonEmpty && allNonEmptyValid;
    var lastMatchesTarget = false;
    final trimmedTarget = targetAnswer?.trim();
    if (trimmedTarget != null && trimmedTarget.isNotEmpty && lastNonEmptyParsed != null) {
      lastMatchesTarget = _matchesTarget(lastNonEmptyParsed, trimmedTarget, tolerance);
    }

    sw.stop();
    return EduDerivationReport(
      steps: List<EduDerivationStepResult>.unmodifiable(results),
      initialExpression: initialExpression,
      targetAnswer: targetAnswer,
      firstErrorIndex: firstErrorIndex,
      allValid: allValid,
      reachedTarget: allValid && lastMatchesTarget,
      lastStepMatchesTarget: lastMatchesTarget,
      elapsedMicros: sw.elapsedMicroseconds,
    );
  }

  /// Convenience single-transition checker comparing [previous] -> [current].
  static EduDerivationStepResult checkTransition(
    String previous,
    String current, {
    int lineIndex = 1,
    int comparedToIndex = 0,
    double tolerance = EduMathVerifier.defaultTolerance,
  }) {
    if (current.trim().isEmpty) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: current,
        status: EduDerivationStatus.empty,
        message: '空白步骤，可继续输入下一步推导',
      );
    }
    final prevParsed = _parseLine(previous, previousIsExpression: false);
    final currParsed = _parseLine(current, previousIsExpression: prevParsed != null && !prevParsed.isEquation);
    if (currParsed == null || currParsed.isSyntaxError) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: current,
        status: EduDerivationStatus.syntaxError,
        comparedToIndex: comparedToIndex,
        message: '第 ${lineIndex + 1} 步表达式语法有误，请检查括号配对、运算符或等号是否完整',
      );
    }
    if (!currParsed.isParseable) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: current,
        status: EduDerivationStatus.undecided,
        comparedToIndex: comparedToIndex,
        message: currParsed.isMultipleEquals
            ? '第 ${lineIndex + 1} 步包含多个等号，建议拆成逐行等式以便精确检验'
            : '第 ${lineIndex + 1} 步包含微积分、不等式或符号记法，本地代数引擎暂无法直接判定',
      );
    }
    if (prevParsed == null || !prevParsed.isParseable) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: current,
        status: EduDerivationStatus.undecided,
        comparedToIndex: comparedToIndex,
        message: '前一步无法解析，暂无法验证第 ${lineIndex + 1} 步等价性',
      );
    }
    return _compareParsed(
      prev: prevParsed,
      curr: currParsed,
      rawCurr: current,
      lineIndex: lineIndex,
      comparedToIndex: comparedToIndex,
      tolerance: tolerance,
    );
  }

  /// Formats a numeric value cleanly for inline hints and prompts (recognizing
  /// integers and common multiples of `π`).
  static String formatNumber(double value) {
    if (!value.isFinite) return value.toString();
    if (value.abs() < 1e-11) return '0';
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 1e-9) {
      return rounded.toInt().toString();
    }
    // Check clean multiples of pi/2 and pi/4.
    final piHalfRatio = value / (math.pi / 2.0);
    final piHalfInt = piHalfRatio.round();
    if (piHalfInt != 0 && (piHalfRatio - piHalfInt).abs() < 1e-7) {
      if (piHalfInt.isEven) {
        final k = piHalfInt ~/ 2;
        if (k == 1) return 'π';
        if (k == -1) return '-π';
        return '$kπ';
      }
      if (piHalfInt == 1) return 'π/2';
      if (piHalfInt == -1) return '-π/2';
      return '$piHalfIntπ/2';
    }
    final fixed = value.toStringAsFixed(4);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  // -------------------------------------------------------------------------
  // Line Parsing & Normalization
  // -------------------------------------------------------------------------

  static _ParsedLine? _parseLine(String raw, {required bool previousIsExpression}) {
    var text = raw.trim();
    if (text.isEmpty) return null;

    // Strip optional outer math delimiters first so connectives inside or
    // outside `$...$` are handled cleanly.
    text = _stripOuterDelimiters(text);

    // Strip optional leading derivation connective (`=>`, `⟺`, `→`, `∴`, etc.).
    var strippedConnective = true;
    while (strippedConnective) {
      strippedConnective = false;
      for (final conn in _leadingConnectives) {
        if (text.startsWith(conn)) {
          final rest = text.substring(conn.length).trim();
          if (rest.isEmpty) return _ParsedLine.syntaxError(raw);
          text = rest;
          strippedConnective = true;
          break;
        }
      }
    }

    // Normalize full-width equals sign.
    text = text.replaceAll('＝', '=');

    // Allow continuation lines starting with `=` after an expression
    // (e.g. Line 1: `(x+1)^2 - 1`, Line 2: `= x^2 + 2x`).
    if (previousIsExpression && text.startsWith('=')) {
      final afterEq = text.substring(1).trim();
      if (afterEq.isEmpty) return _ParsedLine.syntaxError(raw);
      if (!afterEq.contains('=')) {
        text = afterEq;
      }
    }

    if (_higherMathPattern.hasMatch(text)) {
      return _ParsedLine.higherMath(raw, text);
    }

    final eqCount = _countEquals(text);
    if (eqCount > 1) {
      // Confirm each segment is syntactically non-empty before classifying as
      // undecided chained equality vs syntax error.
      final parts = text.split('=');
      for (final part in parts) {
        if (EduMathExpr.parse(part.trim()) == null) {
          return _ParsedLine.syntaxError(raw);
        }
      }
      return _ParsedLine.multipleEquals(raw, text);
    }

    if (eqCount == 1) {
      final idx = text.indexOf('=');
      final lhsText = text.substring(0, idx).trim();
      final rhsText = text.substring(idx + 1).trim();
      if (lhsText.isEmpty || rhsText.isEmpty) {
        return _ParsedLine.syntaxError(raw);
      }
      final lhs = EduMathExpr.parse(lhsText);
      final rhs = EduMathExpr.parse(rhsText);
      if (lhs == null || rhs == null) {
        return _ParsedLine.syntaxError(raw);
      }
      final residual = EduMathExpr.parse('($lhsText) - ($rhsText)');
      if (residual == null) {
        return _ParsedLine.syntaxError(raw);
      }
      return _ParsedLine.equation(
        raw: raw,
        normalized: '$lhsText = $rhsText',
        lhsText: lhsText,
        rhsText: rhsText,
        lhs: lhs,
        rhs: rhs,
        residual: residual,
      );
    }

    final expr = EduMathExpr.parse(text);
    if (expr == null) {
      return _ParsedLine.syntaxError(raw);
    }
    return _ParsedLine.expression(raw: raw, normalized: text, expr: expr);
  }

  static String _stripOuterDelimiters(String s) {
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

  static int _countEquals(String s) {
    var count = 0;
    for (var i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) == 0x3D) count++;
    }
    return count;
  }

  // -------------------------------------------------------------------------
  // Target Matching
  // -------------------------------------------------------------------------

  static bool _matchesTarget(_ParsedLine last, String targetRaw, double tolerance) {
    final target = _parseLine(targetRaw, previousIsExpression: !last.isEquation);
    if (target == null || !target.isParseable) return false;

    if (last.isEquation == target.isEquation) {
      final forward = EduMathVerifier.checkEquivalence(target.normalized, last.normalized, tolerance: tolerance);
      if (forward.equivalent != true) return false;
      if (!last.isEquation && !forward.exactRational) {
        final backward = EduMathVerifier.checkEquivalence(last.normalized, target.normalized, tolerance: tolerance);
        if (backward.equivalent == false && _isDomainReason(backward.reason)) {
          return false;
        }
      }
      return true;
    }

    // Convenience: if target is a scalar/expression (e.g. `3`) and final step is
    // an isolated equation `x = 3` (or `3 = x`), treat as reaching the target.
    if (last.isEquation && !target.isEquation) {
      final lhsVars = last.lhs!.variables;
      final rhsVars = last.rhs!.variables;
      if (lhsVars.length == 1 && last.lhsText!.trim() == lhsVars.first && rhsVars.isEmpty) {
        return EduMathVerifier.checkEquivalence(target.normalized, last.rhsText!, tolerance: tolerance).equivalent ==
            true;
      }
      if (rhsVars.length == 1 && last.rhsText!.trim() == rhsVars.first && lhsVars.isEmpty) {
        return EduMathVerifier.checkEquivalence(target.normalized, last.lhsText!, tolerance: tolerance).equivalent ==
            true;
      }
    }
    return false;
  }

  // -------------------------------------------------------------------------
  // Step-to-Step Comparison & Smart Diagnostics
  // -------------------------------------------------------------------------

  static String _stepPairLabel(int lineIndex, int comparedToIndex) {
    final currNo = lineIndex + 1;
    if (comparedToIndex < 0) return '第 $currNo 步与题目原式';
    return '第 $currNo 步与第 ${comparedToIndex + 1} 步';
  }

  static EduDerivationStepResult _compareParsed({
    required _ParsedLine prev,
    required _ParsedLine curr,
    required String rawCurr,
    required int lineIndex,
    required int comparedToIndex,
    required double tolerance,
  }) {
    final pair = _stepPairLabel(lineIndex, comparedToIndex);

    // Format mismatch: equation vs expression.
    if (prev.isEquation != curr.isEquation) {
      final msg = prev.isEquation ? '$pair格式不一致：本步缺少等号，请保持等式左右两边完整' : '$pair格式不一致：前一步是表达式，本步多出了等号，请确认书写格式';
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.notEquivalent,
        comparedToIndex: comparedToIndex,
        message: msg,
        engineReason: 'equation vs expression format mismatch',
      );
    }

    if (prev.isEquation) {
      return _compareEquations(
        prev: prev,
        curr: curr,
        rawCurr: rawCurr,
        lineIndex: lineIndex,
        comparedToIndex: comparedToIndex,
        pair: pair,
        tolerance: tolerance,
      );
    }

    return _compareExpressions(
      prev: prev,
      curr: curr,
      rawCurr: rawCurr,
      lineIndex: lineIndex,
      comparedToIndex: comparedToIndex,
      pair: pair,
      tolerance: tolerance,
    );
  }

  // -------------------------------------------------------------------------
  // Expression -> Expression Verification & Diagnostics
  // -------------------------------------------------------------------------

  static EduDerivationStepResult _compareExpressions({
    required _ParsedLine prev,
    required _ParsedLine curr,
    required String rawCurr,
    required int lineIndex,
    required int comparedToIndex,
    required String pair,
    required double tolerance,
  }) {
    final prevExpr = prev.expr!;
    final currExpr = curr.expr!;
    final vars = <String>{...prevExpr.variables, ...currExpr.variables}.toList()..sort();

    final forward = EduMathVerifier.checkEquivalence(prev.normalized, curr.normalized, tolerance: tolerance);
    // Exact rational and polynomial comparisons already cover both sides.
    // Keep the reverse domain check for sampled expressions.
    final backward = forward.exactRational
        ? forward
        : EduMathVerifier.checkEquivalence(curr.normalized, prev.normalized, tolerance: tolerance);

    // 1. Domain mismatch in either direction (e.g. `(x^2-1)/(x-1)` -> `x+1`
    //    changes domain at `x = 1`, `ln(x^2)` -> `2*ln(x)` shrinks domain to `x > 0`).
    final forwardDomain = _isDomainReason(forward.reason);
    final backwardDomain = _isDomainReason(backward.reason);

    if (forward.equivalent == true && backward.equivalent == false && backwardDomain) {
      final probe = _findDomainCounterexample(prevExpr, currExpr, vars);
      final where = probe?.x == null ? '' : '（例如 ${probe!.variable ?? 'x'} = ${formatNumber(probe.x!)} 处原式无定义而本步有定义）';
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.domainMismatch,
        comparedToIndex: comparedToIndex,
        counterexampleX: probe?.x,
        counterexampleVariable: probe?.variable,
        counterexamplePrevValue: probe?.prevValue,
        counterexampleCurrValue: probe?.currValue,
        message: '$pair定义域发生变化$where，请检查分母、约分条件或三角函数限制',
        engineReason: backward.reason,
      );
    }

    if (forward.equivalent == false && forwardDomain) {
      final probe = _findDomainCounterexample(prevExpr, currExpr, vars);
      final where = probe?.x == null ? '' : '（例如 ${probe!.variable ?? 'x'} = ${formatNumber(probe.x!)} 处本步无定义）';
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.domainMismatch,
        comparedToIndex: comparedToIndex,
        counterexampleX: probe?.x,
        counterexampleVariable: probe?.variable,
        counterexamplePrevValue: probe?.prevValue,
        counterexampleCurrValue: probe?.currValue,
        message: '$pair定义域缩小$where，请检查分母或三角函数限制',
        engineReason: forward.reason,
      );
    }

    if ((forward.equivalent == null && forwardDomain) ||
        (forward.equivalent == true && backward.equivalent == null && backwardDomain)) {
      final domainProbe = _findDomainCounterexample(prevExpr, currExpr, vars);
      if (domainProbe != null ||
          forward.reason.contains('domain mismatch') ||
          backward.reason.contains('domain mismatch')) {
        final where = domainProbe?.x == null
            ? ''
            : '（例如 ${domainProbe!.variable ?? 'x'} = ${formatNumber(domainProbe.x!)} 处仅一侧有定义）';
        return EduDerivationStepResult(
          lineIndex: lineIndex,
          expression: rawCurr,
          status: EduDerivationStatus.domainMismatch,
          comparedToIndex: comparedToIndex,
          counterexampleX: domainProbe?.x,
          counterexampleVariable: domainProbe?.variable,
          counterexamplePrevValue: domainProbe?.prevValue,
          counterexampleCurrValue: domainProbe?.currValue,
          message: '$pair定义域发生变化$where，请检查分母、根号、对数或三角函数限制',
          engineReason: forwardDomain ? forward.reason : backward.reason,
        );
      }
    }

    // 2. Confirmed equivalent in both directions.
    if (forward.equivalent == true && backward.equivalent == true) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.equivalent,
        comparedToIndex: comparedToIndex,
        message: '$pair等价变形正确',
        engineReason: forward.reason,
      );
    }

    // 3. Undecided (overflow/underflow/unresolved branch).
    if (forward.equivalent == null) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.undecided,
        comparedToIndex: comparedToIndex,
        message: '$pair暂无法由本地引擎确定等价性，请检查定义域限制或点「问老师这一步」',
        engineReason: forward.reason,
      );
    }

    // 4. Verified non-equivalent (`forward.equivalent == false`): run diagnostics!
    final counter = _findExpressionCounterexample(prevExpr, currExpr, vars, tolerance);

    // 4a. Sign flip: prev == -curr.
    final negatedCheck = EduMathVerifier.checkEquivalence(
      prev.normalized,
      '-(${curr.normalized})',
      tolerance: tolerance,
    );
    if (negatedCheck.equivalent == true) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.signFlipSuspected,
        comparedToIndex: comparedToIndex,
        counterexampleX: counter?.x,
        counterexampleVariable: counter?.variable,
        counterexamplePrevValue: counter?.prevValue,
        counterexampleCurrValue: counter?.currValue,
        message: '$pair相差负号，请检查移项或括号展开',
        engineReason: 'sign flip detected (prev == -curr)',
      );
    }

    // 4b. Constant offset: curr(x) - prev(x) == C (non-zero constant) on variable expressions.
    if (vars.isNotEmpty) {
      final offset = _detectConstantOffset(prevExpr, currExpr, vars, tolerance);
      if (offset != null) {
        final signedOffset = offset > 0 ? '+${formatNumber(offset)}' : formatNumber(offset);
        return EduDerivationStepResult(
          lineIndex: lineIndex,
          expression: rawCurr,
          status: EduDerivationStatus.constantOffsetError,
          comparedToIndex: comparedToIndex,
          counterexampleX: counter?.x,
          counterexampleVariable: counter?.variable,
          counterexamplePrevValue: counter?.prevValue,
          counterexampleCurrValue: counter?.currValue,
          constantOffset: offset,
          message: '$pair相差常数项（本步比前一步偏差 $signedOffset），请检查常数项合并或括号展开',
          engineReason: 'constant offset ($signedOffset)',
        );
      }
    }

    // 4c. General non-equivalence with concrete counterexample.
    final hint = _formatCounterexampleClause(counter);
    return EduDerivationStepResult(
      lineIndex: lineIndex,
      expression: rawCurr,
      status: EduDerivationStatus.notEquivalent,
      comparedToIndex: comparedToIndex,
      counterexampleX: counter?.x,
      counterexampleVariable: counter?.variable,
      counterexamplePrevValue: counter?.prevValue,
      counterexampleCurrValue: counter?.currValue,
      message: '$pair不等价$hint，请检查代数变形步骤',
      engineReason: forward.reason,
    );
  }

  // -------------------------------------------------------------------------
  // Equation -> Equation Verification & Diagnostics
  // -------------------------------------------------------------------------

  static EduDerivationStepResult _compareEquations({
    required _ParsedLine prev,
    required _ParsedLine curr,
    required String rawCurr,
    required int lineIndex,
    required int comparedToIndex,
    required String pair,
    required double tolerance,
  }) {
    final prevRes = prev.residual!;
    final currRes = curr.residual!;
    final vars = <String>{...prevRes.variables, ...currRes.variables}.toList()..sort();

    final forward = EduMathVerifier.checkEquivalence(prev.normalized, curr.normalized, tolerance: tolerance);

    // 1. Confirmed equivalent equation transition.
    if (forward.equivalent == true) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.equivalent,
        comparedToIndex: comparedToIndex,
        message: '$pair同解变形正确',
        engineReason: forward.reason,
      );
    }

    // 2. Domain mismatch / solution lost at domain boundary (e.g. `sin(x)=1` vs `tan(x)*cos(x)=1`).
    if (_isDomainReason(forward.reason)) {
      final domainProbe = _findEquationDomainCounterexample(prevRes, currRes, vars, tolerance);
      final where = domainProbe?.x == null
          ? ''
          : '（例如 ${domainProbe!.variable ?? 'x'} = ${formatNumber(domainProbe.x!)} 处）';
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.domainMismatch,
        comparedToIndex: comparedToIndex,
        counterexampleX: domainProbe?.x,
        counterexampleVariable: domainProbe?.variable,
        counterexamplePrevValue: domainProbe?.prevValue,
        counterexampleCurrValue: domainProbe?.currValue,
        message: '$pair定义域发生变化$where，请检查分母、对数或三角函数限制',
        engineReason: forward.reason,
      );
    }

    // 3. Undecided equation comparison.
    if (forward.equivalent == null) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.undecided,
        comparedToIndex: comparedToIndex,
        message: '$pair暂无法由本地引擎确定同解性，请检查定义域或点「问老师这一步」',
        engineReason: forward.reason,
      );
    }

    // 4. Verified non-equivalent equations (`forward.equivalent == false`):
    //    diagnose sign flip, root set change, constant offset, or general mismatch.

    // 4a. Identity vs non-identity equation (e.g. `0 = 0` -> `x = 1`).
    if (forward.reason == 'only one equation is an identity') {
      final probe = _findEquationDisagreementPoint(prevRes, currRes, vars, tolerance);
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.rootSetChanged,
        comparedToIndex: comparedToIndex,
        counterexampleX: probe?.x,
        counterexampleVariable: probe?.variable,
        counterexamplePrevValue: probe?.prevValue,
        counterexampleCurrValue: probe?.currValue,
        message: '方程解集发生变化（一侧为恒等式而另一侧不是），请检查化简步骤',
        engineReason: forward.reason,
      );
    }

    // 4b. Single-side sign flip: `A = B` -> `A = -B` or `-A = B` (or swapped sides with one sign flipped).
    if (_isEquationSingleSideSignFlip(prev, curr, tolerance)) {
      final counter = _findEquationDisagreementPoint(prevRes, currRes, vars, tolerance);
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.signFlipSuspected,
        comparedToIndex: comparedToIndex,
        counterexampleX: counter?.x,
        counterexampleVariable: counter?.variable,
        counterexamplePrevValue: counter?.prevValue,
        counterexampleCurrValue: counter?.currValue,
        message: '$pair相差负号，请检查移项或等式两边符号变换',
        engineReason: 'single-side sign flip detected',
      );
    }

    // 4c. Root set change (lost root / spurious root).
    final rootDiag = _diagnoseRootSetChange(prevRes, currRes, vars, tolerance);
    if (rootDiag != null) {
      return EduDerivationStepResult(
        lineIndex: lineIndex,
        expression: rawCurr,
        status: EduDerivationStatus.rootSetChanged,
        comparedToIndex: comparedToIndex,
        counterexampleX: rootDiag.counterexample?.x,
        counterexampleVariable: rootDiag.counterexample?.variable,
        counterexamplePrevValue: rootDiag.counterexample?.prevValue,
        counterexampleCurrValue: rootDiag.counterexample?.currValue,
        message: rootDiag.message,
        engineReason: rootDiag.reason,
      );
    }

    // 4d. Constant offset error on equation residuals (`currRes - prevRes == C` or `currRes + prevRes == C`).
    if (vars.isNotEmpty) {
      final eqOffset = _detectEquationConstantOffset(prevRes, currRes, vars, tolerance);
      if (eqOffset != null) {
        final counter = _findEquationDisagreementPoint(prevRes, currRes, vars, tolerance);
        final signedOffset = eqOffset > 0 ? '+${formatNumber(eqOffset)}' : formatNumber(eqOffset);
        return EduDerivationStepResult(
          lineIndex: lineIndex,
          expression: rawCurr,
          status: EduDerivationStatus.constantOffsetError,
          comparedToIndex: comparedToIndex,
          counterexampleX: counter?.x,
          counterexampleVariable: counter?.variable,
          counterexamplePrevValue: counter?.prevValue,
          counterexampleCurrValue: counter?.currValue,
          constantOffset: eqOffset,
          message: '$pair常数项偏差 $signedOffset，请检查移项变号或常数项计算',
          engineReason: 'equation constant offset ($signedOffset)',
        );
      }
    }

    // 4e. General non-equivalent equation with concrete counterexample.
    final counter = _findEquationDisagreementPoint(prevRes, currRes, vars, tolerance);
    final clause = counter?.x == null
        ? ''
        : '（例如 ${counter!.variable ?? 'x'} = ${formatNumber(counter.x!)} 满足其中一方程却不满足另一方程）';
    return EduDerivationStepResult(
      lineIndex: lineIndex,
      expression: rawCurr,
      status: EduDerivationStatus.notEquivalent,
      comparedToIndex: comparedToIndex,
      counterexampleX: counter?.x,
      counterexampleVariable: counter?.variable,
      counterexamplePrevValue: counter?.prevValue,
      counterexampleCurrValue: counter?.currValue,
      message: '$pair不是同解方程$clause，请检查等式变形',
      engineReason: forward.reason,
    );
  }

  // -------------------------------------------------------------------------
  // Diagnostic Helpers
  // -------------------------------------------------------------------------

  static bool _isDomainReason(String reason) {
    return reason.contains('domain') || reason.contains('excludes a point') || reason.contains('unresolved domain');
  }

  static bool _isEquationSingleSideSignFlip(_ParsedLine prev, _ParsedLine curr, double tolerance) {
    final pL = prev.lhsText!;
    final pR = prev.rhsText!;
    final cL = curr.lhsText!;
    final cR = curr.rhsText!;

    bool eq(String a, String b) => EduMathVerifier.checkEquivalence(a, b, tolerance: tolerance).equivalent == true;
    bool isZero(String a) => eq(a, '0');

    // A = B  ->  A = -B  (with B != 0)
    if (eq(pL, cL) && !isZero(pR) && eq(pR, '-($cR)')) return true;
    // A = B  ->  -A = B  (with A != 0)
    if (eq(pR, cR) && !isZero(pL) && eq(pL, '-($cL)')) return true;
    // A = B  ->  B = -A  (with A != 0)
    if (eq(pR, cL) && !isZero(pL) && eq(pL, '-($cR)')) return true;
    // A = B  ->  -B = A  (with B != 0)
    if (eq(pL, cR) && !isZero(pR) && eq(pR, '-($cL)')) return true;
    return false;
  }

  /// Checks whether `curr(x) - prev(x)` equals a single non-zero constant across
  /// valid sample points. Returns that constant (`curr - prev`), or `null`.
  static double? _detectConstantOffset(EduMathExpr prev, EduMathExpr curr, List<String> vars, double tolerance) {
    final diffs = <double>[];
    final scales = <double>[];
    for (var i = 0; i < _fallbackSeeds.length; i++) {
      final pt = _samplePoint(vars, i);
      final pv = prev.eval(pt);
      final cv = curr.eval(pt);
      if (pv == null || cv == null) continue;
      final d = cv - pv;
      if (!d.isFinite) continue;
      diffs.add(d);
      scales.add(math.max(1.0, math.max(pv.abs(), cv.abs())));
    }
    if (diffs.length < 4) return null;
    final ref = diffs.first;
    if (ref.abs() <= tolerance) return null;
    for (var i = 1; i < diffs.length; i++) {
      final bound = math.max(tolerance, 1e-6 * scales[i]);
      if ((diffs[i] - ref).abs() > bound) return null;
    }
    return ref;
  }

  /// Checks whether equation residuals satisfy `currRes - prevRes == C != 0` or
  /// `currRes + prevRes == C != 0` across sample points.
  static double? _detectEquationConstantOffset(
    EduMathExpr prevRes,
    EduMathExpr currRes,
    List<String> vars,
    double tolerance,
  ) {
    final direct = _detectConstantOffset(prevRes, currRes, vars, tolerance);
    if (direct != null) return direct;

    // Also allow swapped-side equation offset (`A = B` vs `B + C = A`), where
    // `currRes + prevRes` is a non-zero constant.
    final sums = <double>[];
    final scales = <double>[];
    for (var i = 0; i < _fallbackSeeds.length; i++) {
      final pt = _samplePoint(vars, i);
      final pv = prevRes.eval(pt);
      final cv = currRes.eval(pt);
      if (pv == null || cv == null) continue;
      final s = cv + pv;
      if (!s.isFinite) continue;
      sums.add(s);
      scales.add(math.max(1.0, math.max(pv.abs(), cv.abs())));
    }
    if (sums.length < 4) return null;
    final ref = sums.first;
    if (ref.abs() <= tolerance) return null;
    for (var i = 1; i < sums.length; i++) {
      final bound = math.max(tolerance, 1e-6 * scales[i]);
      if ((sums[i] - ref).abs() > bound) return null;
    }
    return ref;
  }

  /// Diagnoses lost or spurious roots on equation transitions.
  static _RootSetDiagnosis? _diagnoseRootSetChange(
    EduMathExpr prevRes,
    EduMathExpr currRes,
    List<String> vars,
    double tolerance,
  ) {
    if (vars.length == 1) {
      final v = vars.first;
      final prevRoots = _findRealRoots(prevRes, v);
      final currRoots = _findRealRoots(currRes, v);

      bool satisfies(EduMathExpr expr, double x) {
        final y = expr.evalAt(x, variable: v);
        return y != null && y.abs() <= math.max(1e-5, tolerance * 100);
      }

      final shared = <double>[];
      final lost = <double>[];
      for (final r in prevRoots) {
        if (satisfies(currRes, r)) {
          shared.add(r);
        } else {
          lost.add(r);
        }
      }

      final spurious = <double>[];
      for (final r in currRoots) {
        if (!satisfies(prevRes, r)) {
          spurious.add(r);
        }
      }

      // Classic lost root(s): e.g. `x^2 = x` -> `x = 1` (lost `x = 0`), or
      // `x^2 - 4 = 0` -> `x = 2` (lost `x = -2`).
      if (shared.isNotEmpty && lost.isNotEmpty && spurious.isEmpty) {
        final r = lost.first;
        return _RootSetDiagnosis(
          message: '方程解集发生变化（漏掉了根 $v = ${formatNumber(r)}），请检查是否两边同除以了含 $v 的项或漏解',
          reason: 'lost root at $v = ${formatNumber(r)}',
          counterexample: _Counterexample(
            variable: v,
            x: r,
            prevValue: prevRes.evalAt(r, variable: v),
            currValue: currRes.evalAt(r, variable: v),
          ),
        );
      }

      // Classic spurious root(s): e.g. `x = 2` -> `x^2 = 4` (spurious `x = -2`).
      if (shared.isNotEmpty && spurious.isNotEmpty && lost.isEmpty) {
        final r = spurious.first;
        return _RootSetDiagnosis(
          message: '方程解集发生变化（引入了增根 $v = ${formatNumber(r)}），请检查是否两边同乘了含 $v 的项或进行了平方运算',
          reason: 'spurious root at $v = ${formatNumber(r)}',
          counterexample: _Counterexample(
            variable: v,
            x: r,
            prevValue: prevRes.evalAt(r, variable: v),
            currValue: currRes.evalAt(r, variable: v),
          ),
        );
      }

      // Both lost and spurious roots while sharing a root (e.g. `(x-1)(x-2)=0` -> `(x-1)(x-3)=0`),
      // or empty-root equation gaining roots / vice versa (`x^2+1=0` -> `x=1`).
      if ((shared.isNotEmpty && lost.isNotEmpty && spurious.isNotEmpty) ||
          (prevRoots.isEmpty && spurious.isNotEmpty) ||
          (currRoots.isEmpty && lost.isNotEmpty)) {
        final r = lost.isNotEmpty ? lost.first : spurious.first;
        return _RootSetDiagnosis(
          message: '方程解集发生变化（可能漏根或增根，例如 $v = ${formatNumber(r)}），请检查因式分解或同乘同除步骤',
          reason: 'equation root set cardinality/membership changed',
          counterexample: _Counterexample(
            variable: v,
            x: r,
            prevValue: prevRes.evalAt(r, variable: v),
            currValue: currRes.evalAt(r, variable: v),
          ),
        );
      }

      return null;
    }

    // Multi-variable equation check: detect squaring or multiplying by a factor
    // like `y = x^2` -> `y^2 = x^4` where `currRes / prevRes` is non-constant
    // yet well-defined (or vice versa) across sampled points.
    if (vars.length >= 2) {
      // Check if solving for first variable along `prevRes == 0` always gives
      // `currRes == 0`, or vice versa (e.g. `y = x^2` vs `y^2 = x^4`).
      final ratioChanges = _hasNonConstantFactorRelation(prevRes, currRes, vars);
      if (ratioChanges) {
        return const _RootSetDiagnosis(
          message: '方程解集发生变化（可能引入了增根或漏掉了分支解），请检查平方、开方或同乘同除步骤',
          reason: 'multivariate equation factor relation detected',
        );
      }
    }
    return null;
  }

  /// Detects multivariate factor relationships like `y - x^2 = 0` vs `y^2 - x^4 = 0`
  /// where `g = (y + x^2) * f` by checking if `g` vanishes at roots of `f` (or vice versa)
  /// along fixed slices of the remaining variables.
  static bool _hasNonConstantFactorRelation(EduMathExpr prevRes, EduMathExpr currRes, List<String> vars) {
    for (var vIdx = 0; vIdx < vars.length; vIdx++) {
      final targetVar = vars[vIdx];
      final otherVars = <String>[
        for (var i = 0; i < vars.length; i++)
          if (i != vIdx) vars[i],
      ];
      for (final baseVal in const <double>[1.5, -1.5]) {
        final slice = <String, double>{for (var i = 0; i < otherVars.length; i++) otherVars[i]: baseVal + i * 0.7};

        final prevRoots = _findRealRoots(prevRes, targetVar, extraVars: slice);
        final currRoots = _findRealRoots(currRes, targetVar, extraVars: slice);
        if (prevRoots.isEmpty || currRoots.isEmpty) continue;

        bool sat(EduMathExpr e, double x) {
          final y = e.evalAt(x, variable: targetVar, extraVars: slice);
          return y != null && y.abs() <= 1e-5;
        }

        final prevSubCurr = prevRoots.every((r) => sat(currRes, r)) && currRoots.any((r) => !sat(prevRes, r));
        final currSubPrev = currRoots.every((r) => sat(prevRes, r)) && prevRoots.any((r) => !sat(currRes, r));
        if (prevSubCurr || currSubPrev) return true;
      }
    }
    return false;
  }

  /// Fast (<0.5ms) real root finder for a univariate residual expression.
  ///
  /// Combines:
  /// 1. Direct evaluation at clean rational / trigonometric probe points.
  /// 2. Sign-change bracketing on `[-20, 20]` with bisection refinement.
  /// 3. Derivative sign-change local-minimum probing for even-multiplicity roots.
  static List<double> _findRealRoots(EduMathExpr expr, String variable, {Map<String, double> extraVars = const {}}) {
    final roots = <double>[];

    void addRoot(double candidate) {
      if (!candidate.isFinite) return;
      final snapped = _snapFriendlyValue(candidate, expr, variable, extraVars);
      final y = expr.evalAt(snapped, variable: variable, extraVars: extraVars);
      if (y == null || y.abs() > 1e-5) return;
      for (final existing in roots) {
        if ((existing - snapped).abs() < 1e-4) return;
      }
      roots.add(snapped);
    }

    // 1. Direct check on friendly values (catches integer, half, third, and trig roots immediately).
    for (final x in _friendlyProbes) {
      final y = expr.evalAt(x, variable: variable, extraVars: extraVars);
      if (y != null && y.abs() <= 1e-8) {
        addRoot(x);
      }
    }

    // 2. Uniform + dense-near-zero scan on [-20, 20] with bisection on sign changes.
    const samples = 80;
    const minX = -20.0;
    const maxX = 20.0;
    const step = (maxX - minX) / samples;

    double? prevX;
    double? prevY;
    for (var i = 0; i <= samples; i++) {
      final x = minX + i * step;
      final y = expr.evalAt(x, variable: variable, extraVars: extraVars);
      if (y != null) {
        if (y.abs() <= 1e-8) {
          addRoot(x);
        } else if (prevX != null && prevY != null && (prevY > 0) != (y > 0)) {
          final r = _bisectRoot(expr, prevX, x, prevY, y, variable, extraVars);
          if (r != null) addRoot(r);
        }
      }
      prevX = x;
      prevY = y;
    }

    // 3. Guarded Newton polish from a few seeds to catch even-multiplicity irrational roots.
    for (final seed in const <double>[-5.0, -1.7, -0.3, 0.3, 1.7, 5.0]) {
      var x = seed;
      for (var iter = 0; iter < 12; iter++) {
        final y = expr.evalAt(x, variable: variable, extraVars: extraVars);
        if (y == null) break;
        if (y.abs() <= 1e-9) {
          addRoot(x);
          break;
        }
        final dy = expr.derivativeAt(x, variable: variable, extraVars: extraVars);
        if (dy == null || dy.abs() < 1e-12) break;
        final next = x - y / dy;
        if (!next.isFinite || next.abs() > 1e4) break;
        if ((next - x).abs() < 1e-10) {
          x = next;
          final fy = expr.evalAt(x, variable: variable, extraVars: extraVars);
          if (fy != null && fy.abs() <= 1e-6) addRoot(x);
          break;
        }
        x = next;
      }
    }

    roots.sort();
    return roots;
  }

  static double? _bisectRoot(
    EduMathExpr expr,
    double lo,
    double hi,
    double fLo,
    double fHi,
    String variable,
    Map<String, double> extraVars,
  ) {
    var a = lo;
    var b = hi;
    var fa = fLo;
    var fb = fHi;
    for (var i = 0; i < 36; i++) {
      final mid = 0.5 * (a + b);
      final fm = expr.evalAt(mid, variable: variable, extraVars: extraVars);
      if (fm == null) return null;
      if (fm.abs() <= 1e-11 || (b - a).abs() <= 1e-11) {
        // Verify this isn't a pole sign-flip (e.g. 1/x across 0).
        if (fm.abs() > 1e-4) return null;
        return mid;
      }
      if ((fa > 0) == (fm > 0)) {
        a = mid;
        fa = fm;
      } else {
        b = mid;
        fb = fm;
      }
    }
    final mid = 0.5 * (a + b);
    final fm = expr.evalAt(mid, variable: variable, extraVars: extraVars);
    if (fm == null || fm.abs() > 1e-4 || (fa > 0) == (fb > 0)) return null;
    return mid;
  }

  static double _snapFriendlyValue(double x, EduMathExpr expr, String variable, Map<String, double> extraVars) {
    final rounded = x.roundToDouble();
    if ((x - rounded).abs() < 1e-6) {
      final y = expr.evalAt(rounded, variable: variable, extraVars: extraVars);
      if (y != null && y.abs() <= 1e-7) return rounded == 0.0 ? 0.0 : rounded;
    }
    return x == 0.0 ? 0.0 : x;
  }

  static _Counterexample? _findExpressionCounterexample(
    EduMathExpr prev,
    EduMathExpr curr,
    List<String> vars,
    double tolerance,
  ) {
    if (vars.isEmpty) {
      final pv = prev.eval();
      final cv = curr.eval();
      if (pv != null && cv != null) {
        return _Counterexample(variable: null, x: null, prevValue: pv, currValue: cv);
      }
      return null;
    }
    if (vars.length == 1) {
      final v = vars.first;
      for (final x in <double>[..._friendlyProbes, ..._fallbackSeeds]) {
        final pv = prev.evalAt(x, variable: v);
        final cv = curr.evalAt(x, variable: v);
        if (pv != null && cv != null && !_nearlyEqual(pv, cv, tolerance)) {
          return _Counterexample(variable: v, x: x == 0.0 ? 0.0 : x, prevValue: pv, currValue: cv);
        }
      }
      return null;
    }
    // Multivariate: return primary variable value at first disagreeing sample.
    final v = vars.first;
    for (var i = 0; i < _fallbackSeeds.length; i++) {
      final pt = _samplePoint(vars, i);
      final pv = prev.eval(pt);
      final cv = curr.eval(pt);
      if (pv != null && cv != null && !_nearlyEqual(pv, cv, tolerance)) {
        return _Counterexample(variable: v, x: pt[v], prevValue: pv, currValue: cv);
      }
    }
    return null;
  }

  static _Counterexample? _findDomainCounterexample(EduMathExpr prev, EduMathExpr curr, List<String> vars) {
    if (vars.isEmpty) return null;
    final v = vars.first;
    if (vars.length == 1) {
      for (final x in <double>[..._friendlyProbes, ..._fallbackSeeds]) {
        final pv = prev.evalAt(x, variable: v);
        final cv = curr.evalAt(x, variable: v);
        if ((pv == null) != (cv == null)) {
          return _Counterexample(variable: v, x: x == 0.0 ? 0.0 : x, prevValue: pv, currValue: cv);
        }
      }
      return null;
    }
    for (var i = 0; i < _fallbackSeeds.length; i++) {
      final pt = _samplePoint(vars, i);
      final pv = prev.eval(pt);
      final cv = curr.eval(pt);
      if ((pv == null) != (cv == null)) {
        return _Counterexample(variable: v, x: pt[v], prevValue: pv, currValue: cv);
      }
    }
    return null;
  }

  static _Counterexample? _findEquationDomainCounterexample(
    EduMathExpr prevRes,
    EduMathExpr currRes,
    List<String> vars,
    double tolerance,
  ) {
    if (vars.isEmpty) return null;
    final v = vars.first;
    if (vars.length == 1) {
      // First prefer a point where one equation actually holds (= 0) while the
      // other is undefined (e.g. `x = pi/2` for `sin(x)=1` vs `tan(x)*cos(x)=1`).
      for (final x in <double>[..._friendlyProbes, ..._fallbackSeeds]) {
        final pv = prevRes.evalAt(x, variable: v);
        final cv = currRes.evalAt(x, variable: v);
        final pZero = pv != null && pv.abs() <= math.max(1e-6, tolerance * 10);
        final cZero = cv != null && cv.abs() <= math.max(1e-6, tolerance * 10);
        if ((pv == null && cZero) || (cv == null && pZero)) {
          return _Counterexample(variable: v, x: x == 0.0 ? 0.0 : x, prevValue: pv, currValue: cv);
        }
      }
    }
    return _findDomainCounterexample(prevRes, currRes, vars);
  }

  static _Counterexample? _findEquationDisagreementPoint(
    EduMathExpr prevRes,
    EduMathExpr currRes,
    List<String> vars,
    double tolerance,
  ) {
    if (vars.length != 1) return null;
    final v = vars.first;
    final prevRoots = _findRealRoots(prevRes, v);
    for (final r in prevRoots) {
      final cv = currRes.evalAt(r, variable: v);
      if (cv == null || cv.abs() > math.max(1e-5, tolerance * 100)) {
        return _Counterexample(
          variable: v,
          x: r,
          prevValue: prevRes.evalAt(r, variable: v),
          currValue: cv,
        );
      }
    }
    final currRoots = _findRealRoots(currRes, v);
    for (final r in currRoots) {
      final pv = prevRes.evalAt(r, variable: v);
      if (pv == null || pv.abs() > math.max(1e-5, tolerance * 100)) {
        return _Counterexample(
          variable: v,
          x: r,
          prevValue: pv,
          currValue: currRes.evalAt(r, variable: v),
        );
      }
    }
    return null;
  }

  static String _formatCounterexampleClause(_Counterexample? c) {
    if (c == null) return '';
    final pStr = c.prevValue == null ? '无定义' : formatNumber(c.prevValue!);
    final cStr = c.currValue == null ? '无定义' : formatNumber(c.currValue!);
    if (c.variable != null && c.x != null) {
      return '（例如代入 ${c.variable} = ${formatNumber(c.x!)} 时，前式 = $pStr，本步 = $cStr）';
    }
    return '（前式 = $pStr，本步 = $cStr）';
  }

  static Map<String, double> _samplePoint(List<String> vars, int sampleIndex) {
    final map = <String, double>{};
    final n = _fallbackSeeds.length;
    for (var j = 0; j < vars.length; j++) {
      final stride = (j % (n - 1)) + 1;
      final seedIdx = (sampleIndex * stride + j * 3) % n;
      map[vars[j]] = _fallbackSeeds[seedIdx];
    }
    return map;
  }

  static bool _nearlyEqual(double a, double b, double tolerance) {
    final diff = (a - b).abs();
    final scale = math.max(1.0, math.max(a.abs(), b.abs()));
    return diff <= tolerance * scale;
  }
}

final class _ParsedLine {
  const _ParsedLine._({
    required this.raw,
    required this.normalized,
    required this.isEquation,
    required this.isSyntaxError,
    required this.isHigherMathUnsupported,
    required this.isMultipleEquals,
    this.expr,
    this.lhsText,
    this.rhsText,
    this.lhs,
    this.rhs,
    this.residual,
  });

  factory _ParsedLine.expression({required String raw, required String normalized, required EduMathExpr expr}) =>
      _ParsedLine._(
        raw: raw,
        normalized: normalized,
        isEquation: false,
        isSyntaxError: false,
        isHigherMathUnsupported: false,
        isMultipleEquals: false,
        expr: expr,
      );

  factory _ParsedLine.equation({
    required String raw,
    required String normalized,
    required String lhsText,
    required String rhsText,
    required EduMathExpr lhs,
    required EduMathExpr rhs,
    required EduMathExpr residual,
  }) => _ParsedLine._(
    raw: raw,
    normalized: normalized,
    isEquation: true,
    isSyntaxError: false,
    isHigherMathUnsupported: false,
    isMultipleEquals: false,
    lhsText: lhsText,
    rhsText: rhsText,
    lhs: lhs,
    rhs: rhs,
    residual: residual,
  );

  factory _ParsedLine.syntaxError(String raw) => _ParsedLine._(
    raw: raw,
    normalized: raw.trim(),
    isEquation: false,
    isSyntaxError: true,
    isHigherMathUnsupported: false,
    isMultipleEquals: false,
  );

  factory _ParsedLine.higherMath(String raw, String normalized) => _ParsedLine._(
    raw: raw,
    normalized: normalized,
    isEquation: false,
    isSyntaxError: false,
    isHigherMathUnsupported: true,
    isMultipleEquals: false,
  );

  factory _ParsedLine.multipleEquals(String raw, String normalized) => _ParsedLine._(
    raw: raw,
    normalized: normalized,
    isEquation: true,
    isSyntaxError: false,
    isHigherMathUnsupported: false,
    isMultipleEquals: true,
  );

  final String raw;
  final String normalized;
  final bool isEquation;
  final bool isSyntaxError;
  final bool isHigherMathUnsupported;
  final bool isMultipleEquals;
  final EduMathExpr? expr;
  final String? lhsText;
  final String? rhsText;
  final EduMathExpr? lhs;
  final EduMathExpr? rhs;
  final EduMathExpr? residual;

  bool get isParseable => !isSyntaxError && !isHigherMathUnsupported && !isMultipleEquals;
}

final class _Counterexample {
  const _Counterexample({required this.variable, required this.x, required this.prevValue, required this.currValue});

  final String? variable;
  final double? x;
  final double? prevValue;
  final double? currValue;
}

final class _RootSetDiagnosis {
  const _RootSetDiagnosis({required this.message, required this.reason, this.counterexample});

  final String message;
  final String reason;
  final _Counterexample? counterexample;
}
