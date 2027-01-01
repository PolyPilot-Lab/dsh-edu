// Native Flutter interactive/movable lab components for the DSH-EDU infinite whiteboard:
// - TangentLabWidget: drag tangent point, live slope rise/run triangle & optional secant comparison
// - IntegralLabWidget: Left/Mid/Right Riemann sums, partition slider n (1..32), & convergence sweep animation
// - VectorPlaneLabWidget: drag vector tips on 0.5 grid, linear combos, ghost unit square & animated 2x2 matrix transform
//
// Interactive hit areas call [EduBoardGestureLock.of(context)] so dragging a handle or
// slider never fights the surrounding 2D canvas pan gesture.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_board_model.dart';
import '../../feel/feel.dart';
import '../common/stylus_slider.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'labs/edu_lab_calculus.dart';
import 'labs/edu_lab_geometry.dart' show EduStemV3LabView;
import 'labs/edu_lab_humanities.dart';
import 'labs/edu_lab_prob_matrix.dart';

/// Inherited hook provided by [EduBoardCanvas] so embedded movable widgets
/// (sliders, vector handles, dsh-ui controls) temporarily pause canvas panning.
class EduBoardGestureLock extends InheritedWidget {
  const EduBoardGestureLock({
    super.key,
    required this.onLockChanged,
    required super.child,
  });

  final ValueChanged<bool> onLockChanged;

  static ValueChanged<bool>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>()?.onLockChanged;

  @override
  bool updateShouldNotify(EduBoardGestureLock old) => old.onLockChanged != onLockChanged;
}

/// Wraps an interactive widget so touching it pauses single-finger canvas pan.
class EduBoardInteractiveZone extends StatefulWidget {
  const EduBoardInteractiveZone({super.key, required this.child});

  final Widget child;

  @override
  State<EduBoardInteractiveZone> createState() => _EduBoardInteractiveZoneState();
}

class _EduBoardInteractiveZoneState extends State<EduBoardInteractiveZone> {
  final _pointers = <int>{};
  ValueChanged<bool>? _lock;

  void _sync() => _lock?.call(_pointers.isNotEmpty);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lock = EduBoardGestureLock.maybeOf(context);
  }

  @override
  void dispose() {
    if (_pointers.isNotEmpty) {
      _pointers.clear();
      _lock?.call(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) {
      _pointers.add(e.pointer);
      _sync();
    },
    onPointerUp: (e) {
      _pointers.remove(e.pointer);
      _sync();
    },
    onPointerCancel: (e) {
      _pointers.remove(e.pointer);
      _sync();
    },
    child: widget.child,
  );
}

/// Dispatches [EduLabSpec] to its native interactive widget.
class EduLabView extends StatelessWidget {
  const EduLabView({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
    this.suppressLabPredictGate = false,
    this.predictResponse,
    this.onPredictUnlockedChanged,
  });

  final EduLabSpec spec;

  /// Progressive first-reveal drawing progress (`0.0..1.0`). Defaults to `1.0`.
  final double drawProgress;

  /// Optional interaction callback emitted by interactive labs.
  final ValueChanged<String>? onInteractionReport;

  /// Avoids nesting a second [EduPredictGateCard] when the enclosing card already wraps this lab.
  final bool suppressLabPredictGate;
  final EduPredictResponse? predictResponse;
  final ValueChanged<bool>? onPredictUnlockedChanged;

  @override
  Widget build(BuildContext context) {
    final p = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? 1.0 : drawProgress.clamp(0.0, 1.0);
    Widget inner = switch (spec) {
      final EduLabTangent tangent => TangentLabWidget(spec: tangent, drawProgress: p),
      final EduLabIntegral integral => IntegralLabWidget(spec: integral, drawProgress: p),
      final EduLabVectorPlane plane => VectorPlaneLabWidget(spec: plane, drawProgress: p),
      EduLabExprCalculus(:final spec) => ExprCalculusLabWidget(
        spec: spec,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      EduLabSignalWave(:final spec) => SignalWaveLabWidget(
        spec: spec,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      EduLabProbability(:final spec) => ProbabilityLabWidget(
        spec: spec,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      EduLabMatrixSteps(:final spec) => MatrixStepsLabWidget(
        spec: spec,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
      EduLabConceptMap(:final spec) => ConceptMapLabWidget(
        spec: spec,
        onInteractionReport: onInteractionReport,
      ),
      EduLabClozeRecall(:final spec) => ClozeRecallLabWidget(
        spec: spec,
        onInteractionReport: onInteractionReport,
      ),
      EduLabStemV3(:final spec) => EduStemV3LabView(
        spec: spec,
        drawProgress: p,
        onInteractionReport: onInteractionReport,
      ),
    };

    // Each STEM widget owns its gesture lock.
    if (spec is EduLabStemV3) return inner;

    if (!suppressLabPredictGate) {
      final predict = spec.predict;
      if (predict != null) {
        inner = EduPredictGateCard(
          challenge: predict,
          response: predictResponse,
          onRevealedChanged: onPredictUnlockedChanged,
          onPicked: (idx) => onInteractionReport?.call('先猜后看：选择了「${predict.options[idx]}」'),
          // The lab fades in below the gate so its reset button stays visible.
          child: p < 1 ? Opacity(opacity: (p * 4).clamp(0.0, 1.0), child: inner) : inner,
        );
      }
    }

    return EduBoardInteractiveZone(child: inner);
  }
}

/// Quantizes a lab axis drag value to [step], optionally applying gentle
/// magnetic snapping to integer milestones within [integerMagnetRadius] when
/// [magneticSnap] is true (used during direct canvas drags).
double snapLabAxisValue(
  double raw, {
  required double min,
  required double max,
  double step = 0.1,
  double integerMagnetRadius = 0.08,
  bool magneticSnap = false,
}) {
  if (!raw.isFinite) return min;
  final clamped = raw.clamp(min, max).toDouble();
  if (magneticSnap && integerMagnetRadius > 0) {
    final nearestInt = clamped.roundToDouble();
    if (nearestInt >= min && nearestInt <= max && (clamped - nearestInt).abs() <= integerMagnetRadius) {
      return nearestInt == 0 ? 0.0 : nearestInt;
    }
  }
  final quantized = ((clamped / step).roundToDouble() * step).clamp(min, max).toDouble();
  return quantized == 0 ? 0.0 : quantized;
}

/// Returns whether [value] sits on a clean integer milestone (e.g. `x = 0, ±1, ±2`).
bool isLabIntegerMilestone(double value, {double tolerance = 1e-4}) =>
    value.isFinite && (value - value.roundToDouble()).abs() <= tolerance;

/// Returns the integer milestone landed on or crossed when moving from [from]
/// to [to], or `null` if no integer tick was reached or crossed.
int? crossedLabIntegerMilestone(double from, double to) {
  if (!from.isFinite || !to.isFinite || (to - from).abs() < 1e-6) return null;
  if (isLabIntegerMilestone(to)) return to.round();
  if (to > from) {
    final first = from.floor() + 1;
    final last = to.floor();
    if (first <= last) return last;
  } else {
    final first = from.ceil() - 1;
    final last = to.ceil();
    if (first >= last) return last;
  }
  return null;
}

/// Partition counts in [IntegralLabWidget] that emit a crisp tactile detent.
const Set<int> kIntegralPartitionMilestones = {1, 2, 4, 8, 16, 32};

/// Returns whether moving partition count from [from] to [to] lands on or
/// crosses any milestone in [kIntegralPartitionMilestones].
bool crossedIntegralPartitionMilestone(int from, int to) {
  if (from == to) return false;
  final lo = math.min(from, to);
  final hi = math.max(from, to);
  for (final m in kIntegralPartitionMilestones) {
    if (m == to || (m > lo && m < hi)) return true;
  }
  return false;
}

/// Returns whether a 2D vector tip sits on an integer lattice point `(ix, iy)`.
bool isLabVectorLatticeMilestone(double x, double y) => isLabIntegerMilestone(x) && isLabIntegerMilestone(y);

/// Quantizes matrix-transform progress `0..1`, gently snapping near `0`, `0.5`,
/// and `1` so tactile drags settle cleanly on half/full transform milestones.
double snapLabTransformMilestone(double raw, {double magnetRadius = 0.025}) {
  final clamped = raw.clamp(0.0, 1.0).toDouble();
  for (final m in const [0.0, 0.5, 1.0]) {
    if ((clamped - m).abs() <= magnetRadius) return m;
  }
  return clamped;
}

// ── 1. Tangent Lab ──────────────────────────────────────────────────────────

class TangentLabWidget extends StatefulWidget {
  const TangentLabWidget({super.key, required this.spec, this.drawProgress = 1.0});

  final EduLabTangent spec;
  final double drawProgress;

  @override
  State<TangentLabWidget> createState() => _TangentLabWidgetState();
}

class _TangentLabWidgetState extends State<TangentLabWidget> {
  late double _x = widget.spec.at;
  bool _showSecant = false;
  bool _manipulating = false;
  late int? _lastDetentInteger = isLabIntegerMilestone(widget.spec.at) ? widget.spec.at.round() : null;

  double get _radius => widget.spec.rangeRadius;

  void _setX(double raw, {bool magnetic = false}) {
    final next = snapLabAxisValue(raw, min: -_radius, max: _radius, magneticSnap: magnetic);
    if (next == _x) return;
    final crossed = crossedLabIntegerMilestone(_x, next);
    if (crossed != null) {
      if (crossed != _lastDetentInteger) {
        _lastDetentInteger = crossed;
        Feel.detent();
      }
    } else if (!isLabIntegerMilestone(next)) {
      _lastDetentInteger = null;
    }
    setState(() => _x = next);
  }

  void _setManipulating(bool active) {
    if (_manipulating != active) setState(() => _manipulating = active);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final y0 = widget.spec.evalY(_x);
    final slope = widget.spec.evalSlope(_x);
    final intercept = y0 - slope * _x;
    final moved = (_x - widget.spec.at).abs() > 0.01;
    const secantH = 0.7;
    final secantSlope = (widget.spec.evalY(_x + secantH) - y0) / secantH;
    const tangentAccent = Color(0xFFDB4B37);

    return _LabFrame(
      title: widget.spec.label ?? '切线可动实验',
      action: _MiniChipToggle(
        key: const ValueKey('lab-tangent-secant'),
        label: '割线对比',
        selected: _showSecant,
        onTap: () {
          Feel.tick();
          setState(() => _showSecant = !_showSecant);
        },
      ),
      onReset: moved
          ? () {
              _lastDetentInteger = isLabIntegerMilestone(widget.spec.at) ? widget.spec.at.round() : null;
              setState(() => _x = widget.spec.at);
            }
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              const height = 172.0;
              final width = box.maxWidth;
              void dragAt(Offset local) {
                const padH = 26.0;
                final frac = ((local.dx - padH) / math.max(1.0, width - padH * 2)).clamp(0.0, 1.0);
                _setX(-_radius + frac * _radius * 2, magnetic: true);
              }

              return GestureDetector(
                supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (d) {
                  _setManipulating(true);
                  dragAt(d.localPosition);
                },
                onHorizontalDragUpdate: (d) => dragAt(d.localPosition),
                onHorizontalDragEnd: (_) => _setManipulating(false),
                onHorizontalDragCancel: () => _setManipulating(false),
                onTapDown: (d) => dragAt(d.localPosition),
                child: SizedBox(
                  height: height,
                  child: CustomPaint(
                    painter: _TangentPainter(
                      spec: widget.spec,
                      x: _x,
                      radius: _radius,
                      showSecant: _showSecant,
                      secantH: secantH,
                      drawProgress: widget.drawProgress,
                      isManipulating: _manipulating,
                      curveColor: scheme.primary,
                      tangentColor: tangentAccent,
                      secantColor: const Color(0xFFD97706),
                      axisColor: colors.textTertiary,
                      gridColor: theme.colorScheme.outlineVariant,
                      surfaceColor: theme.colorScheme.surface,
                      labelStyle: theme.textTheme.labelSmall!,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '切点 x = ${_fmt(_x)}',
                style: AppType.tabular(
                  theme.textTheme.labelMedium!.copyWith(
                    color: _manipulating ? tangentAccent : null,
                    fontWeight: _manipulating ? FontWeight.w600 : null,
                  ),
                ),
              ),
              Expanded(
                child: StylusSlider(
                  child: Slider(
                    value: _x.clamp(-_radius, _radius),
                    min: -_radius,
                    max: _radius,
                    divisions: (_radius * 20).round().clamp(10, 200),
                    onChangeStart: (_) => _setManipulating(true),
                    onChanged: _setX,
                    onChangeEnd: (_) => _setManipulating(false),
                  ),
                ),
              ),
            ],
          ),
          _ReadoutBar(
            key: const ValueKey('lab-tangent-readout'),
            active: _manipulating,
            accentColor: tangentAccent,
            items: [
              ('斜率 f\'(${_fmt(_x)})', _fmt(slope)),
              if (_showSecant) ('割线(h=0.7)', _fmt(secantSlope)),
              ('切线', 'y = ${_fmt(slope)}x${intercept >= 0 ? ' + ${_fmt(intercept)}' : ' − ${_fmt(intercept.abs())}'}'),
            ],
          ),
        ],
      ),
    );
  }
}

class _TangentPainter extends CustomPainter {
  _TangentPainter({
    required this.spec,
    required this.x,
    required this.radius,
    required this.showSecant,
    required this.secantH,
    required this.drawProgress,
    this.isManipulating = false,
    required this.curveColor,
    required this.tangentColor,
    required this.secantColor,
    required this.axisColor,
    required this.gridColor,
    required this.surfaceColor,
    required this.labelStyle,
  });

  final EduLabTangent spec;
  final double x;
  final double radius;
  final bool showSecant;
  final double secantH;
  final double drawProgress;
  final bool isManipulating;
  final Color curveColor;
  final Color tangentColor;
  final Color secantColor;
  final Color axisColor;
  final Color gridColor;
  final Color surfaceColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 26.0;
    const padR = 26.0;
    const padT = 16.0;
    const padB = 22.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final plotH = math.max(10.0, size.height - padT - padB);

    final yEnd = spec.evalY(radius).abs();
    final maxY = math.max(1.0, yEnd);
    final minY = spec.power.isEven ? (spec.coefficient > 0 ? -maxY * 0.16 : -maxY) : -maxY;
    final topY = spec.power.isEven ? (spec.coefficient > 0 ? maxY : maxY * 0.16) : maxY;

    double toX(double vx) => padL + ((vx + radius) / (2 * radius)) * plotW;
    double toY(double vy) => padT + (1.0 - (vy - minY) / (topY - minY)) * plotH;

    // Frame + axes
    final framePaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padL, padT, plotW, plotH), const Radius.circular(8)),
      framePaint,
    );

    final axisPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.6)
      ..strokeWidth = 1.2;
    final axisY = toY(0).clamp(padT, padT + plotH);
    final axisX = toX(0);
    canvas.drawLine(Offset(padL, axisY), Offset(padL + plotW, axisY), axisPaint);
    canvas.drawLine(Offset(axisX, padT), Offset(axisX, padT + plotH), axisPaint);

    // Clip curve & tangent neatly inside plot box.
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(padL, padT, plotW, plotH), const Radius.circular(8)));

    // Progressive reveal slices: curve traces left-to-right (0..0.68), then tangent & point slide in (0.52..1.0).
    final dp = drawProgress.clamp(0.0, 1.0);
    final curveT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform((dp / 0.68).clamp(0.0, 1.0));
    final tangentT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform(((dp - 0.52) / 0.48).clamp(0.0, 1.0));

    // Curve
    if (curveT > 0.005) {
      final path = Path();
      const samples = 120;
      final endX = -radius + (2 * radius) * curveT;
      for (var i = 0; i <= samples; i++) {
        final vx = -radius + (2 * radius) * (i / samples);
        final clampedX = vx > endX ? endX : vx;
        final pt = Offset(toX(clampedX), toY(spec.evalY(clampedX)));
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
        if (vx >= endX) break;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = curveColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      if (curveT < 0.995) {
        final tip = Offset(toX(endX), toY(spec.evalY(endX)));
        canvas.drawCircle(tip, 5.0, Paint()..color = curveColor.withValues(alpha: 0.25));
        canvas.drawCircle(tip, 2.4, Paint()..color = curveColor);
      }
    }

    // Tangent line
    final y0 = spec.evalY(x);
    final slope = spec.evalSlope(x);
    final px = toX(x);
    final py = toY(y0);
    if (tangentT > 0.01) {
      final anchor = Offset(px, py);
      final fullLeft = Offset(toX(-radius), toY(y0 + slope * (-radius - x)));
      final fullRight = Offset(toX(radius), toY(y0 + slope * (radius - x)));
      final tLeft = Offset.lerp(anchor, fullLeft, tangentT)!;
      final tRight = Offset.lerp(anchor, fullRight, tangentT)!;
      canvas.drawLine(
        tLeft,
        tRight,
        Paint()
          ..color = tangentColor.withValues(alpha: tangentT)
          ..strokeWidth = 2.1,
      );

      // Live rise/run slope triangle (Δx = step, Δy = slope * step) on the tangent line
      final triStep = x > radius * 0.45 ? -0.75 : 0.75;
      final pA = anchor;
      final pCorner = Offset(toX(x + triStep), toY(y0));
      final pB = Offset(toX(x + triStep), toY(y0 + slope * triStep));
      if ((pB.dy - pCorner.dy).abs() >= 6) {
        final triPath = Path()
          ..moveTo(pA.dx, pA.dy)
          ..lineTo(pCorner.dx, pCorner.dy)
          ..lineTo(pB.dx, pB.dy)
          ..close();
        canvas.drawPath(triPath, Paint()..color = tangentColor.withValues(alpha: 0.11 * tangentT));
        final guidePaint = Paint()
          ..color = tangentColor.withValues(alpha: 0.55 * tangentT)
          ..strokeWidth = 1.2;
        _drawDashedLine(canvas, pA, pCorner, guidePaint);
        _drawDashedLine(canvas, pCorner, pB, guidePaint);
      }

      // Optional secant comparison line through (x, f(x)) and (x + h, f(x + h))
      if (showSecant) {
        final x2 = (x + secantH).clamp(-radius, radius);
        final y2 = spec.evalY(x2);
        final dx = x2 - x;
        if (dx.abs() > 0.05) {
          final mSec = (y2 - y0) / dx;
          final sL = Offset(toX(-radius), toY(y0 + mSec * (-radius - x)));
          final sR = Offset(toX(radius), toY(y0 + mSec * (radius - x)));
          _drawDashedLine(
            canvas,
            sL,
            sR,
            Paint()
              ..color = secantColor.withValues(alpha: tangentT)
              ..strokeWidth = 1.7,
          );
          canvas.drawCircle(Offset(toX(x2), toY(y2)), 4.5 * tangentT, Paint()..color = secantColor);
        }
      }

      // Vertical guide to x-axis
      canvas.drawLine(
        Offset(px, axisY),
        Offset(px, py),
        Paint()
          ..color = tangentColor.withValues(alpha: 0.35 * tangentT)
          ..strokeWidth = 1.2,
      );

      // Original reference point
      if ((x - spec.at).abs() > 0.05) {
        final ox = toX(spec.at);
        final oy = toY(spec.evalY(spec.at));
        canvas.drawCircle(Offset(ox, oy), 4.0 * tangentT, Paint()..color = curveColor);
      }

      // Active draggable handle
      if (isManipulating && isLabIntegerMilestone(x)) {
        canvas.drawCircle(
          Offset(px, py),
          14.5 * tangentT,
          Paint()
            ..color = tangentColor.withValues(alpha: 0.34 * tangentT)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
      canvas.drawCircle(
        Offset(px, py),
        12.0 * tangentT,
        Paint()..color = tangentColor.withValues(alpha: (isManipulating ? 0.24 : 0.16) * tangentT),
      );
      canvas.drawCircle(Offset(px, py), 6.0 * tangentT, Paint()..color = surfaceColor);
      canvas.drawCircle(Offset(px, py), 4.4 * tangentT, Paint()..color = tangentColor);
    }
    canvas.restore();

    _paintLabel(canvas, _fmt(-radius), Offset(padL, size.height - 15), axisColor, labelStyle, align: TextAlign.left);
    _paintLabel(canvas, '0', Offset(axisX - 4, size.height - 15), axisColor, labelStyle);
    _paintLabel(canvas, _fmt(radius), Offset(padL + plotW - 18, size.height - 15), axisColor, labelStyle);
  }

  @override
  bool shouldRepaint(_TangentPainter old) =>
      old.x != x ||
      old.showSecant != showSecant ||
      old.drawProgress != drawProgress ||
      old.isManipulating != isManipulating ||
      old.spec != spec ||
      old.curveColor != curveColor ||
      old.tangentColor != tangentColor;
}

// ── 2. Integral Lab ─────────────────────────────────────────────────────────

enum _RiemannMode {
  left('左'),
  mid('中'),
  right('右');

  const _RiemannMode(this.label);
  final String label;

  double sampleT() => switch (this) {
    _RiemannMode.left => 0.0,
    _RiemannMode.mid => 0.5,
    _RiemannMode.right => 1.0,
  };
}

class IntegralLabWidget extends StatefulWidget {
  const IntegralLabWidget({super.key, required this.spec, this.drawProgress = 1.0});

  final EduLabIntegral spec;
  final double drawProgress;

  @override
  State<IntegralLabWidget> createState() => _IntegralLabWidgetState();
}

class _IntegralLabWidgetState extends State<IntegralLabWidget> with SingleTickerProviderStateMixin {
  late int _n = widget.spec.initialDivisions.clamp(1, 32);
  _RiemannMode _mode = _RiemannMode.mid;
  bool _manipulating = false;
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..addListener(_onSweepTick);

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  void _onSweepTick() {
    final next = (2 + (_sweep.value * 30).round()).clamp(2, 32);
    if (next != _n) setState(() => _n = next);
  }

  void _toggleSweep() {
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

  double _estimate() {
    final dx = (widget.spec.upper - widget.spec.lower) / _n;
    final t = _mode.sampleT();
    var sum = 0.0;
    for (var i = 0; i < _n; i++) {
      sum += widget.spec.evalY(widget.spec.lower + (i + t) * dx) * dx;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final approx = _estimate();
    final exact = widget.spec.exactIntegral();
    final diff = (approx - exact).abs();

    return _LabFrame(
      title: widget.spec.label ?? '定积分黎曼和逼近实验',
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: const ValueKey('lab-integral-mode'),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final m in _RiemannMode.values)
                  InkWell(
                    onTap: () {
                      Feel.tick();
                      setState(() => _mode = m);
                    },
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: _mode == m
                          ? BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(7),
                            )
                          : null,
                      child: Text(
                        m.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: _mode == m ? scheme.primary : colors.textTertiary,
                          fontWeight: _mode == m ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          _MiniChipToggle(
            key: const ValueKey('lab-integral-animate'),
            label: _sweep.isAnimating ? '停' : '加密',
            icon: _sweep.isAnimating ? AppIcons.stop : AppIcons.play,
            selected: _sweep.isAnimating,
            onTap: _toggleSweep,
          ),
        ],
      ),
      onReset: _n != widget.spec.initialDivisions || _mode != _RiemannMode.mid
          ? () {
              _sweep.stop();
              setState(() {
                _n = widget.spec.initialDivisions.clamp(1, 32);
                _mode = _RiemannMode.mid;
              });
            }
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 162,
            child: CustomPaint(
              painter: _IntegralPainter(
                spec: widget.spec,
                divisions: _n,
                sampleT: _mode.sampleT(),
                drawProgress: widget.drawProgress,
                curveColor: scheme.primary,
                highlightColor: const Color(0xFFDB4B37),
                axisColor: colors.textTertiary,
                gridColor: theme.colorScheme.outlineVariant,
                labelStyle: theme.textTheme.labelSmall!,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '分成 $_n 段',
                style: AppType.tabular(
                  theme.textTheme.labelMedium!.copyWith(
                    color: _manipulating ? scheme.primary : null,
                    fontWeight: _manipulating ? FontWeight.w600 : null,
                  ),
                ),
              ),
              Expanded(
                child: StylusSlider(
                  child: Slider(
                    value: _n.toDouble(),
                    min: 1,
                    max: 32,
                    divisions: 31,
                    onChangeStart: (_) => setState(() => _manipulating = true),
                    onChanged: (v) {
                      _sweep.stop();
                      final next = v.round().clamp(1, 32);
                      if (next != _n) {
                        if (crossedIntegralPartitionMilestone(_n, next)) {
                          Feel.detent();
                        }
                        setState(() => _n = next);
                      }
                    },
                    onChangeEnd: (_) => setState(() => _manipulating = false),
                  ),
                ),
              ),
            ],
          ),
          _ReadoutBar(
            key: const ValueKey('lab-integral-readout'),
            active: _manipulating,
            activeIndices: const {0, 2},
            accentColor: scheme.primary,
            items: [
              ('${_mode.label}点估计', _fmt(approx, digits: 4)),
              ('精确积分', _fmt(exact, digits: 4)),
              ('误差', _fmt(diff, digits: 4)),
            ],
          ),
        ],
      ),
    );
  }
}

class _IntegralPainter extends CustomPainter {
  _IntegralPainter({
    required this.spec,
    required this.divisions,
    required this.sampleT,
    required this.drawProgress,
    required this.curveColor,
    required this.highlightColor,
    required this.axisColor,
    required this.gridColor,
    required this.labelStyle,
  });

  final EduLabIntegral spec;
  final int divisions;
  final double sampleT;
  final double drawProgress;
  final Color curveColor;
  final Color highlightColor;
  final Color axisColor;
  final Color gridColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 24.0;
    const padR = 24.0;
    const padT = 14.0;
    const padB = 22.0;
    final plotW = math.max(10.0, size.width - padL - padR);
    final plotH = math.max(10.0, size.height - padT - padB);
    final low = math.min(spec.lower, spec.upper);
    final high = math.max(spec.lower, spec.upper);

    var minY = 0.0;
    var maxY = 0.0;
    const samples = 96;
    for (var i = 0; i <= samples; i++) {
      final y = spec.evalY(low + (high - low) * (i / samples));
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    if ((maxY - minY).abs() < 1e-3) maxY = minY + 1.0;
    final margin = (maxY - minY) * 0.14;
    minY -= margin * 0.25;
    maxY += margin;

    double toX(double vx) => padL + ((vx - low) / (high - low)) * plotW;
    double toY(double vy) => padT + (1.0 - (vy - minY) / (maxY - minY)) * plotH;
    final yZero = toY(0);

    final dp = drawProgress.clamp(0.0, 1.0);
    final curveT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform((dp / 0.55).clamp(0.0, 1.0));
    final barsT = dp >= 0.999 ? 1.0 : ((dp - 0.35) / 0.65).clamp(0.0, 1.0);

    // Subtle true-area wash under the curve so excess/deficit error pops immediately.
    if (curveT > 0.01) {
      final endX = low + (high - low) * curveT;
      final areaPath = Path()..moveTo(toX(low), yZero);
      for (var i = 0; i <= samples; i++) {
        final vx = low + (high - low) * (i / samples);
        final cx = vx > endX ? endX : vx;
        areaPath.lineTo(toX(cx), toY(spec.evalY(cx)));
        if (vx >= endX) break;
      }
      areaPath
        ..lineTo(toX(endX), yZero)
        ..close();
      canvas.drawPath(areaPath, Paint()..color = curveColor.withValues(alpha: 0.07 * curveT));
    }

    // Riemann rectangles grow left-to-right during first reveal.
    final dx = (high - low) / divisions;
    final highlightIdx = divisions ~/ 2;
    if (barsT > 0.005) {
      for (var i = 0; i < divisions; i++) {
        final localP = dp >= 0.999
            ? 1.0
            : Curves.easeOutCubic.transform(((barsT * (divisions + 2) - i) / 3.0).clamp(0.0, 1.0));
        if (localP <= 0.005) continue;
        final x0 = low + i * dx;
        final x1 = x0 + dx;
        final sx = x0 + dx * sampleT;
        final sy = spec.evalY(sx);
        final targetY = toY(sy);
        final grownY = yZero + (targetY - yZero) * localP;
        final left = toX(x0);
        final right = toX(x1);
        final top = math.min(yZero, grownY);
        final bottom = math.max(yZero, grownY);
        final rect = Rect.fromLTRB(left, top, right, bottom);
        final hi = i == highlightIdx;
        canvas.drawRect(
          rect,
          Paint()..color = (hi ? highlightColor : curveColor).withValues(alpha: (hi ? 0.22 : 0.13) * localP),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..color = (hi ? highlightColor : curveColor).withValues(alpha: (hi ? 0.72 : 0.45) * localP)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        if (hi && localP > 0.85) {
          canvas.drawCircle(Offset(toX(sx), targetY), 3.2 * localP, Paint()..color = highlightColor);
        }
      }
    }

    // Axes
    final axisPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.65)
      ..strokeWidth = 1.1;
    canvas.drawLine(Offset(padL, yZero), Offset(padL + plotW, yZero), axisPaint);
    canvas.drawLine(Offset(padL, padT), Offset(padL, padT + plotH), axisPaint);

    // Curve
    if (curveT > 0.005) {
      final endX = low + (high - low) * curveT;
      final path = Path();
      for (var i = 0; i <= samples; i++) {
        final vx = low + (high - low) * (i / samples);
        final cx = vx > endX ? endX : vx;
        final pt = Offset(toX(cx), toY(spec.evalY(cx)));
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
        if (vx >= endX) break;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = curveColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      if (curveT < 0.995) {
        final tip = Offset(toX(endX), toY(spec.evalY(endX)));
        canvas.drawCircle(tip, 5.0, Paint()..color = curveColor.withValues(alpha: 0.24));
        canvas.drawCircle(tip, 2.3, Paint()..color = curveColor);
      }
    }

    _paintLabel(canvas, _fmt(low), Offset(padL - 4, size.height - 15), axisColor, labelStyle);
    _paintLabel(canvas, _fmt(high), Offset(padL + plotW - 10, size.height - 15), axisColor, labelStyle);
  }

  @override
  bool shouldRepaint(_IntegralPainter old) =>
      old.divisions != divisions ||
      old.sampleT != sampleT ||
      old.drawProgress != drawProgress ||
      old.spec != spec;
}

// ── 3. Vector & Linear-Transform Plane Lab ──────────────────────────────────

class VectorPlaneLabWidget extends StatefulWidget {
  const VectorPlaneLabWidget({super.key, required this.spec, this.drawProgress = 1.0});

  final EduLabVectorPlane spec;
  final double drawProgress;

  @override
  State<VectorPlaneLabWidget> createState() => _VectorPlaneLabWidgetState();
}

class _VectorPlaneLabWidgetState extends State<VectorPlaneLabWidget> with SingleTickerProviderStateMixin {
  late final List<EduPlaneVector> _initialVectors = _normalizeInitialVectors(widget.spec);
  late List<EduPlaneVector> _vectors = List.of(_initialVectors);
  late List<double> _coeffs = [for (final c in widget.spec.combo) c.by];

  // Start transformed (1.0) when a matrix is specified so students immediately see
  // the real parallelogram & det(A) instead of a frozen 0% identity square!
  late double _transformT = widget.spec.matrix != null ? 1.0 : 0.0;
  int? _grabbed;
  bool _matrixDragging = false;
  int? _coeffDraggingIndex;
  double? _lastTransformMilestone;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..addListener(() {
    setState(() => _transformT = Curves.easeInOutCubic.transform(_anim.value));
  });

  static const _extent = 4.5;
  static const _palette = [
    Color(0xFF2754C9),
    Color(0xFFDB4B37),
    Color(0xFF1F9463),
    Color(0xFF6B45D8),
    Color(0xFFE07A20),
    Color(0xFF0E7490),
  ];

  /// If an LLM specifies both `matrix: [a, b, c, d]` and 2 vectors that already
  /// equal the matrix columns `(a, c)` and `(b, d)`, treat them as the standard
  /// basis `(1, 0)` and `(0, 1)` so applying `matrix` at 100% lands cleanly on
  /// `(a, c)` and `(b, d)` instead of double-transforming by A^2.
  static List<EduPlaneVector> _normalizeInitialVectors(EduLabVectorPlane spec) {
    final m = spec.matrix;
    if (m != null && m.length == 4 && spec.vectors.length == 2) {
      final v0 = spec.vectors[0];
      final v1 = spec.vectors[1];
      final matchesCols =
          (v0.x - m[0]).abs() < 1e-4 &&
          (v0.y - m[2]).abs() < 1e-4 &&
          (v1.x - m[1]).abs() < 1e-4 &&
          (v1.y - m[3]).abs() < 1e-4;
      final notIdentity = (m[0] - 1).abs() > 1e-4 || m[1].abs() > 1e-4 || m[2].abs() > 1e-4 || (m[3] - 1).abs() > 1e-4;
      if (matchesCols && notIdentity) {
        return [v0.copyWith(x: 1, y: 0), v1.copyWith(x: 0, y: 1)];
      }
    }
    return List.of(spec.vectors);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  double get _defaultT => widget.spec.matrix != null ? 1.0 : 0.0;

  bool get _modified {
    if ((_transformT - _defaultT).abs() > 0.01) return true;
    for (var i = 0; i < _vectors.length; i++) {
      if ((_vectors[i].x - _initialVectors[i].x).abs() > 0.01 ||
          (_vectors[i].y - _initialVectors[i].y).abs() > 0.01) {
        return true;
      }
    }
    for (var i = 0; i < _coeffs.length; i++) {
      if ((_coeffs[i] - widget.spec.combo[i].by).abs() > 0.01) return true;
    }
    return false;
  }

  void _reset() {
    _anim.stop();
    setState(() {
      _vectors = List.of(_initialVectors);
      _coeffs = [for (final c in widget.spec.combo) c.by];
      _transformT = _defaultT;
      _grabbed = null;
    });
  }

  void _replayTransform() {
    Feel.tick();
    if (_anim.isAnimating) {
      _anim.stop();
      setState(() {});
    } else {
      _anim
        ..value = 0.0
        ..forward();
      setState(() {});
    }
  }

  List<double> get _currentMatrix {
    final target = widget.spec.matrix;
    if (target == null || target.length != 4) return const [1, 0, 0, 1];
    final t = _transformT;
    return [
      1 + (target[0] - 1) * t,
      target[1] * t,
      target[2] * t,
      1 + (target[3] - 1) * t,
    ];
  }

  Offset _applyMat(List<double> m, Offset v) => Offset(m[0] * v.dx + m[1] * v.dy, m[2] * v.dx + m[3] * v.dy);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final mat = _currentMatrix;
    final det = mat[0] * mat[3] - mat[1] * mat[2];
    final dark = theme.brightness == Brightness.dark;
    final palette = dark
        ? const [
            Color(0xFF7CB8FF),
            Color(0xFFFF8A7A),
            Color(0xFF6EE7B7),
            Color(0xFFC4B5FD),
            Color(0xFFFBBF24),
            Color(0xFF67E8F9),
          ]
        : _palette;

    // Compute live linear combination if defined.
    Offset? comboTip;
    final comboParts = <Offset>[];
    if (widget.spec.combo.isNotEmpty) {
      var sx = 0.0;
      var sy = 0.0;
      for (var i = 0; i < widget.spec.combo.length; i++) {
        final term = widget.spec.combo[i];
        final base = _vectors.where((v) => v.name == term.of).firstOrNull;
        if (base == null) continue;
        final scaled = Offset(base.x * _coeffs[i], base.y * _coeffs[i]);
        comboParts.add(scaled);
        sx += scaled.dx;
        sy += scaled.dy;
      }
      comboTip = Offset(sx, sy);
    }

    return _LabFrame(
      title: widget.spec.label ?? '向量与线性变换平面（直接拖箭头尖）',
      action: widget.spec.matrix != null
          ? _MiniChipToggle(
              key: const ValueKey('lab-matrix-animate'),
              label: _anim.isAnimating ? '暂停' : '演示变换',
              icon: _anim.isAnimating ? AppIcons.stop : AppIcons.play,
              selected: _anim.isAnimating,
              onTap: _replayTransform,
            )
          : null,
      onReset: _modified ? _reset : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              const height = 196.0;
              final size = Size(box.maxWidth, height);
              final center = Offset(size.width / 2, size.height / 2);
              final unit = math.min(size.width, size.height) / (_extent * 2);

              Offset toPx(Offset v) => Offset(center.dx + v.dx * unit, center.dy - v.dy * unit);
              Offset toMath(Offset px) => Offset((px.dx - center.dx) / unit, (center.dy - px.dy) / unit);

              void grabStart(Offset local) {
                int? best;
                var bestDist = 30.0;
                for (var i = 0; i < _vectors.length; i++) {
                  if (!_vectors[i].draggable) continue;
                  final tip = toPx(_applyMat(mat, Offset(_vectors[i].x, _vectors[i].y)));
                  final d = (tip - local).distance;
                  if (d < bestDist) {
                    bestDist = d;
                    best = i;
                  }
                }
                if (best != null) {
                  _anim.stop();
                  Feel.tick();
                  setState(() => _grabbed = best);
                }
              }

              void grabUpdate(Offset local) {
                final idx = _grabbed;
                if (idx == null) return;
                // Drag edits pre-transform coordinates cleanly; reset transform while dragging.
                final raw = toMath(local);
                final sx = ((raw.dx * 2).roundToDouble() / 2).clamp(-4.0, 4.0);
                final sy = ((raw.dy * 2).roundToDouble() / 2).clamp(-4.0, 4.0);
                if (sx != _vectors[idx].x || sy != _vectors[idx].y) {
                  if (isLabVectorLatticeMilestone(sx, sy)) {
                    Feel.detent();
                  }
                  setState(() {
                    _transformT = 0.0;
                    _vectors[idx] = _vectors[idx].copyWith(x: sx, y: sy);
                  });
                }
              }

              return GestureDetector(
                supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) => grabStart(d.localPosition),
                onPanUpdate: (d) => grabUpdate(d.localPosition),
                onPanEnd: (_) => setState(() => _grabbed = null),
                onPanCancel: () => setState(() => _grabbed = null),
                child: SizedBox(
                  height: height,
                  child: CustomPaint(
                    painter: _VectorPlanePainter(
                      vectors: _vectors,
                      matrix: mat,
                      comboTip: comboTip,
                      comboParts: comboParts,
                      comboLabel: widget.spec.comboLabel ?? 'w',
                      showUnitSquare: widget.spec.showUnitSquare,
                      grabbed: _grabbed,
                      drawProgress: widget.drawProgress,
                      palette: palette,
                      gridColor: theme.colorScheme.outlineVariant,
                      axisColor: colors.textTertiary,
                      warpColor: theme.colorScheme.primary,
                      textColor: theme.colorScheme.onSurface,
                      labelStyle: theme.textTheme.labelSmall!,
                    ),
                  ),
                ),
              );
            },
          ),
          if (widget.spec.matrix != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '矩阵变换 ${(_transformT * 100).round()}%',
                  style: AppType.tabular(
                    theme.textTheme.labelMedium!.copyWith(
                      color: _matrixDragging ? theme.colorScheme.primary : null,
                      fontWeight: _matrixDragging ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                Expanded(
                  child: StylusSlider(
                    child: Slider(
                      value: _transformT,
                      min: 0,
                      max: 1,
                      onChangeStart: (_) {
                        _lastTransformMilestone = null;
                        setState(() => _matrixDragging = true);
                      },
                      onChanged: (v) {
                        _anim.stop();
                        final snapped = snapLabTransformMilestone(v);
                        if (snapped == 0.0 || snapped == 0.5 || snapped == 1.0) {
                          if (_lastTransformMilestone != snapped) {
                            _lastTransformMilestone = snapped;
                            Feel.detent();
                          }
                        } else {
                          _lastTransformMilestone = null;
                        }
                        if (snapped != _transformT) {
                          setState(() => _transformT = snapped);
                        }
                      },
                      onChangeEnd: (_) {
                        _lastTransformMilestone = null;
                        setState(() => _matrixDragging = false);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
          for (var i = 0; i < widget.spec.combo.length; i++)
            Row(
              children: [
                Text(
                  '${_fmt(_coeffs[i])} × ${widget.spec.combo[i].of}',
                  style: AppType.tabular(
                    theme.textTheme.labelMedium!.copyWith(
                      color: _coeffDraggingIndex == i ? theme.colorScheme.primary : null,
                      fontWeight: _coeffDraggingIndex == i ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                Expanded(
                  child: StylusSlider(
                    child: Slider(
                      value: _coeffs[i].clamp(-3.0, 3.0),
                      min: -3,
                      max: 3,
                      divisions: 12,
                      onChangeStart: (_) => setState(() => _coeffDraggingIndex = i),
                      onChanged: (v) {
                        final next = (v * 2).roundToDouble() / 2;
                        if (next != _coeffs[i]) {
                          if (crossedLabIntegerMilestone(_coeffs[i], next) != null) {
                            Feel.detent();
                          }
                          setState(() => _coeffs[i] = next);
                        }
                      },
                      onChangeEnd: (_) => setState(() => _coeffDraggingIndex = null),
                    ),
                  ),
                ),
              ],
            ),
          Builder(
            builder: (context) {
              final shownVectors = math.min(2, _vectors.length);
              final comboIdx = comboTip != null ? shownVectors : null;
              final detIdx = widget.spec.showUnitSquare ? shownVectors + (comboTip != null ? 1 : 0) : null;
              final activeIndices = <int>{};
              if (_grabbed case final g?) {
                if (g < shownVectors) activeIndices.add(g);
                if (comboIdx != null) activeIndices.add(comboIdx);
              }
              if (_matrixDragging) {
                for (var idx = 0; idx < shownVectors; idx++) {
                  activeIndices.add(idx);
                }
                if (detIdx != null) activeIndices.add(detIdx);
              }
              if (_coeffDraggingIndex != null && comboIdx != null) {
                activeIndices.add(comboIdx);
              }
              final accent = _grabbed != null
                  ? palette[_grabbed! % palette.length]
                  : theme.colorScheme.primary;
              return _ReadoutBar(
                key: const ValueKey('lab-vector-readout'),
                active: activeIndices.isNotEmpty,
                activeIndices: activeIndices,
                accentColor: accent,
                items: [
                  for (final v in _vectors.take(2))
                    (
                      v.label ?? v.name,
                      '(${_fmt(_applyMat(mat, Offset(v.x, v.y)).dx)}, ${_fmt(_applyMat(mat, Offset(v.x, v.y)).dy)})',
                    ),
                  if (comboTip != null) (widget.spec.comboLabel ?? 'w', '(${_fmt(comboTip.dx)}, ${_fmt(comboTip.dy)})'),
                  if (widget.spec.showUnitSquare) ('面积 |det|', _fmt(det.abs())),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _VectorPlanePainter extends CustomPainter {
  _VectorPlanePainter({
    required this.vectors,
    required this.matrix,
    required this.comboTip,
    required this.comboParts,
    required this.comboLabel,
    required this.showUnitSquare,
    required this.grabbed,
    required this.drawProgress,
    required this.palette,
    required this.gridColor,
    required this.axisColor,
    required this.warpColor,
    required this.textColor,
    required this.labelStyle,
  });

  final List<EduPlaneVector> vectors;
  final List<double> matrix;
  final Offset? comboTip;
  final List<Offset> comboParts;
  final String comboLabel;
  final bool showUnitSquare;
  final int? grabbed;
  final double drawProgress;
  final List<Color> palette;
  final Color gridColor;
  final Color axisColor;
  final Color warpColor;
  final Color textColor;
  final TextStyle labelStyle;

  static const _extent = 4.5;

  Offset _apply(Offset v) => Offset(matrix[0] * v.dx + matrix[1] * v.dy, matrix[2] * v.dx + matrix[3] * v.dy);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final unit = math.min(size.width, size.height) / (_extent * 2);
    Offset toPx(Offset v) => Offset(center.dx + v.dx * unit, center.dy - v.dy * unit);

    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)));

    // Reference integer grid
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 0.8;
    for (var i = -5; i <= 5; i++) {
      canvas.drawLine(toPx(Offset(i.toDouble(), -5)), toPx(Offset(i.toDouble(), 5)), gridPaint);
      canvas.drawLine(toPx(Offset(-5, i.toDouble())), toPx(Offset(5, i.toDouble())), gridPaint);
    }

    // Warped grid when transformed
    final warped =
        (matrix[0] - 1).abs() > 1e-4 || matrix[1].abs() > 1e-4 || matrix[2].abs() > 1e-4 || (matrix[3] - 1).abs() > 1e-4;
    if (warped) {
      final warpPaint = Paint()
        ..color = warpColor.withValues(alpha: 0.25)
        ..strokeWidth = 1.0;
      for (var i = -4; i <= 4; i++) {
        canvas.drawLine(toPx(_apply(Offset(i.toDouble(), -4))), toPx(_apply(Offset(i.toDouble(), 4))), warpPaint);
        canvas.drawLine(toPx(_apply(Offset(-4, i.toDouble()))), toPx(_apply(Offset(4, i.toDouble()))), warpPaint);
      }
    }

    final dp = drawProgress.clamp(0.0, 1.0);
    final axisT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform((dp / 0.35).clamp(0.0, 1.0));
    final vecT = dp >= 0.999 ? 1.0 : Curves.easeOutCubic.transform(((dp - 0.25) / 0.75).clamp(0.0, 1.0));
    final originPx = toPx(Offset.zero);

    // Axes extend outward from origin during first reveal.
    final axisPaint = Paint()
      ..color = axisColor.withValues(alpha: 0.75)
      ..strokeWidth = 1.3;
    final halfW = (size.width / 2) * axisT;
    final halfH = (size.height / 2) * axisT;
    canvas.drawLine(Offset(center.dx - halfW, center.dy), Offset(center.dx + halfW, center.dy), axisPaint);
    canvas.drawLine(Offset(center.dx, center.dy - halfH), Offset(center.dx, center.dy + halfH), axisPaint);

    // Ghost original 1x1 unit square (dashed) + transformed parallelogram
    if (showUnitSquare && vecT > 0.05) {
      if (warped) {
        final o0 = originPx;
        final o1 = Offset.lerp(originPx, toPx(const Offset(1, 0)), vecT)!;
        final o2 = Offset.lerp(originPx, toPx(const Offset(1, 1)), vecT)!;
        final o3 = Offset.lerp(originPx, toPx(const Offset(0, 1)), vecT)!;
        final ghostPaint = Paint()
          ..color = axisColor.withValues(alpha: 0.6 * vecT)
          ..strokeWidth = 1.2;
        _drawDashedLine(canvas, o0, o1, ghostPaint);
        _drawDashedLine(canvas, o1, o2, ghostPaint);
        _drawDashedLine(canvas, o2, o3, ghostPaint);
        _drawDashedLine(canvas, o3, o0, ghostPaint);
      }

      final e1 = _apply(const Offset(1, 0)) * vecT;
      final e2 = _apply(const Offset(0, 1)) * vecT;
      final det = matrix[0] * matrix[3] - matrix[1] * matrix[2];
      final tint = det < 0 ? const Color(0xFFDB4B37) : warpColor;
      final sq = Path()
        ..moveTo(originPx.dx, originPx.dy)
        ..lineTo(toPx(e1).dx, toPx(e1).dy)
        ..lineTo(toPx(e1 + e2).dx, toPx(e1 + e2).dy)
        ..lineTo(toPx(e2).dx, toPx(e2).dy)
        ..close();
      canvas.drawPath(sq, Paint()..color = tint.withValues(alpha: 0.20 * vecT));
      canvas.drawPath(
        sq,
        Paint()
          ..color = tint.withValues(alpha: 0.70 * vecT)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      if (det.abs() > 0.15 && vecT > 0.85) {
        final midPx = toPx((e1 + e2) * 0.5);
        _paintLabel(
          canvas,
          '×${_fmt(det.abs())}',
          midPx - const Offset(10, 7),
          tint,
          labelStyle,
          bold: true,
        );
      }
    }

    // Parallelogram guide for 2-term linear combination
    if (comboTip != null && comboParts.length == 2 && vecT > 0.05) {
      final tipPx = Offset.lerp(originPx, toPx(_apply(comboTip!)), vecT)!;
      final guidePaint = Paint()
        ..color = axisColor.withValues(alpha: 0.45 * vecT)
        ..strokeWidth = 1.1;
      for (final part in comboParts) {
        _drawDashedLine(canvas, Offset.lerp(originPx, toPx(_apply(part)), vecT)!, tipPx, guidePaint);
      }
      _drawArrow(
        canvas,
        originPx,
        tipPx,
        const Color(0xFF6B45D8),
        label: vecT > 0.75 ? comboLabel : null,
        bold: true,
      );
    }

    // Vectors extend cleanly outward from the origin during first reveal.
    if (vecT > 0.02) {
      for (var i = 0; i < vectors.length; i++) {
        final v = vectors[i];
        final color = palette[i % palette.length];
        final fullTip = toPx(_apply(Offset(v.x, v.y)));
        final tip = Offset.lerp(originPx, fullTip, vecT)!;
        _drawArrow(canvas, originPx, tip, color, label: vecT > 0.75 ? (v.label ?? v.name) : null);
        if (v.draggable && vecT > 0.85) {
          canvas.drawCircle(
            tip,
            grabbed == i ? 14 : 9,
            Paint()..color = color.withValues(alpha: grabbed == i ? 0.24 : 0.12),
          );
        }
      }
    }

    canvas.restore();
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      Paint()
        ..color = gridColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  void _drawArrow(Canvas canvas, Offset a, Offset b, Color color, {String? label, bool bold = false}) {
    final diff = b - a;
    final len = diff.distance;
    if (len < 2) {
      canvas.drawCircle(b, 4.5, Paint()..color = color);
      return;
    }
    final dir = diff / len;
    final headLen = math.min(12.0, len * 0.45);
    final base = b - dir * headLen;
    final perp = Offset(-dir.dy, dir.dx) * (headLen * 0.42);
    canvas.drawLine(
      a,
      base + dir * 1.5,
      Paint()
        ..color = color
        ..strokeWidth = bold ? 2.8 : 2.3
        ..strokeCap = StrokeCap.round,
    );
    final head = Path()
      ..moveTo(b.dx, b.dy)
      ..lineTo(base.dx + perp.dx, base.dy + perp.dy)
      ..lineTo(base.dx - perp.dx, base.dy - perp.dy)
      ..close();
    canvas.drawPath(head, Paint()..color = color);
    if (label != null) {
      _paintLabel(canvas, label, b + dir * 10 - const Offset(5, 7), color, labelStyle, bold: true);
    }
  }

  @override
  bool shouldRepaint(_VectorPlanePainter old) => true;
}

// ── Shared lab chrome ───────────────────────────────────────────────────────

class _LabFrame extends StatelessWidget {
  const _LabFrame({required this.title, required this.child, this.action, this.onReset});

  final String title;
  final Widget child;
  final Widget? action;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.configure, size: 14, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              if (action case final extra?) ...[const SizedBox(width: 4), extra],
              if (onReset != null)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    minimumSize: const Size(0, 26),
                  ),
                  onPressed: onReset,
                  child: const Text('复位'),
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

class _MiniChipToggle extends StatelessWidget {
  const _MiniChipToggle({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: 0.16) : theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReadoutBar extends StatelessWidget {
  const _ReadoutBar({
    super.key,
    required this.items,
    this.active = false,
    this.activeIndices,
    this.accentColor,
  });

  final List<(String, String)> items;
  final bool active;
  final Set<int>? activeIndices;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = accentColor ?? theme.colorScheme.primary;
    final duration = AppMotion.of(context, AppMotion.press);

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (var i = 0; i < items.length; i++)
          Builder(
            builder: (context) {
              final (k, v) = items[i];
              final highlighted = active && (activeIndices == null || activeIndices!.contains(i));
              return AnimatedContainer(
                duration: duration,
                curve: AppMotion.std,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: highlighted
                      ? accent.withValues(alpha: dark ? 0.18 : 0.10)
                      : theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: highlighted ? accent.withValues(alpha: dark ? 0.45 : 0.34) : Colors.transparent,
                    width: 1,
                  ),
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$k ',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: highlighted ? accent.withValues(alpha: 0.90) : colors.textTertiary,
                        ),
                      ),
                      TextSpan(
                        text: v,
                        style: AppType.tabular(
                          theme.textTheme.labelSmall!.copyWith(
                            fontWeight: FontWeight.w600,
                            color: highlighted ? accent : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
  final d = b - a;
  final len = d.distance;
  if (len < 1) return;
  final dir = d / len;
  for (var s = 0.0; s < len; s += 8) {
    canvas.drawLine(a + dir * s, a + dir * math.min(len, s + 4.5), paint);
  }
}

void _paintLabel(
  Canvas canvas,
  String text,
  Offset pos,
  Color color,
  TextStyle baseStyle, {
  TextAlign align = TextAlign.left,
  bool bold = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: AppType.tabular(
        baseStyle.copyWith(
          fontSize: 11,
          color: color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout();
  tp.paint(canvas, pos);
}

String _fmt(double v, {int digits = 2}) {
  if ((v - v.roundToDouble()).abs() < 1e-6) return v.round().toString();
  final fixed = v.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}
