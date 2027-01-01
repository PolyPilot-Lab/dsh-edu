// Pure-Dart TimeRef cue synchronizer (PolyPilot-Classroom style) that maps
// dynamic whiteboard cues (`EduBoardCue`) onto Microsoft Edge TTS
// `WordBoundary` millisecond timestamps — with graceful staggered/proportional
// fallback when word boundaries are unavailable (e.g. system TTS or offline).
// Kept in lib/board/ with zero lib/ui/ imports.

import 'dart:math' as math;

import '../speech/edge_tts.dart';
import 'edu_board_cue.dart';

/// Resolved playback timestamp at which a dynamic whiteboard [cue] should fire.
final class EduCueTiming {
  const EduCueTiming({
    required this.cue,
    required this.triggerMs,
    required this.matchedPhrase,
  });

  /// The whiteboard annotation or camera cue to trigger.
  final EduBoardCue cue;

  /// Milliseconds from the start of audio playback when [cue] should trigger.
  final int triggerMs;

  /// True when [triggerMs] was aligned to a spoken phrase in [EdgeWordBoundary]
  /// timestamps; false when derived from proportional/staggered fallback.
  final bool matchedPhrase;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduCueTiming &&
          other.cue == cue &&
          other.triggerMs == triggerMs &&
          other.matchedPhrase == matchedPhrase;

  @override
  int get hashCode => Object.hash(cue, triggerMs, matchedPhrase);

  @override
  String toString() => 'EduCueTiming(${cue.id}, ${triggerMs}ms, matched=$matchedPhrase)';
}

final _keepLetterOrDigitRe = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _asciiOnlyRe = RegExp(r'^[a-z0-9]+$');
final _clauseSplitRe = RegExp(r'[,，。！？!?：:；;、|/\\—()（）\[\]【】「」『』\n]+');
final _whitespaceSplitRe = RegExp(r'\s+');

String _normalizeForMatch(String input) {
  if (input.isEmpty) return '';
  final buf = StringBuffer();
  for (final match in _keepLetterOrDigitRe.allMatches(input)) {
    buf.write(match.group(0)!.toLowerCase());
  }
  return buf.toString();
}

/// Flattened, punctuation-stripped view of [EdgeWordBoundary] tokens where every
/// normalized character maps back to its exact (or intra-token interpolated) ms
/// timestamp and token-boundary flags.
final class _BoundaryTranscript {
  _BoundaryTranscript._(
    this.text,
    this.charTimeMs,
    this.isTokenStart,
    this.isTokenEnd,
    this.totalDurationMs,
  );

  factory _BoundaryTranscript.from(List<EdgeWordBoundary> boundaries) {
    final buf = StringBuffer();
    final times = <int>[];
    final starts = <bool>[];
    final ends = <bool>[];
    var maxEndMs = 0;

    for (final b in boundaries) {
      if (b.endMs > maxEndMs) maxEndMs = b.endMs;
      final norm = _normalizeForMatch(b.text);
      if (norm.isEmpty) continue;
      final len = norm.length;
      for (var i = 0; i < len; i++) {
        buf.write(norm[i]);
        final ms = len > 1 ? b.offsetMs + (b.durationMs * i / len).round() : b.offsetMs;
        times.add(ms < 0 ? 0 : ms);
        starts.add(i == 0);
        ends.add(i == len - 1);
      }
    }
    return _BoundaryTranscript._(buf.toString(), times, starts, ends, maxEndMs);
  }

  final String text;
  final List<int> charTimeMs;
  final List<bool> isTokenStart;
  final List<bool> isTokenEnd;
  final int totalDurationMs;

  bool get isEmpty => text.isEmpty;

  /// Finds [needle] (already normalized) in [text], preferring matches at or
  /// after [searchFrom] and preferring token-start alignments for ASCII terms.
  /// Returns `(triggerMs, matchEndIndex)` or null if unmatched.
  ({int triggerMs, int endIndex})? find(String needle, {int searchFrom = 0}) {
    if (needle.isEmpty || text.isEmpty) return null;
    final isAscii = _asciiOnlyRe.hasMatch(needle);
    final requireWholeToken = isAscii && needle.length == 1;

    int? search(int start, {required bool requireTokenStart}) {
      var from = start.clamp(0, text.length);
      while (from <= text.length - needle.length) {
        final idx = text.indexOf(needle, from);
        if (idx < 0) return null;
        final endIdx = idx + needle.length - 1;
        final okStart = !requireTokenStart || isTokenStart[idx];
        final okEnd = !requireWholeToken || isTokenEnd[endIdx];
        if (okStart && okEnd) return idx;
        from = idx + 1;
      }
      return null;
    }

    int? matchIdx;
    // 1. Prefer monotone match aligned on a token start (at or after searchFrom).
    if (searchFrom > 0) {
      matchIdx = search(searchFrom, requireTokenStart: true);
    }
    // 2. Otherwise try token-start match from the beginning.
    matchIdx ??= search(0, requireTokenStart: true);
    // 3. For non-single-char-ASCII needles, allow mid-token substring match
    //    (e.g. a Chinese keyword inside a multi-character Edge word token).
    if (matchIdx == null && !requireWholeToken) {
      if (searchFrom > 0) {
        matchIdx = search(searchFrom, requireTokenStart: false);
      }
      matchIdx ??= search(0, requireTokenStart: false);
    }

    if (matchIdx == null) return null;
    return (
      triggerMs: charTimeMs[matchIdx],
      endIndex: matchIdx + needle.length,
    );
  }
}

/// Extracts candidate normalized search terms from a cue's `note`, ordered from
/// most specific (full phrase, then punctuation-delimited clauses, then words)
/// to least specific. Spoken-math forms are preferred before raw fallback terms
/// so LaTeX/formula notes (`\frac{a}{b}`, `f'(1)=2`, `x^2`) align against TTS
/// word boundaries without getting torn apart by punctuation splitting.
List<String> _noteCandidateTerms(String note) {
  final out = <String>[];
  final seen = <String>{};

  void addIfValid(String raw, {required int minNonAsciiLen, required int minAsciiLen}) {
    final norm = _normalizeForMatch(raw);
    if (norm.isEmpty) return;
    final minLen = _asciiOnlyRe.hasMatch(norm) ? minAsciiLen : minNonAsciiLen;
    if (norm.length < minLen) return;
    if (seen.add(norm)) out.add(norm);
  }

  void collect(String source) {
    // 1. Entire normalized note.
    addIfValid(source, minNonAsciiLen: 1, minAsciiLen: 2);

    // 2. Punctuation-delimited clauses (longer clauses first so e.g.
    //    "Tip: negative sign" matches "negativesign" before "tip").
    final clauses = source
        .split(_clauseSplitRe)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    clauses.sort((a, b) => _normalizeForMatch(b).length.compareTo(_normalizeForMatch(a).length));
    for (final clause in clauses) {
      addIfValid(clause, minNonAsciiLen: 2, minAsciiLen: 3);
    }

    // 3. Individual whitespace-separated keywords (longer words first).
    final words = <String>[];
    for (final clause in clauses) {
      for (final word in clause.split(_whitespaceSplitRe)) {
        if (word.isNotEmpty) words.add(word);
      }
    }
    words.sort((a, b) => _normalizeForMatch(b).length.compareTo(_normalizeForMatch(a).length));
    for (final word in words) {
      addIfValid(word, minNonAsciiLen: 2, minAsciiLen: 3);
    }
  }

  final spokenNote = cleanSpokenMathWithMap(note).spoken;
  if (spokenNote.isNotEmpty) collect(spokenNote);
  if (spokenNote != note) collect(note);

  return out;
}

/// True when `[wStart, wEnd)` cuts strictly inside a non-empty spoken segment
/// (e.g. matching `"2"` inside `"^2" -> "的平方"`), which would mis-project onto
/// a rewritten word instead of a standalone occurrence.
bool _splitsSpokenSegment(SpokenMathMap map, int wStart, int wEnd) {
  for (final seg in map.segments) {
    if (seg.writtenEnd <= wStart) continue;
    if (seg.writtenStart >= wEnd) break;
    if (seg.spokenEnd <= seg.spokenStart) continue;
    if ((seg.writtenStart < wStart && wStart < seg.writtenEnd) ||
        (seg.writtenStart < wEnd && wEnd < seg.writtenEnd)) {
      return true;
    }
  }
  return false;
}

/// Projects clean occurrences of written [phrase] in `map.written` onto their
/// spoken slices in `map.spoken`, preferring occurrences at or after [searchFrom].
Iterable<({String spokenSlice, int writtenEnd})> _projectWrittenPhrase(
  SpokenMathMap map,
  String phrase, {
  required int searchFrom,
}) sync* {
  if (phrase.isEmpty || map.segments.isEmpty) return;
  final written = map.written;

  Iterable<({String spokenSlice, int writtenEnd})> scan(int start, int limit) sync* {
    var from = start.clamp(0, written.length);
    while (from < limit) {
      final idx = written.indexOf(phrase, from);
      if (idx < 0 || idx >= limit) break;
      final end = idx + phrase.length;
      if (!_splitsSpokenSegment(map, idx, end)) {
        final range = map.writtenRangeToSpoken(idx, end);
        if (range.end > range.start) {
          yield (
            spokenSlice: map.spoken.substring(range.start, range.end),
            writtenEnd: end,
          );
        }
      }
      from = idx + 1;
    }
  }

  final clampedStart = searchFrom.clamp(0, written.length);
  yield* scan(clampedStart, written.length);
  if (clampedStart > 0) {
    yield* scan(0, clampedStart);
  }
}

/// Resolves exact millisecond trigger timestamps for each cue in [cues].
///
/// When [boundaries] are available from Microsoft Edge TTS, matches
/// `cuePhrases[cue.id]`, `cue.word`, or keywords from `cue.note` against the
/// concatenated, punctuation-insensitive [EdgeWordBoundary] transcript. Raw
/// written math phrases (e.g. `f'(1)=2`, `\frac{a}{b}`, `x^2`) are projected
/// through [spokenMap] (or `cleanSpokenMathWithMap`) onto their spoken Chinese
/// form before matching. When [boundaries] are empty (e.g. system TTS or
/// offline fallback) or a cue cannot be matched, falls back gracefully to
/// proportional / staggered timing based on [fallbackStartMs] and
/// [fallbackStaggerMs].
List<EduCueTiming> resolveCueTimings({
  required List<EduBoardCue> cues,
  required String spokenText,
  required List<EdgeWordBoundary> boundaries,
  Map<String, String> cuePhrases = const {},
  SpokenMathMap? spokenMap,
  int fallbackStartMs = 450,
  int fallbackStaggerMs = 550,
}) {
  if (cues.isEmpty) return const [];

  final safeStartMs = math.max(0, fallbackStartMs);
  final safeStaggerMs = math.max(0, fallbackStaggerMs);

  // Offline / system TTS fallback: no word timestamps available.
  if (boundaries.isEmpty) {
    return [
      for (var i = 0; i < cues.length; i++)
        EduCueTiming(
          cue: cues[i],
          triggerMs: safeStartMs + i * safeStaggerMs,
          matchedPhrase: false,
        ),
    ];
  }

  final transcript = _BoundaryTranscript.from(boundaries);
  final totalMs = transcript.totalDurationMs;
  final mathMap = spokenMap ?? cleanSpokenMathWithMap(spokenText);
  final effectiveSpoken = mathMap.spoken.isNotEmpty ? mathMap.spoken : spokenText;
  final normSpoken = _normalizeForMatch(effectiveSpoken);

  int fallbackMsFor(int index, String? rawHint) {
    // If the cue's phrase exists in spokenText (even when missing from
    // boundaries), estimate its proportional offset along totalMs.
    if (totalMs > 0 && normSpoken.isNotEmpty && rawHint != null && rawHint.isNotEmpty) {
      final cleanedHint = cleanSpokenMathWithMap(rawHint).spoken;
      final candidates = [
        _normalizeForMatch(cleanedHint),
        if (cleanedHint != rawHint) _normalizeForMatch(rawHint),
      ];
      for (final normHint in candidates) {
        if (normHint.length < 2) continue;
        final pos = normSpoken.indexOf(normHint);
        if (pos >= 0) {
          return (totalMs * pos / normSpoken.length).round().clamp(0, totalMs);
        }
      }
    }
    final staggered = safeStartMs + index * safeStaggerMs;
    if (totalMs <= 0) return staggered;
    final maxStaggered = safeStartMs + (cues.length - 1) * safeStaggerMs;
    if (maxStaggered <= totalMs) return staggered;
    return (totalMs * (index + 0.5) / cues.length).round().clamp(0, totalMs);
  }

  final results = <EduCueTiming>[];
  var cursor = 0;
  var writtenCursor = 0;

  ({int triggerMs, int endIndex})? matchPhrase(String rawPhrase) {
    // 1. Project exact written spans through spokenMap when math was rewritten,
    //    preserving context-sensitive rewrites (e.g. x^2 inside x^20 vs x^2).
    if (mathMap.segments.isNotEmpty) {
      for (final projected in _projectWrittenPhrase(mathMap, rawPhrase, searchFrom: writtenCursor)) {
        final normProjected = _normalizeForMatch(projected.spokenSlice);
        if (normProjected.isEmpty) continue;
        final hit = transcript.find(normProjected, searchFrom: cursor);
        if (hit != null) {
          writtenCursor = math.max(writtenCursor, projected.writtenEnd);
          return hit;
        }
      }
    }

    // 2. Clean raw written math directly into spoken form and match transcript.
    final cleaned = cleanSpokenMathWithMap(rawPhrase).spoken;
    final normCleaned = _normalizeForMatch(cleaned);
    if (normCleaned.isNotEmpty) {
      final hit = transcript.find(normCleaned, searchFrom: cursor);
      if (hit != null) return hit;
    }

    // 3. Fallback to raw normalized form when boundaries kept literal symbols.
    final normRaw = _normalizeForMatch(rawPhrase);
    if (normRaw.isNotEmpty && normRaw != normCleaned) {
      return transcript.find(normRaw, searchFrom: cursor);
    }
    return null;
  }

  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    final mapPhrase = cuePhrases[cue.id]?.trim();
    final cueWord = cue.word?.trim();
    final explicitPhrase = (mapPhrase != null && mapPhrase.isNotEmpty) ? mapPhrase : cueWord;
    final applyLead = (mapPhrase == null || mapPhrase.isEmpty) && cueWord != null && cueWord.isNotEmpty;
    ({int triggerMs, int endIndex})? hit;

    if (explicitPhrase != null && explicitPhrase.isNotEmpty) {
      hit = matchPhrase(explicitPhrase);
    } else if (cue.note case final note? when note.trim().isNotEmpty) {
      final trimmedNote = note.trim();
      if (mathMap.segments.isNotEmpty) {
        for (final projected in _projectWrittenPhrase(mathMap, trimmedNote, searchFrom: writtenCursor)) {
          final normProjected = _normalizeForMatch(projected.spokenSlice);
          if (normProjected.isEmpty) continue;
          hit = transcript.find(normProjected, searchFrom: cursor);
          if (hit != null) {
            writtenCursor = math.max(writtenCursor, projected.writtenEnd);
            break;
          }
        }
      }
      if (hit == null) {
        for (final term in _noteCandidateTerms(trimmedNote)) {
          hit = transcript.find(term, searchFrom: cursor);
          if (hit != null) break;
        }
      }
    }

    if (hit != null) {
      cursor = math.max(cursor, hit.endIndex);
      final triggerMs = applyLead ? math.max(0, hit.triggerMs + cue.leadMs) : hit.triggerMs;
      results.add(
        EduCueTiming(
          cue: cue,
          triggerMs: triggerMs,
          matchedPhrase: true,
        ),
      );
    } else {
      results.add(
        EduCueTiming(
          cue: cue,
          triggerMs: fallbackMsFor(i, explicitPhrase ?? cue.note),
          matchedPhrase: false,
        ),
      );
    }
  }

  return results;
}

/// Computes smooth `0.0..1.0` writing/reading progress at [elapsedMs],
/// synchronized to [boundaries] when present or falling back to linear progress
/// against [totalDurationMs] when [boundaries] is empty.
double progressAtMs(
  int elapsedMs,
  List<EdgeWordBoundary> boundaries, {
  required int totalDurationMs,
}) {
  if (elapsedMs <= 0) return 0.0;

  if (boundaries.isEmpty) {
    if (totalDurationMs <= 0) return 0.0;
    return (elapsedMs / totalDurationMs).clamp(0.0, 1.0);
  }

  var totalWeight = 0.0;
  var completedWeight = 0.0;
  var maxEndMs = 0;

  for (final b in boundaries) {
    final weight = math.max(1, b.text.trim().length).toDouble();
    totalWeight += weight;
    if (b.endMs > maxEndMs) maxEndMs = b.endMs;

    if (elapsedMs <= b.offsetMs) {
      continue;
    }
    if (b.durationMs <= 0 || elapsedMs >= b.endMs) {
      completedWeight += weight;
    } else {
      completedWeight += weight * ((elapsedMs - b.offsetMs) / b.durationMs);
    }
  }

  if (totalWeight <= 0) {
    if (totalDurationMs <= 0) return 0.0;
    return (elapsedMs / totalDurationMs).clamp(0.0, 1.0);
  }
  if (maxEndMs > 0 && elapsedMs >= maxEndMs) return 1.0;
  return (completedWeight / totalWeight).clamp(0.0, 1.0);
}
