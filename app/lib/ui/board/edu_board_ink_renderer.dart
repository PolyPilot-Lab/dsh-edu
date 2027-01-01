// Shared freehand ink stroke renderer with O(1) per-frame Expando Path cache,
// multiply/screen chisel highlighter, lightweight chalkboard dry-grain pass,
// and 140ms erased-stroke ghost dissolve helper.
//
// Consumed identically by `_WorldInkPainter`, `_ScratchpadPainter`, and
// `edu_board_ink_snapshot.dart` so on-screen canvas ink, embedded scratchpad
// ink, and VLM grading snapshots share one exact geometry pipeline.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../board/edu_board_ink.dart';
import 'edu_board_motion.dart';

/// Surface- and context-specific ink styling for [EduInkStrokeRenderer].
final class EduInkRenderStyle {
  const EduInkRenderStyle({
    required this.blueColor,
    required this.redColor,
    required this.highlighterColor,
    this.darkBoard = false,
    this.chalk = false,
    this.minPenWidth = 0.0,
    this.minHighlighterWidth = 0.0,
    this.highlighterBlendMode,
  });

  final Color blueColor;
  final Color redColor;
  final Color highlighterColor;
  final bool darkBoard;
  final bool chalk;
  final double minPenWidth;
  final double minHighlighterWidth;

  /// Optional override for highlighter compositing. When omitted, defaults to
  /// [BlendMode.multiply] on light boards, [BlendMode.screen] on chalkboards,
  /// and [BlendMode.srcOver] on dark non-chalk boards.
  final BlendMode? highlighterBlendMode;

  /// Preset tuned for an interactive [EduBoardSurface].
  factory EduInkRenderStyle.forSurface(
    EduBoardSurface surface, {
    bool darkBoard = false,
    double minPenWidth = 0.0,
    double minHighlighterWidth = 0.0,
  }) {
    final isChalk = surface == EduBoardSurface.chalkboard;
    final isDark = isChalk || darkBoard;
    return EduInkRenderStyle(
      blueColor: isChalk
          ? const Color(0xFF7FD0FF)
          : isDark
          ? const Color(0xFF7CA7FF)
          : const Color(0xFF1F4EC4),
      redColor: isChalk
          ? const Color(0xFFFF9080)
          : isDark
          ? const Color(0xFFFF8370)
          : const Color(0xFFD9402B),
      highlighterColor: const Color(0xFFFFDF59).withValues(alpha: isDark ? 0.30 : 0.44),
      darkBoard: isDark,
      chalk: isChalk,
      minPenWidth: minPenWidth,
      minHighlighterWidth: minHighlighterWidth,
    );
  }

  /// High-contrast light ivory paper preset for multimodal VLM ink snapshots.
  factory EduInkRenderStyle.forVlmSnapshot({
    double minPenWidth = 1.65,
    double minHighlighterWidth = 6.0,
  }) => EduInkRenderStyle(
    blueColor: const Color(0xFF0B3D91),
    redColor: const Color(0xFFC81E1E),
    highlighterColor: const Color(0x96F5B700),
    darkBoard: false,
    chalk: false,
    minPenWidth: minPenWidth,
    minHighlighterWidth: minHighlighterWidth,
    highlighterBlendMode: BlendMode.multiply,
  );

  /// Resolves ink color for [kind].
  Color colorFor(EduInkKind kind) => switch (kind) {
    EduInkKind.blue => blueColor,
    EduInkKind.red => redColor,
    EduInkKind.highlighter => highlighterColor,
  };

  /// Effective compositing blend mode for chisel highlighters.
  BlendMode get effectiveHighlighterBlendMode =>
      highlighterBlendMode ??
      (chalk
          ? BlendMode.screen
          : darkBoard
          ? BlendMode.srcOver
          : BlendMode.multiply);

  /// Resolves effective world stroke width for [stroke].
  double effectiveWidthFor(EduInkStroke stroke) => stroke.kind == EduInkKind.highlighter
      ? math.max(stroke.width, minHighlighterWidth)
      : math.max(stroke.width, minPenWidth);
}

/// Cached vector geometry for a single [EduInkStroke].
///
/// Keyed in an [Expando] by stroke object identity and validated against
/// [pointCount], [extrasCount], and [effectiveWidth], guaranteeing O(1) lookup
/// with zero rebuilds for committed strokes while automatically updating when
/// an active stroke appends points.
final class EduCachedInkGeometry {
  const EduCachedInkGeometry({
    required this.pointCount,
    required this.extrasCount,
    required this.effectiveWidth,
    required this.primaryPath,
    required this.extraPaths,
    required this.centerlinePath,
    required this.chalkDustPoints,
    required this.grainOffsetA,
    required this.grainOffsetB,
  });

  final int pointCount;
  final int extrasCount;
  final double effectiveWidth;

  /// Closed tapered calligraphy fill [Path] for pen strokes, or corner-preserving
  /// centerline [Path] for highlighters.
  final Path primaryPath;

  /// Compiled fill [Path]s for optional arrowhead wings (`stroke.extras`).
  final List<Path> extraPaths;

  /// Corner-preserving centerline [Path] reused for highlighters and chalkboard
  /// dry-grain edge passes without recomputing path metrics per frame.
  final Path centerlinePath;

  /// Deterministic chalk-dust tooth flecks sampled once at geometry compile time.
  final List<Offset> chalkDustPoints;

  /// Deterministic sub-pixel offsets for chalkboard dry-grain edge passes.
  final Offset grainOffsetA;
  final Offset grainOffsetB;

  bool matches(EduInkStroke stroke, double width) =>
      pointCount == stroke.points.length &&
      extrasCount == stroke.extras.length &&
      (effectiveWidth - width).abs() <= 1e-4;
}

/// Transient visual ghost of a swept-erased [EduInkStroke] that dissolves over
/// 140ms (`0.55 -> 0.0` opacity with a subtle `1.0 -> 1.02` outward pop along
/// `AppMotion.exit`). Automatically skipped when `reducedMotion` is true.
final class EduErasedStrokeGhost {
  const EduErasedStrokeGhost({
    required this.stroke,
    required this.startedAtMs,
    this.durationMs = defaultDurationMs,
  });

  static const int defaultDurationMs = EduBoardMotion.eraseDissolveMs;
  static const double initialOpacity = 0.55;
  static const double endScale = 1.02;

  final EduInkStroke stroke;
  final int startedAtMs;
  final int durationMs;

  /// World-space center around which the subtle outward dissolve scale expands.
  Offset get center => stroke.bounds.center;

  /// Normalized linear progress `0.0..1.0` at [nowMs].
  double rawProgressAt(int nowMs) {
    if (durationMs <= 0) return 1.0;
    return ((nowMs - startedAtMs) / durationMs).clamp(0.0, 1.0);
  }

  /// Whether this ghost has completed dissolving (or should be skipped under
  /// [reducedMotion]).
  bool isExpiredAt(int nowMs, {bool reducedMotion = false}) =>
      reducedMotion || durationMs <= 0 || nowMs - startedAtMs >= durationMs;

  /// Dissolve opacity at [nowMs]: `0.55 -> 0.0` along
  /// [EduBoardMotion.eraseDissolveCurve], or `0.0` under [reducedMotion].
  double opacityAt(int nowMs, {bool reducedMotion = false}) {
    if (reducedMotion || durationMs <= 0) return 0.0;
    final raw = rawProgressAt(nowMs);
    if (raw >= 1.0) return 0.0;
    final eased = EduBoardMotion.eraseDissolveCurve.transform(raw);
    return (initialOpacity * (1.0 - eased)).clamp(0.0, initialOpacity);
  }

  /// Subtle outward dissolve pop scale at [nowMs]: `1.0 -> 1.02` along
  /// [EduBoardMotion.eraseDissolveCurve], or `1.0` under [reducedMotion].
  double scaleAt(int nowMs, {bool reducedMotion = false}) {
    if (reducedMotion || durationMs <= 0) return 1.0;
    final raw = rawProgressAt(nowMs);
    final eased = EduBoardMotion.eraseDissolveCurve.transform(raw);
    return 1.0 + (endScale - 1.0) * eased;
  }

  /// Removes expired ghosts from [ghosts] in place and returns whether any live
  /// dissolving ghosts remain.
  static bool pruneExpired(
    List<EduErasedStrokeGhost> ghosts,
    int nowMs, {
    bool reducedMotion = false,
  }) {
    if (reducedMotion) {
      ghosts.clear();
      return false;
    }
    ghosts.removeWhere((g) => g.isExpiredAt(nowMs));
    return ghosts.isNotEmpty;
  }
}

/// Shared O(1)-cached freehand ink renderer for whiteboard canvas, scratchpad,
/// and offscreen VLM ink snapshots.
abstract final class EduInkStrokeRenderer {
  static final Expando<EduCachedInkGeometry> _geometryCache = Expando<EduCachedInkGeometry>(
    'edu_ink_stroke_geometry_cache',
  );

  /// Returns the cached compiled [EduCachedInkGeometry] for [stroke] at
  /// [effectiveWidth] (defaulting to `stroke.width`).
  ///
  /// Committed strokes hit the [Expando] cache in O(1) with identical [Path]
  /// instances across frames; actively growing strokes recompile only when
  /// their point/extras count or [effectiveWidth] changes.
  static EduCachedInkGeometry resolveGeometry(
    EduInkStroke stroke, {
    double? effectiveWidth,
  }) {
    final width = (effectiveWidth != null && effectiveWidth.isFinite && effectiveWidth > 0)
        ? effectiveWidth
        : (stroke.width.isFinite && stroke.width > 0 ? stroke.width : 1.0);
    final cached = _geometryCache[stroke];
    if (cached != null && cached.matches(stroke, width)) {
      return cached;
    }
    final built = _compileGeometry(stroke, width);
    _geometryCache[stroke] = built;
    return built;
  }

  /// Paints a complete ink layer in authentic z-order: highlighters underneath
  /// pen strokes (committed + optional [activeStroke]), followed by any live
  /// dissolving [erasedGhosts].
  static void paintStrokes(
    Canvas canvas,
    Iterable<EduInkStroke> strokes, {
    required EduInkRenderStyle style,
    EduInkStroke? activeStroke,
    Iterable<EduErasedStrokeGhost> erasedGhosts = const [],
    int? nowMs,
    bool reducedMotion = false,
  }) {
    // 1. Highlighters underneath dry-erase / chalk strokes.
    for (final s in strokes) {
      if (s.kind == EduInkKind.highlighter) {
        paintStroke(canvas, s, style: style);
      }
    }
    if (activeStroke != null && activeStroke.kind == EduInkKind.highlighter) {
      paintStroke(canvas, activeStroke, style: style);
    }

    // 2. Pen / marker / chalk strokes on top.
    for (final s in strokes) {
      if (s.kind != EduInkKind.highlighter) {
        paintStroke(canvas, s, style: style);
      }
    }
    if (activeStroke != null && activeStroke.kind != EduInkKind.highlighter) {
      paintStroke(canvas, activeStroke, style: style);
    }

    // 3. Transient 140ms erased-stroke dissolve ghosts (skipped under reduced motion).
    if (!reducedMotion && nowMs != null) {
      for (final ghost in erasedGhosts) {
        paintErasedGhost(
          canvas,
          ghost,
          style: style,
          nowMs: nowMs,
          reducedMotion: reducedMotion,
        );
      }
    }
  }

  /// Paints one [EduInkStroke] using [style] and optional [opacity] (`0..1`).
  static void paintStroke(
    Canvas canvas,
    EduInkStroke stroke, {
    required EduInkRenderStyle style,
    double opacity = 1.0,
  }) {
    final pts = stroke.points;
    if (pts.isEmpty) return;
    final clampedOpacity = opacity.clamp(0.0, 1.0);
    if (clampedOpacity <= 0.001) return;

    final baseColor = style.colorFor(stroke.kind);
    final color = clampedOpacity >= 0.999
        ? baseColor
        : baseColor.withValues(alpha: (baseColor.a * clampedOpacity).clamp(0.0, 1.0));
    final width = style.effectiveWidthFor(stroke);

    if (stroke.kind == EduInkKind.highlighter) {
      _paintHighlighter(canvas, stroke, color: color, width: width, blendMode: style.effectiveHighlighterBlendMode);
      return;
    }

    if (pts.length == 1) {
      _paintSingleDot(canvas, pts.first, color: color, width: width, chalk: style.chalk);
      return;
    }

    final geom = resolveGeometry(stroke, effectiveWidth: width);
    if (style.chalk) {
      _paintChalkStroke(canvas, geom, color: color, width: width);
    } else {
      _paintMarkerStroke(canvas, geom, color: color, width: width, fallbackPoints: pts);
    }
  }

  /// Paints a single dissolving [EduErasedStrokeGhost] at [nowMs].
  static void paintErasedGhost(
    Canvas canvas,
    EduErasedStrokeGhost ghost, {
    required EduInkRenderStyle style,
    required int nowMs,
    bool reducedMotion = false,
  }) {
    if (ghost.isExpiredAt(nowMs, reducedMotion: reducedMotion)) return;
    final opacity = ghost.opacityAt(nowMs, reducedMotion: reducedMotion);
    if (opacity <= 0.001) return;
    final scale = ghost.scaleAt(nowMs, reducedMotion: reducedMotion);
    final center = ghost.center;

    canvas.save();
    if ((scale - 1.0).abs() > 1e-4) {
      canvas.translate(center.dx, center.dy);
      canvas.scale(scale, scale);
      canvas.translate(-center.dx, -center.dy);
    }
    paintStroke(canvas, ghost.stroke, style: style, opacity: opacity);
    canvas.restore();
  }

  static void _paintHighlighter(
    Canvas canvas,
    EduInkStroke stroke, {
    required Color color,
    required double width,
    required BlendMode blendMode,
  }) {
    final pts = stroke.points;
    if (pts.length == 1) {
      canvas.drawCircle(
        pts.first,
        width * 0.5,
        Paint()
          ..color = color
          ..blendMode = blendMode
          ..isAntiAlias = true,
      );
      return;
    }
    final geom = resolveGeometry(stroke, effectiveWidth: width);
    canvas.drawPath(
      geom.centerlinePath,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..blendMode = blendMode
        ..isAntiAlias = true,
    );
  }

  static void _paintSingleDot(
    Canvas canvas,
    Offset center, {
    required Color color,
    required double width,
    required bool chalk,
  }) {
    final r = width * 0.5;
    if (!chalk) {
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = color
          ..isAntiAlias = true,
      );
      return;
    }
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.84)
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      center + Offset(r * 0.28, -r * 0.22),
      r * 0.52,
      Paint()
        ..color = color.withValues(alpha: color.a * 0.28)
        ..isAntiAlias = true,
    );
  }

  static void _paintMarkerStroke(
    Canvas canvas,
    EduCachedInkGeometry geom, {
    required Color color,
    required double width,
    required List<Offset> fallbackPoints,
  }) {
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final bounds = geom.primaryPath.getBounds();
    if (bounds.isEmpty && fallbackPoints.length >= 2) {
      canvas.drawLine(
        fallbackPoints.first,
        fallbackPoints.last,
        Paint()
          ..color = color
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
    } else {
      canvas.drawPath(geom.primaryPath, fillPaint);
    }
    for (final wingPath in geom.extraPaths) {
      canvas.drawPath(wingPath, fillPaint);
    }
  }

  /// Lightweight chalkboard dry-grain pass: softer base chalk body + 2 micro-offset
  /// translucent edge passes + pre-sampled chalk dust tooth (zero shaders, zero
  /// per-frame `computeMetrics`, O(1) cached geometry).
  static void _paintChalkStroke(
    Canvas canvas,
    EduCachedInkGeometry geom, {
    required Color color,
    required double width,
  }) {
    // Base dry-chalk tapered fill (slightly translucent so slate board shows through).
    final basePaint = Paint()
      ..color = color.withValues(alpha: (color.a * 0.84).clamp(0.0, 1.0))
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(geom.primaryPath, basePaint);
    for (final wingPath in geom.extraPaths) {
      canvas.drawPath(wingPath, basePaint);
    }

    // Dry-grain edge pass 1: warm tooth offset along centerline.
    final grainPaintA = Paint()
      ..color = color.withValues(alpha: (color.a * 0.24).clamp(0.0, 1.0))
      ..strokeWidth = math.max(0.8, width * 0.56)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    canvas.save();
    canvas.translate(geom.grainOffsetA.dx, geom.grainOffsetA.dy);
    canvas.drawPath(geom.centerlinePath, grainPaintA);
    canvas.restore();

    // Dry-grain edge pass 2: fine lighter chalk highlight tooth on opposite offset.
    final chalkHighlight = Color.lerp(color, const Color(0xFFFFFFFF), 0.35)!;
    final grainPaintB = Paint()
      ..color = chalkHighlight.withValues(alpha: (color.a * 0.17).clamp(0.0, 1.0))
      ..strokeWidth = math.max(0.6, width * 0.30)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    canvas.save();
    canvas.translate(geom.grainOffsetB.dx, geom.grainOffsetB.dy);
    canvas.drawPath(geom.centerlinePath, grainPaintB);
    canvas.restore();

    // Pre-sampled deterministic chalk dust flecks along stroke edges.
    if (geom.chalkDustPoints.isNotEmpty) {
      final dustPaint = Paint()
        ..color = chalkHighlight.withValues(alpha: (color.a * 0.22).clamp(0.0, 1.0))
        ..strokeWidth = math.max(0.75, width * 0.26)
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      canvas.drawPoints(ui.PointMode.points, geom.chalkDustPoints, dustPaint);
    }
  }

  static EduCachedInkGeometry _compileGeometry(EduInkStroke stroke, double width) {
    final pts = stroke.points;
    final centerline = buildCornerPreservingCenterlinePath(pts, width: width);
    final primaryPath = stroke.kind == EduInkKind.highlighter
        ? centerline
        : buildTaperedStrokePath(pts, stroke.pressures, width);

    final extraPaths = <Path>[
      for (final wing in stroke.extras)
        if (wing.length >= 2)
          buildTaperedStrokePath(
            wing,
            List<double>.filled(wing.length, 0.92),
            width * 0.92,
          ),
    ];

    // Deterministic per-stroke seed from start point so chalk grain stays rock-solid
    // during pan/zoom/animation without flickering across frames.
    final seed = pts.isEmpty
        ? 17
        : ((pts.first.dx * 13.0).round() * 73856093) ^ ((pts.first.dy * 13.0).round() * 19349663);
    final angle = ((seed & 0xFF) / 255.0) * math.pi * 2.0;
    final amp = math.max(0.28, width * 0.14);
    final grainOffsetA = Offset(math.cos(angle) * amp, math.sin(angle) * amp);
    final grainOffsetB = Offset(-grainOffsetA.dx * 0.85, -grainOffsetA.dy * 0.85);

    final chalkDustPoints = stroke.kind == EduInkKind.highlighter
        ? const <Offset>[]
        : _sampleChalkDustPoints(pts, width: width, seed: seed);

    return EduCachedInkGeometry(
      pointCount: pts.length,
      extrasCount: stroke.extras.length,
      effectiveWidth: width,
      primaryPath: primaryPath,
      extraPaths: List<Path>.unmodifiable(extraPaths),
      centerlinePath: centerline,
      chalkDustPoints: chalkDustPoints,
      grainOffsetA: grainOffsetA,
      grainOffsetB: grainOffsetB,
    );
  }

  static List<Offset> _sampleChalkDustPoints(
    List<Offset> pts, {
    required double width,
    required int seed,
  }) {
    if (pts.length < 2) return const [];
    final out = <Offset>[];
    final minSpacing = math.max(6.0, width * 2.8);
    var accum = minSpacing * 0.5;
    var h = seed & 0x7FFFFFFF;
    for (var i = 1; i < pts.length && out.length < 96; i++) {
      final a = pts[i - 1];
      final b = pts[i];
      final diff = b - a;
      final len = diff.distance;
      if (len <= 1e-4) continue;
      final perp = Offset(-diff.dy / len, diff.dx / len);
      var d = accum;
      while (d <= len && out.length < 96) {
        final frac = d / len;
        h = (h * 1103515245 + 12345) & 0x7FFFFFFF;
        final side = ((h & 1) == 0 ? 1.0 : -1.0) * (0.28 + ((h >> 8) & 0x3F) / 63.0 * 0.34);
        final base = Offset(a.dx + diff.dx * frac, a.dy + diff.dy * frac);
        out.add(base + perp * (width * side));
        d += minSpacing;
      }
      accum = d - len;
    }
    return List<Offset>.unmodifiable(out);
  }
}
