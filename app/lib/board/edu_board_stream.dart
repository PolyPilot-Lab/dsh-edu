// Streaming incremental parser for DSH-EDU infinite whiteboard blocks
// (```dsh-board, ```dsh-board-stream, raw JSON, and NDJSON streams).
// Pure Dart — kept in lib/board/ with zero lib/ui/ imports.

import 'dart:convert';

import 'edu_board_model.dart';

const int _maxBoardChars = 64 * 1024;
const int _maxColumns = 12;
const int _maxStepsPerColumn = 24;

/// Incremental snapshot emitted while a whiteboard JSON / NDJSON payload is streaming.
final class EduBoardStreamSnapshot {
  const EduBoardStreamSnapshot({
    required this.doc,
    required this.isComplete,
    required this.completedStepCount,
    this.pendingStepTitle,
    this.fence,
  });

  final EduBoardDoc doc;
  final bool isComplete;
  final int completedStepCount;

  /// Title of the next step currently being streamed (once its `"title"` string closes), or null.
  final String? pendingStepTitle;

  /// The actual parsed fence, even when a later fence is still incomplete.
  final ({int index, String payload, String trailing})? fence;
}

final _openFenceRe = RegExp(
  r'^[ \t]*(`{3,}|~{3,})([^\r\n]*)(?:\r?\n|$)',
  multiLine: true,
);

final class _ExtractedFence {
  const _ExtractedFence({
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

/// Markdown's code builder only receives the info string and the body.
/// Carry the ordinal in the rendered info string, never in the message or
/// its JSON. Even identical payloads then have distinct card/cache keys.
String numberEduBoardCards(String markdown) {
  const tag = 'dsh-board';
  final first = markdown.indexOf(tag);
  if (first < 0 || !markdown.contains(tag, first + tag.length)) return markdown;
  final fences = _extractBoardFences(markdown);
  if (fences.length < 2) return markdown;
  final result = StringBuffer();
  var cursor = 0;
  for (var i = 1; i < fences.length; i++) {
    final offset = markdown.indexOf(tag, fences[i].start);
    final end = offset + (fences[i].isStreamHint ? 'dsh-board-stream'.length : tag.length);
    result
      ..write(markdown.substring(cursor, end))
      ..write(' dsh-card=$i');
    cursor = end;
  }
  return (result..write(markdown.substring(cursor))).toString();
}

/// Parse each complete board separately, keeping fallback ids in message
/// order even if the author mixes regular JSON and NDJSON fences.
Iterable<EduBoardDoc> completedEduBoardFences(
  String text, {
  required String fallbackId,
  String? legacyFallbackId,
}) sync* {
  final fences = _extractBoardFences(text);
  for (var index = 0; index < fences.length; index++) {
    final fence = fences[index];
    if (!fence.isClosed) continue;
    try {
      final parsed = _parsePayload(
        fence.payload,
        fallbackId: numberedEduBoardId(fallbackId, index),
        legacyFallbackId: numberedEduBoardId(legacyFallbackId, index),
        hasFence: true,
        isFenceClosed: true,
        preferNdjson: fence.isStreamHint,
      );
      if (parsed != null && parsed.isComplete) yield parsed.doc;
    } catch (_) {
      // A malformed fence must not discard the other boards in the message.
      continue;
    }
  }
}

/// Incrementally parses a streaming or completed whiteboard payload from either:
/// - Markdown containing a closed or still-open ```` ```dsh-board ```` / ```` ```dsh-board-stream ```` fence
/// - Raw streaming JSON (`{"title": ..., "columns": [...]}` or `{"title": ..., "steps": [...]}`)
/// - NDJSON line mode (each line is a header, column, step, or done JSON object)
///
/// Returns `null` until at least one complete step object has closed, or if the
/// payload is malformed / exceeds the 64KB cap. Never throws.
/// With [fenceIndex], follow only that zero-based fence in the message.
EduBoardStreamSnapshot? parseStreamingEduBoard(
  String rawMarkdownOrJson, {
  String? fallbackId,
  String? legacyFallbackId,
  int? fenceIndex,
}) {
  if (rawMarkdownOrJson.isEmpty) return null;
  try {
    final fences = _extractBoardFences(rawMarkdownOrJson);
    if (fences.isNotEmpty) {
      // Inspect from latest fence backwards so an earlier valid board isn't lost if
      // a second fence has only just opened, while a single streaming fence returns null
      // until its first step completes.
      for (var i = fences.length - 1; i >= 0; i--) {
        if (fenceIndex != null && i != fenceIndex) continue;
        final f = fences[i];
        final snap = _parsePayload(
          f.payload,
          fallbackId: numberedEduBoardId(fallbackId, i),
          legacyFallbackId: numberedEduBoardId(legacyFallbackId, i),
          hasFence: true,
          isFenceClosed: f.isClosed,
          preferNdjson: f.isStreamHint,
        );
        if (snap != null) {
          final end = i + 1 < fences.length ? fences[i + 1].start : rawMarkdownOrJson.length;
          return EduBoardStreamSnapshot(
            doc: snap.doc,
            isComplete: snap.isComplete,
            completedStepCount: snap.completedStepCount,
            pendingStepTitle: snap.pendingStepTitle,
            fence: (index: i, payload: f.payload.trim(), trailing: rawMarkdownOrJson.substring(f.end, end)),
          );
        }
      }
      return null;
    }

    if (fenceIndex != null) return null;
    // Raw JSON or raw NDJSON (no fence wrapper).
    final trimmed = rawMarkdownOrJson.trimLeft();
    if (!trimmed.startsWith('{')) return null;
    return _parsePayload(
      rawMarkdownOrJson,
      fallbackId: fallbackId,
      legacyFallbackId: legacyFallbackId,
      hasFence: false,
      isFenceClosed: false,
      preferNdjson: false,
    );
  } catch (_) {
    return null;
  }
}

List<_ExtractedFence> _extractBoardFences(String text) {
  if (!text.contains('dsh-board')) return const [];
  final out = <_ExtractedFence>[];
  var searchFrom = 0;

  while (searchFrom < text.length) {
    final match = _openFenceRe.matchAsPrefix(text, searchFrom) ??
        _findNextMatch(_openFenceRe, text, searchFrom);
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
        _ExtractedFence(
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
        _ExtractedFence(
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

EduBoardStreamSnapshot? _parsePayload(
  String rawPayload, {
  required String? fallbackId,
  String? legacyFallbackId,
  required bool hasFence,
  required bool isFenceClosed,
  required bool preferNdjson,
}) {
  final trimmed = rawPayload.trim();
  if (trimmed.isEmpty || trimmed.length > _maxBoardChars) return null;

  // Fast path: full standard JSON already parses via parseEduBoard.
  final fullDoc = parseEduBoard(trimmed, fallbackId: fallbackId, legacyFallbackId: legacyFallbackId);
  if (fullDoc != null) {
    final complete = !hasFence || isFenceClosed;
    return EduBoardStreamSnapshot(
      doc: fullDoc,
      isComplete: complete,
      completedStepCount: fullDoc.steps.length,
    );
  }

  // Decide between NDJSON mode and single-document streaming JSON.
  if (preferNdjson || _looksLikeNdjson(trimmed)) {
    final ndjsonSnap = _parseNdjsonStream(
      trimmed,
      fallbackId: fallbackId,
      legacyFallbackId: legacyFallbackId,
      isFenceClosed: hasFence && isFenceClosed,
    );
    if (ndjsonSnap != null) return ndjsonSnap;
  }

  // Incremental single-object JSON scanner.
  final jsonSnap = _parseIncrementalJsonDoc(trimmed, fallbackId: fallbackId, legacyFallbackId: legacyFallbackId);
  if (jsonSnap != null) return jsonSnap;

  // Final fallback: try NDJSON in case single-line header/step wasn't recognized early.
  if (!preferNdjson) {
    return _parseNdjsonStream(
      trimmed,
      fallbackId: fallbackId,
      legacyFallbackId: legacyFallbackId,
      isFenceClosed: hasFence && isFenceClosed,
    );
  }
  return null;
}

bool _looksLikeNdjson(String trimmed) {
  if (!trimmed.startsWith('{')) return false;
  final cursor = _JsonCursor(trimmed);
  final firstObj = cursor.readBalancedBlock();
  if (firstObj == null) return false;
  // If the first balanced `{...}` ends before trailing content (next `{`), it's multi-object NDJSON.
  cursor.skipWs();
  if (!cursor.isEof && cursor.peek == 0x7B) return true;
  // Single closed object that failed parseEduBoard (e.g. a single step or header line).
  try {
    final decoded = jsonDecode(firstObj);
    if (decoded is Map) {
      final hasBoardContainer = decoded.containsKey('columns') || decoded.containsKey('steps');
      return !hasBoardContainer;
    }
  } on FormatException {
    return false;
  }
  return false;
}

/// Parses a partially-streamed single root JSON board object `{...`.
EduBoardStreamSnapshot? _parseIncrementalJsonDoc(
  String source, {
  String? fallbackId,
  String? legacyFallbackId,
}) {
  final cursor = _JsonCursor(source);
  cursor.skipWs();
  if (cursor.isEof || cursor.peek != 0x7B) return null; // must start with '{'
  cursor.pos++; // consume '{'

  String? docId;
  String? docTitle;
  String? subject;
  String? ledgerKey;
  String? revealRaw;
  final rawColumns = <_RawColumn>[];
  List<Map<String, Object?>>? topLevelSteps;
  String? pendingStepTitle;

  while (!cursor.isEof) {
    cursor.skipWsAndCommas();
    if (cursor.isEof || cursor.peek == 0x7D) break;

    final key = cursor.readStringValue();
    if (key == null) break;

    cursor.skipWs();
    if (cursor.isEof || cursor.peek != 0x3A) break; // ':'
    cursor.pos++;
    cursor.skipWs();
    if (cursor.isEof) break;

    switch (key) {
      case 'id':
        final v = cursor.readStringOrSkip();
        if (v != null) docId = _str(v);
      case 'title':
        final v = cursor.readStringOrSkip();
        if (v != null) docTitle = _str(v);
      case 'subject':
        final v = cursor.readStringOrSkip();
        if (v != null) subject = _str(v);
      case 'ledgerKey' || 'key':
        final v = cursor.readStringOrSkip();
        if (v != null) ledgerKey = _str(v);
      case 'reveal':
        final v = cursor.readStringOrSkip();
        if (v != null) revealRaw = _str(v);
      case 'columns':
        if (cursor.peek == 0x5B) {
          final parsedCols = _parseStreamingColumns(cursor);
          rawColumns.addAll(parsedCols.columns);
          if (parsedCols.pendingStepTitle != null) {
            pendingStepTitle = parsedCols.pendingStepTitle;
          }
          if (parsedCols.truncated) {
            // Reached EOF inside columns array.
            cursor.pos = cursor.length;
          }
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      case 'steps' || 'cards':
        if (cursor.peek == 0x5B) {
          final parsedSteps = _parseStreamingStepsArray(cursor);
          topLevelSteps = parsedSteps.steps;
          if (parsedSteps.pendingStepTitle != null) {
            pendingStepTitle = parsedSteps.pendingStepTitle;
          }
          if (parsedSteps.truncated) {
            cursor.pos = cursor.length;
          }
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      default:
        if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
    }
  }

  final effectiveTitle = docTitle ?? '互动白板';
  final effectiveColumns = <_RawColumn>[
    if (rawColumns.isNotEmpty)
      ...rawColumns
    else if (topLevelSteps != null && topLevelSteps.isNotEmpty)
      _RawColumn(id: 'c1', title: effectiveTitle, steps: topLevelSteps),
  ];

  final doc = _buildDoc(
    docId: docId,
    fallbackId: fallbackId,
    legacyFallbackId: legacyFallbackId,
    title: effectiveTitle,
    subject: subject,
    ledgerKey: ledgerKey,
    revealStepByStep: (revealRaw ?? 'step').toLowerCase() != 'all',
    rawColumns: effectiveColumns,
  );
  if (doc == null) return null;

  return EduBoardStreamSnapshot(
    doc: doc,
    isComplete: false,
    completedStepCount: doc.steps.length,
    pendingStepTitle: pendingStepTitle,
  );
}

final class _RawColumn {
  const _RawColumn({required this.id, required this.title, required this.steps});

  final String id;
  final String title;
  final List<Map<String, Object?>> steps;
}

final class _StreamingColumnsResult {
  const _StreamingColumnsResult({
    required this.columns,
    required this.truncated,
    this.pendingStepTitle,
  });

  final List<_RawColumn> columns;
  final bool truncated;
  final String? pendingStepTitle;
}

_StreamingColumnsResult _parseStreamingColumns(_JsonCursor cursor) {
  cursor.pos++; // consume '['
  final columns = <_RawColumn>[];
  String? pendingTitle;
  var colIdx = 0;

  while (!cursor.isEof && colIdx < _maxColumns) {
    cursor.skipWsAndCommas();
    if (cursor.isEof) {
      return _StreamingColumnsResult(columns: columns, truncated: true, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek == 0x5D) {
      cursor.pos++; // consume ']'
      return _StreamingColumnsResult(columns: columns, truncated: false, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek != 0x7B) {
      if (!cursor.skipValue()) {
        return _StreamingColumnsResult(columns: columns, truncated: true, pendingStepTitle: pendingTitle);
      }
      continue;
    }

    final colStart = cursor.pos;
    final closedSlice = cursor.readBalancedBlock();
    if (closedSlice != null) {
      final parsed = _tryDecodeColumn(closedSlice, colIdx);
      if (parsed != null) {
        columns.add(parsed);
        colIdx++;
        continue;
      }
      // If full column JSON decode failed (e.g. minor malformed tail inside closed column),
      // recover any valid steps by scanning inside this slice incrementally.
      final subCursor = _JsonCursor(closedSlice);
      final recovered = _parsePartialColumnObject(subCursor, colIdx);
      if (recovered.column != null) {
        columns.add(recovered.column!);
      }
      colIdx++;
      continue;
    }

    // Column object is still streaming (unclosed `{`): walk inside it from colStart.
    cursor.pos = colStart;
    final partial = _parsePartialColumnObject(cursor, colIdx);
    if (partial.column != null) {
      columns.add(partial.column!);
    }
    if (partial.pendingStepTitle != null) {
      pendingTitle = partial.pendingStepTitle;
    }
    return _StreamingColumnsResult(columns: columns, truncated: true, pendingStepTitle: pendingTitle);
  }

  return _StreamingColumnsResult(columns: columns, truncated: cursor.isEof, pendingStepTitle: pendingTitle);
}

_RawColumn? _tryDecodeColumn(String slice, int colIdx) {
  final Object? decoded;
  try {
    decoded = jsonDecode(slice);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final cm = Map<String, Object?>.from(decoded);
  final rawSteps = cm['steps'] ?? cm['cards'];
  if (rawSteps is! List) return null;
  final steps = <Map<String, Object?>>[
    for (final item in rawSteps.take(_maxStepsPerColumn))
      if (item is Map) Map<String, Object?>.from(item),
  ];
  return _RawColumn(
    id: _str(cm['id']) ?? 'c${colIdx + 1}',
    title: _str(cm['title']) ?? '第 ${colIdx + 1} 栏',
    steps: steps,
  );
}

final class _PartialColumnResult {
  const _PartialColumnResult({this.column, this.pendingStepTitle});

  final _RawColumn? column;
  final String? pendingStepTitle;
}

_PartialColumnResult _parsePartialColumnObject(_JsonCursor cursor, int colIdx) {
  if (cursor.isEof || cursor.peek != 0x7B) return const _PartialColumnResult();
  cursor.pos++; // consume '{'

  String? colId;
  String? colTitle;
  List<Map<String, Object?>> steps = const [];
  String? pendingTitle;

  while (!cursor.isEof) {
    cursor.skipWsAndCommas();
    if (cursor.isEof || cursor.peek == 0x7D) break;

    final key = cursor.readStringValue();
    if (key == null) break;

    cursor.skipWs();
    if (cursor.isEof || cursor.peek != 0x3A) break;
    cursor.pos++;
    cursor.skipWs();
    if (cursor.isEof) break;

    switch (key) {
      case 'id':
        final v = cursor.readStringOrSkip();
        if (v != null) colId = _str(v);
      case 'title':
        final v = cursor.readStringOrSkip();
        if (v != null) colTitle = _str(v);
      case 'steps' || 'cards':
        if (cursor.peek == 0x5B) {
          final res = _parseStreamingStepsArray(cursor);
          steps = res.steps;
          if (res.pendingStepTitle != null) pendingTitle = res.pendingStepTitle;
          if (res.truncated) {
            cursor.pos = cursor.length;
          }
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      default:
        if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
    }
  }

  return _PartialColumnResult(
    column: steps.isEmpty
        ? null
        : _RawColumn(
            id: colId ?? 'c${colIdx + 1}',
            title: colTitle ?? '第 ${colIdx + 1} 栏',
            steps: steps,
          ),
    pendingStepTitle: pendingTitle,
  );
}

final class _StreamingStepsResult {
  const _StreamingStepsResult({
    required this.steps,
    required this.truncated,
    this.pendingStepTitle,
  });

  final List<Map<String, Object?>> steps;
  final bool truncated;
  final String? pendingStepTitle;
}

_StreamingStepsResult _parseStreamingStepsArray(_JsonCursor cursor) {
  cursor.pos++; // consume '['
  final steps = <Map<String, Object?>>[];
  String? pendingTitle;

  while (!cursor.isEof && steps.length < _maxStepsPerColumn) {
    cursor.skipWsAndCommas();
    if (cursor.isEof) {
      return _StreamingStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek == 0x5D) {
      cursor.pos++; // consume ']'
      return _StreamingStepsResult(steps: steps, truncated: false, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek != 0x7B) {
      if (!cursor.skipValue()) {
        return _StreamingStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
      }
      continue;
    }

    final stepStart = cursor.pos;
    final stepSlice = cursor.readBalancedBlock();
    if (stepSlice != null) {
      try {
        final decoded = jsonDecode(stepSlice);
        if (decoded is Map) {
          steps.add(Map<String, Object?>.from(decoded));
        }
      } on FormatException {
        // Ignore malformed single step object and continue scanning subsequent steps.
      }
      continue;
    }

    // Current step object is incomplete: inspect its top-level keys for a completed `"title"`.
    pendingTitle = _extractPendingTitle(cursor.source, stepStart);
    return _StreamingStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
  }

  return _StreamingStepsResult(steps: steps, truncated: cursor.isEof, pendingStepTitle: pendingTitle);
}

/// Scans top-level keys of an unclosed step JSON object starting at [objStart]
/// to return its completed `"title"` string, ignoring nested objects like `lab`/`ui`.
String? _extractPendingTitle(String source, int objStart) {
  final cursor = _JsonCursor(source, objStart);
  if (cursor.isEof || cursor.peek != 0x7B) return null;
  cursor.pos++; // consume '{'

  while (!cursor.isEof) {
    cursor.skipWsAndCommas();
    if (cursor.isEof || cursor.peek == 0x7D) return null;

    final key = cursor.readStringValue();
    if (key == null) return null;

    cursor.skipWs();
    if (cursor.isEof || cursor.peek != 0x3A) return null;
    cursor.pos++;
    cursor.skipWs();
    if (cursor.isEof) return null;

    if (key == 'title') {
      if (cursor.peek == 0x22) {
        return _str(cursor.readStringValue());
      }
      if (!cursor.skipValue()) return null;
    } else if (key == 'step' && cursor.peek == 0x7B) {
      // Support NDJSON step wrapper: `{"type":"step","step":{"title":"...", ...`
      final nested = _extractPendingTitle(source, cursor.pos);
      if (nested != null) return nested;
      if (!cursor.skipValue()) return null;
    } else {
      if (!cursor.skipValue()) return null;
    }
  }
  return null;
}

/// Parses NDJSON line/object stream mode where each JSON object is a header, column, step, or done event.
EduBoardStreamSnapshot? _parseNdjsonStream(
  String source, {
  required String? fallbackId,
  required String? legacyFallbackId,
  required bool isFenceClosed,
}) {
  final cursor = _JsonCursor(source);
  String? docId;
  String? docTitle;
  String? subject;
  String? ledgerKey;
  String? revealRaw;
  var sawDone = false;
  String? pendingTitle;

  final colOrder = <String>[];
  final colTitles = <String, String>{};
  final colSteps = <String, List<Map<String, Object?>>>{};
  String? currentColId;

  String ensureColumn(String? requestedId, String? requestedTitle) {
    final id = requestedId ?? currentColId ?? 'c1';
    if (!colSteps.containsKey(id)) {
      if (colOrder.length >= _maxColumns) {
        return colOrder.last;
      }
      colOrder.add(id);
      colSteps[id] = <Map<String, Object?>>[];
      colTitles[id] = requestedTitle ?? (id == 'c1' ? (docTitle ?? '第 1 栏') : '第 ${colOrder.length} 栏');
    } else if (requestedTitle != null) {
      colTitles[id] = requestedTitle;
    }
    currentColId = id;
    return id;
  }

  while (!cursor.isEof) {
    cursor.skipWs();
    if (cursor.isEof) break;

    if (cursor.peek != 0x7B) {
      // Skip to next newline if stray non-object text appears between NDJSON lines.
      final nextNl = source.indexOf('\n', cursor.pos);
      if (nextNl == -1) break;
      cursor.pos = nextNl + 1;
      continue;
    }

    final objStart = cursor.pos;
    final slice = cursor.readBalancedBlock();
    if (slice == null) {
      // Trailing incomplete NDJSON line.
      pendingTitle = _extractPendingTitle(source, objStart);
      break;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(slice);
    } on FormatException {
      continue;
    }
    if (decoded is! Map) continue;
    final map = Map<String, Object?>.from(decoded);
    final kindTag = (_str(map['type'] ?? map['event'] ?? map['op']) ?? '').toLowerCase();

    if (kindTag == 'done' || kindTag == 'end' || kindTag == 'complete' || map['done'] == true) {
      sawDone = true;
      continue;
    }

    if (kindTag == 'header' || kindTag == 'meta' || kindTag == 'board' || kindTag == 'init' || kindTag == 'doc') {
      final meta = map['board'] is Map ? Map<String, Object?>.from(map['board']! as Map) : map;
      docId = _str(meta['id']) ?? docId;
      docTitle = _str(meta['title']) ?? docTitle;
      subject = _str(meta['subject']) ?? subject;
      ledgerKey = _str(meta['ledgerKey'] ?? meta['key']) ?? ledgerKey;
      revealRaw = _str(meta['reveal']) ?? revealRaw;
      // Update default c1 title if created before header.
      if (docTitle != null && colTitles['c1'] == '第 1 栏') {
        colTitles['c1'] = docTitle;
      }
      continue;
    }

    if (kindTag == 'column' || kindTag == 'col' || map['column'] is Map) {
      final cm = map['column'] is Map ? Map<String, Object?>.from(map['column']! as Map) : map;
      final cid = ensureColumn(_str(cm['id']) ?? 'c${colOrder.length + 1}', _str(cm['title']));
      final inlineSteps = cm['steps'] ?? cm['cards'];
      if (inlineSteps is List) {
        final bucket = colSteps[cid]!;
        for (final item in inlineSteps) {
          if (bucket.length >= _maxStepsPerColumn) break;
          if (item is Map) bucket.add(Map<String, Object?>.from(item));
        }
      }
      continue;
    }

    // Step object (explicitly tagged or bare step with content).
    final stepPayload = map['step'] is Map ? Map<String, Object?>.from(map['step']! as Map) : map;
    if (kindTag == 'step' || _looksLikeStepMap(stepPayload)) {
      final cid = ensureColumn(
        _str(map['columnId'] ?? map['column_id'] ?? map['column']),
        _str(map['columnTitle'] ?? map['column_title']),
      );
      final bucket = colSteps[cid]!;
      if (bucket.length < _maxStepsPerColumn) {
        bucket.add(stepPayload);
      }
      continue;
    }

    // Untagged header line (e.g. `{"title":"微积分","subject":"高数","reveal":"step"}`).
    if (map.containsKey('title') || map.containsKey('subject') || map.containsKey('ledgerKey') || map.containsKey('reveal')) {
      docId = _str(map['id']) ?? docId;
      docTitle = _str(map['title']) ?? docTitle;
      subject = _str(map['subject']) ?? subject;
      ledgerKey = _str(map['ledgerKey'] ?? map['key']) ?? ledgerKey;
      revealRaw = _str(map['reveal']) ?? revealRaw;
    }
  }

  final effectiveTitle = docTitle ?? '互动白板';
  final rawColumns = <_RawColumn>[
    for (final cid in colOrder)
      if (colSteps[cid]!.isNotEmpty)
        _RawColumn(
          id: cid,
          title: colTitles[cid] ?? effectiveTitle,
          steps: colSteps[cid]!,
        ),
  ];

  final doc = _buildDoc(
    docId: docId,
    fallbackId: fallbackId,
    legacyFallbackId: legacyFallbackId,
    title: effectiveTitle,
    subject: subject,
    ledgerKey: ledgerKey,
    revealStepByStep: (revealRaw ?? 'step').toLowerCase() != 'all',
    rawColumns: rawColumns,
  );
  if (doc == null) return null;

  final isComplete = isFenceClosed || sawDone;
  return EduBoardStreamSnapshot(
    doc: doc,
    isComplete: isComplete,
    completedStepCount: doc.steps.length,
    pendingStepTitle: isComplete ? null : pendingTitle,
  );
}

bool _looksLikeStepMap(Map<String, Object?> m) {
  return _str(m['body'] ?? m['text']) != null ||
      _str(m['formula'] ?? m['latex']) != null ||
      m['lab'] is Map ||
      m['ui'] is Map ||
      (m['closedBook'] ?? m['closed_book'] ?? m['retest']) is Map;
}

/// Constructs an [EduBoardDoc] using the exact same rules and defaults as [parseEduBoard].
EduBoardDoc? _buildDoc({
  required String? docId,
  required String? fallbackId,
  required String? legacyFallbackId,
  required String title,
  required String? subject,
  required String? ledgerKey,
  required bool revealStepByStep,
  required List<_RawColumn> rawColumns,
}) => parseEduBoardMap({
  'id': ?docId,
  'title': title,
  'subject': ?subject,
  'ledgerKey': ?ledgerKey,
  'reveal': revealStepByStep ? 'step' : 'all',
  'columns': [
    for (final col in rawColumns) {'id': col.id, 'title': col.title, 'steps': col.steps},
  ],
}, fallbackId: fallbackId, legacyFallbackId: legacyFallbackId);

/// String-aware, escape-safe balanced-brace cursor for partial JSON streams.
final class _JsonCursor {
  _JsonCursor(this.source, [this.pos = 0]);

  final String source;
  int pos;

  int get length => source.length;
  bool get isEof => pos >= source.length;
  int get peek => source.codeUnitAt(pos);

  void skipWs() {
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        pos++;
      } else {
        break;
      }
    }
  }

  void skipWsAndCommas() {
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2C) {
        pos++;
      } else {
        break;
      }
    }
  }

  /// Reads a complete JSON string literal starting at [pos], returning its decoded value,
  /// or `null` if truncated or malformed.
  String? readStringValue() {
    if (isEof || peek != 0x22) return null;
    final start = pos;
    var i = pos + 1;
    while (i < source.length) {
      final c = source.codeUnitAt(i);
      if (c == 0x5C) {
        // Escaped character (`\"`, `\\`, `\n`, `\uXXXX`, etc.)
        if (i + 1 >= source.length) return null;
        i += 2;
        continue;
      }
      if (c == 0x22) {
        final raw = source.substring(start, i + 1);
        pos = i + 1;
        try {
          final decoded = jsonDecode(raw);
          return decoded is String ? decoded : null;
        } on FormatException {
          return null;
        }
      }
      i++;
    }
    return null;
  }

  /// Reads a string if next token is `"`; otherwise skips the value so scanning can continue.
  String? readStringOrSkip() {
    if (isEof) return null;
    if (peek == 0x22) {
      return readStringValue();
    }
    skipValue();
    return null;
  }

  /// Scans a complete balanced `{...}` or `[...]` block starting at [pos], ignoring
  /// braces/brackets inside JSON string literals and respecting backslash escapes.
  /// Returns the exact substring if complete and advances [pos]; returns `null` if
  /// unclosed/malformed (leaving [pos] unchanged).
  String? readBalancedBlock() {
    if (isEof) return null;
    final open = peek;
    if (open != 0x7B && open != 0x5B) return null;

    final start = pos;
    var depth = 0;
    var inString = false;
    var escaped = false;

    for (var i = pos; i < source.length; i++) {
      final c = source.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == 0x5C) {
          escaped = true;
        } else if (c == 0x22) {
          inString = false;
        }
        continue;
      }

      if (c == 0x22) {
        inString = true;
      } else if (c == 0x7B || c == 0x5B) {
        depth++;
      } else if (c == 0x7D || c == 0x5D) {
        depth--;
        if (depth == 0) {
          pos = i + 1;
          return source.substring(start, pos);
        }
        if (depth < 0) return null;
      }
    }
    return null;
  }

  /// Skips one complete JSON value (object, array, string, or primitive).
  /// Returns `false` if the value is truncated at EOF or malformed.
  bool skipValue() {
    skipWs();
    if (isEof) return false;
    final c = peek;
    if (c == 0x22) {
      return readStringValue() != null;
    }
    if (c == 0x7B || c == 0x5B) {
      return readBalancedBlock() != null;
    }
    // Primitive literal (number, true, false, null): read until structural delimiter.
    final start = pos;
    while (pos < source.length) {
      final ch = source.codeUnitAt(pos);
      if (ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D || ch == 0x2C || ch == 0x7D || ch == 0x5D) {
        return pos > start;
      }
      pos++;
    }
    // Reached EOF inside primitive without closing delimiter — treat as truncated.
    return false;
  }
}

String? _str(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  return s.isEmpty ? null : s;
}
