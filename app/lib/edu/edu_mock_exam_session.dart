// Pure-Dart timed closed-book mock exam engine, deterministic grader,
// score-gap diagnostic reporter, and crash-safe host-scoped draft repository.
//
// Kept outside lib/ui/ with zero Flutter UI imports to obey
// test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../board/edu_math_expr.dart' show EduMathVerifier;
import '../state/edu_host_scope.dart';
import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
import 'edu_bookshelf_store.dart' show EduPersistenceQueue;
import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart' show EduExtractedMaterial, normalizeHalfWidth;
import 'edu_micro_retest_queue.dart' show EduMistakeCategory;
import 'edu_workspace_bridge.dart' show eduLedgerKeyForQuestion;

/// A null question denotes an unsplittable key covering the whole material.
typedef EduSourceMaterial = ({
  List<EduParsedQuestion> questions,
  Future<bool> Function(EduParsedQuestion? question) recordView,
});

/// Current persisted JSON schema version for mock exam drafts.
const int eduMockExamSchemaVersion = 1;

/// Standard timed exam duration presets in minutes.
const List<int> eduMockExamDurationPresets = <int>[30, 60, 90, 120];

/// Standard target score percentage presets.
const List<int> eduMockExamTargetPercentPresets = <int>[60, 75, 85, 90];

const String _kChoiceLetters = 'ABCDEFGH';
final RegExp _kHanCharRe = RegExp(r'\p{Script=Han}', unicode: true);
final RegExp _kPlainEnglishWordRe = RegExp(r'^[A-Za-z]{2,}$');
final RegExp _kMathSignalRe = RegExp(r'[0-9+\-*/^=<>√π∫∑∞\\/]');
const Set<String> _kTrueAnswerTokens = <String>{'t', 'true', 'yes', '正确', '对', '是', '√'};
const Set<String> _kFalseAnswerTokens = <String>{'f', 'false', 'no', '错误', '错', '否', '×'};

bool? _parseBooleanAnswer(String raw) {
  final norm = normalizeHalfWidth(raw).replaceFirst(_kTerminalPuncRe, '').trim().toLowerCase();
  if (_kTrueAnswerTokens.contains(norm)) return true;
  if (_kFalseAnswerTokens.contains(norm)) return false;
  return null;
}
final RegExp _kChoiceLetterRe = RegExp(
  r'^(?:选(?:项|择)?\s*)?[（(【\[]?([A-H])[）)】\]]?[。．.!！]*$',
  caseSensitive: false,
);
final RegExp _kTerminalPuncRe = RegExp(r'[。．.!！]+$');
final RegExp _kLineBreakRe = RegExp(r'\r\n?|\n');
final RegExp _kKeepPunctRe = RegExp(r'[。；;，,?!？！）)\].]');
final RegExp _kSubQuestionLeadRe = RegExp(r'^\s*(?:[（(]\s*[1-9一二三四五]|[1-9]\s*[.、)）])');
final RegExp _kBalancedSpoilerInnerRe = RegExp(
  r'^\s*(?:参考答案|正确答案|标准答案|答案解析|参考解析|答案|解析|详解|解答|答|answer|ans|solution|explanation)\s*(?:[:：=]\s*|\s+).+$',
  caseSensitive: false,
);
final RegExp _kInlineTrailingSpoilerRe = RegExp(
  r'(?:^|[\s。；;，,?!？！）)\]]|(?=[【\[])|(?<=[0-9０-９])|(?=(?:参考|正确|标准)?答案|(?:答案|参考)?解析|详解))(?:'
  r'[【\[](?:参考答案|正确答案|标准答案|答案解析|参考解析|答案|解析|详解|解答|答|解|answer|ans|solution|explanation)[】\]]\s*[:：=]?'
  r'|(?:参考答案|正确答案|标准答案|答案)\s*[:：=]'
  r'|(?:答案解析|参考解析|解析|详解|解答|(?<![作回])答|(?<![求详图无理通])解)\s*[:：]'
  r'|\b(?:answer|ans)\s*[:：=]'
  r')'
  r'|(?:^|[。；;?!？！）)\].]\s*)\b(?:solution|explanation)\s*[:：=]',
  caseSensitive: false,
);

/// Removes parenthesized/bracketed inline spoilers using balanced delimiter
/// scanning so nested math expressions like `f(x) (Answer: f(x) + 1)`,
/// `正确（参考答案：f(x) = x^2）`, `x > 0（答案：(0, 1) ∪ (2, 3)）`, and
/// `（答案：[0, 1)）` are stripped completely without leaving trailing fragments.
String _stripBalancedInlineSpoilers(String line) {
  final buf = StringBuffer();
  var i = 0;
  while (i < line.length) {
    final open = line.codeUnitAt(i);
    final int? exactClose;
    final int? altClose;
    if (open == 0x28 /* ( */) {
      exactClose = 0x29; // )
      altClose = 0xFF09; // ）
    } else if (open == 0xFF08 /* （ */) {
      exactClose = 0xFF09; // ）
      altClose = 0x29; // )
    } else if (open == 0x5B /* [ */) {
      exactClose = 0x5D; // ]
      altClose = 0x3011; // 】
    } else if (open == 0x3010 /* 【 */) {
      exactClose = 0x3011; // 】
      altClose = 0x5D; // ]
    } else {
      exactClose = null;
      altClose = null;
    }

    if (exactClose != null) {
      final closeIdx = _findBalancedDelimiterClose(line, i, open, exactClose) ??
          _findBalancedDelimiterClose(line, i, open, altClose!);
      if (closeIdx != null) {
        final inner = line.substring(i + 1, closeIdx);
        if (_kBalancedSpoilerInnerRe.hasMatch(inner)) {
          i = closeIdx + 1;
          continue;
        }
      }
    }
    buf.writeCharCode(open);
    i++;
  }
  return buf.toString();
}

int? _findBalancedDelimiterClose(String text, int openIndex, int openCode, int closeCode) {
  var depth = 1;
  for (var j = openIndex + 1; j < text.length; j++) {
    final ch = text.codeUnitAt(j);
    if (ch == openCode) {
      depth++;
    } else if (ch == closeCode) {
      depth--;
      if (depth == 0) return j;
    }
  }
  return null;
}

/// Strips legacy newline-appended or inline reference answers & explanations
/// from student-facing option and stem text (e.g. `"1\n答案：A"`,
/// `"x=2\n解析：..."`, `"f(x) (Answer: f(x) + 1)"`) without mangling legitimate
/// math, chemistry (`"chemical solution:"`), or multi-part prompt lead-ins.
String sanitizeMockOptionText(String rawOption) {
  if (rawOption.isEmpty) return rawOption;
  final lines = rawOption.split(_kLineBreakRe);
  final kept = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (isStandaloneAnswerLine(line)) {
      break;
    }
    var clean = _stripBalancedInlineSpoilers(line);
    final trailing = _kInlineTrailingSpoilerRe.firstMatch(clean);
    if (trailing != null) {
      // Do not truncate a question lead-in like `结合材料，解答：\n(1) 求极限`.
      final matched = clean.substring(trailing.start, trailing.end);
      final afterMatch = clean.substring(trailing.end).trim();
      final nextLine = (i + 1 < lines.length) ? lines[i + 1] : '';
      final isSubQuestionLeadIn =
          matched.contains('解答') &&
          ((afterMatch.isEmpty && _kSubQuestionLeadRe.hasMatch(nextLine)) || _kSubQuestionLeadRe.hasMatch(afterMatch));
      if (!isSubQuestionLeadIn) {
        final cutStart = trailing.start;
        final prefix = clean.substring(0, cutStart);
        final leadChar = cutStart < clean.length ? clean[cutStart] : '';
        final keepPunct = _kKeepPunctRe.hasMatch(leadChar);
        clean = (keepPunct ? '$prefix$leadChar' : prefix).trimRight();
        if (clean.trim().isNotEmpty) kept.add(clean);
        break;
      }
    }
    kept.add(clean.trimRight());
  }
  return kept.join('\n').trim();
}

/// Returns spoiler-sanitized display texts for all choice options of [question].
List<String> sanitizeMockOptions(EduParsedQuestion question) =>
    List<String>.unmodifiable([for (final opt in question.options) sanitizeMockOptionText(opt)]);

/// Returns a spoiler-sanitized student prompt combining stem and choice options.
String buildSanitizedMockPrompt(EduParsedQuestion question) {
  final buf = StringBuffer(sanitizeMockOptionText(question.studentStem));
  final opts = sanitizeMockOptions(question);
  for (var i = 0; i < opts.length && i < 26; i++) {
    final letter = String.fromCharCode(65 + i);
    buf
      ..writeln()
      ..write('$letter. ${opts[i]}');
  }
  return buf.toString();
}

/// Student self-reported confidence captured before submit so the post-exam
/// diagnostic can isolate "有把握却答错" high-confidence traps.
enum EduMockConfidence {
  high(wireValue: 'high', label: '有把握', shortLabel: '有把握'),
  medium(wireValue: 'medium', label: '较确定', shortLabel: '较确定'),
  guess(wireValue: 'guess', label: '靠猜', shortLabel: '靠猜');

  const EduMockConfidence({
    required this.wireValue,
    required this.label,
    required this.shortLabel,
  });

  final String wireValue;
  final String label;
  final String shortLabel;

  static EduMockConfidence? tryParse(Object? raw) {
    if (raw is EduMockConfidence) return raw;
    if (raw is! String) return null;
    final norm = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireValue == norm || value.name.toLowerCase() == norm || value.label == raw.trim()) {
        return value;
      }
    }
    return null;
  }
}

/// Lifecycle state of a mock exam session.
enum EduMockExamStatus {
  configuring('configuring'),
  inProgress('in_progress'),
  submitted('submitted');

  const EduMockExamStatus(this.wireValue);

  final String wireValue;

  static EduMockExamStatus tryParse(Object? raw, {EduMockExamStatus fallback = EduMockExamStatus.configuring}) {
    if (raw is EduMockExamStatus) return raw;
    if (raw is! String) return fallback;
    final norm = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireValue == norm || value.name.toLowerCase() == norm) return value;
    }
    return fallback;
  }
}

/// Grading modality inferred from a parsed question's structure and verified key.
enum EduMockQuestionKind {
  choice('选择题'),
  calculation('计算填空'),
  openEnded('简答论述');

  const EduMockQuestionKind(this.label);

  final String label;
}

/// Post-submit verdict for a single question.
enum EduMockGradeVerdict {
  correct('自动判对'),
  incorrect('作答有误'),
  unanswered('未作答'),
  peekedTainted('考中偷看·不计分'),
  pendingSelfAssessment('待自评'),
  selfAssessedFull('自评要点全对'),
  selfAssessedPartial('自评部分掌握'),
  selfAssessedMiss('自评未掌握');

  const EduMockGradeVerdict(this.label);

  final String label;
}

/// Classifies [question] into choice, locally auto-gradable calculation/short
/// answer, or open-ended/self-assessed.
EduMockQuestionKind classifyMockQuestion(EduParsedQuestion question) {
  if (question.isChoice) return EduMockQuestionKind.choice;
  if (!question.hasVerifiedAnswer) return EduMockQuestionKind.openEnded;

  final answer = question.maskedAnswer!.trim();
  if (answer.isEmpty) return EduMockQuestionKind.openEnded;
  if (_parseBooleanAnswer(answer) != null) return EduMockQuestionKind.calculation;
  if (isObjectiveShortAnswer(answer)) return EduMockQuestionKind.calculation;
  if (_looksLikeSymbolicMathAnswer(answer)) return EduMockQuestionKind.calculation;
  return EduMockQuestionKind.openEnded;
}

bool _looksLikeSymbolicMathAnswer(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > 160) return false;
  if (_kHanCharRe.hasMatch(trimmed)) return false;
  final stripped = trimmed.replaceAll(RegExp(r'^[$\\(\[\s]+|[$\\)\]\s]+$'), '').trim();
  if (stripped.isEmpty) return false;
  // Prevent plain English words/acronyms (e.g. "DNA", "ATP", "photosynthesis")
  // from being tokenized as implicit products of single-letter variables.
  if (_kPlainEnglishWordRe.hasMatch(stripped) && !_kMathSignalRe.hasMatch(stripped)) return false;
  if (RegExp(r'[A-Za-z]{4,}\s+[A-Za-z]{3,}').hasMatch(stripped)) return false;
  return EduMathVerifier.checkEquivalence(trimmed, trimmed).equivalent == true;
}

/// Resolves the positive point value for [question], falling back to a clear
/// university-paper default when the imported paper omitted point labels.
double effectiveMockQuestionPoints(EduParsedQuestion question) {
  final pts = question.points;
  if (pts != null && pts.isFinite && pts > 0) return pts;
  return question.isChoice ? 5.0 : 10.0;
}

/// Auto-estimates a realistic exam duration (in minutes) from question weights
/// and difficulty, rounded up to a 5-minute multiple within `[15, 180]`.
int estimateMockExamMinutes(List<EduParsedQuestion> questions) {
  if (questions.isEmpty) return 30;
  var rawMinutes = 0;
  for (final q in questions) {
    rawMinutes += estimateQuestionMinutes(q);
  }
  final rounded = ((rawMinutes + 4) ~/ 5) * 5;
  return rounded.clamp(15, 180);
}

/// Resolves the 0-based correct option index for a verified choice question.
int? resolveChoiceCorrectIndex(EduParsedQuestion question) {
  if (!question.isChoice || !question.hasVerifiedAnswer) return null;
  final direct = question.correctOptionIndex;
  if (direct != null && direct >= 0 && direct < question.options.length) {
    return direct;
  }
  final raw = question.maskedAnswer;
  if (raw == null) return null;
  final match = _kChoiceLetterRe.firstMatch(normalizeHalfWidth(raw).trim());
  if (match == null) return null;
  final idx = _kChoiceLetters.indexOf(match.group(1)!.toUpperCase());
  return (idx >= 0 && idx < question.options.length) ? idx : null;
}

/// Formats seconds into tabular `MM:SS` or `H:MM:SS`.
String formatMockExamClock(int seconds) {
  final clamped = math.max(0, seconds);
  final hours = clamped ~/ 3600;
  final mins = (clamped % 3600) ~/ 60;
  final secs = clamped % 60;
  final mm = mins.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Formats a point value cleanly (`10` instead of `10.0`, `7.5` kept as `7.5`).
String formatMockPoints(double points) {
  if (!points.isFinite) return '0';
  final rounded = (points * 10).round() / 10.0;
  if ((rounded - rounded.roundToDouble()).abs() < 1e-6) {
    return rounded.round().toString();
  }
  return rounded.toStringAsFixed(1);
}

/// Deterministic draft identifier for a paper within a host scope.
String computeMockExamId({
  required String paperTitle,
  required String subject,
  required List<EduParsedQuestion> questions,
}) {
  final payload = jsonEncode(<Object?>[
    normalizeEduSubjectDisplayName(subject),
    paperTitle.trim(),
    [for (final q in questions) q.id],
  ]);
  final digest = sha256.convert(utf8.encode(payload)).toString().substring(0, 16);
  return 'mock_$digest';
}

// ---------------------------------------------------------------------------
// Per-Question Live Response State
// ---------------------------------------------------------------------------

/// Student interaction state for a single question inside a mock exam.
final class EduMockQuestionResponse {
  const EduMockQuestionResponse({
    required this.questionId,
    this.userAnswer = '',
    this.selectedOptionIndex,
    this.confidence,
    this.flaggedForReview = false,
    this.elapsedSeconds = 0,
    this.peekedAnswer = false,
    this.solutionRevealed = false,
    this.selfScoreRatio,
    this.mistakeCategory,
  });

  final String questionId;
  final String userAnswer;
  final int? selectedOptionIndex;
  final EduMockConfidence? confidence;
  final bool flaggedForReview;
  final int elapsedSeconds;

  /// Permanently `true` once the student force-peeks during practice mode.
  /// Never cleared so independent-pass credit can never be reclaimed.
  final bool peekedAnswer;

  /// Whether the reference solution has been uncovered post-submit for honest
  /// self-rating (requires a non-empty key-points attempt or a 0% concession).
  final bool solutionRevealed;

  /// Honest post-submit self-rating in `{0.0, 0.5, 1.0}` for open-ended or
  /// unverified questions.
  final double? selfScoreRatio;

  /// Optional cognitive mistake root cause tagged during post-exam review.
  final EduMistakeCategory? mistakeCategory;

  bool get hasAttempt => selectedOptionIndex != null || userAnswer.trim().isNotEmpty;

  EduMockQuestionResponse copyWith({
    String? userAnswer,
    int? selectedOptionIndex,
    bool clearSelectedOptionIndex = false,
    EduMockConfidence? confidence,
    bool clearConfidence = false,
    bool? flaggedForReview,
    int? elapsedSeconds,
    bool? peekedAnswer,
    bool? solutionRevealed,
    double? selfScoreRatio,
    bool clearSelfScoreRatio = false,
    EduMistakeCategory? mistakeCategory,
    bool clearMistakeCategory = false,
  }) => EduMockQuestionResponse(
    questionId: questionId,
    userAnswer: userAnswer ?? this.userAnswer,
    selectedOptionIndex: clearSelectedOptionIndex ? null : (selectedOptionIndex ?? this.selectedOptionIndex),
    confidence: clearConfidence ? null : (confidence ?? this.confidence),
    flaggedForReview: flaggedForReview ?? this.flaggedForReview,
    elapsedSeconds: math.max(0, elapsedSeconds ?? this.elapsedSeconds),
    // Monotonic taint: once peeked, never untainted.
    peekedAnswer: this.peekedAnswer || (peekedAnswer ?? false),
    solutionRevealed: this.solutionRevealed || (solutionRevealed ?? false),
    selfScoreRatio: clearSelfScoreRatio ? null : (selfScoreRatio ?? this.selfScoreRatio),
    mistakeCategory: clearMistakeCategory ? null : (mistakeCategory ?? this.mistakeCategory),
  );

  Map<String, Object?> toJson() => {
    'questionId': questionId,
    'userAnswer': userAnswer,
    if (selectedOptionIndex != null) 'selectedOptionIndex': selectedOptionIndex,
    if (confidence != null) 'confidence': confidence!.wireValue,
    'flaggedForReview': flaggedForReview,
    'elapsedSeconds': elapsedSeconds,
    'peekedAnswer': peekedAnswer,
    'solutionRevealed': solutionRevealed,
    if (selfScoreRatio != null) 'selfScoreRatio': selfScoreRatio,
    if (mistakeCategory != null) 'mistakeCategory': mistakeCategory!.wireValue,
  };

  static EduMockQuestionResponse? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _nonEmptyString(raw['questionId']);
    if (id == null) return null;
    final rawRatio = raw['selfScoreRatio'];
    final double? ratio = rawRatio is num && rawRatio.isFinite ? _snapSelfRating(rawRatio.toDouble()) : null;
    final rawOpt = raw['selectedOptionIndex'];
    final int? selectedOption = rawOpt is num && rawOpt.isFinite && rawOpt.toInt() >= 0 ? rawOpt.toInt() : null;
    final rawElapsed = raw['elapsedSeconds'];
    final elapsed = rawElapsed is num && rawElapsed.isFinite ? math.max(0, rawElapsed.toInt()) : 0;

    return EduMockQuestionResponse(
      questionId: id,
      userAnswer: raw['userAnswer'] is String ? raw['userAnswer'] as String : '',
      selectedOptionIndex: selectedOption,
      confidence: EduMockConfidence.tryParse(raw['confidence']),
      flaggedForReview: raw['flaggedForReview'] == true,
      elapsedSeconds: elapsed,
      peekedAnswer: raw['peekedAnswer'] == true,
      solutionRevealed: raw['solutionRevealed'] == true,
      selfScoreRatio: ratio,
      mistakeCategory: EduMistakeCategory.tryParse(raw['mistakeCategory']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMockQuestionResponse &&
          questionId == other.questionId &&
          userAnswer == other.userAnswer &&
          selectedOptionIndex == other.selectedOptionIndex &&
          confidence == other.confidence &&
          flaggedForReview == other.flaggedForReview &&
          elapsedSeconds == other.elapsedSeconds &&
          peekedAnswer == other.peekedAnswer &&
          solutionRevealed == other.solutionRevealed &&
          selfScoreRatio == other.selfScoreRatio &&
          mistakeCategory == other.mistakeCategory;

  @override
  int get hashCode => Object.hash(
    questionId,
    userAnswer,
    selectedOptionIndex,
    confidence,
    flaggedForReview,
    elapsedSeconds,
    peekedAnswer,
    solutionRevealed,
    selfScoreRatio,
    mistakeCategory,
  );
}

// ---------------------------------------------------------------------------
// Post-Submit Grading & Diagnostic Models
// ---------------------------------------------------------------------------

/// Graded outcome of one question after exam submission.
final class EduMockQuestionGrade {
  const EduMockQuestionGrade({
    required this.question,
    required this.kind,
    required this.response,
    required this.verdict,
    required this.earnedPoints,
    required this.maxPoints,
    required this.isSelfAssessed,
    required this.independentPass,
    required this.isHighConfidenceMiss,
    required this.exactRational,
    required this.detail,
  });

  final EduParsedQuestion question;
  final EduMockQuestionKind kind;
  final EduMockQuestionResponse response;
  final EduMockGradeVerdict verdict;
  final double earnedPoints;
  final double maxPoints;

  /// Always `true` for open-ended, unverified, or indeterminate items.
  final bool isSelfAssessed;

  /// Strictly `true` ONLY when deterministically verified correct without
  /// peeking on a question with [EduAnswerStatus.verified].
  final bool independentPass;

  /// `true` when the student marked [EduMockConfidence.high] ("有把握") yet
  /// failed to earn full unpeeked credit.
  final bool isHighConfidenceMiss;

  /// `true` when [EduMathVerifier] verified the result via exact rational math.
  final bool exactRational;

  final String detail;

  double get lostPoints => math.max(0.0, maxPoints - earnedPoints);

  bool get isPendingSelfAssessment => verdict == EduMockGradeVerdict.pendingSelfAssessment;

  /// Whether this question needs closed-book retest / ledger follow-up.
  bool get needsFollowUp =>
      response.peekedAnswer ||
      question.answerStatus != EduAnswerStatus.verified ||
      lostPoints > 1e-6 ||
      isPendingSelfAssessment ||
      verdict == EduMockGradeVerdict.unanswered ||
      verdict == EduMockGradeVerdict.incorrect ||
      verdict == EduMockGradeVerdict.selfAssessedMiss ||
      verdict == EduMockGradeVerdict.selfAssessedPartial;

  /// Whether this question achieved an honest verified self-check pass
  /// (recorded as `self_checked`, never `independent_pass`).
  bool get isVerifiedSelfCheckedPass =>
      isSelfAssessed &&
      !response.peekedAnswer &&
      question.answerStatus == EduAnswerStatus.verified &&
      verdict == EduMockGradeVerdict.selfAssessedFull;
}

/// Score-loss breakdown for one chapter/topic, ranked by largest recoverable
/// point opportunity.
final class EduMockTopicLoss {
  EduMockTopicLoss({
    required this.topic,
    required this.earned,
    required this.max,
    required this.lostPoints,
    required this.questionCount,
    required List<String> missedQuestionIds,
  }) : missedQuestionIds = List<String>.unmodifiable(missedQuestionIds);

  final String topic;
  final double earned;
  final double max;
  final double lostPoints;
  final int questionCount;
  final List<String> missedQuestionIds;

  double get accuracyPercent => max > 0 ? (earned / max * 100.0).clamp(0.0, 100.0) : 0.0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMockTopicLoss &&
          topic == other.topic &&
          (earned - other.earned).abs() < 1e-6 &&
          (max - other.max).abs() < 1e-6 &&
          (lostPoints - other.lostPoints).abs() < 1e-6 &&
          questionCount == other.questionCount &&
          _listEquals(missedQuestionIds, other.missedQuestionIds);

  @override
  int get hashCode => Object.hash(
    topic,
    earned.toStringAsFixed(3),
    max.toStringAsFixed(3),
    lostPoints.toStringAsFixed(3),
    questionCount,
    Object.hashAll(missedQuestionIds),
  );
}

/// Structured handoff payload converting missed/trap/unverified exam items into
/// an immediate closed-book retest or study-ledger batch update.
final class EduMockMissedHandoff {
  EduMockMissedHandoff({
    required this.paperTitle,
    required this.subject,
    required List<EduParsedQuestion> missedQuestions,
    required List<String> highConfidenceTrapIds,
    required List<String> overtimeQuestionIds,
    required Map<String, EduMistakeCategory> mistakeCategoriesByQuestionId,
    required Map<String, String> ledgerKeysByQuestionId,
    required Map<String, String> diagnosticNotesByQuestionId,
    required Set<String> peekedQuestionIds,
  }) : missedQuestions = List<EduParsedQuestion>.unmodifiable(missedQuestions),
       missedQuestionIds = List<String>.unmodifiable([for (final q in missedQuestions) q.id]),
       highConfidenceTrapIds = List<String>.unmodifiable(highConfidenceTrapIds),
       overtimeQuestionIds = List<String>.unmodifiable(overtimeQuestionIds),
       mistakeCategoriesByQuestionId = Map<String, EduMistakeCategory>.unmodifiable(mistakeCategoriesByQuestionId),
       ledgerKeysByQuestionId = Map<String, String>.unmodifiable(ledgerKeysByQuestionId),
       diagnosticNotesByQuestionId = Map<String, String>.unmodifiable(diagnosticNotesByQuestionId),
       peekedQuestionIds = Set<String>.unmodifiable(peekedQuestionIds);

  final String paperTitle;
  final String subject;
  final List<EduParsedQuestion> missedQuestions;
  final List<String> missedQuestionIds;
  final List<String> highConfidenceTrapIds;
  final List<String> overtimeQuestionIds;
  final Map<String, EduMistakeCategory> mistakeCategoriesByQuestionId;
  final Map<String, String> ledgerKeysByQuestionId;
  final Map<String, String> diagnosticNotesByQuestionId;
  final Set<String> peekedQuestionIds;

  bool get isEmpty => missedQuestions.isEmpty;
  bool get isNotEmpty => missedQuestions.isNotEmpty;

  /// Zero-answer-leak Markdown review sheet for missed items.
  String summaryMarkdown() {
    final buf = StringBuffer()
      ..writeln('## $paperTitle · 模考丢分复测清单')
      ..writeln();
    if (missedQuestions.isEmpty) {
      buf.write('本卷题目均已完成独立验证，可按间隔复测计划巩固。');
      return buf.toString();
    }
    buf.writeln('- 待闭卷重刷：${missedQuestions.length} 题');
    if (highConfidenceTrapIds.isNotEmpty) {
      buf.writeln('- 高置信度陷阱（有把握却答错）：${highConfidenceTrapIds.length} 题');
    }
    if (overtimeQuestionIds.isNotEmpty) {
      buf.writeln('- 耗时瓶颈题：${overtimeQuestionIds.length} 题');
    }
    buf.writeln();
    for (final q in missedQuestions) {
      final cat = mistakeCategoriesByQuestionId[q.id]?.label ?? EduMistakeCategory.conceptConfusion.label;
      final trapTag = highConfidenceTrapIds.contains(q.id) ? '【高置信错】' : '';
      final stemPreview = _clipSingleLine(sanitizeMockOptionText(q.studentStem), 68);
      buf.writeln('- 第 ${q.numberLabel} 题（${_normalizedTopic(q.topic)} · $cat）$trapTag：$stemPreview');
    }
    return buf.toString().trimRight();
  }
}

/// Outcome of syncing a mock exam's missed items into [StudyLedgerLocalWriter].
final class EduMockLedgerSyncResult {
  EduMockLedgerSyncResult({
    required this.writtenCount,
    required this.skippedCount,
    required List<String> failedKeys,
    required Map<String, StudyLedgerWriteResult> resultsByKey,
  }) : failedKeys = List<String>.unmodifiable(failedKeys),
       resultsByKey = Map<String, StudyLedgerWriteResult>.unmodifiable(resultsByKey);

  final int writtenCount;
  final int skippedCount;
  final List<String> failedKeys;
  final Map<String, StudyLedgerWriteResult> resultsByKey;

  bool get ok => failedKeys.isEmpty;
}

/// Comprehensive post-submit score-gap, topic-loss, pacing, and trap report.
final class EduMockExamReport {
  EduMockExamReport({
    required this.paperTitle,
    required this.subject,
    required this.durationMinutes,
    required this.totalElapsedSeconds,
    required this.targetScorePercent,
    required this.autoSubmittedByTimeout,
    this.isSamePaperRetest = false,
    required List<EduMockQuestionGrade> grades,
    required List<EduMockTopicLoss> topicLosses,
    required List<String> overtimeQuestionIds,
  }) : grades = List<EduMockQuestionGrade>.unmodifiable(grades),
       topicLosses = List<EduMockTopicLoss>.unmodifiable(topicLosses),
       overtimeQuestionIds = List<String>.unmodifiable(overtimeQuestionIds);

  final String paperTitle;
  final String subject;
  final int durationMinutes;
  final int totalElapsedSeconds;
  final double targetScorePercent;
  final bool autoSubmittedByTimeout;
  final bool isSamePaperRetest;
  final List<EduMockQuestionGrade> grades;

  /// Per-topic losses sorted descending by [EduMockTopicLoss.lostPoints].
  final List<EduMockTopicLoss> topicLosses;

  /// Slowest questions that exceeded the exam pacing threshold, sorted slowest-first.
  final List<String> overtimeQuestionIds;

  int get totalQuestions => grades.length;

  int get answeredCount => grades.where((g) => g.response.hasAttempt).length;

  int get independentPassCount => grades.where((g) => g.independentPass).length;

  int get pendingSelfAssessmentCount => grades.where((g) => g.isPendingSelfAssessment).length;

  int get peekedCount => grades.where((g) => g.response.peekedAnswer).length;

  double get maxScore => grades.fold<double>(0.0, (sum, g) => sum + g.maxPoints);

  double get earnedScore => grades.fold<double>(0.0, (sum, g) => sum + g.earnedPoints);

  double get scorePercent => maxScore > 0 ? (earnedScore / maxScore * 100.0).clamp(0.0, 100.0) : 0.0;

  double get targetScorePoints => maxScore * (targetScorePercent.clamp(0.0, 100.0) / 100.0);

  /// Points still needed to reach [targetScorePercent] (`0.0` once met/exceeded).
  double get scoreGapPoints => math.max(0.0, targetScorePoints - earnedScore);

  /// Percentage points still needed to reach [targetScorePercent] (`0.0` once met/exceeded).
  double get scoreGapPercent => math.max(0.0, targetScorePercent - scorePercent);

  /// Positive when above target, negative when below target.
  double get signedTargetDeltaPoints => earnedScore - targetScorePoints;

  bool get metTarget => maxScore > 0 && earnedScore + 1e-6 >= targetScorePoints;

  int get configuredDurationSeconds => math.max(60, durationMinutes * 60);

  double get averageSecondsPerQuestion => grades.isEmpty ? 0.0 : totalElapsedSeconds / grades.length;

  double get budgetSecondsPerQuestion => grades.isEmpty ? 0.0 : configuredDurationSeconds / grades.length;

  /// Questions marked "有把握" ([EduMockConfidence.high]) that still lost points.
  List<EduMockQuestionGrade> get highConfidenceMisses => List<EduMockQuestionGrade>.unmodifiable([
    for (final g in grades)
      if (g.isHighConfidenceMiss) g,
  ]);

  List<String> get highConfidenceMissIds => List<String>.unmodifiable([
    for (final g in grades)
      if (g.isHighConfidenceMiss) g.question.id,
  ]);

  List<EduMockQuestionGrade> get missedGrades => List<EduMockQuestionGrade>.unmodifiable([
    for (final g in grades)
      if (g.needsFollowUp) g,
  ]);

  List<String> get missedQuestionIds => List<String>.unmodifiable([
    for (final g in grades)
      if (g.needsFollowUp) g.question.id,
  ]);

  EduMockQuestionGrade? gradeById(String questionId) {
    for (final g in grades) {
      if (g.question.id == questionId) return g;
    }
    return null;
  }

  /// Builds a prioritized handoff of missed/trap/unverified questions for
  /// immediate closed-book retest or study-ledger synchronization.
  EduMockMissedHandoff buildMissedHandoff() {
    final topicRank = <String, int>{
      for (var i = 0; i < topicLosses.length; i++) topicLosses[i].topic: i,
    };
    final originalOrder = <String, int>{
      for (var i = 0; i < grades.length; i++) grades[i].question.id: i,
    };
    final missed = missedGrades.toList()
      ..sort((a, b) {
        // High-confidence traps first, then largest score-loss topics, then higher points, then paper order.
        final trapCmp = (b.isHighConfidenceMiss ? 1 : 0).compareTo(a.isHighConfidenceMiss ? 1 : 0);
        if (trapCmp != 0) return trapCmp;
        final ta = topicRank[_normalizedTopic(a.question.topic)] ?? 9999;
        final tb = topicRank[_normalizedTopic(b.question.topic)] ?? 9999;
        if (ta != tb) return ta.compareTo(tb);
        final ptsCmp = b.lostPoints.compareTo(a.lostPoints);
        if (ptsCmp != 0) return ptsCmp;
        return (originalOrder[a.question.id] ?? 0).compareTo(originalOrder[b.question.id] ?? 0);
      });

    final effectiveSubject = _effectiveSubject(subject, paperTitle);
    final categories = <String, EduMistakeCategory>{};
    final ledgerKeys = <String, String>{};
    final notes = <String, String>{};
    final peekedIds = <String>{};

    for (final g in missed) {
      final q = g.question;
      final inferred = g.response.mistakeCategory ?? _inferDefaultMistakeCategory(g, overtimeQuestionIds);
      categories[q.id] = inferred;
      ledgerKeys[q.id] = eduLedgerKeyForQuestion(subject: effectiveSubject, question: q);
      if (g.response.peekedAnswer) peekedIds.add(q.id);
      notes[q.id] = _buildLedgerNote(g, overtimeQuestionIds.contains(q.id));
    }

    return EduMockMissedHandoff(
      paperTitle: paperTitle,
      subject: effectiveSubject,
      missedQuestions: [for (final g in missed) g.question],
      highConfidenceTrapIds: highConfidenceMissIds,
      overtimeQuestionIds: overtimeQuestionIds,
      mistakeCategoriesByQuestionId: categories,
      ledgerKeysByQuestionId: ledgerKeys,
      diagnosticNotesByQuestionId: notes,
      peekedQuestionIds: peekedIds,
    );
  }

  /// Writes missed/trap/peeked/unverified items to [ledgerWriter] while
  /// strictly honoring DSH-EDU's anti-self-deception invariant:
  /// - Peeked items use `recordAssist` so the original key stays tainted.
  /// - Missed items whose reference answer/explanation was viewed also record
  ///   `recordView` (`seenAnswer: true`) before `recordNeedsReview` so direct
  ///   `recordIndependentPass` on the original key stays blocked.
  /// - Verified unpeeked 100% self-assessed essays use `recordSelfCheck(ok: true)`
  ///   (`self_checked`), never `independent_pass`.
  Future<EduMockLedgerSyncResult> syncMissedToStudyLedger({
    required StudyLedgerLocalWriter ledgerWriter,
    String? sessionId,
    Set<String> revealedSolutionIds = const <String>{},
    DateTime? now,
  }) async {
    final handoff = buildMissedHandoff();
    final effectiveSubject = handoff.subject;
    var written = 0;
    var skipped = 0;
    final failedKeys = <String>[];
    final resultsByKey = <String, StudyLedgerWriteResult>{};

    for (final g in grades) {
      final q = g.question;
      final key = eduLedgerKeyForQuestion(subject: effectiveSubject, question: q);
      final sourceRef = '${q.sourceFile} · ${q.pageLabel}';

      if (g.needsFollowUp) {
        final category = handoff.mistakeCategoriesByQuestionId[q.id] ?? EduMistakeCategory.conceptConfusion;
        final note = handoff.diagnosticNotesByQuestionId[q.id] ?? _buildLedgerNote(g, false);
        final StudyLedgerWriteResult res;
        if (g.response.peekedAnswer) {
          res = await ledgerWriter.recordAssist(
            key: key,
            sessionId: sessionId,
            source: q.sourceFile,
            sourceRef: sourceRef,
            mistake: category.label,
            note: note,
            now: now,
          );
        } else {
          final sawSolution = g.response.solutionRevealed || revealedSolutionIds.contains(q.id);
          if (sawSolution) {
            final viewRes = await ledgerWriter.recordView(
              key: key,
              sessionId: sessionId,
              source: q.sourceFile,
              sourceRef: sourceRef,
              mistake: category.label,
              note: note,
              now: now,
            );
            if (!viewRes.ok) {
              resultsByKey[key] = viewRes;
              failedKeys.add(key);
              continue;
            }
          }
          res = await ledgerWriter.recordNeedsReview(
            key: key,
            sessionId: sessionId,
            source: q.sourceFile,
            sourceRef: sourceRef,
            mistake: category.label,
            note: note,
            now: now,
          );
        }
        resultsByKey[key] = res;
        if (res.ok) {
          written++;
        } else {
          failedKeys.add(key);
        }
      } else if (g.isVerifiedSelfCheckedPass) {
        final res = await ledgerWriter.recordSelfCheck(
          key: key,
          ok: true,
          sessionId: sessionId,
          source: q.sourceFile,
          sourceRef: sourceRef,
          note: '模考主观题自评要点全对（未偷看）',
          now: now,
        );
        resultsByKey[key] = res;
        if (res.ok) {
          written++;
        } else {
          failedKeys.add(key);
        }
      } else {
        skipped++;
      }
    }

    return EduMockLedgerSyncResult(
      writtenCount: written,
      skippedCount: skipped,
      failedKeys: failedKeys,
      resultsByKey: resultsByKey,
    );
  }
}

// ---------------------------------------------------------------------------
// Immutable Timed Closed-Book Mock Exam Session
// ---------------------------------------------------------------------------

/// Immutable pure-Dart state machine for one timed closed-book past-paper
/// mock exam. Every state transition returns a new session with a strictly
/// increasing [epoch] for monotonic crash-safe persistence.
final class EduMockExamSession {
  EduMockExamSession._({
    required this.examId,
    required this.hostScope,
    required this.paperTitle,
    required this.subject,
    required List<EduParsedQuestion> questions,
    required this.durationMinutes,
    required this.targetScorePercent,
    required this.practiceMode,
    this.isSamePaperRetest = false,
    required this.status,
    required this.currentIndex,
    required this.remainingSeconds,
    required this.totalElapsedSeconds,
    required this.paused,
    required this.autoSubmittedByTimeout,
    required this.epoch,
    required Map<String, EduMockQuestionResponse> responses,
    this.startedAt,
    this.submittedAt,
    required this.updatedAt,
  }) : questions = List<EduParsedQuestion>.unmodifiable(questions),
       responses = Map<String, EduMockQuestionResponse>.unmodifiable(responses);

  /// Creates a new configurable mock exam session from parsed [questions].
  factory EduMockExamSession.create({
    required String paperTitle,
    required List<EduParsedQuestion> questions,
    String subject = '',
    int? durationMinutes,
    double targetScorePercent = 85.0,
    bool practiceMode = false,
    bool isSamePaperRetest = false,
    String hostScope = 'local',
    String? examId,
    int initialEpoch = 1,
    DateTime? now,
  }) {
    final cleanTitle = paperTitle.trim().isEmpty ? '往年卷模拟考' : paperTitle.trim();
    final cleanSubject = normalizeEduSubjectDisplayName(subject);
    final effectiveDuration = (durationMinutes ?? estimateMockExamMinutes(questions)).clamp(5, 300);
    final effectiveTarget = targetScorePercent.isFinite ? targetScorePercent.clamp(10.0, 100.0) : 85.0;
    final cleanScope = hostScope.trim().isEmpty ? 'local' : hostScope.trim();
    final ts = (now ?? DateTime.now()).toUtc();
    final initialResponses = <String, EduMockQuestionResponse>{
      for (final q in questions) q.id: EduMockQuestionResponse(questionId: q.id),
    };
    return EduMockExamSession._(
      examId: (examId != null && examId.trim().isNotEmpty)
          ? examId.trim()
          : computeMockExamId(paperTitle: cleanTitle, subject: cleanSubject, questions: questions),
      hostScope: cleanScope,
      paperTitle: cleanTitle,
      subject: cleanSubject,
      questions: questions,
      durationMinutes: effectiveDuration,
      targetScorePercent: effectiveTarget,
      practiceMode: practiceMode,
      isSamePaperRetest: isSamePaperRetest,
      status: EduMockExamStatus.configuring,
      currentIndex: 0,
      remainingSeconds: effectiveDuration * 60,
      totalElapsedSeconds: 0,
      paused: false,
      autoSubmittedByTimeout: false,
      epoch: math.max(1, initialEpoch),
      responses: initialResponses,
      updatedAt: ts,
    );
  }

  /// Creates a mock exam directly from a bookshelf [EduMaterialRecord].
  factory EduMockExamSession.fromMaterialRecord(
    EduMaterialRecord record, {
    String subject = '',
    int? durationMinutes,
    double targetScorePercent = 85.0,
    bool practiceMode = false,
    String hostScope = 'local',
    DateTime? now,
  }) {
    final questions = eduQuestionsFromRecord(record);
    return EduMockExamSession.create(
      paperTitle: record.fileName,
      questions: questions,
      subject: subject,
      durationMinutes: durationMinutes,
      targetScorePercent: targetScorePercent,
      practiceMode: practiceMode,
      hostScope: hostScope,
      now: now,
    );
  }

  /// Creates a mock exam directly from an extracted [EduExtractedMaterial].
  factory EduMockExamSession.fromExtractedMaterial(
    EduExtractedMaterial material, {
    String subject = '',
    int? durationMinutes,
    double targetScorePercent = 85.0,
    bool practiceMode = false,
    String hostScope = 'local',
    DateTime? now,
  }) {
    final questions = splitExamQuestions(material);
    return EduMockExamSession.create(
      paperTitle: material.fileName,
      questions: questions,
      subject: subject,
      durationMinutes: durationMinutes,
      targetScorePercent: targetScorePercent,
      practiceMode: practiceMode,
      hostScope: hostScope,
      now: now,
    );
  }

  /// Creates a focused closed-book retest session containing ONLY the missed
  /// questions from [handoff] ("只重刷丢分题"). Marks [isSamePaperRetest] so
  /// re-solving identical previously seen questions never grants `independentPass`.
  factory EduMockExamSession.retestMissed(
    EduMockMissedHandoff handoff, {
    int? durationMinutes,
    double targetScorePercent = 90.0,
    String hostScope = 'local',
    int initialEpoch = 1,
    DateTime? now,
  }) {
    return EduMockExamSession.create(
      paperTitle: '${handoff.paperTitle} · 丢分题闭卷重刷',
      questions: handoff.missedQuestions,
      subject: handoff.subject,
      durationMinutes: durationMinutes ?? estimateMockExamMinutes(handoff.missedQuestions),
      targetScorePercent: targetScorePercent,
      practiceMode: false,
      isSamePaperRetest: true,
      hostScope: hostScope,
      initialEpoch: initialEpoch,
      now: now,
    );
  }

  final String examId;
  final String hostScope;
  final String paperTitle;
  final String subject;
  final List<EduParsedQuestion> questions;
  final int durationMinutes;
  final double targetScorePercent;

  /// When `false` (default strict closed-book mock exam), peeking before submit
  /// is completely locked. When `true`, force-peeking is allowed but permanently
  /// taints that question as `peekedAnswer = true` with 0 independent-pass credit.
  final bool practiceMode;

  /// `true` when created from [retestMissed] on the same original questions so
  /// post-submit grading records correction credit without claiming `independentPass`.
  final bool isSamePaperRetest;

  final EduMockExamStatus status;
  final int currentIndex;
  final int remainingSeconds;
  final int totalElapsedSeconds;
  final bool paused;
  final bool autoSubmittedByTimeout;

  /// Strictly monotonic counter incremented on every mutation for async race
  /// protection during crash-safe persistence.
  final int epoch;

  final Map<String, EduMockQuestionResponse> responses;
  final DateTime? startedAt;
  final DateTime? submittedAt;
  final DateTime updatedAt;

  bool get isEmpty => questions.isEmpty;
  int get totalQuestions => questions.length;
  bool get isConfiguring => status == EduMockExamStatus.configuring;
  bool get isInProgress => status == EduMockExamStatus.inProgress;
  bool get isSubmitted => status == EduMockExamStatus.submitted;

  double get maxScore => questions.fold<double>(0.0, (sum, q) => sum + effectiveMockQuestionPoints(q));

  EduParsedQuestion? get currentQuestion =>
      (currentIndex >= 0 && currentIndex < questions.length) ? questions[currentIndex] : null;

  EduMockQuestionResponse responseFor(String questionId) =>
      responses[questionId] ?? EduMockQuestionResponse(questionId: questionId);

  int get answeredCount => [
    for (final q in questions)
      if (responseFor(q.id).hasAttempt) q.id,
  ].length;

  int get unansweredCount => math.max(0, questions.length - answeredCount);

  int get flaggedCount => [
    for (final q in questions)
      if (responseFor(q.id).flaggedForReview) q.id,
  ].length;

  bool get isFirstQuestion => currentIndex <= 0;
  bool get isLastQuestion => questions.isEmpty || currentIndex >= questions.length - 1;

  /// Whether a pre-submit answer peek is visible for [questionId].
  /// Always `false` in closed-book mode before submission.
  bool isPreSubmitAnswerVisible(String questionId) =>
      practiceMode && isInProgress && responseFor(questionId).peekedAnswer;

  /// Whether the student has satisfied the key-points attempt requirement to
  /// uncover [EduParsedQuestion.maskedAnswer] for post-submit self-rating.
  bool canRevealPostSubmitSolution(String questionId) =>
      isSubmitted && responseFor(questionId).userAnswer.trim().isNotEmpty;

  // -- Configuration phase transitions --------------------------------------

  EduMockExamSession withDurationMinutes(int minutes, {DateTime? now}) {
    if (!isConfiguring) return this;
    final clamped = minutes.clamp(5, 300);
    if (clamped == durationMinutes) return this;
    return _next(
      durationMinutes: clamped,
      remainingSeconds: clamped * 60,
      now: now,
    );
  }

  EduMockExamSession withTargetScorePercent(double percent, {DateTime? now}) {
    if (!isConfiguring || !percent.isFinite) return this;
    final clamped = percent.clamp(10.0, 100.0);
    if ((clamped - targetScorePercent).abs() < 1e-6) return this;
    return _next(targetScorePercent: clamped, now: now);
  }

  EduMockExamSession withPracticeMode(bool enabled, {DateTime? now}) {
    if (!isConfiguring || enabled == practiceMode) return this;
    return _next(practiceMode: enabled, now: now);
  }

  EduMockExamSession start({DateTime? now}) {
    if (!isConfiguring || questions.isEmpty) return this;
    final ts = (now ?? DateTime.now()).toUtc();
    return _next(
      status: EduMockExamStatus.inProgress,
      remainingSeconds: durationMinutes * 60,
      totalElapsedSeconds: 0,
      currentIndex: 0,
      paused: false,
      startedAt: ts,
      now: ts,
    );
  }

  // -- Live exam transitions ------------------------------------------------

  EduMockExamSession goToQuestion(int index, {DateTime? now}) {
    if (!isInProgress || paused || questions.isEmpty) return this;
    final target = index.clamp(0, questions.length - 1);
    if (target == currentIndex) return this;
    return _next(currentIndex: target, now: now);
  }

  EduMockExamSession nextQuestion({DateTime? now}) => goToQuestion(currentIndex + 1, now: now);

  EduMockExamSession previousQuestion({DateTime? now}) => goToQuestion(currentIndex - 1, now: now);

  EduMockExamSession selectOption(String questionId, int optionIndex, {DateTime? now}) {
    if (!isInProgress || paused) return this;
    final q = _questionById(questionId);
    if (q == null || !q.isChoice || optionIndex < 0 || optionIndex >= q.options.length) {
      return this;
    }
    final letter = optionIndex < _kChoiceLetters.length ? _kChoiceLetters[optionIndex] : '${optionIndex + 1}';
    final current = responseFor(questionId);
    if (current.selectedOptionIndex == optionIndex && current.userAnswer == letter) {
      return this;
    }
    return _updateResponse(
      questionId,
      current.copyWith(selectedOptionIndex: optionIndex, userAnswer: letter),
      now: now,
    );
  }

  EduMockExamSession updateAnswerText(String questionId, String text, {DateTime? now}) {
    if (!isInProgress || paused || _questionById(questionId) == null) return this;
    final current = responseFor(questionId);
    if (current.userAnswer == text) return this;
    return _updateResponse(questionId, current.copyWith(userAnswer: text), now: now);
  }

  EduMockExamSession setConfidence(String questionId, EduMockConfidence? confidence, {DateTime? now}) {
    if (!isInProgress || paused || _questionById(questionId) == null) return this;
    final current = responseFor(questionId);
    if (current.confidence == confidence) return this;
    return _updateResponse(
      questionId,
      confidence == null ? current.copyWith(clearConfidence: true) : current.copyWith(confidence: confidence),
      now: now,
    );
  }

  EduMockExamSession toggleFlag(String questionId, {DateTime? now}) {
    if (!isInProgress || paused || _questionById(questionId) == null) return this;
    final current = responseFor(questionId);
    return _updateResponse(
      questionId,
      current.copyWith(flaggedForReview: !current.flaggedForReview),
      now: now,
    );
  }

  EduMockExamSession togglePause({DateTime? now}) {
    if (!isInProgress) return this;
    return _next(paused: !paused, now: now);
  }

  EduMockExamSession setPaused(bool value, {DateTime? now}) {
    if (!isInProgress || paused == value) return this;
    return _next(paused: value, now: now);
  }

  /// Advances the exam timer and active question's pacing stopwatch by [seconds].
  /// Auto-submits the exam cleanly when remaining time hits zero.
  EduMockExamSession tickSeconds(int seconds, {DateTime? now}) {
    if (!isInProgress || paused || seconds <= 0) return this;
    final applied = math.min(seconds, math.max(0, remainingSeconds));
    if (applied <= 0) {
      return submit(byTimeout: true, now: now);
    }
    final nextRemaining = remainingSeconds - applied;
    final nextTotal = totalElapsedSeconds + applied;
    final active = currentQuestion;
    final nextResponses = Map<String, EduMockQuestionResponse>.from(responses);
    if (active != null) {
      final cur = responseFor(active.id);
      nextResponses[active.id] = cur.copyWith(elapsedSeconds: cur.elapsedSeconds + applied);
    }
    final ticked = _next(
      remainingSeconds: nextRemaining,
      totalElapsedSeconds: nextTotal,
      responses: nextResponses,
      now: now,
    );
    if (nextRemaining <= 0) {
      return ticked.submit(byTimeout: true, now: now);
    }
    return ticked;
  }

  EduMockExamSession tickSecond({DateTime? now}) => tickSeconds(1, now: now);

  /// Strictly locked before submit in closed-book mode. In [practiceMode],
  /// force-peeking permanently taints [questionId] with `peekedAnswer = true`
  /// so it receives 0 exam points and 0 independent-pass credit.
  EduMockExamSession peekAnswerInPracticeMode(String questionId, {DateTime? now}) {
    if (!isInProgress || paused || !practiceMode || _questionById(questionId) == null) {
      return this;
    }
    final current = responseFor(questionId);
    if (current.peekedAnswer) return this;
    return _updateResponse(questionId, current.copyWith(peekedAnswer: true), now: now);
  }

  /// Submits the exam and locks all live answers for deterministic grading.
  EduMockExamSession submit({bool byTimeout = false, DateTime? now}) {
    if (isSubmitted || questions.isEmpty) return this;
    final ts = (now ?? DateTime.now()).toUtc();
    return _next(
      status: EduMockExamStatus.submitted,
      paused: true,
      autoSubmittedByTimeout: byTimeout,
      submittedAt: ts,
      now: ts,
    );
  }

  // -- Post-submit self-assessment & mistake-tagging transitions ------------

  /// Reveals [EduParsedQuestion.maskedAnswer] for an open-ended/unverified
  /// question ONLY after submit and ONLY if the student entered a non-empty
  /// key-points attempt first.
  EduMockExamSession revealSolutionForSelfCheck(String questionId, {DateTime? now}) {
    if (!isSubmitted || _questionById(questionId) == null) return this;
    final current = responseFor(questionId);
    if (current.userAnswer.trim().isEmpty || current.solutionRevealed) return this;
    return _updateResponse(questionId, current.copyWith(solutionRevealed: true), now: now);
  }

  /// Records an honest self-rating (`0.0` / `0.5` / `1.0`) for an open-ended
  /// or unverified question after submit.
  ///
  /// Deterministically auto-graded choice/math items ignore self-ratings so
  /// students cannot override automated verdicts. Rating `0.5` or `1.0`
  /// requires a non-empty attempt and prior solution reveal; rating `0.0` is
  /// always permitted as an honest concession and unlocks viewing the solution.
  EduMockExamSession recordSelfRating(String questionId, double ratio, {DateTime? now}) {
    if (!isSubmitted || !ratio.isFinite) return this;
    final q = _questionById(questionId);
    if (q == null) return this;
    final current = responseFor(questionId);
    final grade = _gradeQuestion(q, current, isSamePaperRetest: isSamePaperRetest);
    if (!grade.isSelfAssessed || current.peekedAnswer) return this;
    final snapped = _snapSelfRating(ratio);
    if (snapped > 0.0 && (current.userAnswer.trim().isEmpty || !current.solutionRevealed)) {
      return this;
    }
    return _updateResponse(
      questionId,
      current.copyWith(
        selfScoreRatio: snapped,
        solutionRevealed: snapped == 0.0 ? true : current.solutionRevealed,
      ),
      now: now,
    );
  }

  /// Advances [epoch] strictly past [floorEpoch] when starting a fresh attempt
  /// on the same paper after discarding an older draft.
  EduMockExamSession withMinEpoch(int floorEpoch, {DateTime? now}) {
    if (epoch > floorEpoch) return this;
    return EduMockExamSession._(
      examId: examId,
      hostScope: hostScope,
      paperTitle: paperTitle,
      subject: subject,
      questions: questions,
      durationMinutes: durationMinutes,
      targetScorePercent: targetScorePercent,
      practiceMode: practiceMode,
      isSamePaperRetest: isSamePaperRetest,
      status: status,
      currentIndex: currentIndex,
      remainingSeconds: remainingSeconds,
      totalElapsedSeconds: totalElapsedSeconds,
      paused: paused,
      autoSubmittedByTimeout: autoSubmittedByTimeout,
      epoch: floorEpoch + 1,
      responses: responses,
      startedAt: startedAt,
      submittedAt: submittedAt,
      updatedAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  /// Assigns or clears a cognitive mistake category during post-exam review.
  EduMockExamSession setMistakeCategory(String questionId, EduMistakeCategory? category, {DateTime? now}) {
    if (!isSubmitted || _questionById(questionId) == null) return this;
    final current = responseFor(questionId);
    if (current.mistakeCategory == category) return this;
    return _updateResponse(
      questionId,
      category == null
          ? current.copyWith(clearMistakeCategory: true)
          : current.copyWith(mistakeCategory: category),
      now: now,
    );
  }

  // -- Deterministic Grading & Diagnostic Report ----------------------------

  /// Computes the deterministic score-gap, topic-loss, pacing, and trap report.
  EduMockExamReport buildReport() {
    final grades = <EduMockQuestionGrade>[
      for (final q in questions) _gradeQuestion(q, responseFor(q.id), isSamePaperRetest: isSamePaperRetest),
    ];

    // Group per-topic losses and sort descending by recoverable lost points.
    final topicAcc = <String, _TopicAccumulator>{};
    for (final g in grades) {
      final topic = _normalizedTopic(g.question.topic);
      final acc = topicAcc.putIfAbsent(topic, () => _TopicAccumulator(topic));
      acc.earned += g.earnedPoints;
      acc.max += g.maxPoints;
      acc.questionCount += 1;
      if (g.needsFollowUp) {
        acc.missedIds.add(g.question.id);
      }
    }
    final topicLosses = [
      for (final acc in topicAcc.values)
        EduMockTopicLoss(
          topic: acc.topic,
          earned: acc.earned,
          max: acc.max,
          lostPoints: math.max(0.0, acc.max - acc.earned),
          questionCount: acc.questionCount,
          missedQuestionIds: acc.missedIds,
        ),
    ]..sort((a, b) {
        final lossCmp = b.lostPoints.compareTo(a.lostPoints);
        if (lossCmp != 0) return lossCmp;
        final missCmp = b.missedQuestionIds.length.compareTo(a.missedQuestionIds.length);
        if (missCmp != 0) return missCmp;
        return a.topic.compareTo(b.topic);
      });

    // Identify pacing bottlenecks (overtime questions sorted slowest-first).
    final configuredSecs = math.max(60, durationMinutes * 60);
    final budgetPerQuestion = grades.isEmpty ? 0.0 : configuredSecs / grades.length;
    final avgPerQuestion = grades.isEmpty ? 0.0 : totalElapsedSeconds / grades.length;
    final overtime = <({String id, int elapsed})>[];
    for (final g in grades) {
      final elapsed = g.response.elapsedSeconds;
      if (elapsed < 60) continue;
      final recommendedCap = estimateQuestionMinutes(g.question) * 60 * 1.5;
      final budgetCap = math.max(60.0, budgetPerQuestion * 1.35);
      final absoluteCap = math.min(recommendedCap, budgetCap);
      final relativeOutlier = avgPerQuestion >= 20.0 && elapsed >= avgPerQuestion * 1.75;
      if (elapsed > absoluteCap || relativeOutlier) {
        overtime.add((id: g.question.id, elapsed: elapsed));
      }
    }
    overtime.sort((a, b) {
      final cmp = b.elapsed.compareTo(a.elapsed);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });

    return EduMockExamReport(
      paperTitle: paperTitle,
      subject: _effectiveSubject(subject, paperTitle),
      durationMinutes: durationMinutes,
      totalElapsedSeconds: totalElapsedSeconds,
      targetScorePercent: targetScorePercent,
      autoSubmittedByTimeout: autoSubmittedByTimeout,
      isSamePaperRetest: isSamePaperRetest,
      grades: grades,
      topicLosses: topicLosses,
      overtimeQuestionIds: [for (final item in overtime) item.id],
    );
  }

  // -- Draft Serialization & Recovery ---------------------------------------

  /// Serializes only student progress (never `maskedAnswer` or explanations).
  EduMockExamDraftSnapshot toDraftSnapshot() => EduMockExamDraftSnapshot(
    schemaVersion: eduMockExamSchemaVersion,
    examId: examId,
    hostScope: hostScope,
    paperTitle: paperTitle,
    subject: subject,
    durationMinutes: durationMinutes,
    targetScorePercent: targetScorePercent,
    practiceMode: practiceMode,
    isSamePaperRetest: isSamePaperRetest,
    status: status,
    currentIndex: currentIndex,
    remainingSeconds: remainingSeconds,
    totalElapsedSeconds: totalElapsedSeconds,
    paused: paused,
    autoSubmittedByTimeout: autoSubmittedByTimeout,
    epoch: epoch,
    responses: responses,
    startedAt: startedAt,
    submittedAt: submittedAt,
    updatedAt: updatedAt,
  );

  /// Applies a persisted [draft] onto this session's question list, enforcing
  /// matching `examId` and `hostScope` and keeping monotonic taint invariants.
  EduMockExamSession restoreFromDraft(EduMockExamDraftSnapshot draft) {
    if (draft.examId != examId || draft.hostScope != hostScope) {
      return this;
    }
    final restoredResponses = <String, EduMockQuestionResponse>{};
    for (final q in questions) {
      final saved = draft.responses[q.id];
      final existing = responseFor(q.id);
      if (saved != null) {
        final safeOption = (saved.selectedOptionIndex != null &&
                q.isChoice &&
                saved.selectedOptionIndex! >= 0 &&
                saved.selectedOptionIndex! < q.options.length)
            ? saved.selectedOptionIndex
            : null;
        restoredResponses[q.id] = EduMockQuestionResponse(
          questionId: q.id,
          userAnswer: saved.userAnswer,
          selectedOptionIndex: safeOption,
          confidence: saved.confidence,
          flaggedForReview: saved.flaggedForReview,
          elapsedSeconds: saved.elapsedSeconds,
          // Never untaint a question that was already peeked.
          peekedAnswer: existing.peekedAnswer || saved.peekedAnswer,
          solutionRevealed: existing.solutionRevealed || saved.solutionRevealed,
          selfScoreRatio: saved.selfScoreRatio,
          mistakeCategory: saved.mistakeCategory,
        );
      } else {
        restoredResponses[q.id] = existing;
      }
    }
    final safeIndex = questions.isEmpty ? 0 : draft.currentIndex.clamp(0, questions.length - 1);
    final safeDuration = draft.durationMinutes.clamp(5, 300);
    final safeRemaining = draft.remainingSeconds.clamp(0, safeDuration * 60);

    return EduMockExamSession._(
      examId: examId,
      hostScope: hostScope,
      paperTitle: paperTitle,
      subject: subject,
      questions: questions,
      durationMinutes: safeDuration,
      targetScorePercent: draft.targetScorePercent.clamp(10.0, 100.0),
      practiceMode: draft.practiceMode,
      isSamePaperRetest: isSamePaperRetest || draft.isSamePaperRetest,
      status: draft.status,
      currentIndex: safeIndex,
      remainingSeconds: safeRemaining,
      totalElapsedSeconds: math.max(0, draft.totalElapsedSeconds),
      paused: draft.paused,
      autoSubmittedByTimeout: draft.autoSubmittedByTimeout,
      epoch: math.max(epoch, draft.epoch),
      responses: restoredResponses,
      startedAt: draft.startedAt,
      submittedAt: draft.submittedAt,
      updatedAt: draft.updatedAt,
    );
  }

  EduParsedQuestion? _questionById(String id) {
    for (final q in questions) {
      if (q.id == id) return q;
    }
    return null;
  }

  EduMockExamSession _updateResponse(
    String questionId,
    EduMockQuestionResponse updated, {
    DateTime? now,
  }) {
    final nextResponses = Map<String, EduMockQuestionResponse>.from(responses);
    nextResponses[questionId] = updated;
    return _next(responses: nextResponses, now: now);
  }

  EduMockExamSession _next({
    int? durationMinutes,
    double? targetScorePercent,
    bool? practiceMode,
    EduMockExamStatus? status,
    int? currentIndex,
    int? remainingSeconds,
    int? totalElapsedSeconds,
    bool? paused,
    bool? autoSubmittedByTimeout,
    Map<String, EduMockQuestionResponse>? responses,
    DateTime? startedAt,
    DateTime? submittedAt,
    DateTime? now,
  }) => EduMockExamSession._(
    examId: examId,
    hostScope: hostScope,
    paperTitle: paperTitle,
    subject: subject,
    questions: questions,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    targetScorePercent: targetScorePercent ?? this.targetScorePercent,
    practiceMode: practiceMode ?? this.practiceMode,
    isSamePaperRetest: isSamePaperRetest,
    status: status ?? this.status,
    currentIndex: currentIndex ?? this.currentIndex,
    remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    totalElapsedSeconds: totalElapsedSeconds ?? this.totalElapsedSeconds,
    paused: paused ?? this.paused,
    autoSubmittedByTimeout: autoSubmittedByTimeout ?? this.autoSubmittedByTimeout,
    epoch: epoch + 1,
    responses: responses ?? this.responses,
    startedAt: startedAt ?? this.startedAt,
    submittedAt: submittedAt ?? this.submittedAt,
    updatedAt: (now ?? DateTime.now()).toUtc(),
  );
}

// ---------------------------------------------------------------------------
// Deterministic Grading Core
// ---------------------------------------------------------------------------

EduMockQuestionGrade _gradeQuestion(
  EduParsedQuestion question,
  EduMockQuestionResponse response, {
  bool isSamePaperRetest = false,
}) {
  final kind = classifyMockQuestion(question);
  final maxPts = effectiveMockQuestionPoints(question);
  final highConfidence = response.confidence == EduMockConfidence.high;

  // Anti-self-deception: peeking before submit permanently zeroes exam score
  // and blocks independent-pass credit regardless of question kind.
  if (response.peekedAnswer) {
    return EduMockQuestionGrade(
      question: question,
      kind: kind,
      response: response,
      verdict: EduMockGradeVerdict.peekedTainted,
      earnedPoints: 0.0,
      maxPoints: maxPts,
      isSelfAssessed: kind == EduMockQuestionKind.openEnded || !question.hasVerifiedAnswer,
      independentPass: false,
      isHighConfidenceMiss: highConfidence,
      exactRational: false,
      detail: '考中已查看参考答案，本题计 0 分且不计独立过关',
    );
  }

  // 1. Choice grading.
  if (kind == EduMockQuestionKind.choice) {
    final correctIdx = resolveChoiceCorrectIndex(question);
    if (correctIdx != null && question.answerStatus == EduAnswerStatus.verified) {
      if (!response.hasAttempt) {
        return EduMockQuestionGrade(
          question: question,
          kind: kind,
          response: response,
          verdict: EduMockGradeVerdict.unanswered,
          earnedPoints: 0.0,
          maxPoints: maxPts,
          isSelfAssessed: false,
          independentPass: false,
          isHighConfidenceMiss: highConfidence,
          exactRational: false,
          detail: '未选择选项',
        );
      }
      final bool? matched;
      if (response.selectedOptionIndex != null) {
        matched = response.selectedOptionIndex == correctIdx;
      } else {
        matched = question.checkAnswer(response.userAnswer);
      }
      if (matched == true) {
        final letter = correctIdx < _kChoiceLetters.length ? _kChoiceLetters[correctIdx] : '${correctIdx + 1}';
        return EduMockQuestionGrade(
          question: question,
          kind: kind,
          response: response,
          verdict: EduMockGradeVerdict.correct,
          earnedPoints: maxPts,
          maxPoints: maxPts,
          isSelfAssessed: false,
          independentPass: !isSamePaperRetest,
          isHighConfidenceMiss: false,
          exactRational: false,
          detail: isSamePaperRetest ? '选项 $letter 匹配参考答案（原题订正，不计独立过）' : '选项 $letter 匹配参考答案',
        );
      }
      final expectedLetter = correctIdx < _kChoiceLetters.length ? _kChoiceLetters[correctIdx] : '${correctIdx + 1}';
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.incorrect,
        earnedPoints: 0.0,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: false,
        isHighConfidenceMiss: highConfidence,
        exactRational: false,
        detail: '正确答案应为选项 $expectedLetter',
      );
    }
    // Choice item without a verified key falls through to honest self-assessment.
    return _gradeSelfAssessed(question, kind, response, maxPts, highConfidence, reason: '原卷未提供可核验选项答案，需对照自评');
  }

  // 2. Calculation / Short Numeric / Symbolic grading via EduMathVerifier.
  if (kind == EduMockQuestionKind.calculation && question.hasVerifiedAnswer) {
    final given = response.userAnswer.trim();
    if (given.isEmpty) {
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.unanswered,
        earnedPoints: 0.0,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: false,
        isHighConfidenceMiss: highConfidence,
        exactRational: false,
        detail: '未作答',
      );
    }
    final expected = question.maskedAnswer!.trim();
    final normExpected = expected.replaceFirst(_kTerminalPuncRe, '').trim();
    final normGiven = given.replaceFirst(_kTerminalPuncRe, '').trim();
    final expectedBool = _parseBooleanAnswer(normExpected);
    if (expectedBool != null) {
      final givenBool = _parseBooleanAnswer(normGiven);
      if (givenBool != null) {
        final matched = expectedBool == givenBool;
        return EduMockQuestionGrade(
          question: question,
          kind: kind,
          response: response,
          verdict: matched ? EduMockGradeVerdict.correct : EduMockGradeVerdict.incorrect,
          earnedPoints: matched ? maxPts : 0.0,
          maxPoints: maxPts,
          isSelfAssessed: false,
          independentPass: matched && !isSamePaperRetest,
          isHighConfidenceMiss: !matched && highConfidence,
          exactRational: false,
          detail: matched
              ? (isSamePaperRetest ? '客观判定与参考答案一致（原题订正，不计独立过）' : '客观判定与参考答案一致')
              : '客观判定与参考答案不符',
        );
      }
    }
    final mathCheck = EduMathVerifier.checkEquivalence(normExpected, normGiven);
    if (mathCheck.equivalent == true) {
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.correct,
        earnedPoints: maxPts,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: !isSamePaperRetest,
        isHighConfidenceMiss: false,
        exactRational: mathCheck.exactRational,
        detail: isSamePaperRetest
            ? '原题订正匹配参考答案（不计独立过）'
            : (mathCheck.exactRational ? '精确有理数等价匹配' : '代数/数值等价匹配'),
      );
    }
    if (mathCheck.equivalent == false) {
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.incorrect,
        earnedPoints: 0.0,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: false,
        isHighConfidenceMiss: highConfidence,
        exactRational: mathCheck.exactRational,
        detail: '计算结果与参考答案不等价',
      );
    }
    // Fallback to exact boolean/truth-value checking on EduParsedQuestion.
    final fallback = question.checkAnswer(given);
    if (fallback == true) {
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.correct,
        earnedPoints: maxPts,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: !isSamePaperRetest,
        isHighConfidenceMiss: false,
        exactRational: false,
        detail: isSamePaperRetest ? '客观判定与参考答案一致（原题订正，不计独立过）' : '客观判定与参考答案一致',
      );
    }
    if (fallback == false) {
      return EduMockQuestionGrade(
        question: question,
        kind: kind,
        response: response,
        verdict: EduMockGradeVerdict.incorrect,
        earnedPoints: 0.0,
        maxPoints: maxPts,
        isSelfAssessed: false,
        independentPass: false,
        isHighConfidenceMiss: highConfidence,
        exactRational: false,
        detail: '客观判定与参考答案不符',
      );
    }
    // Indeterminate input (e.g. text explanation for a symbolic answer) routes
    // to honest self-assessment rather than silently guessing.
    return _gradeSelfAssessed(question, kind, response, maxPts, highConfidence, reason: '作答格式无法直接代数比对，请对照参考答案自评');
  }

  // 3. Open-ended / Essay / Missing-Source / Ambiguous.
  final reason = question.answerStatus != EduAnswerStatus.verified
      ? (question.diagnosticNote ?? '原卷缺少可核验标准答案，仅支持自评且不计独立过关')
      : '主观开放题：需先写出要点，再对照参考答案自评';
  return _gradeSelfAssessed(question, kind, response, maxPts, highConfidence, reason: reason);
}

EduMockQuestionGrade _gradeSelfAssessed(
  EduParsedQuestion question,
  EduMockQuestionKind kind,
  EduMockQuestionResponse response,
  double maxPts,
  bool highConfidence, {
  required String reason,
}) {
  final ratio = response.selfScoreRatio;
  if (ratio == null) {
    final hasAttempt = response.userAnswer.trim().isNotEmpty;
    return EduMockQuestionGrade(
      question: question,
      kind: kind,
      response: response,
      verdict: hasAttempt ? EduMockGradeVerdict.pendingSelfAssessment : EduMockGradeVerdict.unanswered,
      earnedPoints: 0.0,
      maxPoints: maxPts,
      isSelfAssessed: true,
      independentPass: false,
      isHighConfidenceMiss: highConfidence && !hasAttempt,
      exactRational: false,
      detail: hasAttempt ? reason : '未填写要点（需写要点后解锁参考答案，或直接记 0 分查看）',
    );
  }
  final snapped = _snapSelfRating(ratio);
  final earned = maxPts * snapped;
  final EduMockGradeVerdict verdict;
  if (snapped >= 0.99) {
    verdict = EduMockGradeVerdict.selfAssessedFull;
  } else if (snapped >= 0.49) {
    verdict = EduMockGradeVerdict.selfAssessedPartial;
  } else {
    verdict = EduMockGradeVerdict.selfAssessedMiss;
  }
  final lost = snapped < 0.99;
  return EduMockQuestionGrade(
    question: question,
    kind: kind,
    response: response,
    verdict: verdict,
    earnedPoints: earned,
    maxPoints: maxPts,
    isSelfAssessed: true,
    // Self-assessed essays and unverified items are never granted automatic
    // independent-pass credit.
    independentPass: false,
    isHighConfidenceMiss: highConfidence && lost,
    exactRational: false,
    detail: question.answerStatus != EduAnswerStatus.verified
        ? '已自评 ${(snapped * 100).round()}%（原卷答案未核验，不计独立过关）'
        : '已诚实自评 ${(snapped * 100).round()}%',
  );
}

// ---------------------------------------------------------------------------
// Crash-Safe Host-Scoped Draft Persistence with Monotonic Epoch Guard
// ---------------------------------------------------------------------------

/// Serializable progress snapshot of a mock exam (never contains reference
/// answers or explanations).
final class EduMockExamDraftSnapshot {
  EduMockExamDraftSnapshot({
    this.schemaVersion = eduMockExamSchemaVersion,
    required this.examId,
    required this.hostScope,
    required this.paperTitle,
    required this.subject,
    required this.durationMinutes,
    required this.targetScorePercent,
    required this.practiceMode,
    this.isSamePaperRetest = false,
    required this.status,
    required this.currentIndex,
    required this.remainingSeconds,
    required this.totalElapsedSeconds,
    required this.paused,
    required this.autoSubmittedByTimeout,
    required this.epoch,
    required Map<String, EduMockQuestionResponse> responses,
    this.startedAt,
    this.submittedAt,
    required DateTime updatedAt,
  }) : responses = Map<String, EduMockQuestionResponse>.unmodifiable(responses),
       updatedAt = updatedAt.toUtc();

  final int schemaVersion;
  final String examId;
  final String hostScope;
  final String paperTitle;
  final String subject;
  final int durationMinutes;
  final double targetScorePercent;
  final bool practiceMode;
  final bool isSamePaperRetest;
  final EduMockExamStatus status;
  final int currentIndex;
  final int remainingSeconds;
  final int totalElapsedSeconds;
  final bool paused;
  final bool autoSubmittedByTimeout;
  final int epoch;
  final Map<String, EduMockQuestionResponse> responses;
  final DateTime? startedAt;
  final DateTime? submittedAt;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'v': schemaVersion,
    'examId': examId,
    'hostScope': hostScope,
    'paperTitle': paperTitle,
    'subject': subject,
    'durationMinutes': durationMinutes,
    'targetScorePercent': targetScorePercent,
    'practiceMode': practiceMode,
    if (isSamePaperRetest) 'isSamePaperRetest': true,
    'status': status.wireValue,
    'currentIndex': currentIndex,
    'remainingSeconds': remainingSeconds,
    'totalElapsedSeconds': totalElapsedSeconds,
    'paused': paused,
    'autoSubmittedByTimeout': autoSubmittedByTimeout,
    'epoch': epoch,
    'responses': [for (final r in responses.values) r.toJson()],
    if (startedAt != null) 'startedAt': startedAt!.toUtc().toIso8601String(),
    if (submittedAt != null) 'submittedAt': submittedAt!.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  String toJsonString() => jsonEncode(toJson());

  static EduMockExamDraftSnapshot? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw.containsKey('v') && _nonNegInt(raw['v']) != eduMockExamSchemaVersion) {
      return null;
    }
    final examId = _nonEmptyString(raw['examId']);
    final hostScope = _nonEmptyString(raw['hostScope']);
    if (examId == null || hostScope == null) return null;

    final rawResponses = raw['responses'];
    final responses = <String, EduMockQuestionResponse>{};
    if (rawResponses is List) {
      for (final entry in rawResponses) {
        final parsed = EduMockQuestionResponse.tryFromJson(entry);
        if (parsed != null) responses[parsed.questionId] = parsed;
      }
    }

    final duration = _nonNegInt(raw['durationMinutes']) ?? 60;
    final targetRaw = raw['targetScorePercent'];
    final target = targetRaw is num && targetRaw.isFinite ? targetRaw.toDouble().clamp(10.0, 100.0) : 85.0;
    final epoch = math.max(1, _nonNegInt(raw['epoch']) ?? 1);

    return EduMockExamDraftSnapshot(
      schemaVersion: _nonNegInt(raw['v']) ?? eduMockExamSchemaVersion,
      examId: examId,
      hostScope: hostScope,
      paperTitle: raw['paperTitle'] is String ? raw['paperTitle'] as String : '',
      subject: raw['subject'] is String ? raw['subject'] as String : '',
      durationMinutes: duration.clamp(5, 300),
      targetScorePercent: target,
      practiceMode: raw['practiceMode'] == true,
      isSamePaperRetest: raw['isSamePaperRetest'] == true,
      status: EduMockExamStatus.tryParse(raw['status']),
      currentIndex: _nonNegInt(raw['currentIndex']) ?? 0,
      remainingSeconds: _nonNegInt(raw['remainingSeconds']) ?? (duration * 60),
      totalElapsedSeconds: _nonNegInt(raw['totalElapsedSeconds']) ?? 0,
      paused: raw['paused'] == true,
      autoSubmittedByTimeout: raw['autoSubmittedByTimeout'] == true,
      epoch: epoch,
      responses: responses,
      startedAt: _parseUtc(raw['startedAt']),
      submittedAt: _parseUtc(raw['submittedAt']),
      updatedAt: _parseUtc(raw['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  static EduMockExamDraftSnapshot? tryFromJsonString(String raw) {
    try {
      return tryFromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }
}

final class _DraftFileSlot {
  final io = EduPersistenceQueue();
  int highestEpoch = 0;
}

/// Collision-free directory/file token derived from SHA-256 of normalized
/// [hostScope] so distinct punctuation (`host/a` vs `host:a`) or CJK scopes
/// (`实验室` vs `图书馆`) never collide onto the same path or queue slot.
String eduMockExamHostScopeDirToken(String hostScope) {
  final normalized = hostScope.trim().isEmpty ? 'local' : hostScope.trim();
  return sha256.convert(utf8.encode(normalized)).toString();
}

/// Default host-scoped directory under
/// `<ApplicationSupportDirectory>/edu_mock_exams_by_host/<sha256(scope)>/`.
Future<Directory> defaultEduMockExamRootDir(String hostScope) async {
  final support = await getApplicationSupportDirectory();
  final scopeToken = eduMockExamHostScopeDirToken(hostScope);
  return Directory(
    '${support.path}${Platform.pathSeparator}edu_mock_exams_by_host${Platform.pathSeparator}$scopeToken',
  );
}

/// Single-writer atomic draft store using [EduPersistenceQueue], sibling temp
/// file + flush + rename, host-scope isolation, and monotonic epoch rejection
/// so stale async saves never overwrite newer exam progress.
class EduMockExamDraftRepository {
  EduMockExamDraftRepository({
    required String hostScope,
    Future<Directory> Function()? rootDir,
  }) : hostScope = hostScope.trim().isEmpty ? 'local' : hostScope.trim(),
       _rootDir = rootDir ?? (() => defaultEduMockExamRootDir(hostScope));

  final String hostScope;
  final Future<Directory> Function() _rootDir;

  static final Map<String, _DraftFileSlot> _slots = <String, _DraftFileSlot>{};
  int _writeSequence = 0;

  /// Resolves the canonical draft file for [examId] inside this host scope.
  Future<File> draftFileFor(String examId) async {
    final dir = await _rootDir();
    final scopePrefix = eduMockExamHostScopeDirToken(hostScope).substring(0, 24);
    final safeId = _sanitizeFileToken(examId);
    return File('${dir.path}${Platform.pathSeparator}${scopePrefix}_$safeId.json');
  }

  /// Atomically loads the persisted draft (if present & in-scope) together with
  /// the highest committed epoch watermark for [examId] so callers starting a
  /// new attempt after submit/clear or racing against an older draft always
  /// advance past the active watermark.
  Future<({EduMockExamDraftSnapshot? draft, int epochFloor})> loadDraftWithFloor(String examId) =>
      _withSlot(examId, (file, slot) async {
        final existing = await _readFromDisk(file);
        final valid = (existing != null && existing.hostScope == hostScope && existing.examId == examId)
            ? existing
            : null;
        final floor = math.max(slot.highestEpoch, valid?.epoch ?? 0);
        slot.highestEpoch = floor;
        return (draft: valid, epochFloor: floor);
      });

  /// Loads the persisted draft for [examId], or returns `null` when absent,
  /// malformed, or belonging to a different [hostScope].
  Future<EduMockExamDraftSnapshot?> loadDraft(String examId) async => (await loadDraftWithFloor(examId)).draft;

  /// Persists [draft] atomically if and only if its [hostScope] matches and its
  /// monotonic [EduMockExamDraftSnapshot.epoch] is strictly newer than the last
  /// committed epoch for this file. Returns `false` if rejected as stale or
  /// out-of-scope.
  Future<bool> saveDraft(EduMockExamDraftSnapshot draft) {
    if (draft.hostScope != hostScope) return Future<bool>.value(false);
    return _withSlot(draft.examId, (file, slot) async {
      final onDisk = await _readFromDisk(file);
      final diskEpoch = (onDisk != null && onDisk.hostScope == hostScope && onDisk.examId == draft.examId)
          ? onDisk.epoch
          : 0;
      final floorEpoch = math.max(slot.highestEpoch, diskEpoch);
      if (draft.epoch <= floorEpoch) {
        slot.highestEpoch = floorEpoch;
        return false;
      }
      await _writeAtomic(file, draft.toJsonString());
      slot.highestEpoch = draft.epoch;
      return true;
    });
  }

  /// Returns the highest committed epoch watermark known for [examId] in this
  /// host scope (checking both in-memory queue watermark and on-disk draft).
  Future<int> highestCommittedEpoch(String examId) => _withSlot(examId, (file, slot) async {
    final existing = await _readFromDisk(file);
    final diskEpoch = (existing != null && existing.hostScope == hostScope && existing.examId == examId)
        ? existing.epoch
        : 0;
    final floor = math.max(slot.highestEpoch, diskEpoch);
    slot.highestEpoch = floor;
    return floor;
  });

  /// Deletes the persisted draft for [examId]. When [minEpoch] is supplied, a
  /// stale clear cannot remove a draft written by a newer epoch. When
  /// [hostScope] is supplied, cross-host clear calls are rejected.
  Future<bool> clearDraft(String examId, {int? minEpoch, String? hostScope}) {
    if (hostScope != null && hostScope.trim() != this.hostScope) {
      return Future<bool>.value(false);
    }
    return _withSlot(examId, (file, slot) async {
      final onDisk = await _readFromDisk(file);
      final diskEpoch = (onDisk != null && onDisk.hostScope == this.hostScope && onDisk.examId == examId)
          ? onDisk.epoch
          : 0;
      final floorEpoch = math.max(slot.highestEpoch, diskEpoch);
      if (minEpoch != null && minEpoch < floorEpoch) {
        slot.highestEpoch = floorEpoch;
        return false;
      }
      try {
        await file.delete();
      } on PathNotFoundException {
        // Already absent.
      }
      slot.highestEpoch = math.max(floorEpoch, minEpoch ?? floorEpoch);
      return true;
    });
  }

  Future<T> _withSlot<T>(String examId, Future<T> Function(File file, _DraftFileSlot slot) action) async {
    final file = await draftFileFor(examId);
    final canonicalPath = file.absolute.uri.normalizePath().toFilePath();
    final slot = _slots.putIfAbsent(canonicalPath, _DraftFileSlot.new);
    return slot.io.run(() => action(file, slot));
  }

  Future<EduMockExamDraftSnapshot?> _readFromDisk(File file) async {
    try {
      final raw = utf8.decode(await file.readAsBytes());
      return EduMockExamDraftSnapshot.tryFromJsonString(raw);
    } on PathNotFoundException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeAtomic(File target, String encoded) async {
    await target.parent.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final seq = ++_writeSequence;
    final temp = File('${target.path}.tmp.$stamp.$seq');
    try {
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(target.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } on FileSystemException {
        // Best-effort cleanup of failed temp artifact.
      }
      rethrow;
    }
  }
}

/// Host-scoped Riverpod provider for crash-safe mock exam draft persistence.
final eduMockExamDraftRepoProvider = Provider<EduMockExamDraftRepository>((ref) {
  final scope = ref.watch(eduHostScopeProvider);
  return EduMockExamDraftRepository(hostScope: scope);
});

// ---------------------------------------------------------------------------
// Private Utilities
// ---------------------------------------------------------------------------

final class _TopicAccumulator {
  _TopicAccumulator(this.topic);
  final String topic;
  double earned = 0.0;
  double max = 0.0;
  int questionCount = 0;
  final List<String> missedIds = <String>[];
}

double _snapSelfRating(double ratio) {
  if (ratio >= 0.75) return 1.0;
  if (ratio >= 0.25) return 0.5;
  return 0.0;
}

String _normalizedTopic(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? '综合题' : trimmed;
}

String _effectiveSubject(String subject, String paperTitle) {
  final clean = normalizeEduSubjectDisplayName(subject);
  if (clean.isNotEmpty) return clean;
  final fallback = paperTitle.trim();
  return fallback.isEmpty ? '往年卷模考' : fallback;
}

EduMistakeCategory _inferDefaultMistakeCategory(
  EduMockQuestionGrade grade,
  List<String> overtimeQuestionIds,
) {
  if (grade.verdict == EduMockGradeVerdict.unanswered || overtimeQuestionIds.contains(grade.question.id)) {
    return EduMistakeCategory.entryStuck;
  }
  if (grade.kind == EduMockQuestionKind.calculation) {
    return EduMistakeCategory.signOrArithmetic;
  }
  return EduMistakeCategory.conceptConfusion;
}

String _buildLedgerNote(EduMockQuestionGrade grade, bool isOvertime) {
  final tags = <String>[
    '模考：${grade.verdict.label}',
    if (grade.isHighConfidenceMiss) '高置信度答错',
    if (isOvertime) '耗时瓶颈(${formatMockExamClock(grade.response.elapsedSeconds)})',
    if (grade.question.answerStatus != EduAnswerStatus.verified) '原卷答案未核验',
  ];
  return tags.join(' · ');
}

String _sanitizeFileToken(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return 'default';
  return cleaned.length > 80 ? sha256.convert(utf8.encode(cleaned)).toString().substring(0, 24) : cleaned;
}

String? _nonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _nonNegInt(Object? raw) {
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num && raw.isFinite && raw >= 0) return raw.toInt();
  return null;
}

DateTime? _parseUtc(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim())?.toUtc();
}

String _clipSingleLine(String text, int maxChars) {
  final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.length <= maxChars) return singleLine;
  return '${singleLine.substring(0, maxChars).trimRight()}…';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
