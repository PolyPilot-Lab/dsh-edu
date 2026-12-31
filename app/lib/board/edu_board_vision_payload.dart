// Pure-Dart ink-to-vision payload assembly for DSH-EDU infinite whiteboard.
// Selects relevant student handwriting strokes around target step cards (or
// falls back to the latest open-canvas ink cluster), computes tight world-space
// capture rectangles, and builds concise surgical multimodal grading prompts.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'edu_board_ink.dart';
import 'edu_board_model.dart';

/// Cropped world-space handwriting region + step context ready for VLM grading.
final class EduInkRegionCapture {
  const EduInkRegionCapture({
    required this.worldBounds,
    required this.strokes,
    required this.steps,
    this.studentIntent,
  });

  final Rect worldBounds;
  final List<EduInkStroke> strokes;
  final List<EduBoardStep> steps;
  final String? studentIntent;

  bool get hasStrokes => strokes.isNotEmpty;

  String? get primaryStepId => steps.isEmpty ? null : steps.first.id;
}

/// Filters [allStrokes] overlapping or adjacent (within [margin] world units)
/// to any step card in [targetStepIds].
///
/// When [targetStepIds] yields no nearby strokes (for example, when the student
/// writes a scratch derivation in open canvas space), falls back to the latest
/// connected ink cluster seeded from `allStrokes.last`.
List<EduInkStroke> selectStrokesNearSteps({
  required List<EduInkStroke> allStrokes,
  required Map<String, Rect> stepRects,
  required Set<String> targetStepIds,
  double margin = 64.0,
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
    if (nearby.isNotEmpty) {
      return List.unmodifiable(nearby);
    }
  }

  return _selectLatestInkCluster(allStrokes, gap: effectiveMargin);
}

/// Computes a tight world-space bounding rectangle enclosing [strokes] and
/// [stepRects], expanded by [padding] on all sides.
///
/// Returns [Rect.zero] if neither [strokes] (with points) nor finite non-empty
/// [stepRects] are supplied.
Rect computeCaptureWorldRect({
  required List<EduInkStroke> strokes,
  required List<Rect> stepRects,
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

  if (union == null) return Rect.zero;
  return union!.inflate(pad);
}

/// Convenience helper that assembles an [EduInkRegionCapture] from board state,
/// selected step ids, and all canvas ink strokes.
EduInkRegionCapture captureEduInkRegion({
  required EduBoardDoc doc,
  required List<EduInkStroke> allStrokes,
  required Map<String, Rect> stepRects,
  required Set<String> targetStepIds,
  double margin = 64.0,
  double padding = 28.0,
  String? studentIntent,
}) {
  final selectedStrokes = selectStrokesNearSteps(
    allStrokes: allStrokes,
    stepRects: stepRects,
    targetStepIds: targetStepIds,
    margin: margin,
  );

  // Include explicitly targeted steps; if open-space fallback triggered with no
  // targets, pull in any step card that overlaps the selected ink cluster.
  final matchedStepIds = <String>{
    for (final id in targetStepIds)
      if (stepRects.containsKey(id)) id,
  };
  if (matchedStepIds.isEmpty && selectedStrokes.isNotEmpty) {
    final strokeUnion = computeCaptureWorldRect(strokes: selectedStrokes, stepRects: const [], padding: margin);
    for (final MapEntry(:key, :value) in stepRects.entries) {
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
      if (stepRects[step.id] case final rect? when _isUsableRect(rect)) rect,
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
    stepRects: strokesTouchSteps || selectedStrokes.isEmpty ? includedRects : const [],
    padding: padding,
  );

  return EduInkRegionCapture(
    worldBounds: worldBounds,
    strokes: selectedStrokes,
    steps: List.unmodifiable(steps),
    studentIntent: studentIntent,
  );
}

/// Builds a concise, surgical multimodal grading prompt accompanying the
/// cropped whiteboard ink PNG attachment.
String buildInkVisionPrompt({
  required EduBoardDoc doc,
  required List<EduBoardStep> steps,
  required int strokeCount,
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  String? customQuestion,
}) {
  final buf = StringBuffer()
    ..writeln('【白板手写截图 · 批改请求】')
    ..write('课题：「${doc.title}」');
  if (doc.subject != null && doc.subject!.trim().isNotEmpty) {
    buf.write('（${doc.subject!.trim()}）');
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

  if (steps.isNotEmpty) {
    buf.writeln('截图对应白板步骤（图中标签 #序号 与下方 stepId 一一对应）：');
    for (final step in steps) {
      buf.write('- #${step.order + 1} (stepId: "${step.id}", ${step.kind.label}) ${step.title}');
      if (step.formula != null && step.formula!.trim().isNotEmpty) {
        buf.write(' | 公式：${_compactInline(step.formula!, maxLen: 96)}');
      }
      if (step.body.trim().isNotEmpty) {
        buf.write(' | 要点：${_compactInline(step.body, maxLen: 72)}');
      }
      buf.writeln();
    }
  } else if (doc.steps.isNotEmpty) {
    buf.writeln('学生在白板空白区自由手写演算（未圈定特定卡片）。课题可引用步骤：');
    for (final step in doc.steps.take(4)) {
      buf.writeln('- #${step.order + 1} (stepId: "${step.id}", ${step.kind.label}) ${step.title}');
    }
  }

  final question = customQuestion?.trim();
  if (question != null && question.isNotEmpty) {
    buf.writeln('学生补充提问：「$question」');
  }

  buf
    ..writeln()
    ..writeln('批改要求（严格遵守）：')
    ..writeln('1. 仔细查看附带的「白板手写截图」，逐行读取学生真实写出的式子、符号、画圈或箭头，切勿臆测未写内容。')
    ..writeln('2. 先明确肯定并保留写对的部分，说明哪一步思路或推导已经正确，不要全盘重写。')
    ..writeln('3. 只精准指出**第一处**出现错误、漏条件或卡壳的行/步骤，点明原因并给出一步修正提示，绝不直接甩整套标准答案。')
    ..writeln(
      '4. 回复末尾附 1–2 条精准 ```dsh-board-cue JSON（引用上方 stepId，例如 '
      '{"kind":"circle","stepId":"${steps.isNotEmpty ? steps.first.id : (doc.steps.isNotEmpty ? doc.steps.first.id : 's1')}",'
      '"target":"formula","color":"red","note":"检查这步符号"}）标出关键出错位置；'
      '若补充一条过渡支线能帮学生跨过卡点，可附一段简短 ```dsh-board-patch JSON 分支。',
    );

  return buf.toString().trimRight();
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
