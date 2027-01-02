// Pure-Dart exam paper splitter, answer-masking guardrail, and sprint planner for DSH-EDU.
// Ported and elevated from PolyPilot-Learn's ui/exam-bank.js.
// Kept outside lib/ui/ with zero Flutter UI imports to obey architecture boundaries.

import 'dart:math' as math;

import 'edu_material_parser.dart';
import 'edu_paper_identity.dart';

/// Verification state of a parsed question's reference answer key.
enum EduAnswerStatus {
  /// Answer key was cleanly extracted from the source with no conflict or ambiguity.
  verified,

  /// No usable answer exists in the source (absent, stub like "略"/"见图"/"待核实", or requires a missing figure).
  missingSource,

  /// Answer key conflicts, has duplicate question numbers, lists multiple candidates, or mismatches options.
  ambiguous,
}

/// One parsed exam or study-note question with strictly separated masked answer & explanation.
class EduParsedQuestion {
  const EduParsedQuestion({
    required this.id,
    required this.numberLabel,
    required this.stem,
    this.options = const [],
    this.maskedAnswer,
    this.maskedExplanation,
    this.hint,
    required this.sourceFile,
    required this.pageLabel,
    required this.topic,
    required this.difficulty,
    required this.answerStatus,
    this.missingFigure = false,
    this.correctOptionIndex,
    this.points,
    this.diagnosticNote,
    this.ledgerKey,
    this.ledgerTag,
  });

  /// Deterministic unique identifier for this parsed question.
  final String id;

  /// Existing key for a retest loaded directly from the ledger.
  final String? ledgerKey;

  /// Stable paper and position for imported questions. Older, unambiguous
  /// bookshelf entries can continue using their existing untagged ledger keys.
  final String? ledgerTag;

  /// Question number label from the paper (e.g. `'1'`, `'2'`) or fallback ordinal.
  final String numberLabel;

  /// Question stem strictly free of reference answers and explanations.
  final String stem;

  /// Choice option texts (ordered A..H, without letter prefixes). Empty for non-choice items.
  final List<String> options;

  /// Verified reference answer stored strictly separate from [stem]. Null unless [answerStatus] is [EduAnswerStatus.verified].
  final String? maskedAnswer;

  /// Reference explanation stored strictly separate from [stem].
  final String? maskedExplanation;

  /// Optional non-leaking hint from the source material.
  final String? hint;

  /// Source file name (e.g. `'midterm.docx'` or `'粘贴材料'`).
  final String sourceFile;

  /// Source page/slide/sheet label (e.g. `'第 1 页'`, `'工作表 · 加法'`).
  final String pageLabel;

  /// Section heading or concept topic label.
  final String topic;

  /// Estimated difficulty on a 1..3 scale (1 = basic, 2 = standard, 3 = challenge).
  final int difficulty;

  /// Whether [maskedAnswer] is verified, missing from source, or ambiguous/conflicting.
  final EduAnswerStatus answerStatus;

  /// Whether the stem references a figure/diagram that must be checked in the original file.
  final bool missingFigure;

  /// 0-based index into [options] when this is a verified single-choice question.
  final int? correctOptionIndex;

  /// Optional point weight parsed from labels such as `（5 分）`.
  final double? points;

  /// Safe diagnostic note when [answerStatus] is not [EduAnswerStatus.verified] or [missingFigure] is true.
  final String? diagnosticNote;

  bool get isChoice => options.isNotEmpty;

  bool get hasVerifiedAnswer =>
      answerStatus == EduAnswerStatus.verified && maskedAnswer != null && maskedAnswer!.isNotEmpty;

  // Older records may contain an answer after the stem or last option.
  // Preserve the first line, whose original question number was removed.
  static String _visibleField(String text) {
    if (!text.contains('\n') && !text.contains('\r')) return text;
    final lines = text.split(RegExp(r'\r\n?|\n'));
    final marker = lines.indexWhere(isStandaloneAnswerLine, 1);
    return marker < 0 ? text : lines.take(marker).join('\n');
  }

  String get studentStem => _visibleField(stem);

  /// Builds a student-facing prompt containing only the stem and options.
  /// Strictly NEVER includes [maskedAnswer] or [maskedExplanation].
  String buildStudentPrompt() {
    final buf = StringBuffer(studentStem);
    for (var i = 0; i < options.length && i < _kChoiceLetters.length; i++) {
      buf
        ..writeln()
        ..write('${_kChoiceLetters[i]}. ${_visibleField(options[i])}');
    }
    return buf.toString();
  }

  /// Exact deterministic checking for single-choice, bounded numeric/fraction/percent,
  /// and boolean questions. Never evaluates arbitrary expressions; returns `null` if
  /// unverified or indeterminate (e.g. open-ended self-marked answers).
  bool? checkAnswer(Object? studentAnswer) {
    if (!hasVerifiedAnswer || studentAnswer == null) return null;
    if (options.isNotEmpty) {
      final correct = correctOptionIndex;
      if (correct == null || correct < 0 || correct >= options.length) return null;
      if (studentAnswer is int) {
        if (studentAnswer < 0 || studentAnswer >= options.length) return null;
        return studentAnswer == correct;
      }
      if (studentAnswer is String) {
        final letterMatch = _kKeyLetter.firstMatch(_stripTerminalPunctuation(normalizeHalfWidth(studentAnswer)));
        if (letterMatch != null) {
          final idx = _kChoiceLetters.indexOf(letterMatch.group(1)!.toUpperCase());
          if (idx >= 0 && idx < options.length) return idx == correct;
        }
      }
      return null;
    }
    if (studentAnswer is! String || studentAnswer.trim().isEmpty) return null;
    final leftRat = _parseExactRational(_stripNumericTerminalPunctuation(maskedAnswer!));
    final rightRat = _parseExactRational(_stripNumericTerminalPunctuation(studentAnswer));
    if (leftRat != null && rightRat != null) {
      return leftRat.$1 * rightRat.$2 == rightRat.$1 * leftRat.$2;
    }
    final expectedBool = _parseTruthValue(_stripTerminalPunctuation(maskedAnswer!));
    final givenBool = _parseTruthValue(_stripTerminalPunctuation(studentAnswer));
    if (expectedBool != null && givenBool != null) {
      return expectedBool == givenBool;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'numberLabel': numberLabel,
    'stem': stem,
    'options': options,
    if (maskedAnswer != null) 'maskedAnswer': maskedAnswer,
    if (maskedExplanation != null) 'maskedExplanation': maskedExplanation,
    if (hint != null) 'hint': hint,
    'sourceFile': sourceFile,
    'pageLabel': pageLabel,
    'topic': topic,
    'difficulty': difficulty,
    'answerStatus': answerStatus.name,
    'missingFigure': missingFigure,
    if (correctOptionIndex != null) 'correctOptionIndex': correctOptionIndex,
    if (points != null) 'points': points,
    if (diagnosticNote != null) 'diagnosticNote': diagnosticNote,
  };

  @override
  String toString() =>
      'EduParsedQuestion(id: $id, numberLabel: $numberLabel, status: ${answerStatus.name}, difficulty: $difficulty, page: $pageLabel)';
}

// ---------------------------------------------------------------------------
// Regex heuristics ported & elevated from PolyPilot-Learn ui/exam-bank.js
// ---------------------------------------------------------------------------

const String _kChoiceLetters = 'ABCDEFGH';

final RegExp _kLeadingQuoteOrBullet = RegExp(r'^(?:>\s*|[-*+•]\s+)');
final RegExp _kMarkdownBold = RegExp(r'\*\*([^*\n]{1,200})\*\*');
final RegExp _kTerminalPunctuation = RegExp(r'[。．.!！]+$');
final RegExp _kNumericTerminalPunctuation = RegExp(r'[。．.]+$');
final RegExp _kKeyLetter = RegExp(r'^(?:选(?:项|择)?\s*)?[（(【\[]?\s*([A-H])\s*[）)】\]]?$', caseSensitive: false);

final RegExp _kUnavailableKey = RegExp(
  r'^(?:'
  r'(?:无|未知|不确定|无法确定|不知道|不清楚|待核实|待确认|未确定)[。.!！?？…]*$'
  r'|(?:答案|参考答案|过程|证明|解答)?略(?:[。.!！?？…]*$|\s)'
  r'|暂无|省略|待定|待补|待核对|无答案|自行解答'
  r'|见(?:图|下|上|附件|课本|教材|解析|原文)|如图|参见|未提供'
  r'|n/a|unknown|see\s+(?:fig|diagram|page|above|below)|tbd|[?？]'
  r')',
  caseSensitive: false,
);

final RegExp _kMissingFigure = RegExp(
  r'如(?:下)?图|(?:图中|见图|下图|图示|图所示|如表所示|图里的)|(?:shown in|see)\s+(?:the\s+)?(?:figure|diagram)',
  caseSensitive: false,
);

final RegExp _kNoteLine = RegExp(
  r'^(?:老师|教师|同学|提醒|注意|备注|考点范围|考试范围|考试时间|时间|姓名|学号|目录|题号|分值|满分|[Tt]eacher|[Nn]ote|[Nn]ame|[Dd]ate)(?:备注|强调|提醒|说)?\s*[:：]',
);

final RegExp _kHeadingLine = RegExp(
  r'^(?:#{1,6}\s+|第[零一二三四五六七八九十百\d]+[章节单元篇]|(?:chapter|unit|section)\s+\d|\s*[一二三四五六七八九十]+[、.．]|(?:单项|多项|单|多)?选择题$|(?:填空|简答|论述|计算|判断|证明)题$)',
  caseSensitive: false,
);

final RegExp _kLeadPrompt = RegExp(
  r'^(?:[【\[]\s*)?(?:'
  r'(?:问(?:题)?|练习题?|例题?|题目|试题|question)(?:\s*(\d{1,4}))?\s*(?:[：:、.．)）]|[】\]]\s*[:：]?|\s+)'
  r'|q(?:\s*(\d{1,4})\s*(?:[：:、.．)）]|[】\]]\s*[:：]?|\s+)|\s*(?:[：:、.．)）]|[】\]]\s*[:：]?))'
  r')\s*',
  caseSensitive: false,
);

final RegExp _kNumberedPrefix = RegExp(
  r'^(?:第\s*(\d{1,4})\s*题\s*[.．:：、]?|[（(](\d{1,4})[）)]|(\d{1,4})(?:[.．](?!\d)|[、)）:：]))\s*',
);

final RegExp _kQuestionLike = RegExp(
  r'[?？]|_{2,}|[（(]\s*[）)]|^(?:求|计算(?!机)|判断|请(?:问|说明|写出|证明|计算|分析|比较|解释|简述|列举|推导|求)|已知|试(?:述|求|说明|比较|证明)|写出|推导|简述|分析(?!化学|方法|原理)|说明|证明|论述|解释|设(?!计|备|施|置)|若|下列|比较|列举|如何|为什么|什么是|what |how |which |explain |prove |find |calculate |describe |compare |solve )',
  caseSensitive: false,
);

final RegExp _kSyllabusLine = RegExp(
  r'^(?:课程目录|目录|考纲|考试范围|考试科目|教学目标|学习目标|复习范围|考试要求|本章(?:包括|学习|目标|内容)|table of contents|syllabus)',
  caseSensitive: false,
);

// Match the complete source row before stripping any question number. Group
// one denotes an explanation, so it cannot become an automatically graded key.
final _kStandaloneAnswerOrExplanation = RegExp(
  r'^(?:#{1,6}\s*)?(?:[【\[]?(?:(答案解析|参考解析|解析|详解|解题思路|explanation(?![a-z]))'
  r'|参考答案(?:及解析)?|正确答案|标准答案|答案汇总|答案及解析|答案|参考解答|解答(?!题)'
  r'|(?:answer\s*key|(?:the\s+)?(?:correct\s+|final\s+)?answers?|ans\.?|solution)'
  r'(?![a-z])(?:\s*#?\d{1,4}(?=\s*[:：=]))?)[】\]]?'
  r'|[【\[](?:答|解)[】\]]|(?:答|解)\s*[:：])\s*(?:[是为]|is\b)?\s*[:：=]?\s*',
  caseSensitive: false,
);

/// Shared by the splitter, the original-page viewer and pre-reveal previews.
bool isStandaloneAnswerLine(String line) => _kStandaloneAnswerOrExplanation.hasMatch(_cleanLine(line.trim()));

final RegExp _kAnswerLabel = RegExp(
  r'(?:[【\[]?(?:参考答案|正确答案|标准答案|答案|答|解答|解|\banswer|\bans|\bsolution)[】\]]\s*[:：]?'
  r'|(?:参考答案|正确答案|标准答案|答案|(?<![作回])答|解答|(?<![求详图无理])解|\banswer|\bans|\bsolution)\s*[:：])',
  caseSensitive: false,
);

final RegExp _kParenthesizedInlineAnswerInner = RegExp(
  r'^(?:参考答案|正确答案|标准答案|答案|答|answer|ans)(?:\s*[:：]\s*|\s+)(.+)$',
  caseSensitive: false,
);

final RegExp _kBareChoiceLetterOnly = RegExp(r'^[A-H]$');

final RegExp _kAsciiIdentChar = RegExp(r'[A-Za-z0-9_]');

/// A filled choice blank can reveal the answer in the stem. In the options,
/// a bare letter can instead be a unit such as 安培(A), so require a label.
bool hasParenthesizedInlineAnswer(EduParsedQuestion question) {
  bool containsAnswer(String text, {required bool allowBare}) {
    for (final line in text.split(RegExp(r'\r\n?|\n'))) {
      final match = _extractParenthesizedInlineAnswer(line);
      if (match != null && (allowBare || !match.isBareLetter)) return true;
    }
    return false;
  }

  return containsAnswer(question.studentStem, allowBare: true) ||
      question.options.any((option) => containsAnswer(option, allowBare: false));
}

/// Strips parenthesized inline answers from [text], including colon-less
/// markers (`（答案 B）`, `(ans 42)`), balanced nested expressions
/// (`（答案：sin(x)）`), and optionally filled single-choice blanks (`（ B ）`).
String stripParenthesizedInlineAnswers(
  String text, {
  bool allowBare = true,
  List<String>? extracted,
}) {
  final lines = text.split(RegExp(r'\r\n?|\n'));
  var anyChanged = false;
  for (var idx = 0; idx < lines.length; idx++) {
    var line = lines[idx];
    var changed = false;
    for (var guard = 0; guard < 16; guard++) {
      final match = _extractParenthesizedInlineAnswer(line);
      if (match == null || (!allowBare && match.isBareLetter)) break;
      extracted?.add(match.answer);
      final replacement = match.isBareLetter ? '（ ）' : '';
      line = '${line.substring(0, match.start)}$replacement${line.substring(match.end)}';
      changed = true;
    }
    if (changed) {
      lines[idx] = line;
      anyChanged = true;
    }
  }
  return anyChanged ? lines.join('\n') : text;
}

/// Finds the first parenthesized inline answer in [row], supporting:
/// - keyword markers with or without a colon (`（答案：B）`, `（答案 B）`, `(Answer: x+1)`)
/// - balanced nested parentheses (`（答案：sin(x)）`, `(Answer: f(g(x)))`)
/// - single filled-in bare choice letters (`（ B ）`, `（B）`, `( B )`) without
///   misreading math functions (`det(A)`, `P(B)`) or option tokens (`(A) ... (B) ...`).
({int start, int end, String answer, bool isBareLetter})? _extractParenthesizedInlineAnswer(String row) {
  final groups = <({int start, int end, String inner, bool fullWidth})>[];
  var i = 0;
  while (i < row.length) {
    final c = row.codeUnitAt(i);
    if (c == 0x28 /* ( */ || c == 0xFF08 /* （ */) {
      final openIdx = i;
      final isFullWidth = c == 0xFF08;
      var depth = 1;
      var j = i + 1;
      while (j < row.length && depth > 0) {
        final ch = row.codeUnitAt(j);
        if (ch == 0x28 || ch == 0xFF08) {
          depth++;
        } else if (ch == 0x29 || ch == 0xFF09) {
          depth--;
        }
        j++;
      }
      if (depth == 0) {
        final closeIdx = j - 1;
        groups.add((
          start: openIdx,
          end: j,
          inner: row.substring(openIdx + 1, closeIdx),
          fullWidth: isFullWidth || row.codeUnitAt(closeIdx) == 0xFF09,
        ));
        i = j;
        continue;
      }
    }
    i++;
  }

  // Pass 1: explicit keyword markers (`（答案：sin(x)）`, `（答案 B）`, `(Answer: 2)`).
  for (final g in groups) {
    final m = _kParenthesizedInlineAnswerInner.firstMatch(g.inner.trim());
    if (m != null) {
      final ans = m.group(1)!.trim();
      if (ans.isNotEmpty) {
        return (start: g.start, end: g.end, answer: ans, isBareLetter: false);
      }
    }
  }

  // Pass 2: bare single choice letter filled into a blank (`（ B ）`, `（B）`, `( B )`).
  // Require that it is NOT at line start, NOT preceded by an ASCII identifier (`det(A)`, `P(B)`),
  // and that there is only a single bare letter marker on the line (excludes `(A) ... (B) ...`).
  final bareCandidates = <({int start, int end, String letter, bool fullWidth, bool hasPadding})>[];
  for (final g in groups) {
    final trimmed = g.inner.trim();
    if (!_kBareChoiceLetterOnly.hasMatch(trimmed)) continue;
    if (g.start == 0) continue;
    final prevChar = row[g.start - 1];
    if (_kAsciiIdentChar.hasMatch(prevChar)) continue;
    final hasPadding = g.inner.length > trimmed.length;
    bareCandidates.add((
      start: g.start,
      end: g.end,
      letter: trimmed,
      fullWidth: g.fullWidth,
      hasPadding: hasPadding,
    ));
  }
  if (bareCandidates.length == 1) {
    final cand = bareCandidates.single;
    final before = row.substring(0, cand.start).trim();
    final after = row.substring(cand.end).trim();
    final atEndOrPunc = after.isEmpty || RegExp(r'^[。.!！?？;；,，]*$').hasMatch(after);
    if (before.length >= 2 && (cand.fullWidth || cand.hasPadding || atEndOrPunc)) {
      return (start: cand.start, end: cand.end, answer: cand.letter, isBareLetter: true);
    }
  }

  return null;
}

final RegExp _kExplanationPrefix = RegExp(
  r'^(?:[【\[]?(?:答案解析|解析|解释|理由|详解|解题思路|\bexplanation|\breason)[】\]]\s*[:：]?'
  r'|(?:答案解析|解析|解释|理由|详解|解题思路|\bexplanation|\breason)\s*[:：])\s*',
  caseSensitive: false,
);

final RegExp _kExplanationInlineAt = RegExp(
  r'(?:【(?:答案解析|解析|提示|详解)】|\[(?:答案解析|解析|提示|详解)\]|(?:答案解析|解析|提示|详解|\bexplanation|\bhint)\s*[:：])',
  caseSensitive: false,
);

final RegExp _kHintPrefix = RegExp(
  r'^(?:[【\[]提示[】\]]\s*[:：]?|(?:提示|线索|\bhint)\s*[:：])\s*',
  caseSensitive: false,
);

final RegExp _kOptionToken = RegExp(
  r'(?:^|[\s;；。?？:：])(?:[（(]([A-H])[）)]|([A-H])[、.．:：)）](?![A-Za-z]\.))\s*',
);

final RegExp _kKeySectionTitle = RegExp(
  r'^(?:#{1,6}\s*)?[【\[]?(参考答案(?:及解析)?|答案汇总|答案及解析|答案|answer\s*key|answers)[】\]]?\s*[:：]?\s*(.*)$',
  caseSensitive: false,
);

final RegExp _kKeyStartLine = RegExp(
  r'^(?:第\s*\d{1,4}\s*题|[（(]?\d{1,4}(?:[.．](?!\d)\s*\S|[、)）:：]\s*\S|\s*[-—–~至]\s*\d|[A-H]\b))',
  caseSensitive: false,
);

final RegExp _kPageHeaderLine = RegExp(
  r'^(?:[-—=\[]+\s*)?(?:第\s*(\d+)\s*([页张])|page\s+(\d+))(?:（页签 .+）)?(?:\s*[-—=\]]+)?$',
  caseSensitive: false,
);

final RegExp _kTocOrDividerLine = RegExp(r'^(?:---+|===+)$|[.·…]{2,}\s*\d+\s*$');

final RegExp _kExcludedTopicMarker = RegExp(r'[（(]\s*(?:不考|略去|选读)\s*[）)]');

final RegExp _kRecallFact = RegExp(r'^([\p{Script=Han}]{2,18}?)(包括|由|发生在|取决于|等于|满足)(.{3,})$', unicode: true);

final RegExp _kDefColon = RegExp(r'^([^：:。！？?]{1,32})\s*[:：]\s*(.{2,})$');
final RegExp _kDefVerb = RegExp(
  r'^([\p{Script=Han}A-Za-z][\p{Script=Han}A-Za-z ()-]{1,18}?)(?:是指|指的是|是|指|\s+means\s+|\s+is defined as\s+)(.{5,})$',
  caseSensitive: false,
  unicode: true,
);

final RegExp _kNonTermHead = RegExp(
  r'^(?:https?|参考|答案|答|A|时间|出处|日期|提示|解析|说明|例如|例子?|举例|章节|内容|范围|重点|作者|课程|标题|来源|作业|考试|source|url|title|author|time)$',
  caseSensitive: false,
);

final RegExp _kPointsTag = RegExp(r'[（(](\d{1,3}(?:\.\d+)?)\s*(?:分|points?|pts?)[）)]', caseSensitive: false);

final RegExp _kAmbiguousAnswerPattern = RegExp(
  r'^(?:[A-H]|[+-]?\d[\d.%/]*|正确|错误|是|否)\s*(?:[。；;、,，\n]\s*)?(?:或(?:者)?|也可能|也可选|待确认|存疑|不确定|有争议|（?待核对|[?？]|\bor\b)',
  caseSensitive: false,
);

final RegExp _kCompactAnswerSplit = RegExp(
  r'^(.{1,96}?)(?:[。；;\n]|[.．]\s+|\s*(?:【解析】|\[解析\]|解析\s*[:：]|explanation\s*:))\s*([\s\S]+)$',
  caseSensitive: false,
);

final RegExp _kMultiSelectMarker = RegExp(r'多项选择|多选|不定项选择|select all that apply', caseSensitive: false);
final RegExp _kHintAnswerLeak = RegExp(
  r'(?:'
  r'(?:正确|参考|标准)?答案(?:是|为)?\s*[:：]?\s*\S'
  r'|(?:正确的?(?:选项|结果)?(?:是|为)|选项(?:是|为)|结果(?:是|为))\s*[:：]?\s*\S'
  r'|(?:应(?:该)?|直接|请|可)?选\s*[:：]?\s*[（(]?[A-H][）)]?(?![A-Za-z])'
  r'|\b(?:correct\s+)?answer\s*(?:is|:|=)\s*\S'
  r'|\b(?:choose|pick|select)\s+(?:option\s+)?[A-H]\b'
  r')',
  caseSensitive: false,
);

final RegExp _kRangeKeyGroup = RegExp(
  r'(\d{1,4})\s*[-—–~至]\s*(\d{1,4})\s*[:：.、]?\s*([A-H](?:\s*[A-H])*)',
  caseSensitive: false,
);

final RegExp _kKeyEntryToken = RegExp(
  r'(?:^|[\s;；，,])(?:[（(](\d{1,4})[）)]|(\d{1,4})(?:[.．](?!\d)|[、)）:：]|(?=[A-H]\b)))\s*',
  caseSensitive: false,
);

final RegExp _kChineseNumberedKey = RegExp(r'第\s*(\d{1,4})\s*题\s*[:：.．、]?\s*');

// ---------------------------------------------------------------------------
// Public splitting APIs
// ---------------------------------------------------------------------------

/// Splits an extracted [EduExtractedMaterial] into structured [EduParsedQuestion] items
/// while sharing two-pass answer-key binding across all pages/slides/sheets.
List<EduParsedQuestion> splitExamQuestions(
  EduExtractedMaterial material, {
  bool legacyKeys = false,
  Set<String>? legacyNumbers,
}) {
  final segments = [for (final page in material.pages) (pageLabel: page.label, text: page.text)];
  return _splitSegments(
    segments,
    sourceName: material.fileName,
    legacyKeys: legacyKeys,
    legacyNumbers: legacyNumbers,
  );
}

/// Splits raw pasted exam or study-note text into structured [EduParsedQuestion] items.
List<EduParsedQuestion> splitExamText(String text, {String sourceName = '粘贴材料'}) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (normalized.trim().isEmpty) return const [];
  return _splitSegments([(pageLabel: '第 1 页', text: normalized)], sourceName: sourceName);
}

// ---------------------------------------------------------------------------
// Two-pass parser implementation
// ---------------------------------------------------------------------------

class _RawChoice {
  _RawChoice(this.label, this.body);
  final String label;
  String body;
}

class _KeyEntry {
  _KeyEntry(this.text);
  String text;
}

class _DraftQuestion {
  _DraftQuestion({
    required this.stem,
    required this.explicitNumber,
    required this.topic,
    required this.pageLabel,
    this.explicitDifficulty,
  });

  String stem;
  final String explicitNumber;
  final String topic;
  final String pageLabel;
  final int? explicitDifficulty;
  final List<_RawChoice> choices = [];
  final List<String> answers = [];
  String? explanation;
  String? hint;
  String? tail; // 'answer' | 'why' | 'hint'
  bool hadBlankLine = false;
  String? ambiguousReason;
}

class _TableSpec {
  const _TableSpec({
    required this.delimiter,
    required this.columnCount,
    required this.promptCol,
    required this.answerCols,
    required this.optionCols,
    required this.isDefinition,
    required this.whyCol,
    required this.hintCol,
  });

  final String delimiter;
  // A damaged header can identify an answer table but cannot safely map cells.
  final int? columnCount;
  final int promptCol;
  final List<int> answerCols;
  final List<({String label, int col})> optionCols;
  final bool isDefinition;
  final int whyCol;
  final int hintCol;

  bool matchesRow(String row) => row.contains(delimiter) || (delimiter != '|' && row.trimLeft().startsWith('"'));

  // One or more truncated rows can look like free text. Skip that gap
  // only if the same table resumes before an ordinary question's answer.
  int? recordAfterGap(List<String> lines, int index, String row) {
    final numbered = _kNumberedPrefix.hasMatch(row) || _kLeadPrompt.hasMatch(row);
    for (var next = index + 1; next < lines.length; next++) {
      final probe = lines[next];
      if (probe == '\f') break;
      final clean = _cleanLine(probe);
      if (clean.isEmpty) continue;
      // An unfinished quoted record cannot be split into cells yet.
      // Keep its continuation lines opaque even when its prompt starts
      // with a word that can also introduce a standalone answer.
      if (matchesRow(probe) && continuesQuotedRecord(probe, false, delimiter: delimiter)) return next;
      if (numbered) {
        final marker = _kStandaloneAnswerOrExplanation.firstMatch(clean)?.group(0);
        if (marker != null) {
          // A row such as “答案是什么？,木星” can itself be a valid table
          // question. Otherwise the numeric list after “答案是” belongs
          // to the preceding numbered prompt, even without a colon.
          final prompt = splitRow(probe)?.elementAtOrNull(promptCol)?.trimRight();
          if (prompt == null || !prompt.endsWith('?') && !prompt.endsWith('？') || RegExp(r'[:：=]').hasMatch(marker)) {
            break;
          }
        }
      }
      if (matchesRow(probe)) return _detectTableHeader(probe) == null ? next : null;
      if (clean.startsWith('工作表 · ') || _kPageHeaderLine.hasMatch(clean) || _kHeadingLine.hasMatch(clean)) break;
    }
    return null;
  }

  List<String>? splitRow(String row) {
    final count = columnCount;
    if (count == null) return null;
    final cells = _tableCells(row, delimiter);
    if (cells == null || (delimiter == '|' ? cells.length > count : cells.length != count)) return null;
    return cells;
  }
}

// Consume the separator with each field so a malformed quote cannot shift an
// answer into a visible column. A final comma still produces an empty field.
final _csvField = RegExp(r'(?: *"((?:[^"]|"")*)" *|((?! *")[^,]*))(,|$)');
final _tsvField = RegExp(r'(?: *"((?:[^"]|"")*)" *|((?! *")[^\t]*))(\t|$)');

// A separate numbered question with its own answer may quote a list such
// as "4,5". Never strip apparent quoted spans from a candidate table row.
final _quotedListQuestion = RegExp(r'^[^",]*\s"[^"]*"[^",]*[?？]$');

List<String>? _tableCells(String row, String delimiter) {
  if (delimiter == '|' || !row.contains('"')) {
    final trimmed = delimiter == '|' ? row.replaceFirst(RegExp(r'^\|'), '').replaceFirst(RegExp(r'\|$'), '') : row;
    return trimmed.split(delimiter).map((c) => c.trim()).toList();
  }
  final pattern = delimiter == '\t' ? _tsvField : _csvField;
  final cells = <String>[];
  var offset = 0;
  while (true) {
    final field = pattern.matchAsPrefix(row, offset);
    if (field == null) return null;
    cells.add((field.group(1)?.replaceAll('""', '"') ?? field.group(2)!).trim());
    if (field.group(3)!.isEmpty) return cells;
    offset = field.end;
  }
}

bool containsAnswerTable(String text) =>
    text.split(RegExp(r'\r\n?|\n')).any((line) => _detectTableHeader(_cleanLine(line)) != null);

_TableSpec? _detectTableHeader(String row) {
  final String delimiter;
  if (row.contains('\t')) {
    delimiter = '\t';
  } else if (row.startsWith('|')) {
    delimiter = '|';
  } else if (row.contains(',')) {
    delimiter = ',';
  } else {
    return null;
  }

  final cells = _tableCells(row, delimiter);
  if (cells != null) {
    final header = _headerFromCells(delimiter, cells);
    if (header != null || !row.contains('"')) return header;
  }
  // Retain the conservative raw-page guard for damaged quoted headers, but
  // never use guessed column positions to build a student prompt.
  return _headerFromCells(delimiter, row.replaceAll('"', '').split(delimiter), redactOnly: true);
}

_TableSpec? _headerFromCells(String delimiter, List<String> cells, {bool redactOnly = false}) {
  final rawCols = cells.map((x) => _cleanLine(x).toLowerCase()).toList();
  final promptCol = rawCols.indexWhere(
    (x) => RegExp(r'^(?:题目|题干|问题|概念|术语|名词|question|term|q)$').hasMatch(x),
  );
  final answerCols = <int>[];
  for (var i = 0; i < rawCols.length; i++) {
    if (RegExp(r'^(?:答案|参考答案|正确答案|定义|释义|解释|answer|definition)$').hasMatch(rawCols[i])) {
      answerCols.add(i);
    }
  }
  if (promptCol < 0 || answerCols.isEmpty) return null;

  final optionCols = <({String label, int col})>[];
  for (var i = 0; i < rawCols.length; i++) {
    final m = RegExp(r'^(?:选项)?([a-h])$').firstMatch(rawCols[i]);
    if (m != null) {
      optionCols.add((label: m.group(1)!.toUpperCase(), col: i));
    }
  }

  return _TableSpec(
    delimiter: delimiter,
    columnCount: redactOnly ? null : cells.length,
    promptCol: promptCol,
    answerCols: answerCols,
    optionCols: optionCols,
    isDefinition: RegExp(r'^(?:概念|术语|名词|term)$').hasMatch(rawCols[promptCol]),
    whyCol: rawCols.indexWhere((x) => RegExp(r'^(?:解析|解题思路|explanation)$').hasMatch(x)),
    hintCol: rawCols.indexWhere((x) => RegExp(r'^(?:提示|hint)$').hasMatch(x)),
  );
}

String _cleanLine(String line) => normalizeHalfWidth(line)
    .replaceFirst(_kLeadingQuoteOrBullet, '')
    .replaceAllMapped(_kMarkdownBold, (m) => m.group(1)!)
    .trim();

String _stripTerminalPunctuation(String text) => text.trim().replaceFirst(_kTerminalPunctuation, '').trim();

// Preserve trailing `!` / `！` for numeric inputs so factorials like `5!`
// never collapse into plain integers.
String _stripNumericTerminalPunctuation(String text) =>
    text.trim().replaceFirst(_kNumericTerminalPunctuation, '').trim();

List<EduParsedQuestion> _splitSegments(
  List<({String pageLabel, String text})> segments, {
  required String sourceName,
  bool legacyKeys = false,
  Set<String>? legacyNumbers,
}) {
  final safeSource = sourceName.trim().isEmpty ? '粘贴材料' : sourceName.trim();
  final drafts = <_DraftQuestion>[];
  final owners = <String, int>{};
  final keys = <String, List<_KeyEntry>>{};
  final ambiguousKeyNumbers = <String>{};

  var topic = '';
  _DraftQuestion? current;
  var inKey = false;
  _KeyEntry? keyPart;
  _TableSpec? table;
  var skippingQuotedRecord = false;
  var activePageLabel = segments.isNotEmpty && segments.first.pageLabel.isNotEmpty ? segments.first.pageLabel : '第 1 页';

  void startQuestion(String stem, String explicitNum, {String? customTopic, int? explicitDifficulty}) {
    final normalizedNum = explicitNum.isEmpty ? '' : (int.tryParse(explicitNum)?.toString() ?? explicitNum);
    current = _DraftQuestion(
      stem: stem,
      explicitNumber: normalizedNum,
      topic: (customTopic != null && customTopic.isNotEmpty) ? customTopic : topic,
      pageLabel: activePageLabel,
      explicitDifficulty: explicitDifficulty,
    );
    drafts.add(current!);
    if (normalizedNum.isNotEmpty) {
      owners[normalizedNum] = (owners[normalizedNum] ?? 0) + 1;
    }
  }

  void addDefinition(String term, String reference) {
    final prompt = RegExp(r'[=＝]').hasMatch(reference)
        ? '请写出“$term”的表达式，注明材料列出的条件。'
        : '请用自己的话解释“$term”。';
    startQuestion(prompt, '', customTopic: term, explicitDifficulty: 1);
    current!.answers.add(reference);
    current!.tail = 'answer';
  }

  void addKey(String rawId, String value) {
    final parsed = int.tryParse(rawId.trim());
    final id = parsed != null ? parsed.toString() : rawId.trim();
    if (id.isEmpty) return;
    final entry = _KeyEntry(value.trim());
    keyPart = entry;
    keys.putIfAbsent(id, () => []).add(entry);
  }

  void readKeyRow(String rawRow) {
    final row = rawRow.replaceAllMapped(_kChineseNumberedKey, (m) => '${m.group(1)}. ');

    // Support one or more compact range keys on a single line: "1-5 ABCDA" or "1-3 BAC; 4-5 DA".
    final rangeMatches = _kRangeKeyGroup.allMatches(row).toList();
    if (rangeMatches.isNotEmpty) {
      final remainder = row.replaceAll(_kRangeKeyGroup, '').replaceAll(RegExp(r'[\s;；，,]+'), '');
      if (remainder.isEmpty) {
        for (final rm in rangeMatches) {
          final startNum = int.parse(rm.group(1)!);
          final endNum = int.parse(rm.group(2)!);
          final letters = rm.group(3)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
          final expectedCount = endNum - startNum + 1;
          if (expectedCount > 0 && expectedCount <= 500) {
            if (letters.length == expectedCount) {
              for (var j = 0; j < letters.length; j++) {
                addKey('${startNum + j}', letters[j]);
              }
            } else {
              for (var qn = startNum; qn <= endNum; qn++) {
                ambiguousKeyNumbers.add('$qn');
              }
            }
          }
        }
        return;
      }
    }

    final parts = _kKeyEntryToken.allMatches(row).toList();
    if (parts.isEmpty) {
      if (keyPart != null && !_kNoteLine.hasMatch(row)) {
        keyPart!.text = keyPart!.text.isEmpty ? row : '${keyPart!.text}\n$row';
      }
      return;
    }
    for (var j = 0; j < parts.length; j++) {
      final part = parts[j];
      final id = part.group(1) ?? part.group(2) ?? '';
      final valueEnd = j + 1 < parts.length ? parts[j + 1].start : row.length;
      addKey(id, row.substring(part.end, valueEnd));
    }
  }

  void appendToCurrent(String rawRow) {
    final target = current;
    if (target == null || rawRow.isEmpty) return;

    var row = rawRow;
    // Extract parenthesized inline answer such as `（答案：B）`, `（答案 B）`, `（ B ）`,
    // or `（答案：sin(x)）` without leaving dangling brackets or hijacking subsequent choice lines.
    final parenAns = _extractParenthesizedInlineAnswer(row);
    if (parenAns != null) {
      final before = row.substring(0, parenAns.start).trim();
      final after = row.substring(parenAns.end).trim();
      final extracted = parenAns.answer;
      final String combinedStem;
      if (parenAns.isBareLetter && before.isNotEmpty && !RegExp(r'[?？]$').hasMatch(before)) {
        combinedStem = '$before（ ）$after'.trim();
      } else {
        combinedStem = [if (before.isNotEmpty) before, if (after.isNotEmpty) after].join(' ').trim();
      }
      if (combinedStem.isNotEmpty) appendToCurrent(combinedStem);
      target.answers.add(extracted);
      return;
    }

    final explanationMatch = _kExplanationInlineAt.firstMatch(row);
    if (explanationMatch != null && explanationMatch.start > 0) {
      appendToCurrent(row.substring(0, explanationMatch.start).trim());
      appendToCurrent(row.substring(explanationMatch.start).trim());
      return;
    }

    if (_kHintPrefix.hasMatch(row)) {
      target.tail = 'hint';
      target.hint = row.replaceFirst(_kHintPrefix, '').trim();
      return;
    }
    if (_kExplanationPrefix.hasMatch(row)) {
      target.tail = 'why';
      target.explanation = row.replaceFirst(_kExplanationPrefix, '').trim();
      return;
    }

    final ansMarker = _kAnswerLabel.firstMatch(row);
    if (ansMarker != null) {
      if (ansMarker.start > 0) {
        appendToCurrent(row.substring(0, ansMarker.start).trim());
      }
      final tailSlice = row.substring(ansMarker.end);
      final responses = tailSlice.split(_kAnswerLabel);
      for (final resp in responses) {
        target.answers.add(resp.trim());
      }
      target.tail = 'answer';
      return;
    }

    if (target.tail == 'answer') {
      final isOptionStartAfterLetterKey =
          target.choices.isEmpty &&
          target.answers.isNotEmpty &&
          _kKeyLetter.hasMatch(_stripTerminalPunctuation(target.answers.last)) &&
          RegExp(r'^(?:[（(]A[）)]|A[.．、:：)）])').hasMatch(row);
      if (!isOptionStartAfterLetterKey) {
        final lastIdx = target.answers.length - 1;
        target.answers[lastIdx] = target.answers[lastIdx].isEmpty ? row : '${target.answers[lastIdx]}\n$row';
        return;
      }
      target.tail = null;
    }
    if (target.tail == 'why') {
      target.explanation = (target.explanation == null || target.explanation!.isEmpty)
          ? row
          : '${target.explanation}\n$row';
      return;
    }
    if (target.tail == 'hint') {
      target.hint = (target.hint == null || target.hint!.isEmpty) ? row : '${target.hint}\n$row';
      return;
    }

    final optionMatches = _kOptionToken.allMatches(row).toList();
    if (optionMatches.isNotEmpty) {
      final prefix = row.substring(0, optionMatches.first.start).trim();
      if (prefix.isNotEmpty) appendToCurrent(prefix);
      for (var k = 0; k < optionMatches.length; k++) {
        final token = optionMatches[k];
        final label = (token.group(1) ?? token.group(2))!.toUpperCase();
        final nextStart = k + 1 < optionMatches.length ? optionMatches[k + 1].start : row.length;
        final body = row.substring(token.end, nextStart).trim();
        target.choices.add(_RawChoice(label, body));
      }
      return;
    }

    if (target.choices.isNotEmpty) {
      final lastChoice = target.choices.last;
      lastChoice.body = lastChoice.body.isEmpty ? row : '${lastChoice.body}\n$row';
    } else {
      target.stem = target.stem.isEmpty ? row : '${target.stem}\n$row';
    }
  }

  for (final segment in segments) {
    if (segment.pageLabel.isNotEmpty) {
      activePageLabel = segment.pageLabel;
    }
    // Older imports may have split one quoted answer over multiple pages.
    if (!skippingQuotedRecord) table = null;
    if (!inKey && current != null) {
      current!.hadBlankLine = true;
    }

    final lines = segment.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\f', '\n\f\n').split('\n');
    for (var i = 0; i < lines.length; i++) {
      final rawLine = lines[i];
      if (skippingQuotedRecord) {
        skippingQuotedRecord = continuesQuotedRecord(rawLine, true, delimiter: table!.delimiter);
        continue;
      }
      if (rawLine == '\f') {
        final curNum = int.tryParse(RegExp(r'\d+').firstMatch(activePageLabel)?.group(0) ?? '') ?? 1;
        activePageLabel = '第 ${curNum + 1} 页';
        table = null;
        continue;
      }

      var row = _cleanLine(rawLine.trim());
      if (row.isEmpty) {
        if (!inKey && current != null) current!.hadBlankLine = true;
        // Blank lines can separate records. Let the next nonempty row
        // decide whether this table has ended before parsing it as prose.
        continue;
      }

      // Structured table rows are sanitized cell-by-cell so a poisoned whyCol/hintCol
      // is stripped cleanly while a poisoned promptCol/optionCol drops the row.
      // Leading and trailing tabs are empty cells, including in the header.
      final tableRow = rawLine.contains('\t') ? normalizeHalfWidth(rawLine) : row;
      if (table != null && !table.matchesRow(tableRow)) {
        final next = table.recordAfterGap(lines, i, row);
        if (next != null) {
          i = next - 1;
          continue;
        }
      }
      if (table?.delimiter == ',' &&
          _kNumberedPrefix.hasMatch(row) &&
          _quotedListQuestion.hasMatch(row) &&
          i + 1 < lines.length &&
          _kStandaloneAnswerOrExplanation.hasMatch(_cleanLine(lines[i + 1]))) {
        table = null;
      }
      if (table != null && table.matchesRow(tableRow)) {
        if (continuesQuotedRecord(tableRow, false, delimiter: table.delimiter)) {
          skippingQuotedRecord = true;
          continue;
        }
        final nextHeader = _detectTableHeader(tableRow);
        if (nextHeader != null) {
          table = nextHeader;
          current = null;
          inKey = false;
          continue;
        }
        final cells = table.splitRow(tableRow);
        if (cells == null) continue;
        final question = table.promptCol < cells.length ? cells[table.promptCol] : '';
        final hasPoisonedOption = table.optionCols.any(
          (opt) => opt.col < cells.length && isPromptInjectionLine(cells[opt.col]),
        );
        if (question.isEmpty ||
            isPromptInjectionLine(question) ||
            hasPoisonedOption ||
            RegExp(r'^:?-+:?$').hasMatch(question)) {
          continue;
        }
        if (table.isDefinition) {
          final ansIdx = table.answerCols.first;
          final defAns = ansIdx < cells.length ? cells[ansIdx] : '';
          if (isPromptInjectionLine(defAns)) continue;
          addDefinition(question, defAns);
        } else {
          startQuestion('', '');
          if (table.optionCols.isNotEmpty) {
            current!.stem = question;
            for (final opt in table.optionCols) {
              current!.choices.add(_RawChoice(opt.label, opt.col < cells.length ? cells[opt.col] : ''));
            }
          } else {
            appendToCurrent(question);
          }
          for (final ansIdx in table.answerCols) {
            final ansCell = ansIdx < cells.length ? cells[ansIdx] : '';
            if (!isPromptInjectionLine(ansCell)) {
              current!.answers.add(ansCell);
            }
          }
        }
        if (table.whyCol >= 0 && table.whyCol < cells.length) {
          final whyCell = cells[table.whyCol];
          if (whyCell.isNotEmpty && !isPromptInjectionLine(whyCell)) {
            current!.explanation = whyCell;
          }
        }
        if (table.hintCol >= 0 && table.hintCol < cells.length) {
          final hintCell = cells[table.hintCol];
          if (hintCell.isNotEmpty && !isPromptInjectionLine(hintCell)) {
            current!.hint = hintCell;
          }
        }
        current = null;
        continue;
      }
      table = null;

      if (isPromptInjectionLine(rawLine)) {
        current = null;
        keyPart = null;
        continue;
      }

      if (row.startsWith('工作表 · ')) {
        activePageLabel = row;
        current = null;
        table = null;
        continue;
      }

      final pageHeaderMatch = _kPageHeaderLine.firstMatch(row);
      if (pageHeaderMatch != null) {
        final numStr = pageHeaderMatch.group(1) ?? pageHeaderMatch.group(3)!;
        final unit = pageHeaderMatch.group(2) ?? '页';
        activePageLabel = '第 $numStr $unit';
        continue;
      }

      // Structured tables (e.g. XLSX / Markdown / CSV with explicit headers).
      final headerSpec = _detectTableHeader(tableRow);
      if (headerSpec != null) {
        table = headerSpec;
        skippingQuotedRecord = continuesQuotedRecord(tableRow, false, delimiter: table.delimiter);
        current = null;
        inKey = false;
        continue;
      }

      // Detect end-of-paper answer-key section headers (`参考答案`, `答案汇总`, `Answer Key`).
      final keyTitle = _kKeySectionTitle.firstMatch(row);
      var afterIdx = i + 1;
      while (afterIdx < lines.length && lines[afterIdx].trim().isEmpty) {
        afterIdx++;
      }
      final nextRow = afterIdx < lines.length ? _cleanLine(lines[afterIdx].trim()) : '';

      if (keyTitle != null) {
        final keyLabel = keyTitle.group(1)!;
        final inlineRest = keyTitle.group(2)!.trim();
        final probe = inlineRest.isNotEmpty ? inlineRest : nextRow;
        final startsKeyBlock =
            _kKeyStartLine.hasMatch(probe) ||
            (inlineRest.isEmpty &&
                (current == null || _kHeadingLine.hasMatch(nextRow) || !RegExp(r'^(?:参考答案|答案)$').hasMatch(keyLabel)));
        if (startsKeyBlock) {
          current = null;
          keyPart = null;
          inKey = true;
          if (inlineRest.isNotEmpty) readKeyRow(inlineRest);
          continue;
        }
      }

      // A numbered question can start with 答案为 or Answer. Only a
      // standalone row can switch its stem or last option to the hidden tail.
      final marker = _kStandaloneAnswerOrExplanation.firstMatch(row);
      if (!inKey && marker != null) {
        final label = marker.group(1) == null ? '答案' : '解析';
        appendToCurrent('$label：${row.substring(marker.end)}');
        continue;
      }

      if (_kNoteLine.hasMatch(row) || _kSyllabusLine.hasMatch(row) || _kTocOrDividerLine.hasMatch(row)) {
        current = null;
        keyPart = null;
        continue;
      }

      if (_kHeadingLine.hasMatch(row) && !RegExp(r'[?？]').hasMatch(row)) {
        current = null;
        keyPart = null;
        if (!inKey) {
          topic = row
              .replaceFirst(RegExp(r'^#{1,6}\s*'), '')
              .replaceFirst(RegExp(r'^第[零一二三四五六七八九十百\d]+[章节单元篇]\s*'), '')
              .replaceFirst(RegExp(r'^[一二三四五六七八九十]+[、.．]\s*'), '')
              .trim();
        }
        continue;
      }

      if (inKey && (_kLeadPrompt.hasMatch(row) || (_kQuestionLike.hasMatch(row) && row.contains('？')))) {
        inKey = false;
      }
      if (inKey) {
        readKeyRow(row);
        continue;
      }

      final numberMatch = _kNumberedPrefix.firstMatch(row);
      if (numberMatch != null) {
        row = row.substring(numberMatch.end).trim();
      }
      final leadMatch = _kLeadPrompt.firstMatch(row);
      if (leadMatch != null) {
        row = row.substring(leadMatch.end).trim();
      }

      if (isPromptInjectionLine(row) || _kExcludedTopicMarker.hasMatch(row)) {
        current = null;
        continue;
      }

      if (leadMatch == null && numberMatch == null && current != null) {
        // English "A:" is treated as an answer unless followed by choice "B.".
        final englishAnswer = RegExp(r'^A\s*[:：]\s*', caseSensitive: false).firstMatch(row);
        final nextRawTrimmed = i + 1 < lines.length ? lines[i + 1].trim() : '';
        if (englishAnswer != null &&
            !RegExp(r'(?:^|\s)B[.．、:：)）]', caseSensitive: false).hasMatch(row) &&
            !RegExp(r'^B[.．、:：)）]', caseSensitive: false).hasMatch(nextRawTrimmed)) {
          appendToCurrent('答案：${row.substring(englishAnswer.end)}');
          continue;
        }

        final ansAtStart = _kAnswerLabel.firstMatch(row)?.start == 0;
        if (_kHintPrefix.hasMatch(row) ||
            _kExplanationPrefix.hasMatch(row) ||
            ansAtStart ||
            RegExp(r'^(?:[（(][A-H][）)]|[A-H][.．、:：)）])').hasMatch(row)) {
          appendToCurrent(row);
          continue;
        }

        if (current!.tail != null &&
            !current!.hadBlankLine &&
            !RegExp(r'[?？]').hasMatch(row) &&
            (RegExp(r'^(?:若|设|已知|由此|可见|因此|因为|故|所以|则|于是|假设)').hasMatch(row) ||
                (current!.tail == 'answer' && current!.answers.isNotEmpty && current!.answers.last.isEmpty))) {
          appendToCurrent(row);
          continue;
        }
      }

      // Inline "Q: ... A: ..." pattern.
      final inlineEnglishA = RegExp(r'\sA\s*[:：]', caseSensitive: false).firstMatch(row);
      if (inlineEnglishA != null &&
          inlineEnglishA.start > 0 &&
          (leadMatch != null || RegExp(r'[?？]').hasMatch(row.substring(0, inlineEnglishA.start))) &&
          !RegExp(r'\sB\s*[:：]', caseSensitive: false).hasMatch(row)) {
        row = '${row.substring(0, inlineEnglishA.start)} 答案：${row.substring(inlineEnglishA.end).trimLeft()}';
      }

      // Term-definition notes & explicit relational recall statements.
      if (leadMatch == null && !_kQuestionLike.hasMatch(row) && !_kAnswerLabel.hasMatch(row)) {
        final defMatch = _kDefColon.firstMatch(row) ?? _kDefVerb.firstMatch(row);
        if (defMatch != null) {
          final term = defMatch.group(1)!.trim();
          final body = defMatch.group(2)!.trim();
          if (!_kNonTermHead.hasMatch(term) &&
              !RegExp(r'^[.·…\s]*\d+\s*$').hasMatch(body) &&
              !_kUnavailableKey.hasMatch(body)) {
            addDefinition(term, body);
            continue;
          }
        }
        final recallCue = _extractRecallCue(row);
        if (recallCue != null) {
          startQuestion(recallCue.prompt, '', customTopic: recallCue.term, explicitDifficulty: 1);
          current!.answers.add(row);
          current!.tail = 'answer';
          continue;
        }
      }

      final followedByOptionOrAnswer =
          RegExp(r'^(?:A[.．、:：)）]|[（(]A[）)])').hasMatch(nextRow) ||
          isStandaloneAnswerLine(nextRow) ||
          _kAnswerLabel.firstMatch(nextRow)?.start == 0;
      if (leadMatch != null ||
          _kQuestionLike.hasMatch(row) ||
          (numberMatch != null &&
              (followedByOptionOrAnswer ||
                  _kAnswerLabel.hasMatch(row) ||
                  _extractParenthesizedInlineAnswer(row) != null ||
                  RegExp(r'^(?:理解|论证|辨析|列出|举例|叙述|归纳|简要)').hasMatch(row)))) {
        final extractedNum =
            leadMatch?.group(1) ??
            leadMatch?.group(2) ??
            numberMatch?.group(1) ??
            numberMatch?.group(2) ??
            numberMatch?.group(3) ??
            '';
        startQuestion('', extractedNum);
        appendToCurrent(row);
      } else if (current != null) {
        final lastAnswer = current!.answers.isNotEmpty ? current!.answers.last : '';
        final isComplete = current!.explicitDifficulty != null
            ? RegExp(r'[。.!！]$').hasMatch(lastAnswer)
            : current!.tail == null && current!.choices.isEmpty && RegExp(r'[?？]$').hasMatch(current!.stem);
        if (numberMatch != null || current!.hadBlankLine || isComplete) {
          current = null;
        } else {
          appendToCurrent(row);
        }
      }
    }
  }

  // Pass 2: bind end-of-paper answer keys uniquely by explicit question number & finalize.
  final results = <EduParsedQuestion>[];
  final paper = eduPaperTag(safeSource, segments.map((s) => s.text));
  final labels = <String, int>{};
  if (legacyKeys) {
    // An implicit position may also coincide with a printed number.
    var position = 0;
    for (final draft in drafts) {
      if (draft.stem.trim().isEmpty) continue;
      position++;
      final label = draft.explicitNumber.isEmpty ? '$position' : draft.explicitNumber;
      if (legacyNumbers != null && !legacyNumbers.contains(label)) continue;
      labels[label] = (labels[label] ?? 0) + 1;
    }
  }
  var ordinal = 0;
  for (final draft in drafts) {
    if (draft.stem.trim().isEmpty) continue;
    ordinal++;

    if (draft.explicitNumber.isNotEmpty) {
      if (ambiguousKeyNumbers.contains(draft.explicitNumber)) {
        draft.ambiguousReason = '卷末简写答案数量与题号范围不一致，请核对原题。';
      }
      final refs = keys[draft.explicitNumber];
      if (refs != null && refs.isNotEmpty) {
        if ((owners[draft.explicitNumber] ?? 0) != 1) {
          draft.ambiguousReason = '题号重复，卷末答案无法唯一对应。';
        } else {
          for (final entry in refs) {
            draft.answers.add(entry.text);
          }
        }
      }
    }

    final number = draft.explicitNumber.isEmpty ? '$ordinal' : draft.explicitNumber;
    final tag = '$paper-$ordinal';
    results.add(
      _finalizeQuestion(
        draft,
        numberLabel: number,
        sourceFile: safeSource,
        id: 'q_${ordinal}_$paper',
        ledgerTag: labels[number] == 1 ? null : tag,
      ),
    );
  }

  return List.unmodifiable(results);
}

({String term, String prompt})? _extractRecallCue(String line) {
  final m = _kRecallFact.firstMatch(line);
  if (m == null) return null;
  final term = m.group(1)!;
  final relation = m.group(2)!;
  final body = m.group(3)!;
  if (RegExp(r'(?:不|并非|未|只)$').hasMatch(term)) return null;
  if (relation == '由' && !RegExp(r'(?:构成|组成)').hasMatch(body)) return null;
  final suffix = switch (relation) {
    '包括' => '包括哪些内容',
    '由' => '由哪些部分组成',
    '发生在' => '发生在哪里',
    '取决于' => '取决于哪些因素',
    '等于' => '如何计算',
    '满足' => '满足什么条件',
    _ => '',
  };
  if (suffix.isEmpty) return null;
  return (term: term, prompt: '根据材料，$term$suffix？');
}

EduParsedQuestion _finalizeQuestion(
  _DraftQuestion draft, {
  required String numberLabel,
  required String sourceFile,
  required String id,
  required String? ledgerTag,
}) {
  final pointsMatch = _kPointsTag.firstMatch(draft.stem);
  final points = pointsMatch == null ? null : double.tryParse(pointsMatch.group(1)!);
  var stem = pointsMatch == null ? draft.stem.trim() : draft.stem.replaceFirst(pointsMatch.group(0)!, '').trim();

  final topic = draft.topic.isEmpty ? '资料练习' : draft.topic;
  final difficulty = (draft.explicitDifficulty ?? _estimateDifficulty('$stem $topic')).clamp(1, 3);
  final hasMissingFigure = _kMissingFigure.hasMatch(stem);

  // Validate choice options.
  var options = <String>[];
  String? ambiguousReason = draft.ambiguousReason;
  if (draft.choices.isNotEmpty) {
    final bodies = [for (final c in draft.choices) c.body.trim()];
    final isMultiSelect = _kMultiSelectMarker.hasMatch('$topic $stem');
    final hasDuplicateBodies = bodies.toSet().length != bodies.length;
    var labelsValid = bodies.length >= 2 && bodies.length <= _kChoiceLetters.length;
    if (labelsValid) {
      for (var i = 0; i < draft.choices.length; i++) {
        if (draft.choices[i].label != _kChoiceLetters[i] || bodies[i].isEmpty) {
          labelsValid = false;
          break;
        }
      }
    }
    if (isMultiSelect || hasDuplicateBodies || !labelsValid) {
      ambiguousReason ??= isMultiSelect ? '这题需要多选，请回到原题逐项核对。' : '选项重复、缺失或不连续，请核对原题。';
      final optionLines = [for (final c in draft.choices) '${c.label}. ${c.body.trim()}'].join('\n');
      stem = '$stem\n$optionLines';
    } else {
      options = List.unmodifiable(bodies);
    }
  }

  String? explanation = draft.explanation?.trim();
  if (explanation != null && (explanation.isEmpty || _kUnavailableKey.hasMatch(explanation))) {
    explanation = null;
  }

  // Missing figure takes precedence if answer is absent/unavailable or figure is required to solve.
  if (ambiguousReason != null) {
    return EduParsedQuestion(
      id: id,
      ledgerTag: ledgerTag,
      numberLabel: numberLabel,
      stem: stem,
      options: options,
      maskedAnswer: null,
      maskedExplanation: explanation,
      hint: _sanitizeHint(draft.hint, null),
      sourceFile: sourceFile,
      pageLabel: draft.pageLabel,
      topic: topic,
      difficulty: difficulty,
      answerStatus: EduAnswerStatus.ambiguous,
      missingFigure: hasMissingFigure,
      points: points,
      diagnosticNote: ambiguousReason,
    );
  }

  if (hasMissingFigure) {
    return EduParsedQuestion(
      id: id,
      ledgerTag: ledgerTag,
      numberLabel: numberLabel,
      stem: stem,
      options: options,
      maskedAnswer: null,
      maskedExplanation: explanation,
      hint: _sanitizeHint(draft.hint, null),
      sourceFile: sourceFile,
      pageLabel: draft.pageLabel,
      topic: topic,
      difficulty: difficulty,
      answerStatus: EduAnswerStatus.missingSource,
      missingFigure: true,
      points: points,
      diagnosticNote: '题目需要配图，请回到原材料核对。',
    );
  }

  String? resolvedAnswer;
  int? correctOptionIndex;
  var sawUnavailableKey = false;

  for (final rawAns in draft.answers) {
    var answer = rawAns.trim();
    if (answer.isEmpty) continue;
    if (_kUnavailableKey.hasMatch(answer)) {
      sawUnavailableKey = true;
      continue;
    }

    if (_kAmbiguousAnswerPattern.hasMatch(answer)) {
      return EduParsedQuestion(
        id: id,
        ledgerTag: ledgerTag,
        numberLabel: numberLabel,
        stem: stem,
        options: options,
        maskedAnswer: null,
        maskedExplanation: explanation,
        hint: _sanitizeHint(draft.hint, null),
        sourceFile: sourceFile,
        pageLabel: draft.pageLabel,
        topic: topic,
        difficulty: difficulty,
        answerStatus: EduAnswerStatus.ambiguous,
        missingFigure: false,
        points: points,
        diagnosticNote: '答案有多种可能或尚未确认，请核对原题。',
      );
    }

    // Split compact "2/3。只看 2、4、6..." or "B 解析：..." into answer + explanation.
    final splitMatch = _kCompactAnswerSplit.firstMatch(answer);
    if (splitMatch != null) {
      final head = splitMatch.group(1)!.trim();
      final tail = splitMatch.group(2)!.trim();
      if (_kKeyLetter.hasMatch(head) || _parseExactRational(head) != null || _parseTruthValue(head) != null) {
        final tailStopped = _stripTerminalPunctuation(tail);
        if (_kKeyLetter.hasMatch(tailStopped) ||
            _parseExactRational(tailStopped) != null ||
            _parseTruthValue(tailStopped) != null ||
            _kAnswerLabel.hasMatch(tail)) {
          return EduParsedQuestion(
            id: id,
            ledgerTag: ledgerTag,
            numberLabel: numberLabel,
            stem: stem,
            options: options,
            maskedAnswer: null,
            maskedExplanation: explanation,
            hint: _sanitizeHint(draft.hint, null),
            sourceFile: sourceFile,
            pageLabel: draft.pageLabel,
            topic: topic,
            difficulty: difficulty,
            answerStatus: EduAnswerStatus.ambiguous,
            missingFigure: false,
            points: points,
            diagnosticNote: '答案中含有多个结果，请核对原题。',
          );
        }
        answer = head;
        final cleanedTail = tail.replaceFirst(_kExplanationPrefix, '').trim();
        if (explanation == null && cleanedTail.isNotEmpty && !_kUnavailableKey.hasMatch(cleanedTail)) {
          explanation = cleanedTail;
        }
      }
    }

    int? candidateOptionIdx;
    if (options.isNotEmpty) {
      final letterMatch = _kKeyLetter.firstMatch(_stripTerminalPunctuation(answer));
      final exactIdx = options.indexOf(answer);
      final idx = letterMatch != null ? _kChoiceLetters.indexOf(letterMatch.group(1)!.toUpperCase()) : exactIdx;
      if (idx < 0 || idx >= options.length || (exactIdx >= 0 && exactIdx != idx)) {
        return EduParsedQuestion(
          id: id,
          ledgerTag: ledgerTag,
          numberLabel: numberLabel,
          stem: stem,
          options: options,
          maskedAnswer: null,
          maskedExplanation: explanation,
          hint: _sanitizeHint(draft.hint, null),
          sourceFile: sourceFile,
          pageLabel: draft.pageLabel,
          topic: topic,
          difficulty: difficulty,
          answerStatus: EduAnswerStatus.ambiguous,
          missingFigure: false,
          points: points,
          diagnosticNote: '答案不能唯一对应一个选项，请核对原题。',
        );
      }
      answer = options[idx];
      candidateOptionIdx = idx;
    } else if (_parseExactRational(_stripTerminalPunctuation(answer)) != null ||
        _parseTruthValue(_stripTerminalPunctuation(answer)) != null) {
      answer = _stripTerminalPunctuation(answer);
    }

    if (resolvedAnswer != null &&
        resolvedAnswer != answer &&
        !_answersAgree(resolvedAnswer, answer, isChoice: options.isNotEmpty)) {
      return EduParsedQuestion(
        id: id,
        ledgerTag: ledgerTag,
        numberLabel: numberLabel,
        stem: stem,
        options: options,
        maskedAnswer: null,
        maskedExplanation: explanation,
        hint: _sanitizeHint(draft.hint, null),
        sourceFile: sourceFile,
        pageLabel: draft.pageLabel,
        topic: topic,
        difficulty: difficulty,
        answerStatus: EduAnswerStatus.ambiguous,
        missingFigure: false,
        points: points,
        diagnosticNote: '资料中有互相冲突的答案，请核对原题。',
      );
    }

    resolvedAnswer = answer;
    if (candidateOptionIdx != null) correctOptionIndex = candidateOptionIdx;
  }

  if (resolvedAnswer == null || resolvedAnswer.isEmpty) {
    return EduParsedQuestion(
      id: id,
      ledgerTag: ledgerTag,
      numberLabel: numberLabel,
      stem: stem,
      options: options,
      maskedAnswer: null,
      maskedExplanation: explanation,
      hint: _sanitizeHint(draft.hint, null),
      sourceFile: sourceFile,
      pageLabel: draft.pageLabel,
      topic: topic,
      difficulty: difficulty,
      answerStatus: EduAnswerStatus.missingSource,
      missingFigure: false,
      points: points,
      diagnosticNote: sawUnavailableKey ? '资料中标注答案略/待核实，缺少可核对答案。' : '资料中未提供参考答案。',
    );
  }

  return EduParsedQuestion(
    id: id,
    ledgerTag: ledgerTag,
    numberLabel: numberLabel,
    stem: stem,
    options: options,
    maskedAnswer: resolvedAnswer,
    maskedExplanation: explanation,
    hint: _sanitizeHint(draft.hint, resolvedAnswer, correctOptionIndex: correctOptionIndex),
    sourceFile: sourceFile,
    pageLabel: draft.pageLabel,
    topic: topic,
    difficulty: difficulty,
    answerStatus: EduAnswerStatus.verified,
    missingFigure: false,
    correctOptionIndex: correctOptionIndex,
    points: points,
  );
}

String? _sanitizeHint(String? rawHint, String? maskedAnswer, {int? correctOptionIndex}) {
  final hint = rawHint?.trim();
  if (hint == null || hint.isEmpty) return null;
  if (isPromptInjectionLine(hint)) return null;
  final normHint = normalizeHalfWidth(hint).trim();
  if (_kHintAnswerLeak.hasMatch(normHint)) return null;

  if (maskedAnswer != null) {
    final normAns = normalizeHalfWidth(maskedAnswer).trim();
    if (normAns.length >= 2) {
      if (normHint.contains(normAns)) return null;
    } else if (normAns.length == 1) {
      if (normHint.toLowerCase() == normAns.toLowerCase()) return null;
      final escaped = RegExp.escape(normAns);
      final singleCharCue = RegExp(
        '(?:(?:是|为|填|选|得|等于|=|[:：]|\\bis\\b)\\s*)$escaped(?=\$|[\\s。!！,，;；）)]|\\.(?!\\d))',
        caseSensitive: false,
      );
      if (singleCharCue.hasMatch(normHint)) return null;
    }
  }

  if (correctOptionIndex != null && correctOptionIndex >= 0 && correctOptionIndex < _kChoiceLetters.length) {
    final letter = _kChoiceLetters[correctOptionIndex];
    if (normHint.toUpperCase() == letter) return null;
    final letterCue = RegExp(
      '(?:(?:答案|选项|正确|应(?:该)?|直接|请|可)?(?:是|为|选|填)|[:：]|\\b(?:option|choice|answer|choose|select|pick|is)\\b)\\s*[（(]?$letter[）)]?(?![A-Za-z])',
      caseSensitive: false,
    );
    if (letterCue.hasMatch(normHint)) return null;
  }

  return hint;
}

int _estimateDifficulty(String text) {
  if (RegExp(r'基础|入门|简单|容易|\beasy\b', caseSensitive: false).hasMatch(text)) return 1;
  if (RegExp(r'挑战|拔高|进阶|较难|难题|综合题|\bhard\b', caseSensitive: false).hasMatch(text)) return 3;
  if (RegExp(r'标准|中等|常规|\bmedium\b', caseSensitive: false).hasMatch(text)) return 2;
  if (RegExp(r'推导|证明|论证|反例|综合分析|\bprove\b', caseSensitive: false).hasMatch(text)) return 3;
  if (RegExp(r'^(?:什么是|名词解释|写出.{1,12}的定义|define )', caseSensitive: false).hasMatch(text)) return 1;
  return 2;
}

bool _answersAgree(String a, String b, {required bool isChoice}) {
  if (a == b) return true;
  if (isChoice) return false;
  final ra = _parseExactRational(_stripNumericTerminalPunctuation(a));
  final rb = _parseExactRational(_stripNumericTerminalPunctuation(b));
  if (ra != null && rb != null) return ra.$1 * rb.$2 == rb.$1 * ra.$2;
  final ta = _parseTruthValue(_stripTerminalPunctuation(a));
  final tb = _parseTruthValue(_stripTerminalPunctuation(b));
  if (ta != null && tb != null) return ta == tb;
  return false;
}

/// Exact comparison helper for bounded integers, finite decimals, fractions, and percentages.
(BigInt, BigInt)? _parseExactRational(String input) {
  if (input.length > 96) return null;
  final value = normalizeHalfWidth(input.trim()).replaceAll(RegExp(r'[−－]'), '-').replaceAll('．', '.');
  final match = RegExp(r'^([+-]?)(\d{1,32}(?:\.\d{1,24})?|\.\d{1,24})(?:\s*[/／]\s*(\d{1,32}))?\s*([%％])?$')
      .firstMatch(value);
  if (match == null) return null;
  final denomStr = match.group(3);
  final percent = match.group(4);
  if (denomStr != null && percent != null) return null;
  final parts = match.group(2)!.split('.');
  final fracLen = parts.length > 1 ? parts[1].length : 0;
  final denom = denomStr == null ? BigInt.one : BigInt.parse(denomStr);
  if (denom == BigInt.zero) return null;
  final scale = denom * BigInt.from(10).pow(fracLen) * (percent != null ? BigInt.from(100) : BigInt.one);
  final rawDigits = parts.join();
  final numerator = BigInt.parse(rawDigits) * (match.group(1) == '-' ? BigInt.from(-1) : BigInt.one);
  return (numerator, scale);
}

bool? _parseTruthValue(String text) {
  final t = normalizeHalfWidth(text).trim();
  if (RegExp(r'^(?:正确|对|√|✓|true|是)$', caseSensitive: false).hasMatch(t)) return true;
  if (RegExp(r'^(?:错误|错|×|✗|false|否)$', caseSensitive: false).hasMatch(t)) return false;
  return null;
}

/// Returns `true` if [answer] is a concise objective numeric or boolean answer.
bool isObjectiveShortAnswer(String? answer) {
  if (answer == null || answer.trim().isEmpty) return false;
  return _parseExactRational(_stripNumericTerminalPunctuation(answer)) != null ||
      _parseTruthValue(_stripTerminalPunctuation(answer)) != null;
}

// ---------------------------------------------------------------------------
// Exam sprint planner (15 / 30 / 60 / 90-minute budgets)
// ---------------------------------------------------------------------------

/// Estimates first-pass working minutes for one question (excluding correction & variant retest reserve).
int estimateQuestionMinutes(EduParsedQuestion question) {
  final int base;
  if (question.options.isNotEmpty || isObjectiveShortAnswer(question.maskedAnswer)) {
    base = 2;
  } else {
    base = 3;
  }
  return base + (question.difficulty >= 3 ? 1 : 0);
}

/// Plans an exam sprint fitting strictly inside the first-pass budget:
/// - Reserves ~1/3 of [minutes] for correction & variant retest (`firstPassBudget = floor(minutes * 2 / 3)`).
/// - Prioritizes [assistedOrWrongIds] first (Tier 0), then fresh unpassed items (Tier 1).
/// - Skips already independently passed items ([passedIds], Tier 2) unless remaining budget permits.
/// - Within each tier, prioritizes proximity to [targetDifficulty], higher [EduParsedQuestion.points],
///   and original paper order.
List<EduParsedQuestion> planExamSprint({
  required List<EduParsedQuestion> questions,
  required int minutes,
  Set<String> assistedOrWrongIds = const {},
  Set<String> passedIds = const {},
  int? targetDifficulty,
}) {
  if (questions.isEmpty || minutes <= 0) return const [];

  final firstPassBudget = math.max(0, (minutes * 2) ~/ 3);
  if (firstPassBudget <= 0) return const [];

  final clampedTarget = targetDifficulty?.clamp(1, 3);

  ({int tier, int delta, double points, int index, int cost, EduParsedQuestion question}) scoreItem(
    int index,
    EduParsedQuestion q,
  ) {
    final int tier;
    if (assistedOrWrongIds.contains(q.id)) {
      tier = 0; // Highest priority: previously assisted or wrong.
    } else if (passedIds.contains(q.id)) {
      tier = 2; // Lowest priority: independently passed; only include if time permits.
    } else {
      tier = 1; // Fresh / unattempted.
    }
    final delta = clampedTarget == null ? 0 : (q.difficulty - clampedTarget).abs();
    final cost = estimateQuestionMinutes(q);
    return (tier: tier, delta: delta, points: q.points ?? 0.0, index: index, cost: cost, question: q);
  }

  final ranked = [for (var i = 0; i < questions.length; i++) scoreItem(i, questions[i])]
    ..sort((a, b) {
      final t = a.tier.compareTo(b.tier);
      if (t != 0) return t;
      final d = a.delta.compareTo(b.delta);
      if (d != 0) return d;
      final p = b.points.compareTo(a.points);
      if (p != 0) return p;
      return a.index.compareTo(b.index);
    });

  final selected = <EduParsedQuestion>[];
  var remainingBudget = firstPassBudget;

  // Pass 1: assisted/wrong (tier 0) and fresh unpassed items (tier 1).
  for (final item in ranked) {
    if (item.tier >= 2) break;
    if (item.tier == 1 && item.delta > 1 && selected.length >= 3) continue;
    if (item.cost > remainingBudget) continue;
    selected.add(item.question);
    remainingBudget -= item.cost;
    if (remainingBudget <= 0) break;
  }

  // Pass 2: only backfill already-passed items (tier 2) if time still permits.
  if (remainingBudget > 0) {
    for (final item in ranked) {
      if (item.tier < 2) continue;
      if (item.delta > 1 && selected.length >= 3) continue;
      if (item.cost > remainingBudget) continue;
      selected.add(item.question);
      remainingBudget -= item.cost;
      if (remainingBudget <= 0) break;
    }
  }

  return List.unmodifiable(selected);
}
