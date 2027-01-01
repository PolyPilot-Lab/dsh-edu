// Pure data model and parser for DSH-EDU infinite whiteboard blocks (```dsh-board).
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'edu_board_cue.dart';
import 'edu_board_fences.dart';
import 'edu_board_patch.dart' show EduBoardBranchLink;
import 'edu_lab_calculus_spec.dart' hide EduMathExpr;
import 'edu_lab_humanities_spec.dart';
import 'edu_lab_prob_matrix_spec.dart';

/// Pedagogical role of one card on the infinite whiteboard.
enum EduStepKind {
  problem,
  concept,
  hint,
  derivation,
  result,
  check,
  note;

  static EduStepKind parse(Object? raw) {
    if (raw is! String) return EduStepKind.derivation;
    return switch (raw.trim().toLowerCase()) {
      'problem' || 'question' || 'exam' => EduStepKind.problem,
      'concept' || 'idea' || 'def' || 'definition' => EduStepKind.concept,
      'hint' || 'clue' => EduStepKind.hint,
      'result' || 'answer' || 'summary' => EduStepKind.result,
      'check' || 'quiz' || 'practice' => EduStepKind.check,
      'note' || 'warning' || 'pitfall' => EduStepKind.note,
      _ => EduStepKind.derivation,
    };
  }

  String get label => switch (this) {
    EduStepKind.problem => '原题',
    EduStepKind.concept => '直觉',
    EduStepKind.hint => '提示',
    EduStepKind.derivation => '推导',
    EduStepKind.result => '结论',
    EduStepKind.check => '自检',
    EduStepKind.note => '易错点',
  };

  /// Revealing a hint or answer step counts as assisted under DSH-EDU guardrails.
  bool get isAssistedReveal => this == EduStepKind.hint || this == EduStepKind.result;
}

/// Interactive/movable lab specs natively rendered on the infinite whiteboard.
sealed class EduLabSpec {
  const EduLabSpec();

  String get typeLabel;

  static EduLabSpec? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final type = (map['type'] as String? ?? '').trim().toLowerCase();
    return switch (type) {
      'tangent' => EduLabTangent.tryParse(map),
      'integral' => EduLabIntegral.tryParse(map),
      'vector_plane' || 'plane' || 'vectors' => EduLabVectorPlane.tryParse(map),
      'expr_calculus' || 'taylor' || 'calculus' => EduLabExprCalculus.tryParse(map),
      'signal_wave' || 'fourier' || 'sampling' || 'convolution' => EduLabSignalWave.tryParse(map),
      'gaussian' => _hasMatrixPayload(map)
          ? EduLabMatrixSteps.tryParse(map)
          : EduLabProbability.tryParse(map),
      'probability_area' ||
      'bayes' ||
      'distribution' ||
      'probability' ||
      'conditional_probability' ||
      'normal' ||
      'binomial' ||
      'poisson' => EduLabProbability.tryParse(map),
      'matrix_steps' || 'matrix' || 'gauss' || 'rref' => EduLabMatrixSteps.tryParse(map),
      'concept_map' || 'graph' || 'timeline' => EduLabConceptMap.tryParse(map),
      'cloze_recall' || 'cloze' || 'recall' => EduLabClozeRecall.tryParse(map),
      _ => null,
    };
  }

  static bool _hasMatrixPayload(Map<String, Object?> map) =>
      map['matrix'] is List || map['rows'] is List || map['entries'] is List || map['data'] is List;
}

/// Draggable tangent-line lab for y = c * x^p at x = at.
final class EduLabTangent extends EduLabSpec {
  const EduLabTangent({
    required this.coefficient,
    required this.power,
    required this.at,
    this.label,
  });

  final double coefficient;
  final int power;
  final double at;
  final String? label;

  @override
  String get typeLabel => '切线可动实验';

  double evalY(double x) => coefficient * math.pow(x, power).toDouble();

  double evalSlope(double x) => coefficient * power * math.pow(x, power - 1).toDouble();

  double get rangeRadius => math.max(2.5, (at.abs() * 1.4).ceilToDouble()).clamp(2.5, 10.0);

  static EduLabTangent? tryParse(Map<String, Object?> map) {
    final c = _num(map['coefficient'] ?? map['c'], fallback: 1);
    final p = (_num(map['power'] ?? map['p'], fallback: 2)).round().clamp(2, 6);
    final at = _num(map['at'] ?? map['x0'] ?? map['x'], fallback: 1).clamp(-9.0, 9.0);
    if (c == 0 || c.abs() > 99) return null;
    return EduLabTangent(
      coefficient: c,
      power: p,
      at: at,
      label: _str(map['label']),
    );
  }
}

/// Midpoint Riemann-sum integral lab for ∫[lower, upper] c * x^p dx.
final class EduLabIntegral extends EduLabSpec {
  const EduLabIntegral({
    required this.coefficient,
    required this.power,
    required this.lower,
    required this.upper,
    this.initialDivisions = 8,
    this.label,
  });

  final double coefficient;
  final int power;
  final double lower;
  final double upper;
  final int initialDivisions;
  final String? label;

  @override
  String get typeLabel => '定积分逼近实验';

  double evalY(double x) => coefficient * math.pow(x, power).toDouble();

  double exactIntegral() {
    final np = power + 1;
    return coefficient * (math.pow(upper, np).toDouble() - math.pow(lower, np).toDouble()) / np;
  }

  double midpointEstimate(int divisions) {
    final n = divisions.clamp(1, 32);
    final dx = (upper - lower) / n;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += evalY(lower + (i + 0.5) * dx) * dx;
    }
    return sum;
  }

  static EduLabIntegral? tryParse(Map<String, Object?> map) {
    final c = _num(map['coefficient'] ?? map['c'], fallback: 1);
    final p = (_num(map['power'] ?? map['p'], fallback: 2)).round().clamp(1, 6);
    final a = _num(map['lower'] ?? map['a'], fallback: 0).clamp(-9.0, 9.0);
    final b = _num(map['upper'] ?? map['b'], fallback: 2).clamp(-9.0, 9.0);
    if (c == 0 || c.abs() > 99 || (b - a).abs() < 1e-6) return null;
    final n = (_num(map['divisions'] ?? map['n'], fallback: 8)).round().clamp(1, 32);
    return EduLabIntegral(
      coefficient: c,
      power: p,
      lower: a,
      upper: b,
      initialDivisions: n,
      label: _str(map['label']),
    );
  }
}

/// One vector arrow on [EduLabVectorPlane].
final class EduPlaneVector {
  const EduPlaneVector({
    required this.name,
    required this.x,
    required this.y,
    this.draggable = true,
    this.label,
  });

  final String name;
  final double x;
  final double y;
  final bool draggable;
  final String? label;

  EduPlaneVector copyWith({double? x, double? y}) => EduPlaneVector(
    name: name,
    x: x ?? this.x,
    y: y ?? this.y,
    draggable: draggable,
    label: label,
  );
}

/// Linear combination term (`by * of`).
final class EduVectorComboTerm {
  const EduVectorComboTerm({required this.of, required this.by});

  final String of;
  final double by;
}

/// Interactive 2D vector & linear-transformation plane (inspired by Grind's plane view).
final class EduLabVectorPlane extends EduLabSpec {
  const EduLabVectorPlane({
    required this.vectors,
    this.combo = const [],
    this.comboLabel,
    this.matrix,
    this.showUnitSquare = false,
    this.label,
  });

  final List<EduPlaneVector> vectors;
  final List<EduVectorComboTerm> combo;
  final String? comboLabel;

  /// Optional 2x2 matrix `[a, b, c, d]` mapping `(x, y) -> (a*x + b*y, c*x + d*y)`.
  final List<double>? matrix;
  final bool showUnitSquare;
  final String? label;

  @override
  String get typeLabel => '向量与变换平面';

  double? get determinant {
    final m = matrix;
    if (m == null || m.length != 4) return null;
    return m[0] * m[3] - m[1] * m[2];
  }

  static EduLabVectorPlane? tryParse(Map<String, Object?> map) {
    final rawVecs = map['vectors'] ?? map['arrows'];
    final vectors = <EduPlaneVector>[];
    if (rawVecs is List) {
      for (final (i, item) in rawVecs.take(6).indexed) {
        if (item is! Map) continue;
        final m = Map<String, Object?>.from(item);
        final name = _str(m['name']) ?? 'v${i + 1}';
        final x = _num(m['x'], fallback: 1).clamp(-10.0, 10.0);
        final y = _num(m['y'], fallback: 1).clamp(-10.0, 10.0);
        vectors.add(
          EduPlaneVector(
            name: name,
            x: x,
            y: y,
            draggable: m['draggable'] != false,
            label: _str(m['label']),
          ),
        );
      }
    }
    List<double>? matrix;
    final rawMatrix = map['matrix'];
    if (rawMatrix is List && rawMatrix.length == 4 && rawMatrix.every((e) => e is num && e.isFinite)) {
      matrix = [for (final n in rawMatrix) (n as num).toDouble().clamp(-6.0, 6.0)];
    }
    if (vectors.isEmpty && matrix == null) return null;
    final combo = <EduVectorComboTerm>[];
    final rawCombo = map['combo'];
    if (rawCombo is List) {
      for (final item in rawCombo.take(3)) {
        if (item is! Map) continue;
        final m = Map<String, Object?>.from(item);
        final of = _str(m['of']);
        if (of == null) continue;
        combo.add(EduVectorComboTerm(of: of, by: _num(m['by'], fallback: 1).clamp(-4.0, 4.0)));
      }
    }
    return EduLabVectorPlane(
      vectors: List.unmodifiable(vectors),
      combo: List.unmodifiable(combo),
      comboLabel: _str(map['comboLabel']),
      matrix: matrix == null ? null : List.unmodifiable(matrix),
      showUnitSquare: map['square'] == true || map['showUnitSquare'] == true || matrix != null,
      label: _str(map['label']),
    );
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabExprCalculusSpec].
final class EduLabExprCalculus extends EduLabSpec {
  const EduLabExprCalculus(this.spec);

  final EduLabExprCalculusSpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabExprCalculus? tryParse(Map<String, Object?> map) {
    final parsed = EduLabExprCalculusSpec.tryParse(map);
    return parsed == null ? null : EduLabExprCalculus(parsed);
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabSignalWaveSpec].
final class EduLabSignalWave extends EduLabSpec {
  const EduLabSignalWave(this.spec);

  final EduLabSignalWaveSpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabSignalWave? tryParse(Map<String, Object?> map) {
    final parsed = EduLabSignalWaveSpec.tryParse(map);
    return parsed == null ? null : EduLabSignalWave(parsed);
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabProbabilitySpec].
final class EduLabProbability extends EduLabSpec {
  const EduLabProbability(this.spec);

  final EduLabProbabilitySpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabProbability? tryParse(Map<String, Object?> map) {
    final parsed = EduLabProbabilitySpec.tryParse(map);
    return parsed == null ? null : EduLabProbability(parsed);
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabMatrixStepsSpec].
final class EduLabMatrixSteps extends EduLabSpec {
  const EduLabMatrixSteps(this.spec);

  final EduLabMatrixStepsSpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabMatrixSteps? tryParse(Map<String, Object?> map) {
    final parsed = EduLabMatrixStepsSpec.tryParse(map);
    return parsed == null ? null : EduLabMatrixSteps(parsed);
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabConceptMapSpec].
final class EduLabConceptMap extends EduLabSpec {
  const EduLabConceptMap(this.spec);

  final EduLabConceptMapSpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabConceptMap? tryParse(Map<String, Object?> map) {
    final parsed = EduLabConceptMapSpec.tryParse(map);
    return parsed == null ? null : EduLabConceptMap(parsed);
  }
}

/// Thin [EduLabSpec] adapter wrapping [EduLabClozeRecallSpec].
final class EduLabClozeRecall extends EduLabSpec {
  const EduLabClozeRecall(this.spec);

  final EduLabClozeRecallSpec spec;

  @override
  String get typeLabel => spec.typeLabel;

  static EduLabClozeRecall? tryParse(Map<String, Object?> map) {
    final parsed = EduLabClozeRecallSpec.tryParse(map);
    return parsed == null ? null : EduLabClozeRecall(parsed);
  }
}

/// Verbatim source provenance attached to a whiteboard step (textbook, slide, or exam).
final class EduStepSourceRef {
  const EduStepSourceRef({
    required this.file,
    required this.page,
    this.quote,
    this.maskedAnswer,
  });

  final String file;
  final String page;
  final String? quote;
  final String? maskedAnswer;

  static EduStepSourceRef? tryParse(Object? raw) {
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      return EduStepSourceRef(file: trimmed, page: '原页');
    }
    if (raw is! Map) return null;
    final m = Map<String, Object?>.from(raw);
    final file = _str(m['file'] ?? m['fileName'] ?? m['file_name'] ?? m['source'] ?? m['book'] ?? m['doc']);
    final page = _str(m['page'] ?? m['pageLabel'] ?? m['page_label'] ?? m['p'] ?? m['location']) ?? '';
    final quote = _str(m['quote'] ?? m['excerpt'] ?? m['pageText'] ?? m['page_text'] ?? m['text'] ?? m['highlight']);
    final maskedAnswer = _str(m['maskedAnswer'] ?? m['masked_answer'] ?? m['answer'] ?? m['refAnswer']);
    if (file == null && page.isEmpty && quote == null) return null;
    return EduStepSourceRef(
      file: file ?? '课程资料',
      page: page.isEmpty ? '原页' : page,
      quote: quote,
      maskedAnswer: maskedAnswer,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduStepSourceRef &&
          file == other.file &&
          page == other.page &&
          quote == other.quote &&
          maskedAnswer == other.maskedAnswer;

  @override
  int get hashCode => Object.hash(file, page, quote, maskedAnswer);
}

/// Pure-Dart specification for a closed-book variant check attached to a whiteboard step.
final class EduStepClosedBookSpec {
  const EduStepClosedBookSpec({
    required this.variantKey,
    required this.stem,
    this.legacyVariantKey,
    this.kind = 'calculation',
    this.options = const [],
    this.correctOptionIndex,
    this.expectedAnswer,
    this.referencePoints,
    this.structureNote,
    this.hint,
  });

  /// Empty only while an anonymous patch draft has no parent document.
  final String variantKey;

  /// v2.1.0 generated this only in memory. Never encode it as a declared key.
  final String? legacyVariantKey;
  final String stem;
  final String kind;
  final List<String> options;
  final int? correctOptionIndex;
  final String? expectedAnswer;
  final String? referencePoints;
  final String? structureNote;
  final String? hint;

  /// A step ID is local to one drawing. Rebuilding the same quiz, shuffling
  /// its choices or editing its hints must not clear a previous exposure.
  String anonymousKeyFor(String originalKey) {
    String normalize(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final choices = kind == 'choice' ? (options.map(normalize).toList()..sort()) : const <String>[];
    final prompt = jsonEncode([normalize(stem), choices]);
    final digest = sha256.convert(utf8.encode(prompt)).toString().substring(0, 16);
    return '$originalKey·复测-$digest';
  }

  EduStepClosedBookSpec bindOriginal(String originalKey) {
    if (variantKey.isNotEmpty) return this;
    return EduStepClosedBookSpec(
      variantKey: anonymousKeyFor(originalKey),
      legacyVariantKey: legacyVariantKey,
      stem: stem,
      kind: kind,
      options: options,
      correctOptionIndex: correctOptionIndex,
      expectedAnswer: expectedAnswer,
      referencePoints: referencePoints,
      structureNote: structureNote,
      hint: hint,
    );
  }

  static EduStepClosedBookSpec? tryParse(Object? raw, {String? legacyFallbackKey}) {
    if (raw is! Map) return null;
    final m = Map<String, Object?>.from(raw);
    final stem = _str(m['stem'] ?? m['question'] ?? m['prompt'] ?? m['problem']);
    if (stem == null) return null;

    final rawOptions = m['options'] ?? m['choices'];
    final options = <String>[];
    if (rawOptions is List) {
      for (final item in rawOptions.take(6)) {
        if (item is String) {
          final label = _str(item);
          if (label != null) options.add(label);
        } else if (item is Map) {
          final om = Map<String, Object?>.from(item);
          final label = _str(om['label'] ?? om['text'] ?? om['title']);
          if (label != null) options.add(label);
        }
      }
    }

    final rawKind = _str(m['kind'] ?? m['type'])?.toLowerCase();
    final kind = switch (rawKind) {
      'choice' || 'mcq' || 'multiple_choice' => 'choice',
      'essay' || 'proof' || 'short_answer' || 'open' => 'essay',
      'calculation' || 'calc' || 'numeric' || 'blank' => 'calculation',
      _ => options.length >= 2 ? 'choice' : 'calculation',
    };

    int? correctOptionIndex;
    final rawCorrect =
        m['correctOptionIndex'] ?? m['correct_option_index'] ?? m['correctIndex'] ?? m['answerIndex'];
    if (rawCorrect is num && rawCorrect.isFinite) {
      final idx = rawCorrect.toInt();
      if (idx >= 0 && idx < options.length) correctOptionIndex = idx;
    } else if (rawCorrect is String) {
      final t = rawCorrect.trim();
      final idx = int.tryParse(t);
      if (idx != null && idx >= 0 && idx < options.length) {
        correctOptionIndex = idx;
      } else if (t.length == 1) {
        final letterIdx = t.toUpperCase().codeUnitAt(0) - 0x41;
        if (letterIdx >= 0 && letterIdx < options.length) correctOptionIndex = letterIdx;
      }
    }

    final declared = _str(m['variantKey'] ?? m['variant_key'] ?? m['key'] ?? m['id']);
    return EduStepClosedBookSpec(
      variantKey: declared ?? '',
      legacyVariantKey: declared == null ? legacyFallbackKey : null,
      stem: stem,
      kind: kind,
      options: List.unmodifiable(options),
      correctOptionIndex: correctOptionIndex,
      expectedAnswer: _str(m['expectedAnswer'] ?? m['expected_answer'] ?? m['answer']),
      referencePoints: _str(m['referencePoints'] ?? m['reference_points'] ?? m['rubric']),
      structureNote: _str(m['structureNote'] ?? m['structure_note'] ?? m['note']),
      hint: _str(m['hint'] ?? m['clue']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduStepClosedBookSpec) return false;
    if (variantKey != other.variantKey ||
        stem != other.stem ||
        kind != other.kind ||
        correctOptionIndex != other.correctOptionIndex ||
        expectedAnswer != other.expectedAnswer ||
        referencePoints != other.referencePoints ||
        structureNote != other.structureNote ||
        hint != other.hint ||
        options.length != other.options.length) {
      return false;
    }
    for (var i = 0; i < options.length; i++) {
      if (options[i] != other.options[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    variantKey,
    stem,
    kind,
    Object.hashAll(options),
    correctOptionIndex,
    expectedAnswer,
    referencePoints,
    structureNote,
    hint,
  );
}

/// One card on the infinite whiteboard.
final class EduBoardStep {
  const EduBoardStep({
    required this.id,
    required this.columnIndex,
    required this.order,
    required this.kind,
    required this.title,
    this.body = '',
    this.formula,
    this.why,
    this.tag,
    this.say,
    this.lab,
    this.uiJson,
    this.cues = const [],
    this.cuePhrases = const {},
    this.blockPhrases = const {},
    this.predict,
    this.sourceRef,
    this.closedBook,
    this.allowScratchpad = false,
  });

  final String id;
  final int columnIndex;

  /// Global 0-based teaching order across the entire board.
  final int order;
  final EduStepKind kind;
  final String title;
  final String body;
  final String? formula;
  final String? why;

  /// Optional right-aligned formula number such as `(1.1)`.
  final String? tag;

  /// Spoken narration for Edge TTS / system TTS.
  final String? say;

  /// Optional built-in draggable math/physics/humanities lab.
  final EduLabSpec? lab;

  /// Optional embedded `dsh-ui` v1/v2 JSON string (reuses DshUiCard: sliders, plots, charts, tables).
  final String? uiJson;

  /// Optional dynamic teacher annotations triggered when this step is focused/spoken.
  final List<EduBoardCue> cues;

  /// Optional `cue.id -> spoken phrase` alignment map extracted from cue `atPhrase` fields.
  final Map<String, String> cuePhrases;

  /// Optional `slot -> spoken phrase` beat anchors (`title`, `formula`, `body`, `why`, `lab`).
  final Map<String, String> blockPhrases;

  /// Optional "先猜后看" intuition check gating this step's formula/lab reveal.
  final EduPredictChallenge? predict;

  /// Optional verbatim source provenance (textbook/slide/exam page badge & viewer).
  final EduStepSourceRef? sourceRef;

  /// Optional closed-book variant verification task for honest mastery verification.
  final EduStepClosedBookSpec? closedBook;

  /// Whether to surface the collapsible inline student scratchpad on this step.
  final bool allowScratchpad;

  String get spokenText {
    final direct = say?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final parts = <String>[
      if (title.trim().isNotEmpty) title.trim(),
      if (body.trim().isNotEmpty) body.trim(),
      if (why != null && why!.trim().isNotEmpty) why!.trim(),
    ];
    return parts.join('。');
  }

  String quoteExcerpt() {
    final buf = StringBuffer('【白板第 ${order + 1} 步 · ${kind.label}】$title');
    if (formula != null && formula!.trim().isNotEmpty) {
      buf
        ..writeln()
        ..write('\$\$${formula!.trim()}\$\$');
    }
    if (body.trim().isNotEmpty) {
      buf
        ..writeln()
        ..write(body.trim());
    }
    return buf.toString();
  }
}

/// Logical column grouping (e.g. one problem or one derivation section).
final class EduBoardColumn {
  const EduBoardColumn({
    required this.id,
    required this.title,
    required this.steps,
  });

  final String id;
  final String title;
  final List<EduBoardStep> steps;
}

/// Parsed infinite whiteboard document.
final class EduBoardDoc {
  const EduBoardDoc({
    required this.id,
    this.legacyId,
    required this.title,
    this.subject,
    this.ledgerKey,
    this.revealStepByStep = true,
    required this.columns,
    required this.steps,
    this.branchLinks = const [],
    this.inkCardHeights = const {},
  });

  final String id;

  /// Previous message-based storage key, only for chat boards with no explicit ID.
  /// Never read from the wire or serialized as part of the board.
  final String? legacyId;
  final String title;
  final String? subject;
  final String? ledgerKey;
  final bool revealStepByStep;
  final List<EduBoardColumn> columns;

  /// All steps in teaching order (`0..steps.length-1`).
  final List<EduBoardStep> steps;

  /// Spatial side-branch connectors linking source steps to spawned columns.
  final List<EduBoardBranchLink> branchLinks;

  /// Local measurements saved with annotations, never supplied by a chat fence.
  final Map<String, double> inkCardHeights;

  /// Canonical study-ledger key shared across assist reveals, closed-book checks,
  /// and sprint records so all board guardrails target the exact same ledger item.
  String get effectiveLedgerKey => _originalKey(ledgerKey, subject, _str(title) ?? id);

  EduBoardDoc copyWith({
    String? id,
    String? title,
    String? subject,
    String? ledgerKey,
    bool? revealStepByStep,
    List<EduBoardColumn>? columns,
    List<EduBoardStep>? steps,
    List<EduBoardBranchLink>? branchLinks,
    Map<String, double>? inkCardHeights,
  }) => EduBoardDoc(
    id: id ?? this.id,
    legacyId: id == null ? legacyId : null,
    title: title ?? this.title,
    subject: subject ?? this.subject,
    ledgerKey: ledgerKey ?? this.ledgerKey,
    revealStepByStep: revealStepByStep ?? this.revealStepByStep,
    columns: columns ?? this.columns,
    steps: steps ?? this.steps,
    branchLinks: branchLinks ?? this.branchLinks,
    inkCardHeights: inkCardHeights ?? this.inkCardHeights,
  );

  int get labCount => steps.where((s) => s.lab != null || parseEduBoardUiJson(s.uiJson) != null).length;

  String get summaryLine =>
      '【无限白板】$title（${columns.length} 列 · ${steps.length} 步${labCount > 0 ? ' · $labCount 个可动组件' : ''}）';
}

/// Parses a ```` ```dsh-board ```` JSON block into [EduBoardDoc], or null if invalid.
EduBoardDoc? parseEduBoard(String source, {String? fallbackId, String? legacyFallbackId}) {
  final trimmed = source.trim();
  if (trimmed.isEmpty || trimmed.length > 64 * 1024) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  return parseEduBoardMap(
    Map<String, Object?>.from(decoded),
    fallbackId: fallbackId,
    legacyFallbackId: legacyFallbackId,
  );
}

String _originalKey(String? ledgerKey, String? subject, String title) =>
    _str(ledgerKey) ?? '${_str(subject) ?? '未分科'}/$title';

/// Streams supply complete step maps. Archives may combine several bounded
/// messages and patches, so only wire inputs use the single-message limits.
EduBoardDoc? parseEduBoardMap(
  Map<String, Object?> map, {
  String? fallbackId,
  String? legacyFallbackId,
  bool archived = false,
}) {
  final title = _str(map['title']) ?? '互动白板';
  final subject = _str(map['subject']);
  final ledgerKey = _str(map['ledgerKey'] ?? map['key']);
  final originalKey = _originalKey(ledgerKey, subject, title);
  final reveal = (_str(map['reveal']) ?? 'step').toLowerCase() != 'all';

  final rawColumns = map['columns'];
  final columns = <EduBoardColumn>[];
  final allSteps = <EduBoardStep>[];
  final seenStepIds = <String>{};

  String uniqueStepId(String? rawId, String colId, int indexInCol) {
    var candidate = rawId ?? '${colId}_s${indexInCol + 1}';
    if (!seenStepIds.add(candidate)) {
      candidate = '${colId}_$candidate';
      var suffix = 2;
      while (!seenStepIds.add(candidate)) {
        candidate = '${colId}_s${allSteps.length + 1}_${suffix++}';
      }
    }
    return candidate;
  }

  void parseStepList(List<Object?> rawList, int colIdx, String colId, String colTitle) {
    final colSteps = <EduBoardStep>[];
    for (final (i, item) in (archived ? rawList : rawList.take(24)).indexed) {
      if (item is! Map) continue;
      final m = Map<String, Object?>.from(item);
      final stepTitle = _str(m['title']) ?? '第 ${allSteps.length + 1} 步';
      final body = _str(m['body'] ?? m['text']) ?? '';
      final formula = _str(m['formula'] ?? m['latex']);
      final why = _str(m['why']);
      final tag = _str(m['tag']);
      final say = _str(m['say'] ?? m['narration']);
      final lab = EduLabSpec.tryParse(m['lab']);
      final predict = EduPredictChallenge.tryParse(m['predict'] ?? m['predictChallenge']);
      final sourceRef = EduStepSourceRef.tryParse(m['sourceRef'] ?? m['source_ref'] ?? m['source']);
      final uiJson = parseEduBoardUiJson(m['ui'] ?? m['uiJson']);
      final stepId = uniqueStepId(_str(m['id']), colId, i);
      final closedBook = EduStepClosedBookSpec.tryParse(
        m['closedBook'] ?? m['closed_book'] ?? m['retest'],
        legacyFallbackKey: '${stepId}_retest',
      )?.bindOriginal(originalKey);
      if (body.isEmpty && formula == null && lab == null && uiJson == null && closedBook == null) continue;
      final rawCues = m['cues'];
      final cuePhrases = <String, String>{};
      final stepCues = rawCues == null
          ? const <EduBoardCue>[]
          : _parseStepCuesWithPhrases(rawCues, stepId, cuePhrases, archived: archived);
      final blockPhrases = parseEduBoardBlockPhrases(
        m['blockPhrases'] ?? m['block_phrases'] ?? m['beats'],
      );
      final allowScratchpad =
          m['scratchpad'] == true || m['allowScratchpad'] == true || m['allow_scratchpad'] == true;
      final step = EduBoardStep(
        id: stepId,
        columnIndex: colIdx,
        order: allSteps.length,
        kind: EduStepKind.parse(m['kind']),
        title: stepTitle,
        body: body,
        formula: formula,
        why: why,
        tag: tag,
        say: say,
        lab: lab,
        uiJson: uiJson,
        cues: List.unmodifiable(stepCues),
        cuePhrases: cuePhrases.isEmpty ? const {} : Map.unmodifiable(cuePhrases),
        blockPhrases: blockPhrases.isEmpty ? const {} : Map.unmodifiable(blockPhrases),
        predict: predict,
        sourceRef: sourceRef,
        closedBook: closedBook,
        allowScratchpad: allowScratchpad,
      );
      colSteps.add(step);
      allSteps.add(step);
    }
    if (colSteps.isNotEmpty) {
      columns.add(EduBoardColumn(id: colId, title: colTitle, steps: List.unmodifiable(colSteps)));
    }
  }

  if (rawColumns is List && rawColumns.isNotEmpty) {
    for (final (cIdx, rawCol) in (archived ? rawColumns : rawColumns.take(12)).indexed) {
      if (rawCol is! Map) continue;
      final cm = Map<String, Object?>.from(rawCol);
      final rawSteps = cm['steps'] ?? cm['cards'];
      if (rawSteps is! List) continue;
      parseStepList(
        rawSteps,
        columns.length,
        _str(cm['id']) ?? 'c${cIdx + 1}',
        _str(cm['title']) ?? '第 ${cIdx + 1} 栏',
      );
    }
  } else if (map['steps'] is List) {
    parseStepList(map['steps']! as List<Object?>, 0, 'c1', title);
  }

  if (allSteps.isEmpty) return null;
  final branchLinks = _parseBranchLinks(map['branchLinks'] ?? map['branch_links'], archived: archived);
  final explicitId = _str(map['id']);
  return EduBoardDoc(
    id: explicitId ?? fallbackId ?? _stableId(title, allSteps.length),
    legacyId: explicitId == null ? legacyFallbackId : null,
    title: title,
    subject: subject,
    ledgerKey: ledgerKey,
    revealStepByStep: reveal,
    columns: List.unmodifiable(columns),
    steps: List.unmodifiable(allSteps),
    branchLinks: List.unmodifiable(branchLinks),
  );
}

List<EduBoardCue> _parseStepCuesWithPhrases(
  Object rawCues,
  String stepId,
  Map<String, String> cuePhrases, {
  required bool archived,
}) {
  final rawList = switch (rawCues) {
    final List list => list,
    final Map map when map['cues'] is List => map['cues']! as List,
    final Map map when map['actions'] is List => map['actions']! as List,
    final Map map => [map],
    _ => const <Object?>[],
  };
  final out = <EduBoardCue>[];
  for (final (i, item) in rawList.take(16).indexed) {
    if (item is! Map) continue;
    final m = Map<String, Object?>.from(item);
    final parsed = EduBoardCue.tryParseOne(m, fallbackId: 'step_${stepId}_$i');
    if (parsed == null) continue;
    // Encoding makes implicit step targets explicit. Rebuilding the ID from
    // that target would change the key used for cue timing and deduplication.
    final savedId = archived ? _str(m['cueId']) : null;
    final bound = EduBoardCue(
      id: savedId ?? parsed.id,
      kind: parsed.kind,
      stepId: parsed.stepId ?? stepId,
      stepOrder: parsed.stepOrder,
      target: parsed.target,
      note: parsed.note,
      color: parsed.color,
      reveal: parsed.reveal,
      until: parsed.until,
      leadMs: parsed.leadMs,
      word: savedId == null ? parsed.word : _str(m['word']),
      toStepId: parsed.toStepId,
      toTarget: parsed.toTarget,
    );
    out.add(bound);
    final phrase = _str(m['atPhrase'] ?? m['at_phrase'] ?? m['phrase']);
    if (phrase != null) {
      cuePhrases[bound.id] = phrase;
    }
  }
  return out;
}

List<EduBoardBranchLink> _parseBranchLinks(Object? raw, {required bool archived}) {
  if (raw is! List) return const [];
  final out = <EduBoardBranchLink>[];
  for (final item in archived ? raw : raw.take(24)) {
    if (item is! Map) continue;
    final m = Map<String, Object?>.from(item);
    final fromStepId = _str(m['fromStepId'] ?? m['from_step_id'] ?? m['from']);
    final toColumnId = _str(m['toColumnId'] ?? m['to_column_id'] ?? m['to']);
    if (fromStepId == null || toColumnId == null) continue;
    out.add(
      EduBoardBranchLink(
        fromStepId: fromStepId,
        toColumnId: toColumnId,
        label: _str(m['label'] ?? m['title']),
      ),
    );
  }
  return out;
}

/// Extract standard JSON cards, reserving the positions of streaming
/// fences as well so an anonymous card has the same ID in every view.
List<EduBoardDoc> extractEduBoardsFromMessage(String text, {String? fallbackId, String? legacyFallbackId}) {
  final boards = <EduBoardDoc>[];
  for (final (index, fence) in extractEduBoardFences(text).indexed) {
    if (!fence.isClosed || fence.isStreamHint) continue;
    final parsed = parseEduBoard(
      fence.payload,
      fallbackId: numberedEduBoardId(fallbackId, index),
      legacyFallbackId: numberedEduBoardId(legacyFallbackId, index),
    );
    if (parsed != null) boards.add(parsed);
  }
  return boards;
}

/// Voice corrections without an explicit ID keep the active document ID.
EduBoardDoc? extractLatestEduBoard(Iterable<String> messages, {String? fallbackId}) {
  EduBoardDoc? latest;
  for (final text in messages) {
    for (final fence in extractEduBoardFences(text)) {
      if (!fence.isClosed || fence.isStreamHint) continue;
      final parsed = parseEduBoard(fence.payload, fallbackId: fallbackId);
      if (parsed != null) latest = parsed;
    }
  }
  return latest;
}

/// Built-in interactive starter board so students can open and test the infinite
/// whiteboard (pan/zoom, movable labs, embedded dsh-ui plot, handwriting, lasso
/// ask-back, Edge TTS) straight from the header even in a fresh session.
EduBoardDoc eduSampleBoard({String id = 'edu-sample-board'}) {
  const s1 = EduBoardStep(
    id: 's1_tangent',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: '拖动切点，观察切线变化',
    body: r"求函数 $f(x) = x^2$ 在 $x_0 = 1$ 处的切线方程。直接在下方坐标系拖动红点，体会斜率 $f'(x_0)=2x_0$ 如何随切点变化。",
    formula: r"f(x) = x^2,\quad f'(1) = 2,\quad y = 2x - 1",
    why: '切点处的导数就是这条切线的斜率',
    tag: '(1.1)',
    say: '我们先看第一栏的切线实验。拖动图上的红色切点，观察切线斜率如何随 x 变化，并对照题设 x 等于 1 的切线。',
    lab: EduLabTangent(coefficient: 1, power: 2, at: 1, label: '拖动红点或滑块移动切点'),
    cues: [
      EduBoardCue(
        id: 'sample_s1_laser',
        kind: EduCueKind.laser,
        stepId: 's1_tangent',
        target: EduCueTarget.formula,
        color: 'red',
      ),
      EduBoardCue(
        id: 'sample_s1_circle',
        kind: EduCueKind.circle,
        stepId: 's1_tangent',
        target: EduCueTarget.formula,
        note: "先看切点斜率 f'(1)=2",
        color: 'red',
      ),
      EduBoardCue(
        id: 'sample_s1_arrow',
        kind: EduCueKind.arrow,
        stepId: 's1_tangent',
        target: EduCueTarget.formula,
        note: '拖动红点试试',
        color: 'amber',
      ),
    ],
  );
  const s2 = EduBoardStep(
    id: 's2_integral',
    columnIndex: 1,
    order: 1,
    kind: EduStepKind.concept,
    title: '细分矩形，逼近曲边面积',
    body: r'估算 $\int_0^2 3x^2\,dx$。拖动分段数滑块，比较各段中点矩形面积之和与精确积分值 $8$ 的差距。',
    formula: r'\int_0^2 3x^2\,dx = \left.x^3\right|_0^2 = 8',
    why: '定积分是曲边面积的极限值',
    tag: '(1.2)',
    say: '第二栏是定积分中点逼近实验。增加分段数时，矩形面积之和会迅速逼近精确值 8。',
    lab: EduLabIntegral(coefficient: 3, power: 2, lower: 0, upper: 2, initialDivisions: 6),
    cues: [
      EduBoardCue(
        id: 'sample_s2_laser',
        kind: EduCueKind.laser,
        stepId: 's2_integral',
        target: EduCueTarget.formula,
        color: 'red',
      ),
      EduBoardCue(
        id: 'sample_s2_underline',
        kind: EduCueKind.underline,
        stepId: 's2_integral',
        target: EduCueTarget.formula,
        note: 'n 越大越贴近面积',
        color: 'amber',
      ),
      EduBoardCue(
        id: 'sample_s2_circle',
        kind: EduCueKind.circle,
        stepId: 's2_integral',
        target: EduCueTarget.formula,
        color: 'red',
      ),
    ],
  );
  const s3 = EduBoardStep(
    id: 's3_vector',
    columnIndex: 2,
    order: 2,
    kind: EduStepKind.derivation,
    title: '拖拽箭头与线性变换面积',
    body: r'在坐标平面上**直接拖动向量终点**，并用下方滑块调节线性组合系数 $a\vec{u}+b\vec{v}$ 或观察矩阵变换对单位正方形面积 $\det(A)$ 的缩放。',
    formula: r'A = \begin{pmatrix}1.5 & 0.5\\ 0 & 1.2\end{pmatrix},\quad \det(A) = 1.8',
    why: '行列式是线性变换对面积的缩放倍数',
    tag: '(1.3)',
    say: '第三栏是向量与矩阵变换平面。你可以直接拖住箭头尖端改变向量，再拉动变换进度条观察网格变形和行列式面积。',
    lab: EduLabVectorPlane(
      vectors: [
        EduPlaneVector(name: 'u', x: 2, y: 1, label: 'u'),
        EduPlaneVector(name: 'v', x: 0.5, y: 2, label: 'v'),
      ],
      combo: [
        EduVectorComboTerm(of: 'u', by: 1),
        EduVectorComboTerm(of: 'v', by: 1),
      ],
      comboLabel: 'w',
      matrix: [1.5, 0.5, 0.0, 1.2],
      showUnitSquare: true,
    ),
    cues: [
      EduBoardCue(
        id: 'sample_s3_laser',
        kind: EduCueKind.laser,
        stepId: 's3_vector',
        target: EduCueTarget.formula,
        color: 'red',
      ),
      EduBoardCue(
        id: 'sample_s3_circle',
        kind: EduCueKind.circle,
        stepId: 's3_vector',
        target: EduCueTarget.formula,
        note: '行列式决定缩放比例',
        color: 'red',
      ),
    ],
  );
  const s4 = EduBoardStep(
    id: 's4_curve',
    columnIndex: 3,
    order: 3,
    kind: EduStepKind.check,
    title: '复用 dsh-ui 交互函数图',
    why: '拖动滑块实时观察振幅与频率对曲线的影响',
    tag: '(1.4)',
    body: r'任意白板步骤可直接嵌入 `dsh-ui` v2 交互卡，用滑块实时驱动函数曲线与全屏缩放。',
    say: '第四栏展示了直接复用的 dsh-ui 交互函数图，拖动频率或振幅滑块，下方正弦波会实时重绘。',
    uiJson:
        '{"v":2,"type":"stack","title":"阻尼正弦波参数实验","data":{"a":1.5,"w":2},"children":['
        '{"type":"slider","bind":"a","label":"振幅 A","min":0.5,"max":3,"step":0.1},'
        '{"type":"slider","bind":"w","label":"频率 ω","min":1,"max":5,"step":0.5},'
        '{"type":"plot","x":[-6,6],"fn":[{"name":"A·sin(ωx)","expr":"a * sin(w * x)"}]}]}',
    cues: [
      EduBoardCue(
        id: 'sample_s4_laser',
        kind: EduCueKind.laser,
        stepId: 's4_curve',
        target: EduCueTarget.lab,
        color: 'red',
      ),
      EduBoardCue(
        id: 'sample_s4_arrow',
        kind: EduCueKind.arrow,
        stepId: 's4_curve',
        target: EduCueTarget.lab,
        note: '拖参数 a 看开口变化',
        color: 'red',
      ),
    ],
  );
  return EduBoardDoc(
    id: id,
    title: '微积分与线性代数 · 可动白板示例',
    subject: '高数 / 线代',
    revealStepByStep: true,
    columns: const [
      EduBoardColumn(id: 'c1', title: '1. 导数与切线斜率', steps: [s1]),
      EduBoardColumn(id: 'c2', title: '2. 定积分中点逼近', steps: [s2]),
      EduBoardColumn(id: 'c3', title: '3. 向量组合与矩阵变换', steps: [s3]),
      EduBoardColumn(id: 'c4', title: '4. 交互函数曲线（dsh-ui）', steps: [s4]),
    ],
    steps: const [s1, s2, s3, s4],
  );
}

String? _normalizeBlockSlot(String? raw) {
  if (raw == null) return null;
  return switch (raw.trim().toLowerCase()) {
    'title' || 'heading' => 'title',
    'formula' || 'latex' || 'equation' || 'eq' => 'formula',
    'body' || 'text' || 'prose' => 'body',
    'why' || 'reason' || 'tip' => 'why',
    'lab' || 'ui' || 'interactive' || 'plot' || 'graph' => 'lab',
    _ => null,
  };
}

/// Parses optional `slot -> spoken phrase` beat anchors from a JSON map or list.
Map<String, String> parseEduBoardBlockPhrases(Object? raw) {
  final out = <String, String>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      final slot = _normalizeBlockSlot(_str(entry.key));
      final phrase = _str(entry.value);
      if (slot != null && phrase != null) out[slot] = phrase;
    }
  } else if (raw is List) {
    for (final item in raw.take(12)) {
      if (item is! Map) continue;
      final m = Map<String, Object?>.from(item);
      final slot = _normalizeBlockSlot(_str(m['slot'] ?? m['block'] ?? m['target'] ?? m['part']));
      final phrase = _str(m['phrase'] ?? m['atPhrase'] ?? m['at_phrase'] ?? m['word'] ?? m['text']);
      if (slot != null && phrase != null) out[slot] = phrase;
    }
  }
  return out;
}

String? _str(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  return s.isEmpty ? null : s;
}

double _num(Object? v, {required double fallback}) => v is num && v.isFinite ? v.toDouble() : fallback;

String _stableId(String title, int count) {
  var hash = 2166136261;
  for (final code in title.codeUnits) {
    hash ^= code;
    hash = (hash * 16777619) & 0x7FFFFFFF;
  }
  return 'board_${hash.toRadixString(36)}_$count';
}

/// Union of recognized root component types across `dsh-ui` v1, live v2,
/// plugin views, and the `genui` dialect (kept pure-Dart outside `lib/ui/`).
const _knownDshUiRootTypes = <String>{
  // v1 core
  'stack', 'row', 'text', 'metric', 'chart', 'compare', 'steps', 'callout', 'options', 'confirm',
  // plugin + live v2 chat catalog
  'list', 'keyValue', 'progress', 'table', 'actions', 'image',
  'textField', 'number', 'stepper', 'toggle', 'slider', 'select', 'segmented', 'chips', 'date', 'time', 'rating',
  'form', 'tabs', 'collapsible', 'accordion', 'carousel', 'timeline', 'grid', 'badge', 'tag',
  'avatar', 'codeBlock', 'divider', 'spacer', 'emptyState', 'gallery',
  'plot', 'quiz', 'timer', 'countdown', 'checklist',
  // genui dialect root types
  'col', 'card', 'arrow', 'hero', 'stat', 'keyvalue', 'image-group', 'audio', 'video',
  'file-tree', 'breadcrumb', 'diff', 'json', 'code', 'icon', 'blocks', 'echart', 'button',
  'input', 'checkbox', 'radio', 'switch', 'textarea', 'copy', 'link', 'submit', 'svg',
  'mermaid', 'diagram', 'scene3d', 'map',
};

bool _hasNonEmptyListOrItemWrapper(Object? raw) {
  if (raw is List) return raw.isNotEmpty;
  if (raw is Map && raw.length == 1 && raw.containsKey('item')) {
    return _hasNonEmptyListOrItemWrapper(raw['item']);
  }
  return false;
}

/// Validates and normalizes an embedded `dsh-ui` payload (`step.ui` / `step.uiJson`)
/// from either a decoded JSON [Map] or a JSON object [String].
///
/// Returns canonical JSON text when the root shape is structurally recognizable
/// by `dsh-ui` (v1, v2 live, or `genui` dialect), or `null` when invalid so
/// unrenderable payloads never inflate `labCount` or phantom beat slots.
String? parseEduBoardUiJson(Object? raw) {
  Map<Object?, Object?>? decoded;
  if (raw is Map) {
    decoded = raw;
  } else if (raw is String) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return null;
    try {
      final parsed = jsonDecode(trimmed);
      if (parsed is Map) decoded = parsed;
    } on FormatException {
      return null;
    }
  }
  if (decoded == null || decoded.isEmpty) return null;

  if (decoded['v'] == 2 && decoded.containsKey('data') && decoded['data'] != null && decoded['data'] is! Map) {
    return null;
  }

  final type = decoded['type'];
  if (type == null) {
    final isRootlessGenui = _hasNonEmptyListOrItemWrapper(decoded['items']);
    final isXmlListWrapper = decoded.length == 1 && _hasNonEmptyListOrItemWrapper(decoded['item']);
    if (!isRootlessGenui && !isXmlListWrapper) return null;
  } else if (type is! String || !_knownDshUiRootTypes.contains(type)) {
    return null;
  } else if (type == 'stack' || type == 'row') {
    final hasGenuiItems = type == 'row' && _hasNonEmptyListOrItemWrapper(decoded['items']);
    final hasChildren = _hasNonEmptyListOrItemWrapper(decoded['children']);
    if (!hasChildren && !hasGenuiItems) return null;
  }

  try {
    return jsonEncode(decoded);
  } catch (_) {
    return null;
  }
}
