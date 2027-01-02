// Pure-Dart ink-to-vision payload assembly for DSH-EDU infinite whiteboard.
// Selects relevant student handwriting strokes around target step cards (or
// falls back to the latest open-canvas ink cluster), computes tight world-space
// capture rectangles, and builds concise surgical multimodal grading prompts.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'edu_board_beats.dart';
import 'edu_board_choreography.dart';
import 'edu_board_cue.dart';
import 'edu_board_ink.dart';
import 'edu_board_lasso.dart';
import 'edu_board_model.dart';
import 'edu_board_visual_frame.dart';
import 'edu_lab_humanities_spec.dart' show EduPredictChallenge;

/// Cropped world-space handwriting region + step context ready for VLM grading.
final class EduInkRegionCapture {
  const EduInkRegionCapture({
    required this.worldBounds,
    required this.strokes,
    required this.steps,
    this.lassoPolygon = const [],
    this.studentIntent,
  });

  final Rect worldBounds;
  final List<EduInkStroke> strokes;
  final List<EduBoardStep> steps;
  final List<Offset> lassoPolygon;
  final String? studentIntent;

  bool get hasStrokes => strokes.isNotEmpty;

  String? get primaryStepId => steps.isEmpty ? null : steps.first.id;
}

/// The active card can keep its question visible while answer ink restarts,
/// and each visual can finish before or after the handwriting clock.
final class EduBoardLiveReveal {
  const EduBoardLiveReveal({
    required this.stepId,
    required this.writeProgress,
    required this.explainingPrediction,
    required this.visualProgress,
  });

  final String stepId;
  final double writeProgress;
  final bool explainingPrediction;
  final Map<EduBoardVisualTarget, double> visualProgress;

  bool get visible => explainingPrediction || writeProgress > 0 || visualProgress.values.any((p) => p > 0);
  bool get visualsReady => visualProgress.values.every((p) => p >= 1);
  bool get cuesVisible => visualsReady && (!explainingPrediction || writeProgress >= 0.999);
}

/// Trim to the student's visible cards. [liveReveal] overrides the ordinary
/// writing progress for the active step only. An absent visual clock follows
/// handwriting, as on standalone replay. Unverified UI never promotes a
/// protected body to a public prompt.
EduBoardDoc visibleBoardForVision(
  EduBoardDoc doc, {
  required int revealedCount,
  Map<String, double> stepWriteProgress = const {},
  EduBoardLiveReveal? liveReveal,
  Set<String> unlockedPredictStepIds = const {},
  bool Function(String json)? canRenderUi,
}) => visibleBoardSnapshot(
  doc,
  revealedCount: revealedCount,
  stepWriteProgress: stepWriteProgress,
  liveReveal: liveReveal,
  unlockedPredictStepIds: unlockedPredictStepIds,
  canRenderUi: canRenderUi,
  forStudySheet: false,
);

/// Resolve targets against the original document before trimming either view.
/// Archives have no live gate state and retain their saved UI payloads.
EduBoardDoc visibleBoardSnapshot(
  EduBoardDoc doc, {
  required int revealedCount,
  required Map<String, double> stepWriteProgress,
  EduBoardLiveReveal? liveReveal,
  required Set<String>? unlockedPredictStepIds,
  required bool Function(String json)? canRenderUi,
  required bool forStudySheet,
  String Function(String body, EduPredictChallenge predict)? formatPredictionBody,
}) {
  final limit = revealedCount.clamp(0, doc.steps.length);
  final visibleIdSet = <String>{};
  for (final step in doc.steps) {
    if (step.order >= limit) continue;
    if (liveReveal != null && liveReveal.stepId == step.id) {
      if (!liveReveal.visible) continue;
    } else {
      final progress = stepWriteProgress[step.id] ?? 1.0;
      if (!progress.isFinite || progress <= 0.0) continue;
    }
    visibleIdSet.add(step.id);
  }

  final cueTargets = {
    for (final step in doc.steps)
      if (visibleIdSet.contains(step.id) &&
          !step.predictionLocked(unlockedPredictStepIds?.contains(step.id) ?? true) &&
          (liveReveal == null || liveReveal.stepId != step.id || liveReveal.cuesVisible))
        step.id,
  };
  final visibleById = <String, EduBoardStep>{};
  final visibleSteps = <EduBoardStep>[];
  for (final step in doc.steps) {
    if (!visibleIdSet.contains(step.id)) continue;
    final live = liveReveal?.stepId == step.id ? liveReveal : null;
    final sanitized = _sanitizeVisibleStep(
      doc,
      step,
      visibleIdSet: cueTargets,
      writeProgress: live?.writeProgress ?? stepWriteProgress[step.id] ?? 1.0,
      live: live,
      predictUnlocked: unlockedPredictStepIds?.contains(step.id) ?? true,
      hasUi: step.uiJson != null && (unlockedPredictStepIds == null || canRenderUi?.call(step.uiJson!) == true),
      forStudySheet: forStudySheet,
      formatPredictionBody: formatPredictionBody,
    );
    visibleSteps.add(sanitized);
    visibleById[step.id] = sanitized;
  }

  final visibleColumns = <EduBoardColumn>[];
  final visibleColumnIds = <String>{};
  for (final col in doc.columns) {
    final colSteps = <EduBoardStep>[
      for (final step in col.steps) ?visibleById[step.id],
    ];
    if (colSteps.isEmpty) continue;
    visibleColumns.add(EduBoardColumn(id: col.id, title: col.title, steps: List.unmodifiable(colSteps)));
    visibleColumnIds.add(col.id);
  }

  final visibleLinks = [
    for (final link in doc.branchLinks)
      if (visibleIdSet.contains(link.fromStepId) && visibleColumnIds.contains(link.toColumnId)) link,
  ];

  return doc.copyWith(
    steps: List.unmodifiable(visibleSteps),
    columns: List.unmodifiable(visibleColumns),
    branchLinks: List.unmodifiable(visibleLinks),
  );
}

/// Filters [stepRects] to only rectangles belonging to steps in [visibleDoc].
Map<String, Rect> visibleStepRectsForDoc(Map<String, Rect> stepRects, EduBoardDoc visibleDoc) {
  if (stepRects.isEmpty || visibleDoc.steps.isEmpty) return const {};
  final visibleIds = {for (final step in visibleDoc.steps) step.id};
  return {
    for (final entry in stepRects.entries)
      if (visibleIds.contains(entry.key)) entry.key: entry.value,
  };
}

/// Filters [allStrokes] to free-canvas strokes and strokes anchored to steps in
/// [visibleDoc], excluding strokes attached to unrevealed or hidden steps.
List<EduInkStroke> visibleInkStrokesForDoc(List<EduInkStroke> allStrokes, EduBoardDoc visibleDoc) {
  if (allStrokes.isEmpty) return const [];
  final visibleIds = {for (final step in visibleDoc.steps) step.id};
  return List.unmodifiable([
    for (final stroke in allStrokes)
      if (stroke.cardId == null || visibleIds.contains(stroke.cardId)) stroke,
  ]);
}

/// Filters [allStrokes] overlapping or adjacent (within [margin] world units)
/// to any step card in [targetStepIds].
///
/// When [allowLatestClusterFallback] is true and [targetStepIds] yields no
/// nearby strokes (for example, quick capture without an explicit lasso), falls
/// back to the latest connected ink cluster seeded from `allStrokes.last`.
/// Explicit lasso selections must set [allowLatestClusterFallback] to false.
List<EduInkStroke> selectStrokesNearSteps({
  required List<EduInkStroke> allStrokes,
  required Map<String, Rect> stepRects,
  required Set<String> targetStepIds,
  double margin = 64.0,
  bool allowLatestClusterFallback = true,
}) {
  if (allStrokes.isEmpty) return const [];
  final effectiveMargin = margin.isFinite && margin > 0 ? margin : 0.0;

  final targetRects = <Rect>[
    for (final id in targetStepIds)
      if (stepRects[id] case final rect? when _isUsableRect(rect)) rect,
  ];

  if (targetRects.isNotEmpty) {
    final nearby = <EduInkStroke>[];
    for (final stroke in allStrokes) {
      if (stroke.points.isEmpty) continue;
      final b = stroke.bounds;
      if (!_isFiniteRect(b)) continue;
      var matched = false;
      for (final rect in targetRects) {
        if (_rectsWithinMargin(b, rect, effectiveMargin)) {
          matched = true;
          break;
        }
      }
      if (matched) nearby.add(stroke);
    }
    if (nearby.isNotEmpty || !allowLatestClusterFallback) {
      return List.unmodifiable(nearby);
    }
  }

  if (!allowLatestClusterFallback) return const [];
  return _selectLatestInkCluster(allStrokes, gap: effectiveMargin);
}

/// Computes a tight world-space bounding rectangle enclosing [strokes],
/// [stepRects], and optional [lassoPolygon], expanded by [padding] on all sides.
///
/// Returns [Rect.zero] if neither [strokes] (with points), finite non-empty
/// [stepRects], nor finite [lassoPolygon] points are supplied.
Rect computeCaptureWorldRect({
  required List<EduInkStroke> strokes,
  required List<Rect> stepRects,
  List<Offset> lassoPolygon = const [],
  double padding = 28.0,
}) {
  final pad = padding.isFinite && padding > 0 ? padding : 0.0;
  Rect? union;

  void include(Rect r) {
    union = union == null ? r : union!.expandToInclude(r);
  }

  for (final stroke in strokes) {
    if (stroke.points.isEmpty) continue;
    if (_isFiniteRect(stroke.bounds)) {
      include(stroke.bounds);
    }
  }
  for (final rect in stepRects) {
    if (_isUsableRect(rect)) {
      include(rect);
    }
  }
  Rect? polyRect;
  for (final p in lassoPolygon) {
    if (!p.dx.isFinite || !p.dy.isFinite) continue;
    final ptRect = Rect.fromLTRB(p.dx, p.dy, p.dx, p.dy);
    polyRect = polyRect == null ? ptRect : polyRect.expandToInclude(ptRect);
  }
  if (polyRect != null) {
    include(polyRect);
  }

  if (union == null) return Rect.zero;
  return union!.inflate(pad);
}

/// Convenience helper that assembles an [EduInkRegionCapture] from visible board
/// state, selected step ids, optional world-space [lassoPolygon], and canvas
/// ink strokes.
///
/// When [lassoPolygon] is supplied (non-empty), stroke selection uses exact
/// polygon/polyline hit-testing ([selectInkStrokesInLasso]) and never falls
/// back to `_selectLatestInkCluster`.
EduInkRegionCapture captureEduInkRegion({
  required EduBoardDoc doc,
  required List<EduInkStroke> allStrokes,
  required Map<String, Rect> stepRects,
  required Set<String> targetStepIds,
  List<Offset>? lassoPolygon,
  EduLassoGesture? lassoGesture,
  double lassoZoom = 1.0,
  bool allowLatestClusterFallback = true,
  double margin = 64.0,
  double padding = 28.0,
  String? studentIntent,
}) {
  final scopedRects = visibleStepRectsForDoc(stepRects, doc);
  final scopedStrokes = visibleInkStrokesForDoc(allStrokes, doc);
  final finiteLasso = <Offset>[
    if (lassoPolygon != null)
      for (final p in lassoPolygon)
        if (p.dx.isFinite && p.dy.isFinite) p,
  ];
  final hasExplicitLasso = finiteLasso.isNotEmpty;

  final List<EduInkStroke> selectedStrokes;
  if (hasExplicitLasso) {
    final directHits = selectInkStrokesInLasso(finiteLasso, scopedStrokes, zoom: lassoZoom);
    if (directHits.isNotEmpty || targetStepIds.isEmpty) {
      selectedStrokes = directHits;
    } else {
      final gesture = lassoGesture ?? classifyLassoGesture(finiteLasso, zoom: lassoZoom);
      selectedStrokes = gesture == EduLassoGesture.loop
          ? const []
          : selectStrokesNearSteps(
              allStrokes: scopedStrokes,
              stepRects: scopedRects,
              targetStepIds: targetStepIds,
              margin: margin,
              allowLatestClusterFallback: false,
            );
    }
  } else {
    selectedStrokes = selectStrokesNearSteps(
      allStrokes: scopedStrokes,
      stepRects: scopedRects,
      targetStepIds: targetStepIds,
      margin: margin,
      allowLatestClusterFallback: allowLatestClusterFallback,
    );
  }

  // Include explicitly targeted visible steps. Only pull in overlapping step
  // cards automatically when no explicit blank-canvas lasso was drawn.
  final matchedStepIds = <String>{
    for (final id in targetStepIds)
      if (scopedRects.containsKey(id)) id,
  };
  if (!hasExplicitLasso && matchedStepIds.isEmpty && selectedStrokes.isNotEmpty) {
    final strokeUnion = computeCaptureWorldRect(strokes: selectedStrokes, stepRects: const [], padding: margin);
    for (final MapEntry(:key, :value) in scopedRects.entries) {
      if (_isUsableRect(value) && _rectsWithinMargin(strokeUnion, value, 0)) {
        matchedStepIds.add(key);
      }
    }
  }

  final steps = <EduBoardStep>[
    for (final step in doc.steps)
      if (matchedStepIds.contains(step.id)) step,
  ];
  final includedRects = <Rect>[
    for (final step in steps)
      if (scopedRects[step.id] case final rect? when _isUsableRect(rect)) rect,
  ];

  // If the student wrote far away in open space (even though a step was active),
  // keep the capture tightly centered on the ink strokes rather than stretching
  // across empty canvas to an unrelated step card.
  final strokesTouchSteps = includedRects.isNotEmpty &&
      selectedStrokes.any(
        (s) => s.points.isNotEmpty && includedRects.any((r) => _rectsWithinMargin(s.bounds, r, margin)),
      );
  final worldBounds = computeCaptureWorldRect(
    strokes: selectedStrokes,
    stepRects: hasExplicitLasso || strokesTouchSteps || selectedStrokes.isEmpty ? includedRects : const [],
    lassoPolygon: finiteLasso,
    padding: padding,
  );

  return EduInkRegionCapture(
    worldBounds: worldBounds,
    strokes: selectedStrokes,
    steps: List.unmodifiable(steps),
    lassoPolygon: List.unmodifiable(finiteLasso),
    studentIntent: studentIntent,
  );
}

/// Builds a concise, surgical multimodal grading prompt accompanying the
/// cropped whiteboard ink PNG attachment.
///
/// All referenced steps, excerpts, and example `stepId`s are strictly bounded
/// to [doc]'s visible steps (optionally further clipped by [revealedCount] and
/// [stepWriteProgress] via [visibleBoardForVision]).
String buildInkVisionPrompt({
  required EduBoardDoc doc,
  required List<EduBoardStep> steps,
  required int strokeCount,
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  String? customQuestion,
  bool hasLassoOverlay = false,
  int? revealedCount,
  Map<String, double> stepWriteProgress = const {},
}) {
  final effectiveDoc = (revealedCount != null || stepWriteProgress.isNotEmpty)
      ? visibleBoardForVision(
          doc,
          revealedCount: revealedCount ?? doc.steps.length,
          stepWriteProgress: stepWriteProgress,
        )
      : doc;
  final visibleById = {for (final step in effectiveDoc.steps) step.id: step};
  final effectiveSteps = <EduBoardStep>[
    for (final step in steps) ?visibleById[step.id],
  ];

  final buf = StringBuffer()
    ..writeln('【白板手写截图 · 批改请求】')
    ..write('课题：「${effectiveDoc.title}」');
  if (effectiveDoc.subject != null && effectiveDoc.subject!.trim().isNotEmpty) {
    buf.write('（${effectiveDoc.subject!.trim()}）');
  }
  buf.writeln();

  final surfaceNote = surface == EduBoardSurface.chalkboard
      ? '原板面为${surface.label}，已自动转为高对比浅色纸面截图以提升手写识别清晰度'
      : '板面：${surface.label}';
  if (strokeCount > 0) {
    buf.writeln('手写笔迹：共 $strokeCount 笔（$surfaceNote）。');
  } else {
    buf.writeln('当前截图区域未检测到新增手写笔迹（$surfaceNote），请结合截图中的步骤卡回应。');
  }
  if (hasLassoOverlay) {
    buf.writeln('图中紫色虚线轮廓为学生在白板世界坐标系中画出的真实套索选区，请重点聚焦框内笔迹与对应步骤。');
  }

  if (effectiveSteps.isNotEmpty) {
    buf.writeln('截图对应白板可见步骤（图中标签 #序号 与下方 stepId 一一对应）：');
    for (final step in effectiveSteps) {
      buf.write('- #${step.order + 1} (stepId: "${step.id}", ${step.kind.label}) ${step.title}');
      if (step.formula != null && step.formula!.trim().isNotEmpty) {
        buf.write(' | 公式：${_compactInline(step.formula!, maxLen: 96)}');
      }
      if (step.body.trim().isNotEmpty) {
        buf.write(' | 要点：${_compactInline(step.body, maxLen: 140)}');
      }
      buf.writeln();
    }
  } else if (effectiveDoc.steps.isNotEmpty) {
    buf.writeln('学生在白板空白区自由手写演算（未圈定特定卡片）。当前白板已可见步骤（仅可引用下方已展开步骤）：');
    for (final step in effectiveDoc.steps.take(4)) {
      buf.writeln('- #${step.order + 1} (stepId: "${step.id}", ${step.kind.label}) ${step.title}');
    }
  } else {
    buf.writeln('学生在白板空白区自由手写演算（当前暂无已展开的步骤卡片）。');
  }

  final question = customQuestion?.trim();
  if (question != null && question.isNotEmpty) {
    buf.writeln('学生补充提问：「$question」');
  }

  final exampleStepId = effectiveSteps.isNotEmpty
      ? effectiveSteps.first.id
      : (effectiveDoc.steps.isNotEmpty ? effectiveDoc.steps.first.id : null);

  buf
    ..writeln()
    ..writeln('批改要求（严格遵守）：')
    ..writeln('1. 仔细查看附带的「白板手写截图」，逐行读取学生真实写出的式子、符号、画圈或箭头，切勿臆测未写内容。')
    ..writeln('2. 先明确肯定并保留写对的部分，说明哪一步思路或推导已经正确，不要全盘重写。')
    ..writeln('3. 只精准指出**第一处**出现错误、漏条件或卡壳的行/步骤，点明原因并给出一步修正提示，绝不直接甩整套标准答案。');
  if (exampleStepId != null) {
    buf.writeln(
      '4. 回复末尾附 1–2 条精准 ```dsh-board-cue JSON（仅引用上方已可见 stepId，例如 '
      '{"kind":"circle","stepId":"$exampleStepId",'
      '"target":"formula","color":"red","note":"检查这步符号"}）标出关键出错位置；'
      '若补充一条过渡支线能帮学生跨过卡点，可附一段简短 ```dsh-board-patch JSON 分支。',
    );
  } else {
    buf.writeln(
      '4. 当前白板尚无已展开的步骤卡片，请直接针对截图中的手写推导给出逐行反馈，切勿引用未展开步骤；'
      '若补充一条过渡支线能帮学生跨过卡点，可附一段简短 ```dsh-board-patch JSON 分支。',
    );
  }

  return buf.toString().trimRight();
}

EduBoardStep _sanitizeVisibleStep(
  EduBoardDoc fullDoc,
  EduBoardStep step, {
  required Set<String> visibleIdSet,
  required double writeProgress,
  required EduBoardLiveReveal? live,
  required bool predictUnlocked,
  required bool hasUi,
  required bool forStudySheet,
  required String Function(String body, EduPredictChallenge predict)? formatPredictionBody,
}) {
  final fullyRevealed = writeProgress >= 0.999;
  final predictLocked = step.predict != null && !predictUnlocked;
  final locked = step.predictionLocked(predictUnlocked);
  final complete = fullyRevealed && !predictLocked && (live?.visualsReady ?? true);
  final explaining = live?.explainingPrediction ?? false;
  // A lab-local gate restarts only the lab. Its ordinary prose, formula
  // and reason stay on the board while the explanation loads.
  final publicWriting = explaining && step.predict == null;
  final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
  final predictHasMedia = step.predictionWrapsMedia(hasUi: hasUi);
  final windows = fullyRevealed
      ? const <EduBoardBeatSlot, EduBoardBeatWindow>{}
      : resolveStepBeatTimeline(step, boundaries: const [], followCardOrder: true, includeEmbeddedUi: hasUi).windows;
  bool started(EduBoardBeatSlot slot) => writeProgress > (windows[slot]?.startRatio ?? 1.0) + 0.001;
  bool finished(EduBoardBeatSlot slot) => writeProgress >= (windows[slot]?.endRatio ?? 1.0);

  // Vision accepts a started formula or public prompt, but omits ordinary
  // prose until card completion. A sheet can also keep finished prose blocks.
  final formulaVisible =
      !predictLocked && hasFormula && (publicWriting || fullyRevealed || started(EduBoardBeatSlot.formula));
  final bodyVisible =
      (!predictLocked || predictHasMedia) &&
      (publicWriting ||
          fullyRevealed ||
          (predictHasMedia && (explaining || started(EduBoardBeatSlot.body))) ||
          (forStudySheet && finished(EduBoardBeatSlot.body)));
  final whyVisible =
      !predictLocked && (publicWriting || fullyRevealed || (forStudySheet && finished(EduBoardBeatSlot.why)));
  bool ready(EduBoardVisualTarget target) {
    final progress = live?.visualProgress[target];
    return progress == null ? fullyRevealed : progress >= 1;
  }

  final lab = !locked && ready(EduBoardVisualTarget.lab) ? step.lab : null;
  final uiJson = !predictLocked && hasUi && ready(EduBoardVisualTarget.embeddedUi) ? step.uiJson : null;
  final visibleCues = <EduBoardCue>[];
  var cuesChanged = false;
  for (final cue in visibleIdSet.contains(step.id) ? step.cues : const <EduBoardCue>[]) {
    final resolved = _visibleCue(fullDoc, cue, step, visibleIdSet, forStudySheet: forStudySheet);
    if (resolved != null) visibleCues.add(resolved);
    if (!identical(resolved, cue)) cuesChanged = true;
  }
  final visiblePhrases = {
    for (final cue in visibleCues) cue.id: ?step.cuePhrases[cue.id],
  };
  final predict = complete ? step.predict : null;
  final feedback = complete ? predict ?? lab?.predict : null;
  // A live prediction keeps its question while answer-bearing fields wait.
  final question = live != null && (locked || (explaining && !complete)) ? step.activePrediction?.question : null;
  var body = bodyVisible ? step.body : '';
  if (feedback != null && formatPredictionBody != null) {
    body = formatPredictionBody(body, feedback);
  } else if (question != null && question != body) {
    body = [if (body.isNotEmpty) body, question].join('\n');
  }
  if (complete &&
      !locked &&
      lab == step.lab &&
      uiJson == step.uiJson &&
      body == step.body &&
      !cuesChanged &&
      visiblePhrases.length == step.cuePhrases.length) {
    return step;
  }
  return EduBoardStep(
    id: step.id,
    columnIndex: step.columnIndex,
    order: step.order,
    kind: step.kind,
    title: explaining || writeProgress > 0 ? step.title : '',
    body: body,
    formula: formulaVisible ? step.formula : null,
    why: whyVisible ? step.why : null,
    tag: formulaVisible ? step.tag : null,
    say: complete && !locked ? step.say : null,
    lab: lab,
    uiJson: uiJson,
    cues: List.unmodifiable(visibleCues),
    cuePhrases: Map.unmodifiable(visiblePhrases),
    blockPhrases: complete && !locked ? step.blockPhrases : const {},
    predict: predict,
    sourceRef: step.sourceRef,
    closedBook: step.closedBook,
    allowScratchpad: step.allowScratchpad,
  );
}

EduBoardCue? _visibleCue(
  EduBoardDoc doc,
  EduBoardCue cue,
  EduBoardStep owner,
  Set<String> visibleIdSet, {
  required bool forStudySheet,
}) {
  if (cue.kind == EduCueKind.clear) return forStudySheet ? null : cue;
  // Destinations are exact canvas keys. Only the source accepts an ordinal
  // or suffix, and its meaning must stay fixed when earlier steps disappear.
  if (cue.toStepId != null && !visibleIdSet.contains(cue.toStepId)) return null;
  final implicit = cue.stepId == null && cue.stepOrder == null;
  final target = implicit ? owner : cue.resolveStep(doc);
  if (target == null || !visibleIdSet.contains(target.id)) return null;
  if (implicit || cue.stepId == target.id) return cue;
  return EduBoardCue(
    id: cue.id,
    kind: cue.kind,
    stepId: target.id,
    target: cue.target,
    note: cue.note,
    color: cue.color,
    reveal: cue.reveal,
    until: cue.until,
    leadMs: cue.leadMs,
    word: cue.word,
    toStepId: cue.toStepId,
    toTarget: cue.toTarget,
  );
}

List<EduInkStroke> _selectLatestInkCluster(List<EduInkStroke> allStrokes, {required double gap}) {
  var seedIndex = -1;
  for (var i = allStrokes.length - 1; i >= 0; i--) {
    if (allStrokes[i].points.isNotEmpty && _isFiniteRect(allStrokes[i].bounds)) {
      seedIndex = i;
      break;
    }
  }
  if (seedIndex < 0) return const [];

  final visited = <int>{seedIndex};
  final queue = <int>[seedIndex];
  var head = 0;

  while (head < queue.length) {
    final current = allStrokes[queue[head++]];
    final currBounds = current.bounds;
    for (var i = 0; i < allStrokes.length; i++) {
      if (visited.contains(i)) continue;
      final candidate = allStrokes[i];
      if (candidate.points.isEmpty || !_isFiniteRect(candidate.bounds)) continue;
      if (_rectsWithinMargin(currBounds, candidate.bounds, gap)) {
        visited.add(i);
        queue.add(i);
      }
    }
  }

  return List.unmodifiable([
    for (var i = 0; i < allStrokes.length; i++)
      if (visited.contains(i)) allStrokes[i],
  ]);
}

bool _isFiniteRect(Rect r) =>
    r.left.isFinite && r.top.isFinite && r.right.isFinite && r.bottom.isFinite;

bool _isUsableRect(Rect r) => _isFiniteRect(r) && r.width > 0 && r.height > 0;

bool _rectsWithinMargin(Rect a, Rect b, double margin) {
  final dx = math.max(0.0, math.max(a.left - b.right, b.left - a.right));
  final dy = math.max(0.0, math.max(a.top - b.bottom, b.top - a.bottom));
  return dx <= margin && dy <= margin;
}

String _compactInline(String raw, {required int maxLen}) {
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= maxLen) return collapsed;
  return '${collapsed.substring(0, maxLen - 1)}…';
}
