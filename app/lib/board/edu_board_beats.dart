// Pure-Dart block/beat-level voice anchor engine for whiteboard step cards.
// Resolves per-slot reveal windows (`title`, `formula`, `body`, `why`, `lab`)
// against TTS word boundaries using explicit `step.blockPhrases` plus
// conservative heuristic matching, and maps linear audio progress via
// piecewise-monotonic interpolation so blocks reveal as the narrator reaches them.
// Kept in lib/board/ with zero lib/ui/ imports.

import 'dart:math' as math;

import '../speech/edge_tts.dart';
import 'edu_board_cue.dart';
import 'edu_board_model.dart';

/// Revealable content slots inside a single [EduBoardStep] card.
enum EduBoardBeatSlot {
  title,
  formula,
  body,
  why,
  lab;

  static EduBoardBeatSlot? parse(String? raw) {
    if (raw == null) return null;
    return switch (raw.trim().toLowerCase()) {
      'title' || 'heading' => EduBoardBeatSlot.title,
      'formula' || 'latex' || 'equation' || 'eq' => EduBoardBeatSlot.formula,
      'body' || 'text' || 'prose' => EduBoardBeatSlot.body,
      'why' || 'reason' || 'tip' => EduBoardBeatSlot.why,
      'lab' || 'ui' || 'interactive' || 'plot' || 'graph' => EduBoardBeatSlot.lab,
      _ => null,
    };
  }
}

/// Normalized `[startRatio, endRatio]` reveal window for one [slot] within `[0, 1]`.
final class EduBoardBeatWindow {
  const EduBoardBeatWindow({
    required this.slot,
    required this.startRatio,
    required this.endRatio,
    required this.matchedPhrase,
    this.anchorMs,
  });

  final EduBoardBeatSlot slot;
  final double startRatio;
  final double endRatio;

  /// True when [startRatio] came from a spoken boundary match rather than proportional fallback.
  final bool matchedPhrase;

  /// Resolved spoken timestamp in ms when [matchedPhrase] is true.
  final int? anchorMs;

  /// Local `0.0..1.0` reveal progress of this slot at linear step progress [ratio].
  double progressAt(double ratio) {
    if (ratio >= 1.0) return 1.0;
    if (ratio <= startRatio) return 0.0;
    final span = endRatio - startRatio;
    if (span <= 1e-6) return ratio >= startRatio ? 1.0 : 0.0;
    return ((ratio - startRatio) / span).clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardBeatWindow &&
          other.slot == slot &&
          other.startRatio == startRatio &&
          other.endRatio == endRatio &&
          other.matchedPhrase == matchedPhrase &&
          other.anchorMs == anchorMs;

  @override
  int get hashCode => Object.hash(slot, startRatio, endRatio, matchedPhrase, anchorMs);

  @override
  String toString() =>
      'EduBoardBeatWindow(${slot.name}, [${startRatio.toStringAsFixed(3)}, ${endRatio.toStringAsFixed(3)}], '
      'matched=$matchedPhrase, anchorMs=$anchorMs)';
}

/// Resolved beat-anchored reveal timeline for one [EduBoardStep].
final class EduBoardBeatTimeline {
  const EduBoardBeatTimeline({
    required this.orderedSlots,
    required this.windows,
    required this.defaultWindows,
    required this.hasMatchedBeats,
    required this.totalAudioMs,
  });

  /// Present slots in resolved reveal order.
  final List<EduBoardBeatSlot> orderedSlots;

  /// Voice-anchored reveal windows keyed by present slot.
  final Map<EduBoardBeatSlot, EduBoardBeatWindow> windows;

  /// Baseline weight-proportional windows matching `EduBoardCard`'s default weights.
  final Map<EduBoardBeatSlot, EduBoardBeatWindow> defaultWindows;

  /// True when at least one slot anchored onto a spoken boundary.
  final bool hasMatchedBeats;

  /// Effective total audio duration in milliseconds.
  final int totalAudioMs;

  /// An authored visual beat emphasizes an already usable experiment. It
  /// never gates mounting or changes a parameter.
  double labEmphasis(double linearProgress) {
    final window = windows[EduBoardBeatSlot.lab];
    if (window == null || !window.matchedPhrase) return 0;
    final progress = window.progressAt(linearProgress);
    return progress == 1 ? 0 : math.sin(math.pi * progress);
  }

  /// Reveal progress `0.0..1.0` for [slot] at linear audio/write progress [linearProgress],
  /// or `null` when [slot] is absent from this timeline.
  double? progressFor(EduBoardBeatSlot slot, double linearProgress) =>
      windows[slot]?.progressAt(linearProgress);
}

final _keepLetterOrDigitRe = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _asciiOnlyRe = RegExp(r'^[a-z0-9]+$');
final _hasLetterAndDigitRe = RegExp(r'(?=.*[a-z])(?=.*[0-9])');
final _clauseSplitRe = RegExp(r'[,，。！？!?：:；;、|/\\—()（）\[\]【】「」『』\n]+');
final _formulaSplitRe = RegExp(r'[,，。；;\\]+|\\quad|\\qquad');
final _whitespaceRe = RegExp(r'\s+');

String _normalize(String input) {
  if (input.isEmpty) return '';
  final buf = StringBuffer();
  for (final m in _keepLetterOrDigitRe.allMatches(input)) {
    buf.write(m.group(0)!.toLowerCase());
  }
  return buf.toString();
}

String _expandMathOperators(String input) => input
    .replaceAll('=', ' 等于 ')
    .replaceAll('+', ' 加 ')
    .replaceAll(RegExp(r'(?<=[A-Za-z0-9\)\}\u4e00-\u9fff])\s*-\s*(?=[A-Za-z0-9\(\{\\])'), ' 减 ');

final class _MatchHit {
  const _MatchHit({required this.triggerMs, required this.startIndex, required this.endIndex});

  final int triggerMs;
  final int startIndex;
  final int endIndex;
}

/// Flattened, punctuation-stripped view of [EdgeWordBoundary] tokens where every
/// normalized character maps back to its (interpolated) millisecond timestamp.
final class _BoundaryIndex {
  _BoundaryIndex._(
    this.text,
    this.charTimeMs,
    this.isTokenStart,
    this.isTokenEnd,
    this.totalDurationMs,
  );

  factory _BoundaryIndex.from(List<EdgeWordBoundary> boundaries) {
    final buf = StringBuffer();
    final times = <int>[];
    final starts = <bool>[];
    final ends = <bool>[];
    var maxEndMs = 0;

    for (final b in boundaries) {
      if (b.endMs > maxEndMs) maxEndMs = b.endMs;
      final norm = _normalize(b.text);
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
    return _BoundaryIndex._(buf.toString(), times, starts, ends, maxEndMs);
  }

  final String text;
  final List<int> charTimeMs;
  final List<bool> isTokenStart;
  final List<bool> isTokenEnd;
  final int totalDurationMs;

  bool get isEmpty => text.isEmpty;

  _MatchHit? find(
    String needle, {
    int searchFrom = 0,
    int? searchEnd,
    bool allowBeforeCursor = false,
  }) {
    if (needle.isEmpty || text.isEmpty) return null;
    final limit = (searchEnd ?? text.length).clamp(0, text.length);
    final isAscii = _asciiOnlyRe.hasMatch(needle);
    final requireWholeToken = isAscii && needle.length == 1;

    int? scan(int start, int endLimit, {required bool requireTokenStart}) {
      var from = start.clamp(0, endLimit);
      final lastStart = endLimit - needle.length;
      while (from <= lastStart) {
        final idx = text.indexOf(needle, from);
        if (idx < 0 || idx > lastStart) return null;
        final endIdx = idx + needle.length - 1;
        final okStart = !requireTokenStart || isTokenStart[idx];
        final okEnd = !requireWholeToken || isTokenEnd[endIdx];
        if (okStart && okEnd) return idx;
        from = idx + 1;
      }
      return null;
    }

    int? idx = scan(searchFrom, limit, requireTokenStart: true);
    if (idx == null && allowBeforeCursor && searchFrom > 0) {
      idx = scan(0, limit, requireTokenStart: true);
    }
    if (idx == null && !requireWholeToken) {
      idx = scan(searchFrom, limit, requireTokenStart: false);
      if (idx == null && allowBeforeCursor && searchFrom > 0) {
        idx = scan(0, limit, requireTokenStart: false);
      }
    }
    if (idx == null) return null;
    return _MatchHit(
      triggerMs: charTimeMs[idx],
      startIndex: idx,
      endIndex: idx + needle.length,
    );
  }

  /// Finds the strongest shared contiguous phrase between [clause] and
  /// `text[searchFrom..searchEnd)`, preferring matches near the start of [clause]
  /// so a multi-sentence block anchors to its opening words rather than its tail.
  _MatchHit? findSharedSubphrase(String clause, {required int searchFrom, required int searchEnd}) {
    final limit = searchEnd.clamp(0, text.length);
    final start = searchFrom.clamp(0, limit);
    if (clause.length < 3 || limit - start < 3) return null;

    final isAscii = _asciiOnlyRe.hasMatch(clause);
    final minLen = isAscii ? 5 : 4;
    if (clause.length < minLen || limit - start < minLen) return null;

    // Prefer a match anchored near the opening of [clause] (first 4 chars) over a
    // slightly longer match buried at the end of the clause.
    _MatchHit? bestOpening;
    var bestOpeningLen = 0;
    _MatchHit? bestAny;
    var bestAnyLen = 0;

    final maxClauseLen = math.min(clause.length, 48);
    for (var i = 0; i <= maxClauseLen - minLen; i++) {
      for (var j = start; j <= limit - minLen; j++) {
        final unit = text.codeUnitAt(j);
        if (clause.codeUnitAt(i) != unit) continue;
        final isAsciiChar = (unit >= 0x30 && unit <= 0x39) || (unit >= 0x61 && unit <= 0x7A);
        if (isAsciiChar && !isTokenStart[j]) continue;
        var len = 1;
        while (i + len < maxClauseLen &&
            j + len < limit &&
            clause.codeUnitAt(i + len) == text.codeUnitAt(j + len)) {
          len++;
        }
        if (len < minLen) continue;
        final hit = _MatchHit(triggerMs: charTimeMs[j], startIndex: j, endIndex: j + len);
        if (i <= 4 && (len > bestOpeningLen || (len == bestOpeningLen && j < bestOpening!.startIndex))) {
          bestOpeningLen = len;
          bestOpening = hit;
        }
        if (len > bestAnyLen || (len == bestAnyLen && j < bestAny!.startIndex)) {
          bestAnyLen = len;
          bestAny = hit;
        }
      }
    }
    return bestOpening ?? bestAny;
  }
}

List<String> _explicitPhraseCandidates(String phrase) {
  final out = <String>[];
  final seen = <String>{};

  void add(String raw, {int minAscii = 1}) {
    final norm = _normalize(raw);
    if (norm.isEmpty) return;
    if (_asciiOnlyRe.hasMatch(norm) && norm.length < minAscii) return;
    if (seen.add(norm)) out.add(norm);
  }

  add(phrase);
  final spoken = cleanSpokenMathForTts(phrase);
  add(spoken);
  final expanded = cleanSpokenMathForTts(_expandMathOperators(phrase));
  add(expanded);

  final clauses = expanded
      .split(_clauseSplitRe)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  clauses.sort((a, b) => _normalize(b).length.compareTo(_normalize(a).length));
  for (final clause in clauses) {
    add(clause, minAscii: 2);
  }
  return out;
}

List<String> _formulaHeuristicCandidates(String formula) {
  final out = <String>[];
  final seen = <String>{};

  void add(String raw) {
    final norm = _normalize(raw);
    if (norm.isEmpty) return;
    final isAscii = _asciiOnlyRe.hasMatch(norm);
    if (isAscii) {
      final minLen = _hasLetterAndDigitRe.hasMatch(norm) ? 2 : 3;
      if (norm.length < minLen) return;
    } else if (norm.length < 2) {
      return;
    }
    if (seen.add(norm)) out.add(norm);
  }

  final expanded = cleanSpokenMathForTts(_expandMathOperators(formula));
  final spoken = cleanSpokenMathForTts(formula);
  add(expanded);
  add(spoken);

  // Sub-expressions separated by comma / \quad / semicolon (longest first).
  final parts = <String>[
    for (final src in [expanded, spoken])
      for (final p in src.split(_formulaSplitRe))
        if (p.trim().isNotEmpty) p.trim(),
  ];
  parts.sort((a, b) => _normalize(b).length.compareTo(_normalize(a).length));
  for (final p in parts) {
    add(p);
  }

  // Left/right sides of equations (e.g. "f撇1" from "f'(1) = 2").
  for (final side in spoken.split('=')) {
    add(side);
  }

  // Distinct spoken math keywords emitted by cleanSpokenMathForTts (e.g. 行列式, 积分, 平方).
  for (final token in spoken.split(_whitespaceRe)) {
    add(token);
  }
  return out;
}

_MatchHit? _matchExplicitPhrase(
  _BoundaryIndex index,
  String phrase, {
  required int searchFrom,
}) {
  for (final candidate in _explicitPhraseCandidates(phrase)) {
    final hit = index.find(candidate, searchFrom: searchFrom, allowBeforeCursor: true);
    if (hit != null) return hit;
  }
  return null;
}

_MatchHit? _matchFormulaHeuristic(
  _BoundaryIndex index,
  String formula, {
  required int searchFrom,
  required int searchEnd,
}) {
  for (final candidate in _formulaHeuristicCandidates(formula)) {
    final hit = index.find(candidate, searchFrom: searchFrom, searchEnd: searchEnd);
    if (hit != null) return hit;
  }
  return null;
}

_MatchHit? _matchProseHeuristic(
  _BoundaryIndex index,
  String text, {
  required int searchFrom,
  required int searchEnd,
}) {
  final expanded = cleanSpokenMathForTts(_expandMathOperators(text));
  final spoken = cleanSpokenMathForTts(text);

  // 1. Direct full-text match (also allows short 2-char Chinese why notes like "对称").
  for (final full in [expanded, spoken]) {
    final norm = _normalize(full);
    if (norm.isEmpty) continue;
    final minLen = _asciiOnlyRe.hasMatch(norm) ? 3 : 2;
    if (norm.length >= minLen) {
      final hit = index.find(norm, searchFrom: searchFrom, searchEnd: searchEnd);
      if (hit != null) return hit;
    }
  }

  // 2. Front-to-back clause match (first 3 clauses) so reveal anchors to the start of the block.
  final clauses = <String>[];
  final seenClauses = <String>{};
  for (final src in [expanded, spoken]) {
    for (final raw in src.split(_clauseSplitRe).take(3)) {
      final norm = _normalize(raw);
      if (norm.isEmpty || !seenClauses.add(norm)) continue;
      final minLen = _asciiOnlyRe.hasMatch(norm) ? 4 : 3;
      if (norm.length >= minLen) clauses.add(norm);
    }
  }
  for (final clause in clauses) {
    final hit = index.find(clause, searchFrom: searchFrom, searchEnd: searchEnd);
    if (hit != null) return hit;
  }

  // 3. Longest/earliest shared subphrase against opening clauses (handles paraphrased speech).
  for (final clause in clauses.take(2)) {
    final hit = index.findSharedSubphrase(clause, searchFrom: searchFrom, searchEnd: searchEnd);
    if (hit != null) return hit;
  }
  return null;
}

/// Computes the exact section reveal weights matching `EduBoardCard`'s default slicing.
Map<EduBoardBeatSlot, double> _slotWeights(EduBoardStep step) {
  final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
  final hasBody = step.body.trim().isNotEmpty;
  final hasWhy = step.why != null && step.why!.trim().isNotEmpty;
  final hasInteractive = step.lab != null || step.uiJson != null;

  return {
    EduBoardBeatSlot.title: 0.18,
    if (hasFormula) EduBoardBeatSlot.formula: 0.34,
    if (hasBody) EduBoardBeatSlot.body: (step.body.trim().runes.length / 22.0).clamp(0.36, 3.20),
    if (hasWhy)
      EduBoardBeatSlot.why: hasFormula
          ? (step.why!.trim().runes.length / 32.0).clamp(0.12, 0.85)
          : (step.why!.trim().runes.length / 32.0).clamp(0.14, 1.10),
    if (hasInteractive) EduBoardBeatSlot.lab: step.lab != null ? 0.26 : 0.16,
  };
}

Map<EduBoardBeatSlot, EduBoardBeatWindow> _buildProportionalWindows(
  List<EduBoardBeatSlot> orderedSlots,
  Map<EduBoardBeatSlot, double> weights,
) {
  final totalWeight = orderedSlots.fold<double>(0.0, (sum, s) => sum + (weights[s] ?? 0.0));
  var cursor = 0.0;
  final out = <EduBoardBeatSlot, EduBoardBeatWindow>{};
  for (var i = 0; i < orderedSlots.length; i++) {
    final slot = orderedSlots[i];
    final start = totalWeight <= 0 ? 0.0 : cursor / totalWeight;
    cursor += weights[slot] ?? 0.0;
    final end = i == orderedSlots.length - 1 ? 1.0 : (totalWeight <= 0 ? 1.0 : cursor / totalWeight);
    out[slot] = EduBoardBeatWindow(
      slot: slot,
      startRatio: start,
      endRatio: end,
      matchedPhrase: false,
    );
  }
  return Map.unmodifiable(out);
}

/// Resolves [step] against TTS word [boundaries] into monotonic per-slot reveal
/// windows for `title`, `formula`, `body`, `why`, and `lab`.
///
/// Explicit `step.blockPhrases` anchors take precedence; unmatched slots fall
/// back to monotonic heuristic matching on the step's formula/prose. When
/// [boundaries] is empty or no slot matches, returns baseline weight-proportional
/// windows with `hasMatchedBeats == false` so offline/visual replay is unchanged.
/// With [followCardOrder], a formula's reason stays next to it and a prediction
/// prompt precedes its gated media. A conflicting spoken anchor may delay a
/// later section, but can never move a section ahead of its spoken phrase.
/// Until [boundariesComplete], only explicit matches establish a timeline.
/// An unresolved anchor and subsequent card sections wait at the end.
EduBoardBeatTimeline resolveStepBeatTimeline(
  EduBoardStep step, {
  required List<EdgeWordBoundary> boundaries,
  int? totalAudioMs,
  int leadMs = 0,
  bool followCardOrder = false,
  bool boundariesComplete = true,
  bool includeEmbeddedUi = true,
}) {
  final weights = _slotWeights(step);
  if (!includeEmbeddedUi && step.lab == null) weights.remove(EduBoardBeatSlot.lab);
  final hasFormula = weights.containsKey(EduBoardBeatSlot.formula);
  final promptFirst = step.predict != null && (hasFormula || weights.containsKey(EduBoardBeatSlot.lab));
  final order = followCardOrder
      ? [
          EduBoardBeatSlot.title,
          if (promptFirst) EduBoardBeatSlot.body,
          EduBoardBeatSlot.formula,
          if (hasFormula) EduBoardBeatSlot.why,
          if (!promptFirst) EduBoardBeatSlot.body,
          if (!hasFormula) EduBoardBeatSlot.why,
          EduBoardBeatSlot.lab,
        ]
      : EduBoardBeatSlot.values;
  final canonicalSlots = order.where(weights.containsKey).toList();

  final index = _BoundaryIndex.from(boundaries);
  final resolvedTotalMs = math.max(totalAudioMs ?? 0, index.totalDurationMs);

  if (boundaries.isEmpty || index.isEmpty || resolvedTotalMs <= 0) {
    final baseline = _buildProportionalWindows(canonicalSlots, weights);
    return EduBoardBeatTimeline(
      orderedSlots: List.unmodifiable(canonicalSlots),
      windows: baseline,
      defaultWindows: baseline,
      hasMatchedBeats: false,
      totalAudioMs: math.max(0, totalAudioMs ?? 0),
    );
  }

  // 1. Resolve explicit `step.blockPhrases` anchors first (respecting author-defined order).
  final explicitPhrases = <EduBoardBeatSlot, String>{};
  for (final entry in step.blockPhrases.entries) {
    final slot = EduBoardBeatSlot.parse(entry.key);
    final phrase = entry.value.trim();
    if (slot != null && weights.containsKey(slot) && phrase.isNotEmpty) {
      explicitPhrases[slot] = phrase;
    }
  }

  final explicitHits = <EduBoardBeatSlot, _MatchHit>{};
  var cursor = 0;
  for (final slot in canonicalSlots) {
    final phrase = explicitPhrases[slot];
    if (phrase == null) continue;
    final hit = _matchExplicitPhrase(index, phrase, searchFrom: cursor);
    if (hit != null) {
      explicitHits[slot] = hit;
      if (hit.endIndex > cursor) cursor = hit.endIndex;
    }
  }

  // Keep `title` first; if non-title explicit phrases appear out of canonical order
  // (e.g. narrator explains `why` before `body`), order those slots by spoken time.
  final orderedSlots = List<EduBoardBeatSlot>.of(canonicalSlots);
  final explicitNonTitleIndices = <int>[
    for (var i = 1; i < orderedSlots.length; i++)
      if (explicitHits.containsKey(orderedSlots[i])) i,
  ];
  if (!followCardOrder && explicitNonTitleIndices.length >= 2) {
    final sortedSlots = [for (final i in explicitNonTitleIndices) orderedSlots[i]]
      ..sort((a, b) => explicitHits[a]!.triggerMs.compareTo(explicitHits[b]!.triggerMs));
    for (var k = 0; k < explicitNonTitleIndices.length; k++) {
      orderedSlots[explicitNonTitleIndices[k]] = sortedSlots[k];
    }
  }

  // 2. Fill remaining unmatched non-title slots via bounded monotonic heuristic matching.
  final matchedHits = <EduBoardBeatSlot, _MatchHit>{...explicitHits};
  var heuristicCursor = explicitHits[EduBoardBeatSlot.title]?.endIndex ?? 0;

  // An earlier chunk may mention a future answer incidentally. Do not
  // replace the author's pending phrase with that heuristic match.
  for (var i = 1; boundariesComplete && i < orderedSlots.length; i++) {
    final slot = orderedSlots[i];
    if (matchedHits[slot] case final existing?) {
      heuristicCursor = math.max(heuristicCursor, existing.endIndex);
      continue;
    }

    // Bound heuristic search before the next already-anchored slot so monotonic order holds.
    var searchEnd = index.text.length;
    for (var j = i + 1; j < orderedSlots.length; j++) {
      if (matchedHits[orderedSlots[j]] case final nextHit?) {
        searchEnd = nextHit.startIndex;
        break;
      }
    }
    if (heuristicCursor >= searchEnd) continue;

    final hit = switch (slot) {
      EduBoardBeatSlot.formula => _matchFormulaHeuristic(
        index,
        step.formula!,
        searchFrom: heuristicCursor,
        searchEnd: searchEnd,
      ),
      EduBoardBeatSlot.body => _matchProseHeuristic(
        index,
        step.body,
        searchFrom: heuristicCursor,
        searchEnd: searchEnd,
      ),
      EduBoardBeatSlot.why => _matchProseHeuristic(
        index,
        step.why!,
        searchFrom: heuristicCursor,
        searchEnd: searchEnd,
      ),
      EduBoardBeatSlot.title || EduBoardBeatSlot.lab => null,
    };
    if (hit != null) {
      matchedHits[slot] = hit;
      heuristicCursor = math.max(heuristicCursor, hit.endIndex);
    }
  }

  final defaultWindows = _buildProportionalWindows(orderedSlots, weights);
  if (matchedHits.isEmpty) {
    return EduBoardBeatTimeline(
      orderedSlots: List.unmodifiable(orderedSlots),
      windows: defaultWindows,
      defaultWindows: defaultWindows,
      hasMatchedBeats: false,
      totalAudioMs: resolvedTotalMs,
    );
  }

  // The spoken start is a lower bound. Never reserve a fixed tail by
  // moving late answers earlier. Collisions consume only the time left and
  // a boundary at the very end is released at completion.
  final k = orderedSlots.length;
  final starts = List<double?>.filled(k + 1, null);
  starts[k] = 1.0;

  double ratioForMs(int ms) => ((ms + leadMs).clamp(0, resolvedTotalMs)) / resolvedTotalMs;

  final pending = boundariesComplete
      ? -1
      : orderedSlots.indexWhere((slot) => explicitPhrases.containsKey(slot) && !explicitHits.containsKey(slot));
  final limit = pending < 0 ? k : pending;
  final titleHit = matchedHits[orderedSlots.first];
  starts[0] = titleHit == null ? 0.0 : ratioForMs(titleHit.triggerMs);
  starts.fillRange(limit, k, 1.0);
  var last = 0;
  for (var i = 1; i < limit; i++) {
    final hit = matchedHits[orderedSlots[i]];
    if (hit == null) continue;
    final previous = starts[last]!;
    final spoken = ratioForMs(hit.triggerMs);
    final gap = math.min(1.0 / resolvedTotalMs, (1.0 - previous) / (k - last));
    starts[i] = spoken > previous ? spoken : previous + gap * (i - last);
    last = i;
  }

  // Interpolate unanchored spans proportionally using slot weights.
  var anchorStart = 0;
  while (anchorStart < k) {
    var anchorEnd = anchorStart + 1;
    while (anchorEnd < k && starts[anchorEnd] == null) {
      anchorEnd++;
    }
    if (anchorEnd - anchorStart > 1) {
      final spanStart = starts[anchorStart]!;
      final spanEnd = starts[anchorEnd]!;
      final span = spanEnd - spanStart;
      var subWeight = 0.0;
      for (var j = anchorStart; j < anchorEnd; j++) {
        subWeight += weights[orderedSlots[j]] ?? 0.0;
      }
      var acc = 0.0;
      for (var j = anchorStart; j < anchorEnd - 1; j++) {
        acc += weights[orderedSlots[j]] ?? 0.0;
        starts[j + 1] = spanStart + (subWeight <= 0 ? 0.0 : span * (acc / subWeight));
      }
    }
    anchorStart = anchorEnd;
  }

  final windows = <EduBoardBeatSlot, EduBoardBeatWindow>{};
  for (var i = 0; i < k; i++) {
    final slot = orderedSlots[i];
    final hit = matchedHits[slot];
    windows[slot] = EduBoardBeatWindow(
      slot: slot,
      startRatio: starts[i]!,
      endRatio: starts[i + 1]!,
      matchedPhrase: hit != null,
      anchorMs: hit?.triggerMs,
    );
  }

  return EduBoardBeatTimeline(
    orderedSlots: List.unmodifiable(orderedSlots),
    windows: Map.unmodifiable(windows),
    defaultWindows: defaultWindows,
    hasMatchedBeats: true,
    totalAudioMs: resolvedTotalMs,
  );
}

/// Maps linear audio/write progress `p in [0, 1]` through [timeline] via
/// piecewise-monotonic interpolation so each block begins revealing right as
/// the narrator speaks its beat anchor instead of revealing prematurely.
///
/// Returns exact identity [linearProgress] when [timeline] is null or has no
/// matched beats (zero regression on offline or visual-only replay).
double resolveBeatRevealProgress(double linearProgress, EduBoardBeatTimeline? timeline) {
  if (linearProgress <= 0.0) return 0.0;
  if (linearProgress >= 1.0) return 1.0;
  if (timeline == null || !timeline.hasMatchedBeats || timeline.orderedSlots.isEmpty) {
    return linearProgress;
  }

  final slots = timeline.orderedSlots;
  final firstWindow = timeline.windows[slots.first]!;

  // If the first slot (`title`) is explicitly delayed after 0, stay in (0, 0.001]
  // so card visibility stays on while keeping all sections unrevealed until its beat.
  if (firstWindow.startRatio > 0.0 && linearProgress <= firstWindow.startRatio) {
    return 0.001 * (linearProgress / firstWindow.startRatio);
  }

  for (var i = 0; i < slots.length; i++) {
    final slot = slots[i];
    final win = timeline.windows[slot]!;
    final isLast = i == slots.length - 1;
    if (linearProgress <= win.endRatio || isLast) {
      final span = win.endRatio - win.startRatio;
      final t = span <= 1e-9 ? 1.0 : ((linearProgress - win.startRatio) / span).clamp(0.0, 1.0);
      final def = timeline.defaultWindows[slot]!;
      final defStart = (i == 0 && firstWindow.startRatio > 0.0) ? 0.001 : def.startRatio;
      return (defStart + t * (def.endRatio - defStart)).clamp(0.0, 1.0);
    }
  }
  return 1.0;
}
