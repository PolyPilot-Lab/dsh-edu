// Native Flutter interactive calculus & signal/wave lab widgets for the DSH-EDU whiteboard:
// - ExprCalculusLabWidget: universal expression graph with direct touch-drag handle,
//   Tangent/Secant, Riemann Integral (L/M/R + sweep), Taylor expansion order slider (1..6),
//   and Predict-Observe-Explain discovery-goal badge + callback.
// - SignalWaveLabWidget: Fourier harmonic synthesis (N=1..15), Nyquist sampling & real-time
//   red aliasing ghost wave (f_s >= 2 f_m warning), and sliding pulse convolution with shaded
//   overlap & traced output curve.
//
// Both labs wrap their interactive surfaces in [EduBoardInteractiveZone] so touching or
// dragging handles/sliders never fights the surrounding 2D canvas pan gesture, and adapt
// smoothly across both light whiteboard and dark chalkboard themes.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../board/edu_lab_calculus_spec.dart';
import '../../../feel/feel.dart';
import '../../common/stylus_slider.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../edu_board_interaction.dart';

// ── Adaptive Chalk / Whiteboard Palette ─────────────────────────────────────

final class _CalcLabPalette {
  const _CalcLabPalette({
    required this.isDark,
    required this.cardBg,
    required this.plotBg,
    required this.border,
    required this.grid,
    required this.axis,
    required this.curve,
    required this.accent,
    required this.secondary,
    required this.secant,
    required this.overlap,
    required this.textPrimary,
    required this.textMuted,
    required this.chipBg,
    required this.success,
    required this.successBg,
    required this.danger,
    required this.dangerBg,
    required this.info,
    required this.infoBg,
  });

  final bool isDark;
  final Color cardBg;
  final Color plotBg;
  final Color border;
  final Color grid;
  final Color axis;
  final Color curve;
  final Color accent;
  final Color secondary;
  final Color secant;
  final Color overlap;
  final Color textPrimary;
  final Color textMuted;
  final Color chipBg;
  final Color success;
  final Color successBg;
  final Color danger;
  final Color dangerBg;
  final Color info;
  final Color infoBg;

  factory _CalcLabPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);

    return _CalcLabPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.82),
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.72) : scheme.surfaceContainerLowest,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.78),
      grid: scheme.outlineVariant.withValues(alpha: isDark ? 0.28 : 0.45),
      axis: dsh.textTertiary.withValues(alpha: isDark ? 0.8 : 0.7),
      curve: isDark ? const Color(0xFF7CC6FE) : scheme.primary,
      accent: isDark ? const Color(0xFFFF7B6B) : const Color(0xFFDB4B37),
      secondary: isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0D9488),
      secant: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      overlap: isDark ? const Color(0xFFFCD34D) : const Color(0xFFEA580C),
      textPrimary: scheme.onSurface,
      textMuted: dsh.textTertiary,
      chipBg: scheme.surfaceContainerLow,
      success: isDark ? const Color(0xFF6EE7B7) : dsh.success,
      successBg: isDark ? const Color(0xFF14532D).withValues(alpha: 0.55) : dsh.successContainer,
      danger: isDark ? const Color(0xFFFCA5A5) : const Color(0xFFDC2626),
      dangerBg: isDark ? const Color(0xFF7F1D1D).withValues(alpha: 0.50) : dsh.dangerContainer,
      info: isDark ? const Color(0xFF93C5FD) : dsh.info,
      infoBg: isDark ? const Color(0xFF1E3A5F).withValues(alpha: 0.50) : dsh.infoContainer,
    );
  }
}

// ── 1. Universal Expression Calculus Lab Widget ─────────────────────────────

class ExprCalculusLabWidget extends StatefulWidget {
  const ExprCalculusLabWidget({
    super.key,
    required this.spec,
    this.onInteractionReport,
    this.drawProgress = 1.0,
  });

  final EduLabExprCalculusSpec spec;

  /// Emits concise Predict-Observe-Explain interaction summaries for tutor feedback.
  final ValueChanged<String>? onInteractionReport;

  /// Progressive first-reveal drawing progress (`0.0..1.0`).
  final double drawProgress;

  @override
  State<ExprCalculusLabWidget> createState() => _ExprCalculusLabWidgetState();
}

class _ExprCalculusLabWidgetState extends State<ExprCalculusLabWidget> with SingleTickerProviderStateMixin {
  late EduCalculusMode _mode;
  late double _x;
  late double _lower;
  late double _upper;
  late int _taylorOrder;
  late int _divisions;
  EduRiemannRule _riemannRule = EduRiemannRule.mid;
  bool _showSecant = false;
  bool _goalAchieved = false;
  bool _goalReported = false;

  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..addListener(_onSweepTick);

  @override
  void initState() {
    super.initState();
    _initFromSpec();
  }

  @override
  void didUpdateWidget(covariant ExprCalculusLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.expr != widget.spec.expr ||
        oldWidget.spec.mode != widget.spec.mode ||
        oldWidget.spec.at != widget.spec.at ||
        oldWidget.spec.taylorOrder != widget.spec.taylorOrder ||
        oldWidget.spec.divisions != widget.spec.divisions ||
        oldWidget.spec.lower != widget.spec.lower ||
        oldWidget.spec.upper != widget.spec.upper ||
        oldWidget.spec.goalTargetX != widget.spec.goalTargetX) {
      _sweep.stop();
      _initFromSpec();
    }
  }

  void _initFromSpec() {
    _mode = widget.spec.mode;
    _x = widget.spec.at.clamp(widget.spec.xMin, widget.spec.xMax);
    _lower = widget.spec.lower.clamp(widget.spec.xMin, widget.spec.xMax);
    _upper = widget.spec.upper.clamp(widget.spec.xMin, widget.spec.xMax);
    _taylorOrder = widget.spec.taylorOrder.clamp(1, 6);
    _divisions = widget.spec.divisions.clamp(1, 32);
    _riemannRule = EduRiemannRule.mid;
    _showSecant = false;
    _goalAchieved = widget.spec.isGoalSatisfied(_x);
    _goalReported = _goalAchieved;
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  void _onSweepTick() {
    final next = (2 + (_sweep.value * 30).round()).clamp(2, 32);
    if (next != _divisions) setState(() => _divisions = next);
  }

  void _toggleSweep() {
    EduBoardGestureLock.edited(context);
    Feel.tick();
    if (_sweep.isAnimating) {
      _sweep.stop();
      setState(() {});
    } else {
      _sweep
        ..value = 0
        ..forward();
      setState(() {});
    }
  }

  void _setX(double raw) {
    final span = widget.spec.xMax - widget.spec.xMin;
    final step = span <= 12 ? 0.05 : 0.1;
    final snapped = (raw / step).roundToDouble() * step;
    final next = snapped.clamp(widget.spec.xMin, widget.spec.xMax);
    final hit = widget.spec.isGoalSatisfied(next);
    final justHitGoal = hit && !_goalReported;
    final target = widget.spec.goalTargetX;
    final movedFarAway = target != null && (next - target).abs() > widget.spec.goalTolerance * 2.5;

    if (next != _x || hit != _goalAchieved) {
      EduBoardGestureLock.edited(context);
      setState(() {
        _x = next;
        _goalAchieved = hit;
        if (justHitGoal) _goalReported = true;
        if (movedFarAway) _goalReported = false;
      });
    }

    if (justHitGoal) {
      Feel.tick();
      final slope = widget.spec.evalSlope(_x);
      final slopeStr = slope.isFinite ? _fmt(slope) : '—';
      widget.onInteractionReport?.call(
        '微积分探索达成：f(x)=${widget.spec.expr} 在 x=${_fmt(_x)} 处${widget.spec.resolvedGoalSuccessText}'
        '（f\'(x)=$slopeStr）',
      );
    }
  }

  void _reportCurrentState() {
    final cb = widget.onInteractionReport;
    if (cb == null) return;
    switch (_mode) {
      case EduCalculusMode.tangent:
        final y0 = widget.spec.evalY(_x);
        final slope = widget.spec.evalSlope(_x);
        cb(
          '微积分切线观察：f(x)=${widget.spec.expr}，x=${_fmt(_x)}，'
          'f(x)=${_fmtSafe(y0)}，斜率 f\'(x)=${_fmtSafe(slope)}',
        );
      case EduCalculusMode.integral:
        final approx = widget.spec.riemannSum(
          divisions: _divisions,
          rule: _riemannRule,
          lower: _lower,
          upper: _upper,
        );
        final exact = widget.spec.referenceIntegral(lower: _lower, upper: _upper);
        cb(
          '微积分积分观察：∫[${_fmt(_lower)},${_fmt(_upper)}] ${widget.spec.expr} dx，'
          '${_riemannRule.label}黎曼和(n=$_divisions)=${_fmtSafe(approx, digits: 4)}，'
          '参考值=${_fmtSafe(exact, digits: 4)}',
        );
      case EduCalculusMode.taylor:
        final poly = widget.spec.formatTaylorPolynomial(center: _x, order: _taylorOrder);
        cb(
          '泰勒展开观察：f(x)=${widget.spec.expr} 在 x₀=${_fmt(_x)} 处的 $_taylorOrder 阶展开 '
          'P_$_taylorOrder(x)=$poly',
        );
    }
  }

  bool get _isDirty =>
      _mode != widget.spec.mode ||
      (_x - widget.spec.at).abs() > 0.01 ||
      (_lower - widget.spec.lower).abs() > 0.01 ||
      (_upper - widget.spec.upper).abs() > 0.01 ||
      _taylorOrder != widget.spec.taylorOrder ||
      _divisions != widget.spec.divisions ||
      _riemannRule != EduRiemannRule.mid ||
      _showSecant;

  void _reset() {
    Feel.tick();
    _sweep.stop();
    EduBoardGestureLock.edited(context);
    setState(_initFromSpec);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _CalcLabPalette.of(context);
    final dp = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.drawProgress.clamp(0.0, 1.0);

    final y0 = widget.spec.evalY(_x);
    final slope = widget.spec.evalSlope(_x);
    final intercept = y0.isFinite && slope.isFinite ? y0 - slope * _x : double.nan;
    const secantH = 0.6;
    final secSlope = widget.spec.secantSlope(_x, h: secantH);

    final taylorCoeffs = _mode == EduCalculusMode.taylor
        ? widget.spec.taylorCoefficients(center: _x, order: _taylorOrder)
        : const <double>[];

    final riemannApprox = _mode == EduCalculusMode.integral
        ? widget.spec.riemannSum(divisions: _divisions, rule: _riemannRule, lower: _lower, upper: _upper)
        : double.nan;
    final riemannExact = _mode == EduCalculusMode.integral
        ? widget.spec.referenceIntegral(lower: _lower, upper: _upper)
        : double.nan;

    return EduBoardInteractiveZone(
      child: _CalcLabFrame(
        palette: pal,
        title: widget.spec.label ?? '微积分实验 · f(x) = ${widget.spec.expr}',
        onReset: _isDirty ? _reset : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Mode switch chips + contextual sub-controls (Wrap prevents any horizontal overflow).
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final m in EduCalculusMode.values)
                  _LabChip(
                    key: ValueKey('calc-mode-${m.name}'),
                    palette: pal,
                    label: m.label,
                    selected: _mode == m,
                    onTap: () {
                      if (_mode == m) return;
                      EduBoardGestureLock.edited(context);
                      Feel.tick();
                      _sweep.stop();
                      setState(() => _mode = m);
                      _reportCurrentState();
                    },
                  ),
                if (_mode == EduCalculusMode.tangent)
                  _LabChip(
                    key: const ValueKey('calc-secant-toggle'),
                    palette: pal,
                    label: '割线对比',
                    selected: _showSecant,
                    accentColor: pal.secant,
                    onTap: () {
                      Feel.tick();
                      EduBoardGestureLock.edited(context);
                      setState(() => _showSecant = !_showSecant);
                    },
                  ),
                if (_mode == EduCalculusMode.integral) ...[
                  _SegmentedPills<EduRiemannRule>(
                    palette: pal,
                    values: EduRiemannRule.values,
                    selected: _riemannRule,
                    labelOf: (r) => r.label,
                    keyOf: (r) => ValueKey('calc-riemann-${r.name}'),
                    onChanged: (r) {
                      if (_riemannRule == r) return;
                      EduBoardGestureLock.edited(context);
                      Feel.tick();
                      setState(() => _riemannRule = r);
                      _reportCurrentState();
                    },
                  ),
                  _LabChip(
                    key: const ValueKey('calc-integral-sweep'),
                    palette: pal,
                    label: _sweep.isAnimating ? '停' : '加密',
                    icon: _sweep.isAnimating ? AppIcons.stop : AppIcons.play,
                    selected: _sweep.isAnimating,
                    onTap: _toggleSweep,
                  ),
                ],
              ],
            ),
            if (widget.spec.goalPrompt != null || widget.spec.goalTargetX != null) ...[
              const SizedBox(height: 8),
              _DiscoveryGoalBanner(
                key: const ValueKey('calc-goal-badge'),
                palette: pal,
                achieved: _goalAchieved,
                prompt: widget.spec.goalPrompt ?? '拖动曲线上的点探索目标位置',
                successLabel: '✓ ${widget.spec.resolvedGoalSuccessText}',
              ),
            ],
            const SizedBox(height: 8),
            // Interactive plot canvas
            LayoutBuilder(
              builder: (context, constraints) {
                const height = 192.0;
                final width = math.max(120.0, constraints.maxWidth);
                const padL = 32.0;
                const padR = 16.0;
                final plotW = math.max(10.0, width - padL - padR);

                void handlePointer(Offset localPos) {
                  final frac = ((localPos.dx - padL) / plotW).clamp(0.0, 1.0);
                  final xVal = widget.spec.xMin + frac * (widget.spec.xMax - widget.spec.xMin);
                  if (_mode == EduCalculusMode.integral) {
                    // Drag nearest integration bound if user touches plot in integral mode.
                    final distLo = (xVal - _lower).abs();
                    final distHi = (xVal - _upper).abs();
                    final snapped = ((xVal * 10).roundToDouble() / 10).clamp(widget.spec.xMin, widget.spec.xMax);
                    if (snapped == (distLo <= distHi ? _lower : _upper)) return;
                    EduBoardGestureLock.edited(context);
                    setState(() {
                      if (distLo <= distHi) {
                        _lower = snapped;
                      } else {
                        _upper = snapped;
                      }
                    });
                  } else {
                    _setX(xVal);
                  }
                }

                return GestureDetector(
                  key: const ValueKey('calc-graph-area'),
                  supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => handlePointer(d.localPosition),
                  onHorizontalDragStart: (d) => handlePointer(d.localPosition),
                  onHorizontalDragUpdate: (d) => handlePointer(d.localPosition),
                  onHorizontalDragEnd: (_) {
                    if (!_goalAchieved) _reportCurrentState();
                  },
                  child: SizedBox(
                    height: height,
                    width: width,
                    child: CustomPaint(
                      painter: _ExprCalculusPainter(
                        spec: widget.spec,
                        mode: _mode,
                        x: _x,
                        lower: _lower,
                        upper: _upper,
                        divisions: _divisions,
                        riemannRule: _riemannRule,
                        showSecant: _showSecant,
                        secantH: secantH,
                        taylorOrder: _taylorOrder,
                        taylorCoeffs: taylorCoeffs,
                        goalAchieved: _goalAchieved,
                        drawProgress: dp,
                        palette: pal,
                        labelStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            // Mode-specific sliders
            if (_mode == EduCalculusMode.tangent)
              _LabeledSliderRow(
                label: '切点 x = ${_fmt(_x)}',
                sliderKey: const ValueKey('calc-x-slider'),
                value: _x.clamp(widget.spec.xMin, widget.spec.xMax),
                min: widget.spec.xMin,
                max: widget.spec.xMax,
                divisions: ((widget.spec.xMax - widget.spec.xMin) * 20).round().clamp(16, 200),
                onChanged: _setX,
                onChangeEnd: (_) {
                  if (!_goalAchieved) _reportCurrentState();
                },
              ),
            if (_mode == EduCalculusMode.integral)
              _LabeledSliderRow(
                label: '分区 n = $_divisions',
                sliderKey: const ValueKey('calc-divisions-slider'),
                value: _divisions.toDouble(),
                min: 1,
                max: 32,
                divisions: 31,
                onChanged: (v) {
                  _sweep.stop();
                  final next = v.round().clamp(1, 32);
                  if (next != _divisions) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _divisions = next);
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
            if (_mode == EduCalculusMode.taylor) ...[
              _LabeledSliderRow(
                label: '阶数 n = $_taylorOrder',
                sliderKey: const ValueKey('calc-taylor-slider'),
                value: _taylorOrder.toDouble(),
                min: 1,
                max: 6,
                divisions: 5,
                onChanged: (v) {
                  final next = v.round().clamp(1, 6);
                  if (next != _taylorOrder) {
                    EduBoardGestureLock.edited(context);
                    Feel.tick();
                    setState(() => _taylorOrder = next);
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
              _LabeledSliderRow(
                label: '中心 x₀ = ${_fmt(_x)}',
                sliderKey: const ValueKey('calc-x-slider'),
                value: _x.clamp(widget.spec.xMin, widget.spec.xMax),
                min: widget.spec.xMin,
                max: widget.spec.xMax,
                divisions: ((widget.spec.xMax - widget.spec.xMin) * 20).round().clamp(16, 200),
                onChanged: _setX,
                onChangeEnd: (_) {
                  if (!_goalAchieved) _reportCurrentState();
                },
              ),
            ],
            const SizedBox(height: 2),
            // Live numeric readout bar
            _LabReadoutBar(
              palette: pal,
              items: _buildReadoutItems(
                y0: y0,
                slope: slope,
                intercept: intercept,
                secSlope: secSlope,
                secantH: secantH,
                riemannApprox: riemannApprox,
                riemannExact: riemannExact,
                taylorCoeffs: taylorCoeffs,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<(String, String, Color?)> _buildReadoutItems({
    required double y0,
    required double slope,
    required double intercept,
    required double secSlope,
    required double secantH,
    required double riemannApprox,
    required double riemannExact,
    required List<double> taylorCoeffs,
  }) {
    switch (_mode) {
      case EduCalculusMode.tangent:
        final lineEq = slope.isFinite && intercept.isFinite
            ? 'y = ${_fmt(slope)}x${intercept >= 0 ? ' + ${_fmt(intercept)}' : ' − ${_fmt(intercept.abs())}'}'
            : '—';
        return [
          ('f(${_fmt(_x)})', _fmtSafe(y0), null),
          ("f'(${_fmt(_x)})", _fmtSafe(slope), null),
          if (_showSecant) ('割线(h=$secantH)', _fmtSafe(secSlope), null),
          ('切线', lineEq, null),
        ];
      case EduCalculusMode.integral:
        final err = riemannApprox.isFinite && riemannExact.isFinite
            ? (riemannApprox - riemannExact).abs()
            : double.nan;
        return [
          ('${_riemannRule.label}黎曼和', _fmtSafe(riemannApprox, digits: 4), null),
          ('精确值', _fmtSafe(riemannExact, digits: 4), null),
          ('误差', _fmtSafe(err, digits: 4), null),
          ('区间', '[${_fmt(_lower)}, ${_fmt(_upper)}]', null),
        ];
      case EduCalculusMode.taylor:
        // Compute max error in local neighborhood [x0 - 1, x0 + 1] clipped to plot range.
        var maxErr = 0.0;
        var hasErr = false;
        final lo = math.max(widget.spec.xMin, _x - 1.0);
        final hi = math.min(widget.spec.xMax, _x + 1.0);
        for (var i = 0; i <= 20; i++) {
          final sampleX = lo + (hi - lo) * (i / 20);
          final fv = widget.spec.evalY(sampleX);
          final tv = widget.spec.evalTaylor(sampleX, center: _x, order: _taylorOrder, cachedCoeffs: taylorCoeffs);
          if (fv.isFinite && tv.isFinite) {
            maxErr = math.max(maxErr, (fv - tv).abs());
            hasErr = true;
          }
        }
        return [
          ('P_$_taylorOrder(x)', widget.spec.formatTaylorPolynomial(center: _x, order: _taylorOrder), null),
          ('邻域最大误差', hasErr ? _fmt(maxErr, digits: 4) : '—', null),
        ];
    }
  }
}

class _ExprCalculusPainter extends CustomPainter {
  _ExprCalculusPainter({
    required this.spec,
    required this.mode,
    required this.x,
    required this.lower,
    required this.upper,
    required this.divisions,
    required this.riemannRule,
    required this.showSecant,
    required this.secantH,
    required this.taylorOrder,
    required this.taylorCoeffs,
    required this.goalAchieved,
    required this.drawProgress,
    required this.palette,
    required this.labelStyle,
  });

  final EduLabExprCalculusSpec spec;
  final EduCalculusMode mode;
  final double x;
  final double lower;
  final double upper;
  final int divisions;
  final EduRiemannRule riemannRule;
  final bool showSecant;
  final double secantH;
  final int taylorOrder;
  final List<double> taylorCoeffs;
  final bool goalAchieved;
  final double drawProgress;
  final _CalcLabPalette palette;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 32.0;
    const padR = 16.0;
    const padT = 14.0;
    const padB = 22.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final plotH = math.max(10.0, size.height - padT - padB);
    final plotRect = Rect.fromLTWH(padL, padT, plotW, plotH);
    final plotRRect = RRect.fromRectAndRadius(plotRect, const Radius.circular(8));

    // Plot surface & hairline frame
    canvas.drawRRect(plotRRect, Paint()..color = palette.plotBg);
    canvas.drawRRect(
      plotRRect,
      Paint()
        ..color = goalAchieved ? palette.success.withValues(alpha: 0.8) : palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = goalAchieved ? 1.5 : 1.0,
    );

    // Sample f(x) to determine auto y-range robustly (resistant to asymptotes).
    final (yMin, yMax) = _computeYRange();
    final xMin = spec.xMin;
    final xMax = spec.xMax;

    double toX(double vx) => padL + ((vx - xMin) / (xMax - xMin)) * plotW;
    double toY(double vy) => padT + (1.0 - (vy - yMin) / (yMax - yMin)) * plotH;

    // Subtle grid lines
    final gridPaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 0.8;
    for (var i = 1; i < 4; i++) {
      final gx = padL + plotW * (i / 4);
      canvas.drawLine(Offset(gx, padT), Offset(gx, padT + plotH), gridPaint);
      final gy = padT + plotH * (i / 4);
      canvas.drawLine(Offset(padL, gy), Offset(padL + plotW, gy), gridPaint);
    }

    // Coordinate axes
    final axisPaint = Paint()
      ..color = palette.axis
      ..strokeWidth = 1.2;
    final axisY = toY(0).clamp(padT, padT + plotH);
    if (yMin <= 0 && yMax >= 0) {
      canvas.drawLine(Offset(padL, axisY), Offset(padL + plotW, axisY), axisPaint);
    }
    if (xMin <= 0 && xMax >= 0) {
      final axisX = toX(0);
      canvas.drawLine(Offset(axisX, padT), Offset(axisX, padT + plotH), axisPaint);
    }

    // Clip plotted math geometry cleanly inside plot box.
    canvas.save();
    canvas.clipRRect(plotRRect);

    final dp = drawProgress.clamp(0.0, 1.0);
    final curveT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform((dp / 0.72).clamp(0.0, 1.0));
    final overlayT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform(((dp - 0.45) / 0.55).clamp(0.0, 1.0));

    // Mode-specific underlays (Riemann bars / Taylor error band)
    if (mode == EduCalculusMode.integral && overlayT > 0.01) {
      _paintRiemannBars(canvas, toX, toY, axisY, overlayT);
    } else if (mode == EduCalculusMode.taylor && overlayT > 0.01 && taylorCoeffs.isNotEmpty) {
      _paintTaylorOverlay(canvas, plotW, plotH, padT, toX, toY, overlayT);
    }

    // Primary function curve f(x)
    _paintFunctionCurve(
      canvas: canvas,
      evalFn: spec.evalY,
      xMin: xMin,
      xMax: xMin + (xMax - xMin) * curveT,
      plotW: plotW,
      plotH: plotH,
      toX: toX,
      toY: toY,
      color: palette.curve,
      strokeWidth: 2.4,
    );

    // Mode-specific foreground handles & overlays
    if (mode == EduCalculusMode.tangent && overlayT > 0.01) {
      _paintTangentOverlay(canvas, toX, toY, axisY, overlayT);
    } else if (mode == EduCalculusMode.taylor && overlayT > 0.01) {
      _paintCenterHandle(canvas, toX, toY, axisY, overlayT, palette.secondary);
    } else if (mode == EduCalculusMode.integral && overlayT > 0.01) {
      _paintIntegralBounds(canvas, toX, padT, padT + plotH, overlayT);
    }

    canvas.restore();

    // Axis numeric labels
    _paintText(canvas, _fmt(xMin), Offset(padL, size.height - 16), palette.axis, labelStyle);
    if (xMin < 0 && xMax > 0) {
      _paintText(canvas, '0', Offset(toX(0) - 4, size.height - 16), palette.axis, labelStyle);
    }
    _paintText(
      canvas,
      _fmt(xMax),
      Offset(padL + plotW - 22, size.height - 16),
      palette.axis,
      labelStyle,
    );
    _paintText(canvas, _fmt(yMax, digits: 1), Offset(2, padT - 2), palette.axis, labelStyle);
    _paintText(canvas, _fmt(yMin, digits: 1), Offset(2, padT + plotH - 11), palette.axis, labelStyle);

    // Compact legend pill for Taylor mode
    if (mode == EduCalculusMode.taylor) {
      _paintLegendBadge(
        canvas,
        Offset(padL + plotW - 104, padT + 6),
        [
          (palette.curve, 'f(x)'),
          (palette.secondary, 'P_$taylorOrder(x)'),
        ],
      );
    }
  }

  (double, double) _computeYRange() {
    final samples = <double>[];
    const count = 140;
    for (var i = 0; i <= count; i++) {
      final vx = spec.xMin + (spec.xMax - spec.xMin) * (i / count);
      final vy = spec.evalY(vx);
      if (vy.isFinite && vy.abs() <= 40.0) samples.add(vy);
    }
    if (samples.isEmpty) return (-4.0, 4.0);
    samples.sort();
    // Trim extreme 2% tails so tan(x) / 1/x asymptotes stay framed cleanly.
    final loIdx = (samples.length * 0.02).floor().clamp(0, samples.length - 1);
    final hiIdx = (samples.length * 0.98).ceil().clamp(0, samples.length - 1);
    var lo = samples[loIdx];
    var hi = samples[hiIdx];
    if ((hi - lo).abs() < 0.8) {
      final mid = (hi + lo) * 0.5;
      lo = mid - 1.5;
      hi = mid + 1.5;
    }
    // Include y=0 when nearby so x-axis remains visible.
    if (lo > 0 && lo < (hi - lo) * 0.45) lo = -0.15 * hi;
    if (hi < 0 && hi.abs() < (hi - lo) * 0.45) hi = -0.15 * lo;
    final pad = (hi - lo) * 0.14;
    return (lo - pad, hi + pad);
  }

  void _paintFunctionCurve({
    required Canvas canvas,
    required double Function(double) evalFn,
    required double xMin,
    required double xMax,
    required double plotW,
    required double plotH,
    required double Function(double) toX,
    required double Function(double) toY,
    required Color color,
    required double strokeWidth,
  }) {
    if (xMax <= xMin + 1e-6) return;
    final steps = math.max(96, plotW.round());
    final path = Path();
    var hasPrev = false;
    var prevPy = 0.0;
    for (var i = 0; i <= steps; i++) {
      final vx = xMin + (xMax - xMin) * (i / steps);
      final vy = evalFn(vx);
      if (!vy.isFinite) {
        hasPrev = false;
        continue;
      }
      final px = toX(vx);
      final py = toY(vy);
      // Break across steep asymptotes / out-of-range vertical jumps.
      if (py.abs() > plotH * 6) {
        hasPrev = false;
        continue;
      }
      if (!hasPrev || (py - prevPy).abs() > plotH * 0.85) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
      prevPy = py;
      hasPrev = true;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintTangentOverlay(
    Canvas canvas,
    double Function(double) toX,
    double Function(double) toY,
    double axisY,
    double t,
  ) {
    final y0 = spec.evalY(x);
    final slope = spec.evalSlope(x);
    if (!y0.isFinite || !slope.isFinite) return;

    final px = toX(x);
    final py = toY(y0);

    // Tangent line across full x-span
    final leftPt = Offset(toX(spec.xMin), toY(y0 + slope * (spec.xMin - x)));
    final rightPt = Offset(toX(spec.xMax), toY(y0 + slope * (spec.xMax - x)));
    final anchor = Offset(px, py);
    canvas.drawLine(
      Offset.lerp(anchor, leftPt, t)!,
      Offset.lerp(anchor, rightPt, t)!,
      Paint()
        ..color = palette.accent.withValues(alpha: 0.92 * t)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // Rise/run slope triangle
    final span = spec.xMax - spec.xMin;
    final triStep = (x > (spec.xMin + spec.xMax) * 0.5 ? -1.0 : 1.0) * (span * 0.14);
    final pCorner = Offset(toX(x + triStep), toY(y0));
    final pTop = Offset(toX(x + triStep), toY(y0 + slope * triStep));
    if ((pTop.dy - pCorner.dy).abs() >= 5) {
      final tri = Path()
        ..moveTo(anchor.dx, anchor.dy)
        ..lineTo(pCorner.dx, pCorner.dy)
        ..lineTo(pTop.dx, pTop.dy)
        ..close();
      canvas.drawPath(tri, Paint()..color = palette.accent.withValues(alpha: 0.12 * t));
      final dash = Paint()
        ..color = palette.accent.withValues(alpha: 0.55 * t)
        ..strokeWidth = 1.2;
      _drawDashed(canvas, anchor, pCorner, dash);
      _drawDashed(canvas, pCorner, pTop, dash);
    }

    // Optional secant comparison line
    if (showSecant) {
      final x2 = (x + secantH).clamp(spec.xMin, spec.xMax);
      final y2 = spec.evalY(x2);
      final dx = x2 - x;
      if (y2.isFinite && dx.abs() > 0.05) {
        final mSec = (y2 - y0) / dx;
        final sL = Offset(toX(spec.xMin), toY(y0 + mSec * (spec.xMin - x)));
        final sR = Offset(toX(spec.xMax), toY(y0 + mSec * (spec.xMax - x)));
        _drawDashed(
          canvas,
          sL,
          sR,
          Paint()
            ..color = palette.secant.withValues(alpha: t)
            ..strokeWidth = 1.7,
        );
        canvas.drawCircle(Offset(toX(x2), toY(y2)), 4.5 * t, Paint()..color = palette.secant);
      }
    }

    // Highlight discovered goal point when achieved
    if (goalAchieved && spec.goalTargetX != null) {
      final gx = spec.goalTargetX!;
      final gy = spec.evalY(gx);
      if (gy.isFinite) {
        canvas.drawCircle(
          Offset(toX(gx), toY(gy)),
          14.0 * t,
          Paint()
            ..color = palette.success.withValues(alpha: 0.28 * t)
            ..style = PaintingStyle.fill,
        );
      }
    }

    _paintCenterHandle(canvas, toX, toY, axisY, t, goalAchieved ? palette.success : palette.accent);
  }

  void _paintCenterHandle(
    Canvas canvas,
    double Function(double) toX,
    double Function(double) toY,
    double axisY,
    double t,
    Color handleColor,
  ) {
    final y0 = spec.evalY(x);
    if (!y0.isFinite) return;
    final px = toX(x);
    final py = toY(y0);
    _drawDashed(
      canvas,
      Offset(px, axisY),
      Offset(px, py),
      Paint()
        ..color = handleColor.withValues(alpha: 0.42 * t)
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(Offset(px, py), 12.0 * t, Paint()..color = handleColor.withValues(alpha: 0.18 * t));
    canvas.drawCircle(Offset(px, py), 6.2 * t, Paint()..color = palette.plotBg);
    canvas.drawCircle(Offset(px, py), 4.4 * t, Paint()..color = handleColor);
  }

  void _paintRiemannBars(
    Canvas canvas,
    double Function(double) toX,
    double Function(double) toY,
    double axisY,
    double t,
  ) {
    if ((upper - lower).abs() < 1e-6) return;
    final n = divisions.clamp(1, 32);
    final dx = (upper - lower) / n;
    final sampleT = riemannRule.sampleT;
    for (var i = 0; i < n; i++) {
      final xA = lower + i * dx;
      final xB = xA + dx;
      final xSample = xA + sampleT * dx;
      final ySample = spec.evalY(xSample);
      if (!ySample.isFinite) continue;
      final pxL = math.min(toX(xA), toX(xB));
      final pxR = math.max(toX(xA), toX(xB));
      final pyVal = toY(ySample * t);
      final top = math.min(axisY, pyVal);
      final bottom = math.max(axisY, pyVal);
      final rect = Rect.fromLTRB(pxL, top, pxR, bottom);
      final baseColor = ySample >= 0 ? palette.curve : palette.accent;
      canvas.drawRect(rect, Paint()..color = baseColor.withValues(alpha: palette.isDark ? 0.28 : 0.20));
      canvas.drawRect(
        rect,
        Paint()
          ..color = baseColor.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
      if (n <= 18) {
        canvas.drawCircle(Offset(toX(xSample), pyVal), 2.6, Paint()..color = baseColor);
      }
    }
  }

  void _paintIntegralBounds(
    Canvas canvas,
    double Function(double) toX,
    double top,
    double bottom,
    double t,
  ) {
    final p = Paint()
      ..color = palette.accent.withValues(alpha: 0.72 * t)
      ..strokeWidth = 1.4;
    _drawDashed(canvas, Offset(toX(lower), top), Offset(toX(lower), bottom), p);
    _drawDashed(canvas, Offset(toX(upper), top), Offset(toX(upper), bottom), p);
  }

  void _paintTaylorOverlay(
    Canvas canvas,
    double plotW,
    double plotH,
    double padT,
    double Function(double) toX,
    double Function(double) toY,
    double t,
  ) {
    // Draw shaded convergence ribbon where |P_n(x) - f(x)| is modest.
    const bandSteps = 96;
    final ribbon = Path();
    var open = false;
    final upperPts = <Offset>[];
    final lowerPts = <Offset>[];

    void flushBand() {
      if (upperPts.length >= 2) {
        ribbon.moveTo(upperPts.first.dx, upperPts.first.dy);
        for (final pt in upperPts.skip(1)) {
          ribbon.lineTo(pt.dx, pt.dy);
        }
        for (final pt in lowerPts.reversed) {
          ribbon.lineTo(pt.dx, pt.dy);
        }
        ribbon.close();
      }
      upperPts.clear();
      lowerPts.clear();
      open = false;
    }

    for (var i = 0; i <= bandSteps; i++) {
      final vx = spec.xMin + (spec.xMax - spec.xMin) * (i / bandSteps);
      final fv = spec.evalY(vx);
      final tv = spec.evalTaylor(vx, center: x, order: taylorOrder, cachedCoeffs: taylorCoeffs);
      if (!fv.isFinite || !tv.isFinite) {
        if (open) flushBand();
        continue;
      }
      final pyF = toY(fv);
      final pyT = toY(tv);
      if (pyT < padT - plotH * 0.5 || pyT > padT + plotH * 1.5 || (pyF - pyT).abs() > plotH * 0.65) {
        if (open) flushBand();
        continue;
      }
      final px = toX(vx);
      upperPts.add(Offset(px, pyF));
      lowerPts.add(Offset(px, pyT));
      open = true;
    }
    if (open) flushBand();
    canvas.drawPath(ribbon, Paint()..color = palette.secondary.withValues(alpha: 0.13 * t));

    // Draw Taylor polynomial curve P_n(x)
    _paintFunctionCurve(
      canvas: canvas,
      evalFn: (vx) => spec.evalTaylor(vx, center: x, order: taylorOrder, cachedCoeffs: taylorCoeffs),
      xMin: spec.xMin,
      xMax: spec.xMax,
      plotW: plotW,
      plotH: plotH,
      toX: toX,
      toY: toY,
      color: palette.secondary.withValues(alpha: 0.95 * t),
      strokeWidth: 2.2,
    );
  }

  void _paintLegendBadge(Canvas canvas, Offset origin, List<(Color, String)> entries) {
    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(origin.dx, origin.dy, 100, 18),
      const Radius.circular(6),
    );
    canvas.drawRRect(bg, Paint()..color = palette.cardBg.withValues(alpha: 0.88));
    var cursorX = origin.dx + 6;
    for (final (color, text) in entries) {
      canvas.drawLine(
        Offset(cursorX, origin.dy + 9),
        Offset(cursorX + 10, origin.dy + 9),
        Paint()
          ..color = color
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      cursorX += 13;
      _paintText(canvas, text, Offset(cursorX, origin.dy + 2), palette.textPrimary, labelStyle, bold: true);
      cursorX += text.length * 6.4 + 6;
    }
  }

  @override
  bool shouldRepaint(_ExprCalculusPainter old) =>
      old.spec != spec ||
      old.mode != mode ||
      old.x != x ||
      old.lower != lower ||
      old.upper != upper ||
      old.divisions != divisions ||
      old.riemannRule != riemannRule ||
      old.showSecant != showSecant ||
      old.taylorOrder != taylorOrder ||
      old.goalAchieved != goalAchieved ||
      old.drawProgress != drawProgress ||
      old.palette.isDark != palette.isDark;
}

// ── 2. Signal & Wave Interactive Lab Widget ─────────────────────────────────

class SignalWaveLabWidget extends StatefulWidget {
  const SignalWaveLabWidget({
    super.key,
    required this.spec,
    this.onInteractionReport,
    this.drawProgress = 1.0,
  });

  final EduLabSignalWaveSpec spec;

  /// Emits concise Predict-Observe-Explain interaction summaries for tutor feedback.
  final ValueChanged<String>? onInteractionReport;

  /// Progressive first-reveal drawing progress (`0.0..1.0`).
  final double drawProgress;

  @override
  State<SignalWaveLabWidget> createState() => _SignalWaveLabWidgetState();
}

class _SignalWaveLabWidgetState extends State<SignalWaveLabWidget> with SingleTickerProviderStateMixin {
  late EduSignalWaveMode _mode;
  late EduFourierWaveform _waveform;
  late int _harmonics;
  late double _fSignal;
  late double _fSample;
  late EduPulseShape _kernelB;
  late double _tau;
  bool _wasAliased = false;

  late final AnimationController _convAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..addListener(_onConvTick);

  @override
  void initState() {
    super.initState();
    _initFromSpec();
  }

  @override
  void didUpdateWidget(covariant SignalWaveLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.mode != widget.spec.mode ||
        oldWidget.spec.waveform != widget.spec.waveform ||
        oldWidget.spec.harmonics != widget.spec.harmonics ||
        oldWidget.spec.signalFreq != widget.spec.signalFreq ||
        oldWidget.spec.sampleRate != widget.spec.sampleRate ||
        oldWidget.spec.kernelB != widget.spec.kernelB ||
        oldWidget.spec.initialShift != widget.spec.initialShift) {
      _convAnim.stop();
      _initFromSpec();
    }
  }

  void _initFromSpec() {
    _mode = widget.spec.mode;
    _waveform = widget.spec.waveform;
    _harmonics = widget.spec.harmonics.clamp(1, 15);
    _fSignal = widget.spec.signalFreq.clamp(0.5, 8.0);
    _fSample = widget.spec.sampleRate.clamp(1.0, 20.0);
    _kernelB = widget.spec.kernelB;
    _tau = widget.spec.initialShift.clamp(-4.0, 4.0);
    _wasAliased = widget.spec.isAliased(fSignal: _fSignal, fSample: _fSample);
  }

  @override
  void dispose() {
    _convAnim.dispose();
    super.dispose();
  }

  void _onConvTick() {
    final next = -3.6 + _convAnim.value * 7.2;
    final snapped = (next * 20).roundToDouble() / 20;
    if ((snapped - _tau).abs() >= 0.02) {
      setState(() => _tau = snapped.clamp(-4.0, 4.0));
    }
  }

  void _toggleConvAnim() {
    EduBoardGestureLock.edited(context);
    Feel.tick();
    if (_convAnim.isAnimating) {
      _convAnim.stop();
      setState(() {});
    } else {
      _convAnim
        ..value = 0
        ..forward();
      setState(() {});
    }
  }

  void _checkNyquistTransition() {
    final nowAliased = widget.spec.isAliased(fSignal: _fSignal, fSample: _fSample);
    if (nowAliased != _wasAliased) {
      _wasAliased = nowAliased;
      Feel.tick();
      final fAlias = widget.spec.aliasedFrequency(fSignal: _fSignal, fSample: _fSample);
      widget.onInteractionReport?.call(
        nowAliased
            ? '奈奎斯特预警：f_s=${_fmt(_fSample)}Hz < 2f_m=${_fmt(2 * _fSignal)}Hz，发生频率混叠（假波 ${_fmt(fAlias)}Hz）'
            : '奈奎斯特达成：f_s=${_fmt(_fSample)}Hz ≥ 2f_m=${_fmt(2 * _fSignal)}Hz，已消除混叠！',
      );
    }
  }

  void _reportCurrentState() {
    final cb = widget.onInteractionReport;
    if (cb == null) return;
    switch (_mode) {
      case EduSignalWaveMode.fourier:
        final rms = widget.spec.fourierRmsError(n: _harmonics, form: _waveform);
        cb(
          '傅里叶合成观察：${_waveform.label}前 $_harmonics 项谐波合成，'
          '最高次谐波=${widget.spec.maxHarmonicOrder(n: _harmonics, form: _waveform)}，'
          'RMS误差=${_fmt(rms, digits: 3)}',
        );
      case EduSignalWaveMode.sampling:
        final aliased = widget.spec.isAliased(fSignal: _fSignal, fSample: _fSample);
        final fAlias = widget.spec.aliasedFrequency(fSignal: _fSignal, fSample: _fSample);
        cb(
          '采样观察：f_m=${_fmt(_fSignal)}Hz，f_s=${_fmt(_fSample)}Hz，'
          '${aliased ? '发生混叠(假波 ${_fmt(fAlias)}Hz)' : '满足奈奎斯特无混叠'}',
        );
      case EduSignalWaveMode.convolution:
        final area = widget.spec.convolutionAt(_tau, shapeB: _kernelB);
        cb(
          '滑动卷积观察：τ=${_fmt(_tau)}，重叠积分 (f*g)(τ)=${_fmt(area, digits: 3)}',
        );
    }
  }

  bool get _isDirty =>
      _mode != widget.spec.mode ||
      _waveform != widget.spec.waveform ||
      _harmonics != widget.spec.harmonics ||
      (_fSignal - widget.spec.signalFreq).abs() > 0.05 ||
      (_fSample - widget.spec.sampleRate).abs() > 0.05 ||
      _kernelB != widget.spec.kernelB ||
      (_tau - widget.spec.initialShift).abs() > 0.05;

  void _reset() {
    Feel.tick();
    _convAnim.stop();
    EduBoardGestureLock.edited(context);
    setState(_initFromSpec);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _CalcLabPalette.of(context);
    final dp = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.drawProgress.clamp(0.0, 1.0);

    final isAliased = widget.spec.isAliased(fSignal: _fSignal, fSample: _fSample);
    final fAlias = widget.spec.aliasedFrequency(fSignal: _fSignal, fSample: _fSample);
    final convVal = _mode == EduSignalWaveMode.convolution
        ? widget.spec.convolutionAt(_tau, shapeB: _kernelB)
        : 0.0;

    return EduBoardInteractiveZone(
      child: _CalcLabFrame(
        palette: pal,
        title: widget.spec.label ?? '信号与波动实验 · ${_mode.label}',
        onReset: _isDirty ? _reset : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Mode switch chips + contextual sub-controls
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final m in EduSignalWaveMode.values)
                  _LabChip(
                    key: ValueKey('wave-mode-${m.name}'),
                    palette: pal,
                    label: m.label,
                    selected: _mode == m,
                    onTap: () {
                      if (_mode == m) return;
                      EduBoardGestureLock.edited(context);
                      Feel.tick();
                      _convAnim.stop();
                      setState(() => _mode = m);
                      _reportCurrentState();
                    },
                  ),
                if (_mode == EduSignalWaveMode.fourier)
                  _SegmentedPills<EduFourierWaveform>(
                    palette: pal,
                    values: EduFourierWaveform.values,
                    selected: _waveform,
                    labelOf: (w) => w.label,
                    keyOf: (w) => ValueKey('wave-form-${w.name}'),
                    onChanged: (w) {
                      if (_waveform == w) return;
                      EduBoardGestureLock.edited(context);
                      Feel.tick();
                      setState(() => _waveform = w);
                      _reportCurrentState();
                    },
                  ),
                if (_mode == EduSignalWaveMode.convolution) ...[
                  _SegmentedPills<EduPulseShape>(
                    palette: pal,
                    values: EduPulseShape.values,
                    selected: _kernelB,
                    labelOf: (s) => s.label,
                    keyOf: (s) => ValueKey('wave-kernel-${s.name}'),
                    onChanged: (s) {
                      if (_kernelB == s) return;
                      EduBoardGestureLock.edited(context);
                      Feel.tick();
                      setState(() => _kernelB = s);
                      _reportCurrentState();
                    },
                  ),
                  _LabChip(
                    key: const ValueKey('wave-conv-play'),
                    palette: pal,
                    label: _convAnim.isAnimating ? '停' : '滑动',
                    icon: _convAnim.isAnimating ? AppIcons.stop : AppIcons.play,
                    selected: _convAnim.isAnimating,
                    onTap: _toggleConvAnim,
                  ),
                ],
              ],
            ),
            // Nyquist real-time warning/status banner in sampling mode
            if (_mode == EduSignalWaveMode.sampling) ...[
              const SizedBox(height: 8),
              _NyquistStatusBanner(
                key: const ValueKey('wave-nyquist-badge'),
                palette: pal,
                isAliased: isAliased,
                fSignal: _fSignal,
                fSample: _fSample,
                fAlias: fAlias,
              ),
            ] else if (widget.spec.goalPrompt != null) ...[
              const SizedBox(height: 8),
              _DiscoveryGoalBanner(
                palette: pal,
                achieved: false,
                prompt: widget.spec.goalPrompt!,
                successLabel: '✓ 完成观察',
              ),
            ],
            const SizedBox(height: 8),
            // Interactive wave viewport
            LayoutBuilder(
              builder: (context, constraints) {
                final height = _mode == EduSignalWaveMode.convolution ? 204.0 : 186.0;
                final width = math.max(120.0, constraints.maxWidth);
                const padL = 28.0;
                const padR = 14.0;
                final plotW = math.max(10.0, width - padL - padR);

                void handleConvDrag(Offset localPos) {
                  if (_mode != EduSignalWaveMode.convolution) return;
                  _convAnim.stop();
                  final frac = ((localPos.dx - padL) / plotW).clamp(0.0, 1.0);
                  final raw = -4.0 + frac * 8.0;
                  final snapped = (raw * 20).roundToDouble() / 20;
                  if ((snapped - _tau).abs() >= 0.01) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _tau = snapped.clamp(-4.0, 4.0));
                  }
                }

                return GestureDetector(
                  key: const ValueKey('wave-viewport'),
                  supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: _mode == EduSignalWaveMode.convolution ? (d) => handleConvDrag(d.localPosition) : null,
                  onHorizontalDragStart:
                      _mode == EduSignalWaveMode.convolution ? (d) => handleConvDrag(d.localPosition) : null,
                  onHorizontalDragUpdate:
                      _mode == EduSignalWaveMode.convolution ? (d) => handleConvDrag(d.localPosition) : null,
                  onHorizontalDragEnd: _mode == EduSignalWaveMode.convolution ? (_) => _reportCurrentState() : null,
                  child: SizedBox(
                    height: height,
                    width: width,
                    child: CustomPaint(
                      painter: _SignalWavePainter(
                        spec: widget.spec,
                        mode: _mode,
                        waveform: _waveform,
                        harmonics: _harmonics,
                        fSignal: _fSignal,
                        fSample: _fSample,
                        isAliased: isAliased,
                        kernelB: _kernelB,
                        tau: _tau,
                        drawProgress: dp,
                        palette: pal,
                        labelStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            // Mode-specific sliders
            if (_mode == EduSignalWaveMode.fourier)
              _LabeledSliderRow(
                label: '谐波数 N = $_harmonics',
                sliderKey: const ValueKey('wave-harmonics-slider'),
                value: _harmonics.toDouble(),
                min: 1,
                max: 15,
                divisions: 14,
                onChanged: (v) {
                  final next = v.round().clamp(1, 15);
                  if (next != _harmonics) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _harmonics = next);
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
            if (_mode == EduSignalWaveMode.sampling) ...[
              _LabeledSliderRow(
                label: '采样率 f_s = ${_fmt(_fSample, digits: 1)} Hz',
                sliderKey: const ValueKey('wave-fsample-slider'),
                value: _fSample.clamp(1.0, 20.0),
                min: 1.0,
                max: 20.0,
                divisions: 38,
                onChanged: (v) {
                  final snapped = (v * 2).roundToDouble() / 2;
                  if (snapped != _fSample) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _fSample = snapped.clamp(1.0, 20.0));
                    _checkNyquistTransition();
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
              _LabeledSliderRow(
                label: '信号频 f_m = ${_fmt(_fSignal, digits: 1)} Hz',
                sliderKey: const ValueKey('wave-fsignal-slider'),
                value: _fSignal.clamp(0.5, 8.0),
                min: 0.5,
                max: 8.0,
                divisions: 15,
                onChanged: (v) {
                  final snapped = (v * 2).roundToDouble() / 2;
                  if (snapped != _fSignal) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _fSignal = snapped.clamp(0.5, 8.0));
                    _checkNyquistTransition();
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
            ],
            if (_mode == EduSignalWaveMode.convolution)
              _LabeledSliderRow(
                label: '偏移 τ = ${_fmt(_tau)}',
                sliderKey: const ValueKey('wave-tau-slider'),
                value: _tau.clamp(-4.0, 4.0),
                min: -4.0,
                max: 4.0,
                divisions: 80,
                onChanged: (v) {
                  _convAnim.stop();
                  final snapped = (v * 10).roundToDouble() / 10;
                  if ((snapped - _tau).abs() >= 0.01) {
                    EduBoardGestureLock.edited(context);
                    setState(() => _tau = snapped.clamp(-4.0, 4.0));
                  }
                },
                onChangeEnd: (_) => _reportCurrentState(),
              ),
            const SizedBox(height: 2),
            // Live readout bar
            _LabReadoutBar(
              palette: pal,
              items: _buildReadoutItems(pal, isAliased, fAlias, convVal),
              singleRow: _mode == EduSignalWaveMode.fourier,
            ),
          ],
        ),
      ),
    );
  }

  List<(String, String, Color?)> _buildReadoutItems(
    _CalcLabPalette pal,
    bool isAliased,
    double fAlias,
    double convVal,
  ) {
    switch (_mode) {
      case EduSignalWaveMode.fourier:
        final rms = widget.spec.fourierRmsError(n: _harmonics, form: _waveform);
        final maxOrder = widget.spec.maxHarmonicOrder(n: _harmonics, form: _waveform);
        return [
          ('波形', _waveform.label, null),
          ('项数 N', '$_harmonics', null),
          ('最高谐波', '$maxOrderω', null),
          ('RMS误差', rms.toStringAsFixed(3), null),
        ];
      case EduSignalWaveMode.sampling:
        return [
          ('信号 f_m', '${_fmt(_fSignal, digits: 1)} Hz', null),
          ('采样 f_s', '${_fmt(_fSample, digits: 1)} Hz', null),
          ('奈奎斯特 2f_m', '${_fmt(2 * _fSignal, digits: 1)} Hz', null),
          (
            isAliased ? '混叠假频' : '重构频率',
            '${_fmt(fAlias, digits: 2)} Hz',
            isAliased ? pal.danger : pal.success,
          ),
        ];
      case EduSignalWaveMode.convolution:
        final peak = _estimateConvPeak();
        return [
          ('滑动 τ', _fmt(_tau), null),
          ('重叠面积 (f*g)(τ)', _fmt(convVal, digits: 3), pal.overlap),
          ('峰值', _fmt(peak, digits: 3), null),
        ];
    }
  }

  double _estimateConvPeak() {
    var best = 0.0;
    for (var i = 0; i <= 40; i++) {
      final t = -4.0 + i * 0.2;
      best = math.max(best, widget.spec.convolutionAt(t, shapeB: _kernelB));
    }
    return best;
  }
}

class _SignalWavePainter extends CustomPainter {
  _SignalWavePainter({
    required this.spec,
    required this.mode,
    required this.waveform,
    required this.harmonics,
    required this.fSignal,
    required this.fSample,
    required this.isAliased,
    required this.kernelB,
    required this.tau,
    required this.drawProgress,
    required this.palette,
    required this.labelStyle,
  });

  final EduLabSignalWaveSpec spec;
  final EduSignalWaveMode mode;
  final EduFourierWaveform waveform;
  final int harmonics;
  final double fSignal;
  final double fSample;
  final bool isAliased;
  final EduPulseShape kernelB;
  final double tau;
  final double drawProgress;
  final _CalcLabPalette palette;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    switch (mode) {
      case EduSignalWaveMode.fourier:
        _paintFourier(canvas, size);
      case EduSignalWaveMode.sampling:
        _paintSampling(canvas, size);
      case EduSignalWaveMode.convolution:
        _paintConvolution(canvas, size);
    }
  }

  void _paintFourier(Canvas canvas, Size size) {
    const padL = 28.0;
    const padR = 14.0;
    const padT = 14.0;
    const padB = 22.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final plotH = math.max(10.0, size.height - padT - padB);
    final rect = Rect.fromLTWH(padL, padT, plotW, plotH);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));

    canvas.drawRRect(rrect, Paint()..color = palette.plotBg);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    double toX(double t) => padL + ((t + math.pi) / (2 * math.pi)) * plotW;
    double toY(double y) => padT + (1.0 - (y + 1.45) / 2.9) * plotH;

    final midY = toY(0);
    final midX = toX(0);
    final axisPaint = Paint()
      ..color = palette.axis
      ..strokeWidth = 1.1;
    canvas.drawLine(Offset(padL, midY), Offset(padL + plotW, midY), axisPaint);
    canvas.drawLine(Offset(midX, padT), Offset(midX, padT + plotH), axisPaint);

    // Subtle y = ±1 guides
    final guidePaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 0.8;
    _drawDashed(canvas, Offset(padL, toY(1)), Offset(padL + plotW, toY(1)), guidePaint);
    _drawDashed(canvas, Offset(padL, toY(-1)), Offset(padL + plotW, toY(-1)), guidePaint);

    canvas.save();
    canvas.clipRRect(rrect);

    final steps = math.max(120, plotW.round());
    final maxStep = (steps * drawProgress.clamp(0.05, 1.0)).round();

    // Ideal waveform (faint dashed outline)
    final idealPath = Path();
    for (var i = 0; i <= maxStep; i++) {
      final t = -math.pi + (2 * math.pi) * (i / steps);
      final pt = Offset(toX(t), toY(spec.idealWaveform(t, form: waveform)));
      if (i == 0) {
        idealPath.moveTo(pt.dx, pt.dy);
      } else {
        idealPath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      idealPath,
      Paint()
        ..color = palette.axis.withValues(alpha: 0.48)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );

    // Synthesized Fourier partial sum S_N(t)
    final synthPath = Path();
    for (var i = 0; i <= maxStep; i++) {
      final t = -math.pi + (2 * math.pi) * (i / steps);
      final pt = Offset(toX(t), toY(spec.fourierSum(t, n: harmonics, form: waveform)));
      if (i == 0) {
        synthPath.moveTo(pt.dx, pt.dy);
      } else {
        synthPath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      synthPath,
      Paint()
        ..color = palette.curve
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.restore();

    _paintText(canvas, '−π', Offset(padL, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, '0', Offset(midX - 3, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, 'π', Offset(padL + plotW - 10, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, '1', Offset(12, toY(1) - 6), palette.axis, labelStyle);
    _paintText(canvas, '−1', Offset(6, toY(-1) - 6), palette.axis, labelStyle);
  }

  void _paintSampling(Canvas canvas, Size size) {
    const padL = 28.0;
    const padR = 14.0;
    const padT = 14.0;
    const padB = 22.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final plotH = math.max(10.0, size.height - padT - padB);
    final rect = Rect.fromLTWH(padL, padT, plotW, plotH);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));

    canvas.drawRRect(rrect, Paint()..color = palette.plotBg);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = isAliased ? palette.danger.withValues(alpha: 0.78) : palette.success.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isAliased ? 1.5 : 1.1,
    );

    double toX(double t) => padL + t.clamp(0.0, 1.0) * plotW;
    double toY(double y) => padT + (1.0 - (y + 1.32) / 2.64) * plotH;

    final midY = toY(0);
    canvas.drawLine(
      Offset(padL, midY),
      Offset(padL + plotW, midY),
      Paint()
        ..color = palette.axis
        ..strokeWidth = 1.1,
    );

    canvas.save();
    canvas.clipRRect(rrect);

    final steps = math.max(180, (plotW * 1.2).round());
    final maxStep = (steps * drawProgress.clamp(0.05, 1.0)).round();

    // True continuous signal cos(2*pi*f_m*t)
    final truePath = Path();
    for (var i = 0; i <= maxStep; i++) {
      final t = i / steps;
      final pt = Offset(toX(t), toY(spec.evalSignal(t, fSignal: fSignal)));
      if (i == 0) {
        truePath.moveTo(pt.dx, pt.dy);
      } else {
        truePath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      truePath,
      Paint()
        ..color = palette.curve.withValues(alpha: isAliased ? 0.52 : 0.95)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isAliased ? 1.8 : 2.3,
    );

    // Real-time RED aliasing ghost wave when f_s < 2 f_m
    if (isAliased) {
      final ghostPath = Path();
      for (var i = 0; i <= maxStep; i++) {
        final t = i / steps;
        final pt = Offset(toX(t), toY(spec.evalAliasedSignal(t, fSignal: fSignal, fSample: fSample)));
        if (i == 0) {
          ghostPath.moveTo(pt.dx, pt.dy);
        } else {
          ghostPath.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(
        ghostPath,
        Paint()
          ..color = palette.danger
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round,
      );
    }

    // Discrete sample stems + dots at t_k = k / f_s
    final sampleColor = isAliased ? palette.danger : palette.success;
    final stemPaint = Paint()
      ..color = sampleColor.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;
    for (final tk in spec.sampleTimes(fSample: fSample, duration: 1.0)) {
      if (tk > drawProgress + 1e-6) break;
      final px = toX(tk);
      final py = toY(spec.evalSignal(tk, fSignal: fSignal));
      canvas.drawLine(Offset(px, midY), Offset(px, py), stemPaint);
      canvas.drawCircle(Offset(px, py), 5.0, Paint()..color = palette.plotBg);
      canvas.drawCircle(Offset(px, py), 3.6, Paint()..color = sampleColor);
    }

    canvas.restore();

    _paintText(canvas, '0s', Offset(padL, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, '0.5s', Offset(padL + plotW * 0.5 - 12, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, '1.0s', Offset(padL + plotW - 22, size.height - 16), palette.axis, labelStyle);
    _paintText(canvas, '1', Offset(12, toY(1) - 6), palette.axis, labelStyle);
    _paintText(canvas, '−1', Offset(6, toY(-1) - 6), palette.axis, labelStyle);
  }

  void _paintConvolution(Canvas canvas, Size size) {
    const padL = 28.0;
    const padR = 14.0;
    const padT = 10.0;
    const padB = 20.0;
    const gap = 10.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final availH = math.max(40.0, size.height - padT - padB - gap);
    final topH = availH * 0.50;
    final botH = availH - topH;

    final topRect = Rect.fromLTWH(padL, padT, plotW, topH);
    final botRect = Rect.fromLTWH(padL, padT + topH + gap, plotW, botH);
    final topRRect = RRect.fromRectAndRadius(topRect, const Radius.circular(7));
    final botRRect = RRect.fromRectAndRadius(botRect, const Radius.circular(7));

    for (final rr in [topRRect, botRRect]) {
      canvas.drawRRect(rr, Paint()..color = palette.plotBg);
      canvas.drawRRect(
        rr,
        Paint()
          ..color = palette.border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    const uMin = -4.0;
    const uMax = 4.0;
    double toX(double u) => padL + ((u - uMin) / (uMax - uMin)) * plotW;

    // ── Top panel: fixed f(u), sliding g(τ - u), and shaded overlap product ──
    double toTopY(double y) => topRect.bottom - 6 - (y.clamp(0.0, 1.25) / 1.25) * (topH - 14);
    final topBaseY = toTopY(0);

    canvas.save();
    canvas.clipRRect(topRRect);
    canvas.drawLine(
      Offset(padL, topBaseY),
      Offset(padL + plotW, topBaseY),
      Paint()
        ..color = palette.axis
        ..strokeWidth = 1.0,
    );

    const steps = 160;
    final pathA = Path();
    final pathB = Path();
    final overlapFill = Path();
    var inOverlap = false;

    for (var i = 0; i <= steps; i++) {
      final u = uMin + (uMax - uMin) * (i / steps);
      final px = toX(u);
      final va = spec.evalKernelA(u);
      final vb = spec.evalShiftedKernelB(u, tau, shapeB: kernelB);
      final prod = va * vb;

      final pyA = toTopY(va);
      final pyB = toTopY(vb);
      if (i == 0) {
        pathA.moveTo(px, pyA);
        pathB.moveTo(px, pyB);
      } else {
        pathA.lineTo(px, pyA);
        pathB.lineTo(px, pyB);
      }

      if (prod > 1e-4) {
        if (!inOverlap) {
          overlapFill.moveTo(px, topBaseY);
          inOverlap = true;
        }
        overlapFill.lineTo(px, toTopY(prod));
      } else if (inOverlap) {
        overlapFill.lineTo(px, topBaseY);
        overlapFill.close();
        inOverlap = false;
      }
    }
    if (inOverlap) {
      overlapFill.lineTo(toX(uMax), topBaseY);
      overlapFill.close();
    }

    // Overlap shade
    canvas.drawPath(overlapFill, Paint()..color = palette.overlap.withValues(alpha: 0.42));

    // Pulse f(u)
    canvas.drawPath(
      pathA,
      Paint()
        ..color = palette.curve
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    // Sliding pulse g(τ - u)
    canvas.drawPath(
      pathB,
      Paint()
        ..color = palette.secondary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Current shift marker u = τ
    _drawDashed(
      canvas,
      Offset(toX(tau), topRect.top),
      Offset(toX(tau), topRect.bottom),
      Paint()
        ..color = palette.overlap.withValues(alpha: 0.8)
        ..strokeWidth = 1.2,
    );
    canvas.restore();

    // ── Bottom panel: traced convolution output (f * g)(t) ──────────────────
    const convSteps = 120;
    final convVals = List<double>.filled(convSteps + 1, 0.0);
    var maxConv = 0.5;
    for (var i = 0; i <= convSteps; i++) {
      final t = uMin + (uMax - uMin) * (i / convSteps);
      final v = spec.convolutionAt(t, shapeB: kernelB);
      convVals[i] = v;
      if (v > maxConv) maxConv = v;
    }
    final yCap = maxConv * 1.18;
    double toBotY(double y) => botRect.bottom - 6 - (y.clamp(0.0, yCap) / yCap) * (botH - 14);
    final botBaseY = toBotY(0);

    canvas.save();
    canvas.clipRRect(botRRect);
    canvas.drawLine(
      Offset(padL, botBaseY),
      Offset(padL + plotW, botBaseY),
      Paint()
        ..color = palette.axis
        ..strokeWidth = 1.0,
    );

    // Full preview output curve (faint) + traced filled curve up to current τ
    final fullOut = Path();
    final tracedFill = Path()..moveTo(toX(uMin), botBaseY);
    final tracedLine = Path();
    var tracedStarted = false;

    for (var i = 0; i <= convSteps; i++) {
      final t = uMin + (uMax - uMin) * (i / convSteps);
      final px = toX(t);
      final py = toBotY(convVals[i]);
      if (i == 0) {
        fullOut.moveTo(px, py);
      } else {
        fullOut.lineTo(px, py);
      }
      if (t <= tau + 1e-6) {
        if (!tracedStarted) {
          tracedLine.moveTo(px, py);
          tracedStarted = true;
        } else {
          tracedLine.lineTo(px, py);
        }
        tracedFill.lineTo(px, py);
      }
    }
    final curVal = spec.convolutionAt(tau, shapeB: kernelB);
    final curX = toX(tau);
    final curY = toBotY(curVal);
    if (tracedStarted) {
      tracedLine.lineTo(curX, curY);
      tracedFill
        ..lineTo(curX, curY)
        ..lineTo(curX, botBaseY)
        ..close();
      canvas.drawPath(tracedFill, Paint()..color = palette.overlap.withValues(alpha: 0.22));
    }

    canvas.drawPath(
      fullOut,
      Paint()
        ..color = palette.axis.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );
    if (tracedStarted) {
      canvas.drawPath(
        tracedLine,
        Paint()
          ..color = palette.overlap
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.3
          ..strokeCap = StrokeCap.round,
      );
    }

    // Current output dot
    canvas.drawCircle(Offset(curX, curY), 9.0, Paint()..color = palette.overlap.withValues(alpha: 0.22));
    canvas.drawCircle(Offset(curX, curY), 5.2, Paint()..color = palette.plotBg);
    canvas.drawCircle(Offset(curX, curY), 3.8, Paint()..color = palette.overlap);

    canvas.restore();

    // Panel labels & axis ticks
    _paintText(canvas, 'f,g', Offset(4, topRect.top + 4), palette.axis, labelStyle);
    _paintText(canvas, 'f*g', Offset(2, botRect.top + 4), palette.overlap, labelStyle, bold: true);
    _paintText(canvas, '−4', Offset(padL, size.height - 15), palette.axis, labelStyle);
    _paintText(canvas, '0', Offset(toX(0) - 3, size.height - 15), palette.axis, labelStyle);
    _paintText(canvas, '4', Offset(padL + plotW - 10, size.height - 15), palette.axis, labelStyle);
  }

  @override
  bool shouldRepaint(_SignalWavePainter old) =>
      old.spec != spec ||
      old.mode != mode ||
      old.waveform != waveform ||
      old.harmonics != harmonics ||
      old.fSignal != fSignal ||
      old.fSample != fSample ||
      old.isAliased != isAliased ||
      old.kernelB != kernelB ||
      old.tau != tau ||
      old.drawProgress != drawProgress ||
      old.palette.isDark != palette.isDark;
}

// ── Shared Compact Chrome Widgets ───────────────────────────────────────────

class _CalcLabFrame extends StatelessWidget {
  const _CalcLabFrame({
    required this.palette,
    required this.title,
    required this.child,
    this.onReset,
  });

  final _CalcLabPalette palette;
  final String title;
  final Widget child;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: palette.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(AppIcons.configure, size: 14, color: palette.curve),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Visibility(
                visible: onReset != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: ExcludeSemantics(
                  excluding: onReset == null,
                  child: IgnorePointer(
                    ignoring: onReset == null,
                    child: TextButton(
                      key: onReset != null ? const ValueKey('lab-reset-btn') : null,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        minimumSize: const Size(0, 26),
                      ),
                      onPressed: onReset,
                      child: const Text('复位'),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}

class _LabChip extends StatelessWidget {
  const _LabChip({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.accentColor,
  });

  final _CalcLabPalette palette;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = accentColor ?? palette.curve;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? active.withValues(alpha: palette.isDark ? 0.24 : 0.14) : palette.chipBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? active.withValues(alpha: 0.65) : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: selected ? active : palette.textMuted),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected ? active : palette.textMuted,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedPills<T> extends StatelessWidget {
  const _SegmentedPills({
    required this.palette,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.keyOf,
    required this.onChanged,
  });

  final _CalcLabPalette palette;
  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final Key Function(T) keyOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in values)
            InkWell(
              key: keyOf(item),
              onTap: () => onChanged(item),
              borderRadius: BorderRadius.circular(7),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: item == selected
                    ? BoxDecoration(
                        color: palette.curve.withValues(alpha: palette.isDark ? 0.25 : 0.16),
                        borderRadius: BorderRadius.circular(7),
                      )
                    : null,
                child: Text(
                  labelOf(item),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: item == selected ? palette.curve : palette.textMuted,
                    fontWeight: item == selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DiscoveryGoalBanner extends StatelessWidget {
  const _DiscoveryGoalBanner({
    super.key,
    required this.palette,
    required this.achieved,
    required this.prompt,
    required this.successLabel,
  });

  final _CalcLabPalette palette;
  final bool achieved;
  final String prompt;
  final String successLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = achieved ? palette.success : palette.info;
    final bg = achieved ? palette.successBg : palette.infoBg;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: fg.withValues(alpha: achieved ? 0.65 : 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(achieved ? AppIcons.success : AppIcons.goal, size: 14, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              achieved ? '$successLabel · $prompt' : '探索目标：$prompt',
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: achieved ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NyquistStatusBanner extends StatelessWidget {
  const _NyquistStatusBanner({
    super.key,
    required this.palette,
    required this.isAliased,
    required this.fSignal,
    required this.fSample,
    required this.fAlias,
  });

  final _CalcLabPalette palette;
  final bool isAliased;
  final double fSignal;
  final double fSample;
  final double fAlias;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = isAliased ? palette.danger : palette.success;
    final bg = isAliased ? palette.dangerBg : palette.successBg;
    final message = isAliased
        ? '混叠预警：f_s (${_fmt(fSample, digits: 1)}Hz) < 2f_m (${_fmt(2 * fSignal, digits: 1)}Hz) · 假波 ${_fmt(fAlias, digits: 2)}Hz'
        : '✓ 满足奈奎斯特条件：f_s (${_fmt(fSample, digits: 1)}Hz) ≥ 2f_m (${_fmt(2 * fSignal, digits: 1)}Hz)';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: fg.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Icon(isAliased ? AppIcons.warning : AppIcons.success, size: 14, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: AppType.tabular(
                (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LabeledSliderRow extends StatelessWidget {
  const _LabeledSliderRow({
    required this.label,
    required this.sliderKey,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.onChangeEnd,
  });

  final String label;
  final Key sliderKey;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 72, maxWidth: 132),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)),
          ),
        ),
        Expanded(
          child: StylusSlider(
            child: Slider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
      ],
    );
  }
}

class _LabReadoutBar extends StatelessWidget {
  const _LabReadoutBar({
    required this.palette,
    required this.items,
    this.singleRow = false,
  });

  final _CalcLabPalette palette;
  final List<(String, String, Color?)> items;
  final bool singleRow;

  // Match the widest value at the current text scale so changing N does
  // not resize the entire FittedBox. The numeric values use tabular digits.
  static String? _widestFourierValue(String key) => switch (key) {
    '波形' => '三角波',
    '项数 N' => '15',
    '最高谐波' => '29ω',
    'RMS误差' => '0.000',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11);
    Widget chipText(String label, String value, Color? color) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$label ', style: baseStyle.copyWith(color: palette.textMuted)),
          TextSpan(
            text: value,
            style: AppType.tabular(baseStyle.copyWith(fontWeight: FontWeight.w600, color: color ?? palette.textPrimary)),
          ),
        ],
      ),
      maxLines: singleRow ? 1 : null,
      softWrap: !singleRow,
    );

    final chips = [
      for (final (k, v, valueColor) in items)
        Container(
          key: ValueKey('lab-readout-$k'),
          padding: EdgeInsets.symmetric(horizontal: singleRow ? 6 : 8, vertical: 4),
          decoration: BoxDecoration(
            color: palette.chipBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: singleRow
              ? Stack(
                  children: [
                    if (_widestFourierValue(k) case final sample?)
                      ExcludeSemantics(child: Opacity(opacity: 0, child: chipText(k, sample, valueColor))),
                    chipText(k, v, valueColor),
                  ],
                )
              : chipText(k, v, valueColor),
        ),
    ];

    if (singleRow) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < chips.length; i++) ...[
                if (i > 0) const SizedBox(width: 5),
                chips[i],
              ],
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: chips,
    );
  }
}

// ── Canvas Drawing & Formatting Utilities ───────────────────────────────────

void _drawDashed(Canvas canvas, Offset a, Offset b, Paint paint) {
  final d = b - a;
  final len = d.distance;
  if (len < 1) return;
  final dir = d / len;
  for (var s = 0.0; s < len; s += 8) {
    canvas.drawLine(a + dir * s, a + dir * math.min(len, s + 4.5), paint);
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
  if ((v - v.roundToDouble()).abs() < 1e-6) return v.round().toString();
  final fixed = v.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

String _fmtSafe(double v, {int digits = 2}) => v.isFinite ? _fmt(v, digits: digits) : '—';
