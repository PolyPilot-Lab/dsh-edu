// Native Flutter interactive Chemistry Titration & Le Chatelier Equilibrium Lab widget:
// - Mode A (酸碱滴定): Exact strong/weak acid + strong base pH titration curve with
//   direct touch-drag titrant volume cursor, marked equivalence point & weak-acid
//   buffer center (pH = pKa), and live Phenolphthalein / Methyl Orange indicator color pills.
// - Mode B (勒夏特列平衡): Temperature, pressure, and reactant concentration perturbation
//   sliders driving a live van 't Hoff Q vs K(T) balance gauge and equilibrium shift verdict.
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

class EduChemistryLabWidget extends StatefulWidget {
  const EduChemistryLabWidget({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
  });

  final EduChemistryLabSpec spec;
  final double drawProgress;
  final ValueChanged<String>? onInteractionReport;

  @override
  State<EduChemistryLabWidget> createState() => _EduChemistryLabWidgetState();
}

class _EduChemistryLabWidgetState extends State<EduChemistryLabWidget> {
  late EduChemistryLabSpec _state = widget.spec;

  @override
  void didUpdateWidget(covariant EduChemistryLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _state = widget.spec;
    }
  }

  bool get _isDirty => _state != widget.spec;

  void _reset() {
    Feel.tick();
    setState(() => _state = widget.spec);
    widget.onInteractionReport?.call('化学实验：已复位初始参数');
  }

  void _update(EduChemistryLabSpec next, {String? report}) {
    if (next == _state) return;
    EduBoardGestureLock.edited(context);
    setState(() => _state = next);
    if (report != null) widget.onInteractionReport?.call(report);
  }

  void _applyReactionPreset({required bool exothermic}) {
    Feel.tick();
    if (exothermic) {
      _update(
        _state.copyWith(
          reactionEquation: 'N₂(g) + 3H₂(g) ⇌ 2NH₃(g)',
          coeffA: 1,
          coeffB: 3,
          coeffC: 2,
          coeffD: 0,
          deltaHKj: -92.4,
          temperatureK: _state.referenceTempK,
          pressureAtm: 1.0,
          reactantFactor: 1.0,
        ),
        report: '化学平衡：切换至放热合成反应 ΔH = -92.4 kJ/mol',
      );
    } else {
      _update(
        _state.copyWith(
          reactionEquation: 'N₂O₄(g) ⇌ 2NO₂(g)',
          coeffA: 1,
          coeffB: 0,
          coeffC: 2,
          coeffD: 0,
          deltaHKj: 57.2,
          temperatureK: _state.referenceTempK,
          pressureAtm: 1.0,
          reactantFactor: 1.0,
        ),
        report: '化学平衡：切换至吸热分解反应 ΔH = +57.2 kJ/mol',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _ChemPalette.of(context);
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
                Icon(AppIcons.diagnostics, size: 14, color: pal.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.spec.label ?? '化学滴定与平衡实验 · ${_state.mode.label}',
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
                    key: const ValueKey('chem-reset-btn'),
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

            // Mode switch + context sub-chips
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final mode in EduChemistryMode.values)
                  _ChemChip(
                    key: ValueKey('chem-mode-${mode.name}'),
                    palette: pal,
                    label: mode.label,
                    selected: _state.mode == mode,
                    onTap: () {
                      Feel.tick();
                      _update(
                        _state.copyWith(mode: mode),
                        report: '化学实验：切换至 ${mode.label}',
                      );
                    },
                  ),
                if (_state.mode == EduChemistryMode.titration)
                  for (final strength in EduAcidStrength.values)
                    _ChemChip(
                      key: ValueKey('chem-acid-${strength.name}'),
                      palette: pal,
                      label: strength.label,
                      selected: _state.acidStrength == strength,
                      accentColor: pal.secondary,
                      onTap: () {
                        Feel.tick();
                        _update(
                          _state.copyWith(acidStrength: strength),
                          report: '滴定实验：切换待测酸为 ${strength.label}',
                        );
                      },
                    )
                else ...[
                  _ChemChip(
                    key: const ValueKey('chem-rxn-exo'),
                    palette: pal,
                    label: '放热 ΔH<0',
                    selected: _state.deltaHKj < 0,
                    accentColor: pal.accent,
                    onTap: () => _applyReactionPreset(exothermic: true),
                  ),
                  _ChemChip(
                    key: const ValueKey('chem-rxn-endo'),
                    palette: pal,
                    label: '吸热 ΔH>0',
                    selected: _state.deltaHKj >= 0,
                    accentColor: pal.secondary,
                    onTap: () => _applyReactionPreset(exothermic: false),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),

            if (_state.mode == EduChemistryMode.titration)
              _buildTitrationBody(context, pal, dp)
            else
              _buildEquilibriumBody(context, pal, dp),
          ],
        ),
      ),
    );
  }

  Widget _buildTitrationBody(BuildContext context, _ChemPalette pal, double dp) {
    final theme = Theme.of(context);
    final res = _state.solveTitration();

    final phenColor = _phenolphthaleinColor(res.pH, pal.isDark);
    final methylColor = _methylOrangeColor(res.pH);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepaintBoundary(
          child: LayoutBuilder(
            builder: (context, constraints) {
              void scrubFromDx(double dx) {
                const padL = 34.0;
                const padR = 26.0;
                final plotW = math.max(1.0, constraints.maxWidth - padL - padR);
                final frac = ((dx - padL) / plotW).clamp(0.0, 1.0);
                final vb = (frac * _state.maxTitrantMl * 2).round() / 2.0;
                _update(_state.copyWith(titrantVolumeMl: vb));
              }

              return GestureDetector(
                supportedDevices: StylusControlScope.surfaceDevicesOf(context),
                key: const ValueKey('chem-titration-canvas'),
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => scrubFromDx(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => scrubFromDx(d.localPosition.dx),
                onHorizontalDragEnd: (_) {
                  final r = _state.solveTitration();
                  widget.onInteractionReport?.call(
                    '滴定曲线：V(NaOH)=${_fmt(r.titrantVolumeMl, digits: 1)}mL，pH=${_fmt(r.pH)}（${r.zoneLabel}）',
                  );
                },
                child: Container(
                  height: 225,
                  decoration: BoxDecoration(
                    color: pal.plotBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: pal.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: CustomPaint(
                    painter: _TitrationCurvePainter(
                      spec: _state,
                      state: res,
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
        ),
        const SizedBox(height: 8),

        // Readout pills + live indicator swatch pills
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _ChemPill(
              palette: pal,
              label: 'V(NaOH)',
              value: '${_fmt(res.titrantVolumeMl, digits: 1)} mL',
              valueColor: pal.primary,
            ),
            _ChemPill(
              palette: pal,
              label: '当前 pH',
              value: _fmt(res.pH),
              valueColor: pal.accent,
            ),
            _ChemPill(
              palette: pal,
              label: '当量点',
              value: '${_fmt(res.equivalenceVolumeMl, digits: 1)}mL / pH ${_fmt(res.equivalencePh)}',
              valueColor: pal.secondary,
            ),
            if (res.pKa != null)
              _ChemPill(
                palette: pal,
                label: '半当量 pKa',
                value: _fmt(res.pKa!),
                valueColor: pal.amber,
              ),
            _ChemPill(palette: pal, label: '阶段', value: res.zoneLabel),
            _IndicatorSwatchPill(
              key: const ValueKey('chem-indicator-phen'),
              palette: pal,
              name: '酚酞',
              stateText: res.phenolphthaleinState,
              swatchColor: phenColor,
            ),
            _IndicatorSwatchPill(
              key: const ValueKey('chem-indicator-methyl'),
              palette: pal,
              name: '甲基橙',
              stateText: res.methylOrangeState,
              swatchColor: methylColor,
            ),
          ],
        ),
        const SizedBox(height: 6),

        _ChemSliderRow(
          label: 'NaOH ${_fmt(_state.titrantVolumeMl, digits: 1)}mL',
          sliderKey: const ValueKey('chem-vb-slider'),
          value: _state.titrantVolumeMl,
          min: 0.0,
          max: _state.maxTitrantMl,
          divisions: (_state.maxTitrantMl * 2).round(),
          onChanged: (v) => _update(_state.copyWith(titrantVolumeMl: (v * 2).round() / 2.0)),
          onChangeEnd: (_) {
            final r = _state.solveTitration();
            widget.onInteractionReport?.call(
              '酸碱滴定：${_state.acidStrength.label}，V=${_fmt(r.titrantVolumeMl, digits: 1)}mL，pH=${_fmt(r.pH)}',
            );
          },
        ),
        _ChemSliderRow(
          label: '酸浓度 ${_fmt(_state.acidMolarity)}M',
          sliderKey: const ValueKey('chem-ca-slider'),
          value: _state.acidMolarity,
          min: 0.01,
          max: 1.0,
          divisions: 99,
          onChanged: (v) => _update(_state.copyWith(acidMolarity: double.parse(v.toStringAsFixed(2)))),
        ),
      ],
    );
  }

  Widget _buildEquilibriumBody(BuildContext context, _ChemPalette pal, double dp) {
    final theme = Theme.of(context);
    final eq = _state.solveEquilibrium();
    // Keep the normal teaching range unless the initial or preset temperature needs a wider one.
    final minTemp = math.min(widget.spec.temperatureK, widget.spec.referenceTempK) < 250 ? 200.0 : 250.0;
    final maxTemp = math.max(widget.spec.temperatureK, widget.spec.referenceTempK) > 500 ? 800.0 : 500.0;

    final Color bannerFg;
    final Color bannerBg;
    switch (eq.shift) {
      case EduEquilibriumShift.forward:
        bannerFg = pal.success;
        bannerBg = pal.successBg;
      case EduEquilibriumShift.reverse:
        bannerFg = pal.accent;
        bannerBg = pal.accentBg;
      case EduEquilibriumShift.balanced:
        bannerFg = pal.primary;
        bannerBg = pal.chipBg;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Reaction header banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: pal.chipBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: pal.border),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                eq.reactionEquation,
                style: AppType.tabular(
                  (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                    color: pal.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                'ΔH = ${eq.deltaHKj >= 0 ? '+' : ''}${_fmt(eq.deltaHKj, digits: 1)} kJ/mol · Δn(g) = ${eq.deltaGasMoles}',
                style: AppType.tabular(
                  (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                    color: eq.deltaHKj < 0 ? pal.accent : pal.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // Q vs K Gauge canvas
        RepaintBoundary(
          child: Container(
            height: 156,
            decoration: BoxDecoration(
              color: pal.plotBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: pal.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: CustomPaint(
              painter: _EquilibriumGaugePainter(
                state: eq,
                palette: pal,
                textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5),
                drawProgress: dp,
              ),
              size: Size.infinite,
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Shift verdict banner
        Container(
          key: const ValueKey('chem-eq-shift-banner'),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: bannerBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: bannerFg.withValues(alpha: 0.55)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    eq.shift == EduEquilibriumShift.balanced ? AppIcons.success : AppIcons.swap,
                    size: 13,
                    color: bannerFg,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '平衡判据：${eq.shift.label}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: bannerFg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                eq.explanation,
                style: theme.textTheme.labelSmall?.copyWith(color: pal.textPrimary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _ChemPill(palette: pal, label: '反应商 Q', value: _fmtSci(eq.reactionQuotientQ), valueColor: pal.amber),
            _ChemPill(palette: pal, label: '平衡常数 K(T)', value: _fmtSci(eq.kAtT), valueColor: pal.primary),
            _ChemPill(
              palette: pal,
              label: 'lg(Q/K)',
              value: _fmt(eq.log10QOverK),
              valueColor: bannerFg,
            ),
          ],
        ),
        const SizedBox(height: 6),

        _ChemSliderRow(
          label: '温度 T=${_fmt(_state.temperatureK, digits: 0)}K',
          sliderKey: const ValueKey('chem-temp-slider'),
          value: _state.temperatureK,
          min: minTemp,
          max: maxTemp,
          divisions: ((maxTemp - minTemp) / 5).round(),
          onChanged: (v) => _update(_state.copyWith(temperatureK: (v / 5).round() * 5.0)),
          onChangeEnd: (_) {
            final s = _state.solveEquilibrium();
            widget.onInteractionReport?.call(
              '勒夏特列平衡：T=${_fmt(s.temperatureK, digits: 0)}K，P=${_fmt(s.pressureAtm)}atm → ${s.shift.label}',
            );
          },
        ),
        _ChemSliderRow(
          label: '压强 P=${_fmt(_state.pressureAtm)}atm',
          sliderKey: const ValueKey('chem-press-slider'),
          value: _state.pressureAtm,
          min: 0.1,
          max: 10.0,
          divisions: 99,
          onChanged: (v) => _update(_state.copyWith(pressureAtm: double.parse(v.toStringAsFixed(1)))),
        ),
        _ChemSliderRow(
          label: '反应物 ${_fmt(_state.reactantFactor)}×',
          sliderKey: const ValueKey('chem-conc-slider'),
          value: _state.reactantFactor,
          min: 0.1,
          max: 5.0,
          divisions: 49,
          onChanged: (v) => _update(_state.copyWith(reactantFactor: double.parse(v.toStringAsFixed(1)))),
        ),
      ],
    );
  }
}

// ── CustomPainters ──────────────────────────────────────────────────────────

class _TitrationCurvePainter extends CustomPainter {
  const _TitrationCurvePainter({
    required this.spec,
    required this.state,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduChemistryLabSpec spec;
  final EduTitrationState state;
  final _ChemPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 34.0;
    const padR = 26.0;
    const padT = 18.0;
    const padB = 26.0;
    final plotW = size.width - padL - padR;
    final plotH = size.height - padT - padB;
    if (plotW <= 20 || plotH <= 20) return;

    double xOf(double v) => padL + (v / spec.maxTitrantMl).clamp(0.0, 1.0) * plotW;
    // Decimal molarities can put a boundary volume a few ulps above the limit.
    bool inRange(double v) => v - spec.maxTitrantMl <= spec.maxTitrantMl * 1e-15;
    double yOf(double ph) => padT + plotH - (ph / 14.0).clamp(0.0, 1.0) * plotH;

    // Subtle horizontal grid at pH 2, 4, 7, 10, 12
    for (final phTick in const [2.0, 4.0, 7.0, 10.0, 12.0]) {
      final y = yOf(phTick);
      final isNeutral = phTick == 7.0;
      if (isNeutral) {
        _drawDashed(
          canvas,
          Offset(padL, y),
          Offset(padL + plotW, y),
          Paint()
            ..color = palette.textMuted.withValues(alpha: 0.55)
            ..strokeWidth = 1.1,
        );
      } else {
        canvas.drawLine(
          Offset(padL, y),
          Offset(padL + plotW, y),
          Paint()
            ..color = palette.grid
            ..strokeWidth = 0.8,
        );
      }
      _paintText(canvas, '${phTick.toInt()}', Offset(10, y - 6), palette.textMuted, textStyle);
    }

    // Indicator transition strips along right edge
    final phenRect = Rect.fromLTRB(padL + plotW + 4, yOf(10.0), padL + plotW + 12, yOf(8.2));
    canvas.drawRRect(
      RRect.fromRectAndRadius(phenRect, const Radius.circular(3)),
      Paint()..color = const Color(0xFFEC4899).withValues(alpha: 0.55),
    );
    final methylRect = Rect.fromLTRB(padL + plotW + 14, yOf(4.4), padL + plotW + 22, yOf(3.1));
    canvas.drawRRect(
      RRect.fromRectAndRadius(methylRect, const Radius.circular(3)),
      Paint()..color = const Color(0xFFF97316).withValues(alpha: 0.65),
    );

    // Weak acid buffer region shading around half-equivalence
    if (spec.acidStrength == EduAcidStrength.weak && state.pKa != null) {
      final vHalf = state.halfEquivalenceVolumeMl;
      final bufLeft = xOf((vHalf - state.equivalenceVolumeMl * 0.25).clamp(0.0, spec.maxTitrantMl));
      final bufRight = xOf((vHalf + state.equivalenceVolumeMl * 0.25).clamp(0.0, spec.maxTitrantMl));
      canvas.drawRect(
        Rect.fromLTRB(bufLeft, padT, bufRight, padT + plotH),
        Paint()..color = palette.amber.withValues(alpha: palette.isDark ? 0.14 : 0.10),
      );
      if (inRange(vHalf)) {
        final halfX = xOf(vHalf);
        final halfY = yOf(state.pKa!);
        canvas.drawCircle(Offset(halfX, halfY), 4.0, Paint()..color = palette.amber);
        _paintText(
          canvas,
          'pH=pKa (${_fmt(state.pKa!, digits: 2)})',
          Offset((halfX - 24).clamp(padL + 2, padL + plotW - 84), (halfY - 17).clamp(padT, padT + plotH - 14)),
          palette.amber,
          textStyle,
          bold: true,
        );
      }
    }

    // Axes
    final axisPaint = Paint()
      ..color = palette.textMuted.withValues(alpha: 0.8)
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(padL, padT), Offset(padL, padT + plotH), axisPaint);
    canvas.drawLine(Offset(padL, padT + plotH), Offset(padL + plotW, padT + plotH), axisPaint);

    // Plot titration curve (dense sampling around equivalence point for crisp jump)
    const sampleCount = 140;
    final visibleSamples = (sampleCount * drawProgress).round().clamp(1, sampleCount);
    final curvePath = Path();
    for (var i = 0; i <= visibleSamples; i++) {
      final v = spec.maxTitrantMl * (i / sampleCount);
      final ph = EduChemistrySolver.computePh(
        acidStrength: spec.acidStrength,
        acidVolumeMl: spec.acidVolumeMl,
        acidMolarity: spec.acidMolarity,
        baseMolarity: spec.baseMolarity,
        titrantVolumeMl: v,
        acidKa: spec.acidKa,
      );
      final pt = Offset(xOf(v), yOf(ph));
      if (i == 0) {
        curvePath.moveTo(pt.dx, pt.dy);
      } else {
        curvePath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = palette.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    // Mark equivalence point
    if (inRange(state.equivalenceVolumeMl)) {
      final eqX = xOf(state.equivalenceVolumeMl);
      final eqY = yOf(state.equivalencePh);
      _drawDashed(
        canvas,
        Offset(eqX, eqY),
        Offset(eqX, padT + plotH),
        Paint()
          ..color = palette.secondary.withValues(alpha: 0.7)
          ..strokeWidth = 1.1,
      );
      canvas.drawCircle(Offset(eqX, eqY), 4.5, Paint()..color = palette.secondary);
      _paintText(
        canvas,
        '当量点(${_fmt(state.equivalencePh, digits: 1)})',
        Offset((eqX + 5).clamp(padL + 4, padL + plotW - 76), (eqY - 12).clamp(padT, padT + plotH - 14)),
        palette.secondary,
        textStyle,
        bold: true,
      );
    }

    // Live draggable cursor
    final curX = xOf(state.titrantVolumeMl);
    final curY = yOf(state.pH);
    canvas.drawLine(
      Offset(curX, padT),
      Offset(curX, padT + plotH),
      Paint()
        ..color = palette.accent.withValues(alpha: 0.5)
        ..strokeWidth = 1.3,
    );
    canvas.drawCircle(Offset(curX, curY), 9.0, Paint()..color = palette.accent.withValues(alpha: 0.22));
    canvas.drawCircle(Offset(curX, curY), 5.2, Paint()..color = palette.accent);

    // Axis captions
    _paintText(canvas, 'pH', Offset(6, 3), palette.textMuted, textStyle, bold: true);
    _paintText(
      canvas,
      'V(NaOH) / mL · 可直接左右拖动游标',
      Offset(padL + 6, padT + plotH + 7),
      palette.textMuted,
      textStyle,
    );
  }

  @override
  bool shouldRepaint(covariant _TitrationCurvePainter oldDelegate) =>
      oldDelegate.spec != spec ||
      oldDelegate.state.titrantVolumeMl != state.titrantVolumeMl ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

class _EquilibriumGaugePainter extends CustomPainter {
  const _EquilibriumGaugePainter({
    required this.state,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduEquilibriumState state;
  final _ChemPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 60 || size.height < 60) return;

    const padX = 20.0;
    final barW = size.width - padX * 2;
    final barY = 58.0;
    const barH = 16.0;
    final midX = size.width * 0.5;

    // Gauge track: left green (Q < K -> Forward), right coral (Q > K -> Reverse)
    final leftRect = Rect.fromLTWH(padX, barY, barW * 0.5, barH);
    final rightRect = Rect.fromLTWH(midX, barY, barW * 0.5, barH);
    canvas.drawRRect(
      RRect.fromRectAndCorners(leftRect, topLeft: const Radius.circular(8), bottomLeft: const Radius.circular(8)),
      Paint()..color = palette.success.withValues(alpha: palette.isDark ? 0.28 : 0.20),
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(rightRect, topRight: const Radius.circular(8), bottomRight: const Radius.circular(8)),
      Paint()..color = palette.accent.withValues(alpha: palette.isDark ? 0.28 : 0.20),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padX, barY, barW, barH), const Radius.circular(8)),
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Center equilibrium line (Q = K)
    canvas.drawLine(
      Offset(midX, barY - 10),
      Offset(midX, barY + barH + 10),
      Paint()
        ..color = palette.primary
        ..strokeWidth = 2.0,
    );
    _paintText(canvas, 'Q = K', Offset(midX - 15, barY - 24), palette.primary, textStyle, bold: true);
    _paintText(canvas, 'Q < K (正向 →)', Offset(padX, barY - 20), palette.success, textStyle, bold: true);
    _paintText(canvas, '(← 逆向) Q > K', Offset(size.width - padX - 78, barY - 20), palette.accent, textStyle, bold: true);

    // Pointer position mapped smoothly via tanh of log10(Q/K)
    final norm = (math.atan(state.log10QOverK * 0.55) / (math.pi * 0.5)).clamp(-0.96, 0.96);
    final needleX = midX + norm * (barW * 0.48) * drawProgress;
    final needleColor = switch (state.shift) {
      EduEquilibriumShift.forward => palette.success,
      EduEquilibriumShift.reverse => palette.accent,
      EduEquilibriumShift.balanced => palette.primary,
    };

    // Glowing needle marker
    canvas.drawCircle(Offset(needleX, barY + barH * 0.5), 11.0, Paint()..color = needleColor.withValues(alpha: 0.22));
    canvas.drawCircle(Offset(needleX, barY + barH * 0.5), 6.2, Paint()..color = needleColor);

    // Comparative Q vs K bars below gauge
    final logQ = math.log(math.max(state.reactionQuotientQ, 1e-12)) / math.ln10;
    final logK = math.log(math.max(state.kAtT, 1e-12)) / math.ln10;
    double barFrac(double lg) => ((lg + 6.0) / 12.0).clamp(0.08, 0.96);

    final row1Y = barY + 42.0;
    final row2Y = barY + 64.0;
    final maxBarLen = math.max(40.0, barW - 76.0);

    _paintText(canvas, 'lg Q', Offset(padX, row1Y), palette.amber, textStyle, bold: true);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padX + 40, row1Y + 1, maxBarLen * barFrac(logQ) * drawProgress, 11), const Radius.circular(5)),
      Paint()..color = palette.amber.withValues(alpha: 0.78),
    );
    _paintText(canvas, _fmt(logQ, digits: 2), Offset(padX + 44 + maxBarLen * barFrac(logQ) * drawProgress, row1Y), palette.textMuted, textStyle);

    _paintText(canvas, 'lg K', Offset(padX, row2Y), palette.primary, textStyle, bold: true);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(padX + 40, row2Y + 1, maxBarLen * barFrac(logK) * drawProgress, 11), const Radius.circular(5)),
      Paint()..color = palette.primary.withValues(alpha: 0.78),
    );
    _paintText(canvas, _fmt(logK, digits: 2), Offset(padX + 44 + maxBarLen * barFrac(logK) * drawProgress, row2Y), palette.textMuted, textStyle);
  }

  @override
  bool shouldRepaint(covariant _EquilibriumGaugePainter oldDelegate) =>
      oldDelegate.state.log10QOverK != state.log10QOverK ||
      oldDelegate.state.kAtT != state.kAtT ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

// ── Shared Subwidgets & Adaptive Palette ────────────────────────────────────

Color _phenolphthaleinColor(double ph, bool isDark) {
  if (ph < 8.2) return isDark ? const Color(0xFF64748B) : const Color(0xFFCBD5E1);
  if (ph >= 10.0) return const Color(0xFFDB2777);
  final t = ((ph - 8.2) / 1.8).clamp(0.0, 1.0);
  return Color.lerp(const Color(0xFFF9A8D4), const Color(0xFFDB2777), t)!;
}

Color _methylOrangeColor(double ph) {
  if (ph < 3.1) return const Color(0xFFDC2626);
  if (ph >= 4.4) return const Color(0xFFEAB308);
  final t = ((ph - 3.1) / 1.3).clamp(0.0, 1.0);
  return Color.lerp(const Color(0xFFDC2626), const Color(0xFFEAB308), t)!;
}

class _IndicatorSwatchPill extends StatelessWidget {
  const _IndicatorSwatchPill({
    super.key,
    required this.palette,
    required this.name,
    required this.stateText,
    required this.swatchColor,
  });

  final _ChemPalette palette;
  final String name;
  final String stateText;
  final Color swatchColor;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.labelSmall ?? const TextStyle(fontSize: 11);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: swatchColor,
              shape: BoxShape.circle,
              border: Border.all(color: palette.border, width: 0.8),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '$name：$stateText',
            style: base.copyWith(color: palette.textPrimary, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ChemChip extends StatelessWidget {
  const _ChemChip({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final _ChemPalette palette;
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

class _ChemPill extends StatelessWidget {
  const _ChemPill({
    required this.palette,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final _ChemPalette palette;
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

class _ChemSliderRow extends StatelessWidget {
  const _ChemSliderRow({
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
    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 92, maxWidth: 136),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(Theme.of(context).textTheme.labelSmall ?? const TextStyle(fontSize: 11)),
          ),
        ),
        Expanded(
          child: StylusSlider(
            child: Slider(
              key: sliderKey,
              value: value,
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

final class _ChemPalette {
  const _ChemPalette({
    required this.isDark,
    required this.cardBg,
    required this.plotBg,
    required this.chipBg,
    required this.border,
    required this.grid,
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
  final Color grid;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color accentBg;
  final Color amber;
  final Color success;
  final Color successBg;
  final Color textPrimary;
  final Color textMuted;

  factory _ChemPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);
    return _ChemPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.85),
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.74) : scheme.surfaceContainerLowest,
      chipBg: scheme.surfaceContainerLow,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.78),
      grid: scheme.outlineVariant.withValues(alpha: isDark ? 0.28 : 0.45),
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

String _fmtSci(double v) {
  if (!v.isFinite) return '—';
  if (v == 0) return '0';
  final abs = v.abs();
  if (abs >= 0.01 && abs < 1000.0) return _fmt(v, digits: 2);
  return v.toStringAsExponential(2);
}
