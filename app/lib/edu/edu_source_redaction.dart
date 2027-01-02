import 'edu_bookshelf_model.dart';
import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart';

extension EduSourceQuestion on EduParsedQuestion {
  bool get hasMaskedSolution =>
      (maskedAnswer?.trim().isNotEmpty ?? false) || (maskedExplanation?.trim().isNotEmpty ?? false);
}

final RegExp _kAnswerSectionHeaderRe = RegExp(
  r'^\s*(?:#{1,6}\s*)?(?:\*{1,2})?[【\[]?(?:参考答案(?:及解析)?|标准答案(?:及解析)?|正确答案|答案汇总|答案及解析|答案解析|参考解析|答案|answer\s*key|answers)(?:\*{1,2})?[】\]]?(?:\*{1,2})?\s*[:：]?\s*'
  r'(?:'
  r'$'
  r'|(?:\d{1,4}\s*[.．、)）:：]|[（(]\s*\d{1,4}\s*[）)]|第\s*\d{1,4}\s*题|\d{1,4}\s*[-—–~～至]\s*\d{1,4}|\d{1,4}\s*[A-H](?:\b|\s|$)|[一二三四五六七八九十]+[、.．]|(?:part|section)\s+[A-Za-z0-9一二三四五六七八九十]+|(?:单项|多项|单|多)?选择题|(?:填空|简答|论述|计算|判断|证明|解答)题|[A-H](?:\s*[,，、\s]\s*[A-H])+(?:\s*$|[\s,，、;；])|[A-H]{3,}(?:\s|$)).*$'
  r')',
  caseSensitive: false,
);
final RegExp _kInlineTrailingAnswerRe = RegExp(
  r'(?:[【\[](?:参考答案|正确答案|标准答案|答案解析|参考解析|答案|解析|详解)[】\]]\s*[:：]?|(?:参考答案|正确答案|标准答案|答案解析|参考解析|答案|解析|详解|\banswer|\bsolution|\bexplanation)\s*[:：])',
  caseSensitive: false,
);
final RegExp _kOptionStartLineRe = RegExp(r'^\s*(?:[（(][A-H][）)]|[A-H][.．、:：)）])\s*');
final RegExp _kNewQuestionStemRe = RegExp(
  r'^\s*(?:第\s*\d{1,4}\s*题|[（(]\d{1,4}[）)]|\d{1,4}[.．、)）:：])\s*(?![A-H](?:\s|$))(?:.*[?？]|.{6,})',
);
final RegExp _kExplicitQuestionStemRe = RegExp(
  r'^\s*(?:第\s*\d{1,4}\s*题|[（(]\d{1,4}[）)]|\d{1,4}[.．、)）:：])\s*(?![A-H](?:\s|$))'
  r'(?:.*[?？]|.*(?:_{2,}|[（(]\s*[）)])|(?:求|计算(?!机)|判断|请(?:问|说明|写出|证明|计算|分析|比较|解释|简述|列举|推导|求)|已知|试(?:述|求|说明|比较|证明)|写出|推导|简述|说明|证明|论述|解释|若|下列|比较|列举|如何|为什么|什么是|what |how |which |explain |prove |find |calculate |describe |compare |solve ).*)',
  caseSensitive: false,
);
final RegExp _kTopLevelHeadingRe = RegExp(
  r'^\s*(?:#{1,6}\s+|第[零一二三四五六七八九十百\d]+[章节单元篇]|(?:chapter|unit|section)\s+\d)',
  caseSensitive: false,
);
final RegExp _kInlineAnswerContinuationRe = RegExp(
  r'^\s*(?:'
  r'(?:[（(]\s*\d{1,4}\s*[）)]|第\s*\d{1,4}\s*题|\d{1,4}\s*[-—–~～至]\s*\d{1,4}|\d{1,4}\s*[.．、)）:：])(?!.*[?？])'
  r'|(?:第[一二三四五六七八九十\d]+步|步骤\s*\d+|解法[一二三四五六七八九十\d]+|因此|所以|综上|故|由此|代入|化简|整理|移项|同理|由题意)'
  r'|(?:step\s*\d+|therefore|thus|hence)\b'
  r')',
  caseSensitive: false,
);
final RegExp _kPageNumberLabelRe = RegExp(r'(?:^P\.|^第\s*|^page\s*)(\d+)', caseSensitive: false);

int? _extractPageNumberFromLabel(String label) {
  final m = _kPageNumberLabelRe.firstMatch(label.trim());
  return m == null ? null : int.tryParse(m.group(1)!);
}

String _sanitizeQuestionPrompt(EduParsedQuestion question) {
  final rawPrompt = question.buildStudentPrompt();
  final rawStem = question.studentStem;
  final cleanStem = stripParenthesizedInlineAnswers(rawStem, allowBare: true);
  if (rawPrompt.length <= rawStem.length) return cleanStem;
  final cleanOptions = stripParenthesizedInlineAnswers(rawPrompt.substring(rawStem.length), allowBare: false);
  return '$cleanStem$cleanOptions';
}

({List<({EduSourcePageRecord page, String body})> safePages, List<String> redactedLines}) _redactPagesLineByLine(
  List<EduSourcePageRecord> pages,
) {
  final safePages = <({EduSourcePageRecord page, String body})>[];
  final redactedLines = <String>[];
  var inAnswerSection = false;
  var carryInlineAnswerAcrossPage = false;

  for (final page in pages) {
    final keptLines = <String>[];
    var inInlineAnswerBlock = false;
    var pendingPageBoundaryCheck = carryInlineAnswerAcrossPage;
    final lines = page.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    for (final rawLine in lines) {
      final norm = normalizeHalfWidth(rawLine);
      final trimmed = norm.trim();

      if (trimmed.isEmpty) {
        if (!inAnswerSection && !inInlineAnswerBlock && keptLines.isNotEmpty && keptLines.last.isNotEmpty) {
          keptLines.add('');
        }
        continue;
      }

      if (pendingPageBoundaryCheck) {
        pendingPageBoundaryCheck = false;
        if (!inAnswerSection &&
            !_kOptionStartLineRe.hasMatch(trimmed) &&
            !_kExplicitQuestionStemRe.hasMatch(trimmed) &&
            !_kTopLevelHeadingRe.hasMatch(trimmed) &&
            (_kInlineAnswerContinuationRe.hasMatch(trimmed) || isStandaloneAnswerLine(trimmed))) {
          inInlineAnswerBlock = true;
        }
      }

      if (_kAnswerSectionHeaderRe.hasMatch(trimmed)) {
        inAnswerSection = true;
        inInlineAnswerBlock = false;
        redactedLines.add(trimmed);
        continue;
      }

      if (inAnswerSection) {
        if (_kNewQuestionStemRe.hasMatch(trimmed) && (trimmed.contains('？') || trimmed.contains('?'))) {
          inAnswerSection = false;
        } else {
          redactedLines.add(rawLine.trim());
          continue;
        }
      }

      if (isStandaloneAnswerLine(trimmed)) {
        // A page beginning directly with an answer block has no student stem
        // preceding it, so subsequent continuation pages belong to the key too.
        if (keptLines.isEmpty) {
          inAnswerSection = true;
          inInlineAnswerBlock = false;
        } else {
          inInlineAnswerBlock = true;
        }
        redactedLines.add(rawLine.trim());
        continue;
      }

      if (inInlineAnswerBlock) {
        if (_kOptionStartLineRe.hasMatch(trimmed) ||
            _kExplicitQuestionStemRe.hasMatch(trimmed) ||
            _kTopLevelHeadingRe.hasMatch(trimmed)) {
          inInlineAnswerBlock = false;
        } else {
          redactedLines.add(rawLine.trim());
          continue;
        }
      }

      final extractedInline = <String>[];
      final line = stripParenthesizedInlineAnswers(
        rawLine,
        allowBare: !_kOptionStartLineRe.hasMatch(trimmed),
        extracted: extractedInline,
      );
      for (final captured in extractedInline) {
        final clean = captured.trim();
        if (clean.isNotEmpty) {
          redactedLines.add('参考答案：$clean');
        }
      }

      final trailing = _kInlineTrailingAnswerRe.firstMatch(line);
      if (trailing != null) {
        final head = line.substring(0, trailing.start).trimRight();
        final tail = line.substring(trailing.start).trim();
        if (tail.isNotEmpty) redactedLines.add(tail);
        if (head.trim().isNotEmpty) {
          keptLines.add(head);
        }
        continue;
      }

      if (line.trim().isNotEmpty) {
        keptLines.add(line);
      }
    }

    carryInlineAnswerAcrossPage = inInlineAnswerBlock;

    while (keptLines.isNotEmpty && keptLines.last.isEmpty) {
      keptLines.removeLast();
    }
    if (keptLines.isNotEmpty) {
      safePages.add((page: page, body: keptLines.join('\n')));
    }
  }

  return (safePages: safePages, redactedLines: redactedLines);
}

/// Mapped answers stay on their original questions. Only a key that could
/// not be split needs a single masked field. The board receives safePageText.
({String safePageText, String? maskedAnswer}) redactMaterialPages(
  List<EduSourcePageRecord> pages,
  List<EduParsedQuestion> parsedQuestions, {
  void Function(String label, String text)? onSafePage,
}) {
  if (parsedQuestions.any((q) => q.hasMaskedSolution)) {
    final questionLabels = <String>{};
    final questionPageNumbers = <int>{};
    final prompts = <String>[];
    for (final q in parsedQuestions) {
      final text = '第 ${q.numberLabel} 题 · ${q.pageLabel}\n${_sanitizeQuestionPrompt(q)}';
      prompts.add(text);
      questionLabels.add(q.pageLabel);
      final parsedNum = _extractPageNumberFromLabel(q.pageLabel);
      if (parsedNum != null) questionPageNumbers.add(parsedNum);
    }
    if (onSafePage != null) {
      if (pages.length > 1 && !pages.any((p) => containsAnswerTable(p.text))) {
        final lecturePages = _redactPagesLineByLine(pages).safePages;
        for (final entry in lecturePages) {
          final covered =
              questionLabels.contains(entry.page.displayLabel) ||
              questionPageNumbers.contains(entry.page.pageNumber) ||
              questionLabels.any((label) => entry.page.text.contains(label));
          if (!covered) {
            onSafePage(entry.page.displayLabel, entry.body);
          }
        }
      }
      for (var i = 0; i < parsedQuestions.length; i++) {
        onSafePage(parsedQuestions[i].pageLabel, prompts[i]);
      }
    }
    return (safePageText: prompts.join('\n\n'), maskedAnswer: null);
  }
  if (pages.any((p) => containsAnswerTable(p.text))) {
    return (safePageText: '（含参考答案的表格已遮挡）', maskedAnswer: pages.map((p) => p.text).join('\n'));
  }

  final (:safePages, :redactedLines) = _redactPagesLineByLine(pages);
  final safePageChunks = <String>[];
  for (final entry in safePages) {
    onSafePage?.call(entry.page.displayLabel, entry.body);
    safePageChunks.add(pages.length == 1 ? entry.body : '── ${entry.page.displayLabel} ──\n${entry.body}');
  }

  final maskedAnswer = redactedLines.isEmpty ? null : redactedLines.join('\n');

  final safePageText = safePageChunks.isNotEmpty
      ? safePageChunks.join('\n\n')
      : (maskedAnswer != null ? '（本页为原卷参考答案，已自动遮挡；如需核对请点击下方「查看原卷参考答案」）' : '');

  return (safePageText: safePageText, maskedAnswer: maskedAnswer);
}
