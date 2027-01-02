// Pure 2D multi-column infinite whiteboard layout and camera geometry.
// Combines multi-column auto-flow (allowing gentle vertical stretch before
// opening a fresh column to the right) with zoom-locked dot-grid math.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'edu_board_model.dart';

abstract final class EduBoardMetrics {
  static const double columnWidth = 380.0;
  // Old archives have only world coordinates. Keep their default 428-unit
  // pitch for both the page and exports, adapting only the camera to width.
  static const double columnGap = 48.0;
  static const double columnHeight = 1435.0;
  static const double cardGap = 13.0;
  static const double columnHeaderHeight = 34.0;
  static const double boardOriginX = 32.0;
  static const double boardOriginY = 24.0;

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
    this.columnGap = EduBoardMetrics.columnGap,
  });

  final List<EduPlacedColumn> columns;
  final Map<String, EduPlacedStep> steps;
  final Rect bounds;
  final double columnGap;

  /// Stable height budget per step for assigning continuation columns.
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
    Map<String, double> measuredHeights = const {},
    int? visibleStepCount,
  }) {
    final limit = visibleStepCount ?? doc.steps.length;
    const firstTop = EduBoardMetrics.boardOriginY + EduBoardMetrics.columnHeaderHeight;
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

      var y = firstTop;
      var flowHeight = EduBoardMetrics.columnHeaderHeight;
      var continuation = false;

      void closeColumn() {
        final left = EduBoardMetrics.boardOriginX + visualCol * pitch;
        placedCols.add(
          EduPlacedColumn(
            visualIndex: visualCol,
            title: continuation ? '${col.title}（续）' : col.title,
            left: left,
            width: EduBoardMetrics.columnWidth,
            bottom: y - EduBoardMetrics.cardGap,
            isContinuation: continuation,
          ),
        );
      }

      for (final step in visibleInCol) {
        // Only mounted cards get measured. A resize or a pan can mount more
        // cards, so their actual heights must not change column membership.
        final budget = estimateHeight(step);
        if (y > firstTop && flowHeight + budget > EduBoardMetrics.columnHeight) {
          closeColumn();
          visualCol++;
          continuation = true;
          y = firstTop;
          flowHeight = EduBoardMetrics.columnHeaderHeight;
        }
        final left = EduBoardMetrics.boardOriginX + visualCol * pitch;
        final h = measuredHeights[step.id] ?? doc.inkCardHeights[step.id] ?? budget;
        final rect = Rect.fromLTWH(left, y, EduBoardMetrics.columnWidth, h);
        placedSteps[step.id] = EduPlacedStep(step: step, visualColumn: visualCol, rect: rect);
        y += h + EduBoardMetrics.cardGap;
        flowHeight += budget + EduBoardMetrics.cardGap;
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

  /// Returns true when [rect] has positive overlap with [cam]'s visible world bounds.
  static bool columnVisible(EduBoardCamera cam, Size viewport, Rect rect) {
    if (!_isValidCamera(cam) || !_isValidViewport(viewport) || !_isFiniteRect(rect)) {
      return false;
    }
    final intersection = cam.visibleWorldRect(viewport).intersect(_normalizeRect(rect));
    return intersection.width > 0 && intersection.height > 0;
  }

  /// Pan at the current reading scale. A companion may widen an already
  /// necessary move, but must never pull a visible target away from the reader.
  static EduBoardCamera? followSubCardTarget({
    required EduBoardCamera current,
    required Size viewport,
    required double topInset,
    required double bottomInset,
    required Rect targetWorldRect,
    Rect? companionWorldRect,
    double horizontalPadding = 12,
  }) {
    if (!_isValidCamera(current) ||
        !_isValidViewport(viewport) ||
        !_isFiniteRect(targetWorldRect) ||
        !topInset.isFinite ||
        !bottomInset.isFinite ||
        !horizontalPadding.isFinite) {
      return null;
    }
    final safe = Rect.fromLTRB(
      horizontalPadding,
      topInset,
      viewport.width - horizontalPadding,
      viewport.height - bottomInset,
    );
    if (safe.isEmpty || targetWorldRect.isEmpty) return null;
    Rect project(Rect world) =>
        Rect.fromPoints(current.worldToScreen(world.topLeft), current.worldToScreen(world.bottomRight));
    var target = project(targetWorldRect);
    // Reprojecting a just-aligned edge at fractional zoom can miss by a few
    // floating-point units. Do not start a second pan or pull in a companion.
    final visible = safe.inflate(1e-10);
    if (target.left >= visible.left &&
        target.top >= visible.top &&
        target.right <= visible.right &&
        target.bottom <= visible.bottom) {
      return null;
    }
    if (companionWorldRect != null && _isFiniteRect(companionWorldRect) && !companionWorldRect.isEmpty) {
      final both = target.expandToInclude(project(companionWorldRect));
      if (both.width <= safe.width && both.height <= safe.height) target = both;
    }

    // For an oversized section, keep the largest possible portion visible
    // without oscillating between its leading and trailing edges.
    double nearest(double leading, double trailing) =>
        0.0.clamp(math.min(leading, trailing), math.max(leading, trailing));
    final delta = Offset(
      nearest(safe.left - target.left, safe.right - target.right),
      nearest(safe.top - target.top, safe.bottom - target.bottom),
    );
    return delta == Offset.zero ? null : current.translateBy(delta);
  }

  /// Computes a smooth follow camera for [target] that keeps [previousColumn]
  /// in view whenever [current] can already see it, avoiding jarring jumps to a
  /// visually empty canvas when advancing across columns.
  static EduBoardCamera followRect(
    Rect target,
    Size viewport, {
    required EduBoardCamera current,
    Rect? previousColumn,
    double topInset = 96,
    double bottomInset = 152,
    double gap = 36,
  }) {
    if (!_isFiniteRect(target) || !_isValidViewport(viewport)) {
      return _sanitizeCamera(current);
    }

    final normTarget = _normalizeRect(target);
    final safeTop = topInset.isFinite ? topInset : 96.0;
    final safeBottom = bottomInset.isFinite ? bottomInset : 152.0;
    final safeGap = (gap.isFinite && gap >= 0) ? gap : 36.0;

    final rawCandidate = focusRect(
      normTarget,
      viewport,
      topInset: safeTop,
      bottomInset: safeBottom,
    );
    final candidate = _sanitizeCamera(rawCandidate);
    final z = candidate.zoom;

    if (previousColumn == null || !_isFiniteRect(previousColumn)) {
      return candidate;
    }

    final normPrev = _normalizeRect(previousColumn);
    if (!columnVisible(current, viewport, normPrev)) {
      return candidate;
    }

    // Same-column follow already keeps the column framed cleanly by focusRect.
    if (normPrev.left <= normTarget.left && normPrev.right >= normTarget.right) {
      return candidate;
    }

    final union = normPrev.expandToInclude(normTarget);
    if (union.width + 2 * safeGap <= viewport.width / z) {
      final x = viewport.width / 2 - union.center.dx * z;
      return _sanitizeCamera(EduBoardCamera(x: x, y: candidate.y, zoom: z));
    }

    // Left-align target while nudging right just enough to keep previousColumn's
    // right edge peeking on screen whenever target itself still fits cleanly.
    final sepScreen = (normTarget.left - normPrev.right) * z;
    final maxTargetLeft = viewport.width - normTarget.width * z;
    final double targetLeftScreen;
    if (sepScreen >= 0 && sepScreen < maxTargetLeft) {
      targetLeftScreen = math.min(math.max(safeGap, sepScreen + safeGap), maxTargetLeft);
    } else {
      targetLeftScreen = safeGap;
    }
    final x = targetLeftScreen - normTarget.left * z;
    return _sanitizeCamera(EduBoardCamera(x: x, y: candidate.y, zoom: z));
  }

  static bool _isFiniteRect(Rect r) =>
      r.left.isFinite && r.top.isFinite && r.right.isFinite && r.bottom.isFinite;

  static Rect _normalizeRect(Rect r) => Rect.fromLTRB(
    math.min(r.left, r.right),
    math.min(r.top, r.bottom),
    math.max(r.left, r.right),
    math.max(r.top, r.bottom),
  );

  static bool _isValidViewport(Size s) => s.width.isFinite && s.height.isFinite && s.width > 0 && s.height > 0;

  static bool _isValidCamera(EduBoardCamera c) => c.x.isFinite && c.y.isFinite && c.zoom.isFinite && c.zoom > 0;

  static EduBoardCamera _sanitizeCamera(EduBoardCamera cam) {
    final z = cam.zoom.isFinite && cam.zoom > 0
        ? cam.zoom.clamp(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom).toDouble()
        : 1.0;
    final x = cam.x.isFinite ? cam.x : 0.0;
    final y = cam.y.isFinite ? cam.y : 0.0;
    return EduBoardCamera(x: x, y: y, zoom: z);
  }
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
