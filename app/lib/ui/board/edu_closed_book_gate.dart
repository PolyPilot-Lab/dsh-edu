// Hard anti-self-deception closed-book variant verification gate for DSH-EDU.
// Moves students honestly from "听懂讲解" -> "收起板书独立做换结构新题" -> "真学会落盘":
// - Supports calculation (with optional external verifier + exact rational/text fallback),
//   multiple-choice (with optional confidence tagging to catch "有把握却答错"), and
//   essay (encouraging active recall before unlocking reference points, with strict
//   2-button self-check that never auto-claims independentPass).
// - Irreversibly locks out independentPass for the current attempt once the student
//   peeks a step hint.
// - Adapts cleanly across whiteboard / gridPaper / chalkboard surfaces with zero overflow.

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../board/edu_math_expr.dart' show EduMathExpr;
import '../../edu/edu_cheatsheet_exporter.dart';
import '../../feel/feel.dart';
import '../edu/edu_cheatsheet_sheet.dart';
import '../edu/edu_dictation_mic_button.dart';
import '../theme/app_icons.dart';
import 'edu_board_curtain.dart';
import 'edu_board_hero_tile.dart';

/// Question format for a closed-book variant verification task.
enum EduVariantKind {
  calculation('计算 / 填空'),
  choice('选择题'),
  essay('简答 / 证明');

  const EduVariantKind(this.label);

  final String label;
}

/// Immutable specification for a closed-book variant check after hiding the lecture.
@immutable
class EduClosedBookTask {
  const EduClosedBookTask({
    required this.variantKey,
    required this.originalKey,
    required this.stem,
    this.kind = EduVariantKind.calculation,
    this.options = const [],
    this.correctOptionIndex,
    this.expectedAnswer,
    this.referencePoints,
    this.structureNote,
    this.hint,
  });

  final String variantKey;
  final String originalKey;
  final String stem;
  final EduVariantKind kind;
  final List<String> options;
  final int? correctOptionIndex;
  final String? expectedAnswer;
  final String? referencePoints;
  final String? structureNote;
  final String? hint;
}

/// Honest mastery outcome produced by [EduClosedBookGatePanel].
enum EduGateOutcome {
  /// Answered a checkable variant correctly without peeking any hint.
  independentPass,

  /// Self-assessed complete against reference points (essays / unverified items).
  selfChecked,

  /// Missed the variant or marked missing key points; queued for review.
  needsReview,

  /// Peeked a step hint during the attempt (locks out [independentPass]).
  peekedHint,

  /// Deferred / skipped without claiming mastery.
  skipped,
}

/// Structured result emitted when a student completes or exits a closed-book gate.
@immutable
class EduClosedBookResult {
  const EduClosedBookResult({
    required this.variantKey,
    required this.originalKey,
    required this.outcome,
    this.studentAnswer,
    this.mistakeReason,
    this.confident,
  });

  final String variantKey;
  final String originalKey;
  final EduGateOutcome outcome;
  final String? studentAnswer;
  final String? mistakeReason;

  /// Optional student confidence on choice tasks: `true` = 有把握, `false` = 不太确定.
  final bool? confident;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduClosedBookResult &&
          other.variantKey == variantKey &&
          other.originalKey == originalKey &&
          other.outcome == outcome &&
          other.studentAnswer == studentAnswer &&
          other.mistakeReason == mistakeReason &&
          other.confident == confident;

  @override
  int get hashCode => Object.hash(variantKey, originalKey, outcome, studentAnswer, mistakeReason, confident);

  @override
  String toString() =>
      'EduClosedBookResult(variantKey: $variantKey, originalKey: $originalKey, '
      'outcome: $outcome, studentAnswer: $studentAnswer, mistakeReason: $mistakeReason, '
      'confident: $confident)';
}

/// A null mathematical verdict permits exact constant or plain-text fallback only.
typedef EduClosedBookVerifier = bool? Function(String expected, String actual);

/// Maximum accepted input length for [eduVerifyClosedBookAnswer] to bound regex & BigInt work.
const int _maxClosedBookVerifyLength = 512;

/// Clean built-in exact rational & normalized math-text verifier.
///
/// Compares exact rationals via [BigInt] (so `12/32 == 3/8 == 0.375` and `-2/4 == −0.5`,
/// while rejecting imprecise approximations like `0.33 != 1/3`), exact rational multiples
/// of `π` / simple radicals (`π/2 == 0.5π`, `2√3 == 2*sqrt(3)`), and canonically
/// normalized algebraic expressions (`y = 2x − 1` == `y=2x-1`, `x²` == `x^2`).
bool eduVerifyClosedBookAnswer(String expected, String actual) =>
    _localAnswer(expected, actual, mathUndecided: false) ?? false;

bool? _localAnswer(String expected, String actual, {required bool mathUndecided}) {
  final rawExpected = expected.trim();
  final rawActual = actual.trim();
  if (rawExpected.isEmpty ||
      rawActual.isEmpty ||
      rawExpected.length > _maxClosedBookVerifyLength ||
      rawActual.length > _maxClosedBookVerifyLength) {
    return false;
  }

  final normExpected = _normalizeMathExpr(rawExpected);
  var normActual = _normalizeMathExpr(rawActual);
  if (normExpected.isEmpty || normActual.isEmpty) return false;

  // If expected is a bare value (no '=') and student wrote e.g. 'x=2' or 'k=3/4',
  // strip the single-letter assignment prefix before comparing.
  if (!normExpected.contains('=')) {
    final assignMatch = RegExp(r'^[a-z]=(.+)$').firstMatch(normActual);
    if (assignMatch != null) {
      normActual = _stripOuterParens(assignMatch.group(1)!);
    }
  }

  final expRat = _ExactRational.tryParse(normExpected);
  final actRat = _ExactRational.tryParse(normActual);
  if (expRat != null && actRat != null) {
    return expRat == actRat;
  }

  final expScaled = _ScaledConstant.tryParse(normExpected);
  final actScaled = _ScaledConstant.tryParse(normActual);
  if (expScaled != null && actScaled != null) {
    return expScaled.unit == actScaled.unit && expScaled.coeff == actScaled.coeff;
  }

  // Equal text cannot make an undefined expression (e.g. 1/0) correct.
  if (mathUndecided && (normExpected.contains('=') || EduMathExpr.parse(rawExpected) != null)) return null;
  return _canonicalImplicitMul(normExpected) == _canonicalImplicitMul(normActual);
}

String _normalizeMathExpr(String input) {
  var s = input.trim();
  if (s.startsWith(r'$$') && s.endsWith(r'$$') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  } else if (s.startsWith(r'$') && s.endsWith(r'$') && s.length > 2) {
    s = s.substring(1, s.length - 1).trim();
  } else if (s.startsWith(r'\(') && s.endsWith(r'\)') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  } else if (s.startsWith(r'\[') && s.endsWith(r'\]') && s.length > 4) {
    s = s.substring(2, s.length - 2).trim();
  }

  // Convert common full-width ASCII variants to half-width.
  final buf = StringBuffer();
  for (final unit in s.codeUnits) {
    if (unit == 0x3000) {
      buf.writeCharCode(0x20);
    } else if (unit >= 0xFF01 && unit <= 0xFF5E) {
      buf.writeCharCode(unit - 0xFEE0);
    } else {
      buf.writeCharCode(unit);
    }
  }
  s = buf.toString();

  // Normalize dashes, multiplication, superscripts, and common LaTeX tokens.
  s = s
      .replaceAll('−', '-')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll('×', '*')
      .replaceAll('·', '*')
      .replaceAll('⋅', '*')
      .replaceAll('÷', '/')
      .replaceAll('²', '^2')
      .replaceAll('³', '^3')
      .replaceAll('⁴', '^4')
      .replaceAll('⁻¹', '^-1')
      .replaceAll(r'\left', '')
      .replaceAll(r'\right', '')
      .replaceAll(r'\cdot', '*')
      .replaceAll(r'\times', '*')
      .replaceAll(r'\div', '/')
      .replaceAll(r'\,', '')
      .replaceAll(r'\;', '')
      .replaceAll(r'\!', '')
      .replaceAll(r'\ ', '');

  // Expand simple non-nested \frac{a}{b}, \dfrac{a}{b}, \tfrac{a}{b}.
  final fracRe = RegExp(r'\\[dt]?frac\{([^{}]+)\}\{([^{}]+)\}');
  for (var i = 0; i < 4 && fracRe.hasMatch(s); i++) {
    s = s.replaceAllMapped(fracRe, (m) => '(${m.group(1)})/(${m.group(2)})');
  }

  // Normalize \sqrt{x}, sqrt(x), and bare √digits / √letter to √(...).
  final latexSqrtRe = RegExp(r'\\sqrt\{([^{}]+)\}');
  for (var i = 0; i < 4 && latexSqrtRe.hasMatch(s); i++) {
    s = s.replaceAllMapped(latexSqrtRe, (m) => '√(${m.group(1)})');
  }
  s = s.replaceAllMapped(RegExp(r'\bsqrt\s*\(([^()]+)\)', caseSensitive: false), (m) => '√(${m.group(1)})');
  s = s.replaceAll(RegExp(r'\\pi\b', caseSensitive: false), 'π');
  s = s.replaceAll(RegExp(r'\bpi\b', caseSensitive: false), 'π');

  // Remove whitespace and lowercase ASCII letters.
  s = s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  // Normalize braced exponents like x^{2} -> x^2.
  s = s.replaceAllMapped(RegExp(r'\^\{([^{}]+)\}'), (m) => '^${m.group(1)}');

  // Canonicalize bare √number or √single-letter into √(token).
  s = s.replaceAllMapped(RegExp(r'√(\d+(?:\.\d+)?|[a-zπ])'), (m) => '√(${m.group(1)})');

  return _stripOuterParens(s);
}

String _stripOuterParens(String s) {
  var out = s;
  while (out.length >= 2 && out.startsWith('(') && out.endsWith(')')) {
    var depth = 0;
    var enclosesAll = true;
    for (var i = 0; i < out.length - 1; i++) {
      final c = out.codeUnitAt(i);
      if (c == 0x28) depth++;
      if (c == 0x29) depth--;
      if (depth == 0) {
        enclosesAll = false;
        break;
      }
    }
    if (!enclosesAll) break;
    out = out.substring(1, out.length - 1);
  }
  return out;
}

String _canonicalImplicitMul(String s) => s
    .replaceAllMapped(RegExp(r'(\d)\*([a-zπ√(])'), (m) => '${m.group(1)}${m.group(2)}')
    .replaceAllMapped(RegExp(r'([a-zπ)])\*([a-zπ√(])'), (m) => '${m.group(1)}${m.group(2)}');

@immutable
final class _ExactRational {
  const _ExactRational._(this.num, this.den);

  final BigInt num;
  final BigInt den;

  factory _ExactRational(BigInt numerator, BigInt denominator) {
    if (denominator == BigInt.zero) {
      throw ArgumentError('Denominator cannot be zero');
    }
    var n = numerator;
    var d = denominator;
    if (d.isNegative) {
      n = -n;
      d = -d;
    }
    if (n == BigInt.zero) return _ExactRational._(BigInt.zero, BigInt.one);
    final g = n.abs().gcd(d);
    return _ExactRational._(n ~/ g, d ~/ g);
  }

  _ExactRational operator *(_ExactRational other) => _ExactRational(num * other.num, den * other.den);

  _ExactRational operator /(_ExactRational other) => _ExactRational(num * other.den, den * other.num);

  _ExactRational operator -() => _ExactRational._(-num, den);

  static _ExactRational? tryParse(String raw) {
    final s = _stripOuterParens(raw);
    if (s.isEmpty) return null;

    // Leading unary sign outside parens, e.g. -(3/4) or +1/2.
    if (s.startsWith('+') && s.length > 1) {
      return tryParse(s.substring(1));
    }
    if (s.startsWith('-(') && s.endsWith(')')) {
      final inner = tryParse(s.substring(1));
      return inner == null ? null : -inner;
    }

    // Percentage like 75% or 37.5%.
    if (s.endsWith('%')) {
      final base = _tryParseDecimalOrInt(s.substring(0, s.length - 1));
      if (base == null) return null;
      return base / _ExactRational(BigInt.from(100), BigInt.one);
    }

    // Single top-level fraction a/b.
    final slashIdx = _findTopLevelSlash(s);
    if (slashIdx > 0 && slashIdx < s.length - 1) {
      final left = tryParse(s.substring(0, slashIdx));
      final right = tryParse(s.substring(slashIdx + 1));
      if (left == null || right == null || right.num == BigInt.zero) return null;
      return left / right;
    }

    return _tryParseDecimalOrInt(s);
  }

  static int _findTopLevelSlash(String s) {
    var depth = 0;
    var found = -1;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x28) {
        depth++;
      } else if (c == 0x29) {
        depth--;
        if (depth < 0) return -1;
      } else if (c == 0x2F && depth == 0) {
        if (found != -1) return -1;
        found = i;
      }
    }
    return depth == 0 ? found : -1;
  }

  static _ExactRational? _tryParseDecimalOrInt(String s) {
    final m = RegExp(r'^([+-]?)(?:(\d+)(?:\.(\d*))?|\.(\d+))$').firstMatch(s);
    if (m == null) return null;
    final neg = m.group(1) == '-';
    final intPart = m.group(2) ?? '0';
    final fracPart = m.group(3) ?? m.group(4) ?? '';
    final combined = BigInt.tryParse('$intPart$fracPart');
    if (combined == null) return null;
    final scale = BigInt.from(10).pow(fracPart.length);
    return _ExactRational(neg ? -combined : combined, scale);
  }

  @override
  bool operator ==(Object other) => other is _ExactRational && num == other.num && den == other.den;

  @override
  int get hashCode => Object.hash(num, den);
}

@immutable
final class _ScaledConstant {
  const _ScaledConstant(this.coeff, this.unit);

  final _ExactRational coeff;
  final String unit;

  static _ScaledConstant? tryParse(String raw) {
    final s = _stripOuterParens(raw);
    if (s.isEmpty) return null;

    // Matches optional rational prefix, a constant unit (π or √(number)), optional /denom.
    // Examples: π, -π, 2π, 2*π, 3/4*π, π/2, 2√(3), -√(2)/2, (2√(3))/3.
    final slashIdx = _ExactRational._findTopLevelSlash(s);
    if (slashIdx > 0 && slashIdx < s.length - 1) {
      final leftPart = s.substring(0, slashIdx);
      final rightPart = s.substring(slashIdx + 1);
      final denom = _ExactRational.tryParse(rightPart);
      if (denom != null && denom.num != BigInt.zero) {
        final leftScaled = _tryParseProduct(leftPart);
        if (leftScaled != null) {
          return _ScaledConstant(leftScaled.coeff / denom, leftScaled.unit);
        }
      }
      // Handle (a/b)*unit written explicitly as a/b*unit (never strip parens or
      // invert parenthesized/implicitly multiplied denominators like 1/(2π) or 1/2π).
      final numRat = _ExactRational.tryParse(leftPart);
      if (numRat != null) {
        final splitDenUnit = _splitLeadingNumberAndUnit(rightPart);
        if (splitDenUnit != null && splitDenUnit.$1.num != BigInt.zero) {
          return _ScaledConstant(numRat / splitDenUnit.$1, splitDenUnit.$2);
        }
      }
      return null;
    }

    return _tryParseProduct(s);
  }

  static _ScaledConstant? _tryParseProduct(String raw) {
    final s = _stripOuterParens(raw);
    final m = RegExp(r'^([+-]?(?:\d+(?:\.\d*)?|\.\d+|\([^()]+\))?)?\*?(π|√\(\d+(?:\.\d+)?\))$').firstMatch(s);
    if (m == null) return null;
    final prefix = m.group(1) ?? '';
    final unit = m.group(2)!;
    final _ExactRational? coeff;
    if (prefix.isEmpty || prefix == '+') {
      coeff = _ExactRational(BigInt.one, BigInt.one);
    } else if (prefix == '-') {
      coeff = _ExactRational(-BigInt.one, BigInt.one);
    } else {
      coeff = _ExactRational.tryParse(prefix);
    }
    if (coeff == null) return null;
    return _ScaledConstant(coeff, unit);
  }

  static (_ExactRational, String)? _splitLeadingNumberAndUnit(String raw) {
    if (raw.startsWith('(')) return null;
    final m = RegExp(r'^([+-]?(?:\d+(?:\.\d*)?|\.\d+))\*(π|√\(\d+(?:\.\d+)?\))$').firstMatch(raw);
    if (m == null) return null;
    final d = _ExactRational.tryParse(m.group(1)!);
    if (d == null) return null;
    return (d, m.group(2)!);
  }
}

enum _GatePhase {
  answering,
  wrongFeedback,
  unverifiableSelfCheck,
  completed,
}

/// Calm, high-integrity closed-book variant verification card.
///
/// Renders on any [EduBoardSurface] (whiteboard / gridPaper / chalkboard) with
/// zero overflow and strict anti-self-deception guardrails.
class EduClosedBookGatePanel extends StatefulWidget {
  const EduClosedBookGatePanel({
    super.key,
    required this.task,
    this.surface = EduBoardSurface.whiteboard,
    this.verifier,
    this.onCompleted,
    this.onSave,
    this.onPeekHint,
    this.isCurrent,
    this.beforePeekBoard,
    this.onPeekBoard,
    this.onReviewLecture,
    this.onAttemptEvaluated,
    this.onClose,
    this.initiallyPeeked = false,
    this.initiallyPeekedBoard = false,
    this.initiallyWrongChoice = false,
    this.hintText,
    this.mistakeTags = defaultMistakeTags,
    this.boardPreview,
    this.cheatSheetEntries = const [],
    this.cheatSheetOptions = const EduCheatSheetOptions(),
    this.onOpenCheatSheet,
    this.onOpenFeynman,
  });

  static const List<String> mathSymbols = ['√', 'π', '^2', '/', '−'];
  static const List<String> defaultMistakeTags = ['公式记混', '符号算错', '题意看偏', '卡在变形'];

  final EduClosedBookTask task;
  final EduBoardSurface surface;

  /// Unresolved mathematics after exact fallback requires a self-check.
  final EduClosedBookVerifier? verifier;

  /// Invoked when the student reaches a terminal gate outcome (pass, peeked pass,
  /// self-check decision, review-lecture exit, or skip).
  final ValueChanged<EduClosedBookResult>? onCompleted;

  /// A non-null message means the ledger did not confirm the displayed outcome.
  final Future<String?> Function(EduClosedBookResult)? onSave;

  /// Invoked immediately when the student taps 「看一步提示（不算独立过）」.
  final VoidCallback? onPeekHint;

  /// A modal may remain mounted after the owning board or session changes.
  final bool Function()? isCurrent;

  /// Authorizes the first reveal of the embedded board preview.
  final Future<bool> Function()? beforePeekBoard;

  /// Invoked ONCE irreversibly when the student lifts the closed-book whiteboard
  /// curtain or taps 「看一眼白板（将记入辅助）」, locking out [EduGateOutcome.independentPass].
  final VoidCallback? onPeekBoard;

  /// Invoked when the student taps 「回看刚才讲解」 after a miss or missing points.
  final VoidCallback? onReviewLecture;

  /// Optional hook invoked immediately whenever an attempt is checked (including misses
  /// before the student decides whether to retry or review lecture).
  final ValueChanged<EduClosedBookResult>? onAttemptEvaluated;

  /// Optional callback to close the modal/sheet and return cleanly to the whiteboard.
  final VoidCallback? onClose;

  /// Whether this variant was already peeked/assisted earlier, locking out [EduGateOutcome.independentPass].
  final bool initiallyPeeked;

  /// Whether the whiteboard curtain was already peeked earlier for this variant.
  final bool initiallyPeekedBoard;
  final bool initiallyWrongChoice;

  /// Optional step hint displayed when 「看一步提示（不算独立过）」 is tapped (overrides `task.hint`).
  final String? hintText;

  /// Mistake diagnostic tags shown after an incorrect attempt.
  final List<String> mistakeTags;

  /// Optional whiteboard derivation preview covered by a default-ON [EduBoardCurtain].
  final Widget? boardPreview;

  /// Optional cram-sheet entries enabling a 「考前急救单」 button on the post-gate summary.
  final List<EduCheatSheetEntry> cheatSheetEntries;

  /// Export/display options forwarded to [showEduCheatSheetSheet].
  final EduCheatSheetOptions cheatSheetOptions;

  /// Optional custom handler for the post-gate 「考前急救单」 action.
  final VoidCallback? onOpenCheatSheet;

  /// Optional callback for the post-gate 「换你当老师 · 闭卷复述」 Feynman teach-back action.
  final VoidCallback? onOpenFeynman;

  @override
  State<EduClosedBookGatePanel> createState() => _EduClosedBookGatePanelState();
}

class _EduClosedBookGatePanelState extends State<EduClosedBookGatePanel> {
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  _GatePhase _phase = _GatePhase.answering;
  int? _selectedOptionIndex;
  bool? _confident;
  bool _peekedHint = false;
  bool _showHint = false;
  bool _peekedBoard = false;
  Object? _peekRequest;
  bool _hadWrongAttempt = false;
  bool _cappedRetryPass = false;
  bool _essayUnlocked = false;
  String? _selectedMistakeTag;
  EduGateOutcome? _completedOutcome;
  Future<String?>? _saving;
  String? _lastStudentAnswer;
  bool _lastAttemptOverconfidentMiss = false;

  bool get _isCurrent => widget.isCurrent?.call() ?? true;

  String? get _effectiveHint {
    final explicit = widget.hintText?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final fromTask = widget.task.hint?.trim();
    if (fromTask != null && fromTask.isNotEmpty) return fromTask;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _peekedBoard = widget.initiallyPeekedBoard;
    _peekedHint = widget.initiallyPeeked || widget.initiallyPeekedBoard;
    _hadWrongAttempt = widget.initiallyWrongChoice;
    _inputController.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant EduClosedBookGatePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.originalKey != widget.task.originalKey ||
        oldWidget.task.variantKey != widget.task.variantKey ||
        oldWidget.task.stem != widget.task.stem ||
        oldWidget.task.kind != widget.task.kind) {
      _resetState();
    } else if (widget.initiallyPeekedBoard && !_peekedBoard) {
      _peekedBoard = true;
      _peekedHint = true;
    } else if (widget.initiallyPeeked && !_peekedHint) {
      _peekedHint = true;
    }
  }

  @override
  void dispose() {
    _inputController.removeListener(_onTextChanged);
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  void _resetState() {
    _inputController.clear();
    _phase = _GatePhase.answering;
    _selectedOptionIndex = null;
    _confident = null;
    _peekRequest = null;
    _showHint = false;
    _peekedBoard = widget.initiallyPeekedBoard;
    _peekedHint = widget.initiallyPeeked || widget.initiallyPeekedBoard;
    _hadWrongAttempt = widget.initiallyWrongChoice;
    _cappedRetryPass = false;
    _essayUnlocked = false;
    _selectedMistakeTag = null;
    _completedOutcome = null;
    _saving = null;
    _lastStudentAnswer = null;
    _lastAttemptOverconfidentMiss = false;
  }

  void _complete(EduClosedBookResult result) {
    if (result.outcome != EduGateOutcome.skipped) {
      _saving = widget.onSave?.call(result);
    }
    widget.onCompleted?.call(result);
  }

  void _insertSymbol(String symbol) {
    Feel.tick();
    final value = _inputController.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= start ? sel.end : start;
    final nextText = text.replaceRange(start, end, symbol);
    final nextOffset = start + symbol.length;
    _inputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    _inputFocusNode.requestFocus();
  }

  void _handlePeekHint() {
    if (!_isCurrent || _showHint || _peekRequest != null || _phase == _GatePhase.completed) return;
    Feel.tick();
    final report = !_peekedHint;
    setState(() {
      _peekedHint = true;
      _showHint = true;
    });
    if (report) widget.onPeekHint?.call();
  }

  Future<bool> _authorizeBoardPeek() async {
    if (!_isCurrent || _peekRequest != null || _phase == _GatePhase.completed) return false;
    if (_peekedBoard || widget.beforePeekBoard == null) return true;
    final request = Object();
    setState(() => _peekRequest = request);
    try {
      final saved = await widget.beforePeekBoard!();
      return saved && mounted && _peekRequest == request && _isCurrent && _phase != _GatePhase.completed;
    } finally {
      if (mounted && _peekRequest == request) setState(() => _peekRequest = null);
    }
  }

  Future<void> _handleStandalonePeekBoard() async {
    if (!_isCurrent || _peekedBoard || _peekRequest != null || _phase == _GatePhase.completed) return;
    if (widget.beforePeekBoard != null) {
      final allowed = await _authorizeBoardPeek();
      if (!allowed || !mounted) return;
    }
    _handlePeekBoard();
  }

  void _handlePeekBoard() {
    if (!_isCurrent || _peekedBoard || _phase == _GatePhase.completed) return;
    final alreadyPeekedHint = _peekedHint;
    Feel.tick();
    setState(() {
      _peekedBoard = true;
      _peekedHint = true;
      _showHint = false;
    });
    if (widget.onPeekBoard != null) {
      widget.onPeekBoard!();
    } else if (!alreadyPeekedHint) {
      widget.onPeekHint?.call();
    }
  }

  void _handleSkip() {
    if (!_isCurrent ||
        _peekRequest != null ||
        _phase == _GatePhase.completed ||
        EduDictationArbiter.isBusy(_inputController)) {
      return;
    }
    Feel.tick();
    final result = EduClosedBookResult(
      variantKey: widget.task.variantKey,
      originalKey: widget.task.originalKey,
      outcome: EduGateOutcome.skipped,
      studentAnswer: _currentStudentAnswer(),
      confident: widget.task.kind == EduVariantKind.choice ? _confident : null,
    );
    setState(() {
      _phase = _GatePhase.completed;
      _completedOutcome = EduGateOutcome.skipped;
      _lastStudentAnswer = result.studentAnswer;
    });
    _complete(result);
  }

  String? _currentStudentAnswer() => switch (widget.task.kind) {
    EduVariantKind.calculation || EduVariantKind.essay =>
      _inputController.text.trim().isEmpty ? null : _inputController.text.trim(),
    EduVariantKind.choice =>
      (_selectedOptionIndex != null && _selectedOptionIndex! < widget.task.options.length)
          ? widget.task.options[_selectedOptionIndex!]
          : null,
  };

  bool? _matchAnswer(String expected, String actual) {
    final verifier = widget.verifier;
    return verifier?.call(expected, actual) ?? _localAnswer(expected, actual, mathUndecided: verifier != null);
  }

  void _submitCalculation() {
    if (!_isCurrent || _peekRequest != null) return;
    final actual = _inputController.text.trim();
    if (actual.isEmpty) return;
    Feel.tick();

    final expected = widget.task.expectedAnswer?.trim();
    bool? matched;
    if (expected != null && expected.isNotEmpty) {
      matched = _matchAnswer(expected, actual);
    } else if (widget.verifier != null) {
      matched = widget.verifier!.call('', actual);
    }

    if (matched == null) {
      setState(() {
        _lastStudentAnswer = actual;
        _phase = _GatePhase.unverifiableSelfCheck;
      });
      return;
    }

    _applyObjectiveEvaluation(matched: matched, studentAnswer: actual, confident: null);
  }

  void _submitChoice() {
    if (!_isCurrent || _peekRequest != null) return;
    final idx = _selectedOptionIndex;
    if (idx == null || idx < 0 || idx >= widget.task.options.length) return;
    Feel.tick();

    final optionText = widget.task.options[idx];
    bool? matched;

    if (widget.task.correctOptionIndex != null) {
      matched = idx == widget.task.correctOptionIndex;
    } else if (widget.task.expectedAnswer != null && widget.task.expectedAnswer!.trim().isNotEmpty) {
      final expected = widget.task.expectedAnswer!.trim();
      final label = expected.length <= _maxClosedBookVerifyLength ? _normalizeMathExpr(expected).toUpperCase() : '';
      final index = RegExp(r'^[A-Z]$').hasMatch(label) ? label.codeUnitAt(0) - 0x41 : null;
      matched = index != null && index < widget.task.options.length
          ? idx == index
          : _matchAnswer(expected, optionText);
    }

    if (matched == null) {
      setState(() {
        _lastStudentAnswer = optionText;
        _phase = _GatePhase.unverifiableSelfCheck;
      });
      return;
    }

    _applyObjectiveEvaluation(matched: matched, studentAnswer: optionText, confident: _confident);
  }

  void _applyObjectiveEvaluation({
    required bool matched,
    required String studentAnswer,
    required bool? confident,
  }) {
    if (matched) {
      final cappedByChoiceRetry = _hadWrongAttempt && widget.task.kind == EduVariantKind.choice;
      final EduGateOutcome outcome;
      if (_peekedHint) {
        outcome = EduGateOutcome.peekedHint;
      } else if (cappedByChoiceRetry) {
        outcome = EduGateOutcome.needsReview;
      } else {
        outcome = EduGateOutcome.independentPass;
      }
      final result = EduClosedBookResult(
        variantKey: widget.task.variantKey,
        originalKey: widget.task.originalKey,
        outcome: outcome,
        studentAnswer: studentAnswer,
        mistakeReason: cappedByChoiceRetry && !_peekedHint ? '选择题试错后重试' : null,
        confident: confident,
      );
      setState(() {
        _phase = _GatePhase.completed;
        _completedOutcome = outcome;
        _lastStudentAnswer = studentAnswer;
        _lastAttemptOverconfidentMiss = false;
        _cappedRetryPass = _peekedHint || cappedByChoiceRetry;
      });
      widget.onAttemptEvaluated?.call(result);
      _complete(result);
      return;
    }

    final overconfidentMiss = confident == true;
    final evalResult = EduClosedBookResult(
      variantKey: widget.task.variantKey,
      originalKey: widget.task.originalKey,
      outcome: EduGateOutcome.needsReview,
      studentAnswer: studentAnswer,
      mistakeReason: overconfidentMiss ? '有把握却答错' : null,
      confident: confident,
    );
    setState(() {
      _hadWrongAttempt = true;
      _phase = _GatePhase.wrongFeedback;
      _lastStudentAnswer = studentAnswer;
      _lastAttemptOverconfidentMiss = overconfidentMiss;
      _selectedMistakeTag = null;
    });
    widget.onAttemptEvaluated?.call(evalResult);
  }

  String? _composeMistakeReason() {
    final tag = _selectedMistakeTag;
    if (_lastAttemptOverconfidentMiss && tag != null) {
      return '有把握却答错 · $tag';
    }
    if (_lastAttemptOverconfidentMiss) {
      return '有把握却答错';
    }
    return tag;
  }

  void _handleRetry() {
    if (!_isCurrent || _peekRequest != null) return;
    Feel.tick();
    setState(() {
      _phase = _GatePhase.answering;
      _selectedMistakeTag = null;
      _lastAttemptOverconfidentMiss = false;
    });
    if (widget.task.kind == EduVariantKind.calculation) {
      _inputFocusNode.requestFocus();
    }
  }

  void _handleReviewLecture() {
    if (!_isCurrent || _peekRequest != null) return;
    Feel.tick();
    final alreadyCompleted = _phase == _GatePhase.completed;
    if (!alreadyCompleted) {
      final result = EduClosedBookResult(
        variantKey: widget.task.variantKey,
        originalKey: widget.task.originalKey,
        outcome: EduGateOutcome.needsReview,
        studentAnswer: _lastStudentAnswer ?? _currentStudentAnswer(),
        mistakeReason: _composeMistakeReason(),
        confident: widget.task.kind == EduVariantKind.choice ? _confident : null,
      );
      setState(() {
        _phase = _GatePhase.completed;
        _completedOutcome = EduGateOutcome.needsReview;
      });
      _complete(result);
    }
    widget.onReviewLecture?.call();
  }

  void _unlockEssayReference() {
    if (!_isCurrent || _peekRequest != null || EduDictationArbiter.isBusy(_inputController)) return;
    if (_inputController.text.trim().isEmpty) return;
    Feel.tick();
    setState(() {
      _essayUnlocked = true;
      _lastStudentAnswer = _inputController.text.trim();
    });
  }

  void _completeSelfCheck({required bool complete}) {
    if (!_isCurrent || _peekRequest != null) return;
    Feel.tick();
    // Essay and unverifiable self-checks NEVER auto-claim independentPass.
    final EduGateOutcome outcome;
    if (!complete) {
      outcome = EduGateOutcome.needsReview;
    } else if (_peekedHint) {
      outcome = EduGateOutcome.peekedHint;
    } else {
      outcome = EduGateOutcome.selfChecked;
    }
    final answer = _lastStudentAnswer ?? _currentStudentAnswer();
    final result = EduClosedBookResult(
      variantKey: widget.task.variantKey,
      originalKey: widget.task.originalKey,
      outcome: outcome,
      studentAnswer: answer,
      mistakeReason: complete ? null : '自评有漏点',
      confident: widget.task.kind == EduVariantKind.choice ? _confident : null,
    );
    setState(() {
      _phase = _GatePhase.completed;
      _completedOutcome = outcome;
      _lastStudentAnswer = answer;
    });
    _complete(result);
  }

  static String _optionLetter(int index) {
    if (index >= 0 && index < 26) {
      return String.fromCharCode(0x41 + index);
    }
    return '${index + 1}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduBoardTilePalette.forContext(context, widget.surface);
    final tokens = _GateSemanticColors.of(palette);
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 420;
        final pad = narrow ? 14.0 : 18.0;

        return Container(
          decoration: BoxDecoration(
            color: palette.boardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.frameBorder, width: 1.15),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: palette.isDark ? 0.24 : 0.06),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(theme, palette, tokens),
                const SizedBox(height: 12),
                _buildStemCard(theme, palette),
                if (widget.boardPreview case final preview? when _phase != _GatePhase.completed) ...[
                  const SizedBox(height: 10),
                  EduBoardCurtain(
                    key: ValueKey((widget.task.originalKey, widget.task.variantKey, widget.task.stem, widget.task.kind)),
                    covered: true,
                    initiallyPeeked: _peekedBoard,
                    surface: widget.surface,
                    beforePeek: _authorizeBoardPeek,
                    onPeekLogged: _handlePeekBoard,
                    onCoverageChanged: (covered) {
                      if (covered && _showHint) setState(() => _showHint = false);
                    },
                    child: preview,
                  ),
                ],
                if (_peekedHint) ...[
                  const SizedBox(height: 10),
                  _buildPeekedHintNotice(theme, tokens),
                ] else if (widget.initiallyWrongChoice && _phase == _GatePhase.answering) ...[
                  const SizedBox(height: 10),
                  Text('本题已试错，答对后仍需换题复测。', style: theme.textTheme.bodySmall?.copyWith(color: tokens.warnFg)),
                ],
                const SizedBox(height: 14),
                AbsorbPointer(absorbing: _peekRequest != null, child: _buildBody(theme, palette, tokens, narrow)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(ThemeData theme, EduBoardTilePalette palette, _GateSemanticColors tokens) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.accent.withValues(alpha: palette.isDark ? 0.35 : 0.22)),
            ),
            child: Icon(AppIcons.lock, size: 15, color: palette.accent),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '闭卷复测 · 讲解已收起',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                color: palette.inkPrimary,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: palette.pillBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: palette.pillBorder),
            ),
            child: Text(
              widget.task.kind.label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (widget.onClose case final onClose?) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: '关闭闭卷复测',
              child: InkWell(
                key: const ValueKey('edu-closed-book-close'),
                onTap: () {
                  Feel.tick();
                  onClose();
                },
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 30,
                  height: 30,
                  child: Icon(AppIcons.close, size: 17, color: palette.inkMuted),
                ),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 6),
      Text(
        '不看提示独立做对这道新题，原题就算过关',
        style: theme.textTheme.bodySmall?.copyWith(
          color: palette.inkMuted,
          height: 1.42,
        ),
      ),
      if (widget.task.structureNote case final note? when note.trim().isNotEmpty) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: palette.pillBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: palette.pillBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(AppIcons.swap, size: 13, color: palette.inkMuted),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '换结构说明：$note',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.inkSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ],
  );

  Widget _buildStemCard(ThemeData theme, EduBoardTilePalette palette) => Container(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: palette.stageBg,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: palette.frameBorder),
    ),
    child: Text(
      widget.task.stem,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: palette.inkPrimary,
        height: 1.55,
        fontWeight: FontWeight.w500,
      ),
    ),
  );

  Widget _buildPeekedHintNotice(ThemeData theme, _GateSemanticColors tokens) {
    final hint = _showHint ? _effectiveHint : null;
    return Container(
      key: const ValueKey('edu-closed-book-peek-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.warnBg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: tokens.warnBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(AppIcons.tip, size: 15, color: tokens.warnFg),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _peekedBoard
                      ? '已看白板 · 本题记为带提示过（不可计「独立过」）'
                      : '已查看一步提示 · 本题已锁定不可计「独立过」',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.warnFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    hint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.warnFg.withValues(alpha: 0.92),
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
    bool narrow,
  ) {
    if (_phase == _GatePhase.completed) {
      return _buildCompletedBanner(theme, palette, tokens);
    }
    if (_phase == _GatePhase.unverifiableSelfCheck) {
      return _buildUnverifiableSelfCheck(theme, palette, tokens, narrow);
    }

    return switch (widget.task.kind) {
      EduVariantKind.calculation => _buildCalculationBody(theme, palette, tokens),
      EduVariantKind.choice => _buildChoiceBody(theme, palette, tokens),
      EduVariantKind.essay => _buildEssayBody(theme, palette, tokens, narrow),
    };
  }

  Widget _buildCalculationBody(ThemeData theme, EduBoardTilePalette palette, _GateSemanticColors tokens) {
    final canSubmit = _inputController.text.trim().isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('edu-closed-book-calc-input'),
          controller: _inputController,
          focusNode: _inputFocusNode,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (canSubmit && _phase == _GatePhase.answering) _submitCalculation();
          },
          style: theme.textTheme.bodyMedium?.copyWith(
            color: palette.inkPrimary,
            fontWeight: FontWeight.w600,
          ),
          cursorColor: palette.accent,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: palette.stageBg,
            hintText: '输入你的答案，例如 3/8 或 2√3',
            hintStyle: theme.textTheme.bodyMedium?.copyWith(color: palette.inkMuted),
            contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.frameBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.frameBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.accent, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 9),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '常用符号',
              style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
            ),
            for (final symbol in EduClosedBookGatePanel.mathSymbols)
              _SurfaceChipButton(
                key: ValueKey('edu-closed-book-sym-$symbol'),
                label: symbol,
                palette: palette,
                monospace: true,
                onTap: () => _insertSymbol(symbol),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_phase == _GatePhase.wrongFeedback)
          _buildWrongDiagnosticCard(theme, palette, tokens)
        else
          _buildActionRow(
            theme: theme,
            palette: palette,
            primaryLabel: '提交核对',
            primaryKey: const ValueKey('edu-closed-book-submit'),
            onPrimary: canSubmit ? _submitCalculation : null,
          ),
      ],
    );
  }

  Widget _buildChoiceBody(ThemeData theme, EduBoardTilePalette palette, _GateSemanticColors tokens) {
    final canSubmit = _selectedOptionIndex != null;
    final options = widget.task.options;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++) ...[
          _buildChoiceOptionTile(
            index: i,
            label: options[i],
            selected: _selectedOptionIndex == i,
            theme: theme,
            palette: palette,
            tokens: tokens,
          ),
          if (i < options.length - 1) const SizedBox(height: 8),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '把握程度（选填）',
              style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
            ),
            _SelectablePill(
              key: const ValueKey('edu-closed-book-conf-sure'),
              label: '有把握',
              selected: _confident == true,
              palette: palette,
              onTap: _phase == _GatePhase.wrongFeedback
                  ? null
                  : () {
                      Feel.tick();
                      setState(() => _confident = _confident == true ? null : true);
                    },
            ),
            _SelectablePill(
              key: const ValueKey('edu-closed-book-conf-unsure'),
              label: '不太确定',
              selected: _confident == false,
              palette: palette,
              onTap: _phase == _GatePhase.wrongFeedback
                  ? null
                  : () {
                      Feel.tick();
                      setState(() => _confident = _confident == false ? null : false);
                    },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_phase == _GatePhase.wrongFeedback)
          _buildWrongDiagnosticCard(theme, palette, tokens)
        else
          _buildActionRow(
            theme: theme,
            palette: palette,
            primaryLabel: '提交核对',
            primaryKey: const ValueKey('edu-closed-book-submit'),
            onPrimary: canSubmit ? _submitChoice : null,
          ),
      ],
    );
  }

  Widget _buildChoiceOptionTile({
    required int index,
    required String label,
    required bool selected,
    required ThemeData theme,
    required EduBoardTilePalette palette,
    required _GateSemanticColors tokens,
  }) {
    final isWrongMarked = _phase == _GatePhase.wrongFeedback && selected;
    final bg = isWrongMarked
        ? tokens.errBg
        : selected
        ? palette.accentSoft
        : palette.stageBg;
    final border = isWrongMarked
        ? tokens.errBorder
        : selected
        ? palette.accent
        : palette.frameBorder;
    final badgeBg = isWrongMarked
        ? tokens.errFg
        : selected
        ? palette.accent
        : palette.pillBg;
    final badgeFg = isWrongMarked
        ? (palette.isDark ? const Color(0xFF2B1212) : Colors.white)
        : selected
        ? palette.onAccent
        : palette.inkSecondary;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        key: ValueKey('edu-closed-book-option-$index'),
        borderRadius: BorderRadius.circular(11),
        onTap: _phase == _GatePhase.wrongFeedback
            ? null
            : () {
                Feel.tick();
                setState(() => _selectedOptionIndex = index);
              },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: border, width: selected ? 1.4 : 1.0),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  _optionLetter(index),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: badgeFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.inkPrimary,
                      height: 1.4,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEssayBody(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
    bool narrow,
  ) {
    final hasTypedPoints = _inputController.text.trim().isNotEmpty;
    final refText = (widget.task.referencePoints?.trim().isNotEmpty ?? false)
        ? widget.task.referencePoints!.trim()
        : (widget.task.expectedAnswer?.trim().isNotEmpty ?? false)
        ? widget.task.expectedAnswer!.trim()
        : '请对照原页讲义或老师板书核对是否涵盖全部核心步骤与条件。';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _essayUnlocked ? '你刚才闭卷写下的要点' : '先闭卷写下关键要点，再解锁对照原页要点',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (!_essayUnlocked) ...[
              const SizedBox(width: 8),
              EduDictationMicButton(
                controller: _inputController,
                scopeKey: (widget.task.originalKey, widget.task.variantKey, widget.task.stem),
                compact: true,
                iconColor: palette.inkSecondary,
                activeColor: palette.accent,
                surfaceColor: palette.stageBg,
                borderColor: palette.frameBorder,
                onTextChanged: (_) => setState(() {}),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('edu-closed-book-essay-input'),
          controller: _inputController,
          focusNode: _inputFocusNode,
          readOnly: _essayUnlocked,
          minLines: 3,
          maxLines: 5,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: _essayUnlocked ? palette.inkSecondary : palette.inkPrimary,
            height: 1.45,
          ),
          cursorColor: palette.accent,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: palette.stageBg,
            hintText: '写下你的解题思路、核心公式或得分要点…',
            hintStyle: theme.textTheme.bodySmall?.copyWith(color: palette.inkMuted),
            contentPadding: const EdgeInsets.all(12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.frameBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.frameBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide: BorderSide(color: palette.accent, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (!_essayUnlocked) ...[
          if (!hasTypedPoints)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '写下至少 1 条关键思路后即可解锁「对照原页要点」',
                style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
              ),
            ),
          _buildActionRow(
            theme: theme,
            palette: palette,
            primaryLabel: '对照原页要点',
            primaryIcon: AppIcons.preview,
            primaryKey: const ValueKey('edu-closed-book-unlock-points'),
            onPrimary: hasTypedPoints ? _unlockEssayReference : null,
          ),
        ] else ...[
          Container(
            key: const ValueKey('edu-closed-book-reference-points'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.pillBg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: palette.pillBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.document, size: 14, color: palette.inkSecondary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '原页要点参考',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.inkPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  refText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkPrimary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '诚实自评（主观题仅记录自评结果，不自动计入「独立过」）',
            style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
          ),
          const SizedBox(height: 8),
          _buildStrictTwoButtonSelfCheck(theme, palette, tokens, narrow),
        ],
      ],
    );
  }

  Widget _buildUnverifiableSelfCheck(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
    bool narrow,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: tokens.warnBg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: tokens.warnBorder),
        ),
        child: Text(
          '本题暂时无法自动判分，请核对原页后自评。自评不会计入「独立过」。',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.warnFg, height: 1.45),
        ),
      ),
      const SizedBox(height: 10),
      _buildStrictTwoButtonSelfCheck(theme, palette, tokens, narrow),
    ],
  );

  Widget _buildStrictTwoButtonSelfCheck(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
    bool narrow,
  ) {
    final completeBtn = OutlinedButton.icon(
      key: const ValueKey('edu-closed-book-self-complete'),
      onPressed: () => _completeSelfCheck(complete: true),
      style: OutlinedButton.styleFrom(
        backgroundColor: palette.secondaryBtnBg,
        foregroundColor: palette.inkPrimary,
        side: BorderSide(color: palette.accent.withValues(alpha: 0.65)),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
      ),
      icon: Icon(AppIcons.done, size: 15, color: palette.accent),
      label: const Text('写全了（自评）'),
    );

    final missingBtn = OutlinedButton.icon(
      key: const ValueKey('edu-closed-book-self-missing'),
      onPressed: () => _completeSelfCheck(complete: false),
      style: OutlinedButton.styleFrom(
        backgroundColor: tokens.errBg,
        foregroundColor: tokens.errFg,
        side: BorderSide(color: tokens.errBorder),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
      ),
      icon: Icon(AppIcons.warning, size: 15, color: tokens.errFg),
      label: const Text('有漏点'),
    );

    if (narrow) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [completeBtn, missingBtn],
      );
    }

    return Row(
      children: [
        Expanded(child: completeBtn),
        const SizedBox(width: 10),
        Expanded(child: missingBtn),
      ],
    );
  }

  Widget _buildWrongDiagnosticCard(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
  ) => Container(
    key: const ValueKey('edu-closed-book-wrong-card'),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: tokens.errBg,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: tokens.errBorder),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(AppIcons.warning, size: 16, color: tokens.errFg),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _lastAttemptOverconfidentMiss ? '有把握却答错 · 优先复盘这一步' : '答案还不一致 · 先标一下卡点',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: tokens.errFg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _lastAttemptOverconfidentMiss
                        ? '最容易在考场丢分的正是「以为会了」的步骤，选出卡点后回看刚才讲解或再试一次。'
                        : '先记录错因，方便复盘单定位；你可以直接重试或回看刚才讲解。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final tag in widget.mistakeTags)
              _SelectablePill(
                key: ValueKey('edu-closed-book-mistake-$tag'),
                label: tag,
                selected: _selectedMistakeTag == tag,
                palette: palette,
                onTap: () {
                  Feel.tick();
                  setState(() => _selectedMistakeTag = _selectedMistakeTag == tag ? null : tag);
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const ValueKey('edu-closed-book-review-lecture'),
              onPressed: _handleReviewLecture,
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              icon: const Icon(AppIcons.skill, size: 15),
              label: const Text('回看刚才讲解'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('edu-closed-book-retry'),
              onPressed: _handleRetry,
              style: OutlinedButton.styleFrom(
                backgroundColor: palette.stageBg,
                foregroundColor: palette.inkPrimary,
                side: BorderSide(color: palette.secondaryBtnBorder),
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              icon: Icon(AppIcons.retry, size: 14, color: palette.inkSecondary),
              label: const Text('重试'),
            ),
            if (!_showHint && (!_peekedHint || _effectiveHint != null))
              TextButton.icon(
                key: const ValueKey('edu-closed-book-peek-hint'),
                onPressed: _handlePeekHint,
                style: TextButton.styleFrom(
                  foregroundColor: palette.inkSecondary,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                icon: const Icon(AppIcons.tip, size: 14),
                label: const Text('看一步提示（不算独立过）'),
              ),
            if (!_peekedBoard && widget.onPeekBoard != null && widget.boardPreview == null)
              TextButton.icon(
                key: const ValueKey('edu-closed-book-peek-board'),
                onPressed: _peekRequest != null ? null : _handleStandalonePeekBoard,
                style: TextButton.styleFrom(
                  foregroundColor: palette.inkSecondary,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                icon: const Icon(AppIcons.showSecret, size: 14),
                label: const Text('看一眼白板（将记入辅助）'),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _buildActionRow({
    required ThemeData theme,
    required EduBoardTilePalette palette,
    required String primaryLabel,
    required Key primaryKey,
    required VoidCallback? onPrimary,
    IconData primaryIcon = AppIcons.done,
  }) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      FilledButton.icon(
        key: primaryKey,
        onPressed: onPrimary,
        style: FilledButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          disabledBackgroundColor: palette.pillBg,
          disabledForegroundColor: palette.inkMuted,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        icon: Icon(primaryIcon, size: 15),
        label: Text(primaryLabel),
      ),
      if (!_showHint && (!_peekedHint || _effectiveHint != null))
        OutlinedButton.icon(
          key: const ValueKey('edu-closed-book-peek-hint'),
          onPressed: _handlePeekHint,
          style: OutlinedButton.styleFrom(
            backgroundColor: palette.secondaryBtnBg,
            foregroundColor: palette.inkSecondary,
            side: BorderSide(color: palette.secondaryBtnBorder),
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          icon: Icon(AppIcons.tip, size: 14, color: palette.inkSecondary),
          label: const Text('看一步提示（不算独立过）'),
        ),
      if (!_peekedBoard && widget.onPeekBoard != null && widget.boardPreview == null)
        OutlinedButton.icon(
          key: const ValueKey('edu-closed-book-peek-board'),
          onPressed: _peekRequest != null ? null : _handleStandalonePeekBoard,
          style: OutlinedButton.styleFrom(
            backgroundColor: palette.secondaryBtnBg,
            foregroundColor: palette.inkSecondary,
            side: BorderSide(color: palette.secondaryBtnBorder),
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          icon: Icon(AppIcons.showSecret, size: 14, color: palette.inkSecondary),
          label: const Text('看一眼白板（将记入辅助）'),
        ),
      TextButton(
        key: const ValueKey('edu-closed-book-skip'),
        onPressed: _handleSkip,
        style: TextButton.styleFrom(
          foregroundColor: palette.inkMuted,
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        child: const Text('先跳过'),
      ),
    ],
  );

  Widget _buildCompletedBanner(
    ThemeData theme,
    EduBoardTilePalette palette,
    _GateSemanticColors tokens,
  ) {
    if (_saving case final save?) {
      return FutureBuilder<String?>(
        future: save,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Text('正在保存学习记录…');
          }
          final message = snapshot.hasError ? '学习记录未保存，请稍后重试。' : snapshot.data;
          if (message != null) {
            return Text(message, key: const ValueKey('edu-closed-book-save-error'));
          }
          return _completedContent(theme, palette, tokens);
        },
      );
    }
    return _completedContent(theme, palette, tokens);
  }

  Widget _completedContent(ThemeData theme, EduBoardTilePalette palette, _GateSemanticColors tokens) {
    final outcome = _completedOutcome ?? EduGateOutcome.needsReview;
    final (
      Color bg,
      Color border,
      Color fg,
      IconData icon,
      String title,
      String subtitle,
    ) = switch (outcome) {
      EduGateOutcome.independentPass => (
        tokens.passBg,
        tokens.passBorder,
        tokens.passFg,
        AppIcons.success,
        '✓ 独立过 · 已加入明日复测',
        _confident == false
            ? '不看提示答对了这道变式（你标了「不太确定」，明天再测一次确认）。'
            : '不看提示独立做对了这道变式题。',
      ),
      EduGateOutcome.peekedHint => (
        tokens.warnBg,
        tokens.warnBorder,
        tokens.warnFg,
        AppIcons.tip,
        _peekedBoard ? '已看白板 · 本题记为带提示过' : '看过提示 · 不算独立过',
        '试错多次或看过提示，本题不算独立过，请换一道新变式再测',
      ),
      EduGateOutcome.selfChecked => (
        palette.accentSoft,
        palette.accent.withValues(alpha: palette.isDark ? 0.45 : 0.30),
        palette.accent,
        AppIcons.completed,
        '已自评写全',
        '已核对完成（自评不算独立过），后续可继续复习。',
      ),
      EduGateOutcome.needsReview => (
        _cappedRetryPass ? tokens.warnBg : tokens.errBg,
        _cappedRetryPass ? tokens.warnBorder : tokens.errBorder,
        _cappedRetryPass ? tokens.warnFg : tokens.errFg,
        _cappedRetryPass ? AppIcons.tip : AppIcons.warning,
        _cappedRetryPass ? '试错后答对 · 不算独立过' : '已加入待复盘清单',
        _cappedRetryPass
            ? '试错多次或看过提示，本题不算独立过，请换一道新变式再测'
            : '回顾关键步骤后，换一道新题闭卷再测一次。',
      ),
      EduGateOutcome.skipped => (
        palette.pillBg,
        palette.pillBorder,
        palette.inkSecondary,
        AppIcons.stepSkipped,
        '已跳过本题',
        '可随时回到原题或稍后继续闭卷复测。',
      ),
    };

    return Container(
      key: ValueKey('edu-closed-book-banner-${outcome.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 17, color: fg),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.inkSecondary,
                        height: 1.42,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (widget.onClose != null ||
              (outcome == EduGateOutcome.needsReview && widget.onReviewLecture != null) ||
              widget.onOpenCheatSheet != null ||
              widget.cheatSheetEntries.isNotEmpty ||
              widget.onOpenFeynman != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.onClose case final onClose?)
                  FilledButton.icon(
                    key: const ValueKey('edu-closed-book-done-close'),
                    onPressed: () {
                      Feel.tick();
                      onClose();
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    icon: const Icon(AppIcons.done, size: 15),
                    label: const Text('完成 · 回到白板'),
                  ),
                if (outcome == EduGateOutcome.needsReview && widget.onReviewLecture != null)
                  OutlinedButton.icon(
                    onPressed: widget.onReviewLecture,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: palette.stageBg,
                      foregroundColor: palette.inkPrimary,
                      side: BorderSide(color: palette.secondaryBtnBorder),
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    icon: Icon(AppIcons.skill, size: 14, color: palette.inkSecondary),
                    label: const Text('回看刚才讲解'),
                  ),
                if (widget.onOpenCheatSheet != null || widget.cheatSheetEntries.isNotEmpty)
                  OutlinedButton.icon(
                    key: const ValueKey('edu-closed-book-open-cheatsheet'),
                    onPressed: () {
                      if (!_isCurrent) return;
                      Feel.tick();
                      if (widget.onOpenCheatSheet != null) {
                        widget.onOpenCheatSheet!();
                      } else {
                        showEduCheatSheetSheet(
                          context,
                          entries: widget.cheatSheetEntries,
                          options: widget.cheatSheetOptions,
                        );
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      backgroundColor: palette.stageBg,
                      foregroundColor: palette.inkPrimary,
                      side: BorderSide(color: palette.secondaryBtnBorder),
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    icon: Icon(AppIcons.shareFile, size: 14, color: palette.accent),
                    label: const Text('考前急救单'),
                  ),
                if (widget.onOpenFeynman case final onOpenFeynman?)
                  OutlinedButton.icon(
                    key: const ValueKey('edu-closed-book-open-feynman'),
                    onPressed: () {
                      if (!_isCurrent) return;
                      Feel.tick();
                      onOpenFeynman();
                    },
                    style: OutlinedButton.styleFrom(
                      backgroundColor: palette.stageBg,
                      foregroundColor: palette.inkPrimary,
                      side: BorderSide(color: palette.secondaryBtnBorder),
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    icon: Icon(AppIcons.school, size: 14, color: palette.accent),
                    label: const Text('换你当老师 · 闭卷复述'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SurfaceChipButton extends StatelessWidget {
  const _SurfaceChipButton({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
    this.monospace = false,
  });

  final String label;
  final EduBoardTilePalette palette;
  final VoidCallback onTap;
  final bool monospace;

  @override
  Widget build(BuildContext context) => Material(
    color: palette.pillBg,
    borderRadius: BorderRadius.circular(8),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: const BoxConstraints(minWidth: 34, minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.pillBorder),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: palette.inkPrimary,
            fontWeight: FontWeight.w600,
            fontFamily: monospace ? 'monospace' : null,
          ),
        ),
      ),
    ),
  );
}

class _SelectablePill extends StatelessWidget {
  const _SelectablePill({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EduBoardTilePalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? palette.accentSoft : palette.stageBg,
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? palette.accent : palette.pillBorder,
            width: selected ? 1.25 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              Icon(AppIcons.done, size: 12, color: palette.onAccentSoft),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: selected ? palette.onAccentSoft : palette.inkSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

@immutable
final class _GateSemanticColors {
  const _GateSemanticColors({
    required this.passBg,
    required this.passBorder,
    required this.passFg,
    required this.warnBg,
    required this.warnBorder,
    required this.warnFg,
    required this.errBg,
    required this.errBorder,
    required this.errFg,
  });

  final Color passBg;
  final Color passBorder;
  final Color passFg;
  final Color warnBg;
  final Color warnBorder;
  final Color warnFg;
  final Color errBg;
  final Color errBorder;
  final Color errFg;

  static _GateSemanticColors of(EduBoardTilePalette palette) => palette.isDark
      ? const _GateSemanticColors(
          passBg: Color(0xFF1A3A2E),
          passBorder: Color(0xFF346E57),
          passFg: Color(0xFF8BE4B2),
          warnBg: Color(0xFF342B18),
          warnBorder: Color(0xFF6B572D),
          warnFg: Color(0xFFF3CE7B),
          errBg: Color(0xFF382020),
          errBorder: Color(0xFF703F3F),
          errFg: Color(0xFFF6A199),
        )
      : const _GateSemanticColors(
          passBg: Color(0xFFEDF8F2),
          passBorder: Color(0xFFB3DEC5),
          passFg: Color(0xFF176B45),
          warnBg: Color(0xFFFDF6E7),
          warnBorder: Color(0xFFE7CE9C),
          warnFg: Color(0xFF945E0F),
          errBg: Color(0xFFFDF1EF),
          errBorder: Color(0xFFE8BCB6),
          errFg: Color(0xFFB23830),
        );
}
