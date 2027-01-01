// Bret Victor-style Direct-Manipulation Live Scrubbable Equations widget for
// DSH-EDU Academic Studio.
//
// Features:
// - Live Formula Banner with inline tactile scrub-pills (drag horizontally on
//   any parameter pill to scrub at 120fps, tap to open precision fine-adjust,
//   double-tap to reset to default).
// - RepaintBoundary-isolated Academic Studio function graph painter: axes with
//   adaptive ticks, discontinuity-safe curve strokes, optional shaded definite
//   integral region, real-root dots with coordinates, local extrema markers,
//   and a draggable probe with live tangent line + (x, f(x), f'(x)) readout.
// - Compact Numerical Invariant Strip + subtle preset switcher.
// - Wrapped in [EduBoardInteractiveZone] so direct manipulation never fights
//   whiteboard canvas panning, and responsive across 360px / 768px / 1280px in
//   both light and dark themes.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_live_equation_model.dart';
import '../../feel/feel.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_labs.dart' show EduBoardInteractiveZone;

// ---------------------------------------------------------------------------
// Adaptive Academic Studio Palette
// ---------------------------------------------------------------------------

final class _LiveEqPalette {
  const _LiveEqPalette({
    required this.isDark,
    required this.cardBg,
    required this.bannerBg,
    required this.plotBg,
    required this.border,
    required this.grid,
    required this.axis,
    required this.curve,
    required this.tangent,
    required this.root,
    required this.extremum,
    required this.integralPos,
    required this.integralNeg,
    required this.pillBg,
    required this.pillActiveBg,
    required this.pillBorder,
    required this.pillActiveBorder,
    required this.pillText,
    required this.textPrimary,
    required this.textMuted,
    required this.chipBg,
  });

  final bool isDark;
  final Color cardBg;
  final Color bannerBg;
  final Color plotBg;
  final Color border;
  final Color grid;
  final Color axis;
  final Color curve;
  final Color tangent;
  final Color root;
  final Color extremum;
  final Color integralPos;
  final Color integralNeg;
  final Color pillBg;
  final Color pillActiveBg;
  final Color pillBorder;
  final Color pillActiveBorder;
  final Color pillText;
  final Color textPrimary;
  final Color textMuted;
  final Color chipBg;

  factory _LiveEqPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);

    final primary = isDark ? const Color(0xFF7CC6FE) : scheme.primary;
    return _LiveEqPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.84 : 0.90),
      bannerBg: isDark ? scheme.surfaceContainerLow.withValues(alpha: 0.78) : scheme.surfaceContainerLowest,
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.72) : scheme.surfaceContainerLowest,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.65 : 0.78),
      grid: scheme.outlineVariant.withValues(alpha: isDark ? 0.25 : 0.42),
      axis: dsh.textTertiary.withValues(alpha: isDark ? 0.82 : 0.74),
      curve: primary,
      tangent: isDark ? const Color(0xFFFF7B6B) : const Color(0xFFDB4B37),
      root: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF0F766E),
      extremum: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      integralPos: isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0D9488),
      integralNeg: isDark ? const Color(0xFFFCA5A5) : const Color(0xFFE11D48),
      pillBg: primary.withValues(alpha: isDark ? 0.16 : 0.10),
      pillActiveBg: primary.withValues(alpha: isDark ? 0.30 : 0.20),
      pillBorder: primary.withValues(alpha: isDark ? 0.48 : 0.38),
      pillActiveBorder: primary.withValues(alpha: isDark ? 0.92 : 0.85),
      pillText: primary,
      textPrimary: scheme.onSurface,
      textMuted: dsh.textTertiary,
      chipBg: scheme.surfaceContainerLow,
    );
  }
}

// ---------------------------------------------------------------------------
// Public Interactive Widget
// ---------------------------------------------------------------------------

/// Direct-manipulation live scrubbable equations instrument.
class EduLiveEquationWidget extends StatefulWidget {
  const EduLiveEquationWidget({
    super.key,
    required this.spec,
    this.presets,
    this.onParamsChanged,
    this.onProbeChanged,
    this.onSpecChanged,
    this.showIntegralDefault = true,
    this.graphHeight = 220.0,
  });

  /// Initial equation specification.
  final EduLiveEquationSpec spec;

  /// Optional external preset list (overrides `spec.presets` when non-empty).
  final List<EduLiveEquationSpec>? presets;

  /// Fired whenever any parameter value changes via scrubbing, fine-adjust, or reset.
  final ValueChanged<Map<String, double>>? onParamsChanged;

  /// Fired whenever the user drags or taps the tangent probe to a new `x`.
  final ValueChanged<double>? onProbeChanged;

  /// Fired whenever the active [EduLiveEquationSpec] updates.
  final ValueChanged<EduLiveEquationSpec>? onSpecChanged;

  /// Whether definite integral shading starts enabled when `integralRange != null`.
  final bool showIntegralDefault;

  /// Plot canvas height in logical pixels.
  final double graphHeight;

  @override
  State<EduLiveEquationWidget> createState() => _EduLiveEquationWidgetState();
}

class _EduLiveEquationWidgetState extends State<EduLiveEquationWidget> {
  late EduLiveEquationSpec _spec;
  late EduLiveEquationAnalysis _analysis;
  late double _initialProbeX;
  late bool _showIntegral;
  String? _selectedParamName;
  String? _scrubbingParamName;
  bool _draggingProbe = false;

  List<EduLiveEquationSpec> get _effectivePresets {
    final external = widget.presets;
    if (external != null && external.isNotEmpty) return external;
    return widget.spec.presets;
  }

  @override
  void initState() {
    super.initState();
    _showIntegral = widget.showIntegralDefault;
    _loadSpec(widget.spec, clearSelection: true);
  }

  @override
  void didUpdateWidget(covariant EduLiveEquationWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      final sameFormula =
          oldWidget.spec.expression == widget.spec.expression && oldWidget.spec.title == widget.spec.title;
      _loadSpec(widget.spec, clearSelection: !sameFormula);
    }
  }

  void _loadSpec(EduLiveEquationSpec spec, {required bool clearSelection}) {
    _spec = spec;
    _initialProbeX = spec.probeX;
    _analysis = EduLiveEquationEvaluator.analyze(spec);
    if (clearSelection) {
      _selectedParamName = null;
      _scrubbingParamName = null;
    } else if (_selectedParamName != null && spec.paramByName(_selectedParamName!) == null) {
      _selectedParamName = null;
    }
  }

  void _updateParam(String name, double rawValue, {bool detentHaptic = false}) {
    final before = _spec.paramByName(name)?.value;
    final next = _spec.withParamValue(name, rawValue);
    final after = next.paramByName(name)?.value;
    if (before == after) return;
    if (detentHaptic) Feel.detent();
    setState(() {
      _spec = next;
      _analysis = EduLiveEquationEvaluator.analyze(next);
    });
    widget.onParamsChanged?.call(next.paramValues);
    widget.onSpecChanged?.call(next);
  }

  void _resetParam(String name) {
    final param = _spec.paramByName(name);
    if (param == null) return;
    Feel.tick();
    _updateParam(name, param.defaultValue);
  }

  void _updateProbeX(double rawX) {
    final span = (_spec.xMax - _spec.xMin).abs();
    final snapStep = span <= 8 ? 0.02 : (span <= 20 ? 0.05 : 0.1);
    final snapped = (rawX / snapStep).roundToDouble() * snapStep;
    final next = _spec.withProbeX(snapped);
    if (next.probeX == _spec.probeX) return;
    setState(() {
      _spec = next;
      _analysis = EduLiveEquationEvaluator.analyze(next);
    });
    widget.onProbeChanged?.call(next.probeX);
    widget.onSpecChanged?.call(next);
  }

  void _resetAll() {
    Feel.tick();
    final next = _spec.resetAll(initialProbeX: _initialProbeX);
    final paramsChanged = _spec.isModified;
    final probeChanged = next.probeX != _spec.probeX;
    setState(() {
      _spec = next;
      _analysis = EduLiveEquationEvaluator.analyze(next);
      _selectedParamName = null;
    });
    if (paramsChanged) widget.onParamsChanged?.call(next.paramValues);
    if (probeChanged) widget.onProbeChanged?.call(next.probeX);
    widget.onSpecChanged?.call(next);
  }

  void _selectPreset(EduLiveEquationSpec preset) {
    Feel.tick();
    final resolved = preset.presets.isEmpty && _spec.presets.isNotEmpty
        ? preset.copyWith(presets: _spec.presets)
        : preset;
    setState(() {
      _loadSpec(resolved, clearSelection: true);
    });
    widget.onParamsChanged?.call(resolved.paramValues);
    widget.onProbeChanged?.call(resolved.probeX);
    widget.onSpecChanged?.call(resolved);
  }

  bool get _canReset => _spec.isModified || (_spec.probeX - _initialProbeX).abs() > 1e-4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _LiveEqPalette.of(context);
    final presets = _effectivePresets;
    final segments = EduLiveEquationEvaluator.buildFormulaSegments(_spec);
    final selectedParam = _selectedParamName == null ? null : _spec.paramByName(_selectedParamName!);

    final pillCounts = <String, int>{};
    Key pillKey(String name) {
      final count = pillCounts.update(name, (n) => n + 1, ifAbsent: () => 1);
      return count == 1 ? ValueKey('live-eq-pill-$name') : ValueKey((name, count));
    }

    // Identify any parameters that weren't matched inline (fallback pills).
    final inlineNames = <String>{
      for (final seg in segments)
        if (seg is EduFormulaParamSegment) seg.paramName,
    };
    final orphanParams = <EduScrubParam>[
      for (final p in _spec.params)
        if (!inlineNames.contains(p.name)) p,
    ];

    return EduBoardInteractiveZone(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
          color: pal.cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: pal.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Header Row ───────────────────────────────────────────────
            Row(
              children: [
                Icon(AppIcons.configure, size: 15, color: pal.curve),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _spec.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(color: pal.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
                if (_spec.integralRange != null) ...[
                  const SizedBox(width: 6),
                  _StudioMiniToggle(
                    key: const ValueKey('live-eq-integral-toggle'),
                    palette: pal,
                    label: '积分面积',
                    selected: _showIntegral,
                    accentColor: pal.integralPos,
                    onTap: () {
                      Feel.tick();
                      setState(() => _showIntegral = !_showIntegral);
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),

            // ── Live Formula Banner with Inline Scrub-Pills ──────────────
            Container(
              key: const ValueKey('live-eq-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: pal.bannerBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: pal.border.withValues(alpha: 0.7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 3,
                    runSpacing: 6,
                    children: [
                      for (final seg in segments)
                        switch (seg) {
                          EduFormulaTextSegment(:final text) => Text(
                            text,
                            style: AppType.tabular(
                              (theme.textTheme.titleMedium ?? const TextStyle(fontSize: 16)).copyWith(
                                color: pal.textPrimary,
                                fontWeight: FontWeight.w500,
                                height: 1.25,
                              ),
                            ),
                          ),
                          EduFormulaParamSegment(:final paramName) => () {
                            final param = _spec.paramByName(paramName);
                            if (param == null) {
                              return Text(paramName, style: theme.textTheme.titleMedium);
                            }
                            return _ScrubParamPill(
                              key: pillKey(param.name),
                              param: param,
                              palette: pal,
                              isSelected: _selectedParamName == param.name,
                              isScrubbing: _scrubbingParamName == param.name,
                              onScrubStart: () => setState(() => _scrubbingParamName = param.name),
                              onScrubEnd: () => setState(() => _scrubbingParamName = null),
                              onValueChanged: (v) => _updateParam(param.name, v, detentHaptic: true),
                              onTap: () {
                                Feel.tick();
                                setState(() {
                                  _selectedParamName = _selectedParamName == param.name ? null : param.name;
                                });
                              },
                              onDoubleTap: () => _resetParam(param.name),
                            );
                          }(),
                        },
                      for (final p in orphanParams)
                        _ScrubParamPill(
                          key: pillKey(p.name),
                          param: p,
                          palette: pal,
                          isSelected: _selectedParamName == p.name,
                          isScrubbing: _scrubbingParamName == p.name,
                          onScrubStart: () => setState(() => _scrubbingParamName = p.name),
                          onScrubEnd: () => setState(() => _scrubbingParamName = null),
                          onValueChanged: (v) => _updateParam(p.name, v, detentHaptic: true),
                          onTap: () {
                            Feel.tick();
                            setState(() {
                              _selectedParamName = _selectedParamName == p.name ? null : p.name;
                            });
                          },
                          onDoubleTap: () => _resetParam(p.name),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _analysis.interpolatedFormula,
                          key: const ValueKey('live-eq-interpolated'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.tabular(AppType.monoLabel(color: pal.textMuted)),
                        ),
                      ),
                      if (_spec.params.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          '拖参数 · 双击复位',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: pal.textMuted.withValues(alpha: 0.8),
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            // ── Optional Precision Fine-Adjust Bar (on Pill Tap) ─────────
            if (selectedParam != null) ...[
              const SizedBox(height: 8),
              _FineAdjustBar(
                param: selectedParam,
                palette: pal,
                onChanged: (v) => _updateParam(selectedParam.name, v),
                onStep: (delta) {
                  Feel.tick();
                  _updateParam(selectedParam.name, selectedParam.stepBy(delta).value);
                },
                onReset: () => _resetParam(selectedParam.name),
                onClose: () => setState(() => _selectedParamName = null),
              ),
            ],

            const SizedBox(height: 8),

            if (!_analysis.isValid && _analysis.errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: pal.integralNeg.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.integralNeg.withValues(alpha: 0.45)),
                ),
                child: Text(
                  _analysis.errorMessage!,
                  style: theme.textTheme.labelSmall?.copyWith(color: pal.integralNeg),
                ),
              ),
              const SizedBox(height: 8),
            ],

            // ── 120fps Live Graph Canvas inside RepaintBoundary ──────────
            LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(120.0, constraints.maxWidth);
                const padL = 34.0;
                const padR = 14.0;
                final plotW = math.max(10.0, width - padL - padR);

                void handlePointer(Offset localPos) {
                  final frac = ((localPos.dx - padL) / plotW).clamp(0.0, 1.0);
                  final lo = math.min(_spec.xMin, _spec.xMax);
                  final hi = math.max(_spec.xMin, _spec.xMax);
                  _updateProbeX(lo + frac * (hi - lo));
                }

                return GestureDetector(
                  key: const ValueKey('live-eq-graph'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => handlePointer(d.localPosition),
                  onHorizontalDragStart: (d) {
                    setState(() => _draggingProbe = true);
                    handlePointer(d.localPosition);
                  },
                  onHorizontalDragUpdate: (d) => handlePointer(d.localPosition),
                  onHorizontalDragEnd: (_) => setState(() => _draggingProbe = false),
                  onHorizontalDragCancel: () => setState(() => _draggingProbe = false),
                  child: SizedBox(
                    width: width,
                    height: widget.graphHeight,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _LiveEquationGraphPainter(
                          analysis: _analysis,
                          showIntegral: _showIntegral,
                          draggingProbe: _draggingProbe,
                          palette: pal,
                          labelStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

            const SizedBox(height: 8),

            // ── Compact Numerical Invariant Strip ────────────────────────
            _NumericalInvariantStrip(
              key: const ValueKey('live-eq-invariants'),
              analysis: _analysis,
              palette: pal,
              canReset: _canReset,
              onReset: _resetAll,
            ),

            // ── Subtle Preset Switcher (when multiple presets provided) ──
            if (presets.length > 1) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < presets.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _PresetChip(
                        key: ValueKey('live-eq-preset-$i'),
                        label: presets[i].title,
                        selected: presets[i].expression == _spec.expression && presets[i].title == _spec.title,
                        palette: pal,
                        onTap: () => _selectPreset(presets[i]),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Inline Tactile Scrub-Pill
// ---------------------------------------------------------------------------

class _ScrubParamPill extends StatefulWidget {
  const _ScrubParamPill({
    super.key,
    required this.param,
    required this.palette,
    required this.isSelected,
    required this.isScrubbing,
    required this.onScrubStart,
    required this.onScrubEnd,
    required this.onValueChanged,
    required this.onTap,
    required this.onDoubleTap,
  });

  final EduScrubParam param;
  final _LiveEqPalette palette;
  final bool isSelected;
  final bool isScrubbing;
  final VoidCallback onScrubStart;
  final VoidCallback onScrubEnd;
  final ValueChanged<double> onValueChanged;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<_ScrubParamPill> createState() => _ScrubParamPillState();
}

class _ScrubParamPillState extends State<_ScrubParamPill> {
  double _dragStartValue = 0.0;
  double _accumulatedDx = 0.0;

  void _onDragStart(DragStartDetails details) {
    _dragStartValue = widget.param.value;
    _accumulatedDx = 0.0;
    widget.onScrubStart();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _accumulatedDx += details.delta.dx;
    final span = (widget.param.upperBound - widget.param.lowerBound).abs();
    // Map ~180px of horizontal scrub across the full parameter range, with a
    // minimum floor of 1 step per 8px so narrow or wide ranges both feel crisp.
    const fullSweepPx = 180.0;
    final unitsPerPx = span > 0 ? math.max(span / fullSweepPx, widget.param.effectiveStep / 8.0) : 0.01;
    final nextVal = _dragStartValue + _accumulatedDx * unitsPerPx;
    widget.onValueChanged(nextVal);
  }

  void _onDragEnd([Object? _]) {
    widget.onScrubEnd();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = widget.palette;
    final p = widget.param;
    final active = widget.isScrubbing || widget.isSelected;
    final unitSuffix = p.unit != null ? ' ${p.unit}' : '';

    return Semantics(
      label: '可拖动参数 ${p.label}，当前值 ${p.formatValue()}$unitSuffix，左右拖动调整，双击重置',
      slider: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTap: widget.onDoubleTap,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          onHorizontalDragCancel: _onDragEnd,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: active ? pal.pillActiveBg : pal.pillBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: active ? pal.pillActiveBorder : pal.pillBorder, width: active ? 1.4 : 1.0),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(7, 3, 7, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${p.label}=${p.formatValue()}$unitSuffix',
                        style: AppType.tabular(
                          (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                            color: pal.pillText,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(AppIcons.swap, size: 11, color: pal.pillText.withValues(alpha: active ? 0.95 : 0.62)),
                    ],
                  ),
                ),
                // Micro proportional progress bar along the bottom edge of the pill.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 2.0,
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: p.normalizedFraction.clamp(0.02, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: pal.pillText.withValues(alpha: active ? 0.9 : 0.45)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Precision Fine-Adjust Drawer (shown when a scrub-pill is tapped)
// ---------------------------------------------------------------------------

class _FineAdjustBar extends StatelessWidget {
  const _FineAdjustBar({
    required this.param,
    required this.palette,
    required this.onChanged,
    required this.onStep,
    required this.onReset,
    required this.onClose,
  });

  final EduScrubParam param;
  final _LiveEqPalette palette;
  final ValueChanged<double> onChanged;
  final ValueChanged<int> onStep;
  final VoidCallback onReset;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lo = param.lowerBound;
    final hi = param.upperBound;
    final rawDivs = ((hi - lo) / param.effectiveStep).round();
    final divisions = rawDivs >= 2 && rawDivs <= 400 ? rawDivs : null;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.pillBorder.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  param.description != null
                      ? '${param.label} = ${param.formatValue()}${param.unit != null ? ' ${param.unit}' : ''} · ${param.description}'
                      : '${param.label} = ${param.formatValue()}${param.unit != null ? ' ${param.unit}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(
                    theme.textTheme.labelMedium!.copyWith(color: palette.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              if (param.isModified)
                IconButton(
                  tooltip: '重置参数',
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: onReset,
                  icon: Icon(AppIcons.restart, color: palette.pillText),
                ),
              IconButton(
                tooltip: '收起微调',
                visualDensity: VisualDensity.compact,
                iconSize: 14,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                onPressed: onClose,
                icon: Icon(AppIcons.close, color: palette.textMuted),
              ),
            ],
          ),
          Row(
            children: [
              _NudgeButton(
                key: ValueKey('live-eq-fine-dec-${param.name}'),
                icon: AppIcons.decrement,
                palette: palette,
                onTap: () => onStep(-1),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: Slider(
                    key: ValueKey('live-eq-fine-slider-${param.name}'),
                    value: param.value.clamp(lo, hi),
                    min: lo,
                    max: hi,
                    divisions: divisions,
                    onChanged: onChanged,
                  ),
                ),
              ),
              _NudgeButton(
                key: ValueKey('live-eq-fine-inc-${param.name}'),
                icon: AppIcons.increment,
                palette: palette,
                onTap: () => onStep(1),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NudgeButton extends StatelessWidget {
  const _NudgeButton({super.key, required this.icon, required this.palette, required this.onTap});

  final IconData icon;
  final _LiveEqPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(6),
    child: Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.pillBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: palette.pillBorder),
      ),
      child: Icon(icon, size: 12, color: palette.pillText),
    ),
  );
}

// ---------------------------------------------------------------------------
// Academic Studio Live Graph Painter (120fps RepaintBoundary)
// ---------------------------------------------------------------------------

class _LiveEquationGraphPainter extends CustomPainter {
  const _LiveEquationGraphPainter({
    required this.analysis,
    required this.showIntegral,
    required this.draggingProbe,
    required this.palette,
    required this.labelStyle,
  });

  final EduLiveEquationAnalysis analysis;
  final bool showIntegral;
  final bool draggingProbe;
  final _LiveEqPalette palette;
  final TextStyle labelStyle;

  static const double _padL = 34.0;
  static const double _padR = 14.0;
  static const double _padT = 14.0;
  static const double _padB = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    final spec = analysis.spec;
    final plotW = math.max(10.0, size.width - _padL - _padR);
    final plotH = math.max(10.0, size.height - _padT - _padB);
    final plotRect = Rect.fromLTWH(_padL, _padT, plotW, plotH);
    final plotRRect = RRect.fromRectAndRadius(plotRect, const Radius.circular(10));

    final xMin = math.min(spec.xMin, spec.xMax);
    final xMax = math.max(spec.xMin, spec.xMax);
    final yMin = math.min(spec.yMin, spec.yMax);
    final yMax = math.max(spec.yMin, spec.yMax);
    final xSpan = math.max(1e-6, xMax - xMin);
    final ySpan = math.max(1e-6, yMax - yMin);

    double toX(double vx) => _padL + ((vx - xMin) / xSpan) * plotW;
    double toY(double vy) => _padT + (1.0 - (vy - yMin) / ySpan) * plotH;

    // 1. Plot backdrop & subtle grid
    canvas.drawRRect(plotRRect, Paint()..color = palette.plotBg);

    final xTickStep = _computeTickStep(xSpan, maxTicks: math.max(4, (plotW / 56).floor()));
    final yTickStep = _computeTickStep(ySpan, maxTicks: math.max(3, (plotH / 42).floor()));
    final gridPaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 0.9;

    canvas.save();
    canvas.clipRRect(plotRRect);

    for (final tx in _generateTicks(xMin, xMax, xTickStep)) {
      final px = toX(tx);
      canvas.drawLine(Offset(px, _padT), Offset(px, _padT + plotH), gridPaint);
    }
    for (final ty in _generateTicks(yMin, yMax, yTickStep)) {
      final py = toY(ty);
      canvas.drawLine(Offset(_padL, py), Offset(_padL + plotW, py), gridPaint);
    }

    // 2. Coordinate axes
    final axisPaint = Paint()
      ..color = palette.axis
      ..strokeWidth = 1.25;
    final zeroY = toY(0.0);
    final zeroX = toX(0.0);
    if (zeroY >= _padT && zeroY <= _padT + plotH) {
      canvas.drawLine(Offset(_padL, zeroY), Offset(_padL + plotW, zeroY), axisPaint);
    }
    if (zeroX >= _padL && zeroX <= _padL + plotW) {
      canvas.drawLine(Offset(zeroX, _padT), Offset(zeroX, _padT + plotH), axisPaint);
    }

    // 3. Optional definite integral shaded area
    final integral = analysis.integral;
    if (showIntegral && integral != null && integral.shadedSegments.isNotEmpty) {
      _paintIntegralArea(canvas, integral, toX, toY, zeroY.clamp(_padT, _padT + plotH));
    }

    // 4. Function curve segments (clean breaks across discontinuities/asymptotes)
    final curvePaint = Paint()
      ..color = palette.curve
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final seg in analysis.segments) {
      if (seg.points.length < 2) continue;
      final path = Path();
      for (var i = 0; i < seg.points.length; i++) {
        final pt = seg.points[i];
        final px = toX(pt.x);
        final py = toY(pt.y).clamp(_padT - 80.0, _padT + plotH + 80.0);
        if (i == 0) {
          path.moveTo(px, py);
        } else {
          path.lineTo(px, py);
        }
      }
      canvas.drawPath(path, curvePaint);
    }

    // 5. Local extrema diamond markers
    for (final ex in analysis.extrema) {
      if (ex.y < yMin || ex.y > yMax) continue;
      final cx = toX(ex.x);
      final cy = toY(ex.y);
      final diamond = Path()
        ..moveTo(cx, cy - 4.5)
        ..lineTo(cx + 4.5, cy)
        ..lineTo(cx, cy + 4.5)
        ..lineTo(cx - 4.5, cy)
        ..close();
      canvas.drawPath(diamond, Paint()..color = palette.extremum);
      canvas.drawPath(
        diamond,
        Paint()
          ..color = palette.plotBg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 6. Real-root markers + non-overlapping coordinate tags
    double lastRootLabelRight = -1e9;
    final axisYForRoots = toY(0.0);
    if (axisYForRoots >= _padT - 6 && axisYForRoots <= _padT + plotH + 6) {
      for (final root in analysis.roots) {
        final rx = toX(root.x);
        final ry = axisYForRoots;
        canvas.drawCircle(Offset(rx, ry), 5.6, Paint()..color = palette.root.withValues(alpha: 0.22));
        canvas.drawCircle(Offset(rx, ry), 3.6, Paint()..color = palette.root);
        canvas.drawCircle(
          Offset(rx, ry),
          3.6,
          Paint()
            ..color = palette.plotBg
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );

        final text = '(${EduLiveEquationEvaluator.formatNumber(root.x)}, 0)';
        final tp = _layoutText(text, palette.root, bold: true, fontSize: 10);
        final labelLeft = (rx - tp.width / 2).clamp(_padL + 2, _padL + plotW - tp.width - 2);
        if (labelLeft > lastRootLabelRight + 4) {
          final labelTop = (ry + 7 + tp.height <= _padT + plotH) ? ry + 7 : ry - tp.height - 7;
          tp.paint(canvas, Offset(labelLeft, labelTop));
          lastRootLabelRight = labelLeft + tp.width;
        }
      }
    }

    // 7. Draggable tangent & probe handle
    _paintProbeAndTangent(canvas, plotRect, toX, toY, xMin, xMax, yMin, yMax);

    canvas.restore();

    // 8. Outer crisp frame
    canvas.drawRRect(
      plotRRect,
      Paint()
        ..color = palette.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // 9. Axis tick labels outside the clipped plot region
    double lastXTickRight = -1e9;
    for (final tx in _generateTicks(xMin, xMax, xTickStep)) {
      final px = toX(tx);
      final label = EduLiveEquationEvaluator.formatNumber(tx, maxDecimals: 2);
      final tp = _layoutText(label, palette.textMuted, fontSize: 10);
      final left = px - tp.width / 2;
      if (left >= _padL - 4 && left + tp.width <= _padL + plotW + 4 && left > lastXTickRight + 6) {
        tp.paint(canvas, Offset(left, _padT + plotH + 4));
        lastXTickRight = left + tp.width;
      }
    }
    double lastYTickBottom = -1e9;
    for (final ty in _generateTicks(yMin, yMax, yTickStep).reversed) {
      final py = toY(ty);
      final label = EduLiveEquationEvaluator.formatNumber(ty, maxDecimals: 2);
      final tp = _layoutText(label, palette.textMuted, fontSize: 10);
      final top = py - tp.height / 2;
      if (top >= _padT - 2 && top + tp.height <= _padT + plotH + 2 && top > lastYTickBottom + 4) {
        tp.paint(canvas, Offset(math.max(2.0, _padL - tp.width - 4), top));
        lastYTickBottom = top + tp.height;
      }
    }
  }

  void _paintIntegralArea(
    Canvas canvas,
    EduIntegralSnapshot integral,
    double Function(double) toX,
    double Function(double) toY,
    double baselineY,
  ) {
    final posFill = Paint()..color = palette.integralPos.withValues(alpha: palette.isDark ? 0.24 : 0.20);
    final negFill = Paint()..color = palette.integralNeg.withValues(alpha: palette.isDark ? 0.24 : 0.18);

    for (final seg in integral.shadedSegments) {
      if (seg.points.length < 2) continue;
      for (var i = 0; i < seg.points.length - 1; i++) {
        final p0 = seg.points[i];
        final p1 = seg.points[i + 1];
        final x0 = toX(p0.x);
        final y0 = toY(p0.y).clamp(_padT - 60.0, _padT + 400.0);
        final x1 = toX(p1.x);
        final y1 = toY(p1.y).clamp(_padT - 60.0, _padT + 400.0);
        final trap = Path()
          ..moveTo(x0, baselineY)
          ..lineTo(x0, y0)
          ..lineTo(x1, y1)
          ..lineTo(x1, baselineY)
          ..close();
        final avgY = 0.5 * (p0.y + p1.y);
        canvas.drawPath(trap, avgY >= 0 ? posFill : negFill);
      }
    }

    // Dashed vertical bounds at lower & upper limits.
    final boundPaint = Paint()
      ..color = palette.integralPos.withValues(alpha: 0.7)
      ..strokeWidth = 1.1;
    for (final limit in <double>[integral.lower, integral.upper]) {
      final lx = toX(limit);
      _drawDashedLine(canvas, Offset(lx, _padT), Offset(lx, baselineY), boundPaint);
    }
  }

  void _paintProbeAndTangent(
    Canvas canvas,
    Rect plotRect,
    double Function(double) toX,
    double Function(double) toY,
    double xMin,
    double xMax,
    double yMin,
    double yMax,
  ) {
    final probe = analysis.probe;
    final px = toX(probe.x);
    final guidePaint = Paint()
      ..color = palette.tangent.withValues(alpha: 0.42)
      ..strokeWidth = 1.1;
    _drawDashedLine(canvas, Offset(px, plotRect.top), Offset(px, plotRect.bottom), guidePaint);

    final y0 = probe.y;
    if (y0 == null || !y0.isFinite) return;
    final py = toY(y0);

    // Tangent line extending across visible width around probeX.
    final slope = probe.derivative;
    if (slope != null && slope.isFinite) {
      final halfSpan = (xMax - xMin) * 0.28;
      final lx = probe.x - halfSpan;
      final rx = probe.x + halfSpan;
      final ly = probe.evalTangent(lx);
      final ry = probe.evalTangent(rx);
      if (ly != null && ry != null) {
        canvas.drawLine(
          Offset(toX(lx), toY(ly)),
          Offset(toX(rx), toY(ry)),
          Paint()
            ..color = palette.tangent
            ..strokeWidth = 1.9
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    if (py < plotRect.top - 12 || py > plotRect.bottom + 12) return;

    // Tactile handle dot
    final haloR = draggingProbe ? 12.5 : 8.5;
    canvas.drawCircle(Offset(px, py), haloR, Paint()..color = palette.tangent.withValues(alpha: 0.22));
    canvas.drawCircle(Offset(px, py), 4.8, Paint()..color = palette.tangent);
    canvas.drawCircle(
      Offset(px, py),
      4.8,
      Paint()
        ..color = palette.plotBg
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Floating compact readout badge near the probe handle.
    final xStr = EduLiveEquationEvaluator.formatNumber(probe.x);
    final yStr = EduLiveEquationEvaluator.formatNumber(y0);
    final badgeText = '($xStr, $yStr)';
    final tp = _layoutText(badgeText, palette.textPrimary, bold: true, fontSize: 10);
    const hPad = 6.0;
    const vPad = 3.0;
    final boxW = tp.width + hPad * 2;
    final boxH = tp.height + vPad * 2;
    final left = (px + 9 + boxW <= plotRect.right - 2)
        ? (px + 9)
        : (px - 9 - boxW).clamp(plotRect.left + 2, plotRect.right - boxW - 2);
    final top = (py - boxH - 8 >= plotRect.top + 2)
        ? (py - boxH - 8)
        : (py + 10).clamp(plotRect.top + 2, plotRect.bottom - boxH - 2);

    final badgeRect = RRect.fromRectAndRadius(Rect.fromLTWH(left, top, boxW, boxH), const Radius.circular(6));
    canvas.drawRRect(badgeRect, Paint()..color = palette.cardBg.withValues(alpha: 0.92));
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = palette.tangent.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, Offset(left + hPad, top + vPad));
  }

  TextPainter _layoutText(String text, Color color, {bool bold = false, double fontSize = 10}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: AppType.tabular(
          labelStyle.copyWith(fontSize: fontSize, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w500),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp;
  }

  @override
  bool shouldRepaint(covariant _LiveEquationGraphPainter oldDelegate) =>
      oldDelegate.analysis != analysis ||
      oldDelegate.showIntegral != showIntegral ||
      oldDelegate.draggingProbe != draggingProbe ||
      oldDelegate.palette.isDark != palette.isDark;
}

// ---------------------------------------------------------------------------
// Compact Numerical Invariant Strip & Helper Chips
// ---------------------------------------------------------------------------

class _NumericalInvariantStrip extends StatelessWidget {
  const _NumericalInvariantStrip({
    super.key,
    required this.analysis,
    required this.palette,
    required this.canReset,
    required this.onReset,
  });

  final EduLiveEquationAnalysis analysis;
  final _LiveEqPalette palette;
  final bool canReset;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final probe = analysis.probe;
    final x0Str = EduLiveEquationEvaluator.formatNumber(probe.x);
    final y0Str = probe.y != null ? EduLiveEquationEvaluator.formatNumber(probe.y!) : '—';
    final slopeStr = probe.derivative != null ? EduLiveEquationEvaluator.formatNumber(probe.derivative!) : '—';

    final rootsStr = analysis.roots.isEmpty
        ? '无实根'
        : analysis.roots.take(3).map((r) => EduLiveEquationEvaluator.formatNumber(r.x)).join(', ') +
              (analysis.roots.length > 3 ? '…' : '');

    final integral = analysis.integral;
    final integralStr = integral == null
        ? null
        : (integral.value != null ? EduLiveEquationEvaluator.formatNumber(integral.value!, maxDecimals: 3) : '发散/无定义');

    final firstExtremum = analysis.extrema.isNotEmpty ? analysis.extrema.first : null;

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _InvariantPill(label: '零点', value: rootsStr, accent: palette.root, palette: palette),
        _InvariantPill(label: '斜率 f\'($x0Str)', value: slopeStr, accent: palette.tangent, palette: palette),
        _InvariantPill(label: '探针', value: '($x0Str, $y0Str)', accent: palette.curve, palette: palette),
        if (integral != null && integralStr != null)
          _InvariantPill(
            label:
                '定积分 ∫[${EduLiveEquationEvaluator.formatNumber(integral.lower)},${EduLiveEquationEvaluator.formatNumber(integral.upper)}]',
            value: integralStr,
            accent: palette.integralPos,
            palette: palette,
          ),
        if (firstExtremum != null)
          _InvariantPill(
            label: firstExtremum.kind == EduExtremumKind.localMax ? '极大值' : '极小值',
            value:
                '(${EduLiveEquationEvaluator.formatNumber(firstExtremum.x)}, ${EduLiveEquationEvaluator.formatNumber(firstExtremum.y)})',
            accent: palette.extremum,
            palette: palette,
          ),
        InkWell(
          key: const ValueKey('live-eq-reset'),
          onTap: canReset ? onReset : null,
          borderRadius: BorderRadius.circular(8),
          child: Opacity(
            opacity: canReset ? 1.0 : 0.45,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: palette.chipBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.restart, size: 12, color: palette.textPrimary),
                  const SizedBox(width: 4),
                  Text(
                    '重置',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: palette.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _InvariantPill extends StatelessWidget {
  const _InvariantPill({required this.label, required this.value, required this.accent, required this.palette});

  final String label;
  final String value;
  final Color accent;
  final _LiveEqPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label ',
                  style: theme.textTheme.labelSmall?.copyWith(color: palette.textMuted),
                ),
                TextSpan(
                  text: value,
                  style: AppType.tabular(
                    theme.textTheme.labelSmall!.copyWith(color: palette.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StudioMiniToggle extends StatelessWidget {
  const _StudioMiniToggle({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final _LiveEqPalette palette;
  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? accentColor.withValues(alpha: palette.isDark ? 0.22 : 0.14) : palette.chipBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? accentColor.withValues(alpha: 0.6) : palette.border),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: selected ? accentColor : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final _LiveEqPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.pillActiveBg : palette.chipBg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? palette.pillActiveBorder : palette.border),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: selected ? palette.pillText : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Canvas Geometry & Tick Helpers
// ---------------------------------------------------------------------------

void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
  final diff = b - a;
  final len = diff.distance;
  if (len < 1.0) return;
  final dir = diff / len;
  for (var s = 0.0; s < len; s += 7.0) {
    canvas.drawLine(a + dir * s, a + dir * math.min(len, s + 4.0), paint);
  }
}

double _computeTickStep(double span, {required int maxTicks}) {
  final raw = span / math.max(2, maxTicks);
  final exp = (math.log(raw) / math.ln10).floor();
  final base = math.pow(10, exp).toDouble();
  final frac = raw / base;
  if (frac <= 1.2) return base;
  if (frac <= 2.5) return 2.0 * base;
  if (frac <= 5.5) return 5.0 * base;
  return 10.0 * base;
}

List<double> _generateTicks(double minVal, double maxVal, double step) {
  if (!step.isFinite || step <= 0 || maxVal <= minVal) return const <double>[];
  final start = (minVal / step).ceil();
  final end = (maxVal / step).floor();
  final ticks = <double>[];
  for (var k = start; k <= end && ticks.length < 32; k++) {
    final v = k * step;
    ticks.add(v.abs() < 1e-10 ? 0.0 : v);
  }
  return ticks;
}
