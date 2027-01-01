// Keep chat cards, live previews, voice replacements and archives on the
// same pure-Dart Markdown parser as the chat renderer.
import 'package:gpt_markdown/plusparse/plusparse.dart';

final class EduBoardFence {
  const EduBoardFence({
    required this.start,
    required this.infoEnd,
    required this.end,
    required this.payload,
    required this.isClosed,
    required this.isStreamHint,
  });

  final int start;
  final int infoEnd;
  final int end;
  final String payload;
  final bool isClosed;
  final bool isStreamHint;
}

String? numberedEduBoardId(String? id, int index) => id == null || index == 0 ? id : '${id}_${index + 1}';

final _candidate = RegExp(r'(```|~{3})[ \t]*(dsh-board(?:-stream)?)(?=[ \t]*\r?$)', multiLine: true);
final _html = MarkdownHtml.defaults.extend(const {
  'details': HtmlTagSyntax.blockContent,
  'summary': HtmlTagSyntax.blockContent,
});

/// Code nodes have no source offsets. Mark candidate info strings in a
/// private copy, then keep only markers the renderer parses as actual
/// code blocks. A literal example inside another fence stays opaque, even
/// inside a list or quote. Identical cards remain distinguishable.
List<EduBoardFence> extractEduBoardFences(String text) {
  if (!text.contains('dsh-board')) return const [];
  final matches = _candidate.allMatches(text).toList();
  if (matches.isEmpty) return const [];
  var marker = '\uE002board${text.hashCode}:';
  while (text.contains(marker)) {
    marker += marker;
  }
  final probe = StringBuffer();
  final openings = <String, RegExpMatch>{};
  var cursor = 0;
  for (final match in matches) {
    final suffix = '$marker${match.start}';
    probe
      ..write(text.substring(cursor, match.end))
      ..write(suffix);
    openings['${match[2]}$suffix'] = match;
    cursor = match.end;
  }
  probe.write(text.substring(cursor));
  final pending = [...Plusparse.parse(probe.toString(), html: _html).children];
  final blocks = <String, MdCodeBlock>{};
  while (pending.isNotEmpty) {
    switch (pending.removeLast()) {
      case MdCodeBlock block when openings.containsKey(block.language):
        blocks[block.language] = block;
      case MdBlockQuote(:final children) || MdCustomBlock(data: HtmlElementData(:final children)):
        pending.addAll(children);
      case MdUnorderedList(:final items) || MdOrderedList(:final items):
        for (final item in items) {
          pending.addAll(item.children);
        }
      case MdFootnoteDefinitions(:final footnotes):
        for (final note in footnotes) {
          pending.addAll(note.children);
        }
      default:
        break;
    }
  }
  final fences = <EduBoardFence>[];
  for (final entry in openings.entries) {
    final block = blocks[entry.key];
    if (block == null) continue;
    final opening = entry.value;
    // A candidate line inside a larger code block remains literal content.
    final payload = block.code.contains(marker) ? block.code.replaceAll(RegExp('$marker[0-9]+'), '') : block.code;
    // Container prefixes can be stripped from code, but each code line
    // still corresponds to one input line. Preserve the raw trailing cues.
    var end = _afterLine(text, opening.end);
    if (block.code.isNotEmpty) {
      end = _afterLine(text, end);
      for (final c in block.code.codeUnits) {
        if (c == 10) end = _afterLine(text, end);
      }
    }
    if (block.closed) end = _afterLine(text, end);
    fences.add(
      EduBoardFence(
        start: text.lastIndexOf('\n', opening.start) + 1,
        infoEnd: opening.end,
        end: end,
        payload: payload,
        isClosed: block.closed,
        isStreamHint: opening[2] == 'dsh-board-stream',
      ),
    );
  }
  return fences;
}

int _afterLine(String text, int from) {
  final end = text.indexOf('\n', from);
  return end == -1 ? text.length : end + 1;
}
