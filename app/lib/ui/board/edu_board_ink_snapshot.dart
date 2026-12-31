// Offscreen high-contrast whiteboard ink snapshot renderer for multimodal AI grading.
// Uses dart:ui PictureRecorder + Canvas so it works natively on device AND in
// headless Flutter widget/unit tests without needing a RepaintBoundary widget.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../board/edu_board_ink.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_vision_payload.dart';
import '../../state/attachments.dart';

/// High-contrast light ivory paper palette engineered for maximum VLM math/OCR
/// accuracy, even when the student originally wrote on dark chalkboard.
abstract final class _SnapshotPalette {
  static const paperBackground = Color(0xFFFFFDF7);
  static const paperBorder = Color(0xFFD6D0C4);
  static const minorGrid = Color(0xFFEBE7DC);
  static const majorGrid = Color(0xFFD8D2C5);
  static const engineeringMinorGrid = Color(0xFFE4EDF7);
  static const engineeringMajorGrid = Color(0xFFC9DCEF);

  static const cardFill = Color(0x88F5F2EA);
  static const cardBorder = Color(0xFFB8C4D4);
  static const headerFill = Color(0xFFEBF1F8);
  static const headerDivider = Color(0xFFCBD5E1);
  static const badgeFill = Color(0xFF1E3A5F);
  static const badgeText = Color(0xFFFFFFFF);
  static const titleText = Color(0xFF0F172A);
  static const metaText = Color(0xFF475569);
  static const formulaBg = Color(0xFFFFFFFF);
  static const formulaBorder = Color(0xFFD5DFEC);
  static const formulaText = Color(0xFF1E293B);

  // Ultra-high-contrast ink tones on ivory paper.
  static const inkBlue = Color(0xFF0B3D91);
  static const inkRed = Color(0xFFC81E1E);
  static const inkHighlighter = Color(0x96F5B700);
}

const _sansFamily = 'Roboto';
const _sansFallback = <String>['Noto Sans CJK SC', 'PingFang SC', 'Microsoft YaHei', 'sans-serif'];
const _monoFamily = 'JetBrainsMono';
const _monoFallback = <String>['Noto Sans CJK SC', 'Roboto', 'monospace'];

/// Renders the cropped world-space region [worldRect] containing [strokes] and
/// optional [stepHeaders] into a crisp, high-contrast light-paper PNG suitable
/// for multimodal VLMs.
///
/// Output dimensions are automatically scaled so `max(width, height) <= maxDimension`.
Future<Uint8List> renderEduInkSnapshotPng({
  required Rect worldRect,
  required List<EduInkStroke> strokes,
  List<({EduBoardStep step, Rect rect})> stepHeaders = const [],
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  double maxDimension = 1024.0,
}) async {
  final effectiveRect = _resolveWorldRect(worldRect, strokes, stepHeaders);
  final maxDim = maxDimension.isFinite ? maxDimension.clamp(64.0, 4096.0) : 1024.0;
  final maxPx = maxDim.floor();

  final longest = math.max(effectiveRect.width, effectiveRect.height);
  // Gently upscale compact regions (up to 2x) for crisp strokes while capping
  // the longest side strictly within [maxPx].
  final targetScale = math.min(maxDim / longest, 2.0);
  final pixelWidth = (effectiveRect.width * targetScale).round().clamp(1, maxPx);
  final pixelHeight = (effectiveRect.height * targetScale).round().clamp(1, maxPx);

  final uniformScale = math.min(
    pixelWidth / effectiveRect.width,
    pixelHeight / effectiveRect.height,
  );
  final offsetX = (pixelWidth - effectiveRect.width * uniformScale) * 0.5;
  final offsetY = (pixelHeight - effectiveRect.height * uniformScale) * 0.5;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, pixelWidth.toDouble(), pixelHeight.toDouble()),
  );

  // 1. Clean high-contrast ivory paper background (always light paper, even for chalkboard).
  canvas.drawRect(
    Rect.fromLTWH(0, 0, pixelWidth.toDouble(), pixelHeight.toDouble()),
    Paint()..color = _SnapshotPalette.paperBackground,
  );

  // Enter world-space transform.
  canvas.save();
  canvas.translate(offsetX, offsetY);
  canvas.scale(uniformScale, uniformScale);
  canvas.translate(-effectiveRect.left, -effectiveRect.top);

  // 2. Subtle world-space paper grid for visual alignment without interfering with OCR.
  _paintPaperGrid(canvas, effectiveRect, surface: surface, scale: uniformScale);

  // 3. Step reference header boxes with `#1`, `#2` labels so the VLM can cite exact stepIds.
  for (final header in stepHeaders) {
    if (!header.rect.overlaps(effectiveRect)) continue;
    _paintStepHeaderBox(canvas, header.step, header.rect, visibleWorld: effectiveRect);
  }

  // 4. Student ink strokes: highlighters first (multiply blend), then crisp tapered pen strokes.
  final minPenWorldWidth = 1.65 / uniformScale;
  for (final stroke in strokes) {
    if (stroke.kind == EduInkKind.highlighter) {
      _paintHighlighterStroke(canvas, stroke);
    }
  }
  for (final stroke in strokes) {
    if (stroke.kind != EduInkKind.highlighter) {
      _paintPenStroke(canvas, stroke, minWorldWidth: minPenWorldWidth);
    }
  }

  canvas.restore();

  // 5. Crisp 1px paper border frame in pixel space.
  canvas.drawRect(
    Rect.fromLTWH(0.5, 0.5, pixelWidth - 1.0, pixelHeight - 1.0),
    Paint()
      ..color = _SnapshotPalette.paperBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0,
  );

  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(pixelWidth, pixelHeight);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to encode whiteboard ink snapshot to PNG.');
    }
    return byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

/// Renders the whiteboard ink snapshot and wraps it in a [DraftAttachment]
/// ready to be attached directly into `ChatScreen`.
Future<DraftAttachment> buildInkDraftAttachment({
  required Rect worldRect,
  required List<EduInkStroke> strokes,
  List<({EduBoardStep step, Rect rect})> stepHeaders = const [],
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  double maxDimension = 1024.0,
  String? stepId,
}) async {
  final pngBytes = await renderEduInkSnapshotPng(
    worldRect: worldRect,
    strokes: strokes,
    stepHeaders: stepHeaders,
    surface: surface,
    maxDimension: maxDimension,
  );
  final rawId = stepId?.trim().isNotEmpty == true
      ? stepId!.trim()
      : (stepHeaders.isNotEmpty ? stepHeaders.first.step.id : 'canvas');
  final safeStepId = _sanitizeFilenameSegment(rawId);
  return DraftAttachment.sniff('whiteboard-ink-$safeStepId.png', pngBytes);
}

Rect _resolveWorldRect(
  Rect worldRect,
  List<EduInkStroke> strokes,
  List<({EduBoardStep step, Rect rect})> stepHeaders,
) {
  if (worldRect.left.isFinite &&
      worldRect.top.isFinite &&
      worldRect.right.isFinite &&
      worldRect.bottom.isFinite &&
      worldRect.width > 1.0 &&
      worldRect.height > 1.0) {
    return worldRect;
  }
  final computed = computeCaptureWorldRect(
    strokes: strokes,
    stepRects: [for (final h in stepHeaders) h.rect],
    padding: 28.0,
  );
  if (computed.width > 1.0 && computed.height > 1.0) {
    return computed;
  }
  return const Rect.fromLTWH(0, 0, 320, 200);
}

void _paintPaperGrid(
  Canvas canvas,
  Rect worldRect, {
  required EduBoardSurface surface,
  required double scale,
}) {
  // Choose grid spacing so screen grid cells stay readable (~20..44 px).
  var step = 28.0;
  while (step * scale < 16.0) {
    step *= 2.0;
  }
  final isEngineering = surface == EduBoardSurface.gridPaper;
  final minorPaint = Paint()
    ..color = isEngineering ? _SnapshotPalette.engineeringMinorGrid : _SnapshotPalette.minorGrid
    ..strokeWidth = 0.75 / scale;
  final majorPaint = Paint()
    ..color = isEngineering ? _SnapshotPalette.engineeringMajorGrid : _SnapshotPalette.majorGrid
    ..strokeWidth = 1.05 / scale;

  final startX = (worldRect.left / step).floor() * step;
  final startY = (worldRect.top / step).floor() * step;
  final majorStep = step * 4;

  for (var x = startX; x <= worldRect.right; x += step) {
    final isMajor = ((x / majorStep).roundToDouble() * majorStep - x).abs() < 0.01;
    canvas.drawLine(
      Offset(x, worldRect.top),
      Offset(x, worldRect.bottom),
      isMajor ? majorPaint : minorPaint,
    );
  }
  for (var y = startY; y <= worldRect.bottom; y += step) {
    final isMajor = ((y / majorStep).roundToDouble() * majorStep - y).abs() < 0.01;
    canvas.drawLine(
      Offset(worldRect.left, y),
      Offset(worldRect.right, y),
      isMajor ? majorPaint : minorPaint,
    );
  }
}

void _paintStepHeaderBox(
  Canvas canvas,
  EduBoardStep step,
  Rect cardRect, {
  required Rect visibleWorld,
}) {
  final cardRRect = RRect.fromRectAndRadius(cardRect, const Radius.circular(10));
  canvas.drawRRect(cardRRect, Paint()..color = _SnapshotPalette.cardFill);
  canvas.drawRRect(
    cardRRect,
    Paint()
      ..color = _SnapshotPalette.cardBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25,
  );

  // Pin header box inside the visible top of the card if the card's upper edge
  // was clipped above [visibleWorld], so the VLM always sees the `#N` label.
  final headerTop = cardRect.top < visibleWorld.top && cardRect.bottom > visibleWorld.top + 34
      ? visibleWorld.top + 4.0
      : cardRect.top;
  final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
  final availWidth = math.max(80.0, cardRect.width - 16.0);

  // Measure `#1` badge.
  final badgePainter = TextPainter(
    text: TextSpan(
      text: '#${step.order + 1}',
      style: const TextStyle(
        fontFamily: _sansFamily,
        fontFamilyFallback: _sansFallback,
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: _SnapshotPalette.badgeText,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();

  final badgeW = math.max(26.0, badgePainter.width + 12.0);
  final badgeH = math.max(20.0, badgePainter.height + 5.0);

  final titleMaxW = math.max(40.0, availWidth - badgeW - 8.0);
  final titleText = '${step.kind.label} · ${step.title}';
  final titlePainter = TextPainter(
    text: TextSpan(
      text: titleText,
      style: const TextStyle(
        fontFamily: _sansFamily,
        fontFamilyFallback: _sansFallback,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: _SnapshotPalette.titleText,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: titleMaxW);

  final idPainter = TextPainter(
    text: TextSpan(
      text: 'id:${step.id}',
      style: const TextStyle(
        fontFamily: _monoFamily,
        fontFamilyFallback: _monoFallback,
        fontSize: 9.5,
        color: _SnapshotPalette.metaText,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: titleMaxW);

  TextPainter? formulaPainter;
  if (hasFormula) {
    formulaPainter = TextPainter(
      text: TextSpan(
        text: _formatFormulaReference(step.formula!),
        style: const TextStyle(
          fontFamily: _monoFamily,
          fontFamilyFallback: _monoFallback,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: _SnapshotPalette.formulaText,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: math.max(40.0, availWidth - 14.0));
  }

  final rowHeight = math.max(badgeH, titlePainter.height + idPainter.height + 1.0);
  final formulaBoxH = formulaPainter == null ? 0.0 : formulaPainter.height + 10.0;
  final headerHeight = math.min(
    math.max(28.0, cardRect.bottom - headerTop),
    12.0 + rowHeight + (formulaPainter == null ? 0.0 : 6.0 + formulaBoxH),
  );

  final headerRect = Rect.fromLTWH(cardRect.left, headerTop, cardRect.width, headerHeight);
  canvas.save();
  canvas.clipRRect(cardRRect);

  canvas.drawRect(headerRect, Paint()..color = _SnapshotPalette.headerFill);
  canvas.drawLine(
    Offset(headerRect.left, headerRect.bottom),
    Offset(headerRect.right, headerRect.bottom),
    Paint()
      ..color = _SnapshotPalette.headerDivider
      ..strokeWidth = 1.0,
  );

  // Paint `#N` pill badge.
  final badgeRect = Rect.fromLTWH(headerRect.left + 8.0, headerRect.top + 6.0, badgeW, badgeH);
  canvas.drawRRect(
    RRect.fromRectAndRadius(badgeRect, const Radius.circular(6)),
    Paint()..color = _SnapshotPalette.badgeFill,
  );
  badgePainter.paint(
    canvas,
    Offset(
      badgeRect.left + (badgeRect.width - badgePainter.width) * 0.5,
      badgeRect.top + (badgeRect.height - badgePainter.height) * 0.5,
    ),
  );

  // Paint title + stepId meta.
  final textX = badgeRect.right + 8.0;
  final titleY = headerRect.top + 5.0;
  titlePainter.paint(canvas, Offset(textX, titleY));
  idPainter.paint(canvas, Offset(textX, titleY + titlePainter.height + 1.0));

  // Paint formula reference box when present and room allows.
  if (formulaPainter != null && headerHeight >= rowHeight + 24.0) {
    final formulaTop = headerRect.top + 6.0 + rowHeight + 5.0;
    final formulaRect = Rect.fromLTWH(
      headerRect.left + 8.0,
      formulaTop,
      cardRect.width - 16.0,
      formulaPainter.height + 8.0,
    );
    final formulaRRect = RRect.fromRectAndRadius(formulaRect, const Radius.circular(6));
    canvas.drawRRect(formulaRRect, Paint()..color = _SnapshotPalette.formulaBg);
    canvas.drawRRect(
      formulaRRect,
      Paint()
        ..color = _SnapshotPalette.formulaBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    formulaPainter.paint(canvas, Offset(formulaRect.left + 7.0, formulaRect.top + 4.0));
  }

  canvas.restore();
}

void _paintHighlighterStroke(Canvas canvas, EduInkStroke stroke) {
  final pts = stroke.points;
  if (pts.isEmpty) return;

  final paint = Paint()
    ..color = _SnapshotPalette.inkHighlighter
    ..strokeWidth = math.max(stroke.width, 6.0)
    ..strokeCap = StrokeCap.square
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke
    ..blendMode = BlendMode.multiply
    ..isAntiAlias = true;

  if (pts.length == 1) {
    canvas.drawCircle(
      pts.first,
      paint.strokeWidth * 0.5,
      Paint()
        ..color = _SnapshotPalette.inkHighlighter
        ..blendMode = BlendMode.multiply,
    );
    return;
  }

  final path = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (var i = 1; i < pts.length - 1; i++) {
    final mid = (pts[i] + pts[i + 1]) * 0.5;
    path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
  }
  path.lineTo(pts.last.dx, pts.last.dy);
  canvas.drawPath(path, paint);
}

void _paintPenStroke(Canvas canvas, EduInkStroke stroke, {required double minWorldWidth}) {
  final pts = stroke.points;
  if (pts.isEmpty) return;

  final color = switch (stroke.kind) {
    EduInkKind.blue => _SnapshotPalette.inkBlue,
    EduInkKind.red => _SnapshotPalette.inkRed,
    EduInkKind.highlighter => _SnapshotPalette.inkHighlighter,
  };
  final width = math.max(stroke.width, minWorldWidth);

  if (pts.length == 1) {
    canvas.drawCircle(
      pts.first,
      width * 0.52,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
    return;
  }

  void fillTapered(List<Offset> segPts, List<double> segPrs, double w) {
    final outline = buildTaperedStrokeOutline(segPts, segPrs, w);
    if (outline.length < 3) {
      final fallback = Paint()
        ..color = color
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true;
      canvas.drawLine(segPts.first, segPts.last, fallback);
      return;
    }
    final path = Path()..moveTo(outline.first.dx, outline.first.dy);
    for (var i = 1; i < outline.length; i++) {
      final prev = outline[i - 1];
      final curr = outline[i];
      final mid = Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  fillTapered(pts, stroke.pressures, width);
  for (final wing in stroke.extras) {
    if (wing.length >= 2) {
      fillTapered(wing, List<double>.filled(wing.length, 0.92), width * 0.92);
    }
  }
}

String _formatFormulaReference(String raw) {
  return raw
      .replaceAll(r'\quad', '  ')
      .replaceAll(r'\qquad', '  ')
      .replaceAll(r'\,', ' ')
      .replaceAll(r'\;', ' ')
      .replaceAll(r'\left', '')
      .replaceAll(r'\right', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _sanitizeFilenameSegment(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return cleaned.isEmpty ? 'canvas' : cleaned;
}
