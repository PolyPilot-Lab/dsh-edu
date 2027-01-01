// SPDX-FileCopyrightText: 2026 Fei2411 and the DS Bot contributors
// SPDX-License-Identifier: Apache-2.0
// See THIRD_PARTY_NOTICES.md.
// Modified: `views.js` normalisation, checks and summary translated to Dart;
// lenient instead of strict (unknown properties ignored, a broken child becomes
// a placeholder, limits truncate); a smaller catalog plus `compare` and
// `steps`; phone-sized limits; Chinese messages.

import 'dart:math' as math;

import 'package:gpt_markdown/plusparse/scanner.dart' as md;

import '../../../board/edu_board_model.dart' show parseEduBoard;
import '../../../dsh_ui/dsh_ui_model.dart';
import '../../../dsh_ui/dsh_ui_model.dart' as model;
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_icons.dart' show nativeIcon;

export '../../../dsh_ui/dsh_ui_model.dart' hide parseDshUiUncached, parseDshUiPluginUncached;

bool _hasIcon(String name) => nativeIcon(name) != null;

DshUiParse parseDshUiUncached(String source) => model.parseDshUiUncached(source, hasIcon: _hasIcon);

DshUiParse parseDshUiPluginUncached(Object? view, {Object? data, DshUiProfile profile = DshUiProfile.panel}) =>
    model.parseDshUiPluginUncached(view, data: data, profile: profile, hasIcon: _hasIcon);

/// 解析围栏里的源文本，按文本缓存（列表每 32ms 重建一次，同一段不重复解析）。
DshUiParse parseDshUi(String source) => _cache.get(source);

/// 源文本 → 一行摘要；画不了时给一句通用的。
String dshUiSummaryOf(String source) => switch (parseDshUi(source)) {
  DshUiParsed(:final view) => dshUiSummary(view),
  DshUiInvalid() => appL10n.viewUiSummaryInvalid,
};

final _whitespace = RegExp(r'\s+');
final _dshUiOpenFence = RegExp(r'^(\s{0,3})(`{3,}|~{3,})\s*dsh-ui\s*$');
final _anyOpenFence = RegExp(r'^\s{0,3}(`{3,}|~{3,})');

/// Like the renderer, the first word of the info string decides: ```dsh-app demo.
final _dshAppOpenFence = RegExp(r'^(\s{0,3})(`{3,}|~{3,})\s*dsh-app(?:\s.*)?$');

// Read the first info word after any nesting of quote and list markers. Use
// the same containers for ordinary code so examples inside it stay verbatim.
final _plainTextPrefix = RegExp(r'^\s*(?:(?:>|(?:[-+*]|\d{1,9}[.)])(?:\s|$))\s*)*');
const _boardLanguages = {'dsh-board', 'dsh-board-stream', 'dsh-board-patch', 'dsh-board-cue'};
final _quoteSeparator = RegExp(r'>\s?');
final _blankQuoteLine = RegExp(r'^[\s>]*$');
final _quoteContinuation = RegExp(r'\s*>\s?');
final _fenceWhitespace = RegExp(r'\s*');

// The renderer tries a thematic break before a list at every nesting level.
// Check the final run once, preserving any surrounding list or quote markers.
String _containerPrefix(String line) {
  final prefix = _plainTextPrefix.firstMatch(line)![0]!;
  if (prefix.isEmpty) return prefix;
  final text = line.trimRight();
  if (!text.endsWith('-') && !text.endsWith('*')) return prefix;
  final bullet = text[text.length - 1];
  var start = text.length - 1;
  for (var i = start - 1; i >= 0; i--) {
    if (text[i] == ' ') continue;
    if (text[i] != bullet) break;
    start = i;
  }
  if (start < prefix.length && md.isHr(text.substring(start))) return prefix.substring(0, start);
  return prefix;
}

// After splitting the validated prefix at quote markers, only list markers remain.
final _listMarkerWithPadding = RegExp(r'\S+\s*');

int _fenceWidth(String prefix, {int startColumn = 0}) {
  var width = startColumn;
  for (final ch in prefix.codeUnits) {
    width += ch == 9 ? 4 - width % 4 : 1;
  }
  return width;
}

// Each quote has its own stack of list content columns. Blank lines preserve
// it. A dedent removes only the items whose content columns have been left.
void _trackListIndents(List<List<int>> lists, List<String> parts, {required bool emptyItem}) {
  if (lists.length > parts.length) lists.length = parts.length;
  for (final (level, part) in parts.indexed) {
    if (lists.length == level) lists.add([0]);
    final stack = lists[level];
    final leading = _fenceWhitespace.matchAsPrefix(part)![0]!;
    var column = md.indentWidth(leading);
    // A new item or a dedent also ends any quotes nested inside the old item.
    if (column < stack.last || leading.length < part.length) lists.length = level + 1;
    while (stack.last > column) {
      stack.removeLast();
    }
    // Pop before adding the marker width: a wider sibling isn't a child.
    for (final marker in _listMarkerWithPadding.allMatches(part, leading.length)) {
      // An empty item's first content line starts one column after the marker,
      // regardless of the presence or amount of trailing whitespace.
      final empty = emptyItem && level == parts.length - 1 && marker.end == part.length;
      column = empty ? column + marker[0]!.trimRight().length + 1 : _fenceWidth(marker[0]!, startColumn: column);
      stack.add(column);
    }
  }
}

/// Each quote level may itself contain list markers. On subsequent lines
/// those markers become indentation. A sibling item or a shallower quote
/// ends an unfinished block without consuming the following line.
String? _fenceContent(String line, List<int> indents) {
  var start = 0;
  for (var level = 0; level < indents.length - 1; level++) {
    final quote = _quoteContinuation.matchAsPrefix(line, start);
    if (quote == null || md.indentWidth(quote[0]!) < indents[level]) return null;
    start = quote.end;
  }
  // Keep the last level's padding until the closer's indentation is checked.
  final text = line.substring(start);
  if (md.indentWidth(text) < indents.last && text.trim().isNotEmpty) return null;
  return text;
}

/// The same inside a block quote (`> ```dsh-app`, nested too): the renderer
/// runs it as an app there as well.
final _quotedDshAppFence = RegExp(r'^((?:[ \t]{0,3}>[ \t]?)+)([ \t]{0,3})(`{3,}|~{3,})[ \t]*dsh-app(?:\s.*)?$');
final _quoteLevel = RegExp(r'^[ \t]{0,3}>[ \t]?');

/// [line] without [depth] levels of quote marks; null when it has fewer (the
/// quote, and the block in it, ended).
String? _unquote(String line, int depth) {
  var rest = line;
  for (var d = 0; d < depth; d++) {
    final mark = _quoteLevel.firstMatch(rest);
    if (mark == null) return null;
    rest = rest.substring(mark.end);
  }
  return rest;
}

// ───────────────────────── 复制 / 导出 ─────────────────────────

/// 把 Markdown 里的 ```` ```dsh-ui ```` 块换成一行摘要（复制、分享、导出用）。
/// 没闭合的块（被中断）也换掉；忘了写围栏的裸 JSON 先补上围栏再换。
/// 其他代码块原样保留。
String dshUiPlainText(String markdown) {
  final repaired = fenceBareDshUiViews(markdown);
  if (!repaired.contains('dsh-ui') && !repaired.contains('dsh-app') && !repaired.contains('dsh-board')) return repaired;
  final lines = repaired.split('\n');
  final out = <String>[];
  final listIndents = <List<int>>[];
  int? paragraphIndent;
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final previousIndent = paragraphIndent;
    paragraphIndent = null;
    final quoted = _quotedDshAppFence.firstMatch(line);
    if (quoted != null) {
      // A quoted app: its line keeps the quote, the HTML goes.
      final prefix = quoted.group(1)!;
      final depth = '>'.allMatches(prefix).length;
      final fence = quoted.group(3)!;
      final body = <String>[];
      i++;
      while (i < lines.length) {
        final inner = _unquote(lines[i], depth);
        if (inner == null) break;
        i++;
        if (_closes(inner, fence)) break;
        body.add(inner);
      }
      out.add('$prefix${quoted.group(2)}${dshAppSummaryOf(body.join('\n'))}');
      continue;
    }
    final prefix = _containerPrefix(line);
    final parts = prefix.split(_quoteSeparator);
    final emptyItem = prefix.length == line.length;
    if (!emptyItem || parts.last.trim().isNotEmpty) {
      // An empty marker cannot interrupt a paragraph in the same container
      // (a lone '-' can even be a heading underline). A second blank ends it.
      final inParagraph =
          emptyItem &&
          previousIndent != null &&
          parts.length == listIndents.length &&
          md.indentWidth(parts.last) >= previousIndent &&
          md.listMarkerAt(parts.last)?.blank == true;
      _trackListIndents(listIndents, parts, emptyItem: emptyItem);
      if (inParagraph || (emptyItem && i + 1 < lines.length && _blankQuoteLine.hasMatch(lines[i + 1]))) {
        listIndents.last.removeLast();
      }
    }
    // An inline code span such as ```example``` is not a fence.
    final content = line.substring(prefix.length);
    final fence = md.fenceOpen(content);
    if (fence == null) {
      if (!emptyItem && md.isHeading(content) == null && !md.isHr(content)) {
        paragraphIndent = listIndents.last.last;
      }
      out.add(line);
      i++;
      continue;
    }
    final language = fence.info.split(_whitespace).first;
    final board = _boardLanguages.contains(language);
    final app = _dshAppOpenFence.hasMatch(line);
    final keep = !board && !app && !_dshUiOpenFence.hasMatch(line);
    final indents = [
      for (final (level, part) in parts.indexed)
        if (keep || part.trim().isNotEmpty) listIndents[level].last else 0,
    ];
    // The renderer permits at most three columns of padding for a closer,
    // or as many as the opener had, relative to its innermost container.
    final openingIndent = md.indentWidth(parts.last);
    final closerIndent = math.max(listIndents.last.last + 3, openingIndent);
    final literal = keep && openingIndent > listIndents.last.last + 3;
    final start = i++;
    final body = <String>[];
    while (i < lines.length) {
      final inner = _fenceContent(lines[i], indents);
      if (inner == null) break;
      final indent = md.indentWidth(inner);
      if (literal && indent < openingIndent) {
        // Indented examples can end by dedent without a closing fence.
        // A real, shallower closing fence still belongs to this example.
        final rest = inner.substring(_plainTextPrefix.firstMatch(inner)!.end);
        final next = md.fenceOpen(rest);
        final kind = next?.info.split(_whitespace).first;
        if (_boardLanguages.contains(kind) || kind == 'dsh-ui' || kind == 'dsh-app') break;
      }
      i++;
      if (indent <= closerIndent && md.isFenceClose(inner, fence)) break;
      if (!keep) body.add(indents.last == 0 ? inner : inner.trimLeft());
    }
    if (keep) {
      out.addAll(lines.getRange(start, i));
      continue;
    }
    if (language == 'dsh-board-cue') continue;
    final source = body.join('\n');
    final summary = app
        ? dshAppSummaryOf(source)
        : board
        ? (parseEduBoard(source)?.summaryLine ?? '【无限白板】')
        : dshUiSummaryOf(source);
    out.add('$prefix$summary');
  }
  return out.join('\n');
}

bool _closes(String line, String fence) {
  final t = line.trim();
  if (t.length < fence.length) return false;
  final ch = fence.codeUnitAt(0);
  return t.codeUnits.every((c) => c == ch);
}

/// A line starting with `{` after what `trimLeft` strips (U+0085 is not in `\s`).
final _bareObjectLine = RegExp(r'(?:^|\n)(?:[^\S\n]|\u0085)*\{');

/// 模型偶尔不写围栏:把视图 JSON 直接当正文发出来。渲染前把这些裸 JSON
/// 补成 ```` ```dsh-ui ```` 围栏,
/// 后面的围栏链路就能照常画成卡片。
///
/// 只认「单独成段、能完整解析成视图」的 JSON 对象:行内提到的 JSON、已有围栏
/// 里的内容、还没写完的流式半截都原样保留。
String fenceBareDshUiViews(String markdown) {
  if (!markdown.contains('{') || !markdown.contains('"') || !_bareObjectLine.hasMatch(markdown)) return markdown;
  final lines = markdown.split('\n');
  List<String>? out;
  var i = 0;
  while (i < lines.length) {
    final fence = _openingFence(lines[i]);
    if (fence != null) {
      // 别人的围栏:整块原样保留,里面的裸 JSON 不补。
      out?.add(lines[i]);
      i++;
      while (i < lines.length) {
        out?.add(lines[i]);
        final closed = _closes(lines[i], fence);
        i++;
        if (closed) break;
      }
      continue;
    }
    if (lines[i].trimLeft().startsWith('{')) {
      final block = _jsonBlockAt(lines, i);
      if (block != null && parseDshUi(block.source) is DshUiParsed) {
        out ??= lines.take(i).toList();
        out.add('```dsh-ui');
        out.add(block.source);
        out.add('```');
        i = block.end;
        continue;
      }
    }
    out?.add(lines[i]);
    i++;
  }
  return out?.join('\n') ?? markdown;
}

/// 这一行开了一个围栏时返回围栏标记(``` 或 ~~~),否则 null。
String? _openingFence(String line) => _anyOpenFence.firstMatch(line)?.group(1);

/// 没有可选标注,最多扫这么多:再长也不会是视图。
const _bareViewScanLimit = 64 * 1024;

/// 从 [start] 行起的整体 JSON 对象;跨行、能配平才返回(流式半截返回 null)。
/// 对象所在的最后一行后面不能有别的内容 —— 只认单独成段的 JSON。
({String source, int end})? _jsonBlockAt(List<String> lines, int start) {
  final buffer = StringBuffer();
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < lines.length; i++) {
    final line = i == start ? lines[i].trimLeft() : lines[i];
    var consumed = line.length;
    for (var j = 0; j < line.length; j++) {
      final unit = line.codeUnitAt(j);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (unit == 0x5C) {
          escaped = true;
        } else if (unit == 0x22) {
          inString = false;
        }
        continue;
      }
      if (unit == 0x22) {
        inString = true;
      } else if (unit == 0x7B) {
        depth++;
      } else if (unit == 0x7D) {
        depth--;
        if (depth == 0) {
          consumed = j + 1;
          break;
        }
      }
    }
    if (i > start) buffer.write('\n');
    buffer.write(line);
    if (depth == 0 && !inString) {
      // 对象在这行的第 consumed 个字符收尾;后面只能有空白。
      if (line.substring(consumed).trim().isNotEmpty) return null;
      final source = buffer.toString().substring(0, buffer.length - (line.length - consumed)).trimRight();
      return (source: source, end: i + 1);
    }
    if (buffer.length > _bareViewScanLimit) return null;
  }
  return null;
}

// ───────────────────────── 缓存 ─────────────────────────

final _cache = _ParseCache(48);

class _ParseCache {
  _ParseCache(this.capacity);

  final int capacity;
  // Map 字面量就是 LinkedHashMap：按插入顺序，最旧的在最前。
  final _entries = <String, DshUiParse>{};
  String? _language;

  DshUiParse get(String source) {
    final language = AppLocale.current.languageCode;
    if (_language != language) {
      _entries.clear();
      _language = language;
    }
    final hit = _entries.remove(source);
    if (hit != null) {
      _entries[source] = hit;
      return hit;
    }
    final parsed = parseDshUiUncached(source);
    _entries[source] = parsed;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
    return parsed;
  }
}
