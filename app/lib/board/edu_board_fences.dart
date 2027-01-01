// Read Markdown fence boundaries once, consistently across card rendering,
// live previews, voice replacement, split view and archive import.

final _openFenceRe = RegExp(r'^[ \t]*(`{3,}|~{3,})([^\r\n]*)(?:\r?\n|$)', multiLine: true);

final class EduBoardFence {
  const EduBoardFence({
    required this.start,
    required this.end,
    required this.payload,
    required this.isClosed,
    required this.isStreamHint,
  });

  final int start;
  final int end;
  final String payload;
  final bool isClosed;
  final bool isStreamHint;
}

String? numberedEduBoardId(String? id, int index) => id == null || index == 0 ? id : '${id}_${index + 1}';

List<EduBoardFence> extractEduBoardFences(String text) {
  if (!text.contains('dsh-board')) return const [];
  final out = <EduBoardFence>[];
  var searchFrom = 0;

  while (searchFrom < text.length) {
    final match = _openFenceRe.matchAsPrefix(text, searchFrom) ?? _findNextMatch(_openFenceRe, text, searchFrom);
    if (match == null) break;

    final delim = match.group(1)!;
    final tag = match.group(2)!.trim();
    final bodyStart = match.end;
    if (delim[0] == '`' && tag.contains('`')) {
      // A backtick info string cannot itself contain a backtick.
      searchFrom = bodyStart;
      continue;
    }
    final closeRe = RegExp(
      '^[ \\t]*${RegExp.escape(delim[0])}{${delim.length},}[ \\t]*(?:\\r?\\n|\$)',
      multiLine: true,
    );
    final closeMatch = _findNextMatch(closeRe, text, bodyStart);

    // A longer or differently delimited example can contain entire
    // whiteboard fences. Never number, import or preview its literal code.
    if (tag != 'dsh-board' && tag != 'dsh-board-stream') {
      if (closeMatch == null) break;
      searchFrom = closeMatch.end;
      continue;
    }
    if (closeMatch != null) {
      out.add(
        EduBoardFence(
          start: match.start,
          end: closeMatch.end,
          payload: text.substring(bodyStart, closeMatch.start),
          isClosed: true,
          isStreamHint: tag == 'dsh-board-stream',
        ),
      );
      searchFrom = closeMatch.end;
    } else {
      out.add(
        EduBoardFence(
          start: match.start,
          end: text.length,
          payload: text.substring(bodyStart),
          isClosed: false,
          isStreamHint: tag == 'dsh-board-stream',
        ),
      );
      break;
    }
  }
  return out;
}

RegExpMatch? _findNextMatch(RegExp re, String input, int start) {
  if (start >= input.length) return null;
  for (final m in re.allMatches(input, start)) {
    return m;
  }
  return null;
}
