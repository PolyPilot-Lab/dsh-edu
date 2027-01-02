// Pure-Dart past-paper topic piles, 15s first-step intuition gauge with
// prerequisite auto-skip, deadline- & risk-weighted dependency-closed cram
// knapsack planner, and atomic host-scoped plan persistence for DSH-EDU.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:path_provider/path_provider.dart';

import 'edu_bookshelf_model.dart';
import 'edu_bookshelf_store.dart' show EduPersistenceQueue;
import 'edu_exam_splitter.dart';

/// Current persisted JSON schema version for [EduExamPlanStore].
const int eduExamPlanSchemaVersion = 1;

/// Honest provenance statement attached to every program-counted topic summary.
const String kEduTopicPilesHonestyNote = '次数由导入真题实际统计，不押题，不预测未来考题。';

/// Default non-leaking first-step prompt shown on a 15-second intuition card.
String buildEduFirstStepPrompt(String topic) {
  final clean = topic.trim();
  return clean.isEmpty ? '看到这类题，第一步做什么？' : '看到「$clean」这类题，第一步做什么？';
}

/// Default non-leaking first-step lifeline hint when the source paper has no
/// explicit hint. Never discloses answers or worked solutions.
String buildEduDefaultFirstStepHint(String topic) {
  final clean = topic.trim();
  if (clean.isEmpty) return '先圈出题干已知条件与待求量，再写出第一步核心定义或关系式。';
  return '先识别「$clean」对应的核心条件或定理，把第一步关系式写出来再往下推。';
}

/// Converts a multi-day or single-session duration preset (in calendar minutes)
/// into a realistic review study budget in minutes for UI defaults.
///
/// Single-session presets (`<= 6 小时`) map 1:1; multi-day cycles (`1 天 / 2 天 / 1 周`)
/// convert to sustainable study hours instead of assuming 24h nonstop cramming.
int recommendedStudyBudgetMinutesForTier(int tierMinutes) {
  if (tierMinutes <= 0) return 30;
  if (tierMinutes < 1440) return tierMinutes;
  final days = (tierMinutes / 1440).round().clamp(1, 14);
  if (days == 1) return 240;
  if (days == 2) return 480;
  return (days * 150).clamp(240, 1200);
}

// ---------------------------------------------------------------------------
// 1. Deterministic Printed-Page Shift Voter (ported from split-exam.mjs)
// ---------------------------------------------------------------------------

final _kBarePageNumberRe = RegExp(r'^(?:-\s*)?(\d{1,4})(?:\s*-)?$');
final _kChinesePageNumberRe = RegExp(r'^第\s*(\d{1,4})\s*页(?:\s*共\s*\d+\s*页)?$');
final _kEnglishPageNumberRe = RegExp(r'^Page\s+(\d{1,4})(?:\s+of\s+\d+)?$', caseSensitive: false);
final _kIsoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:$|[T ])');

/// Median-voted offset between 1-based PDF sheet index and printed page number:
/// `printedPage = pdfPage - shift`.
final class EduPrintedPageShift {
  const EduPrintedPageShift({
    required this.shift,
    required this.confidence,
    required this.votes,
  });

  static const zero = EduPrintedPageShift(shift: 0, confidence: 0.0, votes: 0);

  final int shift;

  /// Fraction of valid votes agreeing with the median [shift], rounded to 2 dp.
  final double confidence;

  /// Number of valid `(pdfPage, printedPage)` votes considered.
  final int votes;

  /// Converts a 1-based [pdfPage] to its printed page number, or `null` for
  /// front-matter pages so negative or zero page numbers are never emitted.
  int? printedPageFor(int pdfPage) {
    if (pdfPage < 1) return null;
    final printed = pdfPage - shift;
    return printed >= 1 ? printed : null;
  }

  /// Formats provenance matching `runtime/edu-opt/split-exam.mjs`.
  String formatSourceRef({required int sheetStart, required int sheetEnd}) {
    final start = printedPageFor(sheetStart);
    final end = printedPageFor(sheetEnd);
    if (start == null || end == null) {
      return sheetStart == sheetEnd
          ? 'front-matter (sheet $sheetStart)'
          : 'front-matter (sheets $sheetStart-$sheetEnd)';
    }
    return start == end
        ? 'p.$start (sheet $sheetStart)'
        : 'p.$start-$end (sheets $sheetStart-$sheetEnd)';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPrintedPageShift &&
          shift == other.shift &&
          confidence == other.confidence &&
          votes == other.votes;

  @override
  int get hashCode => Object.hash(shift, confidence, votes);

  @override
  String toString() => 'EduPrintedPageShift(shift: $shift, confidence: $confidence, votes: $votes)';
}

/// Computes the deterministic median offset voter `shift = pdfPage - printedPage`
/// from explicit `(pdfPage, printedPage)` pairs.
///
/// Mirrors `computePageShift` in `runtime/edu-opt/split-exam.mjs`: filters out
/// non-positive or out-of-range page numbers (`1..2000`), sorts offsets, picks
/// `offsets[offsets.length ~/ 2]`, and reports exact agreement confidence.
EduPrintedPageShift computePrintedPageShift(List<({int pdfPage, int printedPage})> pairs) {
  final offsets = <int>[];
  for (final pair in pairs) {
    if (pair.pdfPage < 1 || pair.printedPage < 1 || pair.printedPage > 2000) continue;
    offsets.add(pair.pdfPage - pair.printedPage);
  }
  if (offsets.isEmpty) return EduPrintedPageShift.zero;
  offsets.sort();
  final shift = offsets[offsets.length ~/ 2];
  var agreeing = 0;
  for (final offset in offsets) {
    if (offset == shift) agreeing++;
  }
  final confidence = (agreeing / offsets.length * 100).round() / 100.0;
  return EduPrintedPageShift(shift: shift, confidence: confidence, votes: offsets.length);
}

/// Extracts `(pdfPage, printedPage)` header/footer candidates from raw per-page
/// text strings, mirroring `computePageShift` in `runtime/edu-opt/split-exam.mjs`.
List<({int pdfPage, int printedPage})> extractPrintedPagePairs(List<String> pages) {
  final pairs = <({int pdfPage, int printedPage})>[];
  for (var i = 0; i < pages.length; i++) {
    final sheet = i + 1;
    final raw = pages[i].trim();
    if (raw.isEmpty) continue;
    final lines = [
      for (final line in raw.split(RegExp(r'\r?\n')))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (lines.isEmpty) continue;
    final candidates = lines.length == 1 ? [lines.first] : [lines.first, lines.last];
    for (final line in candidates) {
      final match =
          _kBarePageNumberRe.firstMatch(line) ??
          _kChinesePageNumberRe.firstMatch(line) ??
          _kEnglishPageNumberRe.firstMatch(line);
      if (match == null) continue;
      final printed = int.tryParse(match.group(1)!);
      if (printed != null && printed >= 1 && printed <= 2000) {
        pairs.add((pdfPage: sheet, printedPage: printed));
        break;
      }
    }
  }
  return List.unmodifiable(pairs);
}

/// Convenience helper computing [EduPrintedPageShift] directly from page texts.
EduPrintedPageShift computePrintedPageShiftFromPages(List<String> pages) =>
    computePrintedPageShift(extractPrintedPagePairs(pages));

// ---------------------------------------------------------------------------
// 2. Program-Counted Past-Paper Topic Piles
// ---------------------------------------------------------------------------

/// Answer-free reference to one question counted inside an [EduTopicPile].
final class EduTopicQuestionRef {
  const EduTopicQuestionRef({
    required this.questionId,
    required this.paperId,
    required this.sourceFile,
    required this.numberLabel,
    required this.pageLabel,
    required this.stemPreview,
    this.points,
    this.hint,
  });

  final String questionId;
  final String paperId;
  final String sourceFile;
  final String numberLabel;
  final String pageLabel;

  /// Strictly derived from [EduParsedQuestion.studentStem] — never contains
  /// masked answers or worked explanations.
  final String stemPreview;
  final double? points;

  /// Optional non-leaking hint from the source question.
  final String? hint;

  Map<String, Object?> toJson() => {
    'questionId': questionId,
    'paperId': paperId,
    'sourceFile': sourceFile,
    'numberLabel': numberLabel,
    'pageLabel': pageLabel,
    'stemPreview': stemPreview,
    if (points != null) 'points': points,
    if (hint != null && hint!.trim().isNotEmpty) 'hint': hint,
  };

  static EduTopicQuestionRef? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final questionId = _nonEmptyString(raw['questionId']);
    final paperId = _nonEmptyString(raw['paperId']);
    if (questionId == null || paperId == null) return null;
    return EduTopicQuestionRef(
      questionId: questionId,
      paperId: paperId,
      sourceFile: _stringOrEmpty(raw['sourceFile']),
      numberLabel: _stringOrEmpty(raw['numberLabel']),
      pageLabel: _stringOrEmpty(raw['pageLabel']),
      stemPreview: _stringOrEmpty(raw['stemPreview']),
      points: _parseNonNegativeDouble(raw['points']),
      hint: _nonEmptyString(raw['hint']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduTopicQuestionRef &&
          questionId == other.questionId &&
          paperId == other.paperId &&
          sourceFile == other.sourceFile &&
          numberLabel == other.numberLabel &&
          pageLabel == other.pageLabel &&
          stemPreview == other.stemPreview &&
          points == other.points &&
          hint == other.hint;

  @override
  int get hashCode =>
      Object.hash(questionId, paperId, sourceFile, numberLabel, pageLabel, stemPreview, points, hint);
}

/// One deterministic topic pile counted across imported past papers.
final class EduTopicPile {
  const EduTopicPile({
    required this.id,
    required this.topic,
    required this.questionCount,
    required this.paperCount,
    required this.totalPoints,
    required this.questionRefs,
    required this.isHighFrequency,
  });

  final String id;
  final String topic;
  final int questionCount;
  final int paperCount;
  final double totalPoints;
  final List<EduTopicQuestionRef> questionRefs;

  /// True strictly when the topic actually appeared more than once (`> 1`).
  final bool isHighFrequency;

  List<String> get questionIds => [for (final ref in questionRefs) ref.questionId];

  Map<String, Object?> toJson() => {
    'id': id,
    'topic': topic,
    'questionCount': questionCount,
    'paperCount': paperCount,
    'totalPoints': totalPoints,
    'questionRefs': [for (final ref in questionRefs) ref.toJson()],
    'isHighFrequency': isHighFrequency,
  };

  static EduTopicPile? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final topic = _nonEmptyString(raw['topic']);
    if (topic == null) return null;
    final id = _nonEmptyString(raw['id']) ?? _topicIdOf(topic);
    final refs = <EduTopicQuestionRef>[];
    if (raw['questionRefs'] case final List rawRefs) {
      for (final item in rawRefs) {
        final parsed = EduTopicQuestionRef.tryFromJson(item);
        if (parsed != null) refs.add(parsed);
      }
    }
    return _buildPileFromRefs(id: id, topic: topic, refs: refs);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduTopicPile &&
          id == other.id &&
          topic == other.topic &&
          questionCount == other.questionCount &&
          paperCount == other.paperCount &&
          totalPoints == other.totalPoints &&
          isHighFrequency == other.isHighFrequency &&
          _listEquals(questionRefs, other.questionRefs);

  @override
  int get hashCode =>
      Object.hash(id, topic, questionCount, paperCount, totalPoints, isHighFrequency, Object.hashAll(questionRefs));
}

/// Complete program-counted past-paper topic pile breakdown.
final class EduTopicPileSummary {
  const EduTopicPileSummary({
    required this.piles,
    this.looseQuestionIds = const [],
    required this.totalQuestions,
    required this.totalPapers,
    this.honestyNote = kEduTopicPilesHonestyNote,
  });

  static const empty = EduTopicPileSummary(
    piles: [],
    looseQuestionIds: [],
    totalQuestions: 0,
    totalPapers: 0,
  );

  final List<EduTopicPile> piles;
  final List<String> looseQuestionIds;
  final int totalQuestions;
  final int totalPapers;

  /// Explicit anti-prediction note surfaced in UI and persisted snapshots.
  final String honestyNote;

  /// Returns a view retaining only high-frequency piles (`questionCount > 1`).
  EduTopicPileSummary onlyHighFrequency() => EduTopicPileSummary(
    piles: List.unmodifiable([for (final p in piles) if (p.isHighFrequency) p]),
    looseQuestionIds: looseQuestionIds,
    totalQuestions: totalQuestions,
    totalPapers: totalPapers,
    honestyNote: honestyNote,
  );

  Map<String, Object?> toJson() => {
    'piles': [for (final pile in piles) pile.toJson()],
    'looseQuestionIds': looseQuestionIds,
    'totalQuestions': totalQuestions,
    'totalPapers': totalPapers,
    'honestyNote': honestyNote,
  };

  static EduTopicPileSummary? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final piles = <EduTopicPile>[];
    if (raw['piles'] case final List rawPiles) {
      for (final item in rawPiles) {
        final parsed = EduTopicPile.tryFromJson(item);
        if (parsed != null) piles.add(parsed);
      }
    }
    final loose = switch (raw['looseQuestionIds']) {
      final List list => List<String>.unmodifiable(list.whereType<String>()),
      _ => const <String>[],
    };
    final totalQuestions = _parseNonNegativeInt(raw['totalQuestions']) ??
        {for (final p in piles) ...p.questionIds, ...loose}.length;
    final totalPapers = _parseNonNegativeInt(raw['totalPapers']) ??
        {for (final p in piles) for (final ref in p.questionRefs) ref.paperId}.length;
    final note = _nonEmptyString(raw['honestyNote']) ?? kEduTopicPilesHonestyNote;
    return EduTopicPileSummary(
      piles: List.unmodifiable(_sortedPiles(piles)),
      looseQuestionIds: loose,
      totalQuestions: totalQuestions,
      totalPapers: totalPapers,
      honestyNote: note,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduTopicPileSummary &&
          totalQuestions == other.totalQuestions &&
          totalPapers == other.totalPapers &&
          honestyNote == other.honestyNote &&
          _listEquals(piles, other.piles) &&
          _listEquals(looseQuestionIds, other.looseQuestionIds);

  @override
  int get hashCode =>
      Object.hash(totalQuestions, totalPapers, honestyNote, Object.hashAll(piles), Object.hashAll(looseQuestionIds));
}

/// Counts deterministic topic piles directly across imported [EduMaterialRecord]
/// past papers using [eduQuestionsFromRecord].
///
/// Strictly counts historical occurrences in the provided materials; never
/// fabricates exam probabilities or future-question predictions.
EduTopicPileSummary countPastPaperTopicPiles(
  List<EduMaterialRecord> materials, {
  Map<String, List<String>>? topicAssignmentsByQuestionId,
  Map<String, String>? manualTopicOverrides,
  bool highFrequencyOnly = false,
}) {
  final tagged = <({String paperId, EduParsedQuestion question})>[];
  final seenQuestionIds = <String>{};
  for (final material in materials) {
    final paperId = material.id.trim().isNotEmpty ? material.id.trim() : material.fileName.trim();
    for (final q in eduQuestionsFromRecord(material)) {
      if (seenQuestionIds.add(q.id)) {
        tagged.add((paperId: paperId.isEmpty ? 'paper' : paperId, question: q));
      }
    }
  }
  return _countTopicPilesInternal(
    tagged,
    topicAssignmentsByQuestionId: topicAssignmentsByQuestionId,
    manualTopicOverrides: manualTopicOverrides,
    highFrequencyOnly: highFrequencyOnly,
  );
}

/// Counts deterministic topic piles across an already-extracted list of
/// [EduParsedQuestion]s (e.g. from [EduSprintSubjectOption.questions]).
EduTopicPileSummary countTopicPilesFromQuestions(
  List<EduParsedQuestion> questions, {
  Map<String, List<String>>? topicAssignmentsByQuestionId,
  Map<String, String>? manualTopicOverrides,
  bool highFrequencyOnly = false,
}) {
  final tagged = <({String paperId, EduParsedQuestion question})>[];
  final seenQuestionIds = <String>{};
  for (final q in questions) {
    if (!seenQuestionIds.add(q.id)) continue;
    final paperId = q.sourceFile.trim().isNotEmpty ? q.sourceFile.trim() : 'paper';
    tagged.add((paperId: paperId, question: q));
  }
  return _countTopicPilesInternal(
    tagged,
    topicAssignmentsByQuestionId: topicAssignmentsByQuestionId,
    manualTopicOverrides: manualTopicOverrides,
    highFrequencyOnly: highFrequencyOnly,
  );
}

/// Counts deterministic topic piles from imported [materials], falling back to
/// already-extracted [questions] whenever [materials] contain no parsed questions
/// (e.g., scanned PDFs or lecture notes alongside pending ledger items).
EduTopicPileSummary countExamTopicPiles({
  List<EduMaterialRecord> materials = const [],
  List<EduParsedQuestion> questions = const [],
  Map<String, List<String>>? topicAssignmentsByQuestionId,
  Map<String, String>? manualTopicOverrides,
  bool highFrequencyOnly = false,
}) {
  if (materials.isNotEmpty) {
    final fromMaterials = countPastPaperTopicPiles(
      materials,
      topicAssignmentsByQuestionId: topicAssignmentsByQuestionId,
      manualTopicOverrides: manualTopicOverrides,
      highFrequencyOnly: highFrequencyOnly,
    );
    if (fromMaterials.piles.isNotEmpty) return fromMaterials;
  }
  if (questions.isNotEmpty) {
    return countTopicPilesFromQuestions(
      questions,
      topicAssignmentsByQuestionId: topicAssignmentsByQuestionId,
      manualTopicOverrides: manualTopicOverrides,
      highFrequencyOnly: highFrequencyOnly,
    );
  }
  return EduTopicPileSummary.empty;
}

EduTopicPileSummary _countTopicPilesInternal(
  List<({String paperId, EduParsedQuestion question})> tagged, {
  Map<String, List<String>>? topicAssignmentsByQuestionId,
  Map<String, String>? manualTopicOverrides,
  required bool highFrequencyOnly,
}) {
  if (tagged.isEmpty) return EduTopicPileSummary.empty;

  final refsByKey = <String, List<EduTopicQuestionRef>>{};
  final labelByKey = <String, String>{};
  final assignedIds = <String>{};
  final allPapers = <String>{};

  for (final entry in tagged) {
    final q = entry.question;
    allPapers.add(entry.paperId);

    final topics = <String>[];
    final seenTopicKeys = <String>{};
    final override = manualTopicOverrides?[q.id]?.trim();
    if (override != null && override.isNotEmpty) {
      topics.add(override);
      seenTopicKeys.add(_topicKeyOf(override));
    } else if (topicAssignmentsByQuestionId != null) {
      final rawTopics = topicAssignmentsByQuestionId[q.id] ?? const <String>[];
      for (final raw in rawTopics) {
        final clean = raw.trim();
        final key = _topicKeyOf(clean);
        if (clean.isNotEmpty && seenTopicKeys.add(key)) {
          topics.add(clean);
          if (topics.length >= 2) break;
        }
      }
    } else {
      final fallback = q.topic.trim();
      if (fallback.isNotEmpty) topics.add(fallback);
    }

    if (topics.isEmpty) continue;
    assignedIds.add(q.id);

    final ref = EduTopicQuestionRef(
      questionId: q.id,
      paperId: entry.paperId,
      sourceFile: q.sourceFile,
      numberLabel: q.numberLabel,
      pageLabel: q.pageLabel,
      stemPreview: _compactStemPreview(q.studentStem),
      points: q.points,
      hint: q.hint,
    );

    for (final topic in topics) {
      final key = _topicKeyOf(topic);
      labelByKey.putIfAbsent(key, () => topic);
      final bucket = refsByKey.putIfAbsent(key, () => <EduTopicQuestionRef>[]);
      if (bucket.every((existing) => existing.questionId != ref.questionId)) {
        bucket.add(ref);
      }
    }
  }

  final piles = _sortedPiles([
    for (final entry in refsByKey.entries)
      _buildPileFromRefs(id: _topicIdOf(entry.key), topic: labelByKey[entry.key]!, refs: entry.value),
  ]);

  final loose = List<String>.unmodifiable([
    for (final entry in tagged)
      if (!assignedIds.contains(entry.question.id)) entry.question.id,
  ]);

  final full = EduTopicPileSummary(
    piles: List.unmodifiable(piles),
    looseQuestionIds: loose,
    totalQuestions: tagged.length,
    totalPapers: allPapers.length,
  );
  return highFrequencyOnly ? full.onlyHighFrequency() : full;
}

/// Manually moves a question from its current pile(s) into [targetTopic],
/// recomputing all counts, paper counts, point totals, high-frequency flags,
/// and deterministic pile ordering.
EduTopicPileSummary moveQuestionBetweenPiles(
  EduTopicPileSummary summary, {
  required String questionId,
  required String targetTopic,
  String? fromTopic,
}) {
  final cleanTarget = targetTopic.trim();
  final cleanFrom = fromTopic?.trim();
  if (cleanTarget.isEmpty || questionId.trim().isEmpty) return summary;
  final targetKey = _topicKeyOf(cleanTarget);
  final fromKey = cleanFrom == null || cleanFrom.isEmpty ? null : _topicKeyOf(cleanFrom);
  if (fromKey != null && fromKey == targetKey) return summary;

  EduTopicQuestionRef? movedRef;
  for (final pile in summary.piles) {
    if (fromKey != null && _topicKeyOf(pile.topic) != fromKey) continue;
    for (final ref in pile.questionRefs) {
      if (ref.questionId == questionId) {
        movedRef = ref;
        break;
      }
    }
    if (movedRef != null) break;
  }
  if (movedRef == null) return summary;

  final updatedRefsByKey = <String, List<EduTopicQuestionRef>>{};
  final labelByKey = <String, String>{};
  for (final pile in summary.piles) {
    final pileKey = _topicKeyOf(pile.topic);
    final shouldRemove = fromKey == null || pileKey == fromKey;
    final kept = shouldRemove
        ? [for (final ref in pile.questionRefs) if (ref.questionId != questionId) ref]
        : List<EduTopicQuestionRef>.of(pile.questionRefs);
    if (kept.isNotEmpty) {
      labelByKey.putIfAbsent(pileKey, () => pile.topic);
      final bucket = updatedRefsByKey.putIfAbsent(pileKey, () => <EduTopicQuestionRef>[]);
      for (final ref in kept) {
        if (bucket.every((existing) => existing.questionId != ref.questionId)) {
          bucket.add(ref);
        }
      }
    }
  }

  labelByKey.putIfAbsent(targetKey, () => cleanTarget);
  final targetBucket = updatedRefsByKey.putIfAbsent(targetKey, () => <EduTopicQuestionRef>[]);
  if (targetBucket.every((existing) => existing.questionId != movedRef!.questionId)) {
    targetBucket.add(movedRef);
  }

  final nextPiles = _sortedPiles([
    for (final entry in updatedRefsByKey.entries)
      _buildPileFromRefs(id: _topicIdOf(entry.key), topic: labelByKey[entry.key]!, refs: entry.value),
  ]);
  final nextLoose = List<String>.unmodifiable([
    for (final id in summary.looseQuestionIds)
      if (id != questionId) id,
  ]);
  final distinctPapers = <String>{
    for (final pile in nextPiles)
      for (final ref in pile.questionRefs) ref.paperId,
  };

  return EduTopicPileSummary(
    piles: List.unmodifiable(nextPiles),
    looseQuestionIds: nextLoose,
    totalQuestions: math.max(summary.totalQuestions, {for (final p in nextPiles) ...p.questionIds, ...nextLoose}.length),
    totalPapers: math.max(summary.totalPapers, distinctPapers.length),
    honestyNote: summary.honestyNote,
  );
}

EduTopicPile _buildPileFromRefs({
  required String id,
  required String topic,
  required List<EduTopicQuestionRef> refs,
}) {
  final papers = <String>{};
  var points = 0.0;
  for (final ref in refs) {
    papers.add(ref.paperId);
    final p = ref.points;
    if (p != null && p.isFinite && p > 0) points += p;
  }
  return EduTopicPile(
    id: id,
    topic: topic,
    questionCount: refs.length,
    paperCount: papers.length,
    totalPoints: points,
    questionRefs: List.unmodifiable(refs),
    isHighFrequency: refs.length > 1,
  );
}

List<EduTopicPile> _sortedPiles(List<EduTopicPile> piles) {
  final copy = List<EduTopicPile>.of(piles);
  copy.sort((a, b) {
    final byCount = b.questionCount.compareTo(a.questionCount);
    if (byCount != 0) return byCount;
    final byPapers = b.paperCount.compareTo(a.paperCount);
    if (byPapers != 0) return byPapers;
    final byPoints = b.totalPoints.compareTo(a.totalPoints);
    if (byPoints != 0) return byPoints;
    return a.topic.compareTo(b.topic);
  });
  return copy;
}

String _topicKeyOf(String topic) => topic.trim().toLowerCase();

String _topicIdOf(String topic) {
  final normalized = _topicKeyOf(topic);
  final digest = sha256.convert(utf8.encode(normalized)).toString().substring(0, 12);
  return 'topic_$digest';
}

String _compactStemPreview(String studentStem) {
  final collapsed = studentStem.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= 120) return collapsed;
  return '${collapsed.substring(0, 119)}…';
}

// ---------------------------------------------------------------------------
// 3. 15s First-Step Intuition Gauge with Prerequisite Auto-Skip
// ---------------------------------------------------------------------------

/// Self-reported first-step intuition state for one topic block.
enum EduGaugeStatus {
  /// Remembers the opening step clearly (`2 min` review cost, `0.25` gain).
  kept('还记得', 2, 2, 0.25),

  /// Partial recall / hesitant first step (`6 min` review cost, `0.65` gain).
  rusty('有点忘', 6, 6, 0.65),

  /// Blank on the first step (`12 min` standard / `18 min` zero-base, `1.0` gain).
  lost('忘光了', 12, 18, 1.0),

  /// Confirmed out of scope for this exam (`0 min`, excluded from route).
  out('不考', 0, 0, 0.0);

  const EduGaugeStatus(
    this.label,
    this.standardCostMinutes,
    this.zeroBaseCostMinutes,
    this.gain,
  );

  final String label;
  final int standardCostMinutes;
  final int zeroBaseCostMinutes;
  final double gain;

  int costMinutes({bool zeroBaseMode = false}) =>
      zeroBaseMode ? zeroBaseCostMinutes : standardCostMinutes;

  static EduGaugeStatus? tryParse(Object? raw) => switch (raw) {
    'kept' => kept,
    'rusty' => rusty,
    'lost' => lost,
    'out' => out,
    _ => null,
  };
}

/// One gaugeable concept/topic block for the 15-second first-step check and
/// cram route knapsack.
final class EduGaugeBlock {
  const EduGaugeBlock({
    required this.id,
    required this.topic,
    required this.points,
    required this.paperCount,
    required this.firstStepPrompt,
    required this.firstStepHint,
    this.prerequisites = const [],
    this.status,
    this.skippedByPrerequisiteId,
    this.manuallyOverridden = false,
    this.questionIds = const [],
  });

  final String id;
  final String topic;

  /// Explicit point total from source papers (`0` when unstated in papers).
  final double points;
  final int paperCount;
  final String firstStepPrompt;

  /// Calm non-leaking first-step cue retained even when the block is deferred.
  final String firstStepHint;

  /// Prerequisite block IDs that should be understood before this block.
  final List<String> prerequisites;

  /// Current intuition status, or `null` before the student answers.
  final EduGaugeStatus? status;

  /// Non-null only when auto-marked [EduGaugeStatus.lost] because a prerequisite
  /// block is [EduGaugeStatus.lost].
  final String? skippedByPrerequisiteId;

  /// True when the learner explicitly reclassified this block via
  /// [reclassifyBlock], protecting it from later prerequisite auto-skip.
  final bool manuallyOverridden;

  final List<String> questionIds;

  bool get isAutoSkipped => skippedByPrerequisiteId != null;

  int costMinutes({bool zeroBaseMode = false}) =>
      (status ?? EduGaugeStatus.rusty).costMinutes(zeroBaseMode: zeroBaseMode);

  EduGaugeBlock copyWith({
    String? id,
    String? topic,
    double? points,
    int? paperCount,
    String? firstStepPrompt,
    String? firstStepHint,
    List<String>? prerequisites,
    EduGaugeStatus? status,
    bool clearStatus = false,
    String? skippedByPrerequisiteId,
    bool clearSkippedBy = false,
    bool? manuallyOverridden,
    List<String>? questionIds,
  }) => EduGaugeBlock(
    id: id ?? this.id,
    topic: topic ?? this.topic,
    points: points ?? this.points,
    paperCount: paperCount ?? this.paperCount,
    firstStepPrompt: firstStepPrompt ?? this.firstStepPrompt,
    firstStepHint: firstStepHint ?? this.firstStepHint,
    prerequisites: prerequisites == null ? this.prerequisites : List.unmodifiable(prerequisites),
    status: clearStatus ? null : (status ?? this.status),
    skippedByPrerequisiteId: clearSkippedBy ? null : (skippedByPrerequisiteId ?? this.skippedByPrerequisiteId),
    manuallyOverridden: manuallyOverridden ?? this.manuallyOverridden,
    questionIds: questionIds == null ? this.questionIds : List.unmodifiable(questionIds),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'topic': topic,
    'points': points,
    'paperCount': paperCount,
    'firstStepPrompt': firstStepPrompt,
    'firstStepHint': firstStepHint,
    if (prerequisites.isNotEmpty) 'prerequisites': prerequisites,
    if (status != null) 'status': status!.name,
    if (skippedByPrerequisiteId != null) 'skippedByPrerequisiteId': skippedByPrerequisiteId,
    if (manuallyOverridden) 'manuallyOverridden': true,
    if (questionIds.isNotEmpty) 'questionIds': questionIds,
  };

  static EduGaugeBlock? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _nonEmptyString(raw['id']);
    final topic = _nonEmptyString(raw['topic']);
    if (id == null || topic == null) return null;
    return EduGaugeBlock(
      id: id,
      topic: topic,
      points: _parseNonNegativeDouble(raw['points']) ?? 0.0,
      paperCount: _parseNonNegativeInt(raw['paperCount']) ?? 0,
      firstStepPrompt: _nonEmptyString(raw['firstStepPrompt']) ?? buildEduFirstStepPrompt(topic),
      firstStepHint: _nonEmptyString(raw['firstStepHint']) ?? buildEduDefaultFirstStepHint(topic),
      prerequisites: switch (raw['prerequisites']) {
        final List list => List<String>.unmodifiable(list.whereType<String>()),
        _ => const [],
      },
      status: EduGaugeStatus.tryParse(raw['status']),
      skippedByPrerequisiteId: _nonEmptyString(raw['skippedByPrerequisiteId']),
      manuallyOverridden: raw['manuallyOverridden'] == true,
      questionIds: switch (raw['questionIds']) {
        final List list => List<String>.unmodifiable(list.whereType<String>()),
        _ => const [],
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduGaugeBlock &&
          id == other.id &&
          topic == other.topic &&
          points == other.points &&
          paperCount == other.paperCount &&
          firstStepPrompt == other.firstStepPrompt &&
          firstStepHint == other.firstStepHint &&
          status == other.status &&
          skippedByPrerequisiteId == other.skippedByPrerequisiteId &&
          manuallyOverridden == other.manuallyOverridden &&
          _listEquals(prerequisites, other.prerequisites) &&
          _listEquals(questionIds, other.questionIds);

  @override
  int get hashCode => Object.hash(
    id,
    topic,
    points,
    paperCount,
    firstStepPrompt,
    firstStepHint,
    status,
    skippedByPrerequisiteId,
    manuallyOverridden,
    Object.hashAll(prerequisites),
    Object.hashAll(questionIds),
  );
}

/// Builds initial [EduGaugeBlock]s from program-counted [EduTopicPileSummary],
/// optionally preserving prior gauge answers by block ID or topic name.
List<EduGaugeBlock> buildGaugeBlocksFromPiles(
  EduTopicPileSummary summary, {
  Map<String, List<String>> prerequisitesByTopic = const {},
  Map<String, String> firstStepHintsByTopic = const {},
  List<EduGaugeBlock> existingBlocks = const [],
}) {
  // Collapse any duplicate-key piles (e.g. legacy persisted snapshots with
  // mixed-case topics) so every gauge block has a unique normalized ID.
  final mergedPiles = <EduTopicPile>[];
  final refsByKey = <String, List<EduTopicQuestionRef>>{};
  final labelByKey = <String, String>{};
  final idByKey = <String, String>{};
  final keyOrder = <String>[];
  for (final pile in summary.piles) {
    final key = _topicKeyOf(pile.topic);
    if (!refsByKey.containsKey(key)) {
      keyOrder.add(key);
      labelByKey[key] = pile.topic;
      idByKey[key] = pile.id.trim().isNotEmpty ? pile.id : _topicIdOf(key);
      refsByKey[key] = <EduTopicQuestionRef>[];
    }
    final bucket = refsByKey[key]!;
    for (final ref in pile.questionRefs) {
      if (bucket.every((existing) => existing.questionId != ref.questionId)) {
        bucket.add(ref);
      }
    }
  }
  for (final key in keyOrder) {
    mergedPiles.add(_buildPileFromRefs(id: idByKey[key]!, topic: labelByKey[key]!, refs: refsByKey[key]!));
  }

  final idByTopicKey = <String, String>{
    for (final pile in mergedPiles) _topicKeyOf(pile.topic): pile.id,
  };
  final existingById = {for (final b in existingBlocks) b.id: b};
  final existingByTopicKey = {for (final b in existingBlocks) _topicKeyOf(b.topic): b};
  final prereqsByKey = <String, List<String>>{
    for (final entry in prerequisitesByTopic.entries) _topicKeyOf(entry.key): entry.value,
  };
  final hintsByKey = <String, String>{
    for (final entry in firstStepHintsByTopic.entries) _topicKeyOf(entry.key): entry.value,
  };

  return List<EduGaugeBlock>.unmodifiable([
    for (final pile in mergedPiles)
      () {
        final topicKey = _topicKeyOf(pile.topic);
        final prior = existingById[pile.id] ?? existingByTopicKey[topicKey];
        final hasExplicitPrereqs =
            prerequisitesByTopic.containsKey(pile.topic) ||
            prerequisitesByTopic.containsKey(pile.id) ||
            prereqsByKey.containsKey(topicKey);
        final rawPrereqs = hasExplicitPrereqs
            ? (prerequisitesByTopic[pile.topic] ??
                  prerequisitesByTopic[pile.id] ??
                  prereqsByKey[topicKey] ??
                  const <String>[])
            : (prior?.prerequisites ?? const <String>[]);
        final resolvedPrereqs = <String>[];
        for (final p in rawPrereqs) {
          final resolved = idByTopicKey[_topicKeyOf(p)] ?? p;
          if (resolved != pile.id && !resolvedPrereqs.contains(resolved)) {
            resolvedPrereqs.add(resolved);
          }
        }
        String? sourceHint;
        for (final ref in pile.questionRefs) {
          final candidate = ref.hint?.trim();
          if (candidate != null && candidate.isNotEmpty) {
            sourceHint = candidate;
            break;
          }
        }
        final hint =
            firstStepHintsByTopic[pile.topic]?.trim() ??
            firstStepHintsByTopic[pile.id]?.trim() ??
            hintsByKey[topicKey]?.trim() ??
            sourceHint ??
            prior?.firstStepHint ??
            buildEduDefaultFirstStepHint(pile.topic);
        return EduGaugeBlock(
          id: pile.id,
          topic: pile.topic,
          points: pile.totalPoints,
          paperCount: pile.paperCount,
          firstStepPrompt: prior?.firstStepPrompt ?? buildEduFirstStepPrompt(pile.topic),
          firstStepHint: hint.isEmpty ? buildEduDefaultFirstStepHint(pile.topic) : hint,
          prerequisites: List.unmodifiable(resolvedPrereqs),
          status: prior?.status,
          skippedByPrerequisiteId: prior?.skippedByPrerequisiteId,
          manuallyOverridden: prior?.manuallyOverridden ?? false,
          questionIds: List.unmodifiable(pile.questionIds),
        );
      }(),
  ]);
}

/// Result of evaluating 15s first-step gauge answers with prerequisite skip.
final class EduGaugeEvaluation {
  const EduGaugeEvaluation({
    required this.blocks,
    required this.orderedBlocks,
    required this.autoSkippedIds,
    required this.nextPendingBlock,
  });

  /// Updated blocks in the caller's original order.
  final List<EduGaugeBlock> blocks;

  /// Updated blocks sorted prerequisite-first for step-by-step questioning.
  final List<EduGaugeBlock> orderedBlocks;

  /// IDs of blocks currently auto-marked [EduGaugeStatus.lost] via a prerequisite.
  final Set<String> autoSkippedIds;

  /// Next unanswered block in prerequisite-first order, or `null` when complete.
  final EduGaugeBlock? nextPendingBlock;

  bool get isComplete => nextPendingBlock == null;

  int get answeredCount => blocks.where((b) => b.status != null).length;

  Map<EduGaugeStatus, int> get countsByStatus {
    final counts = <EduGaugeStatus, int>{
      for (final status in EduGaugeStatus.values) status: 0,
    };
    for (final block in blocks) {
      if (block.status case final s?) {
        counts[s] = counts[s]! + 1;
      }
    }
    return Map.unmodifiable(counts);
  }
}

/// Applies [answers] to [blocks] and propagates prerequisite auto-skip:
/// whenever any prerequisite block is [EduGaugeStatus.lost], non-overridden
/// dependent blocks without a manual answer automatically skip as
/// [EduGaugeStatus.lost] with `skippedByPrerequisiteId` recorded.
///
/// Cycles in prerequisite links terminate safely via fixed-point iteration.
EduGaugeEvaluation evaluateGaugeWithPrereqSkip({
  required List<EduGaugeBlock> blocks,
  Map<String, EduGaugeStatus> answers = const {},
  Set<String> manualOverrideIds = const {},
}) {
  if (blocks.isEmpty) {
    return const EduGaugeEvaluation(
      blocks: [],
      orderedBlocks: [],
      autoSkippedIds: {},
      nextPendingBlock: null,
    );
  }

  final byId = <String, EduGaugeBlock>{};
  final orderIds = <String>[];
  for (final block in blocks) {
    if (byId.containsKey(block.id)) continue;
    orderIds.add(block.id);
    if (answers.containsKey(block.id)) {
      final explicit = answers[block.id]!;
      byId[block.id] = block.copyWith(
        status: explicit,
        clearSkippedBy: true,
        manuallyOverridden: block.manuallyOverridden || manualOverrideIds.contains(block.id),
      );
    } else if (manualOverrideIds.contains(block.id) && !block.manuallyOverridden) {
      byId[block.id] = block.copyWith(manuallyOverridden: true);
    } else {
      byId[block.id] = block;
    }
  }

  // First clear stale auto-skips so reverting a prerequisite from `lost` to
  // `kept`/`rusty` cleanly restores previously auto-skipped dependents.
  for (final id in orderIds) {
    final current = byId[id]!;
    if (current.skippedByPrerequisiteId != null && !current.manuallyOverridden && !answers.containsKey(id)) {
      byId[id] = current.copyWith(clearStatus: true, clearSkippedBy: true);
    }
  }

  // Fixed-point propagation of `lost` prerequisites across transitive chains.
  var changed = true;
  var guard = 0;
  final maxPasses = orderIds.length + 1;
  while (changed && guard < maxPasses) {
    changed = false;
    guard++;
    for (final id in orderIds) {
      final current = byId[id]!;
      if (current.manuallyOverridden || answers.containsKey(id)) continue;
      if (current.status != null && current.skippedByPrerequisiteId == null) continue;

      String? lostPrereqId;
      for (final prereqId in current.prerequisites) {
        final prereq = byId[prereqId];
        if (prereq != null && prereq.status == EduGaugeStatus.lost) {
          lostPrereqId = prereqId;
          break;
        }
      }
      if (lostPrereqId != null &&
          (current.status != EduGaugeStatus.lost || current.skippedByPrerequisiteId != lostPrereqId)) {
        byId[id] = current.copyWith(
          status: EduGaugeStatus.lost,
          skippedByPrerequisiteId: lostPrereqId,
        );
        changed = true;
      }
    }
  }

  final updated = List<EduGaugeBlock>.unmodifiable([for (final id in orderIds) byId[id]!]);
  final ordered = _topologicalSortBlocks(updated);
  final autoSkipped = Set<String>.unmodifiable({
    for (final block in updated)
      if (block.skippedByPrerequisiteId != null) block.id,
  });
  EduGaugeBlock? nextPending;
  for (final block in ordered) {
    if (block.status == null) {
      nextPending = block;
      break;
    }
  }

  return EduGaugeEvaluation(
    blocks: updated,
    orderedBlocks: ordered,
    autoSkippedIds: autoSkipped,
    nextPendingBlock: nextPending,
  );
}

/// Manually reclassifies [blockId] to [status], clearing any prior auto-skip
/// marker and protecting the block from future auto-skip overrides, then
/// re-evaluates prerequisite propagation for dependent blocks.
EduGaugeEvaluation reclassifyBlock(
  List<EduGaugeBlock> blocks, {
  required String blockId,
  required EduGaugeStatus status,
}) => evaluateGaugeWithPrereqSkip(
  blocks: blocks,
  answers: {blockId: status},
  manualOverrideIds: {blockId},
);

/// Deterministic prerequisite-first topological ordering (Kahn's algorithm with
/// original-index tie breaking and graceful cycle fallback).
List<EduGaugeBlock> _topologicalSortBlocks(List<EduGaugeBlock> blocks) {
  if (blocks.length <= 1) return List.unmodifiable(blocks);
  final indexById = <String, int>{for (var i = 0; i < blocks.length; i++) blocks[i].id: i};
  final byId = <String, EduGaugeBlock>{for (final b in blocks) b.id: b};
  final inDegree = <String, int>{for (final b in blocks) b.id: 0};
  final dependents = <String, List<String>>{for (final b in blocks) b.id: []};

  for (final block in blocks) {
    final seenPrereqs = <String>{};
    for (final prereqId in block.prerequisites) {
      if (prereqId == block.id || !byId.containsKey(prereqId) || !seenPrereqs.add(prereqId)) {
        continue;
      }
      dependents[prereqId]!.add(block.id);
      inDegree[block.id] = inDegree[block.id]! + 1;
    }
  }

  final ready = <String>[
    for (final b in blocks)
      if (inDegree[b.id] == 0) b.id,
  ];
  final sorted = <EduGaugeBlock>[];
  final emitted = <String>{};

  while (ready.isNotEmpty) {
    ready.sort((a, b) => indexById[a]!.compareTo(indexById[b]!));
    final currentId = ready.removeAt(0);
    if (!emitted.add(currentId)) continue;
    sorted.add(byId[currentId]!);
    for (final depId in dependents[currentId]!) {
      final nextDeg = inDegree[depId]! - 1;
      inDegree[depId] = nextDeg;
      if (nextDeg == 0) ready.add(depId);
    }
  }

  // Append any cyclic components deterministically in caller order.
  for (final block in blocks) {
    if (emitted.add(block.id)) sorted.add(block);
  }
  return List.unmodifiable(sorted);
}

// ---------------------------------------------------------------------------
// 4. Deadline- & Risk-Weighted Dependency-Closed Cram Knapsack Planner
// ---------------------------------------------------------------------------

/// One calendar-anchored milestone day inside an [EduCramRoutePlan].
final class EduCramDayMilestone {
  const EduCramDayMilestone({
    required this.dayIndex,
    required this.dateIso,
    required this.label,
    required this.blockIds,
    required this.topics,
    required this.reviewMinutes,
    required this.selfTestMinutes,
    this.askBackTopicIds = const [],
  });

  /// 1-based milestone day index (`1..N`).
  final int dayIndex;

  /// Calendar date (`YYYY-MM-DD`) anchored to exam deadline / start day.
  final String dateIso;

  /// Concise Chinese label (e.g. `今日冲刺` or `Day 1 · 1/2`).
  final String label;
  final List<String> blockIds;
  final List<String> topics;
  final int reviewMinutes;
  final int selfTestMinutes;

  /// Block IDs hitting the every-3rd-block closed-book ask-back checkpoint.
  final List<String> askBackTopicIds;

  int get totalMinutes => reviewMinutes + selfTestMinutes;

  Map<String, Object?> toJson() => {
    'dayIndex': dayIndex,
    'dateIso': dateIso,
    'label': label,
    'blockIds': blockIds,
    'topics': topics,
    'reviewMinutes': reviewMinutes,
    'selfTestMinutes': selfTestMinutes,
    if (askBackTopicIds.isNotEmpty) 'askBackTopicIds': askBackTopicIds,
  };

  static EduCramDayMilestone? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final dayIndex = _parsePositiveInt(raw['dayIndex']);
    final dateIso = _nonEmptyString(raw['dateIso']);
    final label = _nonEmptyString(raw['label']);
    if (dayIndex == null || dateIso == null || label == null) return null;
    return EduCramDayMilestone(
      dayIndex: dayIndex,
      dateIso: dateIso,
      label: label,
      blockIds: switch (raw['blockIds']) {
        final List list => List<String>.unmodifiable(list.whereType<String>()),
        _ => const [],
      },
      topics: switch (raw['topics']) {
        final List list => List<String>.unmodifiable(list.whereType<String>()),
        _ => const [],
      },
      reviewMinutes: _parseNonNegativeInt(raw['reviewMinutes']) ?? 0,
      selfTestMinutes: _parseNonNegativeInt(raw['selfTestMinutes']) ?? 0,
      askBackTopicIds: switch (raw['askBackTopicIds']) {
        final List list => List<String>.unmodifiable(list.whereType<String>()),
        _ => const [],
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduCramDayMilestone &&
          dayIndex == other.dayIndex &&
          dateIso == other.dateIso &&
          label == other.label &&
          reviewMinutes == other.reviewMinutes &&
          selfTestMinutes == other.selfTestMinutes &&
          _listEquals(blockIds, other.blockIds) &&
          _listEquals(topics, other.topics) &&
          _listEquals(askBackTopicIds, other.askBackTopicIds);

  @override
  int get hashCode => Object.hash(
    dayIndex,
    dateIso,
    label,
    reviewMinutes,
    selfTestMinutes,
    Object.hashAll(blockIds),
    Object.hashAll(topics),
    Object.hashAll(askBackTopicIds),
  );
}

/// Output of [planDeadlineCramRoute], separating prioritized blocks from
/// deferred blocks while explicitly protecting 20% for closed-book self-test.
final class EduCramRoutePlan {
  const EduCramRoutePlan({
    required this.totalBudgetMinutes,
    required this.reviewBudgetMinutes,
    required this.selfTestReserveMinutes,
    required this.usedReviewMinutes,
    required this.zeroBaseMode,
    this.examDateIso,
    required this.includedBlocks,
    required this.deferredBlocks,
    this.excludedOutBlocks = const [],
    required this.milestones,
    this.roiByBlockId = const {},
  });

  final int totalBudgetMinutes;

  /// `80%` review budget (`floor(totalBudgetMinutes * 0.8)`).
  final int reviewBudgetMinutes;

  /// Explicit `>= 20%` reserve for closed-book self-testing (`total - review`).
  final int selfTestReserveMinutes;

  /// Total cost minutes across [includedBlocks] (always `<= reviewBudgetMinutes`).
  final int usedReviewMinutes;

  final bool zeroBaseMode;
  final String? examDateIso;

  /// Dependency-closed prioritized blocks (`这次优先过`), ordered prerequisite-first.
  final List<EduGaugeBlock> includedBlocks;

  /// Remaining non-`out` blocks (`先放下 · 考前保留第一步速记`) sorted by ROI.
  final List<EduGaugeBlock> deferredBlocks;

  /// Blocks marked [EduGaugeStatus.out] (`不考`).
  final List<EduGaugeBlock> excludedOutBlocks;

  /// Deterministic calendar-anchored milestones with every-3rd-block ask-backs.
  final List<EduCramDayMilestone> milestones;

  /// Computed effective ROI (`effectiveGain * effectivePoints / cost`) per block.
  final Map<String, double> roiByBlockId;

  /// Deduplicated question IDs across [includedBlocks] in route priority order.
  List<String> get prioritizedQuestionIds {
    final seen = <String>{};
    return List<String>.unmodifiable([
      for (final block in includedBlocks)
        for (final qid in block.questionIds)
          if (seen.add(qid)) qid,
    ]);
  }

  /// One topic can contain a whole paper. Keep the ordered prefix that fits
  /// the review budget without spending the closed-book reserve on questions.
  List<EduParsedQuestion> reviewQueue(List<EduParsedQuestion> questions) {
    final byId = {for (final q in questions) q.id: q};
    final queue = <EduParsedQuestion>[];
    var remaining = reviewBudgetMinutes;
    for (final id in prioritizedQuestionIds) {
      final question = byId[id];
      if (question == null) continue;
      remaining -= estimateQuestionMinutes(question);
      if (remaining < 0) break;
      queue.add(question);
    }
    return List.unmodifiable(queue);
  }

  /// Every 3rd block ID across the global [includedBlocks] sequence.
  Set<String> get askBackBlockIds => Set<String>.unmodifiable({
    for (final milestone in milestones) ...milestone.askBackTopicIds,
  });

  Map<String, Object?> toJson() => {
    'totalBudgetMinutes': totalBudgetMinutes,
    'reviewBudgetMinutes': reviewBudgetMinutes,
    'selfTestReserveMinutes': selfTestReserveMinutes,
    'usedReviewMinutes': usedReviewMinutes,
    'zeroBaseMode': zeroBaseMode,
    if (examDateIso != null) 'examDateIso': examDateIso,
    'includedBlocks': [for (final b in includedBlocks) b.toJson()],
    'deferredBlocks': [for (final b in deferredBlocks) b.toJson()],
    if (excludedOutBlocks.isNotEmpty) 'excludedOutBlocks': [for (final b in excludedOutBlocks) b.toJson()],
    'milestones': [for (final m in milestones) m.toJson()],
    if (roiByBlockId.isNotEmpty) 'roiByBlockId': roiByBlockId,
  };

  static EduCramRoutePlan? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final total = _parseNonNegativeInt(raw['totalBudgetMinutes']);
    final review = _parseNonNegativeInt(raw['reviewBudgetMinutes']);
    final selfTest = _parseNonNegativeInt(raw['selfTestReserveMinutes']);
    if (total == null || review == null || selfTest == null) return null;

    List<EduGaugeBlock> parseBlocks(Object? field) => [
      if (field is List)
        for (final item in field) ?EduGaugeBlock.tryFromJson(item),
    ];

    final milestones = <EduCramDayMilestone>[
      if (raw['milestones'] case final List list)
        for (final item in list) ?EduCramDayMilestone.tryFromJson(item),
    ];
    final roi = <String, double>{};
    if (raw['roiByBlockId'] case final Map rawRoi) {
      for (final entry in rawRoi.entries) {
        final key = _nonEmptyString(entry.key);
        final val = _parseNonNegativeDouble(entry.value);
        if (key != null && val != null) roi[key] = val;
      }
    }

    return EduCramRoutePlan(
      totalBudgetMinutes: total,
      reviewBudgetMinutes: review,
      selfTestReserveMinutes: selfTest,
      usedReviewMinutes: _parseNonNegativeInt(raw['usedReviewMinutes']) ?? 0,
      zeroBaseMode: raw['zeroBaseMode'] == true,
      examDateIso: _nonEmptyString(raw['examDateIso']),
      includedBlocks: List.unmodifiable(parseBlocks(raw['includedBlocks'])),
      deferredBlocks: List.unmodifiable(parseBlocks(raw['deferredBlocks'])),
      excludedOutBlocks: List.unmodifiable(parseBlocks(raw['excludedOutBlocks'])),
      milestones: List.unmodifiable(milestones),
      roiByBlockId: Map.unmodifiable(roi),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduCramRoutePlan &&
          totalBudgetMinutes == other.totalBudgetMinutes &&
          reviewBudgetMinutes == other.reviewBudgetMinutes &&
          selfTestReserveMinutes == other.selfTestReserveMinutes &&
          usedReviewMinutes == other.usedReviewMinutes &&
          zeroBaseMode == other.zeroBaseMode &&
          examDateIso == other.examDateIso &&
          _listEquals(includedBlocks, other.includedBlocks) &&
          _listEquals(deferredBlocks, other.deferredBlocks) &&
          _listEquals(excludedOutBlocks, other.excludedOutBlocks) &&
          _listEquals(milestones, other.milestones) &&
          _doubleMapEquals(roiByBlockId, other.roiByBlockId);

  @override
  int get hashCode {
    final roiKeys = roiByBlockId.keys.toList()..sort();
    return Object.hash(
      totalBudgetMinutes,
      reviewBudgetMinutes,
      selfTestReserveMinutes,
      usedReviewMinutes,
      zeroBaseMode,
      examDateIso,
      Object.hashAll(includedBlocks),
      Object.hashAll(deferredBlocks),
      Object.hashAll(excludedOutBlocks),
      Object.hashAll(milestones),
      Object.hashAll([for (final k in roiKeys) Object.hash(k, roiByBlockId[k])]),
    );
  }
}

/// Packs dependency-closed topic clusters greedily by ROI per minute within
/// **80%** of [totalBudgetMinutes] (explicitly reserving **20%** for closed-book
/// self-testing), factoring optional FSRS forgetting risk (`0..1`) and repeat-
/// slip topic boosts, and schedules [EduCramRoutePlan.includedBlocks] into
/// deterministic multi-day [EduCramDayMilestone]s anchored to [examDateIso]
/// (or [durationTierMinutes]) with `askBackTopicIds` every 3rd block.
EduCramRoutePlan planDeadlineCramRoute({
  required List<EduGaugeBlock> blocks,
  required int totalBudgetMinutes,
  String? examDateIso,
  DateTime? now,
  int? durationTierMinutes,
  bool zeroBaseMode = false,
  Map<String, double> forgettingRiskByTopic = const {},
  Set<String> repeatSlipTopics = const {},
}) {
  final effectiveTotal = math.max(0, totalBudgetMinutes);
  final reviewBudget = (effectiveTotal * 0.8).floor();
  final selfTestReserve = effectiveTotal - reviewBudget;
  final effectiveNow = now ?? DateTime.now();

  final excludedOut = <EduGaugeBlock>[];
  final candidates = <EduGaugeBlock>[];
  final candidateById = <String, EduGaugeBlock>{};
  for (final block in blocks) {
    if (block.status == EduGaugeStatus.out) {
      excludedOut.add(block);
    } else if (!candidateById.containsKey(block.id)) {
      candidates.add(block);
      candidateById[block.id] = block;
    }
  }

  final riskByKey = <String, double>{
    for (final entry in forgettingRiskByTopic.entries) _topicKeyOf(entry.key): entry.value,
  };
  final slipKeys = <String>{
    for (final topic in repeatSlipTopics) _topicKeyOf(topic),
  };

  int costOf(EduGaugeBlock b) => b.costMinutes(zeroBaseMode: zeroBaseMode);

  double effectiveGainOf(EduGaugeBlock b) {
    final baseGain = (b.status ?? EduGaugeStatus.rusty).gain;
    final topicKey = _topicKeyOf(b.topic);
    final rawRisk = forgettingRiskByTopic[b.topic] ?? forgettingRiskByTopic[b.id] ?? riskByKey[topicKey] ?? 0.0;
    final risk = rawRisk.isFinite ? rawRisk.clamp(0.0, 1.0) : 0.0;
    final isRepeatSlip =
        repeatSlipTopics.contains(b.topic) || repeatSlipTopics.contains(b.id) || slipKeys.contains(topicKey);
    return baseGain * (1.0 + 0.5 * risk) * (isRepeatSlip ? 1.35 : 1.0);
  }

  double effectivePointsOf(EduGaugeBlock b) {
    if (b.points.isFinite && b.points > 0) return b.points;
    if (b.questionIds.isNotEmpty) return b.questionIds.length * 5.0;
    return math.max(1.0, b.paperCount * 5.0);
  }

  double soloValueOf(EduGaugeBlock b) => effectiveGainOf(b) * effectivePointsOf(b);

  final roiByBlockId = <String, double>{
    for (final b in candidates)
      b.id: costOf(b) > 0 ? soloValueOf(b) / costOf(b) : soloValueOf(b),
  };

  /// Collects the unselected transitive prerequisite closure of [target] in
  /// prerequisite-first topological order (cycle-safe).
  List<EduGaugeBlock> unselectedClosureOf(EduGaugeBlock target, Set<String> selectedIds) {
    final visited = <String>{};
    final collected = <EduGaugeBlock>[];

    void dfs(EduGaugeBlock node) {
      if (selectedIds.contains(node.id) || !visited.add(node.id)) return;
      for (final prereqId in node.prerequisites) {
        final prereq = candidateById[prereqId];
        if (prereq != null) dfs(prereq);
      }
      collected.add(node);
    }

    dfs(target);
    return collected;
  }

  final selectedIds = <String>{};
  final included = <EduGaugeBlock>[];
  var remainingReviewBudget = reviewBudget;

  while (remainingReviewBudget > 0) {
    EduGaugeBlock? bestTarget;
    List<EduGaugeBlock>? bestCluster;
    var bestRoi = -1.0;
    var bestValue = -1.0;
    var bestCost = 1 << 30;

    for (final candidate in candidates) {
      if (selectedIds.contains(candidate.id)) continue;
      final cluster = unselectedClosureOf(candidate, selectedIds);
      var clusterCost = 0;
      var clusterValue = 0.0;
      for (final member in cluster) {
        clusterCost += costOf(member);
        clusterValue += soloValueOf(member);
      }
      if (clusterCost > remainingReviewBudget) continue;
      final roi = clusterCost > 0 ? clusterValue / clusterCost : clusterValue;

      final isBetter =
          bestTarget == null ||
          roi > bestRoi + 1e-9 ||
          ((roi - bestRoi).abs() <= 1e-9 && clusterValue > bestValue + 1e-9) ||
          ((roi - bestRoi).abs() <= 1e-9 &&
              (clusterValue - bestValue).abs() <= 1e-9 &&
              clusterCost < bestCost) ||
          ((roi - bestRoi).abs() <= 1e-9 &&
              (clusterValue - bestValue).abs() <= 1e-9 &&
              clusterCost == bestCost &&
              candidate.id.compareTo(bestTarget.id) < 0);

      if (isBetter) {
        bestTarget = candidate;
        bestCluster = cluster;
        bestRoi = roi;
        bestValue = clusterValue;
        bestCost = clusterCost;
      }
    }

    if (bestCluster == null) break;
    for (final member in bestCluster) {
      if (selectedIds.add(member.id)) {
        included.add(member);
      }
    }
    remainingReviewBudget -= bestCost;
  }

  final orderedIncluded = _topologicalSortBlocks(included);
  final usedReviewMinutes = orderedIncluded.fold<int>(0, (sum, b) => sum + costOf(b));

  final deferred = [
    for (final candidate in candidates)
      if (!selectedIds.contains(candidate.id)) candidate,
  ]..sort((a, b) {
      final roiDiff = (roiByBlockId[b.id] ?? 0.0).compareTo(roiByBlockId[a.id] ?? 0.0);
      if (roiDiff != 0) return roiDiff;
      final pointsDiff = effectivePointsOf(b).compareTo(effectivePointsOf(a));
      if (pointsDiff != 0) return pointsDiff;
      return a.id.compareTo(b.id);
    });

  final milestones = _buildMilestones(
    includedBlocks: orderedIncluded,
    costOf: costOf,
    usedReviewMinutes: usedReviewMinutes,
    selfTestReserveMinutes: selfTestReserve,
    examDateIso: examDateIso,
    now: effectiveNow,
    durationTierMinutes: durationTierMinutes,
  );

  return EduCramRoutePlan(
    totalBudgetMinutes: effectiveTotal,
    reviewBudgetMinutes: reviewBudget,
    selfTestReserveMinutes: selfTestReserve,
    usedReviewMinutes: usedReviewMinutes,
    zeroBaseMode: zeroBaseMode,
    examDateIso: _normalizeIsoDateOrNull(examDateIso),
    includedBlocks: List.unmodifiable(orderedIncluded),
    deferredBlocks: List.unmodifiable(deferred),
    excludedOutBlocks: List.unmodifiable(excludedOut),
    milestones: List.unmodifiable(milestones),
    roiByBlockId: Map.unmodifiable(roiByBlockId),
  );
}

List<EduCramDayMilestone> _buildMilestones({
  required List<EduGaugeBlock> includedBlocks,
  required int Function(EduGaugeBlock) costOf,
  required int usedReviewMinutes,
  required int selfTestReserveMinutes,
  required String? examDateIso,
  required DateTime now,
  required int? durationTierMinutes,
}) {
  if (includedBlocks.isEmpty) return const [];

  final todayUtc = DateTime.utc(now.year, now.month, now.day);
  final examDayUtc = _parseIsoCalendarDateUtc(examDateIso);
  final int? daysUntilExam = examDayUtc?.difference(todayUtc).inDays;

  final int? tierDays = durationTierMinutes == null
      ? null
      : durationTierMinutes >= 1440
      ? (durationTierMinutes / 1440).round().clamp(1, 14)
      : 1;

  final int desiredDays;
  if (daysUntilExam != null) {
    final boundedByExam = daysUntilExam <= 0 ? 1 : daysUntilExam;
    desiredDays = tierDays == null ? boundedByExam : math.min(boundedByExam, tierDays);
  } else if (tierDays != null) {
    desiredDays = tierDays;
  } else {
    desiredDays = 1;
  }

  final dayCount = math.max(1, math.min(desiredDays, includedBlocks.length));
  final targetPerDay = usedReviewMinutes / dayCount;

  // Partition includedBlocks contiguously so prerequisites stay on an earlier
  // or equal milestone day, and every milestone day receives at least 1 block.
  final dayBuckets = <List<EduGaugeBlock>>[];
  var cursor = 0;
  for (var d = 0; d < dayCount; d++) {
    final daysRemainingAfter = dayCount - d - 1;
    final maxEnd = includedBlocks.length - daysRemainingAfter;
    if (d == dayCount - 1) {
      dayBuckets.add(includedBlocks.sublist(cursor));
      cursor = includedBlocks.length;
      break;
    }
    final bucket = <EduGaugeBlock>[];
    var dayMins = 0;
    while (cursor < maxEnd) {
      final block = includedBlocks[cursor];
      final blockCost = costOf(block);
      if (bucket.isNotEmpty && dayMins + blockCost > targetPerDay && (dayMins - targetPerDay).abs() <= (dayMins + blockCost - targetPerDay).abs()) {
        break;
      }
      bucket.add(block);
      dayMins += blockCost;
      cursor++;
      if (dayMins >= targetPerDay) break;
    }
    dayBuckets.add(bucket);
  }

  // Distribute self-test reserve proportionally across days, keeping exact sum.
  final dayReviewMins = [
    for (final bucket in dayBuckets) bucket.fold<int>(0, (sum, b) => sum + costOf(b)),
  ];
  var allocatedSelfTest = 0;
  final daySelfTestMins = <int>[];
  for (var d = 0; d < dayBuckets.length; d++) {
    if (d == dayBuckets.length - 1) {
      daySelfTestMins.add(math.max(0, selfTestReserveMinutes - allocatedSelfTest));
    } else if (usedReviewMinutes > 0) {
      final share = (selfTestReserveMinutes * dayReviewMins[d] / usedReviewMinutes).round();
      final maxRemaining = math.max(0, selfTestReserveMinutes - allocatedSelfTest);
      final clamped = share.clamp(0, maxRemaining).toInt();
      daySelfTestMins.add(clamped);
      allocatedSelfTest += clamped;
    } else {
      final share = selfTestReserveMinutes ~/ dayBuckets.length;
      daySelfTestMins.add(share);
      allocatedSelfTest += share;
    }
  }

  final milestones = <EduCramDayMilestone>[];
  var globalBlockNumber = 0;
  for (var d = 0; d < dayBuckets.length; d++) {
    final bucket = dayBuckets[d];
    final date = todayUtc.add(Duration(days: d));
    final dateIso = _formatIsoDate(date);
    final label = dayBuckets.length == 1 ? '今日冲刺' : 'Day ${d + 1} · ${date.month}/${date.day}';
    final askBack = <String>[];
    for (final block in bucket) {
      globalBlockNumber++;
      if (globalBlockNumber % 3 == 0) {
        askBack.add(block.id);
      }
    }
    milestones.add(
      EduCramDayMilestone(
        dayIndex: d + 1,
        dateIso: dateIso,
        label: label,
        blockIds: List.unmodifiable([for (final b in bucket) b.id]),
        topics: List.unmodifiable([for (final b in bucket) b.topic]),
        reviewMinutes: dayReviewMins[d],
        selfTestMinutes: daySelfTestMins[d],
        askBackTopicIds: List.unmodifiable(askBack),
      ),
    );
  }
  return milestones;
}

// ---------------------------------------------------------------------------
// 5. Persisted Per-Subject Exam Plan & Atomic Host-Scoped Store
// ---------------------------------------------------------------------------

/// Persisted per-subject exam cram plan combining topic piles, 15s gauge
/// blocks, route milestones, completion tracking, and a monotonic revision.
final class EduExamPlan {
  const EduExamPlan({
    required this.subjectId,
    required this.subjectName,
    this.examDateIso,
    required this.topicPiles,
    required this.blocks,
    this.route,
    this.completedBlockIds = const {},
    this.planRevision = 1,
    required this.updatedAt,
  });

  final String subjectId;
  final String subjectName;
  final String? examDateIso;
  final EduTopicPileSummary topicPiles;
  final List<EduGaugeBlock> blocks;
  final EduCramRoutePlan? route;
  final Set<String> completedBlockIds;
  final int planRevision;
  final String updatedAt;

  bool isBlockCompleted(String blockId) => completedBlockIds.contains(blockId);

  int get completedIncludedCount {
    final activeRoute = route;
    if (activeRoute == null) return completedBlockIds.length;
    return activeRoute.includedBlocks.where((b) => completedBlockIds.contains(b.id)).length;
  }

  EduExamPlan copyWith({
    String? subjectId,
    String? subjectName,
    String? examDateIso,
    bool clearExamDate = false,
    EduTopicPileSummary? topicPiles,
    List<EduGaugeBlock>? blocks,
    EduCramRoutePlan? route,
    bool clearRoute = false,
    Set<String>? completedBlockIds,
    int? planRevision,
    String? updatedAt,
  }) => EduExamPlan(
    subjectId: subjectId ?? this.subjectId,
    subjectName: subjectName ?? this.subjectName,
    examDateIso: clearExamDate ? null : (examDateIso ?? this.examDateIso),
    topicPiles: topicPiles ?? this.topicPiles,
    blocks: blocks == null ? this.blocks : List.unmodifiable(blocks),
    route: clearRoute ? null : (route ?? this.route),
    completedBlockIds: completedBlockIds == null ? this.completedBlockIds : Set.unmodifiable(completedBlockIds),
    planRevision: planRevision ?? this.planRevision,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'subjectId': subjectId,
    'subjectName': subjectName,
    if (examDateIso != null) 'examDateIso': examDateIso,
    'topicPiles': topicPiles.toJson(),
    'blocks': [for (final b in blocks) b.toJson()],
    if (route != null) 'route': route!.toJson(),
    if (completedBlockIds.isNotEmpty) 'completedBlockIds': completedBlockIds.toList()..sort(),
    'planRevision': planRevision,
    'updatedAt': updatedAt,
  };

  static EduExamPlan? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final subjectId = _nonEmptyString(raw['subjectId']);
    final subjectName = _nonEmptyString(raw['subjectName']);
    if (subjectId == null || subjectName == null) return null;
    final piles = EduTopicPileSummary.tryFromJson(raw['topicPiles']) ?? EduTopicPileSummary.empty;
    final blocks = <EduGaugeBlock>[
      if (raw['blocks'] case final List list)
        for (final item in list) ?EduGaugeBlock.tryFromJson(item),
    ];
    final route = EduCramRoutePlan.tryFromJson(raw['route']);
    final completed = switch (raw['completedBlockIds']) {
      final List list => Set<String>.unmodifiable(list.whereType<String>()),
      _ => const <String>{},
    };
    final revision = _parsePositiveInt(raw['planRevision']) ?? 1;
    final updatedAt = _stringOrEmpty(raw['updatedAt']);
    return EduExamPlan(
      subjectId: subjectId,
      subjectName: subjectName,
      examDateIso: _nonEmptyString(raw['examDateIso']),
      topicPiles: piles,
      blocks: List.unmodifiable(blocks),
      route: route,
      completedBlockIds: completed,
      planRevision: revision,
      updatedAt: updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduExamPlan &&
          subjectId == other.subjectId &&
          subjectName == other.subjectName &&
          examDateIso == other.examDateIso &&
          topicPiles == other.topicPiles &&
          route == other.route &&
          planRevision == other.planRevision &&
          updatedAt == other.updatedAt &&
          _listEquals(blocks, other.blocks) &&
          _setEquals(completedBlockIds, other.completedBlockIds);

  @override
  int get hashCode => Object.hash(
    subjectId,
    subjectName,
    examDateIso,
    topicPiles,
    route,
    planRevision,
    updatedAt,
    Object.hashAll(blocks),
    Object.hashAll(completedBlockIds.toList()..sort()),
  );
}

/// Factory returning the root directory for persisted exam cram plans.
typedef EduExamPlanRootDirProvider = Future<Directory> Function();

/// Default on-device storage root: `<ApplicationSupportDirectory>/edu_exam_plans/`.
Future<Directory> defaultEduExamPlanRootDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}edu_exam_plans');
}

/// Snapshot returned by [EduExamPlanStore.loadAllWithEpoch] carrying the exact
/// monotonic mutation epoch observed inside the serialized queue turn.
typedef EduExamPlanDiskSnapshot = ({Map<String, EduExamPlan> plans, int epoch});

/// Serialized, atomic, host-scoped JSON store for per-subject [EduExamPlan]s.
///
/// Enforces:
/// - FIFO serialization per directory via [EduPersistenceQueue]
/// - Atomic sibling temp-file write + `flush: true` + rename
/// - Strict host-scope partitioning via SHA-256 of `hostScope`
/// - Monotonic per-host epoch tracking & non-regressing `planRevision` guard
class EduExamPlanStore {
  EduExamPlanStore({EduExamPlanRootDirProvider? rootDir}) : _rootDir = rootDir ?? defaultEduExamPlanRootDir;

  final EduExamPlanRootDirProvider _rootDir;

  static final _dirQueues = <String, EduPersistenceQueue>{};
  static final _dirEpochs = <String, int>{};
  static int _writeSequence = 0;

  final Map<String, int> _lastKnownEpochs = <String, int>{};
  final EduPersistenceQueue _requests = EduPersistenceQueue();

  /// Current monotonic mutation epoch observed by this store for [hostScope].
  int currentEpoch(String hostScope) => _lastKnownEpochs[_scopeKey(hostScope)] ?? 0;

  /// Loads all persisted plans for [hostScope]. Missing or corrupt files yield
  /// an empty map without throwing.
  Future<Map<String, EduExamPlan>> loadAll(String hostScope) async =>
      (await loadAllWithEpoch(hostScope)).plans;

  /// Loads all persisted plans for [hostScope] alongside the monotonic epoch
  /// observed inside the queue turn.
  Future<EduExamPlanDiskSnapshot> loadAllWithEpoch(String hostScope) => _serialized((root) async {
    final epoch = _dirEpochs[_epochKey(root, hostScope)] ?? 0;
    _lastKnownEpochs[_scopeKey(hostScope)] = epoch;
    final plans = await _readScopePlans(root, hostScope);
    return (plans: Map<String, EduExamPlan>.unmodifiable(plans), epoch: epoch);
  });

  /// Persists [plan] under [hostScope] atomically.
  ///
  /// Enforces monotonic `planRevision`: if disk already holds a newer revision
  /// for `plan.subjectId`, the stale write is rejected and the newer disk plan
  /// is returned unchanged instead of clobbering it.
  Future<EduExamPlan> savePlan(String hostScope, EduExamPlan plan) => _serialized((root) async {
    final map = await _readScopePlans(root, hostScope);
    final existing = map[plan.subjectId];
    if (existing != null && plan.planRevision < existing.planRevision) {
      return existing;
    }
    map[plan.subjectId] = plan;
    await _atomicWriteScope(root, hostScope, map);
    _bumpEpoch(root, hostScope);
    return plan;
  });

  /// Atomically reads, transforms, bumps `planRevision`, and persists one
  /// subject's plan within a single [EduPersistenceQueue] turn. Returning
  /// the identical snapshot rejects a stale edit without bumping its revision.
  Future<EduExamPlan?> updatePlan(
    String hostScope,
    String subjectId,
    EduExamPlan? Function(EduExamPlan? current) transform, {
    bool Function()? isCurrent,
  }) => _serialized((root) async {
    final map = await _readScopePlans(root, hostScope);
    final current = map[subjectId];
    final next = transform(current);
    if (identical(next, current) || isCurrent?.call() == false) return current;
    if (next == null) {
      map.remove(subjectId);
    } else {
      final minRevision = current == null ? 1 : current.planRevision + 1;
      map[subjectId] = next.planRevision < minRevision ? next.copyWith(planRevision: minRevision) : next;
    }
    if (!await _atomicWriteScope(root, hostScope, map, isCurrent: isCurrent)) return current;
    _bumpEpoch(root, hostScope);
    return map[subjectId];
  });

  /// Removes a single subject's persisted plan under [hostScope].
  Future<void> removePlan(String hostScope, String subjectId) => _serialized((root) async {
    final map = await _readScopePlans(root, hostScope);
    if (map.remove(subjectId) == null) return;
    if (map.isEmpty) {
      await _deleteScopeFile(root, hostScope);
    } else {
      await _atomicWriteScope(root, hostScope, map);
    }
    _bumpEpoch(root, hostScope);
  });

  /// Clears all persisted plans for [hostScope].
  Future<void> clearScope(String hostScope) => _serialized((root) async {
    await _deleteScopeFile(root, hostScope);
    _bumpEpoch(root, hostScope);
  });

  /// Deterministic host-scoped storage file derived via SHA-256 of [hostScope].
  Future<File> storageFileFor(String hostScope) async {
    final root = await _rootDir();
    return _scopeFile(root, hostScope);
  }

  Future<Map<String, EduExamPlan>> _readScopePlans(Directory root, String hostScope) async {
    final file = _scopeFile(root, hostScope);
    final String content;
    try {
      content = utf8.decode(await file.readAsBytes());
    } on PathNotFoundException {
      return <String, EduExamPlan>{};
    } on FormatException {
      return <String, EduExamPlan>{};
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      return <String, EduExamPlan>{};
    }
    if (decoded is! Map || decoded['schemaVersion'] != eduExamPlanSchemaVersion) {
      return <String, EduExamPlan>{};
    }
    final rawPlans = decoded['plans'];
    if (rawPlans is! Map) return <String, EduExamPlan>{};
    final out = <String, EduExamPlan>{};
    for (final entry in rawPlans.entries) {
      final parsed = EduExamPlan.tryFromJson(entry.value);
      if (parsed != null) out[parsed.subjectId] = parsed;
    }
    return out;
  }

  Future<bool> _atomicWriteScope(
    Directory root,
    String hostScope,
    Map<String, EduExamPlan> plans, {
    bool Function()? isCurrent,
  }) async {
    await root.create(recursive: true);
    final target = _scopeFile(root, hostScope);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final seq = ++_writeSequence;
    final temp = File('${target.path}.tmp.$stamp.$seq');
    final payload = jsonEncode({
      'schemaVersion': eduExamPlanSchemaVersion,
      'plans': {
        for (final entry in plans.entries) entry.key: entry.value.toJson(),
      },
    });
    try {
      await temp.writeAsString(payload, flush: true);
      // The modal can expire while the temporary file is being flushed.
      if (isCurrent?.call() == false) {
        await temp.delete();
        return false;
      }
      await temp.rename(target.path);
      return true;
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } on FileSystemException {
        // Best-effort cleanup of failed temp artifact.
      }
      rethrow;
    }
  }

  Future<void> _deleteScopeFile(Directory root, String hostScope) async {
    final file = _scopeFile(root, hostScope);
    try {
      await file.delete();
    } on PathNotFoundException {
      // Absent file is already cleared.
    }
  }

  File _scopeFile(Directory root, String hostScope) {
    final digest = sha256.convert(utf8.encode(hostScope)).toString().substring(0, 24);
    return File('${root.path}${Platform.pathSeparator}plans_$digest.json');
  }

  String _scopeKey(String hostScope) => sha256.convert(utf8.encode(hostScope)).toString();

  String _epochKey(Directory root, String hostScope) =>
      '${root.absolute.uri.normalizePath().toFilePath()}::${_scopeKey(hostScope)}';

  void _bumpEpoch(Directory root, String hostScope) {
    final fullKey = _epochKey(root, hostScope);
    final shortKey = _scopeKey(hostScope);
    final next = (_dirEpochs[fullKey] ?? 0) + 1;
    _dirEpochs[fullKey] = next;
    _lastKnownEpochs[shortKey] = next;
  }

  Future<T> _serialized<T>(Future<T> Function(Directory root) action) => _requests.run(() async {
    final root = await _rootDir();
    final key = root.absolute.uri.normalizePath().toFilePath();
    final queue = _dirQueues.putIfAbsent(key, EduPersistenceQueue.new);
    return queue.run(() => action(root));
  });
}

// ---------------------------------------------------------------------------
// Internal parsing & equality helpers
// ---------------------------------------------------------------------------

DateTime? _parseIsoCalendarDateUtc(String? raw) {
  if (raw == null) return null;
  final match = _kIsoDateRe.firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

String? _normalizeIsoDateOrNull(String? raw) {
  final parsed = _parseIsoCalendarDateUtc(raw);
  return parsed == null ? null : _formatIsoDate(parsed);
}

String _formatIsoDate(DateTime utcDate) {
  final y = utcDate.year.toString().padLeft(4, '0');
  final m = utcDate.month.toString().padLeft(2, '0');
  final d = utcDate.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String? _nonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _stringOrEmpty(Object? raw) => raw is String ? raw : '';

int? _parsePositiveInt(Object? raw) {
  final v = raw is int ? raw : (raw is num ? raw.toInt() : null);
  return v != null && v > 0 ? v : null;
}

int? _parseNonNegativeInt(Object? raw) {
  final v = raw is int ? raw : (raw is num ? raw.toInt() : null);
  return v != null && v >= 0 ? v : null;
}

double? _parseNonNegativeDouble(Object? raw) {
  if (raw is! num) return null;
  final v = raw.toDouble();
  return v.isFinite && v >= 0 ? v : null;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) => a.length == b.length && a.containsAll(b);

bool _doubleMapEquals(Map<String, double> a, Map<String, double> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}
