// Pure Dart specifications and parsers for DSH-EDU Humanities / Essay / Memorization
// interactive whiteboard labs and Predict-Observe-Explain ("先猜后看") micro-gates.
// Kept outside lib/ui/ with zero Flutter/UI imports to satisfy import_direction_test.dart.

import 'dart:collection';

/// Pedagogical role of a node inside [EduLabConceptMapSpec].
enum EduConceptRole {
  core,
  cause,
  effect,
  contrast,
  evidence;

  static EduConceptRole parse(Object? raw) {
    if (raw is! String) return EduConceptRole.core;
    return switch (raw.trim().toLowerCase()) {
      'cause' || 'reason' || 'premise' || 'origin' || 'antecedent' => EduConceptRole.cause,
      'effect' || 'result' || 'consequence' || 'outcome' || 'impact' => EduConceptRole.effect,
      'contrast' || 'counter' || 'compare' || 'opposite' || 'exception' || 'vs' => EduConceptRole.contrast,
      'evidence' || 'case' || 'statute' || 'example' || 'proof' || 'source' || 'fact' => EduConceptRole.evidence,
      'core' || 'center' || 'thesis' || 'main' || 'key' || 'topic' => EduConceptRole.core,
      _ => EduConceptRole.core,
    };
  }

  String get label => switch (this) {
    EduConceptRole.core => '核心',
    EduConceptRole.cause => '成因',
    EduConceptRole.effect => '后果',
    EduConceptRole.contrast => '对照',
    EduConceptRole.evidence => '论据',
  };
}

/// One conceptual node on a causal, comparison, or timeline graph.
final class EduConceptNode {
  const EduConceptNode({required this.id, required this.label, this.detail = '', this.role = EduConceptRole.core});

  final String id;
  final String label;
  final String detail;
  final EduConceptRole role;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduConceptNode && id == other.id && label == other.label && detail == other.detail && role == other.role;

  @override
  int get hashCode => Object.hash(id, label, detail, role);

  @override
  String toString() => 'EduConceptNode(id: $id, label: $label, role: ${role.name})';
}

/// Directed labeled relation between two [EduConceptNode]s.
final class EduConceptEdge {
  const EduConceptEdge({required this.from, required this.to, this.label = ''});

  final String from;
  final String to;
  final String label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is EduConceptEdge && from == other.from && to == other.to && label == other.label;

  @override
  int get hashCode => Object.hash(from, to, label);

  @override
  String toString() => 'EduConceptEdge($from -> $to${label.isEmpty ? '' : ': $label'})';
}

/// Interactive causal, comparison, or timeline concept map specification.
final class EduLabConceptMapSpec {
  const EduLabConceptMapSpec({
    required this.nodes,
    this.edges = const [],
    this.label,
    this.kind = 'concept_map',
    this.predict,
  });

  static const int maxNodes = 10;

  final List<EduConceptNode> nodes;
  final List<EduConceptEdge> edges;
  final String? label;

  /// Original normalized variant: `'concept_map'`, `'graph'`, or `'timeline'`.
  final String kind;

  /// Optional "先猜后看" micro-gate attached to this lab.
  final EduPredictChallenge? predict;

  bool get isTimeline => kind == 'timeline';

  String get typeLabel => isTimeline ? '演进时间线' : '概念因果图';

  EduConceptNode? nodeById(String id) {
    for (final node in nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  List<EduConceptEdge> incomingEdges(String nodeId) => [
    for (final edge in edges)
      if (edge.to == nodeId) edge,
  ];

  List<EduConceptEdge> outgoingEdges(String nodeId) => [
    for (final edge in edges)
      if (edge.from == nodeId) edge,
  ];

  Set<String> incomingNodeIds(String nodeId) => {
    for (final edge in edges)
      if (edge.to == nodeId) edge.from,
  };

  Set<String> outgoingNodeIds(String nodeId) => {
    for (final edge in edges)
      if (edge.from == nodeId) edge.to,
  };

  static EduLabConceptMapSpec? tryParse(Map<String, Object?> map) {
    final type = _str(map['type'])?.toLowerCase();
    if (type != 'concept_map' && type != 'graph' && type != 'timeline') {
      return null;
    }

    final rawNodes = map['nodes'] ?? map['items'] ?? map['events'];
    if (rawNodes is! List) return null;

    final nodes = <EduConceptNode>[];
    final seenIds = <String>{};
    for (final item in rawNodes) {
      if (nodes.length >= maxNodes) break;
      if (item is! Map) continue;
      final m = Map<String, Object?>.from(item);
      final label = _str(m['label'] ?? m['title'] ?? m['name'] ?? m['text']);
      if (label == null) continue;

      final baseId = _str(m['id']) ?? 'n${nodes.length + 1}';
      var id = baseId;
      var suffix = 2;
      while (!seenIds.add(id)) {
        id = '${baseId}_${suffix++}';
      }

      final detail = _str(m['detail'] ?? m['note'] ?? m['description'] ?? m['summary'] ?? m['evidence']) ?? '';
      final role = EduConceptRole.parse(m['role'] ?? m['kind'] ?? m['category']);
      nodes.add(EduConceptNode(id: id, label: label, detail: detail, role: role));
    }

    if (nodes.isEmpty) return null;

    final edges = <EduConceptEdge>[];
    final rawEdges = map['edges'] ?? map['links'] ?? map['relations'];
    final seenEdgeKeys = <String>{};
    if (rawEdges is List) {
      for (final item in rawEdges) {
        if (item is! Map) continue;
        final m = Map<String, Object?>.from(item);
        final from = _str(m['from'] ?? m['source'] ?? m['src']);
        final to = _str(m['to'] ?? m['target'] ?? m['dst']);
        if (from == null || to == null || from == to) continue;
        if (!seenIds.contains(from) || !seenIds.contains(to)) continue;
        final label = _str(m['label'] ?? m['relation'] ?? m['text']) ?? '';
        final key = '$from->$to|$label';
        if (seenEdgeKeys.add(key)) {
          edges.add(EduConceptEdge(from: from, to: to, label: label));
        }
      }
    } else if (type == 'timeline' && nodes.length >= 2) {
      // Timelines without explicit edges naturally flow chronologically.
      for (var i = 0; i < nodes.length - 1; i++) {
        edges.add(EduConceptEdge(from: nodes[i].id, to: nodes[i + 1].id));
      }
    }

    return EduLabConceptMapSpec(
      nodes: UnmodifiableListView(nodes),
      edges: UnmodifiableListView(edges),
      label: _str(map['label'] ?? map['title']),
      kind: type!,
      predict: EduPredictChallenge.tryParse(map['predict'] ?? map['predictChallenge']),
    );
  }
}

/// One segment of a cloze recall passage: either literal text or a recall blank.
final class EduClozeSegment {
  const EduClozeSegment({required this.text, this.isBlank = false, this.blankIndex, this.hint});

  final String text;
  final bool isBlank;

  /// 0-based index among blank segments, or `null` for plain text segments.
  final int? blankIndex;

  /// Optional concise hint parsed from `{{answer|hint}}`.
  final String? hint;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduClozeSegment &&
          text == other.text &&
          isBlank == other.isBlank &&
          blankIndex == other.blankIndex &&
          hint == other.hint;

  @override
  int get hashCode => Object.hash(text, isBlank, blankIndex, hint);

  @override
  String toString() => isBlank
      ? 'EduClozeSegment.blank(#$blankIndex: "$text"${hint == null ? '' : ' | $hint'})'
      : 'EduClozeSegment("$text")';
}

/// Active-recall blank-filling / tap-to-reveal memory card specification.
final class EduLabClozeRecallSpec {
  const EduLabClozeRecallSpec({required this.prompt, required this.segments, this.sourceRef, this.label, this.predict});

  static const int maxBlanks = 8;

  final String prompt;
  final String? sourceRef;
  final List<EduClozeSegment> segments;
  final String? label;

  /// Optional "先猜后看" micro-gate attached to this lab.
  final EduPredictChallenge? predict;

  String get typeLabel => '主动回忆填空';

  List<EduClozeSegment> get blanks => [
    for (final s in segments)
      if (s.isBlank) s,
  ];

  int get blankCount {
    var count = 0;
    for (final s in segments) {
      if (s.isBlank) count++;
    }
    return count;
  }

  String get plainText {
    final buf = StringBuffer();
    for (final s in segments) {
      buf.write(s.text);
    }
    return buf.toString();
  }

  /// Parses `{{cloze}}` (or `{{cloze|hint}}`) markup into clean segments, capping
  /// interactive blanks at [maxBlanks] and flattening any extra blanks to plain text.
  static List<EduClozeSegment> parseSegments(String template, {int maxBlanks = EduLabClozeRecallSpec.maxBlanks}) {
    if (template.isEmpty) return const [];
    final rawSegments = <EduClozeSegment>[];
    var cursor = 0;
    var blankCount = 0;

    void appendPlain(String piece) {
      if (piece.isEmpty) return;
      if (rawSegments.isNotEmpty && !rawSegments.last.isBlank) {
        rawSegments[rawSegments.length - 1] = EduClozeSegment(text: '${rawSegments.last.text}$piece');
      } else {
        rawSegments.add(EduClozeSegment(text: piece));
      }
    }

    while (cursor < template.length) {
      final open = template.indexOf('{{', cursor);
      if (open < 0) {
        appendPlain(template.substring(cursor));
        break;
      }
      if (open > cursor) {
        appendPlain(template.substring(cursor, open));
      }
      final close = template.indexOf('}}', open + 2);
      if (close < 0) {
        // Unclosed `{{` degrades gracefully to literal text rather than dropping prose.
        appendPlain(template.substring(open));
        break;
      }
      final inner = template.substring(open + 2, close).trim();
      cursor = close + 2;
      if (inner.isEmpty) continue;

      String answer = inner;
      String? hint;
      final pipe = inner.indexOf('|');
      if (pipe > 0) {
        final left = inner.substring(0, pipe).trim();
        final right = inner.substring(pipe + 1).trim();
        if (left.isNotEmpty) {
          answer = left;
          hint = right.isEmpty ? null : right;
        }
      }

      if (blankCount < maxBlanks) {
        rawSegments.add(EduClozeSegment(text: answer, isBlank: true, blankIndex: blankCount++, hint: hint));
      } else {
        // Cap interactive blanks cleanly without leaking raw `{{}}` braces.
        appendPlain(answer);
      }
    }

    return UnmodifiableListView(rawSegments);
  }

  static EduLabClozeRecallSpec? tryParse(Map<String, Object?> map) {
    final type = _str(map['type'])?.toLowerCase();
    if (type != 'cloze_recall' && type != 'cloze' && type != 'recall') {
      return null;
    }

    List<EduClozeSegment> segments = const [];
    final template = _str(map['text'] ?? map['body'] ?? map['template'] ?? map['content'] ?? map['passage']);
    if (template != null) {
      segments = parseSegments(template);
    } else if (map['segments'] is List) {
      segments = _parseExplicitSegments(map['segments']! as List);
    }

    final blanks = segments.where((s) => s.isBlank).length;
    if (segments.isEmpty || blanks == 0) return null;

    final prompt = _str(map['prompt'] ?? map['title'] ?? map['question'] ?? map['topic']) ?? '核心要点主动回忆';
    final sourceRef = _str(map['sourceRef'] ?? map['source_ref'] ?? map['source'] ?? map['ref']);

    return EduLabClozeRecallSpec(
      prompt: prompt,
      sourceRef: sourceRef,
      segments: segments,
      label: _str(map['label']),
      predict: EduPredictChallenge.tryParse(map['predict'] ?? map['predictChallenge']),
    );
  }

  static List<EduClozeSegment> _parseExplicitSegments(List<Object?> raw) {
    final result = <EduClozeSegment>[];
    var blankCount = 0;

    void appendPlain(String piece) {
      if (piece.isEmpty) return;
      if (result.isNotEmpty && !result.last.isBlank) {
        result[result.length - 1] = EduClozeSegment(text: '${result.last.text}$piece');
      } else {
        result.add(EduClozeSegment(text: piece));
      }
    }

    for (final item in raw) {
      if (item is String) {
        appendPlain(item);
        continue;
      }
      if (item is! Map) continue;
      final m = Map<String, Object?>.from(item);
      final blankVal = _str(m['blank'] ?? m['cloze']);
      final isBlankFlag = m['isBlank'] == true || m['is_blank'] == true || blankVal != null;
      final text = blankVal ?? _str(m['text']);
      if (text == null) continue;
      if (isBlankFlag && blankCount < maxBlanks) {
        result.add(EduClozeSegment(text: text, isBlank: true, blankIndex: blankCount++, hint: _str(m['hint'])));
      } else {
        appendPlain(text);
      }
    }
    return UnmodifiableListView(result);
  }
}

/// Lightweight "先猜后看" (Predict-Observe-Explain) micro-challenge specification
/// that any step or interactive lab can attach before revealing its content.
final class EduPredictChallenge {
  const EduPredictChallenge({
    required this.question,
    required this.options,
    this.correctIndex,
    this.revealExplanation = '',
  });

  static const int minOptions = 2;
  static const int maxOptions = 4;

  final String question;
  final List<String> options;

  /// Optional 0-based index of the accurate prediction; `null` for open reflection.
  final int? correctIndex;
  final String revealExplanation;

  bool get hasCorrectAnswer => correctIndex != null;

  bool isCorrect(int index) => correctIndex != null && index == correctIndex;

  static EduPredictChallenge? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final question = _str(map['question'] ?? map['prompt'] ?? map['title']);
    if (question == null) return null;

    final rawOptions = map['options'] ?? map['choices'];
    if (rawOptions is! List) return null;

    final options = <String>[];
    for (final item in rawOptions) {
      if (options.length >= maxOptions) break;
      String? label;
      if (item is String) {
        label = _str(item);
      } else if (item is Map) {
        final m = Map<String, Object?>.from(item);
        label = _str(m['label'] ?? m['text'] ?? m['title']);
      }
      if (label != null) options.add(label);
    }
    if (options.length < minOptions) return null;

    final rawCorrect = map['correctIndex'] ?? map['correct_index'] ?? map['answerIndex'] ?? map['answer_index'];
    int? correctIndex;
    if (rawCorrect is num && rawCorrect.isFinite) {
      final idx = rawCorrect.toInt();
      if (idx >= 0 && idx < options.length) {
        correctIndex = idx;
      }
    } else if (rawCorrect is String) {
      final trimmed = rawCorrect.trim();
      final parsedInt = int.tryParse(trimmed);
      if (parsedInt != null && parsedInt >= 0 && parsedInt < options.length) {
        correctIndex = parsedInt;
      } else if (trimmed.length == 1) {
        final letterIdx = trimmed.toUpperCase().codeUnitAt(0) - 0x41; // 'A'..'D'
        if (letterIdx >= 0 && letterIdx < options.length) {
          correctIndex = letterIdx;
        }
      }
    }

    final explanation =
        _str(
          map['revealExplanation'] ??
              map['reveal_explanation'] ??
              map['explanation'] ??
              map['explain'] ??
              map['reveal'],
        ) ??
        '';

    return EduPredictChallenge(
      question: question,
      options: UnmodifiableListView(options),
      correctIndex: correctIndex,
      revealExplanation: explanation,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduPredictChallenge) return false;
    if (question != other.question ||
        correctIndex != other.correctIndex ||
        revealExplanation != other.revealExplanation ||
        options.length != other.options.length) {
      return false;
    }
    for (var i = 0; i < options.length; i++) {
      if (options[i] != other.options[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(question, Object.hashAll(options), correctIndex, revealExplanation);
}

String? _str(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}
