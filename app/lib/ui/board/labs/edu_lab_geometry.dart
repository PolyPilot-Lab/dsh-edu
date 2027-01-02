// Native Flutter interactive Dynamic Geometry Lab (mini-GeoGebra) widget +
// unified [EduStemV3LabView] dispatcher for all four Universal STEM v3.0 labs:
// - EduGeometryLabWidget: Draggable triangle vertices A, B, C on an interactive
//   Euclidean plane with live interior angle sum = 180.0 deg invariant, Shoelace/Heron
//   area, circumcircle (O, R), centroid G, orthocenter H, altitudes, and Euler line (O-G-H).
// - EduStemV3LabView: Single-line plug-in dispatcher for any [EduStemV3LabSpec].
//
// Wrapped in [EduBoardInteractiveZone] and [RepaintBoundary], adaptive to light/dark
// themes with zero overflow across 360px-1280px viewports.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../board/edu_lab_stem_v3_spec.dart';
import '../../../feel/feel.dart';
import '../../common/stylus_slider.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../edu_board_interaction.dart';
import 'edu_lab_algorithm.dart';
import 'edu_lab_chemistry.dart';
import 'edu_lab_physics_circuit.dart';

// ── Unified Universal STEM v3.0 Lab Dispatcher ──────────────────────────────

/// Dispatches any [EduStemV3LabSpec] to its native interactive lab widget.
class EduStemV3LabView extends StatelessWidget {
  const EduStemV3LabView({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
  });

  final EduStemV3LabSpec spec;

  /// Progressive first-reveal drawing progress (`0.0..1.0`). Defaults to `1.0`.
  final double drawProgress;

  /// Optional interaction callback emitted by all four STEM labs.
  final ValueChanged<String>? onInteractionReport;

  @override
  Widget build(BuildContext context) {
    final p = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? 1.0 : drawProgress.clamp(0.0, 1.0);
    return switch (spec) {
      final EduAlgorithmLabSpec algo => EduAlgorithmLabWidget(
        spec: algo,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      final EduPhysicsCircuitLabSpec phys => EduPhysicsCircuitLabWidget(
        spec: phys,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      final EduChemistryLabSpec chem => EduChemistryLabWidget(
        spec: chem,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      final EduGeometryLabSpec geo => EduGeometryLabWidget(
        spec: geo,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
    };
  }
}

// ── Dynamic Geometry Interactive Lab Widget ─────────────────────────────────

enum _GeoVertex { a, b, c }

class EduGeometryLabWidget extends StatefulWidget {
  const EduGeometryLabWidget({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
  });

  final EduGeometryLabSpec spec;
  final double drawProgress;
  final ValueChanged<String>? onInteractionReport;

  @override
  State<EduGeometryLabWidget> createState() => _EduGeometryLabWidgetState();
}

class _EduGeometryLabWidgetState extends State<EduGeometryLabWidget> {
  late EduGeometryLabSpec _state = widget.spec;
  _GeoVertex? _dragging;

  @override
  void didUpdateWidget(covariant EduGeometryLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _state = widget.spec;
      _dragging = null;
    }
  }

  bool get _isDirty => _state != widget.spec;

  void _reset() {
    Feel.tick();
    setState(() {
      _state = widget.spec;
      _dragging = null;
    });
    widget.onInteractionReport?.call('动态几何实验：已复位三角形顶点');
  }

  void _applyPreset(String name, EduGeoPoint a, EduGeoPoint b, EduGeoPoint c) {
    Feel.tick();
    const preset = EduGeometryLabSpec();
    setState(() {
      _state = _state.copyWith(
        a: a,
        b: b,
        c: c,
        xMin: preset.xMin,
        xMax: preset.xMax,
        yMin: preset.yMin,
        yMax: preset.yMax,
      );
      _dragging = null;
    });
    final m = _state.analyze();
    widget.onInteractionReport?.call(
      '动态几何：切换至$name（${m.classification}，面积=${_fmt(m.area)}，内角和=${_fmt(m.angleSumDeg, digits: 1)}°）',
    );
  }

  _GeoViewport _viewport(Size size) => _GeoViewport(
    size: size,
    xMin: _state.xMin,
    xMax: _state.xMax,
    yMin: _state.yMin,
    yMax: _state.yMax,
  );

  void _onPanStart(DragStartDetails details, Size size) {
    final vp = _viewport(size);
    if (!vp.isValid) return;
    final pos = details.localPosition;
    final candidates = <(_GeoVertex, double)>[
      (_GeoVertex.a, (vp.toScreen(_state.a) - pos).distance),
      (_GeoVertex.b, (vp.toScreen(_state.b) - pos).distance),
      (_GeoVertex.c, (vp.toScreen(_state.c) - pos).distance),
    ]..sort((x, y) => x.$2.compareTo(y.$2));

    if (candidates.first.$2 <= 34.0) {
      Feel.tick();
      setState(() => _dragging = candidates.first.$1);
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Size size) {
    final active = _dragging;
    if (active == null) return;
    final vp = _viewport(size);
    if (!vp.isValid) return;
    final world = vp.toWorld(details.localPosition);
    if (!world.x.isFinite || !world.y.isFinite) return;
    double snap(double value, double min, double max) {
      final margin = math.min(0.3, (max - min) * 0.1);
      return ((value * 10.0).roundToDouble() / 10.0).clamp(min + margin, max - margin);
    }

    final snapped = EduGeoPoint(snap(world.x, _state.xMin, _state.xMax), snap(world.y, _state.yMin, _state.yMax));
    setState(() {
      _state = switch (active) {
        _GeoVertex.a => _state.copyWith(a: snapped),
        _GeoVertex.b => _state.copyWith(b: snapped),
        _GeoVertex.c => _state.copyWith(c: snapped),
      };
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_dragging == null) return;
    final m = _state.analyze();
    setState(() => _dragging = null);
    widget.onInteractionReport?.call(
      '动态几何拖动：${m.classification}，∠A=${_fmt(m.angleADeg, digits: 1)}° ∠B=${_fmt(m.angleBDeg, digits: 1)}° '
      '∠C=${_fmt(m.angleCDeg, digits: 1)}°（和=${_fmt(m.angleSumDeg, digits: 1)}°），S=${_fmt(m.area)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _GeoPalette.of(context);
    final dp = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.drawProgress.clamp(0.0, 1.0);
    final m = _state.analyze();

    return EduBoardInteractiveZone(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: pal.cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: pal.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Row(
              children: [
                Icon(AppIcons.diagram, size: 14, color: pal.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.spec.label ?? '动态几何实验 · ${m.classification}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: pal.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_isDirty)
                  TextButton(
                    key: const ValueKey('geo-reset-btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: const Size(0, 26),
                    ),
                    onPressed: _reset,
                    child: const Text('复位'),
                  ),
              ],
            ),
            const SizedBox(height: 8),

            // Toggle chips & presets
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _GeoChip(
                  key: const ValueKey('geo-toggle-circumcircle'),
                  palette: pal,
                  label: '外接圆',
                  selected: _state.showCircumcircle,
                  accentColor: pal.primary,
                  onTap: () {
                    Feel.tick();
                    EduBoardGestureLock.edited(context);
                    setState(() => _state = _state.copyWith(showCircumcircle: !_state.showCircumcircle));
                  },
                ),
                _GeoChip(
                  key: const ValueKey('geo-toggle-orthocenter'),
                  palette: pal,
                  label: '垂心',
                  selected: _state.showOrthocenter,
                  accentColor: pal.accent,
                  onTap: () {
                    Feel.tick();
                    EduBoardGestureLock.edited(context);
                    setState(() => _state = _state.copyWith(showOrthocenter: !_state.showOrthocenter));
                  },
                ),
                _GeoChip(
                  key: const ValueKey('geo-toggle-euler'),
                  palette: pal,
                  label: '欧拉线',
                  selected: _state.showEulerLine,
                  accentColor: pal.amber,
                  onTap: () {
                    Feel.tick();
                    EduBoardGestureLock.edited(context);
                    setState(() => _state = _state.copyWith(showEulerLine: !_state.showEulerLine));
                  },
                ),
                _GeoChip(
                  key: const ValueKey('geo-toggle-altitudes'),
                  palette: pal,
                  label: '高线',
                  selected: _state.showAltitudes,
                  accentColor: pal.secondary,
                  onTap: () {
                    Feel.tick();
                    EduBoardGestureLock.edited(context);
                    setState(() => _state = _state.copyWith(showAltitudes: !_state.showAltitudes));
                  },
                ),
                _GeoChip(
                  key: const ValueKey('geo-preset-acute'),
                  palette: pal,
                  label: '锐角',
                  selected: false,
                  onTap: () => _applyPreset(
                    '锐角三角形',
                    const EduGeoPoint(-3.0, -2.0),
                    const EduGeoPoint(4.0, -2.0),
                    const EduGeoPoint(1.2, 3.2),
                  ),
                ),
                _GeoChip(
                  key: const ValueKey('geo-preset-right'),
                  palette: pal,
                  label: '直角',
                  selected: false,
                  onTap: () => _applyPreset(
                    '直角三角形',
                    const EduGeoPoint(-3.0, -2.0),
                    const EduGeoPoint(3.0, -2.0),
                    const EduGeoPoint(-3.0, 2.5),
                  ),
                ),
                _GeoChip(
                  key: const ValueKey('geo-preset-obtuse'),
                  palette: pal,
                  label: '钝角',
                  selected: false,
                  onTap: () => _applyPreset(
                    '钝角三角形',
                    const EduGeoPoint(-1.2, -2.0),
                    const EduGeoPoint(4.2, -2.0),
                    const EduGeoPoint(-3.6, 2.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Interactive dynamic geometry canvas
            RepaintBoundary(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final canvasSize = Size(constraints.maxWidth, 255);
                  return GestureDetector(
                    supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                    key: const ValueKey('geo-canvas'),
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) => _onPanStart(d, canvasSize),
                    onPanUpdate: (d) => _onPanUpdate(d, canvasSize),
                    onPanEnd: _onPanEnd,
                    child: Container(
                      height: 255,
                      decoration: BoxDecoration(
                        color: pal.plotBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: pal.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: _DynamicGeometryPainter(
                          spec: _state,
                          metrics: m,
                          dragging: _dragging,
                          palette: pal,
                          textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5),
                          drawProgress: dp,
                        ),
                        size: canvasSize,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),

            // Invariant & metric readouts
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _GeoPill(
                  palette: pal,
                  label: '内角和',
                  value: m.isDegenerate ? '共线' : '${_fmt(m.angleSumDeg, digits: 1)}°',
                  valueColor: m.isDegenerate ? pal.accent : pal.success,
                ),
                if (!m.isDegenerate) ...[
                  _GeoPill(
                    palette: pal,
                    label: '∠A / ∠B / ∠C',
                    value: '${_fmt(m.angleADeg, digits: 1)}° / ${_fmt(m.angleBDeg, digits: 1)}° / ${_fmt(m.angleCDeg, digits: 1)}°',
                    valueColor: pal.primary,
                  ),
                  _GeoPill(
                    palette: pal,
                    label: '三边 a/b/c',
                    value: '${_fmt(m.sideA, digits: 1)} / ${_fmt(m.sideB, digits: 1)} / ${_fmt(m.sideC, digits: 1)}',
                  ),
                  _GeoPill(
                    palette: pal,
                    label: '面积 S',
                    value: _fmt(m.area),
                    valueColor: pal.secondary,
                  ),
                  _GeoPill(
                    palette: pal,
                    label: '外接圆 R',
                    value: _fmt(m.circumradius),
                    valueColor: pal.primary,
                  ),
                  _GeoPill(
                    palette: pal,
                    label: '欧拉线 O-G-H',
                    value: m.isEquilateral
                        ? 'O=G=H 重合'
                        : '|GH|/|OG| = ${_fmt(m.ogDistance > 1e-6 ? m.ghDistance / m.ogDistance : 2.0)}',
                    valueColor: pal.amber,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── Viewport Mapping & CustomPainter ────────────────────────────────────────

final class _GeoViewport {
  _GeoViewport({
    required this.size,
    required this.xMin,
    required this.xMax,
    required this.yMin,
    required this.yMax,
  }) {
    const pad = 16.0;
    final usableW = math.max(1.0, size.width - pad * 2);
    final usableH = math.max(1.0, size.height - pad * 2);
    final scaleX = usableW / (xMax - xMin);
    final scaleY = usableH / (yMax - yMin);
    // Uniform isotropic scale preserves true circles & right angles!
    scale = math.min(scaleX, scaleY);
    midWorldX = xMin + 0.5 * (xMax - xMin);
    midWorldY = yMin + 0.5 * (yMax - yMin);
  }

  final Size size;
  final double xMin;
  final double xMax;
  final double yMin;
  final double yMax;
  late final double scale;
  late final double midWorldX;
  late final double midWorldY;

  bool get isValid => size.isFinite && scale.isFinite && scale > 0 && xMin < xMax && yMin < yMax;

  Offset toScreen(EduGeoPoint p) =>
      Offset(size.width * 0.5 + (p.x - midWorldX) * scale, size.height * 0.5 - (p.y - midWorldY) * scale);

  EduGeoPoint toWorld(Offset s) =>
      EduGeoPoint(midWorldX + (s.dx - size.width * 0.5) / scale, midWorldY + (size.height * 0.5 - s.dy) / scale);

  // Keep unit lines when legible. Bound work by the viewport, even when
  // adding one grid step is too small to advance a large double.
  Iterable<double> grid(double min, double max, double pixels) sync* {
    const gap = 16.0;
    final step = (gap / scale).ceilToDouble();
    if (!step.isFinite || step < 1) return;
    final start = (min / step).ceilToDouble();
    final limit = math.min(1024, (pixels / gap).floor() + 1);
    var previous = double.negativeInfinity;
    for (var i = 0; i < limit; i++) {
      final value = (start + i) * step;
      if (!value.isFinite || value > max || value <= previous) break;
      yield value;
      previous = value;
    }
  }
}

class _DynamicGeometryPainter extends CustomPainter {
  const _DynamicGeometryPainter({
    required this.spec,
    required this.metrics,
    required this.dragging,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduGeometryLabSpec spec;
  final EduTriangleMetrics metrics;
  final _GeoVertex? dragging;
  final _GeoPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final vp = _GeoViewport(
      size: size,
      xMin: spec.xMin,
      xMax: spec.xMax,
      yMin: spec.yMin,
      yMax: spec.yMax,
    );

    if (!vp.isValid) return;

    // Subtle adaptive grid + axes
    final gridPaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 0.8;
    for (final x in vp.grid(spec.xMin, spec.xMax, size.width)) {
      final sx = vp.toScreen(EduGeoPoint(x, 0)).dx;
      if (sx >= 0 && sx <= size.width) {
        canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), gridPaint);
      }
    }
    for (final y in vp.grid(spec.yMin, spec.yMax, size.height)) {
      final sy = vp.toScreen(EduGeoPoint(0, y)).dy;
      if (sy >= 0 && sy <= size.height) {
        canvas.drawLine(Offset(0, sy), Offset(size.width, sy), gridPaint);
      }
    }
    final axisPaint = Paint()
      ..color = palette.textMuted.withValues(alpha: 0.42)
      ..strokeWidth = 1.1;
    final oScreen = vp.toScreen(const EduGeoPoint(0, 0));
    if (oScreen.dy >= 0 && oScreen.dy <= size.height) {
      canvas.drawLine(Offset(0, oScreen.dy), Offset(size.width, oScreen.dy), axisPaint);
    }
    if (oScreen.dx >= 0 && oScreen.dx <= size.width) {
      canvas.drawLine(Offset(oScreen.dx, 0), Offset(oScreen.dx, size.height), axisPaint);
    }

    final sA = vp.toScreen(metrics.a);
    final sB = vp.toScreen(metrics.b);
    final sC = vp.toScreen(metrics.c);
    if (!sA.isFinite || !sB.isFinite || !sC.isFinite) return;

    // Circumcircle
    if (spec.showCircumcircle && !metrics.isDegenerate && metrics.circumcenter != null) {
      final o = vp.toScreen(metrics.circumcenter!);
      final rPx = metrics.circumradius * vp.scale * drawProgress;
      if (o.isFinite && rPx.isFinite && rPx > 2.0 && rPx < 2500.0) {
        canvas.drawCircle(
          o,
          rPx,
          Paint()
            ..color = palette.primary.withValues(alpha: palette.isDark ? 0.42 : 0.34)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }

    // Altitudes (optional)
    if (spec.showAltitudes && !metrics.isDegenerate) {
      final altPaint = Paint()
        ..color = palette.secondary.withValues(alpha: 0.55)
        ..strokeWidth = 1.1;
      if (metrics.altitudeFootA != null) {
        _drawDashed(canvas, sA, vp.toScreen(metrics.altitudeFootA!), altPaint);
      }
      if (metrics.altitudeFootB != null) {
        _drawDashed(canvas, sB, vp.toScreen(metrics.altitudeFootB!), altPaint);
      }
      if (metrics.altitudeFootC != null) {
        _drawDashed(canvas, sC, vp.toScreen(metrics.altitudeFootC!), altPaint);
      }
    }

    // Triangle fill & edges
    final triPath = Path()
      ..moveTo(sA.dx, sA.dy)
      ..lineTo(sB.dx, sB.dy)
      ..lineTo(sC.dx, sC.dy)
      ..close();
    canvas.drawPath(
      triPath,
      Paint()..color = palette.primary.withValues(alpha: palette.isDark ? 0.14 : 0.10),
    );
    canvas.drawPath(
      triPath,
      Paint()
        ..color = palette.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1,
    );

    // Side labels at edge midpoints
    if (!metrics.isDegenerate) {
      _paintText(canvas, 'a=${_fmt(metrics.sideA, digits: 1)}', (sB + sC) * 0.5 + const Offset(4, -6), palette.textMuted, textStyle);
      _paintText(canvas, 'b=${_fmt(metrics.sideB, digits: 1)}', (sC + sA) * 0.5 + const Offset(-28, -6), palette.textMuted, textStyle);
      _paintText(canvas, 'c=${_fmt(metrics.sideC, digits: 1)}', (sA + sB) * 0.5 + const Offset(-12, 4), palette.textMuted, textStyle);

      // Angle arcs at A, B, C
      _drawAngleArc(canvas, sA, sB, sC, '${_fmt(metrics.angleADeg, digits: 0)}°', palette.primary, textStyle);
      _drawAngleArc(canvas, sB, sC, sA, '${_fmt(metrics.angleBDeg, digits: 0)}°', palette.primary, textStyle);
      _drawAngleArc(canvas, sC, sA, sB, '${_fmt(metrics.angleCDeg, digits: 0)}°', palette.primary, textStyle);
    }

    // Euler Line connecting O - G - H
    if (spec.showEulerLine &&
        !metrics.isDegenerate &&
        !metrics.isEquilateral &&
        metrics.circumcenter != null &&
        metrics.orthocenter != null) {
      final sO = vp.toScreen(metrics.circumcenter!);
      final sH = vp.toScreen(metrics.orthocenter!);
      final d = sH - sO;
      final len = d.distance;
      if (len.isFinite && len > 2.0) {
        final dir = d / len;
        final p1 = sO - dir * 32.0;
        final p2 = sH + dir * 32.0;
        canvas.drawLine(
          p1,
          p2,
          Paint()
            ..color = palette.amber
            ..strokeWidth = 2.0,
        );
      }
    }

    // Special centers O, G, H
    if (!metrics.isDegenerate) {
      final sG = vp.toScreen(metrics.centroid);
      _drawCenterDot(canvas, sG, 'G', palette.success, textStyle);

      if (spec.showCircumcircle && metrics.circumcenter != null) {
        final sO = vp.toScreen(metrics.circumcenter!);
        _drawCenterDot(canvas, sO, 'O', palette.primary, textStyle);
      }
      if (spec.showOrthocenter && metrics.orthocenter != null) {
        final sH = vp.toScreen(metrics.orthocenter!);
        _drawCenterDot(canvas, sH, 'H', palette.accent, textStyle);
      }
    }

    // Draggable vertices A, B, C
    _drawVertexHandle(canvas, sA, 'A', dragging == _GeoVertex.a, palette, textStyle);
    _drawVertexHandle(canvas, sB, 'B', dragging == _GeoVertex.b, palette, textStyle);
    _drawVertexHandle(canvas, sC, 'C', dragging == _GeoVertex.c, palette, textStyle);

    // Subtle hint
    _paintText(canvas, '拖动顶点 A / B / C 实时验证欧拉线 O-G-H', const Offset(10, 6), palette.textMuted, textStyle);
  }

  void _drawAngleArc(Canvas canvas, Offset v, Offset p1, Offset p2, String label, Color color, TextStyle st) {
    final a1 = math.atan2(p1.dy - v.dy, p1.dx - v.dx);
    final a2 = math.atan2(p2.dy - v.dy, p2.dx - v.dx);
    var sweep = a2 - a1;
    while (sweep <= -math.pi) {
      sweep += 2 * math.pi;
    }
    while (sweep > math.pi) {
      sweep -= 2 * math.pi;
    }
    const r = 18.0;
    canvas.drawArc(
      Rect.fromCircle(center: v, radius: r),
      a1,
      sweep,
      false,
      Paint()
        ..color = color.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final midA = a1 + sweep * 0.5;
    final labelPos = v + Offset(math.cos(midA) * (r + 12), math.sin(midA) * (r + 12));
    _paintText(canvas, label, labelPos - const Offset(10, 6), color, st);
  }

  void _drawCenterDot(Canvas canvas, Offset pos, String label, Color color, TextStyle st) {
    if (!pos.isFinite) return;
    canvas.drawCircle(pos, 4.2, Paint()..color = color);
    canvas.drawCircle(
      pos,
      4.2,
      Paint()
        ..color = palette.plotBg
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    _paintText(canvas, label, pos + const Offset(6, -8), color, st, bold: true);
  }

  void _drawVertexHandle(Canvas canvas, Offset pos, String label, bool active, _GeoPalette pal, TextStyle st) {
    canvas.drawCircle(
      pos,
      active ? 14.0 : 10.0,
      Paint()..color = pal.primary.withValues(alpha: active ? 0.28 : 0.14),
    );
    canvas.drawCircle(pos, 6.2, Paint()..color = pal.plotBg);
    canvas.drawCircle(
      pos,
      6.2,
      Paint()
        ..color = active ? pal.accent : pal.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    _paintText(canvas, label, pos + const Offset(9, -12), pal.textPrimary, st, bold: true);
  }

  @override
  bool shouldRepaint(covariant _DynamicGeometryPainter oldDelegate) =>
      oldDelegate.spec != spec ||
      oldDelegate.dragging != dragging ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

// ── Shared Subwidgets & Adaptive Palette ────────────────────────────────────

class _GeoChip extends StatelessWidget {
  const _GeoChip({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final _GeoPalette palette;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final active = accentColor ?? palette.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? active.withValues(alpha: palette.isDark ? 0.24 : 0.14) : palette.chipBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? active.withValues(alpha: 0.65) : palette.border),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: selected ? active : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _GeoPill extends StatelessWidget {
  const _GeoPill({
    required this.palette,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final _GeoPalette palette;
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.labelSmall ?? const TextStyle(fontSize: 11);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '$label ', style: base.copyWith(color: palette.textMuted)),
            TextSpan(
              text: value,
              style: AppType.tabular(
                base.copyWith(fontWeight: FontWeight.w600, color: valueColor ?? palette.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _GeoPalette {
  const _GeoPalette({
    required this.isDark,
    required this.cardBg,
    required this.plotBg,
    required this.chipBg,
    required this.border,
    required this.grid,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.amber,
    required this.success,
    required this.textPrimary,
    required this.textMuted,
  });

  final bool isDark;
  final Color cardBg;
  final Color plotBg;
  final Color chipBg;
  final Color border;
  final Color grid;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color amber;
  final Color success;
  final Color textPrimary;
  final Color textMuted;

  factory _GeoPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);
    return _GeoPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.85),
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.74) : scheme.surfaceContainerLowest,
      chipBg: scheme.surfaceContainerLow,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.78),
      grid: scheme.outlineVariant.withValues(alpha: isDark ? 0.25 : 0.42),
      primary: isDark ? const Color(0xFF7CC6FE) : scheme.primary,
      secondary: isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0D9488),
      accent: isDark ? const Color(0xFFFF7B6B) : const Color(0xFFDB4B37),
      amber: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      success: isDark ? const Color(0xFF6EE7B7) : dsh.success,
      textPrimary: scheme.onSurface,
      textMuted: dsh.textTertiary,
    );
  }
}

void _drawDashed(Canvas canvas, Offset a, Offset b, Paint paint) {
  final d = b - a;
  final len = d.distance;
  if (!len.isFinite || len < 1) return;
  final dir = d / len;
  // Off-screen vertices can be arbitrarily far apart.
  final stride = math.max(7.0, len / 256);
  for (var i = 0; i < 256 && i * stride < len; i++) {
    final s = i * stride;
    canvas.drawLine(a + dir * s, a + dir * math.min(len, s + stride * 0.5), paint);
  }
}

void _paintText(
  Canvas canvas,
  String text,
  Offset pos,
  Color color,
  TextStyle baseStyle, {
  bool bold = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: AppType.tabular(
        baseStyle.copyWith(
          fontSize: 10.5,
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, pos);
}

String _fmt(double v, {int digits = 2}) {
  if (!v.isFinite) return '—';
  if ((v - v.roundToDouble()).abs() < 1e-6) return v.round().toString();
  return v.toStringAsFixed(digits).replaceFirst(RegExp(r'\.?0+$'), '');
}
