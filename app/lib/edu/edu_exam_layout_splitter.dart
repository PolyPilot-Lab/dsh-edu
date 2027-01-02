// Pure-Dart layout-aware exam splitter companion module for DSH-EDU.
// Mirrors `runtime/edu-opt/split-exam.mjs` (2-column gutter reading order,
// multi-paper-per-file bundle splitting preserving each paper's answer key,
// punctuation-adjacent inline spoiler stripping, and non-truncating single-question
// solution block stripping).
// Kept outside lib/ui/ with zero Flutter UI imports to obey architecture boundaries.

import 'dart:math' as math;

const String kEduHiddenInlineAnswerPlaceholder = '[参考答案已按防剧透规则隐藏]';

final RegExp _answerSectionLineRe = RegExp(
  r'^\s*(?:[#*【\[]*\s*(?:(?:[一二三四五六七八九十]+[、.．]\s*)?(?:[\u4e00-\u9fa5A-Za-z0-9（）()\-—–\s]{0,24})?(?:参考答案(?:及评分标准|与解析|及解析)?|标准答案(?:及评分标准|与解析|及解析)?|试题答案(?:及评分标准|与解析)?|答案(?:与|及|和)(?:解析|详解|评分标准?)|参考解答|评分标准)|(?:Official\s+)?(?:Answer\s*Key|Answers|Solutions|Solution\s*Key|Marking\s*Scheme))\s*[:：]?\s*[\]】*]*)\s*$',
  caseSensitive: false,
);

final RegExp _inlineBlockStartRe = RegExp(
  r'^\s*(?:(?:【|\[)\s*(?:参考答案|标准答案|答案|解析|详解|解答|解|Ans(?:wer)?|Solution)\s*(?:】|\])\s*[:：]?|(?:参考答案|标准答案|答案|解析|详解|参考解答|解答|解|Ans(?:wer)?|Solution)\s*[:：]|(?:Solution|解答|解析)\s*$)',
  caseSensitive: false,
);

final RegExp _trailingInlineAnswerRe = RegExp(
  r'(?:(?<=[。！？；，、.?!;,）)\]}…—–_])\s*|\s+|(?=[【\[]))(?:(?:【|\[)\s*(?:参考答案|标准答案|答案|解析|详解|解答|解|Ans(?:wer)?|Solution)\s*(?:】|\])\s*[:：]?|(?:参考答案|标准答案|答案|解析|详解|参考解答|解答|解|Ans(?:wer)?|Solution)\s*[:：]).*$',
  caseSensitive: false,
);

final RegExp _sectionHeadRe = RegExp(
  r'^\s*(?:[一二三四五六七八九十]{1,3}\s*[、.．]\s*\S.*|(?:Part|Section)\s+(?:[IVX]+|\d+|[A-Z])(?:\b|[\s.:：-]).*)$',
  caseSensitive: false,
);

final RegExp _qHeadRe = RegExp(
  r'^\s*(?:第\s*(\d{1,3})\s*题\s*[:：.、]?|[Qq]\s*(\d{1,3})\s*[.、:：)]|(\d{1,3})\s*[.、．])\s*(.*)$',
);

final RegExp _optionPrefixRe = RegExp(r'^\s*[A-DＡ-Ｄ]\s*[.．、)）]');

final RegExp _paperYearRe = RegExp(
  r'(?<!\d)(?:19|20)\d{2}(?:\s*[-—–~/]\s*(?:(?:19|20)?\d{2}))?(?!\d)',
);

final RegExp _paperTitleKeywordRe = RegExp(
  r'(?:试卷|试题|真题|期末(?:考试|测试|考查)?|期中(?:考试|测试)?|模拟(?:卷|试题|考试)?|统考|联考|A\s*卷|B\s*卷|卷\s*[（(]?[A-Da-d一二三][)）]?$|\b(?:final|midterm|exam(?:ination)?|past\s*paper|test\s*paper)\b)',
  caseSensitive: false,
);

final RegExp _paperVariantTitleRe = RegExp(
  r'(?:(?:模拟|真题|期末|期中|测试)?[试]?卷\s*[（(]?\s*(?:[A-Da-d]|[一二三四五六七八九十]|\d{1,2})\s*[)）]?|\b(?:Exam|Paper|Test)\s+(?:[A-D]|\d{1,2})\b)',
  caseSensitive: false,
);

final RegExp _paperAnswerTitleRe = RegExp(
  r'(?:参考答案|标准答案|试题答案|答案(?:与|及|和)?(?:解析|详解|评分)|参考解答|评分标准|answer\s*key|answers\b|solutions\b|solution\s*key|marking\s*scheme)',
  caseSensitive: false,
);

final RegExp _pageNumberStripRe = RegExp(
  r'第\s*\d+\s*页(?:\s*(?:[/／]|共)\s*\d+\s*页)?|\bPage\s+\d+(?:\s+of\s+\d+)?\b',
  caseSensitive: false,
);

final RegExp _titleKeyNoiseRe = RegExp(r'[\s,，、·•\-—–:：]+');
final RegExp _colonEndRe = RegExp(r'[:：]\s*$');
final RegExp _bareStepRe = RegExp(r'^\d+\s*[.、．](?!\s*[（(]\s*\d+\s*分)');
final RegExp _numericResultRe = RegExp(
  r'^\d+\s*[.、．]\s*[a-z]\w*\s*[=＝]\s*[+−-]?\d+(?:\.\d+)?[.。]?$',
  caseSensitive: false,
);
const _operand = r'[(（]*[+−-]?\d+(?:\.\d+)?[)）]*';
final RegExp _calculationStemRe = RegExp(
  r'^(?:(?:compute|calculate|evaluate)\b|(?:请)?(?:计算|求值))[:：]?\s*'
  '$_operand'
  r'(?:\s*[+−*/×÷^-]\s*'
  '$_operand'
  r')+[.。]?$',
  caseSensitive: false,
);
final RegExp _questionEndRe = RegExp(r'[?？]$');
final RegExp _trailingSolutionRe = RegExp(r'^(?:[【\[]\s*)?(?:Solution|参考解答|解答|解析|详解|解)', caseSensitive: false);

/// A positioned text line extracted from a page (normalized `0..1` or page-point coordinates).
final class EduPositionedLine {
  const EduPositionedLine({
    required this.x,
    required this.y,
    required this.width,
    this.height = 0,
    required this.text,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final String text;

  double get right => x + width;
}

/// Output of [reorderTwoColumnPageLines].
final class EduColumnLayoutResult {
  const EduColumnLayoutResult({
    required this.isTwoColumn,
    this.seam,
    this.gutterWidth = 0,
    this.headerCount = 0,
    this.leftCount = 0,
    this.rightCount = 0,
    this.footerCount = 0,
    required this.lines,
    required this.text,
  });

  final bool isTwoColumn;
  final double? seam;
  final double gutterWidth;
  final int headerCount;
  final int leftCount;
  final int rightCount;
  final int footerCount;
  final List<EduPositionedLine> lines;
  final String text;
}

/// One captured inline answer/solution block stripped out of a student-facing stem.
final class EduExtractedInlineAnswer {
  const EduExtractedInlineAnswer({
    required this.lineIndex,
    required this.text,
    this.sheet = 1,
    this.questionNumber,
  });

  /// One-based sheet in the source document where the answer starts.
  final int sheet;
  final int? questionNumber;
  final int lineIndex;
  final String text;
}

/// Output of [stripInlineAnswerSpoilers] and [stripSingleQuestionSolutionBlock].
final class EduInlineSpoilerStripResult {
  const EduInlineSpoilerStripResult({
    required this.cleanText,
    required this.strippedAnswerSection,
    required this.strippedInlineCount,
    this.extractedInlineAnswers = const [],
    this.extractedAnswerSection = '',
  });

  final String cleanText;
  final bool strippedAnswerSection;
  final int strippedInlineCount;
  final List<EduExtractedInlineAnswer> extractedInlineAnswers;
  final String extractedAnswerSection;
}

/// One independent exam paper sliced out of a multi-paper PDF bundle, with its
/// own separated answer key preserved for offline grading.
final class EduSplitPaperSlice {
  const EduSplitPaperSlice({
    required this.paperId,
    required this.title,
    required this.startSheet,
    required this.endSheet,
    required this.questionPages,
    required this.answerPages,
    this.extractedInlineAnswers = const [],
    this.answerKeyText,
  });

  final String paperId;
  final String title;
  final int startSheet;
  final int endSheet;
  final List<String> questionPages;
  final List<String> answerPages;
  final List<EduExtractedInlineAnswer> extractedInlineAnswers;
  final String? answerKeyText;

  bool get hasAnswerKey => answerKeyText != null && answerKeyText!.isNotEmpty;
}

/// Output of [splitMultiPaperDocument].
final class EduMultiPaperSplitResult {
  const EduMultiPaperSplitResult({
    required this.bundleId,
    required this.isMultiPaper,
    required this.papers,
  });

  final String bundleId;
  final bool isMultiPaper;
  final List<EduSplitPaperSlice> papers;

  int get paperCount => papers.length;
}

/// Returns true for standalone end-of-paper answer-section headers (`参考答案`,
/// `Answer Key`, `Solutions`), and false for singular mid-paper `Solution:` / `解答：`.
bool isEduAnswerSectionDividerLine(String line) {
  final t = line.trim();
  if (t.isEmpty || t.length > 48) return false;
  return _answerSectionLineRe.hasMatch(t);
}

int? _parseTopLevelQuestionNum(String line) {
  final m = _qHeadRe.firstMatch(line.trim());
  if (m == null) return null;
  final raw = m.group(1) ?? m.group(2) ?? m.group(3);
  if (raw == null) return null;
  final num = int.tryParse(raw);
  if (num == null || num < 1 || num > 200) return null;
  return num;
}

bool _isContinuationSolutionBlock(List<String> lines, int idx, int lastQuestionNum) {
  if (lastQuestionNum <= 0) return false;
  final trimmed = lines[idx].trim();
  // Only ambiguous inline labels like `参考解答：` can resume the exam, never `Answer Key:`.
  if (!_colonEndRe.hasMatch(trimmed) || !_inlineBlockStartRe.hasMatch(trimmed)) return false;
  for (var j = idx + 1; j < lines.length; j++) {
    final nextTrim = lines[j].trim();
    if (nextTrim.isEmpty) continue;
    if (_sectionHeadRe.hasMatch(nextTrim)) return false;
    final nextNum = _parseTopLevelQuestionNum(nextTrim);
    if (nextNum != null) return nextNum > lastQuestionNum;
  }
  return false;
}

// A solution can span sheets, but never papers.
class _SpoilerState {
  int lastQuestionNum = 0;
  int step = 0;
  int startSheet = 1;
  int startLine = 0;
  final lines = <String>[];
  final answers = <EduExtractedInlineAnswer>[];

  void start(int sheet, int lineIndex, String text) {
    startSheet = sheet;
    startLine = lineIndex;
    step = 0;
    lines.add(text);
  }

  void flush() {
    if (lines.isEmpty) return;
    answers.add(
      EduExtractedInlineAnswer(
        sheet: startSheet,
        questionNumber: lastQuestionNum == 0 ? null : lastQuestionNum,
        lineIndex: startLine,
        text: lines.join('\n'),
      ),
    );
    lines.clear();
  }
}

EduInlineSpoilerStripResult _stripSpoilersInternal(
  String text, {
  required bool truncateAnswerSection,
  _SpoilerState? paper,
  int sheet = 1,
}) {
  final state = paper ?? _SpoilerState();
  final lines = text.split(RegExp(r'\r?\n'));
  final out = <String>[];
  var strippedAnswerSection = false;
  var extractedAnswerSection = '';
  var strippedInlineCount = 0;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();

    if (truncateAnswerSection &&
        isEduAnswerSectionDividerLine(trimmed) &&
        !_isContinuationSolutionBlock(lines, i, state.lastQuestionNum)) {
      state.flush();
      strippedAnswerSection = true;
      extractedAnswerSection = lines.sublist(i).join('\n').trim();
      break;
    }

    // A restarted list of bare steps can outgrow Q1. Repeated numbering,
    // explicit question prefixes and points labels can resume the exam.
    final section = _sectionHeadRe.hasMatch(trimmed);
    final num = _parseTopLevelQuestionNum(trimmed);
    final trailing = _trailingInlineAnswerRe.firstMatch(line);
    if (state.lines.isNotEmpty) {
      // A stem with its own answer starts a question; `2. Answer: 42` alone may still be a step.
      final answeredStem =
          trailing != null && _qHeadRe.firstMatch(line.substring(0, trailing.start))?.group(4)?.isNotEmpty == true;
      final step = num != null && _bareStepRe.hasMatch(trimmed) && !_questionEndRe.hasMatch(trimmed) && !answeredStem;
      final continuesSteps = step && state.step > 0 && num == state.step + 1;
      // A calculation can itself be a step. Require a finished result followed by
      // a fresh, unevaluated prompt; ambiguous bare list entries remain hidden.
      final newCalculation =
          continuesSteps &&
          num == state.lastQuestionNum + 1 &&
          _numericResultRe.hasMatch(state.lines.last) &&
          _calculationStemRe.hasMatch(_qHeadRe.firstMatch(trimmed)!.group(4)!);
      if (!section && (num == null || num <= state.lastQuestionNum || (continuesSteps && !newCalculation))) {
        if (step) state.step = num;
        if (trimmed.isNotEmpty) state.lines.add(trimmed);
        continue;
      }
      state.flush();
    }

    if (_inlineBlockStartRe.hasMatch(trimmed)) {
      strippedInlineCount++;
      state.start(sheet, i, trimmed);
      out.add(kEduHiddenInlineAnswerPlaceholder);
      continue;
    }

    if (section) {
      state.lastQuestionNum = 0;
    } else if (num != null && num > state.lastQuestionNum) {
      state.lastQuestionNum = num;
    }

    if (trailing != null) {
      strippedInlineCount++;
      final captured = trailing.group(0)!.trim();
      state.start(sheet, i, captured);
      if (!_colonEndRe.hasMatch(captured) && !_trailingSolutionRe.hasMatch(captured)) state.flush();
      final prefix = line.substring(0, trailing.start).trimRight();
      out.add('$prefix $kEduHiddenInlineAnswerPlaceholder'.trimLeft());
      continue;
    }

    out.add(line);
  }
  if (paper == null) state.flush();

  return EduInlineSpoilerStripResult(
    cleanText: out.join('\n').trim(),
    strippedAnswerSection: strippedAnswerSection,
    strippedInlineCount: strippedInlineCount,
    extractedInlineAnswers: paper == null ? List.unmodifiable(state.answers) : const [],
    extractedAnswerSection: extractedAnswerSection,
  );
}

/// Strips standalone end-of-paper answer sections AND inline / punctuation-adjacent
/// trailing spoilers (`...。答案：1`, `...？解：x=2`, `）参考答案：B`) while preserving
/// subsequent questions after mid-paper `Solution:` / `解答：` blocks.
EduInlineSpoilerStripResult stripInlineAnswerSpoilers(String text) =>
    _stripSpoilersInternal(text, truncateAnswerSection: true);

/// Strips only inline single-question solution blocks (`Solution:`, `解答：`, `解析：`,
/// `参考解答：`, trailing inline answers) without truncating later numbered questions.
EduInlineSpoilerStripResult stripSingleQuestionSolutionBlock(String text) =>
    _stripSpoilersInternal(text, truncateAnswerSection: false);

class _NormLine {
  const _NormLine({
    required this.raw,
    required this.idx,
    required this.nx,
    required this.nRight,
    required this.y,
    required this.height,
    required this.text,
  });

  final EduPositionedLine raw;
  final int idx;
  final double nx;
  final double nRight;
  final double y;
  final double height;
  final String text;
}

class _SeamCandidate {
  const _SeamCandidate({
    required this.seam,
    required this.gutterWidth,
    required this.centerDist,
    required this.header,
    required this.left,
    required this.right,
    required this.footer,
    required this.interiorSpanning,
  });

  final double seam;
  final double gutterWidth;
  final double centerDist;
  final List<_NormLine> header;
  final List<_NormLine> left;
  final List<_NormLine> right;
  final List<_NormLine> footer;
  final List<_NormLine> interiorSpanning;
}

List<_NormLine> _sortReadingLines(List<_NormLine> items, double rowTol) {
  final copy = List<_NormLine>.of(items);
  copy.sort((a, b) {
    final tol = math.max(rowTol, math.min(a.height, b.height) * 0.5);
    if ((a.y - b.y).abs() <= tol) {
      final byX = a.raw.x.compareTo(b.raw.x);
      return byX != 0 ? byX : a.idx.compareTo(b.idx);
    }
    final byY = a.y.compareTo(b.y);
    if (byY != 0) return byY;
    final byX = a.raw.x.compareTo(b.raw.x);
    return byX != 0 ? byX : a.idx.compareTo(b.idx);
  });
  return copy;
}

bool _isColumnHeaderLine(String text) => _qHeadRe.hasMatch(text) || _sectionHeadRe.hasMatch(text);

double _round4(double v) => (v * 10000).round() / 10000;

/// Gutter-based 2-column reading order:
/// full-width header -> left column top-to-bottom -> right column top-to-bottom -> full-width footer.
/// Falls back gracefully on single-column pages and 2-column MCQ option grids.
EduColumnLayoutResult reorderTwoColumnPageLines(
  List<EduPositionedLine> lines, {
  double pageWidth = 1.0,
}) {
  final valid = <(int idx, EduPositionedLine raw, String text)>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final text = line.text.trim();
    if (text.isEmpty) continue;
    if (!line.x.isFinite || !line.y.isFinite || !line.width.isFinite || line.width < 0) continue;
    valid.add((i, line, text));
  }
  if (valid.isEmpty) {
    return const EduColumnLayoutResult(isTwoColumn: false, lines: [], text: '');
  }

  var maxRight = 0.0;
  var maxY = 0.0;
  final positiveHeights = <double>[];
  for (final item in valid) {
    if (item.$2.right > maxRight) maxRight = item.$2.right;
    if (item.$2.y > maxY) maxY = item.$2.y;
    if (item.$2.height.isFinite && item.$2.height > 0) positiveHeights.add(item.$2.height);
  }
  final explicitWidth = pageWidth.isFinite && pageWidth > 0 ? pageWidth : 1.0;
  final effectiveWidth = explicitWidth == 1.0 && maxRight > 1.05 ? maxRight : explicitWidth;
  final avgHeight = positiveHeights.isNotEmpty
      ? positiveHeights.reduce((a, b) => a + b) / positiveHeights.length
      : (maxY > 1.5 ? 8.0 : 0.012);
  final rowTol = avgHeight * 0.45;

  final normalized = [
    for (final item in valid)
      _NormLine(
        raw: item.$2,
        idx: item.$1,
        nx: item.$2.x / effectiveWidth,
        nRight: item.$2.right / effectiveWidth,
        y: item.$2.y,
        height: item.$2.height.isFinite && item.$2.height > 0 ? item.$2.height : 0.0,
        text: item.$3,
      ),
  ];

  _SeamCandidate? best;
  if (normalized.length >= 2) {
    final minNeededPerSide = normalized.length < 10 ? 1 : 2;
    const seamTol = 0.008;

    for (var bin = 28; bin <= 72; bin++) {
      final seam = bin / 100.0;
      final left = <_NormLine>[];
      final right = <_NormLine>[];
      final spanning = <_NormLine>[];

      for (final item in normalized) {
        if (item.nRight <= seam + seamTol) {
          left.add(item);
        } else if (item.nx >= seam - seamTol) {
          right.add(item);
        } else {
          spanning.add(item);
        }
      }

      if (left.length < minNeededPerSide || right.length < minNeededPerSide) continue;
      if (spanning.length > math.max(2, (normalized.length * 0.35).floor())) continue;

      final leftMaxRight = left.map((l) => l.nRight).reduce(math.max);
      final rightMinX = right.map((l) => l.nx).reduce(math.min);
      final gutterWidth = rightMinX - leftMaxRight;
      if (gutterWidth < 0.02) continue;

      final leftMinY = left.map((l) => l.y).reduce(math.min);
      final leftMaxY = left.map((l) => l.y).reduce(math.max);
      final rightMinY = right.map((l) => l.y).reduce(math.min);
      final rightMaxY = right.map((l) => l.y).reduce(math.max);
      if (math.min(leftMaxY, rightMaxY) < math.max(leftMinY, rightMinY) - avgHeight * 2) continue;

      final colMinY = math.min(leftMinY, rightMinY);
      final colMaxY = math.max(leftMaxY, rightMaxY);

      final header = <_NormLine>[];
      final footer = <_NormLine>[];
      final interiorSpanning = <_NormLine>[];
      for (final s in spanning) {
        if (s.y < colMinY - rowTol) {
          header.add(s);
        } else if (s.y > colMaxY + rowTol) {
          footer.add(s);
        } else {
          interiorSpanning.add(s);
        }
      }

      final colTotal = left.length + right.length;
      if (interiorSpanning.length > (colTotal * 0.08).floor()) continue;

      final rightHeads = right.where((l) => _isColumnHeaderLine(l.text)).length;
      final rightOptions = right.where((l) => _optionPrefixRe.hasMatch(l.text)).length;
      if (normalized.length < 10 && rightHeads == 0) continue;
      if (rightHeads == 0 && rightOptions >= right.length * 0.4) continue;

      final centerDist = (seam - 0.5).abs();
      final isBetter = best == null ||
          interiorSpanning.length < best.interiorSpanning.length ||
          (interiorSpanning.length == best.interiorSpanning.length &&
              (gutterWidth > best.gutterWidth + 0.005 ||
                  ((gutterWidth - best.gutterWidth).abs() <= 0.005 && centerDist < best.centerDist)));

      if (isBetter) {
        best = _SeamCandidate(
          seam: seam,
          gutterWidth: gutterWidth,
          centerDist: centerDist,
          header: header,
          left: left,
          right: right,
          footer: footer,
          interiorSpanning: interiorSpanning,
        );
      }
    }
  }

  if (best == null) {
    final single = _sortReadingLines(normalized, rowTol);
    return EduColumnLayoutResult(
      isTwoColumn: false,
      leftCount: single.length,
      lines: List.unmodifiable([for (final l in single) l.raw]),
      text: single.map((l) => l.text).join('\n'),
    );
  }

  final headerSorted = _sortReadingLines(best.header, rowTol);
  final leftSorted = _sortReadingLines([...best.left, ...best.interiorSpanning], rowTol);
  final rightSorted = _sortReadingLines(best.right, rowTol);
  final footerSorted = _sortReadingLines(best.footer, rowTol);
  final ordered = [...headerSorted, ...leftSorted, ...rightSorted, ...footerSorted];

  return EduColumnLayoutResult(
    isTwoColumn: true,
    seam: _round4(best.seam),
    gutterWidth: _round4(best.gutterWidth),
    headerCount: headerSorted.length,
    leftCount: leftSorted.length,
    rightCount: rightSorted.length,
    footerCount: footerSorted.length,
    lines: List.unmodifiable([for (final l in ordered) l.raw]),
    text: ordered.map((l) => l.text).join('\n'),
  );
}

String _normalizePaperTitleKey(String line) =>
    line.replaceAll(_pageNumberStripRe, '').replaceAll(_titleKeyNoiseRe, '').toLowerCase();

({String title, String key})? _detectPaperTitleLine(String pageText) {
  final lines = pageText.split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).take(4);
  for (final line in lines) {
    if (line.length < 4 || line.length > 72) continue;
    if (_qHeadRe.hasMatch(line) || _sectionHeadRe.hasMatch(line)) continue;
    if (isEduAnswerSectionDividerLine(line) || _paperAnswerTitleRe.hasMatch(line)) continue;
    final hasYearAndTitle = _paperYearRe.hasMatch(line) && _paperTitleKeywordRe.hasMatch(line);
    final hasVariantTitle = _paperVariantTitleRe.hasMatch(line) && _paperTitleKeywordRe.hasMatch(line);
    if (hasYearAndTitle || hasVariantTitle) {
      return (title: line, key: _normalizePaperTitleKey(line));
    }
  }
  return null;
}

int _countQuestionStarts(String pageText) {
  var count = 0;
  for (final raw in pageText.split(RegExp(r'\r?\n'))) {
    final t = raw.trim();
    if (_qHeadRe.hasMatch(t) || _sectionHeadRe.hasMatch(t)) count++;
  }
  return count;
}

class _PaperBucket {
  _PaperBucket({required this.startSheet}) : endSheet = startSheet;

  String? title;
  String? titleKey;
  final int startSheet;
  int endSheet;
  bool inAnswerSection = false;
  int seenQuestions = 0;
  final spoilers = _SpoilerState();
  final List<String> questionPages = <String>[];
  final List<String> answerPages = <String>[];
}

/// Splits a multi-year / multi-paper document into independent papers while
/// preserving each paper's own separated answer key without truncating Paper 2+
/// at Paper 1's answer section.
EduMultiPaperSplitResult splitMultiPaperDocument(
  List<String> pages, {
  String bundleId = 'exam',
}) {
  if (pages.isEmpty) {
    return EduMultiPaperSplitResult(bundleId: bundleId, isMultiPaper: false, papers: const []);
  }

  final buckets = <_PaperBucket>[];
  var current = _PaperBucket(startSheet: 1);

  for (var i = 0; i < pages.length; i++) {
    final sheet = i + 1;
    final pageText = pages[i];
    final detected = _detectPaperTitleLine(pageText);

    if (detected != null) {
      final isDistinctNewPaper = (current.titleKey != null &&
              detected.key != current.titleKey &&
              (current.inAnswerSection || current.seenQuestions >= 1)) ||
          (current.titleKey == null && (current.inAnswerSection || current.seenQuestions >= 2));
      final isNewAfterAnswers = current.inAnswerSection && detected.key != current.titleKey;

      if (isDistinctNewPaper || isNewAfterAnswers) {
        buckets.add(current);
        current = _PaperBucket(startSheet: sheet)
          ..title = detected.title
          ..titleKey = detected.key;
      } else if (current.title == null) {
        current.title = detected.title;
        current.titleKey = detected.key;
      }
    }

    current.endSheet = sheet;

    if (current.inAnswerSection) {
      current.answerPages.add(pageText);
      continue;
    }

    final stripped = _stripSpoilersInternal(
      pageText,
      truncateAnswerSection: true,
      paper: current.spoilers,
      sheet: sheet,
    );
    if (!stripped.strippedAnswerSection || stripped.cleanText.isNotEmpty) {
      current.questionPages.add(stripped.cleanText);
      current.seenQuestions += _countQuestionStarts(stripped.cleanText);
    }
    if (stripped.strippedAnswerSection) {
      current.inAnswerSection = true;
      if (stripped.extractedAnswerSection.isNotEmpty) {
        current.answerPages.add(stripped.extractedAnswerSection);
      }
    }
  }
  buckets.add(current);

  final papers = <EduSplitPaperSlice>[];
  for (var i = 0; i < buckets.length; i++) {
    final b = buckets[i];
    b.spoilers.flush();
    final paperId = buckets.length > 1 ? '$bundleId-p${i + 1}' : bundleId;
    final answerKey = b.answerPages.map((p) => p.trim()).where((p) => p.isNotEmpty).join('\n\n');
    papers.add(
      EduSplitPaperSlice(
        paperId: paperId,
        title: b.title ?? paperId,
        startSheet: b.startSheet,
        endSheet: b.endSheet,
        questionPages: List.unmodifiable(b.questionPages),
        extractedInlineAnswers: List.unmodifiable(b.spoilers.answers),
        answerPages: List.unmodifiable(b.answerPages),
        answerKeyText: answerKey.isEmpty ? null : answerKey,
      ),
    );
  }

  return EduMultiPaperSplitResult(
    bundleId: bundleId,
    isMultiPaper: papers.length > 1,
    papers: List.unmodifiable(papers),
  );
}
