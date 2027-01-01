import 'edu_bookshelf_model.dart';
import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart';
import 'edu_workspace_bridge.dart';

Iterable<String> revealedQuestionKeys(String subject, List<EduParsedQuestion> questions) {
  final withAnswers = questions.where((q) => q.maskedAnswer != null || q.maskedExplanation != null);
  // When only the raw answer block is available, the reveal covers the paper.
  return (withAnswers.isEmpty ? questions : withAnswers).map(
    (q) => eduLedgerKeyForQuestion(subject: subject, question: q),
  );
}

final RegExp _kAnswerSectionHeaderRe = RegExp(
  r'^\s*(?:#{1,6}\s*)?[【\[]?(?:参考答案(?:及解析)?|标准答案|答案汇总|答案及解析|answer\s*key|answers)[】\]]?\s*[:：]?\s*$',
  caseSensitive: false,
);
final RegExp _kStandaloneAnswerOrExplRe = RegExp(
  r'^\s*(?:#{1,6}\s*)?(?:[【\[]?(?:参考答案|正确答案|标准答案|答案汇总|答案及解析|答案解析|参考解析|答案|解析|详解|解答|解题思路|answer\s*key|answers?|solution|explanation)[】\]]?\s*[:：]?|答\s*[:：]|解\s*[:：])',
  caseSensitive: false,
);
final RegExp _kInlineParenthesizedAnswerRe = RegExp(
  r'[（(]\s*(?:参考答案|正确答案|标准答案|答案|答|\banswer|\bans)\s*[:：]\s*([^）)]+?)\s*[）)]',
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

/// Separates answer/explanation text out of raw material pages into
/// the hidden field. The visible text is also used for sending to the board.
({String safePageText, String? maskedAnswer}) redactMaterialPages(
  List<EduSourcePageRecord> pages,
  List<EduParsedQuestion> parsedQuestions,
) {
  // The splitter already removes inline keys, table columns and explanations.
  // Never concatenate its hidden fields back into a verbatim page or a prompt.
  final structuredAnswers = <String>[];
  for (final q in parsedQuestions) {
    final ans = q.maskedAnswer?.trim() ?? '';
    final expl = q.maskedExplanation?.trim() ?? '';
    if (ans.isEmpty && expl.isEmpty) continue;
    structuredAnswers.add(
      [
        if (ans.isNotEmpty) '第 ${q.numberLabel} 题：$ans',
        if (expl.isNotEmpty) (ans.isEmpty ? '第 ${q.numberLabel} 题解析：$expl' : '解析：$expl'),
      ].join('\n'),
    );
  }
  final table = pages.any((p) => containsAnswerTable(p.text));
  if (structuredAnswers.isNotEmpty || table) {
    final visible = (structuredAnswers.isEmpty ? const <EduParsedQuestion>[] : parsedQuestions).map(
      (q) => '第 ${q.numberLabel} 题 · ${q.pageLabel}\n${q.buildStudentPrompt()}',
    );
    return (
      safePageText: visible.isEmpty ? '（含参考答案的表格已遮挡）' : visible.join('\n\n'),
      maskedAnswer: structuredAnswers.isEmpty ? pages.map((p) => p.text).join('\n') : structuredAnswers.join('\n\n'),
    );
  }

  final safePageChunks = <String>[];
  final redactedLines = <String>[];
  var inAnswerSection = false;

  for (final page in pages) {
    final keptLines = <String>[];
    var inInlineAnswerBlock = false;
    final lines = page.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    for (final rawLine in lines) {
      final norm = normalizeHalfWidth(rawLine);
      final trimmed = norm.trim();

      if (trimmed.isEmpty) {
        inInlineAnswerBlock = false;
        if (!inAnswerSection && keptLines.isNotEmpty && keptLines.last.isNotEmpty) {
          keptLines.add('');
        }
        continue;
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

      if (_kStandaloneAnswerOrExplRe.hasMatch(trimmed)) {
        inInlineAnswerBlock = true;
        redactedLines.add(rawLine.trim());
        continue;
      }

      if (inInlineAnswerBlock) {
        if (_kOptionStartLineRe.hasMatch(trimmed) || _kNewQuestionStemRe.hasMatch(trimmed)) {
          inInlineAnswerBlock = false;
        } else {
          redactedLines.add(rawLine.trim());
          continue;
        }
      }

      var line = rawLine;
      line = line.replaceAllMapped(_kInlineParenthesizedAnswerRe, (m) {
        final captured = m.group(1)?.trim();
        if (captured != null && captured.isNotEmpty) {
          redactedLines.add('参考答案：$captured');
        }
        return '';
      });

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

    while (keptLines.isNotEmpty && keptLines.last.isEmpty) {
      keptLines.removeLast();
    }
    if (keptLines.isNotEmpty) {
      final body = keptLines.join('\n');
      safePageChunks.add(pages.length == 1 ? body : '── ${page.displayLabel} ──\n$body');
    }
  }

  final maskedAnswer = redactedLines.isEmpty ? null : redactedLines.join('\n');

  final safePageText = safePageChunks.isNotEmpty
      ? safePageChunks.join('\n\n')
      : (maskedAnswer != null ? '（本页为原卷参考答案，已自动遮挡；如需核对请点击下方「查看原卷参考答案」）' : '');

  return (safePageText: safePageText, maskedAnswer: maskedAnswer);
}
