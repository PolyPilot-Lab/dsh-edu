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

/// Converts raw LaTeX / Markdown math fragments into natural spoken Chinese
/// so full-duplex TTS never pronounces `$`, `\frac`, `\int`, `^`, or braces.
String cleanSpokenMathForTts(String text) {
  var out = text;
  // Remove Markdown emphasis & inline code ticks
  out = out.replaceAll(RegExp(r'\*\*([^*]+)\*\*'), r'$1');
  out = out.replaceAll('`', '');
  // Collapse matrix environments cleanly
  out = out.replaceAll(RegExp(r'\\begin\{[a-zA-Z]*matrix\}[\s\S]*?\\end\{[a-zA-Z]*matrix\}'), '矩阵');
  // Integral with limits: \int_{a}^{b} or \int_a^b
  out = out.replaceAllMapped(
    RegExp(r'\\int\s*_(?:\{([^}]+)\}|([A-Za-z0-9\-]+))\s*\^(?:\{([^}]+)\}|([A-Za-z0-9\-]+))'),
    (m) => '从${m.group(1) ?? m.group(2)}到${m.group(3) ?? m.group(4)}积分',
  );
  // Evaluation bar |_a^b or \big|_a^b
  out = out.replaceAllMapped(
    RegExp(r'(?:\\big)?\|\s*_(?:\{([^}]+)\}|([A-Za-z0-9\-]+))\s*\^(?:\{([^}]+)\}|([A-Za-z0-9\-]+))'),
    (m) => '代入${m.group(1) ?? m.group(2)}到${m.group(3) ?? m.group(4)}',
  );
  // Fractions: \frac{a}{b} -> a除以b
  for (var i = 0; i < 2; i++) {
    out = out.replaceAllMapped(
      RegExp(r'\\d?frac\s*\{([^{}]+)\}\s*\{([^{}]+)\}'),
      (m) => '${m.group(1)}除以${m.group(2)}',
    );
  }
  // Square roots
  out = out.replaceAllMapped(RegExp(r'\\sqrt\s*\{([^{}]+)\}'), (m) => '根号${m.group(1)}');
  // \text{...} / \mathrm{...} -> keep inner text
  out = out.replaceAllMapped(RegExp(r'\\(?:text|mathrm|mathbf|operatorname)\s*\{([^{}]+)\}'), (m) => m.group(1)!);
  // Common LaTeX symbols -> natural Chinese speech
  const replacements = <String, String>{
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
  for (final entry in replacements.entries) {
    out = out.replaceAll(entry.key, entry.value);
  }
  // Strip remaining math delimiters ($$, $, \[, \], \(, \))
  out = out.replaceAll(r'$$', '');
  out = out.replaceAll(r'\[', '');
  out = out.replaceAll(r'\]', '');
  out = out.replaceAll(r'\(', '');
  out = out.replaceAll(r'\)', '');
  out = out.replaceAll(r'$', '');
  // Spoken exponents: ^2 -> 的平方, ^3 -> 的三次方, ^{n} -> 的n次方
  out = out.replaceAllMapped(RegExp(r'\^(?:\{2\}|2)(?![0-9])'), (_) => '的平方');
  out = out.replaceAllMapped(RegExp(r'\^(?:\{3\}|3)(?![0-9])'), (_) => '的三次方');
  out = out.replaceAllMapped(RegExp(r'\^\{([^{}]+)\}'), (m) => '的${m.group(1)}次方');
  out = out.replaceAllMapped(RegExp(r'\^([A-Za-z0-9])'), (m) => '的${m.group(1)}次方');
  // Spoken subscripts: x_0 -> x0
  out = out.replaceAllMapped(RegExp(r'_\{([^{}]+)\}'), (m) => m.group(1)!);
  out = out.replaceAllMapped(RegExp(r'_([A-Za-z0-9])'), (m) => m.group(1)!);
  // Derivative prime: f'(x) -> f撇x
  out = out.replaceAllMapped(RegExp(r"([A-Za-z])'\(([^)]+)\)"), (m) => '${m.group(1)}撇${m.group(2)}');
  // Strip any leftover backslash commands or bare braces
  out = out.replaceAll(RegExp(r'\\[A-Za-z]+'), '');
  out = out.replaceAll(RegExp(r'[{}]'), '');
  return out.replaceAll(RegExp(r'[ \t]{2,}'), ' ').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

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
