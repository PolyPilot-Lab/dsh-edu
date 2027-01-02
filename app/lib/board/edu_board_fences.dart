// Keep chat cards, live previews, voice replacements and archives on the
// same pure-Dart Markdown parser as the chat renderer.
import 'dart:collection';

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

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardFence &&
          start == other.start &&
          infoEnd == other.infoEnd &&
          end == other.end &&
          payload == other.payload &&
          isClosed == other.isClosed &&
          isStreamHint == other.isStreamHint;

  @override
  int get hashCode => Object.hash(start, infoEnd, end, payload, isClosed, isStreamHint);
}

String? numberedEduBoardId(String? id, int index) => id == null || index == 0 ? id : '${id}_${index + 1}';

const int _kFenceCacheMaxEntries = 16;
const int _kFenceCacheMaxChars = 64 * 1024;

final LinkedHashMap<String, List<EduBoardFence>> _fenceCache = LinkedHashMap<String, List<EduBoardFence>>();

/// Clears the bounded in-memory fence extraction LRU cache (for tests & benchmarks).
void clearEduBoardFenceCache() => _fenceCache.clear();

final _candidate = RegExp(r'(```|~{3})[ \t]*(dsh-board(?:-stream)?)(?=[ \t]*\r?$)', multiLine: true);
final _listFence = RegExp(r'(?:[-+*]|[0-9]{1,9}[.)])[ \t][^\n]*(?:```|~~~)');
final _html = MarkdownHtml.defaults.extend(const {
  'details': HtmlTagSyntax.blockContent,
  'summary': HtmlTagSyntax.blockContent,
});

/// Extracts all actual `dsh-board` / `dsh-board-stream` Markdown code fences
/// in [text] with exact source offsets, preserving CommonMark container rules
/// (nested examples inside outer fences, blockquotes, lists, HTML `<details>`,
/// footnotes).
///
/// Uses a bounded exact-text LRU cache (eliminating repeated AST builds across
/// chat rendering, arrival hooks, and split-pane resolvers within the same
/// frame) plus a top-level fast scanner that avoids `Plusparse.parse` on
/// standard column-0 LLM replies while falling back to `Plusparse.parse`
/// whenever complex Markdown container syntax is present.
List<EduBoardFence> extractEduBoardFences(String text) {
  if (!text.contains('dsh-board')) return const [];
  if (text.length <= _kFenceCacheMaxChars) {
    final cached = _fenceCache.remove(text);
    if (cached != null) {
      _fenceCache[text] = cached;
      return cached;
    }
  }

  final fast = _tryFastScanTopLevelFences(text);
  final result = List<EduBoardFence>.unmodifiable(fast ?? extractEduBoardFencesViaPlusparse(text));

  if (text.length <= _kFenceCacheMaxChars) {
    _fenceCache[text] = result;
    while (_fenceCache.length > _kFenceCacheMaxEntries) {
      _fenceCache.remove(_fenceCache.keys.first);
    }
  }
  return result;
}

/// Fast single-pass CommonMark fence scanner for column-0 top-level fences.
///
/// Returns `null` to fall back to [extractEduBoardFencesViaPlusparse] whenever
/// [text] contains CRLF, blockquotes, HTML blocks, footnote definitions,
/// list-item fences, indented code blocks or fences, or >=4-char `dsh-board` fences that
/// require full Markdown container parsing for exact parity.
List<EduBoardFence>? _tryFastScanTopLevelFences(String text) {
  final len = text.length;
  if (len == 0) return const [];
  if (text.contains('\r')) return null;

  final fences = <EduBoardFence>[];
  var openChar = 0; // 0x60 '`' or 0x7E '~', 0 when outside any fence
  var openLen = 0;
  var trackingBoard = false;
  var boardStart = 0;
  var boardInfoEnd = 0;
  var boardIsStream = false;
  var payloadStart = 0;
  var lastContentLineEnd = 0;
  var hasPayloadLines = false;

  var lineStart = 0;
  while (lineStart < len) {
    final nl = text.indexOf('\n', lineStart);
    final lineEnd = nl == -1 ? len : nl;
    final nextLineStart = nl == -1 ? len : nl + 1;

    if (openChar == 0) {
      var p = lineStart;
      var indent = 0;
      while (p < lineEnd) {
        final cu = text.codeUnitAt(p);
        if (cu == 0x20) {
          indent++;
          p++;
        } else if (cu == 0x09) {
          return null;
        } else {
          break;
        }
      }
      if (indent >= 4) {
        return null;
      }
      if (p < lineEnd) {
        final first = text.codeUnitAt(p);
        // Blockquotes (`>`), HTML blocks (`<`), or footnote defs (`[^`) need Plusparse.
        if (first == 0x3E || first == 0x3C) return null;
        if (first == 0x5B && p + 1 < lineEnd && text.codeUnitAt(p + 1) == 0x5E) return null;
        // A list marker can share the opening line. While streaming there may
        // be no indented closing fence yet to trigger the container fallback.
        if (_listFence.matchAsPrefix(text, p) != null) return null;

        if (first == 0x60 || first == 0x7E) {
          var q = p;
          while (q < lineEnd && text.codeUnitAt(q) == first) {
            q++;
          }
          final fenceLen = q - p;
          if (fenceLen >= 3) {
            if (indent > 0) return null;
            // In CommonMark, backtick fence info strings cannot contain backticks.
            var hasBacktickInInfo = false;
            if (first == 0x60) {
              for (var k = q; k < lineEnd; k++) {
                if (text.codeUnitAt(k) == 0x60) {
                  hasBacktickInInfo = true;
                  break;
                }
              }
            }
            if (!hasBacktickInInfo) {
              if (fenceLen > 3 && text.substring(q, lineEnd).contains('dsh-board')) {
                return null;
              }
              openChar = first;
              openLen = fenceLen;
              trackingBoard = false;

              if (fenceLen == 3) {
                var infoStart = q;
                while (infoStart < lineEnd) {
                  final cu = text.codeUnitAt(infoStart);
                  if (cu == 0x20 || cu == 0x09) {
                    infoStart++;
                  } else {
                    break;
                  }
                }
                var infoTrimEnd = lineEnd;
                while (infoTrimEnd > infoStart) {
                  final cu = text.codeUnitAt(infoTrimEnd - 1);
                  if (cu == 0x20 || cu == 0x09) {
                    infoTrimEnd--;
                  } else {
                    break;
                  }
                }
                final infoLen = infoTrimEnd - infoStart;
                if (infoLen == 9 && text.startsWith('dsh-board', infoStart)) {
                  trackingBoard = true;
                  boardStart = lineStart;
                  boardInfoEnd = infoTrimEnd;
                  boardIsStream = false;
                  payloadStart = nextLineStart;
                  lastContentLineEnd = nextLineStart;
                  hasPayloadLines = false;
                } else if (infoLen == 16 && text.startsWith('dsh-board-stream', infoStart)) {
                  trackingBoard = true;
                  boardStart = lineStart;
                  boardInfoEnd = infoTrimEnd;
                  boardIsStream = true;
                  payloadStart = nextLineStart;
                  lastContentLineEnd = nextLineStart;
                  hasPayloadLines = false;
                }
              }
            }
          }
        }
      }
    } else {
      // Inside a fenced code block: check for CommonMark closing fence
      // (0..3 leading spaces + >= openLen matching fence chars + trailing spaces/tabs only).
      var p = lineStart;
      var indent = 0;
      while (p < lineEnd && indent < 4 && text.codeUnitAt(p) == 0x20) {
        indent++;
        p++;
      }
      var closed = false;
      if (indent < 4 && p < lineEnd && text.codeUnitAt(p) == openChar) {
        var q = p;
        while (q < lineEnd && text.codeUnitAt(q) == openChar) {
          q++;
        }
        if (q - p >= openLen) {
          var onlyWs = true;
          for (var k = q; k < lineEnd; k++) {
            final cu = text.codeUnitAt(k);
            if (cu != 0x20 && cu != 0x09) {
              onlyWs = false;
              break;
            }
          }
          closed = onlyWs;
        }
      }

      if (closed) {
        if (trackingBoard) {
          // A fence containing only blank line(s) has empty `block.code` in
          // Plusparse; defer to Plusparse so `end` offset matches identically.
          if (hasPayloadLines && lastContentLineEnd == payloadStart) return null;
          final payload = hasPayloadLines ? text.substring(payloadStart, lastContentLineEnd) : '';
          fences.add(
            EduBoardFence(
              start: boardStart,
              infoEnd: boardInfoEnd,
              end: nextLineStart,
              payload: payload,
              isClosed: true,
              isStreamHint: boardIsStream,
            ),
          );
        }
        openChar = 0;
        openLen = 0;
        trackingBoard = false;
      } else if (trackingBoard) {
        lastContentLineEnd = lineEnd;
        hasPayloadLines = true;
      }
    }

    lineStart = nextLineStart;
  }

  if (openChar != 0 && trackingBoard) {
    final payload = hasPayloadLines ? text.substring(payloadStart, lastContentLineEnd) : '';
    fences.add(
      EduBoardFence(
        start: boardStart,
        infoEnd: boardInfoEnd,
        end: len,
        payload: payload,
        isClosed: false,
        isStreamHint: boardIsStream,
      ),
    );
  }

  return fences;
}

/// Reference Plusparse AST extractor (used as fallback for complex Markdown
/// containers and directly verified against the fast path in unit tests).
List<EduBoardFence> extractEduBoardFencesViaPlusparse(String text) {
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
