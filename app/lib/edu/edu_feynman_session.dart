// Pure-Dart Feynman Reverse Teach-Back engine ("费曼反向讲题：换你当老师").
//
// Extracts blind teach-back checkpoints from [EduBoardDoc] (or standalone
// concepts), masks teacher explanations behind an explicit anti-self-deception
// peek guardrail, evaluates student prose offline across 3 mastery pillars,
// flags hand-waving / missing boundary conditions / formula-only copying, and
// generates targeted AI "curious student" follow-up challenge prompts.
//
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:convert';
import 'dart:math' as math;

import '../board/edu_board_model.dart';

/// Diagnostic failure modes detected locally during a Feynman teach-back pass.
enum EduFeynmanDiagnosticFlag {
  handWaving(label: '检测到跳步套话', shortLabel: '跳步套话', guidance: '删掉"显然/同理可得/直接套公式"等跳步措辞，补出背后的因果链条。'),
  missingConcept(label: '未识别出核心概念', shortLabel: '待核对概念', guidance: '请说明这段解释与题目核心概念的关系。'),
  missingBoundary(label: '遗漏前提或边界条件', shortLabel: '遗漏边界', guidance: '明确指出定义域、前提条件或临界情形，并说明破坏条件时会如何失效。'),
  conceptHint(label: '看过核心概念提示，这一步不算独立讲透', shortLabel: '看过概念提示', guidance: '请换一道同类题，独立解释核心概念。'),
  boundaryHint(label: '看过条件提示，这一步不算独立讲透', shortLabel: '看过条件提示', guidance: '请换一道同类题，独立说明成立条件。'),
  tooBrief(label: '阐述过于简略，缺少因果连接词', shortLabel: '阐述过简', guidance: '用"因为… / 本质上… / 所以…"把直觉和推导起承转合讲完整。'),
  copiedFormulaOnly(label: '只抄写了式子，未解释直觉或含义', shortLabel: '只抄式子', guidance: '把符号和公式翻译成自然语言，讲清每一项的物理或几何含义。'),
  peekedReference(label: '看过原板书，这一步不算独立讲透', shortLabel: '看过板书', guidance: '看过板书后本步得分受限且不算独立掌握，建议合上板书换个角度重讲。');

  const EduFeynmanDiagnosticFlag({required this.label, required this.shortLabel, required this.guidance});

  final String label;
  final String shortLabel;
  final String guidance;

  bool get isHint => this == boundaryHint || this == conceptHint;

  static EduFeynmanDiagnosticFlag? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// Overall mastery classification for a Feynman teach-back session report.
enum EduFeynmanMasteryTier {
  independentMaster('独立讲透'),
  needsRigor('需补强 · 请核对各关诊断'),
  assistedOnly('已获帮助 · 需独立重讲'),
  inProgress('讲题进行中');

  const EduFeynmanMasteryTier(this.label);

  final String label;

  static EduFeynmanMasteryTier parse(Object? raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) return value;
      }
    }
    return EduFeynmanMasteryTier.inProgress;
  }
}

/// One blind teach-back checkpoint extracted from an [EduBoardStep] or
/// standalone concept.
final class EduFeynmanCheckpoint {
  const EduFeynmanCheckpoint({
    required this.stepId,
    required this.title,
    required this.promptQuestion,
    this.stepKind = EduStepKind.derivation,
    this.keyConcepts = const [],
    this.boundaryTraps = const [],
    this.hiddenReference = '',
    this.referenceFormula,
  });

  final String stepId;
  final String title;
  final EduStepKind stepKind;
  final String promptQuestion;

  /// Extracted technical terms, key noun phrases, and conceptual anchors.
  final List<String> keyConcepts;

  /// Extracted domain / edge / theorem precondition traps that must not be skipped.
  final List<String> boundaryTraps;

  /// Teacher explanation kept masked until the student explicitly peeks.
  final String hiddenReference;

  /// Optional raw formula from the teacher step (used for copy-only detection).
  final String? referenceFormula;

  /// Any extracted mathematical/logical boundary condition is treated as critical.
  bool get hasCriticalBoundary => boundaryTraps.isNotEmpty;

  /// Extracts a checkpoint directly from an [EduBoardStep].
  factory EduFeynmanCheckpoint.fromBoardStep(EduBoardStep step) {
    final combined = <String>[
      step.title,
      step.body,
      if (step.why != null && step.why!.trim().isNotEmpty) step.why!,
    ].join('\n');

    final traps = extractBoundaryTraps(combined, formula: step.formula);
    final concepts = extractKeyConcepts(title: step.title, body: step.body, why: step.why, formula: step.formula);

    final refParts = <String>[
      if (step.formula != null && step.formula!.trim().isNotEmpty) '核心式子：${step.formula!.trim()}',
      if (step.body.trim().isNotEmpty) step.body.trim(),
      if (step.why != null && step.why!.trim().isNotEmpty) '原理解析：${step.why!.trim()}',
    ];

    return EduFeynmanCheckpoint(
      stepId: step.id,
      title: step.title.trim().isEmpty ? '第 ${step.order + 1} 步' : step.title.trim(),
      stepKind: step.kind,
      promptQuestion: _defaultPromptForStep(step, hasBoundaryTraps: traps.isNotEmpty),
      keyConcepts: List.unmodifiable(concepts),
      boundaryTraps: List.unmodifiable(traps),
      hiddenReference: refParts.join('\n\n'),
      referenceFormula: step.formula?.trim().isEmpty == true ? null : step.formula?.trim(),
    );
  }

  /// Creates a checkpoint for a standalone concept without an [EduBoardDoc].
  factory EduFeynmanCheckpoint.standalone({
    String stepId = 'concept_1',
    required String title,
    required String referenceExplanation,
    String? formula,
    String? promptQuestion,
    EduStepKind stepKind = EduStepKind.concept,
    List<String>? keyConcepts,
    List<String>? boundaryTraps,
  }) {
    final combined = '$title\n$referenceExplanation';
    final extractedTraps = boundaryTraps ?? extractBoundaryTraps(combined, formula: formula);
    final extractedConcepts =
        keyConcepts ?? extractKeyConcepts(title: title, body: referenceExplanation, formula: formula);
    final refBuf = StringBuffer();
    if (formula != null && formula.trim().isNotEmpty) {
      refBuf
        ..writeln('核心式子：${formula.trim()}')
        ..writeln();
    }
    refBuf.write(referenceExplanation.trim());

    return EduFeynmanCheckpoint(
      stepId: stepId,
      title: title.trim(),
      stepKind: stepKind,
      promptQuestion: promptQuestion?.trim().isNotEmpty == true
          ? promptQuestion!.trim()
          : (extractedTraps.isNotEmpty
                ? '请用自己的话讲清：为什么「${title.trim()}」成立？它依赖哪些前提或边界条件？'
                : '请用自己的话讲清：为什么「${title.trim()}」成立？它的核心直觉是什么？'),
      keyConcepts: List.unmodifiable(extractedConcepts),
      boundaryTraps: List.unmodifiable(extractedTraps),
      hiddenReference: refBuf.toString().trim(),
      referenceFormula: formula?.trim().isEmpty == true ? null : formula?.trim(),
    );
  }

  Map<String, Object?> toJson() => {
    'stepId': stepId,
    'title': title,
    'stepKind': stepKind.name,
    'promptQuestion': promptQuestion,
    'keyConcepts': keyConcepts,
    'boundaryTraps': boundaryTraps,
    'hiddenReference': hiddenReference,
    if (referenceFormula != null) 'referenceFormula': referenceFormula,
  };

  factory EduFeynmanCheckpoint.fromJson(Map<String, Object?> json) => EduFeynmanCheckpoint(
    stepId: (json['stepId'] as String?) ?? 'step',
    title: (json['title'] as String?) ?? '概念讲题',
    stepKind: EduStepKind.parse(json['stepKind']),
    promptQuestion: (json['promptQuestion'] as String?) ?? '请用自己的话讲清：为什么这一步成立？',
    keyConcepts: List.unmodifiable(_stringList(json['keyConcepts'])),
    boundaryTraps: List.unmodifiable(_stringList(json['boundaryTraps'])),
    hiddenReference: (json['hiddenReference'] as String?) ?? '',
    referenceFormula: json['referenceFormula'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFeynmanCheckpoint &&
          stepId == other.stepId &&
          title == other.title &&
          stepKind == other.stepKind &&
          promptQuestion == other.promptQuestion &&
          hiddenReference == other.hiddenReference &&
          referenceFormula == other.referenceFormula &&
          _listEquals(keyConcepts, other.keyConcepts) &&
          _listEquals(boundaryTraps, other.boundaryTraps);

  @override
  int get hashCode => Object.hash(
    stepId,
    title,
    stepKind,
    promptQuestion,
    hiddenReference,
    referenceFormula,
    Object.hashAll(keyConcepts),
    Object.hashAll(boundaryTraps),
  );
}

/// Transparent 3-pillar mastery rubric evaluation for one student explanation.
final class EduFeynmanRubricScore {
  const EduFeynmanRubricScore({
    required this.checkpointId,
    required this.checkpointTitle,
    required this.studentExplanation,
    required this.intuitionClarity,
    required this.boundaryRigor,
    required this.noHandWaving,
    required this.weightedScore,
    required this.passedIndependently,
    this.flags = const [],
    this.feedbackBullets = const [],
    this.detectedHandWaves = const [],
    this.matchedBoundaries = const [],
    this.missedBoundaries = const [],
    this.matchedConcepts = const [],
    this.missedConcepts = const [],
  });

  final String checkpointId;
  final String checkpointTitle;
  final String studentExplanation;

  /// Pillar 1 (0–100): 核心直觉清晰度 (causal connectors, concept coverage, plain-language intuition).
  final int intuitionClarity;

  /// Pillar 2 (0–100): 边界与前提严谨度 (coverage of extracted domain/precondition traps).
  final int boundaryRigor;

  /// Pillar 3 (0–100): 零套话实证度 (freedom from hand-waving, copy-only, and peeking).
  final int noHandWaving;

  /// Weighted composite mastery score (0–100), capped below passing when peeked.
  final int weightedScore;

  /// Requires an unassisted explanation with concept and boundary coverage.
  final bool passedIndependently;

  final List<EduFeynmanDiagnosticFlag> flags;
  final List<String> feedbackBullets;
  final List<String> detectedHandWaves;
  final List<String> matchedBoundaries;
  final List<String> missedBoundaries;
  final List<String> matchedConcepts;
  final List<String> missedConcepts;

  String? get _conceptHint => _namedConcepts(missedConcepts, intuitionClarity, passedIndependently);

  /// Generates a laser-focused follow-up prompt where the AI plays a curious,
  /// skeptical student probing the exact gap found in this rubric evaluation.
  String buildAiStudentChallengePrompt({String? boardTitle}) {
    final topic = (boardTitle != null && boardTitle.trim().isNotEmpty)
        ? '《${boardTitle.trim()}》中的「$checkpointTitle」'
        : '「$checkpointTitle」';
    final quoted = studentExplanation.trim().isEmpty ? '（尚未作答）' : studentExplanation.trim();

    final buf = StringBuffer()
      ..writeln('请你扮演一名好奇、爱较真但友善的「费曼 AI 学生」，我现在是老师，刚给你讲完 $topic。')
      ..writeln('不要直接替我给出完整答案，请针对我讲解里最薄弱的漏洞，只提 1–2 个尖锐且具体的追问，逼我用自己的话把逻辑补圆。')
      ..writeln()
      ..writeln('【我的刚才讲解】')
      ..writeln(quoted)
      ..writeln()
      ..writeln('【本地费曼诊断结果】')
      ..writeln(
        '核心直觉 $intuitionClarity/100 · 边界严谨 $boundaryRigor/100 · 零套话 $noHandWaving/100 · 综合 $weightedScore/100'
        '（${passedIndependently ? '已独立讲透' : '尚未独立过关'}）',
      );

    if (flags.isNotEmpty) {
      buf.writeln('触发提醒：${flags.map((f) => f.label).join('、')}');
    }

    buf
      ..writeln()
      ..writeln('【请重点这样追问我】');

    if (flags.contains(EduFeynmanDiagnosticFlag.handWaving)) {
      final phrases = detectedHandWaves.isEmpty ? '跳步套话' : '「${detectedHandWaves.join('」「')}」';
      buf.writeln('- 我刚才用了 $phrases 带过推理：请你当面打断说"老师，你刚才说 $phrases 的地方我卡住了，如果不直接套结论，能不能一步步推给我看为什么一定成立？"');
    }
    if (flags.contains(EduFeynmanDiagnosticFlag.missingBoundary) && missedBoundaries.isNotEmpty) {
      final traps = missedBoundaries.join('、');
      buf.writeln('- 我漏掉了关键前提/边界条件（$traps）：请构造一个故意违背「$traps」的具体反例来考我，问我"如果这个条件不满足，你的结论会在哪里崩掉？"');
    }
    if (flags.contains(EduFeynmanDiagnosticFlag.copiedFormulaOnly)) {
      buf.writeln('- 我几乎只在念公式：请禁止我再写符号，要求我用生活或几何画面解释这个式子每一项到底代表什么。');
    }
    if (flags.contains(EduFeynmanDiagnosticFlag.tooBrief)) {
      buf.writeln('- 我讲得太简略：请追问中间缺失的因果环节，要求我补全"因为什么 → 导致什么 → 所以成立"。');
    }
    if (flags.contains(EduFeynmanDiagnosticFlag.peekedReference)) {
      buf.writeln('- 这一步我看过原板书：请换一个稍微变形的新场景或极端特例，检验我是真的理解而不是刚背完板书。');
    }
    if (_conceptHint case final concepts?) {
      buf.writeln('- 顺便追问我还没展开的核心概念：$concepts。');
    }
    if (passedIndependently) {
      buf.writeln('- 我这一步已经独立讲透：请出一道变形题或边界反例，确认我换了题型也不会被问倒。');
    }

    return buf.toString().trim();
  }

  /// Returns a copy with anti-self-deception peek penalties enforced when the
  /// student peeks after an earlier submission.
  EduFeynmanRubricScore withPeekPenalty() {
    final nextFlags = <EduFeynmanDiagnosticFlag>[
      ...flags,
      if (!flags.contains(EduFeynmanDiagnosticFlag.peekedReference)) EduFeynmanDiagnosticFlag.peekedReference,
    ];
    final cappedNoHandWaving = math.min(noHandWaving, 60);
    final recomputed = (intuitionClarity * 0.45 + boundaryRigor * 0.30 + cappedNoHandWaving * 0.25).round();
    final cappedWeighted = math.min(recomputed, 69);
    final nextBullets = <String>[
      if (!flags.contains(EduFeynmanDiagnosticFlag.peekedReference))
        '这一步看过原板书，得分上限 69 分且不算独立讲透；建议合上板书换个例子重讲。',
      // Strip both current and pre-rename persisted independent-pass praise bullets
      // so restored sessions cannot display contradictory mastery claims after a peek.
      ...feedbackBullets.where(
        (b) => !b.startsWith(_independentPassBulletPrefix) && !b.startsWith(_legacyIndependentPassBulletPrefix),
      ),
    ];
    return EduFeynmanRubricScore(
      checkpointId: checkpointId,
      checkpointTitle: checkpointTitle,
      studentExplanation: studentExplanation,
      intuitionClarity: intuitionClarity,
      boundaryRigor: boundaryRigor,
      noHandWaving: cappedNoHandWaving,
      weightedScore: cappedWeighted,
      passedIndependently: false,
      flags: List.unmodifiable(nextFlags),
      feedbackBullets: List.unmodifiable(nextBullets),
      detectedHandWaves: detectedHandWaves,
      matchedBoundaries: matchedBoundaries,
      missedBoundaries: missedBoundaries,
      matchedConcepts: matchedConcepts,
      missedConcepts: missedConcepts,
    );
  }

  Map<String, Object?> toJson() => {
    'checkpointId': checkpointId,
    'checkpointTitle': checkpointTitle,
    'studentExplanation': studentExplanation,
    'intuitionClarity': intuitionClarity,
    'boundaryRigor': boundaryRigor,
    'noHandWaving': noHandWaving,
    'weightedScore': weightedScore,
    'passedIndependently': passedIndependently,
    'flags': [for (final f in flags) f.name],
    'feedbackBullets': feedbackBullets,
    'detectedHandWaves': detectedHandWaves,
    'matchedBoundaries': matchedBoundaries,
    'missedBoundaries': missedBoundaries,
    'matchedConcepts': matchedConcepts,
    'missedConcepts': missedConcepts,
  };

  factory EduFeynmanRubricScore.fromJson(Map<String, Object?> json) {
    final rawFlags = json['flags'];
    final flags = <EduFeynmanDiagnosticFlag>[];
    if (rawFlags is List) {
      for (final item in rawFlags) {
        final parsed = EduFeynmanDiagnosticFlag.tryParse(item);
        if (parsed != null) flags.add(parsed);
      }
    }
    return EduFeynmanRubricScore(
      checkpointId: (json['checkpointId'] as String?) ?? '',
      checkpointTitle: (json['checkpointTitle'] as String?) ?? '',
      studentExplanation: (json['studentExplanation'] as String?) ?? '',
      intuitionClarity: _intVal(json['intuitionClarity']).clamp(0, 100),
      boundaryRigor: _intVal(json['boundaryRigor']).clamp(0, 100),
      noHandWaving: _intVal(json['noHandWaving']).clamp(0, 100),
      weightedScore: _intVal(json['weightedScore']).clamp(0, 100),
      passedIndependently: json['passedIndependently'] == true,
      flags: List.unmodifiable(flags),
      feedbackBullets: List.unmodifiable(_stringList(json['feedbackBullets'])),
      detectedHandWaves: List.unmodifiable(_stringList(json['detectedHandWaves'])),
      matchedBoundaries: List.unmodifiable(_stringList(json['matchedBoundaries'])),
      missedBoundaries: List.unmodifiable(_stringList(json['missedBoundaries'])),
      matchedConcepts: List.unmodifiable(_stringList(json['matchedConcepts'])),
      missedConcepts: List.unmodifiable(_stringList(json['missedConcepts'])),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFeynmanRubricScore &&
          checkpointId == other.checkpointId &&
          checkpointTitle == other.checkpointTitle &&
          studentExplanation == other.studentExplanation &&
          intuitionClarity == other.intuitionClarity &&
          boundaryRigor == other.boundaryRigor &&
          noHandWaving == other.noHandWaving &&
          weightedScore == other.weightedScore &&
          passedIndependently == other.passedIndependently &&
          _listEquals(flags, other.flags) &&
          _listEquals(feedbackBullets, other.feedbackBullets) &&
          _listEquals(detectedHandWaves, other.detectedHandWaves) &&
          _listEquals(matchedBoundaries, other.matchedBoundaries) &&
          _listEquals(missedBoundaries, other.missedBoundaries) &&
          _listEquals(matchedConcepts, other.matchedConcepts) &&
          _listEquals(missedConcepts, other.missedConcepts);

  @override
  int get hashCode => Object.hash(
    checkpointId,
    checkpointTitle,
    studentExplanation,
    intuitionClarity,
    boundaryRigor,
    noHandWaving,
    weightedScore,
    passedIndependently,
    Object.hashAll(flags),
    Object.hashAll(feedbackBullets),
    Object.hashAll(detectedHandWaves),
    Object.hashAll(matchedBoundaries),
    Object.hashAll(missedBoundaries),
    Object.hashAll(matchedConcepts),
    Object.hashAll(missedConcepts),
  );
}

/// Immutable per-checkpoint progress state inside an [EduFeynmanSession].
final class EduFeynmanCheckpointState {
  const EduFeynmanCheckpointState({
    required this.checkpoint,
    this.peeked = false,
    this.latestExplanation = '',
    this.latestScore,
    this.history = const [],
  });

  final EduFeynmanCheckpoint checkpoint;

  /// Once true, remains permanently true for this session so hiding the board
  /// later cannot launder a peeked attempt into independent mastery.
  final bool peeked;
  final String latestExplanation;
  final EduFeynmanRubricScore? latestScore;
  final List<EduFeynmanRubricScore> history;

  int get attemptCount => history.length;
  bool get isEvaluated => latestScore != null;

  // Only named hints count. Writing advice or a gap the diagnostic kept
  // private must not disqualify the next attempt.
  bool get hasBoundaryHint => history.any((s) => s.missedBoundaries.any((trap) => trap != '边界条件'));
  bool get hasConceptHint => history.any((s) => s._conceptHint != null);
  bool get hasHint => hasBoundaryHint || hasConceptHint;
  bool get passedIndependently => !peeked && !hasHint && (latestScore?.passedIndependently ?? false);

  EduFeynmanCheckpointState copyWith({
    bool? peeked,
    String? latestExplanation,
    EduFeynmanRubricScore? latestScore,
    List<EduFeynmanRubricScore>? history,
  }) => EduFeynmanCheckpointState(
    checkpoint: checkpoint,
    peeked: peeked ?? this.peeked,
    latestExplanation: latestExplanation ?? this.latestExplanation,
    latestScore: latestScore ?? this.latestScore,
    history: history ?? this.history,
  );

  Map<String, Object?> toJson() => {
    'checkpoint': checkpoint.toJson(),
    'peeked': peeked,
    'latestExplanation': latestExplanation,
    if (latestScore != null) 'latestScore': latestScore!.toJson(),
    'history': [for (final h in history) h.toJson()],
  };

  factory EduFeynmanCheckpointState.fromJson(Map<String, Object?> json) {
    final cpMap = json['checkpoint'];
    final checkpoint = cpMap is Map
        ? EduFeynmanCheckpoint.fromJson(Map<String, Object?>.from(cpMap))
        : const EduFeynmanCheckpoint(stepId: 'step', title: '概念讲题', promptQuestion: '请用自己的话讲清：为什么这一步成立？');
    final rawLatest = json['latestScore'];
    var latestScore = rawLatest is Map ? EduFeynmanRubricScore.fromJson(Map<String, Object?>.from(rawLatest)) : null;
    final rawHistory = json['history'];
    final history = <EduFeynmanRubricScore>[];
    if (rawHistory is List) {
      for (final item in rawHistory) {
        if (item is Map) {
          history.add(EduFeynmanRubricScore.fromJson(Map<String, Object?>.from(item)));
        }
      }
    }
    // Old sessions could save a clean-looking retry after naming the answer.
    // Repair both copies so the badge and the report agree with the history.
    if (latestScore != null && latestScore.passedIndependently && history.any((s) => s._conceptHint != null)) {
      latestScore = evaluateFeynmanExplanation(
        checkpoint: checkpoint,
        explanation: latestScore.studentExplanation,
        receivedConceptHint: true,
      );
      history.last = latestScore;
    }
    return EduFeynmanCheckpointState(
      checkpoint: checkpoint,
      peeked: json['peeked'] == true,
      latestExplanation: (json['latestExplanation'] as String?) ?? '',
      latestScore: latestScore,
      history: List.unmodifiable(history),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFeynmanCheckpointState &&
          checkpoint == other.checkpoint &&
          peeked == other.peeked &&
          latestExplanation == other.latestExplanation &&
          latestScore == other.latestScore &&
          _listEquals(history, other.history);

  @override
  int get hashCode => Object.hash(checkpoint, peeked, latestExplanation, latestScore, Object.hashAll(history));
}

/// Aggregated session mastery report computed across all checkpoints.
final class EduFeynmanReport {
  const EduFeynmanReport({
    required this.sessionId,
    required this.boardTitle,
    this.subject,
    required this.totalCheckpoints,
    required this.evaluatedCount,
    required this.independentPassCount,
    required this.peekedCount,
    required this.averageIntuitionClarity,
    required this.averageBoundaryRigor,
    required this.averageNoHandWaving,
    required this.overallWeightedScore,
    required this.masteryTier,
    this.recurringFlags = const [],
    this.missedBoundaries = const [],
    this.weakestCheckpointId,
    this.weakestCheckpointTitle,
    this.summaryBullets = const [],
    this.checkpointScores = const [],
  });

  final String sessionId;
  final String boardTitle;
  final String? subject;
  final int totalCheckpoints;
  final int evaluatedCount;
  final int independentPassCount;
  final int peekedCount;
  final int averageIntuitionClarity;
  final int averageBoundaryRigor;
  final int averageNoHandWaving;
  final int overallWeightedScore;
  final EduFeynmanMasteryTier masteryTier;
  final List<EduFeynmanDiagnosticFlag> recurringFlags;
  final List<String> missedBoundaries;
  final String? weakestCheckpointId;
  final String? weakestCheckpointTitle;
  final List<String> summaryBullets;
  final List<EduFeynmanRubricScore> checkpointScores;

  bool get allPassedIndependently =>
      totalCheckpoints > 0 && independentPassCount == totalCheckpoints && peekedCount == 0;

  /// Generates a targeted AI-student follow-up prompt summarizing the entire
  /// teach-back session and zooming in on the sharpest unresolved gaps.
  String buildAiStudentChallengePrompt() {
    final subjPrefix = (subject != null && subject!.trim().isNotEmpty) ? '[${subject!.trim()}] ' : '';
    final buf = StringBuffer()
      ..writeln('请你作为「费曼 AI 学生」，对我刚刚完成的 $subjPrefix《$boardTitle》反向讲题做一次深度追问验收。')
      ..writeln('请先用一句话指出我讲得最清楚的地方，然后针对下面最关键的薄弱点，给出 2 个层层递进的追问（不要直接替我给出答案）。')
      ..writeln()
      ..writeln('【讲题总览】')
      ..writeln(
        '综合分 $overallWeightedScore/100（${masteryTier.label}）· '
        '独立讲透 $independentPassCount/$totalCheckpoints 关 · '
        '看过板书 $peekedCount 关',
      )
      ..writeln('三项均分：核心直觉 $averageIntuitionClarity · 边界严谨 $averageBoundaryRigor · 零套话 $averageNoHandWaving');

    if (!allPassedIndependently && weakestCheckpointTitle != null && weakestCheckpointTitle!.isNotEmpty) {
      buf.writeln('最薄弱关卡：「$weakestCheckpointTitle」');
    }
    if (missedBoundaries.isNotEmpty) {
      buf.writeln('尚未守住的边界/前提：${missedBoundaries.join('、')}');
    }
    if (recurringFlags.isNotEmpty) {
      buf.writeln('主要诊断标记：${recurringFlags.map((f) => f.label).join('、')}');
    }

    if (checkpointScores.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('【各关我的原话摘录】');
      for (final (i, score) in checkpointScores.indexed) {
        final status = score.passedIndependently ? '独立通过' : '待补强';
        final snippet = score.studentExplanation.trim().replaceAll(RegExp(r'\s+'), ' ');
        final clipped = snippet.length > 120 ? '${snippet.substring(0, 120)}…' : snippet;
        buf.writeln('${i + 1}. ${score.checkpointTitle}（${score.weightedScore}分 · $status）：$clipped');
      }
    }

    buf
      ..writeln()
      ..writeln('【追问要求】');
    if (missedBoundaries.isNotEmpty) {
      buf.writeln('- 请务必构造一个破坏「${missedBoundaries.first}」的反例，考我为什么这步推导会失效。');
    }
    if (recurringFlags.contains(EduFeynmanDiagnosticFlag.handWaving)) {
      buf.writeln('- 请专门盯住我跳步套话的环节，追问"不套公式该怎么从头推出来"。');
    }
    if (peekedCount > 0) {
      buf.writeln('- 对我看过板书的关卡，请换一道同考点的新变式，检验我能不能合书讲出来。');
    }
    if (allPassedIndependently) {
      buf.writeln('- 我全部关卡已独立讲透，请出一道跨步骤综合边界题来检验是否真的会迁移。');
    }

    return buf.toString().trim();
  }

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'boardTitle': boardTitle,
    if (subject != null) 'subject': subject,
    'totalCheckpoints': totalCheckpoints,
    'evaluatedCount': evaluatedCount,
    'independentPassCount': independentPassCount,
    'peekedCount': peekedCount,
    'averageIntuitionClarity': averageIntuitionClarity,
    'averageBoundaryRigor': averageBoundaryRigor,
    'averageNoHandWaving': averageNoHandWaving,
    'overallWeightedScore': overallWeightedScore,
    'masteryTier': masteryTier.name,
    'recurringFlags': [for (final f in recurringFlags) f.name],
    'missedBoundaries': missedBoundaries,
    if (weakestCheckpointId != null) 'weakestCheckpointId': weakestCheckpointId,
    if (weakestCheckpointTitle != null) 'weakestCheckpointTitle': weakestCheckpointTitle,
    'summaryBullets': summaryBullets,
    'checkpointScores': [for (final s in checkpointScores) s.toJson()],
  };

  factory EduFeynmanReport.fromJson(Map<String, Object?> json) {
    final flags = <EduFeynmanDiagnosticFlag>[];
    if (json['recurringFlags'] is List) {
      for (final item in json['recurringFlags'] as List) {
        final parsed = EduFeynmanDiagnosticFlag.tryParse(item);
        if (parsed != null) flags.add(parsed);
      }
    }
    final scores = <EduFeynmanRubricScore>[];
    if (json['checkpointScores'] is List) {
      for (final item in json['checkpointScores'] as List) {
        if (item is Map) {
          scores.add(EduFeynmanRubricScore.fromJson(Map<String, Object?>.from(item)));
        }
      }
    }
    return EduFeynmanReport(
      sessionId: (json['sessionId'] as String?) ?? '',
      boardTitle: (json['boardTitle'] as String?) ?? '',
      subject: json['subject'] as String?,
      totalCheckpoints: _intVal(json['totalCheckpoints']),
      evaluatedCount: _intVal(json['evaluatedCount']),
      independentPassCount: _intVal(json['independentPassCount']),
      peekedCount: _intVal(json['peekedCount']),
      averageIntuitionClarity: _intVal(json['averageIntuitionClarity']).clamp(0, 100),
      averageBoundaryRigor: _intVal(json['averageBoundaryRigor']).clamp(0, 100),
      averageNoHandWaving: _intVal(json['averageNoHandWaving']).clamp(0, 100),
      overallWeightedScore: _intVal(json['overallWeightedScore']).clamp(0, 100),
      masteryTier: EduFeynmanMasteryTier.parse(json['masteryTier']),
      recurringFlags: List.unmodifiable(flags),
      missedBoundaries: List.unmodifiable(_stringList(json['missedBoundaries'])),
      weakestCheckpointId: json['weakestCheckpointId'] as String?,
      weakestCheckpointTitle: json['weakestCheckpointTitle'] as String?,
      summaryBullets: List.unmodifiable(_stringList(json['summaryBullets'])),
      checkpointScores: List.unmodifiable(scores),
    );
  }
}

/// Immutable-transition Feynman Reverse Teach-Back session over checkpoints.
final class EduFeynmanSession {
  EduFeynmanSession({
    required this.id,
    this.boardId,
    required this.title,
    this.subject,
    required List<EduFeynmanCheckpoint> checkpoints,
    Map<String, EduFeynmanCheckpointState>? states,
    int currentIndex = 0,
  }) : assert(checkpoints.isNotEmpty, 'EduFeynmanSession requires at least one checkpoint.'),
       checkpoints = List.unmodifiable(checkpoints),
       currentIndex = currentIndex.clamp(0, checkpoints.length - 1),
       states = Map.unmodifiable({
         for (final cp in checkpoints) cp.stepId: states?[cp.stepId] ?? EduFeynmanCheckpointState(checkpoint: cp),
       });

  final String id;
  final String? boardId;
  final String title;
  final String? subject;
  final List<EduFeynmanCheckpoint> checkpoints;
  final Map<String, EduFeynmanCheckpointState> states;
  final int currentIndex;

  /// Builds a teach-back session directly from every [EduBoardStep] of [doc].
  factory EduFeynmanSession.fromBoardDoc(EduBoardDoc doc, {String? sessionId}) {
    final extracted = doc.steps.isEmpty
        ? [
            EduFeynmanCheckpoint.standalone(
              stepId: '${doc.id}_c1',
              title: doc.title,
              referenceExplanation: doc.summaryLine,
            ),
          ]
        : [for (final step in doc.steps) EduFeynmanCheckpoint.fromBoardStep(step)];

    return EduFeynmanSession(
      id: sessionId ?? 'feynman_${doc.id}',
      boardId: doc.id,
      title: doc.title,
      subject: doc.subject,
      checkpoints: extracted,
    );
  }

  /// Convenience factory for a single standalone concept teach-back session.
  factory EduFeynmanSession.standalone({
    String? sessionId,
    required String title,
    required String referenceExplanation,
    String? formula,
    String? subject,
    String? promptQuestion,
    List<String>? keyConcepts,
    List<String>? boundaryTraps,
  }) {
    final cp = EduFeynmanCheckpoint.standalone(
      stepId: 'concept_1',
      title: title,
      referenceExplanation: referenceExplanation,
      formula: formula,
      promptQuestion: promptQuestion,
      keyConcepts: keyConcepts,
      boundaryTraps: boundaryTraps,
    );
    return EduFeynmanSession(id: sessionId ?? 'feynman_standalone', title: title, subject: subject, checkpoints: [cp]);
  }

  EduFeynmanCheckpoint get currentCheckpoint => checkpoints[currentIndex];
  EduFeynmanCheckpointState get currentState => stateFor(currentCheckpoint.stepId);

  EduFeynmanCheckpointState stateFor(String stepId) {
    final found = states[stepId];
    if (found == null) {
      throw ArgumentError.value(stepId, 'stepId', 'Unknown Feynman checkpoint stepId');
    }
    return found;
  }

  bool get isComplete => checkpoints.every((cp) => stateFor(cp.stepId).isEvaluated);

  int get evaluatedCount => checkpoints.where((cp) => stateFor(cp.stepId).isEvaluated).length;

  int get independentPassCount => checkpoints.where((cp) => stateFor(cp.stepId).passedIndependently).length;

  int get peekedCount => checkpoints.where((cp) => stateFor(cp.stepId).peeked).length;

  /// Selects another checkpoint index immutably.
  EduFeynmanSession selectCheckpoint(int index) => EduFeynmanSession(
    id: id,
    boardId: boardId,
    title: title,
    subject: subject,
    checkpoints: checkpoints,
    states: states,
    currentIndex: index.clamp(0, checkpoints.length - 1),
  );

  /// Permanently marks [stepId] as having peeked the hidden teacher board.
  /// Any existing evaluation on [stepId] is immediately capped so it cannot
  /// remain marked as an independent pass.
  EduFeynmanSession peekReference(String stepId) {
    final existing = stateFor(stepId);
    if (existing.peeked) return this;
    final updatedScore = existing.latestScore?.withPeekPenalty();
    final nextHistory = existing.history.isEmpty || updatedScore == null
        ? existing.history
        : [...existing.history.sublist(0, existing.history.length - 1), updatedScore];
    final updated = existing.copyWith(peeked: true, latestScore: updatedScore, history: List.unmodifiable(nextHistory));
    return EduFeynmanSession(
      id: id,
      boardId: boardId,
      title: title,
      subject: subject,
      checkpoints: checkpoints,
      states: {...states, stepId: updated},
      currentIndex: currentIndex,
    );
  }

  /// Evaluates [text] against [stepId] offline and returns a new immutable session.
  EduFeynmanSession submitExplanation(String stepId, String text) {
    final existing = stateFor(stepId);
    final score = evaluateFeynmanExplanation(
      checkpoint: existing.checkpoint,
      explanation: text,
      peekedReference: existing.peeked,
      receivedBoundaryHint: existing.hasBoundaryHint,
      receivedConceptHint: existing.hasConceptHint,
    );
    final updated = existing.copyWith(
      latestExplanation: text,
      latestScore: score,
      history: List.unmodifiable([...existing.history, score]),
    );
    return EduFeynmanSession(
      id: id,
      boardId: boardId,
      title: title,
      subject: subject,
      checkpoints: checkpoints,
      states: {...states, stepId: updated},
      currentIndex: currentIndex,
    );
  }

  /// Aggregates all checkpoint states into a transparent [EduFeynmanReport].
  EduFeynmanReport get overallReport {
    final evaluated = <EduFeynmanCheckpointState>[
      for (final cp in checkpoints)
        if (stateFor(cp.stepId).latestScore != null) stateFor(cp.stepId),
    ];

    final avgIntuition = evaluated.isEmpty
        ? 0
        : (evaluated.fold<int>(0, (s, e) => s + e.latestScore!.intuitionClarity) / evaluated.length).round();
    final avgBoundary = evaluated.isEmpty
        ? 0
        : (evaluated.fold<int>(0, (s, e) => s + e.latestScore!.boundaryRigor) / evaluated.length).round();
    final avgNoHandWave = evaluated.isEmpty
        ? 0
        : (evaluated.fold<int>(0, (s, e) => s + e.latestScore!.noHandWaving) / evaluated.length).round();
    final avgWeighted = evaluated.isEmpty
        ? 0
        : (evaluated.fold<int>(0, (s, e) => s + e.latestScore!.weightedScore) / evaluated.length).round();

    final flagCounts = <EduFeynmanDiagnosticFlag, int>{};
    final missedTraps = <String>[];
    final seenMissed = <String>{};
    EduFeynmanCheckpointState? weakest;

    for (final state in evaluated) {
      final score = state.latestScore!;
      for (final flag in score.flags) {
        flagCounts[flag] = (flagCounts[flag] ?? 0) + 1;
      }
      for (final trap in score.missedBoundaries) {
        if (seenMissed.add(trap)) missedTraps.add(trap);
      }
      if (weakest == null || score.weightedScore < weakest.latestScore!.weightedScore) {
        weakest = state;
      }
    }

    final sortedFlags = flagCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final recurringFlags = [for (final e in sortedFlags) e.key];

    final EduFeynmanMasteryTier tier;
    if (evaluated.length < checkpoints.length) {
      tier = EduFeynmanMasteryTier.inProgress;
    } else if (independentPassCount == checkpoints.length && peekedCount == 0) {
      tier = EduFeynmanMasteryTier.independentMaster;
    } else if (independentPassCount == 0 && (peekedCount > 0 || recurringFlags.any((flag) => flag.isHint))) {
      tier = EduFeynmanMasteryTier.assistedOnly;
    } else {
      tier = EduFeynmanMasteryTier.needsRigor;
    }

    final summaryBullets = <String>[];
    if (evaluated.isEmpty) {
      summaryBullets.add('尚未提交任何关卡讲解，请先不看板书讲出第 1 关。');
    } else {
      summaryBullets.add('已完成 ${evaluated.length}/${checkpoints.length} 关验收，独立讲透 $independentPassCount 关。');
      if (peekedCount > 0) {
        summaryBullets.add('有 $peekedCount 关看过原板书，这几关不算独立掌握。');
      }
      if (missedTraps.isNotEmpty) {
        summaryBullets.add('重点需补齐的边界与前提：${missedTraps.take(4).join('、')}。');
      }
      if (recurringFlags.contains(EduFeynmanDiagnosticFlag.handWaving)) {
        summaryBullets.add('检测到跳步套话倾向，建议用"为什么 → 怎么推 → 何时失效"替换省略词。');
      }
      if (tier == EduFeynmanMasteryTier.independentMaster) {
        summaryBullets.add('全程没看原板书，推导和边界都很清楚，可以把总评发给 AI 学生做一次进阶追问。');
      }
    }

    return EduFeynmanReport(
      sessionId: id,
      boardTitle: title,
      subject: subject,
      totalCheckpoints: checkpoints.length,
      evaluatedCount: evaluated.length,
      independentPassCount: independentPassCount,
      peekedCount: peekedCount,
      averageIntuitionClarity: avgIntuition,
      averageBoundaryRigor: avgBoundary,
      averageNoHandWaving: avgNoHandWave,
      overallWeightedScore: avgWeighted,
      masteryTier: tier,
      recurringFlags: List.unmodifiable(recurringFlags),
      missedBoundaries: List.unmodifiable(missedTraps),
      weakestCheckpointId: weakest?.checkpoint.stepId,
      weakestCheckpointTitle: weakest?.checkpoint.title,
      summaryBullets: List.unmodifiable(summaryBullets),
      checkpointScores: List.unmodifiable([for (final e in evaluated) e.latestScore!]),
    );
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'id': id,
    if (boardId != null) 'boardId': boardId,
    'title': title,
    if (subject != null) 'subject': subject,
    'currentIndex': currentIndex,
    'checkpoints': [for (final cp in checkpoints) cp.toJson()],
    'states': [for (final cp in checkpoints) stateFor(cp.stepId).toJson()],
  };

  String encodeJson() => jsonEncode(toJson());

  factory EduFeynmanSession.fromJson(Map<String, Object?> json) {
    final checkpoints = <EduFeynmanCheckpoint>[];
    if (json['checkpoints'] is List) {
      for (final item in json['checkpoints'] as List) {
        if (item is Map) {
          checkpoints.add(EduFeynmanCheckpoint.fromJson(Map<String, Object?>.from(item)));
        }
      }
    }
    if (checkpoints.isEmpty) {
      checkpoints.add(
        const EduFeynmanCheckpoint(stepId: 'step_1', title: '概念讲题', promptQuestion: '请用自己的话讲清：为什么这一步成立？'),
      );
    }
    final stateMap = <String, EduFeynmanCheckpointState>{};
    final rawStates = json['states'];
    if (rawStates is List) {
      for (final item in rawStates) {
        if (item is Map) {
          final st = EduFeynmanCheckpointState.fromJson(Map<String, Object?>.from(item));
          stateMap[st.checkpoint.stepId] = st;
        }
      }
    } else if (rawStates is Map) {
      for (final entry in rawStates.entries) {
        if (entry.value is Map) {
          final st = EduFeynmanCheckpointState.fromJson(Map<String, Object?>.from(entry.value as Map));
          stateMap[entry.key.toString()] = st;
        }
      }
    }

    return EduFeynmanSession(
      id: (json['id'] as String?) ?? 'feynman_session',
      boardId: json['boardId'] as String?,
      title: (json['title'] as String?) ?? '费曼讲题',
      subject: json['subject'] as String?,
      checkpoints: checkpoints,
      states: stateMap,
      currentIndex: _intVal(json['currentIndex']),
    );
  }

  static EduFeynmanSession? tryDecodeJson(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map) return null;
      return EduFeynmanSession.fromJson(Map<String, Object?>.from(decoded));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFeynmanSession &&
          id == other.id &&
          boardId == other.boardId &&
          title == other.title &&
          subject == other.subject &&
          currentIndex == other.currentIndex &&
          _listEquals(checkpoints, other.checkpoints) &&
          checkpoints.every((cp) => stateFor(cp.stepId) == other.stateFor(cp.stepId));

  @override
  int get hashCode => Object.hash(
    id,
    boardId,
    title,
    subject,
    currentIndex,
    Object.hashAll(checkpoints),
    Object.hashAll([for (final cp in checkpoints) stateFor(cp.stepId)]),
  );
}

// ---------------------------------------------------------------------------
// Offline Feynman Rubric Evaluator
// ---------------------------------------------------------------------------

/// Evaluates [explanation] against [checkpoint] offline without any network call.
EduFeynmanRubricScore evaluateFeynmanExplanation({
  required EduFeynmanCheckpoint checkpoint,
  required String explanation,
  bool peekedReference = false,
  bool receivedBoundaryHint = false,
  bool receivedConceptHint = false,
}) {
  final hint = switch ((receivedBoundaryHint, receivedConceptHint)) {
    (true, _) => EduFeynmanDiagnosticFlag.boundaryHint,
    (_, true) => EduFeynmanDiagnosticFlag.conceptHint,
    _ => null,
  };
  final trimmed = explanation.trim();
  if (trimmed.isEmpty) {
    final flags = <EduFeynmanDiagnosticFlag>[
      EduFeynmanDiagnosticFlag.tooBrief,
      if (checkpoint.hasCriticalBoundary) EduFeynmanDiagnosticFlag.missingBoundary,
      if (peekedReference) EduFeynmanDiagnosticFlag.peekedReference,
      ?hint,
    ];
    return EduFeynmanRubricScore(
      checkpointId: checkpoint.stepId,
      checkpointTitle: checkpoint.title,
      studentExplanation: trimmed,
      intuitionClarity: 0,
      boundaryRigor: 0,
      noHandWaving: 0,
      weightedScore: 0,
      passedIndependently: false,
      flags: List.unmodifiable(flags),
      // Keep blank attempts generic in both the diagnostic and the AI/report prompts.
      feedbackBullets: const ['请先写出你对这一步的理解，再请 AI 学生验收。'],
    );
  }

  final detectedHandWaves = detectHandWavingPhrases(trimmed);
  final causalConnectors = _detectCausalConnectors(trimmed);
  final proseMetrics = _measureProse(trimmed, detectedHandWaves);
  final copiedFormulaOnly = _isCopiedFormulaOnly(
    text: trimmed,
    metrics: proseMetrics,
    causalCount: causalConnectors.length,
    referenceFormula: checkpoint.referenceFormula,
  );
  final tooBrief =
      proseMetrics.effectiveProseUnits < 18 || (proseMetrics.effectiveProseUnits < 34 && causalConnectors.isEmpty);

  // Concept matching.
  final matchedConcepts = <String>[];
  final missedConcepts = <String>[];
  for (final concept in checkpoint.keyConcepts) {
    if (_matchesConcept(trimmed, concept)) {
      matchedConcepts.add(concept);
    } else {
      missedConcepts.add(concept);
    }
  }

  // Boundary trap matching.
  final matchedBoundaries = <String>[];
  final missedBoundaries = <String>[];
  for (final trap in checkpoint.boundaryTraps) {
    if (_matchesBoundaryTrap(trimmed, trap)) {
      matchedBoundaries.add(trap);
    } else {
      missedBoundaries.add(trap);
    }
  }

  final hasBoundaryFraming = _hasBoundaryFraming(trimmed);
  final missingConcept = checkpoint.keyConcepts.isNotEmpty && matchedConcepts.isEmpty;

  // Assemble diagnostic flags in pedagogical priority order.
  final flags = <EduFeynmanDiagnosticFlag>[
    if (peekedReference) EduFeynmanDiagnosticFlag.peekedReference,
    ?hint,
    if (detectedHandWaves.isNotEmpty) EduFeynmanDiagnosticFlag.handWaving,
    if (missingConcept) EduFeynmanDiagnosticFlag.missingConcept,
    if (missedBoundaries.isNotEmpty) EduFeynmanDiagnosticFlag.missingBoundary,
    if (copiedFormulaOnly) EduFeynmanDiagnosticFlag.copiedFormulaOnly,
    if (tooBrief) EduFeynmanDiagnosticFlag.tooBrief,
  ];

  // Pillar 1: intuitionClarity (0–100)
  final causalPts = switch (causalConnectors.length) {
    0 => proseMetrics.effectiveProseUnits >= 32 ? 8 : 0,
    1 => 22,
    2 => 32,
    _ => 38,
  };

  final int conceptPts;
  if (checkpoint.keyConcepts.isEmpty) {
    conceptPts = (math.min(proseMetrics.effectiveProseUnits, 42) / 42 * 34).round();
  } else {
    final targetCount = math.min(checkpoint.keyConcepts.length, 4);
    final coverage = (matchedConcepts.length / targetCount).clamp(0.0, 1.0);
    conceptPts = (coverage * 34).round();
  }

  final int prosePts;
  if (proseMetrics.effectiveProseUnits >= 44) {
    prosePts = 28;
  } else if (proseMetrics.effectiveProseUnits >= 26) {
    prosePts = 20 + ((proseMetrics.effectiveProseUnits - 26) / 18 * 8).round();
  } else if (proseMetrics.effectiveProseUnits >= 14) {
    prosePts = 10 + ((proseMetrics.effectiveProseUnits - 14) / 12 * 10).round();
  } else {
    prosePts = (proseMetrics.effectiveProseUnits / 14 * 9).round();
  }

  var intuitionClarity = (causalPts + conceptPts + prosePts).clamp(0, 100);
  if (copiedFormulaOnly) {
    intuitionClarity = math.min(intuitionClarity, 30);
  }
  if (_isNearTitleEcho(trimmed, checkpoint.title)) {
    intuitionClarity = math.min(intuitionClarity, 25);
  }
  if (detectedHandWaves.isNotEmpty && causalConnectors.isEmpty) {
    intuitionClarity = math.min(intuitionClarity, 35);
  }

  // Pillar 2: boundaryRigor (0–100)
  int boundaryRigor;
  if (checkpoint.boundaryTraps.isNotEmpty) {
    final ratio = matchedBoundaries.length / checkpoint.boundaryTraps.length;
    if (missedBoundaries.isEmpty) {
      boundaryRigor = 92 + (hasBoundaryFraming ? 8 : 0);
    } else if (matchedBoundaries.isNotEmpty) {
      boundaryRigor = (ratio * 72).round() + (hasBoundaryFraming ? 6 : 0);
    } else {
      boundaryRigor = hasBoundaryFraming ? 20 : 10;
    }
  } else {
    if (proseMetrics.effectiveProseUnits < 14) {
      boundaryRigor = 22;
    } else if (hasBoundaryFraming) {
      boundaryRigor = 92;
    } else if (causalConnectors.isNotEmpty) {
      boundaryRigor = 80;
    } else {
      boundaryRigor = 68;
    }
  }
  boundaryRigor = boundaryRigor.clamp(0, 100);

  // Pillar 3: noHandWaving (0–100)
  var noHandWaving = 100;
  noHandWaving -= detectedHandWaves.length * 34;
  if (copiedFormulaOnly) noHandWaving -= 36;
  if (tooBrief) noHandWaving -= 22;
  if (peekedReference) {
    noHandWaving -= 40;
    noHandWaving = math.min(noHandWaving, 60);
  }
  noHandWaving = noHandWaving.clamp(0, 100);

  // Weighted score + anti-self-deception peek cap.
  var weightedScore = (intuitionClarity * 0.45 + boundaryRigor * 0.30 + noHandWaving * 0.25).round().clamp(0, 100);
  if (peekedReference) {
    weightedScore = math.min(weightedScore, 69);
  }

  // Strong prose can outweigh missing subject matter in the numeric score.
  final passedIndependently =
      !peekedReference &&
      hint == null &&
      weightedScore >= 75 &&
      !missingConcept &&
      missedBoundaries.isEmpty &&
      detectedHandWaves.isEmpty &&
      !copiedFormulaOnly;

  final feedback = _buildFeedbackBullets(
    peekedReference: peekedReference,
    hint: hint,
    detectedHandWaves: detectedHandWaves,
    missedBoundaries: missedBoundaries,
    copiedFormulaOnly: copiedFormulaOnly,
    tooBrief: tooBrief,
    namedConcepts: _namedConcepts(missedConcepts, intuitionClarity, passedIndependently),
    passedIndependently: passedIndependently,
  );

  return EduFeynmanRubricScore(
    checkpointId: checkpoint.stepId,
    checkpointTitle: checkpoint.title,
    studentExplanation: trimmed,
    intuitionClarity: intuitionClarity,
    boundaryRigor: boundaryRigor,
    noHandWaving: noHandWaving,
    weightedScore: weightedScore,
    passedIndependently: passedIndependently,
    flags: List.unmodifiable(flags),
    feedbackBullets: List.unmodifiable(feedback),
    detectedHandWaves: List.unmodifiable(detectedHandWaves),
    matchedBoundaries: List.unmodifiable(matchedBoundaries),
    missedBoundaries: List.unmodifiable(missedBoundaries),
    matchedConcepts: List.unmodifiable(matchedConcepts),
    missedConcepts: List.unmodifiable(missedConcepts),
  );
}

// ---------------------------------------------------------------------------
// Offline Concept, Boundary Trap & Hand-Wave Extraction Helpers
// ---------------------------------------------------------------------------

String _defaultPromptForStep(EduBoardStep step, {required bool hasBoundaryTraps}) => switch (step.kind) {
  EduStepKind.problem => '请用自己的话拆解：这道题已知什么、真正要突破的核心障碍是什么？',
  EduStepKind.concept =>
    hasBoundaryTraps ? '请用自己的话讲清：这个概念背后的核心直觉是什么？它成立的前提或边界条件是什么？' : '请用自己的话讲清：这个概念背后的核心直觉是什么？它解决了什么问题？',
  EduStepKind.derivation =>
    hasBoundaryTraps ? '请用自己的话讲清：为什么这一步成立？中间的关键因果与必须守住的前提条件是什么？' : '请用自己的话讲清：为什么这一步成立？中间的关键因果链条是什么？',
  EduStepKind.result => '请用自己的话讲清：这个结论为什么必然成立？如果打破边界条件会在哪里失效？',
  EduStepKind.note => '请用自己的话讲清：为什么这里容易踩坑？应该如何检查边界前提？',
  EduStepKind.hint || EduStepKind.check => '请不看板书，用自己的话讲清这一步的推理脉络与成立条件。',
};

/// Extracts domain/edge/precondition traps from prose and optional LaTeX formula.
List<String> extractBoundaryTraps(String text, {String? formula}) {
  final traps = <String>[];
  final seen = <String>{};

  void addTrap(String canonical) {
    final clean = canonical.trim();
    if (clean.isEmpty) return;
    final key = _normalizeMathKey(clean);
    if (seen.add(key)) traps.add(clean);
  }

  final rawCombined = '$text\n${formula ?? ''}';
  final normalizedMath = _normalizeMathSymbols(rawCombined);

  // 1. Explicit algebraic inequalities & non-zero conditions (e.g. x != 0, x > 0, |x| < 1).
  final explicitPattern = RegExp(
    r'(?:\|[a-zA-Z0-9_\-\s]+\||det\s*\([^)]+\)|[a-zA-Z](?:\s*[\-\+]\s*[a-zA-Z0-9]+)?)\s*(?:≠|!=|≥|>=|≤|<=|>|<)\s*-?[a-zA-Z0-9]+',
  );
  for (final match in explicitPattern.allMatches(normalizedMath)) {
    final expr = _prettyCondition(match.group(0)!);
    // Skip trivial pure numeric comparisons or long artifacts.
    if (expr.length >= 3 && expr.length <= 20 && RegExp(r'[a-zA-Z]').hasMatch(expr)) {
      addTrap(expr);
    }
  }

  // 2. Implicit domain conditions from formulas: denominators, logs, square roots.
  if (formula != null && formula.trim().isNotEmpty) {
    final normFormula = _normalizeMathSymbols(formula);
    for (final denom in _extractLatexDenominators(formula)) {
      final cleanDenom = _stripLatexNoise(denom);
      if (cleanDenom.isNotEmpty &&
          cleanDenom.length <= 12 &&
          !_isDifferentialDenominator(cleanDenom) &&
          RegExp(r'[a-zA-Z]').hasMatch(cleanDenom) &&
          !_hasNonZeroConditionFor(traps, cleanDenom)) {
        addTrap('$cleanDenom ≠ 0');
      }
    }
    // Simple slash denominators like 1/x or 1/(x-1).
    final slashDenom = RegExp(r'/\s*\(?([a-zA-Z](?:\s*[\-\+]\s*[a-zA-Z0-9]+)?)\)?(?![a-zA-Z0-9])');
    for (final m in slashDenom.allMatches(normFormula)) {
      final d = m.group(1)!.trim();
      if (_isDifferentialDenominator(d)) continue;
      if (!_hasNonZeroConditionFor(traps, d)) {
        addTrap('$d ≠ 0');
      }
    }
    // Logarithms ln(x), log(x) -> x > 0.
    final logPattern = RegExp(r'\\?(?:ln|log)(?:_\{?[^)\s}]+\}?)?\s*\(\s*([a-zA-Z](?:\s*[\-\+]\s*[a-zA-Z0-9]+)?)\s*\)');
    for (final m in logPattern.allMatches(normFormula)) {
      final arg = m.group(1)!.trim();
      if (!_hasPositiveConditionFor(traps, arg)) {
        addTrap('$arg > 0');
      }
    }
    // Square root \sqrt{x} / sqrt(x) -> x ≥ 0.
    final sqrtPattern = RegExp(r'(?:\\sqrt\{([^}]+)\}|sqrt\(\s*([^)]+)\s*\))');
    for (final m in sqrtPattern.allMatches(formula)) {
      final arg = _stripLatexNoise(m.group(1) ?? m.group(2) ?? '');
      if (arg.isNotEmpty &&
          arg.length <= 12 &&
          RegExp(r'[a-zA-Z]').hasMatch(arg) &&
          !_hasNonNegativeConditionFor(traps, arg)) {
        addTrap('$arg ≥ 0');
      }
    }
  }

  // 3. Domain & theorem precondition vocabulary (Chinese & English).
  final lowerText = text.toLowerCase();
  for (final spec in _boundaryKeywordSpecs) {
    final matched = spec.triggers.any((t) => _containsTrigger(text, lowerText, t));
    if (matched) {
      // Avoid duplicating "分母不为0" if an explicit "x ≠ 0" was already extracted.
      if (spec.canonical == '分母不为0' && traps.any((t) => t.contains('≠ 0') || t.contains('!= 0'))) {
        continue;
      }
      // Only emit generic "边界条件" when no concrete domain/theorem trap was already extracted.
      if (spec.canonical == '边界条件' && traps.isNotEmpty) {
        continue;
      }
      addTrap(spec.canonical);
    }
  }

  return traps.take(6).toList();
}

/// Extracts high-signal technical concepts from step title, body, why, and formula.
List<String> extractKeyConcepts({required String title, required String body, String? why, String? formula}) {
  final concepts = <String>[];
  final seen = <String>{};

  void addConcept(String raw) {
    final clean = raw.trim();
    if (clean.length < 2 || clean.length > 18) return;
    if (_conceptStopwords.contains(clean.toLowerCase())) return;
    final key = clean.toLowerCase();
    if (seen.add(key)) concepts.add(clean);
  }

  final combined = '$title\n$body\n${why ?? ''}';
  final lowerCombined = combined.toLowerCase();

  // 1. Domain academic concept dictionary matches.
  for (final term in _academicConceptLexicon) {
    if (term.codeUnits.every((c) => c < 128)) {
      if (RegExp('\\b${RegExp.escape(term.toLowerCase())}\\b').hasMatch(lowerCombined)) {
        addConcept(term);
      }
    } else if (combined.contains(term)) {
      addConcept(term);
    }
  }

  // 2. Quoted or emphasized concepts in prose.
  final quotedPattern = RegExp(r'[「《“]([^」》”\n]{2,14})[」》”]|\*\*([^*\n]{2,14})\*\*');
  for (final m in quotedPattern.allMatches(combined)) {
    final term = (m.group(1) ?? m.group(2) ?? '').trim();
    if (term.isNotEmpty && !term.contains(' ') && !_isGenericStepHeading(term)) {
      addConcept(term);
    }
  }

  // 3. Clean phrases from the step title.
  final cleanedTitle = title
      .replaceAll(RegExp(r'^第\s*[0-9一二三四五六七八九十]+\s*[步关题节]\s*[：:·.\-\s]*'), '')
      .replaceAll(RegExp(r'^(?:步骤|Step|Part)\s*\d+\s*[：:·.\-\s]*', caseSensitive: false), '');
  for (final seg in cleanedTitle.split(RegExp(r'[：:·—\-（()）、，,与和及\s]+'))) {
    final s = seg.trim();
    if (s.length >= 2 && s.length <= 12 && !_isGenericStepHeading(s)) {
      addConcept(s);
    }
  }

  // 4. Distinctive named formula identifiers if concept count is still sparse.
  if (concepts.length < 3 && formula != null && formula.trim().isNotEmpty) {
    if (formula.contains(r'\int') || formula.contains('∫')) addConcept('积分');
    if (formula.contains(r'\lim')) addConcept('极限');
    if (formula.contains(r'\sum') || formula.contains('∑')) addConcept('求和');
    if (formula.contains("f'") || formula.contains(r'\frac{d')) addConcept('导数');
    if (formula.contains('det')) addConcept('行列式');
  }

  return concepts.take(7).toList();
}

/// Detects unjustified hand-waving / shortcut phrases in student prose.
List<String> detectHandWavingPhrases(String text) {
  final detected = <String>[];
  final seen = <String>{};

  void record(String phrase) {
    if (seen.add(phrase.toLowerCase())) detected.add(phrase);
  }

  // Split into sentence-like clauses so negation and immediate justification
  // are scoped locally rather than masked by unrelated sentences.
  final clauses = text.split(RegExp(r'[。！？!?\n;；]+'));
  for (final clause in clauses) {
    final trimmed = clause.trim();
    if (trimmed.isEmpty) continue;
    final lowerClause = trimmed.toLowerCase();

    for (final phrase in _blatantHandWavePhrases) {
      final hitIdx = _findPhraseIndex(trimmed, lowerClause, phrase);
      if (hitIdx < 0) continue;
      if (_isNegatedBefore(trimmed, lowerClause, hitIdx)) continue;
      record(phrase);
    }

    for (final phrase in _softHandWavePhrases) {
      final hitIdx = _findPhraseIndex(trimmed, lowerClause, phrase);
      if (hitIdx < 0) continue;
      if (_isNegatedBefore(trimmed, lowerClause, hitIdx)) continue;
      // Soft markers ("显然", "clearly") are tolerated ONLY when immediately
      // backed in the same sentence by a causal explanation of >= 14 prose units.
      final after = trimmed.substring(hitIdx + phrase.length);
      final hasLocalReason =
          _detectCausalConnectors(after).isNotEmpty && _measureProse(after, const []).effectiveProseUnits >= 14;
      if (!hasLocalReason) {
        record(phrase);
      }
    }
  }

  return detected;
}

// ---------------------------------------------------------------------------
// Internal Matching & NLP Utilities
// ---------------------------------------------------------------------------

final class _ProseMetrics {
  const _ProseMetrics({
    required this.rawProseUnits,
    required this.effectiveProseUnits,
    required this.mathTokenCount,
    required this.hasFormulaSignals,
  });

  final int rawProseUnits;
  final int effectiveProseUnits;
  final int mathTokenCount;
  final bool hasFormulaSignals;
}

_ProseMetrics _measureProse(String text, List<String> handWaves) {
  final cjkMatches = RegExp(r'[\u4E00-\u9FFF]').allMatches(text).length;
  final englishWords = RegExp(r'[a-zA-Z]{3,}')
      .allMatches(text)
      .map((m) => m.group(0)!.toLowerCase())
      .where((w) => !_mathFunctionTokens.contains(w))
      .length;
  final rawProse = cjkMatches + englishWords * 2;

  var scrubbed = text;
  for (final phrase in handWaves) {
    scrubbed = scrubbed.replaceAll(RegExp(RegExp.escape(phrase), caseSensitive: false), ' ');
  }
  final effCjk = RegExp(r'[\u4E00-\u9FFF]').allMatches(scrubbed).length;
  final effEng = RegExp(r'[a-zA-Z]{3,}')
      .allMatches(scrubbed)
      .map((m) => m.group(0)!.toLowerCase())
      .where((w) => !_mathFunctionTokens.contains(w))
      .length;
  final effectiveProse = effCjk + effEng * 2;

  final mathOps = RegExp(r'[=+\-*/^_<>≠≤≥∫∑∂→⇒∈∞≈\\$]').allMatches(text).length;
  final singleVars = RegExp(r"(?<![a-zA-Z])[a-zA-Z]'?(?![a-zA-Z])").allMatches(text).length;
  final digits = RegExp(r'\d+').allMatches(text).length;
  final mathTokenCount = mathOps + singleVars + digits;

  final hasEquation = RegExp(
    r"(?:[a-zA-Z0-9\)\]}'ξ]\s*[=≠≤≥<>→⇒]\s*[a-zA-Z0-9\(\[\-\\]|[a-zA-Z]'\s*\([^)]+\)|\\(?:frac|int|sum|lim|sqrt)|[∫∑∂])",
  ).hasMatch(text);
  final hasFormulaSignals = hasEquation || mathOps >= 3;

  return _ProseMetrics(
    rawProseUnits: rawProse,
    effectiveProseUnits: effectiveProse,
    mathTokenCount: mathTokenCount,
    hasFormulaSignals: hasFormulaSignals,
  );
}

bool _isCopiedFormulaOnly({
  required String text,
  required _ProseMetrics metrics,
  required int causalCount,
  String? referenceFormula,
}) {
  if (!metrics.hasFormulaSignals) return false;
  if (metrics.effectiveProseUnits < 10) return true;
  if (causalCount == 0 && metrics.effectiveProseUnits < 18 && metrics.mathTokenCount >= metrics.effectiveProseUnits) {
    return true;
  }
  if (referenceFormula != null && referenceFormula.trim().isNotEmpty) {
    final normText = _normalizeMathKey(text);
    final normRef = _normalizeMathKey(referenceFormula);
    if (normRef.length >= 4 && normText.contains(normRef) && metrics.effectiveProseUnits < 14 && causalCount == 0) {
      return true;
    }
  }
  return false;
}

bool _isNearTitleEcho(String text, String title) {
  final cleanText = text.replaceAll(RegExp(r'[\s，。！？,.!?:：；;「」《》"“”()（）]'), '').toLowerCase();
  final cleanTitle = title.replaceAll(RegExp(r'[\s，。！？,.!?:：；;「」《》"“”()（）]'), '').toLowerCase();
  if (cleanTitle.length < 3 || cleanText.isEmpty) return false;
  return cleanText == cleanTitle || (cleanText.contains(cleanTitle) && cleanText.length <= cleanTitle.length + 5);
}

List<String> _detectCausalConnectors(String text) {
  final found = <String>[];
  final seen = <String>{};
  final lower = text.toLowerCase();
  for (final conn in _causalConnectors) {
    if (_containsTrigger(text, lower, conn) && seen.add(conn)) {
      found.add(conn);
    }
  }
  return found;
}

bool _hasBoundaryFraming(String text) {
  final lower = text.toLowerCase();
  for (final kw in _boundaryFramingKeywords) {
    if (_containsTrigger(text, lower, kw)) return true;
  }
  return false;
}

// Without spaces a two-character term may straddle two unrelated words.
// Require plausible edges on both sides (punctuation, linking words or predicates)
// for each occurrence, including aliases and the roots of longer terms.
final _shortHanTerm = RegExp(r'^[\u4E00-\u9FFF]{2}$');
final _beforeTerm = RegExp(r'[^\u4E00-\u9FFF]|[的与和或及是为用由把将求得对从在若当让有该其于阶偏上内下且不需使以取算到]');
final _afterTerm = RegExp(
  r'[^\u4E00-\u9FFF]|[的与和或及是为在有能可会等于时就法越且则并应不需]|'
  r'表示|描述|衡量|反映|意味着|对应|刻画|代表|说明|存在|函数|运算|公式|定理|性质|定义|可以|需要',
);

bool _matchesConcept(String explanation, String concept) {
  final lowerExp = explanation.toLowerCase();
  bool matches(String term) {
    if (term.isEmpty) return false;
    if (!_shortHanTerm.hasMatch(term)) {
      if (RegExp(r'^\w+$').hasMatch(term)) return _containsTrigger(explanation, lowerExp, term);
      return lowerExp.contains(term.toLowerCase());
    }
    return term
        .allMatches(explanation)
        .any(
          (m) =>
              (m.start == 0 || _beforeTerm.matchAsPrefix(explanation, m.start - 1) != null) &&
              (m.end == explanation.length || _afterTerm.matchAsPrefix(explanation, m.end) != null),
        );
  }

  if (matches(concept)) return true;
  if (concept.length >= 4 && RegExp(r'^[\u4E00-\u9FFF]+$').hasMatch(concept)) {
    // A longer fragment such as 中值定理 remains meaningful even when
    // the last two characters alone are a generic term like 定理.
    final roots = [
      if (concept.length > 4) ...[concept.substring(0, 4), concept.substring(concept.length - 4)],
      concept.substring(0, 2),
      concept.substring(concept.length - 2),
    ];
    if (roots.any((term) => !_conceptStopwords.contains(term) && matches(term))) return true;
  }
  return _conceptAliases[concept.toLowerCase()]?.any(matches) ?? false;
}

// A counterexample may negate a condition after a correct statement of it.
// Check each occurrence separately, including aliases such as 可微 and 光滑.
final _boundaryNegation = RegExp(
  r"(?:不|非|未|不是|不能|未必|不一定|不满足|不具有|"
  r"(?:不必|无须|无需|不用|不需(?:要)?|不要求|不保证|没(?:有)?必要|没有要求)(?:函数)?(?:在[开闭]?区间[内上]?)?(?:满足|保证)?|"
  r"\b(?:not|never|non-?|no need to|without|isn't|aren't)(?:\s+(?:be|necessarily|require|assume))?)\s*$",
  caseSensitive: false,
);

bool _hasAffirmedMatch(String text, RegExp pattern) {
  var start = 0;
  for (final match in pattern.allMatches(text)) {
    if (!_boundaryNegation.hasMatch(text.substring(start, match.start))) return true;
    start = match.end;
  }
  return false;
}

bool _matchesBoundaryTrap(String explanation, String trap) {
  final text = _normalizeMathSymbols(explanation).replaceAll(RegExp(r'[\$\{\}]'), '');
  final condition = _normalizeMathSymbols(trap).replaceAll(RegExp(r'[\s\$\{\}]'), '');
  if (condition.isEmpty) return false;
  if (RegExp(r'[<>≠≥≤]').hasMatch(condition)) {
    // Keep variable tokens intact: x > 0 is not ax > 0, nor a claim about y.
    String literal(String value) => value.split('').map(RegExp.escape).join(r'\s*');
    final forms = [literal(condition)];
    final zero = RegExp(r'^(.+)([≠>≥])0$').firstMatch(condition);
    if (zero != null) {
      final lhs = literal(zero.group(1)!);
      final op = zero.group(2)!;
      final reverse = const {'≠': '≠', '>': '<', '≥': '≤'}[op]!;
      forms.add('0\\s*$reverse\\s*$lhs');
      final predicate = switch (op) {
        '≠' => r'(?:不(?:能)?(?:为|等于)\s*[0零]|非零|non-?zero|not zero|cannot be zero)',
        '>' => r'(?:(?:严格)?大于\s*[0零]|正数|[为是]正|(?:strictly )?positive|greater than (?:zero|0))',
        _ => r'(?:非负|(?:大于等于|不小于)\s*[0零]|不能为负|non-?negative)',
      };
      const linking = r'\s*(?:必须|应当|应|需)?(?:为|是|is\b|must be\b)?\s*';
      forms.add('$lhs$linking$predicate');
    }
    final pattern = RegExp(r'(?<![\w.+*/-])(?:' + forms.join('|') + r')(?!\w|\.\d)');
    return _hasAffirmedMatch(text, pattern);
  }

  final terms = [trap];
  for (final spec in _boundaryKeywordSpecs) {
    if (spec.canonical == trap) {
      terms.addAll(spec.studentSynonyms);
      break;
    }
  }
  // Consume the longest phrase first so a negated "相互独立" cannot match again as "独立".
  terms.sort((a, b) => b.length.compareTo(a.length));
  final alternatives = terms.map((term) {
    final escaped = RegExp.escape(term);
    return term.codeUnits.every((c) => c < 128) ? '\\b$escaped\\b' : escaped;
  });
  return _hasAffirmedMatch(text, RegExp(alternatives.join('|'), caseSensitive: false));
}

// Keep the diagnostic, AI prompt and restored attempt history in sync.
// Never introduce an answer hint alongside an independent pass.
String? _namedConcepts(List<String> missed, int clarity, bool passed) =>
    !passed && clarity < 80 && missed.isNotEmpty ? missed.take(3).join('、') : null;

const String _independentPassBulletPrefix = '讲得很扎实';
const String _legacyIndependentPassBulletPrefix = '逻辑闭环扎实';

List<String> _buildFeedbackBullets({
  required bool peekedReference,
  required EduFeynmanDiagnosticFlag? hint,
  required List<String> detectedHandWaves,
  required List<String> missedBoundaries,
  required bool copiedFormulaOnly,
  required bool tooBrief,
  required String? namedConcepts,
  required bool passedIndependently,
}) {
  final bullets = <String>[];
  if (peekedReference) {
    bullets.add('这一步看过原板书，得分上限 69 分且不算独立讲透；建议合上板书换个角度重讲。');
  } else if (hint != null) {
    bullets.add(hint.guidance);
  }
  if (detectedHandWaves.isNotEmpty) {
    bullets.add('检测到跳步套话（${detectedHandWaves.map((p) => '「$p」').join('、')}）：请删掉省略词，补出中间因果推导。');
  }
  if (missedBoundaries.isNotEmpty) {
    bullets.add('遗漏关键前提或边界条件：${missedBoundaries.join('、')}。试着补一句"如果违背该条件会怎样失效"。');
  }
  if (copiedFormulaOnly) {
    bullets.add('当前主要是抄写式子与符号，缺少直觉翻译；请用自然语言讲清各项代表什么含义。');
  }
  if (tooBrief) {
    bullets.add('阐述篇幅或因果链条偏简略，建议用"因为… / 本质上… / 所以…"把推理讲透。');
  }
  if (namedConcepts != null) {
    bullets.add('可进一步解释核心概念：$namedConcepts。');
  }
  if (passedIndependently) {
    bullets.add('$_independentPassBulletPrefix！核心直觉、边界条件和推导过程都到位了，这一步独立讲透。');
  }
  return bullets;
}

String _normalizeMathSymbols(String input) => input
    .replaceAll(r'\neq', '≠')
    .replaceAll(r'\ne', '≠')
    .replaceAll('!=', '≠')
    .replaceAll(r'\geq', '≥')
    .replaceAll(r'\ge', '≥')
    .replaceAll('>=', '≥')
    .replaceAll(r'\leq', '≤')
    .replaceAll(r'\le', '≤')
    .replaceAll('<=', '≤')
    .replaceAll(r'\gt', '>')
    .replaceAll(r'\lt', '<');

String _normalizeMathKey(String input) =>
    _normalizeMathSymbols(input).replaceAll(RegExp(r'[\s\$\{\}]'), '').toLowerCase();

String _prettyCondition(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').replaceAllMapped(RegExp(r'\s*(≠|≥|≤|>|<)\s*'), (m) => ' ${m.group(1)} ').trim();

String _stripLatexNoise(String input) => input
    .replaceAll(RegExp(r'\\(?:left|right|mathrm|mathbf|text)\b'), '')
    .replaceAll('{', '')
    .replaceAll('}', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<String> _extractLatexDenominators(String formula) {
  final denoms = <String>[];
  var cursor = 0;
  while (cursor < formula.length) {
    final idx = formula.indexOf(r'\frac', cursor);
    if (idx < 0) break;
    var pos = idx + 5;
    while (pos < formula.length && formula[pos] == ' ') {
      pos++;
    }
    final numEnd = _readBracedGroupEnd(formula, pos);
    if (numEnd < 0) {
      cursor = idx + 5;
      continue;
    }
    pos = numEnd;
    while (pos < formula.length && formula[pos] == ' ') {
      pos++;
    }
    final denomEnd = _readBracedGroupEnd(formula, pos);
    if (denomEnd < 0) {
      cursor = numEnd;
      continue;
    }
    denoms.add(formula.substring(pos + 1, denomEnd - 1));
    cursor = denomEnd;
  }
  return denoms;
}

int _readBracedGroupEnd(String text, int start) {
  if (start >= text.length || text[start] != '{') return -1;
  var depth = 0;
  for (var i = start; i < text.length; i++) {
    if (text[i] == '{') {
      depth++;
    } else if (text[i] == '}') {
      depth--;
      if (depth == 0) return i + 1;
    }
  }
  return -1;
}

bool _isDifferentialDenominator(String denom) {
  final compact = denom.replaceAll(' ', '');
  return RegExp(r'^(?:d[a-zA-Z](?:\^\d+)?|\\partial[a-zA-Z](?:\^\d+)?|∂[a-zA-Z](?:\^\d+)?|d\\(?:theta|phi|tau|xi))$')
      .hasMatch(compact);
}

bool _hasNonZeroConditionFor(List<String> traps, String variable) {
  final key = _normalizeMathKey(variable);
  return traps.any((t) {
    final k = _normalizeMathKey(t);
    return k.contains('$key≠0') || k.contains('$key>0');
  });
}

bool _hasPositiveConditionFor(List<String> traps, String variable) {
  final key = _normalizeMathKey(variable);
  return traps.any((t) => _normalizeMathKey(t).contains('$key>0'));
}

bool _hasNonNegativeConditionFor(List<String> traps, String variable) {
  final key = _normalizeMathKey(variable);
  return traps.any((t) {
    final k = _normalizeMathKey(t);
    return k.contains('$key≥0') || k.contains('$key>0');
  });
}

bool _containsTrigger(String original, String lower, String trigger) {
  if (trigger.codeUnits.every((c) => c < 128)) {
    return RegExp('\\b${RegExp.escape(trigger.toLowerCase())}\\b').hasMatch(lower);
  }
  return original.contains(trigger);
}

int _findPhraseIndex(String original, String lower, String phrase) {
  if (phrase.codeUnits.every((c) => c < 128)) {
    final match = RegExp('\\b${RegExp.escape(phrase.toLowerCase())}\\b').firstMatch(lower);
    return match?.start ?? -1;
  }
  return original.indexOf(phrase);
}

bool _isNegatedBefore(String original, String lower, int hitIndex) {
  final start = math.max(0, hitIndex - 10);
  final prefix = original.substring(start, hitIndex);
  final lowerPrefix = lower.substring(start, hitIndex);
  const zhNegators = ['不是', '不能说', '不要说', '不能', '不要', '并非', '绝非', '别说', '切忌', '不是靠', '不能只'];
  if (zhNegators.any(prefix.contains)) return true;
  const enNegators = ['not ', 'never ', "don't ", 'do not ', 'cannot ', "can't ", 'avoid '];
  if (enNegators.any(lowerPrefix.contains)) return true;
  return false;
}

bool _isGenericStepHeading(String text) {
  const generic = {'原题', '推导', '结论', '提示', '总结', '直觉', '易错点', '自检', '分析', '解答', '证明', '步骤', '示例', '例题', '关键步骤', '核心步骤'};
  return generic.contains(text);
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

int _intVal(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.round();
  return 0;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Curated Domain Dictionaries (Pure Offline, Zero Dependencies)
// ---------------------------------------------------------------------------

final class _BoundaryKeywordSpec {
  const _BoundaryKeywordSpec({required this.canonical, required this.triggers, required this.studentSynonyms});

  final String canonical;
  final List<String> triggers;
  final List<String> studentSynonyms;
}

const List<_BoundaryKeywordSpec> _boundaryKeywordSpecs = [
  _BoundaryKeywordSpec(
    canonical: '连续',
    triggers: ['连续', 'continuous', 'continuity'],
    studentSynonyms: ['连续', '不断开', '没有间断', '无间断点', 'continuous', 'continuity'],
  ),
  _BoundaryKeywordSpec(
    canonical: '可导',
    triggers: ['可导', '可微', 'differentiable', 'differentiability'],
    studentSynonyms: ['可导', '可微', '导数存在', '光滑', '无尖点', 'differentiable'],
  ),
  _BoundaryKeywordSpec(
    canonical: '收敛',
    triggers: ['收敛', 'convergent', 'convergence', 'converge'],
    studentSynonyms: ['收敛', '趋于有限', '极限存在', '不发散', 'convergent', 'convergence', 'converge'],
  ),
  _BoundaryKeywordSpec(
    canonical: '正定',
    triggers: ['正定', 'positive definite'],
    studentSynonyms: ['正定', '特征值全正', '特征值大于0', '特征值都大于0', 'positive definite'],
  ),
  _BoundaryKeywordSpec(
    canonical: '可逆/满秩',
    triggers: ['可逆', '满秩', '非奇异', '行列式不为0', '行列式不为零', 'invertible', 'full rank', 'non-singular'],
    studentSynonyms: ['可逆', '满秩', '非奇异', '行列式不为0', '行列式不为零', '行列式非零', 'invertible', 'full rank', 'non-singular'],
  ),
  _BoundaryKeywordSpec(
    canonical: '独立',
    triggers: ['相互独立', '独立同分布', '独立事件', '独立性', '独立', 'independent', 'i.i.d'],
    studentSynonyms: ['独立', '互不影响', '相互独立', '独立性', 'independent', 'i.i.d'],
  ),
  _BoundaryKeywordSpec(
    canonical: '互斥',
    triggers: ['互斥', '不相容', 'mutually exclusive'],
    studentSynonyms: ['互斥', '不相容', '不同时发生', '交集为空', 'mutually exclusive'],
  ),
  _BoundaryKeywordSpec(
    canonical: '单调',
    triggers: ['单调', 'monotonic', 'monotone'],
    studentSynonyms: ['单调', '严格递增', '严格递减', '只增不减', 'monotonic', 'monotone'],
  ),
  _BoundaryKeywordSpec(
    canonical: '有界',
    triggers: ['有界', 'bounded'],
    studentSynonyms: ['有界', '上下界', '不超过某个常数', 'bounded'],
  ),
  _BoundaryKeywordSpec(
    canonical: '分母不为0',
    triggers: ['分母不为0', '分母不为零', '分母非零', '除数不为0', '除数不能为0', 'nonzero denominator'],
    studentSynonyms: ['分母不为0', '分母不为零', '分母不能为0', '分母不能为零', '不为0', '不为零', '非零', 'nonzero', 'non-zero'],
  ),
  _BoundaryKeywordSpec(
    canonical: '非负权',
    triggers: ['非负权', '无负权边', '边权非负', 'non-negative weight'],
    studentSynonyms: ['非负权', '无负权', '边权非负', '权重非负', '没有负边', 'non-negative'],
  ),
  _BoundaryKeywordSpec(
    canonical: '无环',
    triggers: ['无环', '有向无环', 'acyclic', 'dag'],
    studentSynonyms: ['无环', '没有环', '有向无环', 'acyclic', 'dag'],
  ),
  _BoundaryKeywordSpec(
    canonical: '有序',
    triggers: ['有序', '排好序', '已排序', 'sorted'],
    studentSynonyms: ['有序', '单调有序', '排好序', '已排序', 'sorted'],
  ),
  _BoundaryKeywordSpec(
    canonical: '边界条件',
    triggers: ['边界条件', '边界情况', '边界', 'boundary condition', 'edge case'],
    studentSynonyms: ['边界', '端点', '临界', '极端情况', 'boundary', 'edge case'],
  ),
  _BoundaryKeywordSpec(
    canonical: '孤立系统/无外力',
    triggers: ['孤立系统', '合外力为零', '合外力为0', '无外力', '保守场'],
    studentSynonyms: ['孤立系统', '无外力', '合外力为零', '合外力为0', '外力不做功', '保守场', '守恒条件'],
  ),
];

const List<String> _blatantHandWavePhrases = [
  '直接套公式',
  '套公式',
  '套用公式',
  '代入公式即可',
  '直接代入即可',
  '直接用公式',
  '背公式',
  '记住就行',
  '同理可得',
  '易知',
  '易得',
  '易见',
  '略去证明',
  '不难证明',
  '众所周知',
  '照搬公式',
  '反正就是',
  'obviously',
  'trivially',
  'just plug in',
  'plug in the formula',
  'just use the formula',
  'it is easy to see',
  'easy to see',
  'by inspection',
  'needless to say',
  'similarly we get',
  'trivially follows',
];

const List<String> _softHandWavePhrases = [
  '显然',
  '显而易见',
  '不难发现',
  '不难看出',
  '自然成立',
  '理所当然',
  '毋庸置疑',
  'clearly',
  'self-evident',
];

const List<String> _causalConnectors = [
  '因为',
  '由于',
  '所以',
  '因此',
  '从而',
  '意味着',
  '本质上',
  '核心在于',
  '直觉上',
  '几何意义',
  '物理意义',
  '换句话说',
  '也就是说',
  '导致',
  '使得',
  '于是',
  '之所以',
  '原因',
  '推导出',
  '可以推出',
  '反过来',
  '如果',
  '那么',
  '当且仅当',
  '否则',
  '反例',
  '前提',
  '保证',
  '说明',
  '代表',
  '表示',
  '对应',
  'because',
  'therefore',
  'since',
  'thus',
  'hence',
  'essentially',
  'intuitively',
  'geometrically',
  'physically',
  'in other words',
  'means that',
  'implies',
  'leads to',
  'otherwise',
  'provided that',
  'requires',
];

const List<String> _boundaryFramingKeywords = [
  '前提',
  '条件',
  '边界',
  '定义域',
  '取值范围',
  '区间',
  '端点',
  '反例',
  '失效',
  '不成立',
  '否则',
  '除非',
  '只有当',
  '当且仅当',
  '限制',
  '假设',
  'domain',
  'condition',
  'boundary',
  'precondition',
  'counterexample',
  'otherwise',
  'fails',
  'requires',
];

const List<String> _academicConceptLexicon = [
  '拉格朗日中值定理',
  '罗尔定理',
  '柯西中值定理',
  '费马引理',
  '洛必达法则',
  '泰勒展开',
  '链式法则',
  '分部积分',
  '牛顿莱布尼茨',
  '中值定理',
  '切线斜率',
  '割线斜率',
  '变化率',
  '局部线性化',
  '辅助函数',
  '微元',
  '导数',
  '微分',
  '积分',
  '极限',
  '斜率',
  '切线',
  '割线',
  '对数',
  '指数',
  '特征值',
  '特征向量',
  '行列式',
  '线性变换',
  '线性无关',
  '正交投影',
  '内积',
  '矩阵',
  '向量',
  '投影',
  '条件概率',
  '全概率公式',
  '贝叶斯',
  '数学期望',
  '方差',
  '协方差',
  '正态分布',
  '大数定律',
  '中心极限定理',
  '概率密度',
  '似然',
  '先验',
  '后验',
  '傅里叶变换',
  '拉普拉斯变换',
  '卷积',
  '采样定理',
  '频谱',
  '动量守恒',
  '能量守恒',
  '牛顿定律',
  '梯度',
  '散度',
  '旋度',
  '动态规划',
  '状态转移',
  '时间复杂度',
  '空间复杂度',
  '二分查找',
  '最短路',
  '贪心',
  '递归',
  '化学平衡',
  '吉布斯自由能',
  '氧化还原',
  '边际效用',
  '供需平衡',
  'derivative',
  'integral',
  'gradient',
  'eigenvalue',
  'determinant',
  'probability',
  'variance',
  'bayesian',
  'momentum',
  'entropy',
  'complexity',
  'logarithm',
];

const Map<String, List<String>> _conceptAliases = {
  '导数': ['变化率', '切线斜率', '求导', '导函数', 'derivative'],
  '切线斜率': ['切线', '斜率', '导数', 'tangent'],
  '割线斜率': ['割线', '平均变化率', '端点连线', 'secant'],
  '积分': ['面积', '累加', '微元求和', 'integral'],
  '极限': ['趋近', '无限逼近', 'limit'],
  '对数': ['ln', 'log', 'logarithm'],
  '特征值': ['伸缩倍数', '缩放因子', 'eigenvalue'],
  '行列式': ['面积缩放', '体积缩放', 'det', 'determinant'],
  '条件概率': ['给定', '已知条件下', '样本空间缩小'],
  '贝叶斯': ['先验', '后验', '似然', 'bayes'],
};

const Set<String> _mathFunctionTokens = {
  'sin',
  'cos',
  'tan',
  'cot',
  'sec',
  'csc',
  'log',
  'exp',
  'lim',
  'det',
  'max',
  'min',
  'inf',
  'sup',
  'arg',
  'mod',
  'gcd',
  'lcm',
  'sqrt',
  'frac',
  'sum',
  'int',
  'prod',
  'cdot',
  'left',
  'right',
  'text',
  'mathrm',
  'mathbf',
  'vec',
  'hat',
  'bar',
  'neq',
  'leq',
  'geq',
  'approx',
  'infty',
  'alpha',
  'beta',
  'gamma',
  'delta',
  'theta',
  'lambda',
  'sigma',
  'omega',
  'phi',
  'psi',
  'eps',
  'epsilon',
  'rho',
  'tau',
};

const Set<String> _conceptStopwords = {
  '问题',
  '答案',
  '步骤',
  '方法',
  '过程',
  '结论',
  '思路',
  '公式',
  '性质',
  '定理',
  '计算',
  '求解',
  'step',
  'part',
  'note',
  'hint',
  'result',
};
