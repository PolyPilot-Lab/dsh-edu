// Spatial branching patch engine for DSH-EDU infinite whiteboard blocks
// (```dsh-board-patch JSON fences).
// Pure Dart — kept in lib/board/ with zero lib/ui/ imports.

import 'dart:convert';

import 'edu_board_cue.dart';
import 'edu_board_model.dart';
import 'edu_lab_humanities_spec.dart' show EduPredictChallenge;

const int _maxPatchBlockChars = 64 * 1024;
const int _maxOpsPerBlock = 24;
const int _maxStepsPerOp = 24;

/// Discriminant for [EduBoardPatchOp].
enum EduBoardPatchKind {
  appendStep,
  branchFrom,
  updateStep,
  replaceStep;

  static EduBoardPatchKind? parse(Object? raw) {
    if (raw is! String) return null;
    return switch (raw.trim().toLowerCase()) {
      'append_step' || 'append_steps' || 'append' || 'add_step' || 'add_steps' => EduBoardPatchKind.appendStep,
      'branch_from' || 'branch' || 'fork_from' || 'side_branch' => EduBoardPatchKind.branchFrom,
      'update_step' || 'update' || 'edit_step' || 'patch_step' => EduBoardPatchKind.updateStep,
      'replace_step' || 'replace' => EduBoardPatchKind.replaceStep,
      _ => null,
    };
  }
}

/// Spatial connector linking a source step card to a side-branch column spawned from it.
final class EduBoardBranchLink {
  const EduBoardBranchLink({
    required this.fromStepId,
    required this.toColumnId,
    this.label,
  });

  final String fromStepId;
  final String toColumnId;
  final String? label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardBranchLink &&
          fromStepId == other.fromStepId &&
          toColumnId == other.toColumnId &&
          label == other.label;

  @override
  int get hashCode => Object.hash(fromStepId, toColumnId, label);

  @override
  String toString() => 'EduBoardBranchLink(fromStepId: $fromStepId, toColumnId: $toColumnId, label: $label)';
}

/// Unplaced step payload carried inside a board patch operation.
final class EduBoardStepDraft {
  const EduBoardStepDraft({
    this.id,
    this.kind = EduStepKind.derivation,
    this.title,
    this.body = '',
    this.formula,
    this.why,
    this.tag,
    this.say,
    this.lab,
    this.uiJson,
    this.cues = const [],
    this.cuePhrases = const {},
    this.blockPhrases = const {},
    this.predict,
    this.sourceRef,
    this.closedBook,
    this.allowScratchpad = false,
  });

  final String? id;
  final EduStepKind kind;
  final String? title;
  final String body;
  final String? formula;
  final String? why;
  final String? tag;
  final String? say;
  final EduLabSpec? lab;
  final String? uiJson;
  final List<EduBoardCue> cues;
  final Map<String, String> cuePhrases;
  final Map<String, String> blockPhrases;
  final EduPredictChallenge? predict;
  final EduStepSourceRef? sourceRef;
  final EduStepClosedBookSpec? closedBook;
  final bool allowScratchpad;

  bool get hasContent =>
      body.isNotEmpty || formula != null || lab != null || uiJson != null || closedBook != null;

  static EduBoardStepDraft? tryParse(Object? raw, {bool allowTopLevelId = true}) {
    if (raw is! Map) return null;
    final m = Map<String, Object?>.from(raw);
    final rawId = allowTopLevelId ? _str(m['id']) : _str(m['newId']);
    final body = _str(m['body'] ?? m['text']) ?? '';
    final formula = _str(m['formula'] ?? m['latex']);
    final lab = EduLabSpec.tryParse(m['lab']);
    final uiJson = parseEduBoardUiJson(m['ui'] ?? m['uiJson']);
    final predict = EduPredictChallenge.tryParse(m['predict'] ?? m['predictChallenge']);
    final sourceRef = EduStepSourceRef.tryParse(m['sourceRef'] ?? m['source_ref'] ?? m['source']);
    final closedBook = EduStepClosedBookSpec.tryParse(
      m['closedBook'] ?? m['closed_book'] ?? m['retest'],
      legacyFallbackKey: rawId == null ? 'variant_1' : '${rawId}_retest',
    );
    if (body.isEmpty && formula == null && lab == null && uiJson == null && closedBook == null) return null;

    final rawCues = m['cues'];
    final (cues, cuePhrases) = _parsePatchCuesWithPhrases(
      rawCues,
      explicitPhrases: m['cuePhrases'] ?? m['cue_phrases'],
    );
    final blockPhrases = parseEduBoardBlockPhrases(
      m['blockPhrases'] ?? m['block_phrases'] ?? m['beats'],
    );
    final allowScratchpad =
        m['scratchpad'] == true || m['allowScratchpad'] == true || m['allow_scratchpad'] == true;

    return EduBoardStepDraft(
      id: rawId,
      kind: EduStepKind.parse(m['kind']),
      title: _str(m['title']),
      body: body,
      formula: formula,
      why: _str(m['why']),
      tag: _str(m['tag']),
      say: _str(m['say'] ?? m['narration']),
      lab: lab,
      uiJson: uiJson,
      cues: List.unmodifiable(cues),
      cuePhrases: cuePhrases.isEmpty ? const {} : Map.unmodifiable(cuePhrases),
      blockPhrases: blockPhrases.isEmpty ? const {} : Map.unmodifiable(blockPhrases),
      predict: predict,
      sourceRef: sourceRef,
      closedBook: closedBook,
      allowScratchpad: allowScratchpad,
    );
  }
}

/// Sealed incremental patch operations that mutate an [EduBoardDoc] without wiping the board.
sealed class EduBoardPatchOp {
  const EduBoardPatchOp();

  EduBoardPatchKind get kind;

  /// Parses a single patch object, a list of patch objects, or a wrapper (`{"patches": [...]}` / `{"ops": [...]}`).
  static List<EduBoardPatchOp> parseList(Object? raw) {
    if (raw is Map) {
      final map = Map<String, Object?>.from(raw);
      if (map['patches'] is List) return parseList(map['patches']);
      if (map['ops'] is List) return parseList(map['ops']);
      if (map['operations'] is List) return parseList(map['operations']);
      final single = tryParseOne(map);
      return single == null ? const [] : [single];
    }
    if (raw is! List) return const [];
    final out = <EduBoardPatchOp>[];
    for (final item in raw.take(_maxOpsPerBlock)) {
      if (item is! Map) continue;
      final parsed = tryParseOne(Map<String, Object?>.from(item));
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  static EduBoardPatchOp? tryParseOne(Map<String, Object?> map) {
    final opKind = EduBoardPatchKind.parse(map['op'] ?? map['type'] ?? map['action']);
    if (opKind == null) return null;

    return switch (opKind) {
      EduBoardPatchKind.appendStep => _parseAppendStep(map),
      EduBoardPatchKind.branchFrom => _parseBranchFrom(map),
      EduBoardPatchKind.updateStep => _parseUpdateStep(map),
      EduBoardPatchKind.replaceStep => _parseReplaceStep(map),
    };
  }

  static EduBoardAppendStepPatch? _parseAppendStep(Map<String, Object?> map) {
    final steps = _parseDraftSteps(map, allowInlineFallback: true);
    if (steps.isEmpty) return null;
    final colId = _str(map['columnId'] ?? map['column_id'] ?? map['column']);
    return EduBoardAppendStepPatch(
      columnId: colId,
      steps: List.unmodifiable(steps),
    );
  }

  static EduBoardBranchFromPatch? _parseBranchFrom(Map<String, Object?> map) {
    final fromStepId = _stepRefString(
      map['fromStepId'] ?? map['from_step_id'] ?? map['fromStep'] ?? map['from'] ?? map['stepId'] ?? map['parentStepId'],
    );
    if (fromStepId == null) return null;
    final steps = _parseDraftSteps(map, allowInlineFallback: false);
    if (steps.isEmpty) return null;
    final branchTitle = _str(map['branchTitle'] ?? map['branch_title'] ?? map['columnTitle'] ?? map['title']) ?? '延伸讲解';
    final branchColId = _str(map['branchColumnId'] ?? map['toColumnId'] ?? map['columnId'] ?? map['column_id']);
    final label = _str(map['label'] ?? map['linkLabel'] ?? map['edgeLabel']);
    return EduBoardBranchFromPatch(
      fromStepId: fromStepId,
      branchTitle: branchTitle,
      steps: List.unmodifiable(steps),
      branchColumnId: branchColId,
      label: label,
    );
  }

  static EduBoardUpdateStepPatch? _parseUpdateStep(Map<String, Object?> map) {
    final rawStepRef = map['stepId'] ?? map['step_id'] ?? map['targetStepId'] ?? map['id'] ?? (map['step'] is Map ? null : map['step']);
    final stepId = _stepRefString(rawStepRef);
    if (stepId == null) return null;

    final fields = map['patch'] is Map
        ? Map<String, Object?>.from(map['patch']! as Map)
        : map['fields'] is Map
        ? Map<String, Object?>.from(map['fields']! as Map)
        : map['updates'] is Map
        ? Map<String, Object?>.from(map['updates']! as Map)
        : map;

    final hasKind = fields['kind'] is String && (fields['kind']! as String).trim().isNotEmpty;
    final hasCues = fields.containsKey('cues') && fields['cues'] != null;
    final hasExplicitPhrases = fields.containsKey('cuePhrases') || fields.containsKey('cue_phrases');
    final (parsedCuesList, parsedCuePhrasesMap) = hasCues
        ? _parsePatchCuesWithPhrases(
            fields['cues'],
            explicitPhrases: fields['cuePhrases'] ?? fields['cue_phrases'],
          )
        : (const <EduBoardCue>[], _parseCuePhrasesMap(fields['cuePhrases'] ?? fields['cue_phrases']));
    final parsedCues = hasCues ? List<EduBoardCue>.unmodifiable(parsedCuesList) : null;
    final parsedCuePhrases = (hasCues || hasExplicitPhrases)
        ? (parsedCuePhrasesMap.isEmpty ? const <String, String>{} : Map<String, String>.unmodifiable(parsedCuePhrasesMap))
        : null;
    final hasBlockPhrases =
        fields.containsKey('blockPhrases') || fields.containsKey('block_phrases') || fields.containsKey('beats');
    final parsedBlockPhrasesMap = hasBlockPhrases
        ? parseEduBoardBlockPhrases(fields['blockPhrases'] ?? fields['block_phrases'] ?? fields['beats'])
        : const <String, String>{};
    final parsedBlockPhrases = hasBlockPhrases
        ? (parsedBlockPhrasesMap.isEmpty
            ? const <String, String>{}
            : Map<String, String>.unmodifiable(parsedBlockPhrasesMap))
        : null;
    final predict = EduPredictChallenge.tryParse(fields['predict'] ?? fields['predictChallenge']);
    final sourceRef = EduStepSourceRef.tryParse(fields['sourceRef'] ?? fields['source_ref'] ?? fields['source']);
    final closedBook = EduStepClosedBookSpec.tryParse(
      fields['closedBook'] ?? fields['closed_book'] ?? fields['retest'],
      legacyFallbackKey: '${stepId}_retest',
    );
    final rawScratchpad = fields['scratchpad'] ?? fields['allowScratchpad'] ?? fields['allow_scratchpad'];
    final allowScratchpad = rawScratchpad is bool ? rawScratchpad : null;

    final uiJson = parseEduBoardUiJson(fields['ui'] ?? fields['uiJson']);
    final patch = EduBoardUpdateStepPatch(
      stepId: stepId,
      stepKind: hasKind ? EduStepKind.parse(fields['kind']) : null,
      title: _str(fields['title']),
      body: _str(fields['body'] ?? fields['text']),
      formula: _str(fields['formula'] ?? fields['latex']),
      why: _str(fields['why']),
      tag: _str(fields['tag']),
      say: _str(fields['say'] ?? fields['narration']),
      lab: EduLabSpec.tryParse(fields['lab']),
      uiJson: uiJson,
      clearUi: uiJson == null && (fields.containsKey('ui') || fields.containsKey('uiJson')),
      cues: parsedCues,
      cuePhrases: parsedCuePhrases,
      blockPhrases: parsedBlockPhrases,
      predict: predict,
      sourceRef: sourceRef,
      closedBook: closedBook,
      allowScratchpad: allowScratchpad,
    );
    return patch.hasUpdates ? patch : null;
  }

  static EduBoardReplaceStepPatch? _parseReplaceStep(Map<String, Object?> map) {
    final rawStepRef = map['stepId'] ?? map['step_id'] ?? map['targetStepId'] ?? map['target'] ?? (map['step'] is Map ? null : map['step']);
    final stepId = _stepRefString(rawStepRef);
    if (stepId == null) return null;

    EduBoardStepDraft? draft;
    if (map['step'] is Map) {
      draft = EduBoardStepDraft.tryParse(map['step']);
    } else if (map['replacement'] is Map) {
      draft = EduBoardStepDraft.tryParse(map['replacement']);
    } else if (map['newStep'] is Map) {
      draft = EduBoardStepDraft.tryParse(map['newStep']);
    } else {
      draft = EduBoardStepDraft.tryParse(map, allowTopLevelId: false);
    }
    if (draft == null) return null;

    return EduBoardReplaceStepPatch(stepId: stepId, step: draft);
  }
}

/// Appends 1+ steps to [columnId] (or the last column when null/unmatched).
final class EduBoardAppendStepPatch extends EduBoardPatchOp {
  const EduBoardAppendStepPatch({
    this.columnId,
    required this.steps,
  });

  final String? columnId;
  final List<EduBoardStepDraft> steps;

  @override
  EduBoardPatchKind get kind => EduBoardPatchKind.appendStep;
}

/// Spawns a connected side-branch column anchored to [fromStepId] and records an [EduBoardBranchLink].
final class EduBoardBranchFromPatch extends EduBoardPatchOp {
  const EduBoardBranchFromPatch({
    required this.fromStepId,
    required this.branchTitle,
    required this.steps,
    this.branchColumnId,
    this.label,
  });

  final String fromStepId;
  final String branchTitle;
  final List<EduBoardStepDraft> steps;
  final String? branchColumnId;
  final String? label;

  @override
  EduBoardPatchKind get kind => EduBoardPatchKind.branchFrom;
}

/// Updates selected fields (`body`, `formula`, `why`, `say`, `cues`, etc.) of an existing step in place.
final class EduBoardUpdateStepPatch extends EduBoardPatchOp {
  const EduBoardUpdateStepPatch({
    required this.stepId,
    this.stepKind,
    this.title,
    this.body,
    this.formula,
    this.why,
    this.tag,
    this.say,
    this.lab,
    this.uiJson,
    this.clearUi = false,
    this.cues,
    this.cuePhrases,
    this.blockPhrases,
    this.predict,
    this.sourceRef,
    this.closedBook,
    this.allowScratchpad,
  });

  final String stepId;
  final EduStepKind? stepKind;
  final String? title;
  final String? body;
  final String? formula;
  final String? why;
  final String? tag;
  final String? say;
  final EduLabSpec? lab;
  final String? uiJson;

  /// Only an omitted field inherits the old card. An invalid replacement
  /// must not leave an unrelated illustration next to the new body.
  final bool clearUi;
  final List<EduBoardCue>? cues;
  final Map<String, String>? cuePhrases;
  final Map<String, String>? blockPhrases;
  final EduPredictChallenge? predict;
  final EduStepSourceRef? sourceRef;
  final EduStepClosedBookSpec? closedBook;
  final bool? allowScratchpad;

  bool get hasUpdates =>
      stepKind != null ||
      title != null ||
      body != null ||
      formula != null ||
      why != null ||
      tag != null ||
      say != null ||
      lab != null ||
      uiJson != null ||
      clearUi ||
      cues != null ||
      cuePhrases != null ||
      blockPhrases != null ||
      predict != null ||
      sourceRef != null ||
      closedBook != null ||
      allowScratchpad != null;

  @override
  EduBoardPatchKind get kind => EduBoardPatchKind.updateStep;
}

/// Replaces an existing step with [step] while preserving its column and global order.
final class EduBoardReplaceStepPatch extends EduBoardPatchOp {
  const EduBoardReplaceStepPatch({
    required this.stepId,
    required this.step,
  });

  final String stepId;
  final EduBoardStepDraft step;

  @override
  EduBoardPatchKind get kind => EduBoardPatchKind.replaceStep;
}

/// Result of applying a sequence of [EduBoardPatchOp]s to a base [EduBoardDoc].
final class EduBoardPatchedResult {
  const EduBoardPatchedResult({
    required this.doc,
    required this.branchLinks,
    required this.addedStepIds,
    this.focusStepId,
  });

  final EduBoardDoc doc;
  final List<EduBoardBranchLink> branchLinks;
  final List<String> addedStepIds;
  final String? focusStepId;
}

final _patchFenceRe = RegExp(
  r'^[ \t]*(`{3,}|~{3,})[ \t]*dsh-board-patch[ \t]*\r?\n([\s\S]*?)\r?\n[ \t]*\1[ \t]*$',
  multiLine: true,
);

final _openPatchFenceTailRe = RegExp(
  r'(`{3,}|~{3,})[ \t]*dsh-board-patch(?![A-Za-z0-9_-])[\s\S]*$',
  multiLine: true,
);

/// Result of extracting both closed and still-streaming ```` ```dsh-board-patch ```` fences.
final class EduBoardPatchStreamSnapshot {
  const EduBoardPatchStreamSnapshot({
    required this.ops,
    required this.isStreaming,
    this.pendingStepTitle,
  });

  final List<EduBoardPatchOp> ops;
  final bool isStreaming;
  final String? pendingStepTitle;
}

/// Extracts all valid [EduBoardPatchOp] directives from closed ```` ```dsh-board-patch ```` fences.
List<EduBoardPatchOp> extractEduBoardPatches(String text) {
  if (!text.contains('dsh-board-patch')) return const [];
  final out = <EduBoardPatchOp>[];
  for (final match in _patchFenceRe.allMatches(text)) {
    final body = (match.group(2) ?? '').trim();
    if (body.isEmpty || body.length > _maxPatchBlockChars) continue;
    try {
      final decoded = jsonDecode(body);
      out.addAll(EduBoardPatchOp.parseList(decoded));
    } on FormatException {
      // Ignore malformed/incomplete JSON blocks safely.
    }
  }
  return out;
}

final _openPatchFenceHeadRe = RegExp(
  r'^[ \t]*(`{3,}|~{3,})[ \t]*dsh-board-patch(?![A-Za-z0-9_-])[ \t]*\r?\n([\s\S]*)$',
  multiLine: true,
);

/// Extracts all closed patch ops PLUS any completed steps from a trailing open
/// ```` ```dsh-board-patch ```` fence so step 1 renders and speaks immediately while
/// subsequent steps are still streaming.
EduBoardPatchStreamSnapshot extractStreamingEduBoardPatches(String text) {
  if (!text.contains('dsh-board-patch')) {
    return const EduBoardPatchStreamSnapshot(ops: [], isStreaming: false);
  }
  final ops = <EduBoardPatchOp>[];
  var tailStart = 0;
  for (final match in _patchFenceRe.allMatches(text)) {
    tailStart = match.end;
    final body = (match.group(2) ?? '').trim();
    if (body.isEmpty || body.length > _maxPatchBlockChars) continue;
    try {
      final decoded = jsonDecode(body);
      ops.addAll(EduBoardPatchOp.parseList(decoded));
    } on FormatException {
      // Ignore malformed closed blocks safely.
    }
  }

  final tail = tailStart < text.length ? text.substring(tailStart) : '';
  final openMatch = _openPatchFenceHeadRe.firstMatch(tail);
  if (openMatch == null) {
    return EduBoardPatchStreamSnapshot(ops: List.unmodifiable(ops), isStreaming: false);
  }

  final openBody = (openMatch.group(2) ?? '').trimLeft();
  if (openBody.isEmpty || openBody.length > _maxPatchBlockChars) {
    return EduBoardPatchStreamSnapshot(ops: List.unmodifiable(ops), isStreaming: true);
  }

  // While the closing delimiter arrives character by character, the JSON
  // immediately above it is already complete (including inline append_step).
  final lastLine = openBody.lastIndexOf('\n');
  final closing = lastLine < 0 ? '' : openBody.substring(lastLine + 1).trim();
  final partialFence = closing.isNotEmpty && openMatch.group(1)!.startsWith(closing);
  final partial = _parseStreamingPatchPayload(partialFence ? openBody.substring(0, lastLine) : openBody);
  if (partial.ops.isNotEmpty) {
    ops.addAll(partial.ops);
  }
  return EduBoardPatchStreamSnapshot(
    ops: List.unmodifiable(ops),
    isStreaming: true,
    pendingStepTitle: partial.pendingStepTitle,
  );
}

/// Removes closed and trailing still-streaming ```` ```dsh-board-patch ```` fences
/// so chat bubbles and voice TTS never display or read raw patch JSON.
String stripEduBoardPatchFences(String text) {
  if (!text.contains('dsh-board-patch')) return text;
  var cleaned = text.replaceAll(_patchFenceRe, '');
  cleaned = cleaned.replaceAll(_openPatchFenceTailRe, '');
  return cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Applies [patches] sequentially to [base], guaranteeing unique step & column IDs,
/// contiguous 0-based [EduBoardStep.order], and preserved spatial [branchLinks].
EduBoardPatchedResult applyEduBoardPatches(
  EduBoardDoc base,
  List<EduBoardPatchOp> patches, {
  List<EduBoardBranchLink> existingLinks = const [],
}) {
  if (patches.isEmpty) {
    return EduBoardPatchedResult(
      doc: base,
      branchLinks: List.unmodifiable(existingLinks),
      addedStepIds: const [],
    );
  }

  final workingColumns = <_MutableColumn>[
    for (final col in base.columns)
      _MutableColumn(id: col.id, title: col.title, steps: List<EduBoardStep>.of(col.steps)),
  ];
  final seenColumnIds = <String>{for (final c in workingColumns) c.id};
  final seenStepIds = <String>{for (final s in base.steps) s.id};
  final links = List<EduBoardBranchLink>.of(existingLinks);
  final addedStepIds = <String>[];
  String? focusStepId;
  var branchCounter = existingLinks.length;

  int totalSteps() => workingColumns.fold(0, (sum, c) => sum + c.steps.length);

  String uniqueStepId(String? rawId, String colId, int indexInCol) {
    var candidate = rawId ?? '${colId}_s${indexInCol + 1}';
    if (!seenStepIds.add(candidate)) {
      candidate = '${colId}_$candidate';
      var suffix = 2;
      while (!seenStepIds.add(candidate)) {
        candidate = '${colId}_${rawId ?? 's${indexInCol + 1}'}_$suffix';
        suffix++;
      }
    }
    return candidate;
  }

  String uniqueColumnId(String? requested) {
    if (requested != null && seenColumnIds.add(requested)) return requested;
    final baseName = requested ?? 'branch_${branchCounter + 1}';
    if (seenColumnIds.add(baseName)) return baseName;
    var suffix = 2;
    while (true) {
      final candidate = '${baseName}_$suffix';
      if (seenColumnIds.add(candidate)) return candidate;
      suffix++;
    }
  }

  _StepLocation? resolveStep(String needle) {
    final trimmed = needle.trim();
    if (trimmed.isEmpty) return null;

    // 1. Exact ID match.
    for (var ci = 0; ci < workingColumns.length; ci++) {
      final steps = workingColumns[ci].steps;
      for (var si = 0; si < steps.length; si++) {
        if (steps[si].id == trimmed) return _StepLocation(ci, si);
      }
    }

    // 2. Suffix match (e.g. "s2" matching "c1_s2").
    for (var ci = 0; ci < workingColumns.length; ci++) {
      final steps = workingColumns[ci].steps;
      for (var si = 0; si < steps.length; si++) {
        if (steps[si].id.endsWith('_$trimmed')) return _StepLocation(ci, si);
      }
    }

    // 3. 1-based ordinal alias ("2", "s2", "step2", "step_2").
    final orderIndex = _parseOneBasedAlias(trimmed);
    if (orderIndex != null) {
      var seen = 0;
      for (var ci = 0; ci < workingColumns.length; ci++) {
        final steps = workingColumns[ci].steps;
        if (orderIndex < seen + steps.length) {
          return _StepLocation(ci, orderIndex - seen);
        }
        seen += steps.length;
      }
    }
    return null;
  }

  EduBoardStep materializeStep(
    EduBoardStepDraft draft, {
    required String stepId,
    required int columnIndex,
    required int order,
  }) {
    final (boundCues, boundPhrases) = _bindCuesAndPhrases(draft.cues, draft.cuePhrases, stepId);
    return EduBoardStep(
      id: stepId,
      columnIndex: columnIndex,
      order: order,
      kind: draft.kind,
      title: draft.title ?? '第 ${order + 1} 步',
      body: draft.body,
      formula: draft.formula,
      why: draft.why,
      tag: draft.tag,
      say: draft.say,
      lab: draft.lab,
      uiJson: draft.uiJson,
      cues: boundCues,
      cuePhrases: boundPhrases,
      blockPhrases: draft.blockPhrases,
      predict: draft.predict,
      sourceRef: draft.sourceRef,
      closedBook: draft.closedBook,
      allowScratchpad: draft.allowScratchpad,
    );
  }

  for (final op in patches) {
    switch (op) {
      case EduBoardAppendStepPatch(:final columnId, :final steps):
        final validDrafts = [for (final d in steps) if (d.hasContent) d];
        if (validDrafts.isEmpty) continue;

        _MutableColumn targetCol;
        if (workingColumns.isEmpty) {
          final cid = uniqueColumnId(columnId ?? 'c1');
          targetCol = _MutableColumn(id: cid, title: base.title, steps: []);
          workingColumns.add(targetCol);
        } else {
          _MutableColumn? matched;
          if (columnId != null) {
            for (final c in workingColumns) {
              if (c.id == columnId) {
                matched = c;
                break;
              }
            }
          }
          targetCol = matched ?? workingColumns.last;
        }
        final colIndex = workingColumns.indexOf(targetCol);
        String? firstAdded;
        for (final draft in validDrafts) {
          final stepId = uniqueStepId(draft.id, targetCol.id, targetCol.steps.length);
          final step = materializeStep(
            draft,
            stepId: stepId,
            columnIndex: colIndex,
            order: totalSteps(),
          );
          targetCol.steps.add(step);
          addedStepIds.add(stepId);
          firstAdded ??= stepId;
        }
        if (firstAdded != null) focusStepId = firstAdded;

      case EduBoardBranchFromPatch(:final fromStepId, :final branchTitle, :final steps, :final branchColumnId, :final label):
        final validDrafts = [for (final d in steps) if (d.hasContent) d];
        if (validDrafts.isEmpty) continue;

        final resolvedFrom = resolveStep(fromStepId);
        final resolvedFromId = resolvedFrom == null
            ? fromStepId.trim()
            : workingColumns[resolvedFrom.colIndex].steps[resolvedFrom.stepIndex].id;

        branchCounter++;
        final newColId = uniqueColumnId(branchColumnId);
        final newCol = _MutableColumn(id: newColId, title: branchTitle, steps: []);
        final newColIdx = workingColumns.length;
        workingColumns.add(newCol);

        String? firstAdded;
        for (final draft in validDrafts) {
          final stepId = uniqueStepId(draft.id, newColId, newCol.steps.length);
          final step = materializeStep(
            draft,
            stepId: stepId,
            columnIndex: newColIdx,
            order: totalSteps(),
          );
          newCol.steps.add(step);
          addedStepIds.add(stepId);
          firstAdded ??= stepId;
        }

        links.add(
          EduBoardBranchLink(
            fromStepId: resolvedFromId,
            toColumnId: newColId,
            label: label ?? branchTitle,
          ),
        );
        if (firstAdded != null) focusStepId = firstAdded;

      case EduBoardUpdateStepPatch():
        final loc = resolveStep(op.stepId);
        if (loc == null) continue;
        final existing = workingColumns[loc.colIndex].steps[loc.stepIndex];
        final (nextCues, nextCuePhrases) = op.cues == null
            ? (existing.cues, op.cuePhrases ?? existing.cuePhrases)
            : _bindCuesAndPhrases(op.cues!, op.cuePhrases ?? const {}, existing.id);
        final updated = EduBoardStep(
          id: existing.id,
          columnIndex: loc.colIndex,
          order: existing.order,
          kind: op.stepKind ?? existing.kind,
          title: op.title ?? existing.title,
          body: op.body ?? existing.body,
          formula: op.formula ?? existing.formula,
          why: op.why ?? existing.why,
          tag: op.tag ?? existing.tag,
          say: op.say ?? existing.say,
          lab: op.lab ?? existing.lab,
          uiJson: op.clearUi ? null : op.uiJson ?? existing.uiJson,
          cues: nextCues,
          cuePhrases: nextCuePhrases,
          blockPhrases: op.blockPhrases ?? existing.blockPhrases,
          predict: op.predict ?? existing.predict,
          sourceRef: op.sourceRef ?? existing.sourceRef,
          closedBook: op.closedBook ?? existing.closedBook,
          allowScratchpad: op.allowScratchpad ?? existing.allowScratchpad,
        );
        // Reject the whole edit if parseEduBoard would drop this step on reload.
        if (_str(updated.body) == null &&
            _str(updated.formula) == null &&
            updated.lab == null &&
            updated.uiJson == null &&
            updated.closedBook == null) {
          continue;
        }
        workingColumns[loc.colIndex].steps[loc.stepIndex] = updated;
        focusStepId = existing.id;

      case EduBoardReplaceStepPatch(:final stepId, :final step):
        if (!step.hasContent) continue;
        final loc = resolveStep(stepId);
        if (loc == null) continue;
        final col = workingColumns[loc.colIndex];
        final existing = col.steps[loc.stepIndex];

        // Allow reusing existing.id while still preventing collision with any other step.
        seenStepIds.remove(existing.id);
        final nextId = uniqueStepId(step.id ?? existing.id, col.id, loc.stepIndex);
        col.steps[loc.stepIndex] = materializeStep(
          step,
          stepId: nextId,
          columnIndex: loc.colIndex,
          order: existing.order,
        );

        // Keep branch links attached if the replaced step took a new ID.
        if (nextId != existing.id) {
          for (var i = 0; i < links.length; i++) {
            if (links[i].fromStepId == existing.id) {
              links[i] = EduBoardBranchLink(
                fromStepId: nextId,
                toColumnId: links[i].toColumnId,
                label: links[i].label,
              );
            }
          }
        }
        focusStepId = nextId;
    }
  }

  // Final normalization pass: guarantee contiguous 0-based order and accurate columnIndex.
  final originalKey = base.effectiveLedgerKey;
  final normalizedColumns = <EduBoardColumn>[];
  final normalizedSteps = <EduBoardStep>[];
  var nextOrder = 0;
  for (final col in workingColumns) {
    if (col.steps.isEmpty) continue;
    final colIdx = normalizedColumns.length;
    final colSteps = <EduBoardStep>[];
    for (final s in col.steps) {
      final placed = EduBoardStep(
        id: s.id,
        columnIndex: colIdx,
        order: nextOrder++,
        kind: s.kind,
        title: s.title,
        body: s.body,
        formula: s.formula,
        why: s.why,
        tag: s.tag,
        say: s.say,
        lab: s.lab,
        uiJson: s.uiJson,
        cues: s.cues,
        cuePhrases: s.cuePhrases,
        blockPhrases: s.blockPhrases,
        predict: s.predict,
        sourceRef: s.sourceRef,
        closedBook: s.closedBook?.bindOriginal(originalKey),
        allowScratchpad: s.allowScratchpad,
      );
      colSteps.add(placed);
      normalizedSteps.add(placed);
    }
    normalizedColumns.add(
      EduBoardColumn(
        id: col.id,
        title: col.title,
        steps: List.unmodifiable(colSteps),
      ),
    );
  }

  final nextDoc = EduBoardDoc(
    id: base.id,
    legacyId: base.legacyId,
    title: base.title,
    subject: base.subject,
    ledgerKey: base.ledgerKey,
    revealStepByStep: base.revealStepByStep,
    columns: List.unmodifiable(normalizedColumns),
    steps: List.unmodifiable(normalizedSteps),
    branchLinks: links.isEmpty ? base.branchLinks : List.unmodifiable(links),
  );

  return EduBoardPatchedResult(
    doc: nextDoc,
    branchLinks: List.unmodifiable(links),
    addedStepIds: List.unmodifiable(addedStepIds),
    focusStepId: focusStepId,
  );
}

final class _MutableColumn {
  _MutableColumn({required this.id, required this.title, required this.steps});

  final String id;
  final String title;
  final List<EduBoardStep> steps;
}

final class _StepLocation {
  const _StepLocation(this.colIndex, this.stepIndex);

  final int colIndex;
  final int stepIndex;
}

final _stepAliasRe = RegExp(r'^(?:s|step)[_-]?(\d+)$', caseSensitive: false);

int? _parseOneBasedAlias(String raw) {
  final asInt = int.tryParse(raw);
  if (asInt != null && asInt >= 1) return asInt - 1;
  final m = _stepAliasRe.firstMatch(raw);
  if (m != null) {
    final idx = int.tryParse(m.group(1)!);
    if (idx != null && idx >= 1) return idx - 1;
  }
  return null;
}

(List<EduBoardCue>, Map<String, String>) _parsePatchCuesWithPhrases(
  Object? rawCues, {
  Object? explicitPhrases,
}) {
  final phrases = _parseCuePhrasesMap(explicitPhrases);
  if (rawCues == null) return (const <EduBoardCue>[], phrases);
  final rawList = switch (rawCues) {
    final List list => list,
    final Map map when map['cues'] is List => map['cues']! as List,
    final Map map when map['actions'] is List => map['actions']! as List,
    final Map map => [map],
    _ => const <Object?>[],
  };
  final cues = <EduBoardCue>[];
  for (final (i, item) in rawList.take(16).indexed) {
    if (item is! Map) continue;
    final m = Map<String, Object?>.from(item);
    final parsed = EduBoardCue.tryParseOne(m, fallbackId: 'patch_cue_$i');
    if (parsed == null) continue;
    cues.add(parsed);
    final phrase = _str(m['atPhrase'] ?? m['at_phrase'] ?? m['phrase']);
    if (phrase != null) {
      phrases[parsed.id] = phrase;
    }
  }
  return (cues, phrases);
}

Map<String, String> _parseCuePhrasesMap(Object? raw) {
  if (raw is! Map) return <String, String>{};
  final out = <String, String>{};
  for (final entry in raw.entries) {
    final k = _str(entry.key);
    final v = _str(entry.value);
    if (k != null && v != null) out[k] = v;
  }
  return out;
}

(List<EduBoardCue>, Map<String, String>) _bindCuesAndPhrases(
  List<EduBoardCue> cues,
  Map<String, String> cuePhrases,
  String stepId,
) {
  if (cues.isEmpty) {
    return (
      const <EduBoardCue>[],
      cuePhrases.isEmpty ? const <String, String>{} : Map<String, String>.unmodifiable(cuePhrases),
    );
  }
  final boundCues = <EduBoardCue>[];
  final boundPhrases = <String, String>{};
  final boundIds = <String>{};
  for (final (i, c) in cues.indexed) {
    final newId = c.id.startsWith('step_${stepId}_')
        ? c.id
        : 'step_${stepId}_${i}_${c.kind.name}_${c.stepId ?? c.stepOrder ?? 'all'}';
    boundIds.add(newId);
    boundCues.add(
      EduBoardCue(
        id: newId,
        kind: c.kind,
        stepId: c.stepId ?? stepId,
        stepOrder: c.stepOrder,
        target: c.target,
        note: c.note,
        color: c.color,
        reveal: c.reveal,
        until: c.until,
        leadMs: c.leadMs,
        word: c.word,
        toStepId: c.toStepId,
        toTarget: c.toTarget,
      ),
    );
    final phrase = cuePhrases[c.id] ?? cuePhrases[newId];
    if (phrase != null && phrase.trim().isNotEmpty) {
      boundPhrases[newId] = phrase.trim();
    }
  }
  // Preserve any additional already-keyed phrase entries that match a bound id.
  for (final entry in cuePhrases.entries) {
    if (boundIds.contains(entry.key) && !boundPhrases.containsKey(entry.key)) {
      boundPhrases[entry.key] = entry.value;
    }
  }
  return (
    List<EduBoardCue>.unmodifiable(boundCues),
    boundPhrases.isEmpty ? const <String, String>{} : Map<String, String>.unmodifiable(boundPhrases),
  );
}

List<EduBoardStepDraft> _parseDraftSteps(Map<String, Object?> map, {required bool allowInlineFallback}) {
  final rawSteps = map['steps'] ?? map['cards'];
  if (rawSteps is List) {
    return [
      for (final item in rawSteps.take(_maxStepsPerOp)) ?EduBoardStepDraft.tryParse(item),
    ];
  }
  if (map['step'] is Map) {
    final single = EduBoardStepDraft.tryParse(map['step']);
    return single == null ? const [] : [single];
  }
  if (allowInlineFallback) {
    final inline = EduBoardStepDraft.tryParse(map);
    return inline == null ? const [] : [inline];
  }
  return const [];
}

String? _stepRefString(Object? raw) {
  if (raw is String) return _str(raw);
  if (raw is num && raw.isFinite) return raw.round().toString();
  return null;
}

String? _str(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  return s.isEmpty ? null : s;
}

// ---------------------------------------------------------------------------
// Incremental streaming scanner for open ```dsh-board-patch JSON fences.
// Mirrors edu_board_stream.dart's balanced object scanning so step 1 appears
// as soon as its JSON object closes, without waiting for the fence to close.

final class _StreamingPatchParse {
  const _StreamingPatchParse({required this.ops, this.pendingStepTitle});

  final List<EduBoardPatchOp> ops;
  final String? pendingStepTitle;
}

_StreamingPatchParse _parseStreamingPatchPayload(String raw) {
  final trimmed = raw.trimLeft();
  if (trimmed.isEmpty) return const _StreamingPatchParse(ops: []);

  // Fast path: the JSON payload is already complete before the closing fence arrived.
  try {
    final decoded = jsonDecode(trimmed);
    final parsed = EduBoardPatchOp.parseList(decoded);
    if (parsed.isNotEmpty) return _StreamingPatchParse(ops: parsed);
  } on FormatException {
    // Still streaming — scan incrementally below.
  }

  final cursor = _PatchJsonCursor(trimmed);
  cursor.skipWs();
  if (cursor.isEof) return const _StreamingPatchParse(ops: []);
  if (cursor.peek == 0x5B) {
    return _parseStreamingPatchArray(cursor);
  }
  if (cursor.peek == 0x7B) {
    return _parseStreamingPatchObject(cursor);
  }
  return const _StreamingPatchParse(ops: []);
}

_StreamingPatchParse _parseStreamingPatchArray(_PatchJsonCursor cursor) {
  cursor.pos++; // consume '['
  final ops = <EduBoardPatchOp>[];
  String? pendingTitle;

  while (!cursor.isEof && ops.length < _maxOpsPerBlock) {
    cursor.skipWsAndCommas();
    if (cursor.isEof || cursor.peek == 0x5D) break;
    if (cursor.peek != 0x7B) {
      if (!cursor.skipValue()) break;
      continue;
    }
    final start = cursor.pos;
    final rawObj = cursor.readBalancedObject();
    if (rawObj != null) {
      try {
        final decoded = jsonDecode(rawObj);
        if (decoded is Map) {
          final op = EduBoardPatchOp.tryParseOne(Map<String, Object?>.from(decoded));
          if (op != null) ops.add(op);
        }
      } on FormatException {
        // Ignore malformed item.
      }
      continue;
    }
    // Incomplete trailing patch object inside the array: extract its completed steps.
    final sub = _parseStreamingPatchObject(_PatchJsonCursor(cursor.source.substring(start)));
    ops.addAll(sub.ops);
    pendingTitle = sub.pendingStepTitle ?? pendingTitle;
    break;
  }

  return _StreamingPatchParse(ops: ops, pendingStepTitle: pendingTitle);
}

_StreamingPatchParse _parseStreamingPatchObject(_PatchJsonCursor cursor) {
  cursor.skipWs();
  if (cursor.isEof || cursor.peek != 0x7B) return const _StreamingPatchParse(ops: []);
  cursor.pos++; // consume '{'

  String? opRaw;
  String? fromStepId;
  String? branchTitle;
  String? columnId;
  String? label;
  final completedSteps = <EduBoardStepDraft>[];
  String? pendingTitle;
  final wrapperOps = <EduBoardPatchOp>[];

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
      case 'patches' || 'ops' || 'operations':
        if (cursor.peek == 0x5B) {
          final nested = _parseStreamingPatchArray(cursor);
          wrapperOps.addAll(nested.ops);
          pendingTitle = nested.pendingStepTitle ?? pendingTitle;
          cursor.pos = cursor.length;
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      case 'op' || 'type' || 'action':
        opRaw = _str(cursor.readPrimitiveOrSkip());
      case 'fromStepId' || 'from_step_id' || 'fromStep' || 'from' || 'stepId' || 'parentStepId':
        fromStepId = _stepRefString(cursor.readPrimitiveOrSkip());
      case 'branchTitle' || 'branch_title' || 'columnTitle' || 'title':
        branchTitle = _str(cursor.readPrimitiveOrSkip());
      case 'branchColumnId' || 'toColumnId' || 'columnId' || 'column_id' || 'column':
        columnId = _str(cursor.readPrimitiveOrSkip());
      case 'label' || 'linkLabel' || 'edgeLabel':
        label = _str(cursor.readPrimitiveOrSkip());
      case 'steps' || 'cards':
        if (cursor.peek == 0x5B) {
          final res = _parseStreamingPatchSteps(cursor);
          completedSteps.addAll(res.steps);
          pendingTitle = res.pendingStepTitle ?? pendingTitle;
          if (res.truncated) cursor.pos = cursor.length;
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      case 'step':
        if (cursor.peek == 0x7B) {
          final start = cursor.pos;
          final rawObj = cursor.readBalancedObject();
          if (rawObj != null) {
            try {
              final decoded = jsonDecode(rawObj);
              final draft = EduBoardStepDraft.tryParse(decoded);
              if (draft != null) completedSteps.add(draft);
            } on FormatException {
              // Ignore malformed step.
            }
          } else {
            pendingTitle = _extractPartialTitle(cursor.source.substring(start)) ?? pendingTitle;
            cursor.pos = cursor.length;
          }
        } else if (!cursor.skipValue()) {
          cursor.pos = cursor.length;
        }
      default:
        if (!cursor.skipValue()) cursor.pos = cursor.length;
    }
  }

  if (wrapperOps.isNotEmpty) {
    return _StreamingPatchParse(ops: wrapperOps, pendingStepTitle: pendingTitle);
  }
  if (completedSteps.isEmpty) {
    return _StreamingPatchParse(ops: const [], pendingStepTitle: pendingTitle);
  }

  final opKind = EduBoardPatchKind.parse(opRaw);
  if (opKind == EduBoardPatchKind.branchFrom && fromStepId != null) {
    return _StreamingPatchParse(
      ops: [
        EduBoardBranchFromPatch(
          fromStepId: fromStepId,
          branchTitle: branchTitle ?? '延伸讲解',
          steps: List.unmodifiable(completedSteps),
          branchColumnId: columnId,
          label: label,
        ),
      ],
      pendingStepTitle: pendingTitle,
    );
  }
  if (opKind == EduBoardPatchKind.appendStep) {
    return _StreamingPatchParse(
      ops: [
        EduBoardAppendStepPatch(
          columnId: columnId,
          steps: List.unmodifiable(completedSteps),
        ),
      ],
      pendingStepTitle: pendingTitle,
    );
  }
  return _StreamingPatchParse(ops: const [], pendingStepTitle: pendingTitle);
}

final class _StreamingPatchStepsResult {
  const _StreamingPatchStepsResult({
    required this.steps,
    required this.truncated,
    this.pendingStepTitle,
  });

  final List<EduBoardStepDraft> steps;
  final bool truncated;
  final String? pendingStepTitle;
}

_StreamingPatchStepsResult _parseStreamingPatchSteps(_PatchJsonCursor cursor) {
  cursor.pos++; // consume '['
  final steps = <EduBoardStepDraft>[];
  String? pendingTitle;

  while (!cursor.isEof && steps.length < _maxStepsPerOp) {
    cursor.skipWsAndCommas();
    if (cursor.isEof) {
      return _StreamingPatchStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek == 0x5D) {
      cursor.pos++;
      return _StreamingPatchStepsResult(steps: steps, truncated: false, pendingStepTitle: pendingTitle);
    }
    if (cursor.peek != 0x7B) {
      if (!cursor.skipValue()) {
        return _StreamingPatchStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
      }
      continue;
    }
    final start = cursor.pos;
    final rawObj = cursor.readBalancedObject();
    if (rawObj == null) {
      pendingTitle = _extractPartialTitle(cursor.source.substring(start));
      return _StreamingPatchStepsResult(steps: steps, truncated: true, pendingStepTitle: pendingTitle);
    }
    try {
      final decoded = jsonDecode(rawObj);
      final draft = EduBoardStepDraft.tryParse(decoded);
      if (draft != null) steps.add(draft);
    } on FormatException {
      // Skip malformed step cleanly.
    }
  }
  return _StreamingPatchStepsResult(steps: steps, truncated: false, pendingStepTitle: pendingTitle);
}

String? _extractPartialTitle(String fragment) {
  final cursor = _PatchJsonCursor(fragment);
  cursor.skipWs();
  if (cursor.isEof || cursor.peek != 0x7B) return null;
  cursor.pos++;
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
      return _str(cursor.readStringValue());
    }
    if (!cursor.skipValue()) return null;
  }
  return null;
}

final class _PatchJsonCursor {
  _PatchJsonCursor(this.source);

  final String source;
  int pos = 0;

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

  String? readStringValue() {
    if (isEof || peek != 0x22) return null;
    final start = pos;
    pos++;
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      if (c == 0x5C) {
        pos += 2;
        if (pos > source.length) {
          pos = source.length;
          return null;
        }
        continue;
      }
      if (c == 0x22) {
        pos++;
        try {
          final decoded = jsonDecode(source.substring(start, pos));
          return decoded is String ? decoded : null;
        } on FormatException {
          return null;
        }
      }
      pos++;
    }
    return null;
  }

  Object? readPrimitiveOrSkip() {
    if (isEof) return null;
    if (peek == 0x22) return readStringValue();
    final start = pos;
    if (!skipValue()) return null;
    try {
      return jsonDecode(source.substring(start, pos));
    } on FormatException {
      return null;
    }
  }

  String? readBalancedObject() {
    if (isEof || peek != 0x7B) return null;
    final start = pos;
    var depth = 0;
    var inString = false;
    var escaped = false;
    while (pos < source.length) {
      final c = source.codeUnitAt(pos);
      pos++;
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
      } else if (c == 0x7B) {
        depth++;
      } else if (c == 0x7D) {
        depth--;
        if (depth == 0) {
          return source.substring(start, pos);
        }
      }
    }
    return null;
  }

  bool skipValue() {
    skipWs();
    if (isEof) return false;
    final c = peek;
    if (c == 0x22) return readStringValue() != null;
    if (c == 0x7B || c == 0x5B) {
      final open = c;
      final close = c == 0x7B ? 0x7D : 0x5D;
      var depth = 0;
      var inString = false;
      var escaped = false;
      while (pos < source.length) {
        final ch = source.codeUnitAt(pos);
        pos++;
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == 0x5C) {
            escaped = true;
          } else if (ch == 0x22) {
            inString = false;
          }
          continue;
        }
        if (ch == 0x22) {
          inString = true;
        } else if (ch == open) {
          depth++;
        } else if (ch == close) {
          depth--;
          if (depth == 0) return true;
        }
      }
      return false;
    }
    final start = pos;
    while (pos < source.length) {
      final ch = source.codeUnitAt(pos);
      if (ch == 0x2C || ch == 0x7D || ch == 0x5D || ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D) {
        break;
      }
      pos++;
    }
    return pos > start;
  }
}
