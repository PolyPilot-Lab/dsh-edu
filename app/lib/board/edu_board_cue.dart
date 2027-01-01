// Pure data model and parser for AI teacher dynamic whiteboard annotations
// (```dsh-board-cue JSON fences, inline step cues, and student-handwriting
// context injection for full-duplex voice lecturing).
// Kept in lib/board/ with zero lib/ui/ imports.

import 'dart:convert';
import 'dart:ui' show Offset, Rect;

import 'edu_board_ink.dart';
import 'edu_board_model.dart';

/// Visual operation an AI teacher can animate live onto the whiteboard.
enum EduCueKind {
  focus,
  circle,
  underline,
  arrow,
  laser,
  spotlight,
  cross,
  link,
  clear;

  static EduCueKind? parse(Object? raw) {
    if (raw is! String) return null;
    return switch (raw.trim().toLowerCase()) {
      'focus' || 'goto' || 'pan' => EduCueKind.focus,
      'circle' || 'ring' || 'box' => EduCueKind.circle,
      'underline' || 'highlight' => EduCueKind.underline,
      'arrow' || 'point' || 'callout' => EduCueKind.arrow,
      'laser' || 'sweep' => EduCueKind.laser,
      'spotlight' || 'glow' => EduCueKind.spotlight,
      'cross' || 'strike' || 'strikethrough' => EduCueKind.cross,
      'link' || 'connect' => EduCueKind.link,
      'clear' || 'reset' => EduCueKind.clear,
      _ => null,
    };
  }
}

/// Lifetime contract for a teacher annotation cue (aligned with director v2).
enum EduCueLifetime {
  /// Transient cue that fades out cleanly at sentence end or next transient cue.
  sentence,

  /// Persists for the active step until replaced or cleared.
  step,

  /// Persists across steps (e.g. crossed-out mistake) until explicit `clear`.
  sticky;

  static EduCueLifetime parse(Object? raw) {
    if (raw is! String) return EduCueLifetime.step;
    return switch (raw.trim().toLowerCase()) {
      'sentence' || 'transient' || 'brief' => EduCueLifetime.sentence,
      'sticky' || 'keep' || 'persist' => EduCueLifetime.sticky,
      _ => EduCueLifetime.step,
    };
  }
}

/// Which sub-region of a step card a teacher annotation targets.
enum EduCueTarget {
  card,
  formula,
  title,
  body,
  lab;

  static EduCueTarget parse(Object? raw) {
    if (raw is! String) return EduCueTarget.formula;
    return switch (raw.trim().toLowerCase()) {
      'card' || 'step' || 'all' => EduCueTarget.card,
      'lab' || 'plot' || 'graph' || 'ui' => EduCueTarget.lab,
      'title' || 'heading' => EduCueTarget.title,
      'body' || 'text' || 'prose' => EduCueTarget.body,
      _ => EduCueTarget.formula,
    };
  }
}

/// One live dynamic annotation / camera cue issued by the AI teacher.
final class EduBoardCue {
  const EduBoardCue({
    required this.id,
    required this.kind,
    this.stepId,
    this.stepOrder,
    this.target = EduCueTarget.formula,
    this.note,
    this.color = 'red',
    this.reveal = true,
    this.until = EduCueLifetime.step,
    this.leadMs = -120,
    this.word,
    this.toStepId,
    this.toTarget = EduCueTarget.formula,
  });

  final String id;
  final EduCueKind kind;

  /// Step id (e.g. "c1s2") or null when using [stepOrder] or `clear`.
  final String? stepId;

  /// Optional 1-based step number fallback when model addresses "step": 2.
  final int? stepOrder;
  final EduCueTarget target;

  /// Short teacher callout note shown beside circle/arrow (e.g. "注意负号！").
  final String? note;

  /// Teacher marker color: 'red' (default) | 'amber' | 'blue' | 'green'.
  final String color;

  /// Whether targeting a hidden step should auto-reveal up to it.
  final bool reveal;

  /// Lifetime policy: transient [EduCueLifetime.sentence], active [EduCueLifetime.step], or [EduCueLifetime.sticky].
  final EduCueLifetime until;

  /// Visual lead time relative to spoken word boundary (default -120 ms).
  final int leadMs;

  /// Optional spoken anchor phrase for millisecond Edge WordBoundary alignment.
  final String? word;

  /// Destination step id for [EduCueKind.link] curved arrows.
  final String? toStepId;

  /// Destination sub-region for [EduCueKind.link].
  final EduCueTarget toTarget;

  static final _stepAliasRe = RegExp(r'^(?:s|step)[_-]?(\d+)$', caseSensitive: false);

  /// Resolves the matching [EduBoardStep] on [doc], or null if unmatched.
  EduBoardStep? resolveStep(EduBoardDoc doc) {
    if (stepId case final rawId? when rawId.trim().isNotEmpty) {
      final needle = rawId.trim();
      EduBoardStep? suffixMatch;
      for (final s in doc.steps) {
        if (s.id == needle) return s;
        if (suffixMatch == null && s.id.endsWith('_$needle')) suffixMatch = s;
      }
      if (suffixMatch != null) return suffixMatch;
      final alias = _stepAliasRe.firstMatch(needle);
      if (alias != null) {
        final idx = int.tryParse(alias.group(1)!);
        if (idx != null && idx >= 1 && idx <= doc.steps.length) {
          return doc.steps[idx - 1];
        }
      }
    }
    if (stepOrder case final n? when n >= 1 && n <= doc.steps.length) {
      return doc.steps[n - 1];
    }
    return null;
  }

  /// Resolve against the full board before taking a visible prefix. An ID such
  /// as s1 can otherwise turn into an ordinal when its real card is hidden.
  /// Link destinations use exact IDs, matching the canvas layout keys.
  int? requiredVisibleCount(EduBoardDoc doc, {EduBoardStep? owner}) {
    final from = stepId == null && stepOrder == null ? owner : resolveStep(doc);
    if (from == null) return null;
    if (toStepId == null) return from.order + 1;
    for (final to in doc.steps) {
      if (to.id == toStepId) return (from.order > to.order ? from.order : to.order) + 1;
    }
    return null;
  }

  bool targetsVisible(EduBoardDoc doc, int count, {EduBoardStep? owner}) {
    final requiredCount = requiredVisibleCount(doc, owner: owner);
    return requiredCount != null && requiredCount <= count;
  }

  static List<EduBoardCue> parseList(Object? raw, {String idPrefix = 'cue'}) {
    if (raw is Map) {
      final map = Map<String, Object?>.from(raw);
      if (map['cues'] is List) {
        return parseList(map['cues'], idPrefix: idPrefix);
      }
      if (map['actions'] is List) {
        return parseList(map['actions'], idPrefix: idPrefix);
      }
      final single = tryParseOne(map, fallbackId: '${idPrefix}_0');
      return single == null ? const [] : [single];
    }
    if (raw is! List) return const [];
    final out = <EduBoardCue>[];
    for (final (i, item) in raw.take(16).indexed) {
      if (item is! Map) continue;
      final parsed = tryParseOne(Map<String, Object?>.from(item), fallbackId: '${idPrefix}_$i');
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  static EduBoardCue? tryParseOne(Map<String, Object?> map, {required String fallbackId}) {
    final kind = EduCueKind.parse(map['kind'] ?? map['type'] ?? map['op'] ?? map['action']);
    if (kind == null) return null;
    final rawStep = map['stepId'] ?? map['step'] ?? map['id'];
    String? stepId;
    int? stepOrder;
    if (rawStep is String && rawStep.trim().isNotEmpty) {
      final asInt = int.tryParse(rawStep.trim());
      if (asInt != null) {
        stepOrder = asInt;
      } else {
        stepId = rawStep.trim();
      }
    } else if (rawStep is num && rawStep.isFinite) {
      stepOrder = rawStep.round();
    }
    if (map['stepOrder'] is num) {
      stepOrder = (map['stepOrder']! as num).round();
    }
    final rawNote = map['note'] ?? map['text'] ?? map['label'];
    final note = rawNote is String && rawNote.trim().isNotEmpty ? rawNote.trim() : null;
    final rawColor = map['color'];
    final color = rawColor is String && rawColor.trim().isNotEmpty ? rawColor.trim().toLowerCase() : 'red';
    final until = EduCueLifetime.parse(map['until'] ?? map['markUntil']);
    final rawLead = map['leadMs'];
    final leadMs = rawLead is num && rawLead.isFinite ? rawLead.round().clamp(-1000, 1000) : -120;
    final rawWord = map['word'] ?? map['atPhrase'];
    final word = rawWord is String && rawWord.trim().isNotEmpty ? rawWord.trim() : null;
    final rawTo = map['toStepId'] ?? map['to'];
    final toStepId = rawTo is String && rawTo.trim().isNotEmpty ? rawTo.trim() : null;
    final toTarget = EduCueTarget.parse(map['toTarget'] ?? map['toPart'] ?? (toStepId == null ? 'lab' : 'formula'));
    return EduBoardCue(
      id: '${fallbackId}_${kind.name}_${stepId ?? stepOrder ?? 'all'}',
      kind: kind,
      stepId: stepId,
      stepOrder: stepOrder,
      target: EduCueTarget.parse(map['target'] ?? map['part']),
      note: note,
      color: color,
      reveal: map['reveal'] != false,
      until: until,
      leadMs: leadMs,
      word: word,
      toStepId: toStepId,
      toTarget: toTarget,
    );
  }
}

final _cueFenceRe = RegExp(
  r'^[ \t]*(`{3,}|~{3,})[ \t]*dsh-board-cue[ \t]*\r?\n([\s\S]*?)\r?\n[ \t]*\1[ \t]*$',
  multiLine: true,
);

/// Extracts all valid [EduBoardCue] directives from ```dsh-board-cue fences in [text].
List<EduBoardCue> extractEduBoardCues(String text, {String idPrefix = 'cue'}) {
  if (!text.contains('dsh-board-cue')) return const [];
  final out = <EduBoardCue>[];
  var blockIndex = 0;
  for (final match in _cueFenceRe.allMatches(text)) {
    final body = (match.group(2) ?? '').trim();
    if (body.isEmpty || body.length > 16 * 1024) continue;
    try {
      final decoded = jsonDecode(body);
      out.addAll(EduBoardCue.parseList(decoded, idPrefix: '${idPrefix}_b$blockIndex'));
    } on FormatException {
      // Ignore incomplete/malformed block while streaming.
    }
    blockIndex++;
  }
  return out;
}

final _openCueFenceTailRe = RegExp(r'(`{3,}|~{3,})[ \t]*dsh-board-cue[\s\S]*$', multiLine: true);

/// Removes closed (and trailing still-streaming) ```dsh-board-cue fences from [text]
/// so voice TTS never reads raw whiteboard cue JSON aloud.
String stripEduBoardCueFences(String text) {
  if (!text.contains('dsh-board-cue')) return text;
  var cleaned = text.replaceAll(_cueFenceRe, '');
  cleaned = cleaned.replaceAll(_openCueFenceTailRe, '');
  return cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// One rewritten span between written source text and TTS-spoken text:
/// `written.substring(writtenStart, writtenEnd)` maps to
/// `spoken.substring(spokenStart, spokenEnd)`.
///
/// Outside segments, characters correspond 1:1 with a constant offset shift.
final class SpokenMathSegment {
  const SpokenMathSegment({
    required this.writtenStart,
    required this.writtenEnd,
    required this.spokenStart,
    required this.spokenEnd,
  });

  final int writtenStart;
  final int writtenEnd;
  final int spokenStart;
  final int spokenEnd;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpokenMathSegment &&
          other.writtenStart == writtenStart &&
          other.writtenEnd == writtenEnd &&
          other.spokenStart == spokenStart &&
          other.spokenEnd == spokenEnd;

  @override
  int get hashCode => Object.hash(writtenStart, writtenEnd, spokenStart, spokenEnd);

  @override
  String toString() => 'SpokenMathSegment(written: $writtenStart..$writtenEnd, spoken: $spokenStart..$spokenEnd)';
}

/// Bidirectional character-offset map produced by [cleanSpokenMathWithMap].
///
/// [segments] lists every non-identity rewrite in strictly non-decreasing order
/// of both written and spoken offsets.
final class SpokenMathMap {
  const SpokenMathMap({required this.written, required this.spoken, required this.segments});

  final String written;
  final String spoken;
  final List<SpokenMathSegment> segments;

  /// Maps a character offset in [written] to its offset in [spoken].
  ///
  /// Inside a rewritten segment, offsets spread proportionally (`floor` for a
  /// range start, `ceil` when [end] is true).
  int toSpokenOffset(int writtenOffset, {bool end = false}) => _mapOffset(
    writtenOffset,
    sourceLength: written.length,
    targetLength: spoken.length,
    end: end,
    writtenToSpoken: true,
  );

  /// Maps a character offset in [spoken] back to its offset in [written].
  ///
  /// Inside a rewritten segment, offsets spread proportionally (`floor` for a
  /// range start, `ceil` when [end] is true).
  int toWrittenOffset(int spokenOffset, {bool end = false}) => _mapOffset(
    spokenOffset,
    sourceLength: spoken.length,
    targetLength: written.length,
    end: end,
    writtenToSpoken: false,
  );

  /// Maps a written range `[start, end)` to its corresponding range in [spoken].
  ({int start, int end}) writtenRangeToSpoken(int start, int end) {
    final s = toSpokenOffset(start);
    if (end <= start) return (start: s, end: s);
    final e = toSpokenOffset(end, end: true);
    return (start: s, end: e < s ? s : e);
  }

  /// Maps a spoken range `[start, end)` back to its corresponding range in [written].
  ({int start, int end}) spokenRangeToWritten(int start, int end) {
    final s = toWrittenOffset(start);
    if (end <= start) return (start: s, end: s);
    final e = toWrittenOffset(end, end: true);
    return (start: s, end: e < s ? s : e);
  }

  int _mapOffset(
    int offset, {
    required int sourceLength,
    required int targetLength,
    required bool end,
    required bool writtenToSpoken,
  }) {
    final p = offset.clamp(0, sourceLength);
    var shift = 0;
    for (final seg in segments) {
      final s0 = writtenToSpoken ? seg.writtenStart : seg.spokenStart;
      final s1 = writtenToSpoken ? seg.writtenEnd : seg.spokenEnd;
      final t0 = writtenToSpoken ? seg.spokenStart : seg.writtenStart;
      final t1 = writtenToSpoken ? seg.spokenEnd : seg.writtenEnd;

      if (p < s0) break;
      if (p == s0) {
        if (s0 == s1) {
          // Zero-width in source (stripped token in target): a range start steps
          // past the stripped token while a range end stops before it.
          if (end) break;
          shift = t1 - s1;
          continue;
        }
        if (end) break;
        return t0;
      }
      if (p < s1 || (end && p == s1)) {
        final scaled = ((p - s0) * (t1 - t0)) / (s1 - s0);
        return (t0 + (end ? scaled.ceil() : scaled.floor())).clamp(0, targetLength);
      }
      shift = t1 - s1;
    }
    return (p + shift).clamp(0, targetLength);
  }
}

typedef _MathEdit = ({int start, int end, String replacement});

final class _TrackedSpan {
  const _TrackedSpan(this.wStart, this.wEnd, this.text, {required this.raw});

  final int wStart;
  final int wEnd;
  final String text;
  final bool raw;
}

final _mdBoldRe = RegExp(r'\*\*([^*]+)\*\*');
final _matrixEnvRe = RegExp(r'\\begin\{[a-zA-Z]*matrix\}[\s\S]*?\\end\{[a-zA-Z]*matrix\}');
final _integralLimitsRe = RegExp(r'\\int\s*_(?:\{([^}]+)\}|([A-Za-z0-9\-]+))\s*\^(?:\{([^}]+)\}|([A-Za-z0-9\-]+))');
final _evalBarRe = RegExp(r'(?:\\big)?\|\s*_(?:\{([^}]+)\}|([A-Za-z0-9\-]+))\s*\^(?:\{([^}]+)\}|([A-Za-z0-9\-]+))');
final _fracRe = RegExp(r'\\d?frac\s*\{([^{}]+)\}\s*\{([^{}]+)\}');
final _sqrtRe = RegExp(r'\\sqrt\s*\{([^{}]+)\}');
final _textCmdRe = RegExp(r'\\(?:text|mathrm|mathbf|operatorname)\s*\{([^{}]+)\}');
final _expSquareRe = RegExp(r'\^(?:\{2\}|2)(?![0-9])');
final _expCubeRe = RegExp(r'\^(?:\{3\}|3)(?![0-9])');
final _expBraceRe = RegExp(r'\^\{([^{}]+)\}');
final _expAtomRe = RegExp(r'\^([0-9]+|[A-Za-z])');
final _subBraceRe = RegExp(r'_\{([^{}]+)\}');
final _subAtomRe = RegExp(r'_([A-Za-z0-9])');
final _primeFnRe = RegExp(r"([A-Za-z])'\(([^)]+)\)");
final _leftoverCmdRe = RegExp(r'\\[A-Za-z]+');
final _bareBracesRe = RegExp(r'[{}]');
final _multiSpaceRe = RegExp(r'[ \t]{2,}');
final _multiNewlineRe = RegExp(r'\n{3,}');

const _spokenMathReplacements = <String, String>{
  r'\det': '行列式',
  r'\int': '积分',
  r'\sum': '求和',
  r'\lim': '极限',
  r'\times': '乘',
  r'\cdot': '点乘',
  r'\pm': '正负',
  r'\leq': '小于等于',
  r'\le': '小于等于',
  r'\geq': '大于等于',
  r'\ge': '大于等于',
  r'\neq': '不等于',
  r'\ne': '不等于',
  r'\approx': '约等于',
  r'\rightarrow': '趋近于',
  r'\to': '趋近于',
  r'\infty': '无穷',
  r'\pi': '派',
  r'\theta': '西塔',
  r'\alpha': '阿尔法',
  r'\beta': '贝塔',
  r'\lambda': '兰姆达',
  r'\Delta': '德尔塔',
  r'\sin': '正弦',
  r'\cos': '余弦',
  r'\tan': '正切',
  r'\ln': '自然对数',
  r'\quad': '，',
  r'\qquad': '，',
  r'\left': '',
  r'\right': '',
  r'\,': ' ',
  r'\;': ' ',
};

const _spokenMathDelimiters = <String>[r'$$', r'\[', r'\]', r'\(', r'\)', r'$'];

/// Applies sorted, non-overlapping edits on [current] to [spans], preserving
/// the invariant that [spans] partitions the original written text monotonically.
List<_TrackedSpan> _applyMathEdits(List<_TrackedSpan> spans, String current, List<_MathEdit> edits) {
  if (edits.isEmpty) return spans;

  final cuts = <int>[
    for (final e in edits) ...[e.start, e.end],
  ];
  final splitSpans = <_TrackedSpan>[];
  var cPos = 0;
  var cutIdx = 0;

  for (final s in spans) {
    final cEnd = cPos + s.text.length;
    if (!s.raw || s.text.isEmpty) {
      splitSpans.add(s);
      cPos = cEnd;
      continue;
    }
    while (cutIdx < cuts.length && cuts[cutIdx] <= cPos) {
      cutIdx++;
    }
    var localStart = 0;
    while (cutIdx < cuts.length && cuts[cutIdx] < cEnd) {
      final localCut = cuts[cutIdx++] - cPos;
      if (localCut > localStart) {
        splitSpans.add(
          _TrackedSpan(s.wStart + localStart, s.wStart + localCut, s.text.substring(localStart, localCut), raw: true),
        );
        localStart = localCut;
      }
    }
    if (localStart < s.text.length) {
      splitSpans.add(
        _TrackedSpan(s.wStart + localStart, s.wEnd, localStart == 0 ? s.text : s.text.substring(localStart), raw: true),
      );
    }
    cPos = cEnd;
  }

  final out = <_TrackedSpan>[];
  var si = 0;
  var ei = 0;
  cPos = 0;

  while (si < splitSpans.length) {
    final s = splitSpans[si];
    final c0 = cPos;
    final c1 = c0 + s.text.length;

    if (ei >= edits.length || c1 <= edits[ei].start) {
      out.add(s);
      cPos = c1;
      si++;
      continue;
    }

    final groupWStart = s.wStart;
    final groupC0 = c0;
    var groupWEnd = s.wEnd;
    var groupC1 = c1;
    cPos = c1;
    si++;

    final groupEdits = <_MathEdit>[];
    while (ei < edits.length && edits[ei].start < groupC1) {
      final e = edits[ei++];
      groupEdits.add(e);
      if (e.end > groupC1) {
        while (si < splitSpans.length && cPos < e.end) {
          final next = splitSpans[si++];
          groupWEnd = next.wEnd;
          cPos += next.text.length;
        }
        groupC1 = cPos;
      }
    }

    final buf = StringBuffer();
    var cursor = groupC0;
    for (final ge in groupEdits) {
      if (ge.start > cursor) buf.write(current.substring(cursor, ge.start));
      buf.write(ge.replacement);
      cursor = ge.end;
    }
    if (cursor < groupC1) buf.write(current.substring(cursor, groupC1));
    out.add(_TrackedSpan(groupWStart, groupWEnd, buf.toString(), raw: false));
  }

  return out;
}

/// Converts raw LaTeX / Markdown math fragments into natural spoken Chinese
/// while recording exact bidirectional `(writtenStart, writtenEnd) <->
/// (spokenStart, spokenEnd)` offset mappings for every rewritten span.
SpokenMathMap cleanSpokenMathWithMap(String text) {
  if (text.isEmpty) {
    return const SpokenMathMap(written: '', spoken: '', segments: []);
  }

  var spans = <_TrackedSpan>[_TrackedSpan(0, text.length, text, raw: true)];
  var current = text;

  void apply(List<_MathEdit> edits) {
    if (edits.isEmpty) return;
    spans = _applyMathEdits(spans, current, edits);
    current = spans.length == 1 ? spans.first.text : spans.map((s) => s.text).join();
  }

  void replace(Pattern pattern, String Function(Match m) fn) {
    final edits = <_MathEdit>[];
    for (final m in pattern.allMatches(current)) {
      if (m.start < m.end) {
        edits.add((start: m.start, end: m.end, replacement: fn(m)));
      }
    }
    apply(edits);
  }

  void replaceFixed(Pattern pattern, String replacement) {
    replace(pattern, (_) => replacement);
  }

  // Strip Markdown bold delimiters while keeping interior prose 1:1 mapped.
  apply([
    for (final m in _mdBoldRe.allMatches(current)) ...[
      (start: m.start, end: m.start + 2, replacement: ''),
      (start: m.end - 2, end: m.end, replacement: ''),
    ],
  ]);
  replaceFixed('`', '');

  // Collapse matrix environments cleanly.
  replaceFixed(_matrixEnvRe, '矩阵');

  // Integral with limits: \int_{a}^{b} or \int_a^b.
  replace(_integralLimitsRe, (m) => '从${m.group(1) ?? m.group(2)}到${m.group(3) ?? m.group(4)}积分');

  // Evaluation bar |_a^b or \big|_a^b.
  replace(_evalBarRe, (m) => '代入${m.group(1) ?? m.group(2)}到${m.group(3) ?? m.group(4)}');

  // Fractions: \frac{a}{b} -> a除以b (two passes for one level of nesting).
  for (var i = 0; i < 2; i++) {
    replace(_fracRe, (m) => '${m.group(1)}除以${m.group(2)}');
  }

  // Square roots.
  replace(_sqrtRe, (m) => '根号${m.group(1)}');

  // \text{...} / \mathrm{...} -> strip command wrapper, preserve inner text spans.
  apply([
    for (final m in _textCmdRe.allMatches(current)) ...[
      (start: m.start, end: m.start + m.group(0)!.indexOf('{') + 1, replacement: ''),
      (start: m.end - 1, end: m.end, replacement: ''),
    ],
  ]);

  // Common LaTeX symbols -> natural Chinese speech.
  for (final entry in _spokenMathReplacements.entries) {
    replaceFixed(entry.key, entry.value);
  }

  // Strip remaining math delimiters ($$, $, \[, \], \(, \)).
  for (final delim in _spokenMathDelimiters) {
    replaceFixed(delim, '');
  }

  // Spoken exponents: ^2 -> 的平方, ^3 -> 的三次方, ^{n} -> 的n次方.
  replaceFixed(_expSquareRe, '的平方');
  replaceFixed(_expCubeRe, '的三次方');
  replace(_expBraceRe, (m) => '的${m.group(1)}次方');
  replace(_expAtomRe, (m) => '的${m.group(1)}次方');

  // Spoken subscripts: x_0 -> x0.
  replace(_subBraceRe, (m) => m.group(1)!);
  replace(_subAtomRe, (m) => m.group(1)!);

  // Derivative prime: f'(x) -> f撇x.
  replace(_primeFnRe, (m) => '${m.group(1)}撇${m.group(2)}');

  // Strip any leftover backslash commands or bare braces.
  replaceFixed(_leftoverCmdRe, '');
  replaceFixed(_bareBracesRe, '');

  // Collapse repeated whitespace and trim ends to match String.trim() exactly.
  replaceFixed(_multiSpaceRe, ' ');
  replaceFixed(_multiNewlineRe, '\n\n');
  if (current.isNotEmpty) {
    final lead = current.length - current.trimLeft().length;
    if (lead == current.length) {
      apply([(start: 0, end: current.length, replacement: '')]);
    } else {
      final trail = current.length - current.trimRight().length;
      apply([
        if (lead > 0) (start: 0, end: lead, replacement: ''),
        if (trail > 0) (start: current.length - trail, end: current.length, replacement: ''),
      ]);
    }
  }

  final spokenBuf = StringBuffer();
  final segments = <SpokenMathSegment>[];
  for (final s in spans) {
    final sStart = spokenBuf.length;
    spokenBuf.write(s.text);
    final sEnd = spokenBuf.length;
    if (s.raw || s.text == text.substring(s.wStart, s.wEnd)) continue;
    segments.add(SpokenMathSegment(writtenStart: s.wStart, writtenEnd: s.wEnd, spokenStart: sStart, spokenEnd: sEnd));
  }

  return SpokenMathMap(
    written: text,
    spoken: spokenBuf.toString(),
    segments: List<SpokenMathSegment>.unmodifiable(segments),
  );
}

/// Converts raw LaTeX / Markdown math fragments into natural spoken Chinese
/// so full-duplex TTS never pronounces `$`, `\frac`, `\int`, `^`, or braces.
String cleanSpokenMathForTts(String text) => cleanSpokenMathWithMap(text).spoken;

/// Finds the step card closest to a world-space point (e.g. student's latest ink stroke).
String? nearestStepIdForPoint(Offset worldPoint, Map<String, Rect> cardRects, {double maxDistance = 140}) {
  String? bestId;
  var bestDist = maxDistance;
  for (final MapEntry(:key, :value) in cardRects.entries) {
    if (value.contains(worldPoint)) return key;
    final clampedX = worldPoint.dx.clamp(value.left, value.right);
    final clampedY = worldPoint.dy.clamp(value.top, value.bottom);
    final d = (worldPoint - Offset(clampedX, clampedY)).distance;
    if (d <= bestDist) {
      bestDist = d;
      bestId = key;
    }
  }
  return bestId;
}

/// Classifies the student's ink gesture & target region on [cardRect] so the
/// full-duplex voice teacher knows whether they circled a formula, underlined text,
/// highlighted a lab, or drew a pointer arrow.
String describeInkGesture(EduInkStroke stroke, Rect cardRect, {bool hasLab = false}) {
  final center = stroke.bounds.center;
  final relY = center.dy - cardRect.top;
  final region = relY < 108
      ? '公式区'
      : hasLab && relY > 145
      ? '可动实验区'
      : '推导区';

  if (stroke.kind == EduInkKind.highlighter) {
    return '$region标亮了';
  }
  if (stroke.extras.isNotEmpty) {
    return '$region画箭头指向了';
  }
  final w = stroke.bounds.width;
  final h = stroke.bounds.height;
  if (stroke.points.length >= 6 && w > 22 && h > 18) {
    final closure = (stroke.points.first - stroke.points.last).distance;
    final span = w > h ? w : h;
    if (closure <= span * 0.45) {
      return '$region画圈标记了';
    }
  }
  if (w > 36 && w > h * 2.8) {
    return '$region画横线强调了';
  }
  return '$region手写批注了';
}

/// Builds a concise whiteboard-state context header prepended to spoken full-duplex
/// turns so the AI teacher knows which step the student is looking at and annotating.
String buildBoardVoiceContext({
  required EduBoardDoc doc,
  required int activeIndex,
  required int revealedCount,
  required List<EduInkStroke> strokes,
  required Map<String, Rect> cardRects,
  Set<String> circledStepIds = const {},
  String? surfaceLabel,
}) {
  final active = doc.steps[activeIndex.clamp(0, doc.steps.length - 1)];
  final buf = StringBuffer(
    '[白板实时上下文] 课题「${doc.title}」｜当前聚焦第${active.order + 1}步(id:${active.id})「${active.title}」'
    '（已展开$revealedCount/${doc.steps.length}步）',
  );
  if (circledStepIds.isNotEmpty) {
    final labels = [
      for (final s in doc.steps)
        if (circledStepIds.contains(s.id)) '第${s.order + 1}步(${s.id})',
    ];
    if (labels.isNotEmpty) {
      buf.write('｜学生刚圈选：${labels.join('、')}');
    }
  } else if (strokes.isNotEmpty) {
    final last = strokes.last;
    final nearId = nearestStepIdForPoint(last.bounds.center, cardRects);
    if (nearId != null) {
      final nearStep = doc.steps.where((s) => s.id == nearId).firstOrNull;
      final nearRect = cardRects[nearId];
      if (nearStep != null && nearRect != null) {
        final penName = switch (last.kind) {
          EduInkKind.blue => '蓝笔',
          EduInkKind.red => '红笔',
          EduInkKind.highlighter => '荧光笔',
        };
        final gesture = describeInkGesture(last, nearRect, hasLab: nearStep.lab != null || nearStep.uiJson != null);
        final surf = surfaceLabel == null ? '' : '，纸面：$surfaceLabel';
        buf.write('｜学生刚用$penName在第${nearStep.order + 1}步(${nearStep.id})$gesture（共${strokes.length}笔$surf）');
      }
    }
  }
  buf.write('｜请用2-4句自然口语回答（不要写\$或LaTeX符号），并在末尾附1-2条精准 ```dsh-board-cue JSON。');
  return buf.toString();
}
