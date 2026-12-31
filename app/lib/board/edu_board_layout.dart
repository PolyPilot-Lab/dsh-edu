// Pure 2D multi-column infinite whiteboard layout and camera geometry.
// Combines multi-column auto-flow (allowing gentle vertical stretch before
// opening a fresh column to the right) with zoom-locked dot-grid math.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'edu_board_model.dart';

abstract final class EduBoardMetrics {
  static const double columnWidth = 380.0;
  static const double columnGap = 48.0;
  static const double cardGap = 13.0;
  static const double columnHeaderHeight = 34.0;
  static const double boardOriginX = 32.0;
  static const double boardOriginY = 24.0;

  /// A column may stretch to 2.05× the viewport board height before wrapping
  /// overflow cards into a continuation column to the right, keeping typical
  /// 3–4 step derivations cohesive in one panel.
  static const double columnStretch = 2.05;

  static const double minZoom = 0.15;
  static const double maxZoom = 3.0;
}

/// World-space placement for one step card.
final class EduPlacedStep {
  const EduPlacedStep({
    required this.step,
    required this.visualColumn,
    required this.rect,
  });

  final EduBoardStep step;
  final int visualColumn;
  final Rect rect;
}

/// World-space placement for one visual column header.
final class EduPlacedColumn {
  const EduPlacedColumn({
    required this.visualIndex,
    required this.title,
    required this.left,
    required this.width,
    required this.bottom,
    required this.isContinuation,
  });

  final int visualIndex;
  final String title;
  final double left;
  final double width;
  final double bottom;
  final bool isContinuation;
}

/// Full world-space geometry of the board.
final class EduBoardLayout {
  const EduBoardLayout({
    required this.columns,
    required this.steps,
    required this.bounds,
  });

  final List<EduPlacedColumn> columns;
  final Map<String, EduPlacedStep> steps;
  final Rect bounds;

  /// Estimates a step card's height before its first real layout measurement.
  static double estimateHeight(EduBoardStep step) {
    var h = 92.0;
    if (step.formula != null) h += 52.0;
    if (step.body.isNotEmpty) {
      final lines = (step.body.length / 26).ceil().clamp(1, 10);
      h += lines * 22.0 + 12.0;
    }
    if (step.why != null) h += 32.0;
    if (step.lab != null) h += 250.0;
    if (step.uiJson != null) h += 220.0;
    return h;
  }

  /// Computes deterministic multi-column coordinates using measured card heights
  /// where available and [estimateHeight] otherwise.
  static EduBoardLayout compute(
    EduBoardDoc doc, {
    required Map<String, double> measuredHeights,
    double viewportBoardHeight = 700.0,
    int? visibleStepCount,
  }) {
    final limit = visibleStepCount ?? doc.steps.length;
    final maxColBottom =
        EduBoardMetrics.boardOriginY + math.max(540.0, viewportBoardHeight) * EduBoardMetrics.columnStretch;
    const pitch = EduBoardMetrics.columnWidth + EduBoardMetrics.columnGap;

    final placedCols = <EduPlacedColumn>[];
    final placedSteps = <String, EduPlacedStep>{};
    var visualCol = 0;

    for (final col in doc.columns) {
      final visibleInCol = [
        for (final s in col.steps)
          if (s.order < limit) s,
      ];
      if (visibleInCol.isEmpty) continue;

      var y = EduBoardMetrics.boardOriginY + EduBoardMetrics.columnHeaderHeight;
      var colBottom = y;
      var continuation = false;

      void closeColumn() {
        final left = EduBoardMetrics.boardOriginX + visualCol * pitch;
        placedCols.add(
          EduPlacedColumn(
            visualIndex: visualCol,
            title: continuation ? '${col.title}（续）' : col.title,
            left: left,
            width: EduBoardMetrics.columnWidth,
            bottom: colBottom,
            isContinuation: continuation,
          ),
        );
      }

      var hasCardsInCurrent = false;
      for (final step in visibleInCol) {
        final h = measuredHeights[step.id] ?? estimateHeight(step);
        if (hasCardsInCurrent && y + h > maxColBottom) {
          closeColumn();
          visualCol++;
          continuation = true;
          y = EduBoardMetrics.boardOriginY + EduBoardMetrics.columnHeaderHeight;
          colBottom = y;
          hasCardsInCurrent = false;
        }
        final left = EduBoardMetrics.boardOriginX + visualCol * pitch;
        final rect = Rect.fromLTWH(left, y, EduBoardMetrics.columnWidth, h);
        placedSteps[step.id] = EduPlacedStep(step: step, visualColumn: visualCol, rect: rect);
        y += h + EduBoardMetrics.cardGap;
        colBottom = math.max(colBottom, rect.bottom);
        hasCardsInCurrent = true;
      }
      closeColumn();
      visualCol++;
    }

    if (placedCols.isEmpty) {
      return const EduBoardLayout(
        columns: [],
        steps: {},
        bounds: Rect.fromLTWH(0, 0, EduBoardMetrics.columnWidth, 400),
      );
    }

    var minX = double.infinity;
    var minY = EduBoardMetrics.boardOriginY;
    var maxX = double.negativeInfinity;
    var maxY = EduBoardMetrics.boardOriginY + 240.0;
    for (final c in placedCols) {
      minX = math.min(minX, c.left);
      maxX = math.max(maxX, c.left + c.width);
      maxY = math.max(maxY, c.bottom);
    }
    return EduBoardLayout(
      columns: List.unmodifiable(placedCols),
      steps: Map.unmodifiable(placedSteps),
      bounds: Rect.fromLTRB(minX, minY, maxX, maxY),
    );
  }
}

/// 2D infinite canvas camera transform: `screen = world * zoom + Offset(x, y)`.
final class EduBoardCamera {
  const EduBoardCamera({this.x = 0, this.y = 0, this.zoom = 1});

  final double x;
  final double y;
  final double zoom;

  Offset screenToWorld(Offset screen) => Offset((screen.dx - x) / zoom, (screen.dy - y) / zoom);

  Offset worldToScreen(Offset world) => Offset(world.dx * zoom + x, world.dy * zoom + y);

  Rect visibleWorldRect(Size viewport) => Rect.fromLTWH(
    -x / zoom,
    -y / zoom,
    viewport.width / zoom,
    viewport.height / zoom,
  );

  EduBoardCamera translateBy(Offset delta) => EduBoardCamera(x: x + delta.dx, y: y + delta.dy, zoom: zoom);

  EduBoardCamera zoomAround(Offset focalScreen, double factor) {
    final nextZoom = (zoom * factor).clamp(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom);
    final ratio = nextZoom / zoom;
    return EduBoardCamera(
      x: focalScreen.dx - (focalScreen.dx - x) * ratio,
      y: focalScreen.dy - (focalScreen.dy - y) * ratio,
      zoom: nextZoom,
    );
  }

  /// Readable base zoom for a viewport width (fits 1 column cleanly on phones,
  /// shows 2–3 columns side by side on tablets/desktop).
  static double baseZoomFor(Size viewport) {
    if (viewport.width <= 0) return 1.0;
    final fitSingle = (viewport.width - 36) / EduBoardMetrics.columnWidth;
    if (viewport.width < 520) return fitSingle.clamp(0.75, 1.15);
    return 1.0;
  }

  /// Centers the camera on [target] card at comfortable reading zoom.
  /// Gently zooms out when a single card (e.g. an embedded live plot) is taller
  /// than the clear viewport between the top bar and the bottom narration dock.
  static EduBoardCamera focusRect(
    Rect target,
    Size viewport, {
    double topInset = 96,
    double bottomInset = 152,
  }) {
    final baseZ = baseZoomFor(viewport);
    final usableH = math.max(180.0, viewport.height - topInset - bottomInset);
    var z = baseZ;
    if (target.height * z > usableH - 20) {
      z = math.min(baseZ, (usableH - 20) / target.height).clamp(0.72, baseZ);
    }
    final cx = target.center.dx;
    final x = viewport.width / 2 - cx * z;
    // Keep top of tall cards visible rather than pushing the heading off-screen.
    final cardScreenH = target.height * z;
    final y = cardScreenH >= usableH * 0.88
        ? topInset + 10 - target.top * z
        : topInset + (usableH - cardScreenH) * 0.42 - target.top * z;
    return EduBoardCamera(x: x, y: y, zoom: z);
  }

  /// Fits the entire [bounds] (board cards + user ink) into [viewport].
  static EduBoardCamera fitBounds(
    Rect bounds,
    Size viewport, {
    double topInset = 64,
    double bottomInset = 128,
    double pad = 20,
  }) {
    if (viewport.width <= 0 || viewport.height <= 0 || bounds.width <= 0 || bounds.height <= 0) {
      return const EduBoardCamera();
    }
    final availW = math.max(120.0, viewport.width - pad * 2);
    final availH = math.max(120.0, viewport.height - topInset - bottomInset - pad);
    final z = math
        .min(baseZoomFor(viewport), math.min(availW / bounds.width, availH / bounds.height))
        .clamp(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom);
    final x = viewport.width / 2 - bounds.center.dx * z;
    final y = topInset + (viewport.height - topInset - bottomInset) / 2 - bounds.center.dy * z;
    return EduBoardCamera(x: x, y: y, zoom: z);
  }

  static EduBoardCamera lerp(EduBoardCamera a, EduBoardCamera b, double t) => EduBoardCamera(
    x: a.x + (b.x - a.x) * t,
    y: a.y + (b.y - a.y) * t,
    zoom: a.zoom + (b.zoom - a.zoom) * t,
  );
}

/// Phase-locked dot-grid spacing in screen px (stays between 13 and 35 px at any zoom).
double dotGridSpacing(double zoom) {
  var step = 22.0 * zoom;
  if (!step.isFinite || step <= 0) return 22.0;
  while (step < 13.0) {
    step *= 2.0;
  }
  while (step > 35.0) {
    step /= 2.0;
  }
  return step;
}
