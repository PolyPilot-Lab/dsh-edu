// Native Flutter interactive Physics & Circuits Lab widget for DSH-EDU:
// - Mode A (斜面受力): Live inclined-plane force vector diagram (mg, mg sinθ, mg cosθ,
//   normal force N, static/kinetic friction f, net acceleration a) + energy balance bar
//   with interactive mass, slope angle, and friction sliders.
// - Mode B (RC 电路): Live DC Series / DC Parallel / RC Charging schematic with
//   proportional current flow arrows + interactive V_C(t) = V(1 - e^(-t/τ)) curve.
//
// Wrapped in [EduBoardInteractiveZone] and [RepaintBoundary], adaptive to light/dark
// themes with zero overflow across 360px-1280px viewports.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../board/edu_lab_stem_v3_spec.dart';
import '../../../feel/feel.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../edu_board_labs.dart' show EduBoardInteractiveZone;

class EduPhysicsCircuitLabWidget extends StatefulWidget {
  const EduPhysicsCircuitLabWidget({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
  });

  final EduPhysicsCircuitLabSpec spec;
  final double drawProgress;
  final ValueChanged<String>? onInteractionReport;

  @override
  State<EduPhysicsCircuitLabWidget> createState() => _EduPhysicsCircuitLabWidgetState();
}

class _EduPhysicsCircuitLabWidgetState extends State<EduPhysicsCircuitLabWidget> {
  late EduPhysicsCircuitLabSpec _state = widget.spec;

  @override
  void didUpdateWidget(covariant EduPhysicsCircuitLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _state = widget.spec;
    }
  }

  bool get _isDirty => _state != widget.spec;

  void _reset() {
    Feel.tick();
    setState(() => _state = widget.spec);
    widget.onInteractionReport?.call('物理与电路实验：已复位初始参数');
  }

  void _update(EduPhysicsCircuitLabSpec next, {String? report}) {
    if (next == _state) return;
    setState(() => _state = next);
    if (report != null) widget.onInteractionReport?.call(report);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _PhysPalette.of(context);
    final dp = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.drawProgress.clamp(0.0, 1.0);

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
                Icon(
                  _state.mode == EduPhysicsCircuitMode.inclinedPlane ? AppIcons.trajectory : AppIcons.running,
                  size: 14,
                  color: pal.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.spec.label ?? '物理与电路实验 · ${_state.mode.label}',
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
                    key: const ValueKey('phys-reset-btn'),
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

            // Mode switch + topology sub-chips
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final mode in EduPhysicsCircuitMode.values)
                  _PhysChip(
                    key: ValueKey('phys-mode-${mode.name}'),
                    palette: pal,
                    label: mode.label,
                    selected: _state.mode == mode,
                    onTap: () {
                      Feel.tick();
                      _update(
                        _state.copyWith(mode: mode),
                        report: '物理实验：切换模式为 ${mode.label}',
                      );
                    },
                  ),
                if (_state.mode == EduPhysicsCircuitMode.dcRcCircuit)
                  for (final topo in EduCircuitTopology.values)
                    _PhysChip(
                      key: ValueKey('phys-topo-${topo.name}'),
                      palette: pal,
                      label: topo.label,
                      selected: _state.topology == topo,
                      accentColor: pal.secondary,
                      onTap: () {
                        Feel.tick();
                        _update(
                          _state.copyWith(topology: topo),
                          report: '电路实验：切换拓扑为 ${topo.label}',
                        );
                      },
                    ),
              ],
            ),
            const SizedBox(height: 8),

            if (_state.mode == EduPhysicsCircuitMode.inclinedPlane)
              _buildInclinedPlaneBody(context, pal, dp)
            else
              _buildCircuitBody(context, pal, dp),
          ],
        ),
      ),
    );
  }

  Widget _buildInclinedPlaneBody(BuildContext context, _PhysPalette pal, double dp) {
    final theme = Theme.of(context);
    final res = _state.solveInclinedPlane();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepaintBoundary(
          child: Container(
            height: 225,
            decoration: BoxDecoration(
              color: pal.plotBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: pal.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: CustomPaint(
              painter: _InclinedPlanePainter(
                result: res,
                palette: pal,
                textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5),
                drawProgress: dp,
              ),
              size: Size.infinite,
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Equilibrium / acceleration status banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: res.isStaticEquilibrium ? pal.successBg : pal.accentBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: (res.isStaticEquilibrium ? pal.success : pal.accent).withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            children: [
              Icon(
                res.isStaticEquilibrium ? AppIcons.success : AppIcons.running,
                size: 13,
                color: res.isStaticEquilibrium ? pal.success : pal.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  res.isStaticEquilibrium
                      ? '静力平衡：tan(${_fmt(res.angleDeg, digits: 1)}°) ≤ μ=${_fmt(res.frictionMu)} → a = 0 m/s²（临界角 ${_fmt(res.criticalAngleDeg, digits: 1)}°）'
                      : '沿斜面加速下滑：a = ${_fmt(res.accelerationMs2)} m/s²，滑行 ${_fmt(res.slopeLengthM, digits: 1)}m 后 v = ${_fmt(res.finalSpeedMs)} m/s',
                  style: AppType.tabular(
                    (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                      color: res.isStaticEquilibrium ? pal.success : pal.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _PhysPill(palette: pal, label: 'mg sinθ', value: '${_fmt(res.parallelGravityN)} N', valueColor: pal.primary),
            _PhysPill(palette: pal, label: '支持力 N', value: '${_fmt(res.normalForceN)} N', valueColor: pal.secondary),
            _PhysPill(palette: pal, label: '摩擦力 f', value: '${_fmt(res.frictionForceN)} N', valueColor: pal.amber),
            _PhysPill(palette: pal, label: '加速度 a', value: '${_fmt(res.accelerationMs2)} m/s²', valueColor: pal.accent),
            _PhysPill(
              palette: pal,
              label: '能量分摊',
              value: 'Ek=${_fmt(res.finalKineticJ, digits: 1)}J / Q=${_fmt(res.thermalLossJ, digits: 1)}J',
            ),
          ],
        ),
        const SizedBox(height: 6),

        _PhysSliderRow(
          label: '质量 m=${_fmt(_state.massKg, digits: 1)}kg',
          sliderKey: const ValueKey('phys-mass-slider'),
          value: _state.massKg,
          min: 0.5,
          max: 10.0,
          divisions: 19,
          onChanged: (v) => _update(_state.copyWith(massKg: double.parse(v.toStringAsFixed(1)))),
          onChangeEnd: (_) {
            final r = _state.solveInclinedPlane();
            widget.onInteractionReport?.call(
              '斜面受力：m=${_fmt(r.massKg, digits: 1)}kg，θ=${_fmt(r.angleDeg, digits: 1)}°，μ=${_fmt(r.frictionMu)}，a=${_fmt(r.accelerationMs2)}m/s²',
            );
          },
        ),
        _PhysSliderRow(
          label: '倾角 θ=${_fmt(_state.angleDeg, digits: 0)}°',
          sliderKey: const ValueKey('phys-angle-slider'),
          value: _state.angleDeg,
          min: 5.0,
          max: 75.0,
          divisions: 70,
          onChanged: (v) => _update(_state.copyWith(angleDeg: v.roundToDouble())),
          onChangeEnd: (_) {
            final r = _state.solveInclinedPlane();
            widget.onInteractionReport?.call(
              '斜面倾角更新：θ=${_fmt(r.angleDeg, digits: 0)}°，${r.isStaticEquilibrium ? '静止' : 'a=${_fmt(r.accelerationMs2)}m/s²'}',
            );
          },
        ),
        _PhysSliderRow(
          label: '摩擦 μ=${_fmt(_state.frictionMu)}',
          sliderKey: const ValueKey('phys-mu-slider'),
          value: _state.frictionMu,
          min: 0.0,
          max: 1.0,
          divisions: 20,
          onChanged: (v) => _update(_state.copyWith(frictionMu: double.parse(v.toStringAsFixed(2)))),
          onChangeEnd: (_) {
            final r = _state.solveInclinedPlane();
            widget.onInteractionReport?.call(
              '斜面摩擦更新：μ=${_fmt(r.frictionMu)}，临界角=${_fmt(r.criticalAngleDeg, digits: 1)}°',
            );
          },
        ),
      ],
    );
  }

  Widget _buildCircuitBody(BuildContext context, _PhysPalette pal, double dp) {
    final theme = Theme.of(context);
    final res = _state.solveCircuit();
    final isRc = _state.topology == EduCircuitTopology.rcCharging;
    final tMaxMs = math.max(5.0, res.tauMs * 5.0);
    final clampedT = _state.timeMs.clamp(0.0, tMaxMs);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = isRc && constraints.maxWidth >= 520;
            final schematic = RepaintBoundary(
              child: Container(
                height: wide ? 210 : 175,
                decoration: BoxDecoration(
                  color: pal.plotBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: pal.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(
                  painter: _CircuitSchematicPainter(
                    result: res,
                    palette: pal,
                    textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5),
                    drawProgress: dp,
                  ),
                  size: Size.infinite,
                ),
              ),
            );

            if (!isRc) return schematic;

            final curve = RepaintBoundary(
              child: LayoutBuilder(
                builder: (ctx, curveConstraints) {
                  void updateTimeFromDx(double dx) {
                    const padL = 36.0;
                    const padR = 16.0;
                    final plotW = math.max(1.0, curveConstraints.maxWidth - padL - padR);
                    final frac = ((dx - padL) / plotW).clamp(0.0, 1.0);
                    final nextT = double.parse((frac * tMaxMs).toStringAsFixed(1));
                    _update(_state.copyWith(timeMs: nextT));
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => updateTimeFromDx(d.localPosition.dx),
                    onHorizontalDragUpdate: (d) => updateTimeFromDx(d.localPosition.dx),
                    child: Container(
                      height: wide ? 210 : 160,
                      decoration: BoxDecoration(
                        color: pal.plotBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: pal.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: _RcCurvePainter(
                          result: res,
                          tMaxMs: tMaxMs,
                          currentTimeMs: clampedT,
                          palette: pal,
                          textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5),
                          drawProgress: dp,
                        ),
                        size: Size.infinite,
                      ),
                    ),
                  );
                },
              ),
            );

            if (wide) {
              return Row(
                children: [
                  Expanded(flex: 11, child: schematic),
                  const SizedBox(width: 8),
                  Expanded(flex: 10, child: curve),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                schematic,
                const SizedBox(height: 8),
                curve,
              ],
            );
          },
        ),
        const SizedBox(height: 8),

        // Readout pills
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _PhysPill(
              palette: pal,
              label: '总电流 I',
              value: '${_fmt(res.totalCurrentA * 1000.0, digits: 1)} mA',
              valueColor: pal.accent,
            ),
            if (!isRc) ...[
              _PhysPill(
                palette: pal,
                label: '等效电阻',
                value: '${_fmt(res.equivalentResistanceOhm, digits: 1)} Ω',
                valueColor: pal.primary,
              ),
              _PhysPill(
                palette: pal,
                label: 'I₁ / I₂',
                value: '${_fmt(res.branch1CurrentA * 1000.0, digits: 1)} / ${_fmt(res.branch2CurrentA * 1000.0, digits: 1)} mA',
                valueColor: pal.secondary,
              ),
              _PhysPill(
                palette: pal,
                label: 'V₁ / V₂',
                value: '${_fmt(res.vR1)} / ${_fmt(res.vR2)} V',
              ),
            ] else ...[
              _PhysPill(
                palette: pal,
                label: 'τ = RC',
                value: '${_fmt(res.tauMs, digits: 1)} ms',
                valueColor: pal.amber,
              ),
              _PhysPill(
                palette: pal,
                label: 'V_C(t)',
                value: '${_fmt(res.capacitorVoltageV)} V (${_fmt(res.capacitorVoltageV / res.sourceVoltageV * 100, digits: 1)}%)',
                valueColor: pal.secondary,
              ),
              _PhysPill(
                palette: pal,
                label: 'V_R(t)',
                value: '${_fmt(res.vR1)} V',
                valueColor: pal.primary,
              ),
            ],
            _PhysPill(
              palette: pal,
              label: '功率 P',
              value: '${_fmt(res.totalPowerW * 1000.0, digits: 1)} mW',
            ),
          ],
        ),
        const SizedBox(height: 6),

        _PhysSliderRow(
          label: '电压 V=${_fmt(_state.voltageV, digits: 1)}V',
          sliderKey: const ValueKey('phys-v-slider'),
          value: _state.voltageV,
          min: 1.0,
          max: 24.0,
          divisions: 23,
          onChanged: (v) => _update(_state.copyWith(voltageV: v.roundToDouble())),
        ),
        _PhysSliderRow(
          label: 'R₁=${_fmt(_state.r1Ohm, digits: 0)}Ω',
          sliderKey: const ValueKey('phys-r1-slider'),
          value: _state.r1Ohm,
          min: 10.0,
          max: 1000.0,
          divisions: 99,
          onChanged: (v) => _update(_state.copyWith(r1Ohm: (v / 10).round() * 10.0)),
        ),
        if (!isRc)
          _PhysSliderRow(
            label: 'R₂=${_fmt(_state.r2Ohm, digits: 0)}Ω',
            sliderKey: const ValueKey('phys-r2-slider'),
            value: _state.r2Ohm,
            min: 10.0,
            max: 1000.0,
            divisions: 99,
            onChanged: (v) => _update(_state.copyWith(r2Ohm: (v / 10).round() * 10.0)),
          )
        else ...[
          _PhysSliderRow(
            label: '电容 C=${_fmt(_state.capacitanceUf, digits: 0)}μF',
            sliderKey: const ValueKey('phys-c-slider'),
            value: _state.capacitanceUf,
            min: 50.0,
            max: 2000.0,
            divisions: 39,
            onChanged: (v) => _update(_state.copyWith(capacitanceUf: (v / 50).round() * 50.0)),
          ),
          _PhysSliderRow(
            label: '时间 t=${_fmt(clampedT, digits: 1)}ms',
            sliderKey: const ValueKey('phys-t-slider'),
            value: clampedT,
            min: 0.0,
            max: tMaxMs,
            divisions: 50,
            onChanged: (v) => _update(_state.copyWith(timeMs: double.parse(v.toStringAsFixed(1)))),
            onChangeEnd: (_) {
              final r = _state.solveCircuit();
              widget.onInteractionReport?.call(
                'RC 电路：t=${_fmt(r.timeMs, digits: 1)}ms（τ=${_fmt(r.tauMs, digits: 1)}ms），V_C=${_fmt(r.capacitorVoltageV)}V',
              );
            },
          ),
        ],
      ],
    );
  }
}

// ── CustomPainters ──────────────────────────────────────────────────────────

class _InclinedPlanePainter extends CustomPainter {
  const _InclinedPlanePainter({
    required this.result,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduInclinedPlaneResult result;
  final _PhysPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 40 || size.height < 60) return;

    final rad = result.angleDeg * math.pi / 180.0;
    final groundY = size.height - 34.0;
    final maxBaseW = size.width * 0.64;
    final maxH = size.height - 64.0;

    // Fit right triangle cleanly inside viewport
    final tanT = math.tan(rad);
    var baseW = maxBaseW;
    var triH = baseW * tanT;
    if (triH > maxH) {
      triH = maxH;
      baseW = triH / math.max(tanT, 0.05);
    }

    final rightCorner = Offset((size.width + baseW) * 0.5, groundY);
    final leftCorner = Offset(rightCorner.dx - baseW, groundY);
    final topCorner = Offset(leftCorner.dx, groundY - triH);

    // Draw slope triangle
    final triPath = Path()
      ..moveTo(leftCorner.dx, leftCorner.dy)
      ..lineTo(rightCorner.dx, rightCorner.dy)
      ..lineTo(topCorner.dx, topCorner.dy)
      ..close();
    canvas.drawPath(
      triPath,
      Paint()..color = palette.primary.withValues(alpha: palette.isDark ? 0.14 : 0.09),
    );
    canvas.drawPath(
      triPath,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Ground line
    canvas.drawLine(
      Offset(12, groundY),
      Offset(size.width - 12, groundY),
      Paint()
        ..color = palette.textMuted.withValues(alpha: 0.65)
        ..strokeWidth = 1.4,
    );

    // Angle arc at rightCorner
    const arcR = 26.0;
    canvas.drawArc(
      Rect.fromCircle(center: rightCorner, radius: arcR),
      math.pi,
      rad,
      false,
      Paint()
        ..color = palette.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    _paintText(
      canvas,
      'θ=${_fmt(result.angleDeg, digits: 0)}°',
      Offset(rightCorner.dx - arcR - 36, groundY - 16),
      palette.primary,
      textStyle,
      bold: true,
    );

    // Unit vectors along slope: downSlope points from topCorner -> rightCorner
    final slopeVec = rightCorner - topCorner;
    final slopeLen = slopeVec.distance;
    final downSlope = slopeVec / math.max(slopeLen, 1.0);
    // Outward normal points perpendicular away from slope surface (up-right)
    final outwardNormal = Offset(downSlope.dy, -downSlope.dx);

    // Block centered halfway down slope, resting on slope surface
    const blockW = 34.0;
    const blockH = 22.0;
    final contactMid = Offset.lerp(topCorner, rightCorner, 0.48)!;
    final blockCenter = contactMid + outwardNormal * (blockH * 0.5);

    canvas.save();
    canvas.translate(blockCenter.dx, blockCenter.dy);
    canvas.rotate(rad);
    final blockRect = Rect.fromCenter(center: Offset.zero, width: blockW, height: blockH);
    canvas.drawRRect(
      RRect.fromRectAndRadius(blockRect, const Radius.circular(4)),
      Paint()..color = palette.cardBg,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(blockRect, const Radius.circular(4)),
      Paint()
        ..color = palette.textPrimary.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.restore();

    // Scale force arrows so mg fits crisply (~56px)
    final scale = (56.0 / math.max(result.weightN, 1.0)) * drawProgress;
    final mgVec = Offset(0, result.weightN * scale);
    final normalVec = outwardNormal * (result.normalForceN * scale);
    final fricVec = downSlope * (-result.frictionForceN * scale);
    final parVec = downSlope * (result.parallelGravityN * scale);
    final perpDownVec = outwardNormal * (-result.normalForceN * scale);

    // Dashed gravity components
    _drawDashed(
      canvas,
      blockCenter,
      blockCenter + parVec,
      Paint()
        ..color = palette.primary.withValues(alpha: 0.55)
        ..strokeWidth = 1.2,
    );
    _drawDashed(
      canvas,
      blockCenter,
      blockCenter + perpDownVec,
      Paint()
        ..color = palette.primary.withValues(alpha: 0.45)
        ..strokeWidth = 1.2,
    );

    // Main force vectors
    _drawArrow(canvas, blockCenter, blockCenter + mgVec, palette.primary, 2.0);
    _paintText(canvas, 'mg', blockCenter + mgVec + const Offset(4, -6), palette.primary, textStyle, bold: true);

    _drawArrow(canvas, blockCenter, blockCenter + normalVec, palette.secondary, 2.0);
    _paintText(canvas, 'N', blockCenter + normalVec + const Offset(4, -8), palette.secondary, textStyle, bold: true);

    if (result.frictionForceN > 0.05) {
      _drawArrow(canvas, blockCenter, blockCenter + fricVec, palette.amber, 2.0);
      _paintText(canvas, 'f', blockCenter + fricVec + const Offset(-14, -10), palette.amber, textStyle, bold: true);
    }

    // Net acceleration arrow (offset slightly above block for readability)
    if (!result.isStaticEquilibrium) {
      final aLen = (result.netForceN * scale).clamp(16.0, 62.0);
      final aStart = blockCenter + outwardNormal * 24.0;
      final aEnd = aStart + downSlope * aLen;
      _drawArrow(canvas, aStart, aEnd, palette.accent, 2.4);
      _paintText(
        canvas,
        'a=${_fmt(result.accelerationMs2, digits: 1)}',
        aEnd + const Offset(4, -8),
        palette.accent,
        textStyle,
        bold: true,
      );
    } else {
      _paintText(
        canvas,
        '静止 (a=0)',
        blockCenter + outwardNormal * 24.0 + const Offset(6, -6),
        palette.success,
        textStyle,
        bold: true,
      );
    }

    // Energy conservation bar along bottom margin
    final ep = math.max(result.initialPotentialJ, 1e-6);
    final ekFrac = (result.finalKineticJ / ep).clamp(0.0, 1.0);
    final qFrac = (result.thermalLossJ / ep).clamp(0.0, 1.0 - ekFrac);
    final barRect = Rect.fromLTWH(16, size.height - 20, size.width - 32, 10);
    canvas.drawRRect(
      RRect.fromRectAndRadius(barRect, const Radius.circular(5)),
      Paint()..color = palette.chipBg,
    );
    if (ekFrac > 0.005) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(barRect.left, barRect.top, barRect.width * ekFrac * drawProgress, barRect.height),
          const Radius.circular(5),
        ),
        Paint()..color = palette.secondary.withValues(alpha: 0.8),
      );
    }
    if (qFrac > 0.005) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            barRect.left + barRect.width * ekFrac * drawProgress,
            barRect.top,
            barRect.width * qFrac * drawProgress,
            barRect.height,
          ),
          const Radius.circular(5),
        ),
        Paint()..color = palette.amber.withValues(alpha: 0.8),
      );
    }
    _paintText(
      canvas,
      '能量转化 Ep=${_fmt(result.initialPotentialJ, digits: 1)}J (绿:动能Ek 橙:热损Q)',
      Offset(barRect.left, barRect.top - 12),
      palette.textMuted,
      textStyle,
    );
  }

  @override
  bool shouldRepaint(covariant _InclinedPlanePainter oldDelegate) =>
      oldDelegate.result.angleDeg != result.angleDeg ||
      oldDelegate.result.massKg != result.massKg ||
      oldDelegate.result.frictionMu != result.frictionMu ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

class _CircuitSchematicPainter extends CustomPainter {
  const _CircuitSchematicPainter({
    required this.result,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduCircuitResult result;
  final _PhysPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 60 || size.height < 60) return;

    final left = 26.0;
    final right = size.width - 26.0;
    final top = 28.0;
    final bottom = size.height - 26.0;
    final midY = (top + bottom) * 0.5;
    final midX = (left + right) * 0.5;

    final wirePaint = Paint()
      ..color = palette.textPrimary.withValues(alpha: 0.72)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;

    // Left vertical DC source
    canvas.drawLine(Offset(left, top), Offset(left, midY - 12), wirePaint);
    canvas.drawLine(Offset(left, midY + 12), Offset(left, bottom), wirePaint);
    // Long (+) plate & short (-) plate
    canvas.drawLine(
      Offset(left - 11, midY - 12),
      Offset(left + 11, midY - 12),
      Paint()
        ..color = palette.accent
        ..strokeWidth = 2.4,
    );
    canvas.drawLine(
      Offset(left - 6, midY + 12),
      Offset(left + 6, midY + 12),
      Paint()
        ..color = palette.primary
        ..strokeWidth = 2.4,
    );
    _paintText(canvas, '${_fmt(result.sourceVoltageV, digits: 0)}V', Offset(left + 14, midY - 6), palette.textPrimary, textStyle, bold: true);

    // Current intensity stroke scale
    final iStroke = (1.6 + (result.totalCurrentA * 18.0)).clamp(1.6, 3.8);

    switch (result.topology) {
      case EduCircuitTopology.series:
        // Top wire with R1 and R2 in series
        final r1Center = Offset(left + (right - left) * 0.34, top);
        final r2Center = Offset(left + (right - left) * 0.72, top);
        canvas.drawLine(Offset(left, top), Offset(r1Center.dx - 22, top), wirePaint);
        _drawResistor(canvas, r1Center, 'R₁ ${_fmt(result.r1Ohm, digits: 0)}Ω', '${_fmt(result.vR1)}V', palette, textStyle);
        canvas.drawLine(Offset(r1Center.dx + 22, top), Offset(r2Center.dx - 22, top), wirePaint);
        _drawResistor(canvas, r2Center, 'R₂ ${_fmt(result.r2Ohm, digits: 0)}Ω', '${_fmt(result.vR2)}V', palette, textStyle);
        canvas.drawLine(Offset(r2Center.dx + 22, top), Offset(right, top), wirePaint);
        canvas.drawLine(Offset(right, top), Offset(right, bottom), wirePaint);
        canvas.drawLine(Offset(right, bottom), Offset(left, bottom), wirePaint);

        // Current arrow along bottom wire
        _drawArrow(canvas, Offset(midX + 24, bottom), Offset(midX - 24, bottom), palette.accent, iStroke);
        _paintText(
          canvas,
          'I = ${_fmt(result.totalCurrentA * 1000.0, digits: 1)}mA',
          Offset(midX - 30, bottom - 16),
          palette.accent,
          textStyle,
          bold: true,
        );

      case EduCircuitTopology.parallel:
        final b1X = left + (right - left) * 0.54;
        final b2X = right;
        canvas.drawLine(Offset(left, top), Offset(b2X, top), wirePaint);
        canvas.drawLine(Offset(left, bottom), Offset(b2X, bottom), wirePaint);

        // Branch 1 (R1)
        canvas.drawLine(Offset(b1X, top), Offset(b1X, midY - 18), wirePaint);
        canvas.drawLine(Offset(b1X, midY + 18), Offset(b1X, bottom), wirePaint);
        _drawVerticalResistor(canvas, Offset(b1X, midY), 'R₁', '${_fmt(result.branch1CurrentA * 1000, digits: 1)}mA', palette, textStyle);

        // Branch 2 (R2)
        canvas.drawLine(Offset(b2X, top), Offset(b2X, midY - 18), wirePaint);
        canvas.drawLine(Offset(b2X, midY + 18), Offset(b2X, bottom), wirePaint);
        _drawVerticalResistor(canvas, Offset(b2X, midY), 'R₂', '${_fmt(result.branch2CurrentA * 1000, digits: 1)}mA', palette, textStyle);

        // Main current arrow
        _drawArrow(canvas, Offset(left + 22, top), Offset(left + 60, top), palette.accent, iStroke);
        _paintText(
          canvas,
          'I=${_fmt(result.totalCurrentA * 1000.0, digits: 1)}mA',
          Offset(left + 16, top - 16),
          palette.accent,
          textStyle,
          bold: true,
        );

      case EduCircuitTopology.rcCharging:
        final rCenter = Offset(midX, top);
        canvas.drawLine(Offset(left, top), Offset(rCenter.dx - 22, top), wirePaint);
        _drawResistor(canvas, rCenter, 'R₁ ${_fmt(result.r1Ohm, digits: 0)}Ω', 'V_R=${_fmt(result.vR1)}V', palette, textStyle);
        canvas.drawLine(Offset(rCenter.dx + 22, top), Offset(right, top), wirePaint);
        // Right vertical capacitor C
        canvas.drawLine(Offset(right, top), Offset(right, midY - 6), wirePaint);
        canvas.drawLine(Offset(right, midY + 6), Offset(right, bottom), wirePaint);
        final capPaint = Paint()
          ..color = palette.secondary
          ..strokeWidth = 2.6;
        canvas.drawLine(Offset(right - 13, midY - 6), Offset(right + 13, midY - 6), capPaint);
        canvas.drawLine(Offset(right - 13, midY + 6), Offset(right + 13, midY + 6), capPaint);
        _paintText(
          canvas,
          'C ${_fmt(result.capacitanceUf, digits: 0)}μF',
          Offset(right - 68, midY - 14),
          palette.secondary,
          textStyle,
          bold: true,
        );
        _paintText(
          canvas,
          'V_C=${_fmt(result.capacitorVoltageV)}V',
          Offset(right - 68, midY + 2),
          palette.secondary,
          textStyle,
        );
        canvas.drawLine(Offset(right, bottom), Offset(left, bottom), wirePaint);

        // Proportional charging current arrow
        if (result.totalCurrentA > 1e-4) {
          _drawArrow(canvas, Offset(midX + 20, bottom), Offset(midX - 20, bottom), palette.accent, iStroke);
        }
        _paintText(
          canvas,
          'I(t)=${_fmt(result.totalCurrentA * 1000.0, digits: 1)}mA',
          Offset(midX - 36, bottom - 16),
          palette.accent,
          textStyle,
          bold: true,
        );
    }
  }

  void _drawResistor(Canvas canvas, Offset center, String topLbl, String botLbl, _PhysPalette pal, TextStyle st) {
    final rect = Rect.fromCenter(center: center, width: 44, height: 16);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()..color = pal.primary.withValues(alpha: pal.isDark ? 0.25 : 0.14),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()
        ..color = pal.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    _paintText(canvas, topLbl, Offset(center.dx - 24, center.dy - 21), pal.textPrimary, st, bold: true);
    _paintText(canvas, botLbl, Offset(center.dx - 22, center.dy + 11), pal.primary, st);
  }

  void _drawVerticalResistor(Canvas canvas, Offset center, String name, String cur, _PhysPalette pal, TextStyle st) {
    final rect = Rect.fromCenter(center: center, width: 16, height: 36);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()..color = pal.secondary.withValues(alpha: pal.isDark ? 0.25 : 0.14),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()
        ..color = pal.secondary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    _paintText(canvas, name, Offset(center.dx - 34, center.dy - 12), pal.textPrimary, st, bold: true);
    _paintText(canvas, cur, Offset(center.dx - 46, center.dy + 2), pal.secondary, st);
  }

  @override
  bool shouldRepaint(covariant _CircuitSchematicPainter oldDelegate) =>
      oldDelegate.result.topology != result.topology ||
      oldDelegate.result.sourceVoltageV != result.sourceVoltageV ||
      oldDelegate.result.r1Ohm != result.r1Ohm ||
      oldDelegate.result.r2Ohm != result.r2Ohm ||
      oldDelegate.result.capacitorVoltageV != result.capacitorVoltageV ||
      oldDelegate.palette.isDark != palette.isDark;
}

class _RcCurvePainter extends CustomPainter {
  const _RcCurvePainter({
    required this.result,
    required this.tMaxMs,
    required this.currentTimeMs,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduCircuitResult result;
  final double tMaxMs;
  final double currentTimeMs;
  final _PhysPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 36.0;
    const padR = 16.0;
    const padT = 20.0;
    const padB = 24.0;
    final plotW = size.width - padL - padR;
    final plotH = size.height - padT - padB;
    if (plotW <= 20 || plotH <= 20) return;

    final vMax = math.max(result.sourceVoltageV * 1.12, 1.0);
    double xOf(double t) => padL + (t / math.max(tMaxMs, 1e-6)).clamp(0.0, 1.0) * plotW;
    double yOf(double v) => padT + plotH - (v / vMax).clamp(0.0, 1.0) * plotH;

    // Axes
    final axisPaint = Paint()
      ..color = palette.textMuted.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(padL, padT), Offset(padL, padT + plotH), axisPaint);
    canvas.drawLine(Offset(padL, padT + plotH), Offset(padL + plotW, padT + plotH), axisPaint);

    // Asymptote V
    final yAsymp = yOf(result.sourceVoltageV);
    _drawDashed(
      canvas,
      Offset(padL, yAsymp),
      Offset(padL + plotW, yAsymp),
      Paint()
        ..color = palette.primary.withValues(alpha: 0.55)
        ..strokeWidth = 1.1,
    );
    _paintText(canvas, 'V=${_fmt(result.sourceVoltageV, digits: 0)}V', Offset(4, yAsymp - 6), palette.primary, textStyle);

    // Curve V_C(t)
    const steps = 80;
    final visibleSteps = (steps * drawProgress).round().clamp(1, steps);
    final path = Path();
    for (var i = 0; i <= visibleSteps; i++) {
      final t = tMaxMs * (i / steps);
      final v = result.capacitorVoltageAtMs(t);
      final pt = Offset(xOf(t), yOf(v));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = palette.secondary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    // Mark t = tau (63.2% V)
    final tauX = xOf(result.tauMs);
    final tauY = yOf(result.capacitorVoltageAtMs(result.tauMs));
    _drawDashed(
      canvas,
      Offset(tauX, tauY),
      Offset(tauX, padT + plotH),
      Paint()
        ..color = palette.amber.withValues(alpha: 0.7)
        ..strokeWidth = 1.1,
    );
    canvas.drawCircle(Offset(tauX, tauY), 3.6, Paint()..color = palette.amber);
    _paintText(canvas, 'τ (63.2%)', Offset(tauX + 4, tauY - 12), palette.amber, textStyle, bold: true);

    // Live cursor dot at currentTimeMs
    final curX = xOf(currentTimeMs);
    final curV = result.capacitorVoltageAtMs(currentTimeMs);
    final curY = yOf(curV);
    canvas.drawLine(
      Offset(curX, padT),
      Offset(curX, padT + plotH),
      Paint()
        ..color = palette.accent.withValues(alpha: 0.5)
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(Offset(curX, curY), 5.0, Paint()..color = palette.accent);
    canvas.drawCircle(
      Offset(curX, curY),
      8.0,
      Paint()..color = palette.accent.withValues(alpha: 0.22),
    );

    _paintText(canvas, 'V_C(t) 充电曲线', Offset(padL + 6, 4), palette.textMuted, textStyle, bold: true);
    _paintText(canvas, '5τ=${_fmt(tMaxMs, digits: 0)}ms', Offset(padL + plotW - 58, padT + plotH + 5), palette.textMuted, textStyle);
  }

  @override
  bool shouldRepaint(covariant _RcCurvePainter oldDelegate) =>
      oldDelegate.currentTimeMs != currentTimeMs ||
      oldDelegate.result.tauMs != result.tauMs ||
      oldDelegate.result.sourceVoltageV != result.sourceVoltageV ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

// ── Shared Subwidgets & Drawing Utilities ───────────────────────────────────

class _PhysChip extends StatelessWidget {
  const _PhysChip({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final _PhysPalette palette;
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

class _PhysPill extends StatelessWidget {
  const _PhysPill({
    required this.palette,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final _PhysPalette palette;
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

class _PhysSliderRow extends StatelessWidget {
  const _PhysSliderRow({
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
          constraints: const BoxConstraints(minWidth: 90, maxWidth: 138),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)),
          ),
        ),
        Expanded(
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
      ],
    );
  }
}

final class _PhysPalette {
  const _PhysPalette({
    required this.isDark,
    required this.cardBg,
    required this.plotBg,
    required this.chipBg,
    required this.border,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.accentBg,
    required this.amber,
    required this.success,
    required this.successBg,
    required this.textPrimary,
    required this.textMuted,
  });

  final bool isDark;
  final Color cardBg;
  final Color plotBg;
  final Color chipBg;
  final Color border;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color accentBg;
  final Color amber;
  final Color success;
  final Color successBg;
  final Color textPrimary;
  final Color textMuted;

  factory _PhysPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);
    return _PhysPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.85),
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.74) : scheme.surfaceContainerLowest,
      chipBg: scheme.surfaceContainerLow,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.78),
      primary: isDark ? const Color(0xFF7CC6FE) : scheme.primary,
      secondary: isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0D9488),
      accent: isDark ? const Color(0xFFFF7B6B) : const Color(0xFFDB4B37),
      accentBg: isDark ? const Color(0xFF7F1D1D).withValues(alpha: 0.38) : dsh.dangerContainer,
      amber: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      success: isDark ? const Color(0xFF6EE7B7) : dsh.success,
      successBg: isDark ? const Color(0xFF14532D).withValues(alpha: 0.45) : dsh.successContainer,
      textPrimary: scheme.onSurface,
      textMuted: dsh.textTertiary,
    );
  }
}

void _drawArrow(Canvas canvas, Offset start, Offset end, Color color, double strokeWidth) {
  final d = end - start;
  final len = d.distance;
  if (len < 3.0) return;
  final dir = d / len;
  final paint = Paint()
    ..color = color
    ..strokeWidth = strokeWidth
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(start, end, paint);

  const head = 8.0;
  final perp = Offset(-dir.dy, dir.dx);
  final p1 = end - dir * head + perp * (head * 0.48);
  final p2 = end - dir * head - perp * (head * 0.48);
  final path = Path()
    ..moveTo(end.dx, end.dy)
    ..lineTo(p1.dx, p1.dy)
    ..lineTo(p2.dx, p2.dy)
    ..close();
  canvas.drawPath(path, Paint()..color = color);
}

void _drawDashed(Canvas canvas, Offset a, Offset b, Paint paint) {
  final d = b - a;
  final len = d.distance;
  if (len < 1) return;
  final dir = d / len;
  for (var s = 0.0; s < len; s += 7.5) {
    canvas.drawLine(a + dir * s, a + dir * math.min(len, s + 4.0), paint);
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
