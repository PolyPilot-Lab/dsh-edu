// Native Flutter interactive lab widgets for DSH-EDU:
// - ProbabilityLabWidget:
//     * Bayes mode: interactive 2x2 unit-square area mosaic for P(A), P(B|A), P(B|¬A)
//       with animated "只看事件 B 发生（缩放分母）" toggle that visually normalizes B.
//     * Distribution mode: interactive Normal / Binomial / Poisson curve & PMF bar chart
//       with live parameter sliders and shaded interval [a, b] probability readout.
// - MatrixStepsLabWidget:
//     * Mathematical bracketed matrix display with highlighted pivot cell, one-tap
//       「下一步消元」/「换行」/「撤销」/「重置」, step history ribbon, and live
//       秩 / 行列式 / 阶梯形 tracker.
//
// Both widgets are wrapped in [EduBoardInteractiveZone] and adapt cleanly to both
// light whiteboard and dark chalkboard surfaces without RenderFlex overflow.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../board/edu_lab_prob_matrix_spec.dart';
import '../../../feel/feel.dart';
import '../../common/stylus_slider.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../edu_board_interaction.dart';

// ── 1. Probability & Statistics Interactive Lab ─────────────────────────────

class ProbabilityLabWidget extends StatefulWidget {
  const ProbabilityLabWidget({
    super.key,
    required this.spec,
    this.onInteractionReport,
    this.drawProgress = 1.0,
  });

  final EduLabProbabilitySpec spec;
  final ValueChanged<String>? onInteractionReport;

  /// Progressive first-reveal drawing progress (`0.0..1.0`). Defaults to `1.0`.
  final double drawProgress;

  @override
  State<ProbabilityLabWidget> createState() => _ProbabilityLabWidgetState();
}

class _ProbabilityLabWidgetState extends State<ProbabilityLabWidget> {
  late EduLabProbabilitySpec _state = widget.spec;
  bool _isolateB = false;

  @override
  void didUpdateWidget(covariant ProbabilityLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _state = widget.spec;
      _isolateB = false;
    }
  }

  bool get _isModified {
    final s = widget.spec;
    if (_isolateB) return true;
    if (_state.mode != s.mode || _state.distribution != s.distribution) return true;
    if (_state.mode == EduProbabilityMode.bayes) {
      return (_state.pA - s.pA).abs() > 1e-4 ||
          (_state.pBGivenA - s.pBGivenA).abs() > 1e-4 ||
          (_state.pBGivenNotA - s.pBGivenNotA).abs() > 1e-4;
    }
    return (_state.mean - s.mean).abs() > 1e-4 ||
        (_state.stdDev - s.stdDev).abs() > 1e-4 ||
        _state.n != s.n ||
        (_state.p - s.p).abs() > 1e-4 ||
        (_state.lambda - s.lambda).abs() > 1e-4 ||
        (_state.intervalLow - s.intervalLow).abs() > 1e-4 ||
        (_state.intervalHigh - s.intervalHigh).abs() > 1e-4;
  }

  void _reset() {
    Feel.tick();
    setState(() {
      _state = widget.spec;
      _isolateB = false;
    });
    widget.onInteractionReport?.call('概率实验：已重置参数');
  }

  void _toggleIsolateB() {
    Feel.tick();
    setState(() => _isolateB = !_isolateB);
    final b = _state.bayes;
    final status = _isolateB ? '开启' : '关闭';
    widget.onInteractionReport?.call(
      '概率实验：只看事件${_state.eventBLabel}发生（缩放分母）=$status，'
      'P(${_state.eventALabel}|${_state.eventBLabel})=${_pct(b.pAGivenB)}',
    );
  }

  void _updateBayes({double? pA, double? pBGivenA, double? pBGivenNotA}) {
    final next = _state.copyWith(
      pA: pA != null ? _round2(pA).clamp(0.01, 0.99) : null,
      pBGivenA: pBGivenA != null ? _round2(pBGivenA).clamp(0.0, 1.0) : null,
      pBGivenNotA: pBGivenNotA != null ? _round2(pBGivenNotA).clamp(0.0, 1.0) : null,
    );
    if (next.pA == _state.pA && next.pBGivenA == _state.pBGivenA && next.pBGivenNotA == _state.pBGivenNotA) {
      return;
    }
    setState(() => _state = next);
    final b = next.bayes;
    widget.onInteractionReport?.call(
      '概率实验：P(${next.eventALabel})=${_fmt(b.pA)}，'
      'P(${next.eventBLabel})=${_fmt(b.pB, digits: 3)}，'
      '后验 P(${next.eventALabel}|${next.eventBLabel})=${_pct(b.pAGivenB)}',
    );
  }

  void _switchDistribution(EduDistributionKind kind) {
    if (_state.distribution == kind) return;
    Feel.tick();
    final (lo, hi) = switch (kind) {
      EduDistributionKind.normal => (_state.mean - _state.stdDev, _state.mean + _state.stdDev),
      EduDistributionKind.binomial => (
        math.max(0, (_state.n * _state.p - 1).floor()).toDouble(),
        math.min(_state.n, (_state.n * _state.p + 1).ceil()).toDouble(),
      ),
      EduDistributionKind.poisson => (
        math.max(0, _state.lambda.floor() - 1).toDouble(),
        (_state.lambda.ceil() + 1).toDouble(),
      ),
    };
    final next = _state.copyWith(
      distribution: kind,
      intervalLow: lo,
      intervalHigh: hi,
    );
    setState(() => _state = next);
    widget.onInteractionReport?.call(
      '概率分布实验：切换为${kind.label}，区间概率=${_pct(next.intervalProbability())}',
    );
  }

  void _updateDistribution(EduLabProbabilitySpec next, String summary) {
    setState(() => _state = next);
    widget.onInteractionReport?.call(summary);
  }

  @override
  Widget build(BuildContext context) {
    final p = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? 1.0 : widget.drawProgress.clamp(0.0, 1.0);
    return EduBoardInteractiveZone(
      child: _state.mode == EduProbabilityMode.bayes
          ? _buildBayesView(context, p)
          : _buildDistributionView(context, p),
    );
  }

  Widget _buildBayesView(BuildContext context, double drawProgress) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _colorsOf(context);
    final isDark = theme.brightness == Brightness.dark;
    final b = _state.bayes;
    final aName = _state.eventALabel;
    final bName = _state.eventBLabel;

    final colorAB = isDark ? const Color(0xFF7CC4FF) : scheme.primary;
    final colorNotAB = isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return _ProbMatrixLabFrame(
      title: _state.label ?? '条件概率与贝叶斯面积实验',
      icon: AppIcons.configure,
      onReset: _isModified ? _reset : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Toggle bar to visually isolate event B (renormalizing the denominator).
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _LabChipButton(
                key: const ValueKey('lab-prob-isolate-b'),
                label: '只看事件 $bName 发生（缩放分母）',
                icon: AppIcons.preview,
                selected: _isolateB,
                onTap: _toggleIsolateB,
              ),
              _LegendDot(color: colorAB, label: '$aName∩$bName'),
              _LegendDot(color: colorNotAB, label: '¬$aName∩$bName'),
            ],
          ),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(end: _isolateB ? 1.0 : 0.0),
            duration: disableAnim ? Duration.zero : const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            builder: (context, isolateT, _) => SizedBox(
              height: 176,
              child: CustomPaint(
                painter: _BayesAreaPainter(
                  breakdown: b,
                  eventALabel: aName,
                  eventBLabel: bName,
                  isolateT: isolateT,
                  drawProgress: drawProgress,
                  isDark: isDark,
                  colorAB: colorAB,
                  colorNotAB: colorNotAB,
                  surfaceColor: scheme.surfaceContainerLow,
                  borderColor: scheme.outlineVariant,
                  textColor: scheme.onSurface,
                  mutedTextColor: colors.textTertiary,
                  labelStyle: theme.textTheme.labelSmall!,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-pa'),
            label: 'P($aName)',
            valueText: _pct(b.pA, digits: 0),
            value: _state.pA.clamp(0.01, 0.99),
            min: 0.01,
            max: 0.99,
            divisions: 98,
            onChanged: (v) => _updateBayes(pA: v),
          ),
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-pba'),
            label: 'P($bName|$aName)',
            valueText: _pct(b.pBGivenA, digits: 0),
            value: _state.pBGivenA.clamp(0.0, 1.0),
            min: 0.0,
            max: 1.0,
            divisions: 100,
            onChanged: (v) => _updateBayes(pBGivenA: v),
          ),
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-pbna'),
            label: 'P($bName|¬$aName)',
            valueText: _pct(b.pBGivenNotA, digits: 0),
            value: _state.pBGivenNotA.clamp(0.0, 1.0),
            min: 0.0,
            max: 1.0,
            divisions: 100,
            onChanged: (v) => _updateBayes(pBGivenNotA: v),
          ),
          const SizedBox(height: 4),
          _LabReadoutBar(
            items: [
              ('P($aName∩$bName)', '${_fmt(b.pAAndB, digits: 3)} (${_pct(b.pAAndB)})', false),
              ('P($bName)', '${_fmt(b.pB, digits: 3)} (${_pct(b.pB)})', false),
              ('后验 P($aName|$bName)', '${_fmt(b.pAGivenB, digits: 3)} (${_pct(b.pAGivenB)})', true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDistributionView(BuildContext context, double drawProgress) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _colorsOf(context);
    final isDark = theme.brightness == Brightness.dark;
    final dist = _state.distribution;
    final prob = _state.intervalProbability();
    final lo = math.min(_state.intervalLow, _state.intervalHigh);
    final hi = math.max(_state.intervalLow, _state.intervalHigh);

    final curveColor = isDark ? const Color(0xFF7CC4FF) : scheme.primary;
    final accentColor = isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

    return _ProbMatrixLabFrame(
      title: _state.label ?? '${dist.label}交互实验',
      icon: AppIcons.chart,
      action: Container(
        key: const ValueKey('lab-prob-dist-selector'),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final kind in EduDistributionKind.values)
              InkWell(
                key: ValueKey('lab-prob-dist-${kind.name}'),
                onTap: () => _switchDistribution(kind),
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: dist == kind
                      ? BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(7),
                        )
                      : null,
                  child: Text(
                    kind.shortLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: dist == kind ? scheme.primary : colors.textTertiary,
                      fontWeight: dist == kind ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      onReset: _isModified ? _reset : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 168,
            child: CustomPaint(
              painter: _DistributionPainter(
                spec: _state,
                intervalProb: prob,
                drawProgress: drawProgress,
                curveColor: curveColor,
                accentColor: accentColor,
                surfaceColor: scheme.surfaceContainerLow,
                axisColor: colors.textTertiary,
                gridColor: scheme.outlineVariant,
                textColor: scheme.onSurface,
                labelStyle: theme.textTheme.labelSmall!,
              ),
            ),
          ),
          const SizedBox(height: 6),
          ..._buildDistributionSliders(context),
          const SizedBox(height: 4),
          _LabReadoutBar(
            items: [
              (
                dist == EduDistributionKind.normal
                    ? 'P(${_fmt(lo)} ≤ X ≤ ${_fmt(hi)})'
                    : 'P(${lo.ceil()} ≤ X ≤ ${hi.floor()})',
                '${_fmt(prob, digits: 4)} (${_pct(prob)})',
                true,
              ),
              ('E[X]', _fmt(_state.expectedValue), false),
              ('σ', _fmt(_state.standardDeviation), false),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildDistributionSliders(BuildContext context) {
    final theme = Theme.of(context);
    switch (_state.distribution) {
      case EduDistributionKind.normal:
        final meanMin = math.min(-5.0, widget.spec.mean - 5.0);
        final meanMax = math.max(5.0, widget.spec.mean + 5.0);
        final sdMax = math.max(4.0, widget.spec.stdDev * 2.0);
        final rangeMin = _state.mean - 3.5 * _state.stdDev;
        final rangeMax = _state.mean + 3.5 * _state.stdDev;
        final lo = math.min(_state.intervalLow, _state.intervalHigh).clamp(rangeMin, rangeMax);
        final hi = math.max(_state.intervalLow, _state.intervalHigh).clamp(lo, rangeMax);
        return [
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-mean'),
            label: '均值 μ',
            valueText: _fmt(_state.mean),
            value: _state.mean.clamp(meanMin, meanMax),
            min: meanMin,
            max: meanMax,
            divisions: ((meanMax - meanMin) * 10).round().clamp(10, 200),
            onChanged: (v) {
              final nextMean = _round1(v);
              final delta = nextMean - _state.mean;
              if (delta.abs() < 1e-6) return;
              final next = _state.copyWith(
                mean: nextMean,
                intervalLow: _state.intervalLow + delta,
                intervalHigh: _state.intervalHigh + delta,
              );
              _updateDistribution(
                next,
                '正态分布：调整 μ=${_fmt(nextMean)}，σ=${_fmt(next.stdDev)}，区间概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-stddev'),
            label: '标准差 σ',
            valueText: _fmt(_state.stdDev),
            value: _state.stdDev.clamp(0.2, sdMax),
            min: 0.2,
            max: sdMax,
            divisions: ((sdMax - 0.2) * 10).round().clamp(10, 120),
            onChanged: (v) {
              final nextSd = _round1(v).clamp(0.2, sdMax);
              if ((nextSd - _state.stdDev).abs() < 1e-6) return;
              final nMin = _state.mean - 3.5 * nextSd;
              final nMax = _state.mean + 3.5 * nextSd;
              final next = _state.copyWith(
                stdDev: nextSd,
                intervalLow: _state.intervalLow.clamp(nMin, nMax),
                intervalHigh: _state.intervalHigh.clamp(nMin, nMax),
              );
              _updateDistribution(
                next,
                '正态分布：调整 σ=${_fmt(nextSd)}，区间概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
          _CompactRangeSliderRow(
            sliderKey: const ValueKey('lab-prob-range-interval'),
            label: '区间 [a,b]',
            valueText: '[${_fmt(lo)}, ${_fmt(hi)}]',
            values: RangeValues(lo, hi),
            min: rangeMin,
            max: rangeMax,
            divisions: 70,
            theme: theme,
            onChanged: (rv) {
              final a = _round1(rv.start);
              final b = _round1(rv.end);
              final next = _state.copyWith(intervalLow: a, intervalHigh: b);
              _updateDistribution(
                next,
                '正态分布：区间 [${_fmt(a)}, ${_fmt(b)}]，概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
        ];

      case EduDistributionKind.binomial:
        final nMax = math.max(25, widget.spec.n);
        final lo = math.min(_state.intervalLow, _state.intervalHigh).round().clamp(0, _state.n).toDouble();
        final hi = math.max(_state.intervalLow, _state.intervalHigh).round().clamp(lo.round(), _state.n).toDouble();
        return [
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-n'),
            label: '次数 n',
            valueText: '${_state.n}',
            value: _state.n.toDouble().clamp(1, nMax.toDouble()),
            min: 1,
            max: nMax.toDouble(),
            divisions: math.max(1, nMax - 1),
            onChanged: (v) {
              final nextN = v.round().clamp(1, nMax);
              if (nextN == _state.n) return;
              final nextLo = _state.intervalLow.clamp(0.0, nextN.toDouble());
              final nextHi = _state.intervalHigh.clamp(nextLo, nextN.toDouble());
              final next = _state.copyWith(n: nextN, intervalLow: nextLo, intervalHigh: nextHi);
              _updateDistribution(
                next,
                '二项分布：调整 n=$nextN，p=${_fmt(next.p)}，区间概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-p'),
            label: '概率 p',
            valueText: _fmt(_state.p),
            value: _state.p.clamp(0.05, 0.95),
            min: 0.05,
            max: 0.95,
            divisions: 90,
            onChanged: (v) {
              final nextP = _round2(v).clamp(0.05, 0.95);
              if ((nextP - _state.p).abs() < 1e-6) return;
              final next = _state.copyWith(p: nextP);
              _updateDistribution(
                next,
                '二项分布：调整 p=${_fmt(nextP)}，区间概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
          _CompactRangeSliderRow(
            sliderKey: const ValueKey('lab-prob-range-interval'),
            label: '区间 [a,b]',
            valueText: '[${lo.round()}, ${hi.round()}]',
            values: RangeValues(lo, hi),
            min: 0,
            max: _state.n.toDouble(),
            divisions: math.max(1, _state.n),
            theme: theme,
            onChanged: (rv) {
              final a = rv.start.roundToDouble();
              final b = rv.end.roundToDouble();
              final next = _state.copyWith(intervalLow: a, intervalHigh: b);
              _updateDistribution(
                next,
                '二项分布：区间 [${a.round()}, ${b.round()}]，概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
        ];

      case EduDistributionKind.poisson:
        final lamMax = math.max(15.0, widget.spec.lambda * 1.5);
        final kMax = _state.poissonDisplayMax;
        final lo = math.min(_state.intervalLow, _state.intervalHigh).round().clamp(0, kMax).toDouble();
        final hi = math.max(_state.intervalLow, _state.intervalHigh).round().clamp(lo.round(), kMax).toDouble();
        return [
          _CompactSliderRow(
            sliderKey: const ValueKey('lab-prob-slider-lambda'),
            label: '参数 λ',
            valueText: _fmt(_state.lambda),
            value: _state.lambda.clamp(0.5, lamMax),
            min: 0.5,
            max: lamMax,
            divisions: ((lamMax - 0.5) * 10).round().clamp(10, 200),
            onChanged: (v) {
              final nextLam = _round1(v).clamp(0.5, lamMax);
              if ((nextLam - _state.lambda).abs() < 1e-6) return;
              final next = _state.copyWith(lambda: nextLam);
              final newMax = next.poissonDisplayMax.toDouble();
              final clamped = next.copyWith(
                intervalLow: next.intervalLow.clamp(0.0, newMax),
                intervalHigh: next.intervalHigh.clamp(0.0, newMax),
              );
              _updateDistribution(
                clamped,
                '泊松分布：调整 λ=${_fmt(nextLam)}，区间概率=${_pct(clamped.intervalProbability())}',
              );
            },
          ),
          _CompactRangeSliderRow(
            sliderKey: const ValueKey('lab-prob-range-interval'),
            label: '区间 [a,b]',
            valueText: '[${lo.round()}, ${hi.round()}]',
            values: RangeValues(lo, hi),
            min: 0,
            max: kMax.toDouble(),
            divisions: math.max(1, kMax),
            theme: theme,
            onChanged: (rv) {
              final a = rv.start.roundToDouble();
              final b = rv.end.roundToDouble();
              final next = _state.copyWith(intervalLow: a, intervalHigh: b);
              _updateDistribution(
                next,
                '泊松分布：区间 [${a.round()}, ${b.round()}]，概率=${_pct(next.intervalProbability())}',
              );
            },
          ),
        ];
    }
  }
}

class _BayesAreaPainter extends CustomPainter {
  _BayesAreaPainter({
    required this.breakdown,
    required this.eventALabel,
    required this.eventBLabel,
    required this.isolateT,
    required this.drawProgress,
    required this.isDark,
    required this.colorAB,
    required this.colorNotAB,
    required this.surfaceColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedTextColor,
    required this.labelStyle,
  });

  final EduBayesBreakdown breakdown;
  final String eventALabel;
  final String eventBLabel;
  final double isolateT;
  final double drawProgress;
  final bool isDark;
  final Color colorAB;
  final Color colorNotAB;
  final Color surfaceColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedTextColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final t = isolateT.clamp(0.0, 1.0);
    final reveal = drawProgress.clamp(0.0, 1.0);
    const padL = 10.0;
    const padR = 10.0;
    const padTop = 24.0;
    const padBottom = 22.0;

    final plotRect = Rect.fromLTWH(
      padL,
      padTop,
      math.max(20.0, size.width - padL - padR),
      math.max(20.0, size.height - padTop - padBottom),
    );

    // Background frame
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      Paint()..color = surfaceColor.withValues(alpha: 0.55),
    );

    // Full unit-square rectangles at t = 0
    final splitX = plotRect.left + plotRect.width * breakdown.pA;
    final leftW = splitX - plotRect.left;
    final rightW = plotRect.right - splitX;

    final hAB = plotRect.height * breakdown.pBGivenA * reveal;
    final hNotAB = plotRect.height * breakdown.pBGivenNotA * reveal;

    final rectABFull = Rect.fromLTWH(plotRect.left, plotRect.bottom - hAB, leftW, hAB);
    final rectANotBFull = Rect.fromLTWH(plotRect.left, plotRect.top, leftW, plotRect.height - hAB);
    final rectNotABFull = Rect.fromLTWH(splitX, plotRect.bottom - hNotAB, rightW, hNotAB);
    final rectNotANotBFull = Rect.fromLTWH(splitX, plotRect.top, rightW, plotRect.height - hNotAB);

    // Isolated B normalized bar rectangles at t = 1
    final barTop = plotRect.top + plotRect.height * 0.22;
    final barHeight = plotRect.height * 0.56;
    final hasB = breakdown.pB > 1e-9;
    final zoomSplitX = plotRect.left + plotRect.width * (hasB ? breakdown.pAGivenB : 0.5);
    final rectABZoom = Rect.fromLTWH(plotRect.left, barTop, zoomSplitX - plotRect.left, barHeight);
    final rectNotABZoom = Rect.fromLTWH(zoomSplitX, barTop, plotRect.right - zoomSplitX, barHeight);

    final rectAB = Rect.lerp(rectABFull, rectABZoom, t)!;
    final rectNotAB = Rect.lerp(rectNotABFull, rectNotABZoom, t)!;

    // 1. Draw ¬B background regions (fade out cleanly as isolateT -> 1)
    final bgAlpha = (1.0 - t).clamp(0.0, 1.0);
    if (bgAlpha > 0.02) {
      canvas.drawRect(rectANotBFull, Paint()..color = colorAB.withValues(alpha: 0.10 * bgAlpha));
      canvas.drawRect(rectNotANotBFull, Paint()..color = colorNotAB.withValues(alpha: 0.10 * bgAlpha));
      canvas.drawRect(
        plotRect,
        Paint()
          ..color = borderColor.withValues(alpha: 0.85 * bgAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
      // Vertical A / ¬A divider
      canvas.drawLine(
        Offset(splitX, plotRect.top),
        Offset(splitX, plotRect.bottom),
        Paint()
          ..color = borderColor.withValues(alpha: 0.9 * bgAlpha)
          ..strokeWidth = 1.4,
      );
    }

    // 2. Draw active event B regions (A∩B and ¬A∩B)
    if (hasB || t < 0.95) {
      final fillAlpha = isDark ? (0.24 + 0.12 * t) : (0.30 + 0.14 * t);
      canvas.drawRect(rectAB, Paint()..color = colorAB.withValues(alpha: fillAlpha));
      canvas.drawRect(rectNotAB, Paint()..color = colorNotAB.withValues(alpha: fillAlpha));

      canvas.drawRect(
        rectAB,
        Paint()
          ..color = colorAB.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawRect(
        rectNotAB,
        Paint()
          ..color = colorNotAB.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );

      // Inside-block annotations when the cell has enough room
      if (rectAB.width >= 42 && rectAB.height >= 24) {
        final txt = t > 0.55
            ? '$eventALabel|$eventBLabel ${_pct(breakdown.pAGivenB)}'
            : '$eventALabel∩$eventBLabel ${_pct(breakdown.pAAndB)}';
        _paintCentered(canvas, txt, rectAB.center, textColor, labelStyle, bold: true);
      }
      if (rectNotAB.width >= 46 && rectNotAB.height >= 24) {
        final txt = t > 0.55
            ? '¬$eventALabel|$eventBLabel ${_pct(breakdown.pNotAGivenB)}'
            : '¬$eventALabel∩$eventBLabel ${_pct(breakdown.pNotAAndB)}';
        _paintCentered(canvas, txt, rectNotAB.center, textColor, labelStyle, bold: true);
      }
    } else {
      _paintCentered(
        canvas,
        'P($eventBLabel) = 0（事件 $eventBLabel 未发生）',
        plotRect.center,
        mutedTextColor,
        labelStyle,
        bold: true,
      );
    }

    // 3. Top & bottom captions
    if (t < 0.5) {
      final capAlpha = (1.0 - t * 2).clamp(0.0, 1.0);
      if (leftW >= 40) {
        _paintCentered(
          canvas,
          '$eventALabel (${_pct(breakdown.pA, digits: 0)})',
          Offset(plotRect.left + leftW / 2, padTop / 2),
          colorAB.withValues(alpha: capAlpha),
          labelStyle,
          bold: true,
        );
      }
      if (rightW >= 46) {
        _paintCentered(
          canvas,
          '¬$eventALabel (${_pct(breakdown.pNotA, digits: 0)})',
          Offset(splitX + rightW / 2, padTop / 2),
          colorNotAB.withValues(alpha: capAlpha),
          labelStyle,
          bold: true,
        );
      }
      _paintCentered(
        canvas,
        '总面积 = 1 · 阴影面积 P($eventBLabel) = ${_pct(breakdown.pB)}',
        Offset(plotRect.center.dx, size.height - padBottom / 2),
        mutedTextColor.withValues(alpha: capAlpha),
        labelStyle,
      );
    } else {
      final capAlpha = ((t - 0.5) * 2).clamp(0.0, 1.0);
      _paintCentered(
        canvas,
        '已缩放分母至事件 $eventBLabel：P($eventBLabel) = ${_fmt(breakdown.pB, digits: 3)}',
        Offset(plotRect.center.dx, padTop / 2 + 2),
        textColor.withValues(alpha: capAlpha),
        labelStyle,
        bold: true,
      );
      _paintCentered(
        canvas,
        'P($eventALabel|$eventBLabel) = ${_fmt(breakdown.pAAndB, digits: 3)} / ${_fmt(breakdown.pB, digits: 3)} = ${_pct(breakdown.pAGivenB)}',
        Offset(plotRect.center.dx, size.height - padBottom / 2),
        colorAB.withValues(alpha: capAlpha),
        labelStyle,
        bold: true,
      );
    }

    // Outer border
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_BayesAreaPainter old) =>
      old.breakdown.pA != breakdown.pA ||
      old.breakdown.pBGivenA != breakdown.pBGivenA ||
      old.breakdown.pBGivenNotA != breakdown.pBGivenNotA ||
      old.isolateT != isolateT ||
      old.drawProgress != drawProgress ||
      old.colorAB != colorAB ||
      old.colorNotAB != colorNotAB ||
      old.surfaceColor != surfaceColor;
}

class _DistributionPainter extends CustomPainter {
  _DistributionPainter({
    required this.spec,
    required this.intervalProb,
    required this.drawProgress,
    required this.curveColor,
    required this.accentColor,
    required this.surfaceColor,
    required this.axisColor,
    required this.gridColor,
    required this.textColor,
    required this.labelStyle,
  });

  final EduLabProbabilitySpec spec;
  final double intervalProb;
  final double drawProgress;
  final Color curveColor;
  final Color accentColor;
  final Color surfaceColor;
  final Color axisColor;
  final Color gridColor;
  final Color textColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final reveal = drawProgress.clamp(0.0, 1.0);
    const padL = 16.0;
    const padR = 14.0;
    const padTop = 24.0;
    const padBottom = 22.0;

    final plotRect = Rect.fromLTWH(
      padL,
      padTop,
      math.max(20.0, size.width - padL - padR),
      math.max(20.0, size.height - padTop - padBottom),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      Paint()..color = surfaceColor.withValues(alpha: 0.55),
    );

    // Subtle horizontal grid lines
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 0.8;
    for (var i = 1; i <= 3; i++) {
      final y = plotRect.bottom - plotRect.height * (i / 3.0);
      canvas.drawLine(Offset(plotRect.left, y), Offset(plotRect.right, y), gridPaint);
    }

    // Baseline x-axis
    canvas.drawLine(
      Offset(plotRect.left, plotRect.bottom),
      Offset(plotRect.right, plotRect.bottom),
      Paint()
        ..color = axisColor.withValues(alpha: 0.8)
        ..strokeWidth = 1.2,
    );

    if (spec.distribution == EduDistributionKind.normal) {
      _paintNormal(canvas, plotRect, reveal);
    } else {
      _paintDiscrete(canvas, plotRect, reveal);
    }

    // Top-right shaded probability readout badge
    final badgeText = '阴影面积 = ${_pct(intervalProb)}';
    final tp = _layoutText(badgeText, curveColor, labelStyle, bold: true);
    tp.paint(canvas, Offset(math.max(padL, size.width - padR - tp.width), 5));

    // Top-left distribution formula caption
    final formulaText = switch (spec.distribution) {
      EduDistributionKind.normal => 'N(${_fmt(spec.mean)}, ${_fmt(spec.stdDev)}²)',
      EduDistributionKind.binomial => 'Bin(${spec.n}, ${_fmt(spec.p)})',
      EduDistributionKind.poisson => 'Pois(${_fmt(spec.lambda)})',
    };
    _paintLeft(canvas, formulaText, const Offset(padL, 5), axisColor, labelStyle, bold: true);

    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      Paint()
        ..color = gridColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  void _paintNormal(Canvas canvas, Rect plotRect, double reveal) {
    final mu = spec.mean;
    final sd = spec.stdDev;
    final xMin = mu - 4.0 * sd;
    final xMax = mu + 4.0 * sd;
    final yMax = EduLabProbabilitySpec.normalPdf(mu, mean: mu, stdDev: sd) * 1.12;
    final lo = math.min(spec.intervalLow, spec.intervalHigh).clamp(xMin, xMax);
    final hi = math.max(spec.intervalLow, spec.intervalHigh).clamp(xMin, xMax);

    double toX(double x) => plotRect.left + ((x - xMin) / (xMax - xMin)) * plotRect.width;
    double toY(double y) => plotRect.bottom - (y / math.max(1e-9, yMax)) * plotRect.height * reveal;

    // Shaded interval under the bell curve
    if (hi > lo + 1e-6) {
      const shadeSteps = 48;
      final shade = Path()..moveTo(toX(lo), plotRect.bottom);
      for (var i = 0; i <= shadeSteps; i++) {
        final x = lo + (hi - lo) * (i / shadeSteps);
        final y = EduLabProbabilitySpec.normalPdf(x, mean: mu, stdDev: sd);
        shade.lineTo(toX(x), toY(y));
      }
      shade
        ..lineTo(toX(hi), plotRect.bottom)
        ..close();
      canvas.drawPath(shade, Paint()..color = curveColor.withValues(alpha: 0.28));

      // Crisp boundary verticals at a and b
      final boundPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.9)
        ..strokeWidth = 1.5;
      canvas.drawLine(
        Offset(toX(lo), plotRect.bottom),
        Offset(toX(lo), toY(EduLabProbabilitySpec.normalPdf(lo, mean: mu, stdDev: sd))),
        boundPaint,
      );
      canvas.drawLine(
        Offset(toX(hi), plotRect.bottom),
        Offset(toX(hi), toY(EduLabProbabilitySpec.normalPdf(hi, mean: mu, stdDev: sd))),
        boundPaint,
      );
    }

    // Dashed vertical mean line at μ
    _drawDashedVertical(
      canvas,
      toX(mu),
      plotRect.top,
      plotRect.bottom,
      Paint()
        ..color = axisColor.withValues(alpha: 0.55)
        ..strokeWidth = 1.0,
    );

    // Smooth bell curve
    const steps = 96;
    final curve = Path();
    for (var i = 0; i <= steps; i++) {
      final x = xMin + (xMax - xMin) * (i / steps);
      final y = EduLabProbabilitySpec.normalPdf(x, mean: mu, stdDev: sd);
      final pt = Offset(toX(x), toY(y));
      if (i == 0) {
        curve.moveTo(pt.dx, pt.dy);
      } else {
        curve.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      curve,
      Paint()
        ..color = curveColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Axis ticks at μ - 2σ, μ - σ, μ, μ + σ, μ + 2σ
    for (final k in const [-2, -1, 0, 1, 2]) {
      final xVal = mu + k * sd;
      final px = toX(xVal);
      canvas.drawLine(
        Offset(px, plotRect.bottom),
        Offset(px, plotRect.bottom + 3),
        Paint()..color = axisColor,
      );
      _paintCentered(
        canvas,
        _fmt(xVal, digits: 1),
        Offset(px, plotRect.bottom + 11),
        k == 0 ? textColor : axisColor,
        labelStyle,
        bold: k == 0,
      );
    }
  }

  void _paintDiscrete(Canvas canvas, Rect plotRect, double reveal) {
    final isBinomial = spec.distribution == EduDistributionKind.binomial;
    final kMax = isBinomial ? spec.n : spec.poissonDisplayMax;
    final count = kMax + 1;
    final probs = <double>[
      for (var k = 0; k <= kMax; k++)
        isBinomial
            ? EduLabProbabilitySpec.binomialPmf(k, n: spec.n, p: spec.p)
            : EduLabProbabilitySpec.poissonPmf(k, lambda: spec.lambda),
    ];
    final maxP = probs.fold<double>(0.05, math.max) * 1.15;
    final lo = math.min(spec.intervalLow, spec.intervalHigh).ceil();
    final hi = math.max(spec.intervalLow, spec.intervalHigh).floor();

    final slotW = plotRect.width / math.max(1, count);
    final barW = math.max(2.0, slotW * 0.72);
    final tickStep = kMax <= 10 ? 1 : (kMax <= 22 ? 2 : 5);

    for (var k = 0; k <= kMax; k++) {
      final h = (probs[k] / maxP) * plotRect.height * reveal;
      final cx = plotRect.left + (k + 0.5) * slotW;
      final inInterval = k >= lo && k <= hi;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barW / 2, plotRect.bottom - h, barW, h),
        topLeft: const Radius.circular(3),
        topRight: const Radius.circular(3),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = curveColor.withValues(alpha: inInterval ? 0.68 : 0.16),
      );
      if (inInterval) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = curveColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1,
        );
      }

      if (k % tickStep == 0 || k == kMax) {
        _paintCentered(
          canvas,
          '$k',
          Offset(cx, plotRect.bottom + 11),
          inInterval ? textColor : axisColor,
          labelStyle,
          bold: inInterval && tickStep == 1,
        );
      }
    }

    // Dashed marker at E[X]
    final expX = plotRect.left + ((spec.expectedValue + 0.5) / count) * plotRect.width;
    if (expX >= plotRect.left && expX <= plotRect.right) {
      _drawDashedVertical(
        canvas,
        expX,
        plotRect.top,
        plotRect.bottom,
        Paint()
          ..color = accentColor.withValues(alpha: 0.75)
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(_DistributionPainter old) =>
      old.spec != spec ||
      old.intervalProb != intervalProb ||
      old.drawProgress != drawProgress ||
      old.curveColor != curveColor ||
      old.surfaceColor != surfaceColor;
}

// ── 2. Linear Algebra Gaussian Elimination Lab ──────────────────────────────

class MatrixStepsLabWidget extends StatefulWidget {
  const MatrixStepsLabWidget({
    super.key,
    required this.spec,
    this.onInteractionReport,
    this.drawProgress = 1.0,
  });

  final EduLabMatrixStepsSpec spec;
  final ValueChanged<String>? onInteractionReport;

  /// Progressive first-reveal drawing progress (`0.0..1.0`). Defaults to `1.0`.
  final double drawProgress;

  @override
  State<MatrixStepsLabWidget> createState() => _MatrixStepsLabWidgetState();
}

final class _MatrixHistoryEntry {
  const _MatrixHistoryEntry({
    required this.before,
    required this.operation,
  });

  final EduLabMatrixStepsSpec before;
  final EduMatrixRowOp operation;
}

class _MatrixStepsLabWidgetState extends State<MatrixStepsLabWidget> {
  late EduLabMatrixStepsSpec _current = widget.spec;
  final List<_MatrixHistoryEntry> _history = [];
  int _swapCursor = 0;

  @override
  void didUpdateWidget(covariant MatrixStepsLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _current = widget.spec;
      _history.clear();
      _swapCursor = 0;
    }
  }

  void _executeNextStep() {
    final step = _current.stepTowardRref();
    if (step == null) return;
    Feel.tick();
    setState(() {
      _history.add(_MatrixHistoryEntry(before: _current, operation: step.operation));
      _current = step.next;
    });
    widget.onInteractionReport?.call(
      '高斯消元第${_history.length}步：${step.operation.description}（秩=${_current.rank}${_current.isRref ? '，已达最简行阶梯' : ''}）',
    );
  }

  void _manualSwapRows() {
    if (_current.rowCount < 2) return;
    Feel.tick();
    final i = _swapCursor % (_current.rowCount - 1);
    final j = i + 1;
    _swapCursor++;
    final next = _current.swapRows(i, j);
    final op = EduMatrixRowOp(
      kind: EduRowOpKind.swap,
      targetRow: i,
      sourceRow: j,
      shortNotation: 'R${i + 1}↔R${j + 1}',
      description: '手动换行：R${i + 1} ↔ R${j + 1}',
    );
    setState(() {
      _history.add(_MatrixHistoryEntry(before: _current, operation: op));
      _current = next;
    });
    widget.onInteractionReport?.call('高斯消元：${op.description}');
  }

  void _undo() {
    if (_history.isEmpty) return;
    Feel.tick();
    final last = _history.removeLast();
    setState(() => _current = last.before);
    widget.onInteractionReport?.call('高斯消元：撤销 ${last.operation.shortNotation}');
  }

  void _reset() {
    if (_history.isEmpty) return;
    Feel.tick();
    setState(() {
      _current = widget.spec;
      _history.clear();
      _swapCursor = 0;
    });
    widget.onInteractionReport?.call('高斯消元：已重置矩阵');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _colorsOf(context);
    final isDark = theme.brightness == Brightness.dark;

    final nextStep = _current.stepTowardRref();
    final isRref = _current.isRref;
    final isRef = _current.isRef;
    final det = _current.determinant;
    final sysStatus = _current.linearSystemStatus;
    final activePivot = nextStep != null && nextStep.pivotRow != null && nextStep.pivotCol != null
        ? (nextStep.pivotRow!, nextStep.pivotCol!)
        : null;
    final lastOp = _history.isEmpty ? null : _history.last.operation;
    final leadPivots = isRref ? _current.leadingPositions.toSet() : const <(int, int)>{};

    final pivotAccent = isRref
        ? colors.success
        : (isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706));
    final echelonLabel = isRref ? '最简行阶梯 (RREF)' : (isRef ? '行阶梯形 (REF)' : '未化简');

    final swapRowA = (_swapCursor % math.max(1, _current.rowCount - 1)) + 1;
    final swapRowB = swapRowA + 1;

    return EduBoardInteractiveZone(
      child: _ProbMatrixLabFrame(
        title: _current.label ?? _current.typeLabel,
        icon: AppIcons.configure,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Bracketed mathematical matrix display
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow.withValues(alpha: isDark ? 0.65 : 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Row labels R1, R2, R3
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var r = 0; r < _current.rowCount; r++)
                        SizedBox(
                          height: 36,
                          width: 24,
                          child: Center(
                            child: Text(
                              'R${r + 1}',
                              style: AppType.tabular(
                                theme.textTheme.labelSmall!.copyWith(
                                  color: lastOp?.targetRow == r ? scheme.primary : colors.textTertiary,
                                  fontWeight: lastOp?.targetRow == r ? FontWeight.w700 : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 4),
                  // Bracketed grid
                  Expanded(
                    child: CustomPaint(
                      painter: _MatrixBracketPainter(
                        bracketColor: scheme.onSurface.withValues(alpha: 0.85),
                        dividerColor: colors.textTertiary.withValues(alpha: 0.7),
                        augmented: _current.augmented,
                        colCount: _current.colCount,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var r = 0; r < _current.rowCount; r++)
                              Container(
                                height: 36,
                                decoration: lastOp?.targetRow == r
                                    ? BoxDecoration(
                                        color: scheme.primary.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(6),
                                      )
                                    : null,
                                child: Row(
                                  children: [
                                    for (var c = 0; c < _current.colCount; c++)
                                      Expanded(
                                        child: _MatrixCell(
                                          text: EduLabMatrixStepsSpec.formatEntry(_current.at(r, c)),
                                          isActivePivot: activePivot == (r, c),
                                          isFinalPivot: leadPivots.contains((r, c)),
                                          isRhs: _current.augmented && c == _current.colCount - 1,
                                          pivotAccent: pivotAccent,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Live explanation / next-step hint banner
            Container(
              key: const ValueKey('lab-matrix-explanation'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: isRref
                    ? colors.successContainer.withValues(alpha: isDark ? 0.55 : 0.75)
                    : scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isRref ? colors.success.withValues(alpha: 0.55) : scheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
              child: Text(
                lastOp != null
                    ? '第 ${_history.length} 步：${lastOp.description}${isRref ? '（已化为最简行阶梯形）' : ''}'
                    : (nextStep != null ? '下一步建议：${nextStep.operation.description}' : '已是最简行阶梯形 (RREF)'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: isRref ? colors.onSuccessContainer : scheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(height: 8),

            // Action toolbar (Wrap prevents overflow on narrow board cards)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _LabChipButton(
                  key: const ValueKey('lab-matrix-next-step'),
                  label: isRref ? '已达最简' : '下一步消元',
                  icon: isRref ? AppIcons.done : AppIcons.play,
                  selected: !isRref,
                  enabled: !isRref,
                  onTap: _executeNextStep,
                ),
                _LabChipButton(
                  key: const ValueKey('lab-matrix-swap'),
                  label: '换行 R$swapRowA↔R$swapRowB',
                  icon: AppIcons.swap,
                  selected: false,
                  enabled: _current.rowCount >= 2,
                  onTap: _manualSwapRows,
                ),
                _LabChipButton(
                  key: const ValueKey('lab-matrix-undo'),
                  label: '撤销',
                  icon: AppIcons.skipBack,
                  selected: false,
                  enabled: _history.isNotEmpty,
                  onTap: _undo,
                ),
                _LabChipButton(
                  key: const ValueKey('lab-matrix-reset'),
                  label: '重置',
                  icon: AppIcons.restart,
                  selected: false,
                  enabled: _history.isNotEmpty,
                  onTap: _reset,
                ),
              ],
            ),

            // Step history ribbon
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                key: const ValueKey('lab-matrix-history-ribbon'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _history.length; i++) ...[
                      if (i > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: Text('→', style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary)),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: i == _history.length - 1
                              ? scheme.primary.withValues(alpha: 0.14)
                              : scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: i == _history.length - 1
                                ? scheme.primary.withValues(alpha: 0.45)
                                : scheme.outlineVariant,
                          ),
                        ),
                        child: Text(
                          '#${i + 1} ${_history[i].operation.shortNotation}',
                          style: AppType.tabular(
                            theme.textTheme.labelSmall!.copyWith(
                              color: i == _history.length - 1 ? scheme.primary : scheme.onSurfaceVariant,
                              fontWeight: i == _history.length - 1 ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),

            // Live rank / determinant / echelon tracker
            _LabReadoutBar(
              items: [
                (
                  '秩',
                  _current.augmented ? 'r(A)=${_current.coefficientRank} / r=${_current.rank}' : '${_current.rank}',
                  false,
                ),
                if (det != null) ('行列式', EduLabMatrixStepsSpec.formatEntry(det), false),
                ('阶梯形', echelonLabel, isRref),
                if (sysStatus != null && isRref)
                  (
                    '解的情况',
                    switch (sysStatus) {
                      EduLinearSystemStatus.unique => '唯一解',
                      EduLinearSystemStatus.infinite => '无穷多解',
                      EduLinearSystemStatus.inconsistent => '无解',
                    },
                    true,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MatrixCell extends StatelessWidget {
  const _MatrixCell({
    required this.text,
    required this.isActivePivot,
    required this.isFinalPivot,
    required this.isRhs,
    required this.pivotAccent,
  });

  final String text;
  final bool isActivePivot;
  final bool isFinalPivot;
  final bool isRhs;
  final Color pivotAccent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final highlighted = isActivePivot || isFinalPivot;

    return Padding(
      padding: EdgeInsets.only(left: isRhs ? 8 : 2, right: 2, top: 3, bottom: 3),
      child: Container(
        alignment: Alignment.center,
        decoration: highlighted
            ? BoxDecoration(
                color: pivotAccent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: pivotAccent.withValues(alpha: 0.85), width: 1.3),
              )
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            style: AppType.tabular(
              theme.textTheme.bodyMedium!.copyWith(
                color: highlighted ? pivotAccent : (isRhs ? scheme.primary : scheme.onSurface),
                fontWeight: highlighted || isRhs ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MatrixBracketPainter extends CustomPainter {
  _MatrixBracketPainter({
    required this.bracketColor,
    required this.dividerColor,
    required this.augmented,
    required this.colCount,
  });

  final Color bracketColor;
  final Color dividerColor;
  final bool augmented;
  final int colCount;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = bracketColor
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const serif = 7.0;
    const inset = 2.0;

    // Left square bracket [
    final left = Path()
      ..moveTo(inset + serif, inset)
      ..lineTo(inset, inset)
      ..lineTo(inset, size.height - inset)
      ..lineTo(inset + serif, size.height - inset);
    canvas.drawPath(left, paint);

    // Right square bracket ]
    final right = Path()
      ..moveTo(size.width - inset - serif, inset)
      ..lineTo(size.width - inset, inset)
      ..lineTo(size.width - inset, size.height - inset)
      ..lineTo(size.width - inset - serif, size.height - inset);
    canvas.drawPath(right, paint);

    // Augmented vertical dashed separator between A and b
    if (augmented && colCount > 1) {
      const hPad = 10.0;
      final innerW = math.max(1.0, size.width - hPad * 2);
      final divX = hPad + innerW * ((colCount - 1) / colCount) + 2.0;
      _drawDashedVertical(
        canvas,
        divX,
        inset + 4,
        size.height - inset - 4,
        Paint()
          ..color = dividerColor
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(_MatrixBracketPainter old) =>
      old.bracketColor != bracketColor ||
      old.dividerColor != dividerColor ||
      old.augmented != augmented ||
      old.colCount != colCount;
}

// ── Shared lab chrome (matching edu_board_labs.dart visual language) ────────

class _ProbMatrixLabFrame extends StatelessWidget {
  const _ProbMatrixLabFrame({
    required this.title,
    required this.icon,
    required this.child,
    this.action,
    this.onReset,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? action;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: scheme.primary),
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

class _LabChipButton extends StatelessWidget {
  const _LabChipButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _colorsOf(context);
    final fg = !enabled
        ? colors.textDisabled
        : (selected ? scheme.primary : scheme.onSurfaceVariant);

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected && enabled ? scheme.primary.withValues(alpha: 0.16) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected && enabled ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: fg),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: selected && enabled ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _CompactSliderRow extends StatelessWidget {
  const _CompactSliderRow({
    required this.sliderKey,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: theme.sliderTheme.copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: StylusSlider(
              child: Slider(
                key: sliderKey,
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: math.max(1, divisions),
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: AppType.tabular(
              theme.textTheme.labelSmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactRangeSliderRow extends StatelessWidget {
  const _CompactRangeSliderRow({
    required this.sliderKey,
    required this.label,
    required this.valueText,
    required this.values,
    required this.min,
    required this.max,
    required this.divisions,
    required this.theme,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final String valueText;
  final RangeValues values;
  final double min;
  final double max;
  final int divisions;
  final ThemeData theme;
  final ValueChanged<RangeValues> onChanged;

  @override
  Widget build(BuildContext context) {
    final safeMax = math.max(min + 1e-6, max);
    final start = values.start.clamp(min, safeMax);
    final end = values.end.clamp(start, safeMax);
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: theme.sliderTheme.copyWith(
              trackHeight: 3,
              rangeThumbShape: const RoundRangeSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: StylusSlider(
              child: RangeSlider(
                key: sliderKey,
                values: RangeValues(start, end),
                min: min,
                max: safeMax,
                divisions: math.max(1, divisions),
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 68,
          child: Text(
            valueText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: AppType.tabular(
              theme.textTheme.labelSmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LabReadoutBar extends StatelessWidget {
  const _LabReadoutBar({required this.items});

  final List<(String label, String value, bool highlight)> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _colorsOf(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (k, v, highlight) in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: highlight ? scheme.primary.withValues(alpha: 0.14) : scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
              border: highlight ? Border.all(color: scheme.primary.withValues(alpha: 0.4)) : null,
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$k ',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: highlight ? scheme.primary : colors.textTertiary,
                    ),
                  ),
                  TextSpan(
                    text: v,
                    style: AppType.tabular(
                      theme.textTheme.labelSmall!.copyWith(
                        fontWeight: FontWeight.w600,
                        color: highlight ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ── Shared canvas & formatting utilities ────────────────────────────────────

DshColors _colorsOf(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
}

void _drawDashedVertical(Canvas canvas, double x, double top, double bottom, Paint paint) {
  for (var y = top; y < bottom; y += 7) {
    canvas.drawLine(Offset(x, y), Offset(x, math.min(bottom, y + 4)), paint);
  }
}

TextPainter _layoutText(String text, Color color, TextStyle baseStyle, {bool bold = false}) => TextPainter(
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

void _paintCentered(Canvas canvas, String text, Offset center, Color color, TextStyle baseStyle, {bool bold = false}) {
  final tp = _layoutText(text, color, baseStyle, bold: bold);
  tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
}

void _paintLeft(Canvas canvas, String text, Offset topLeft, Color color, TextStyle baseStyle, {bool bold = false}) {
  final tp = _layoutText(text, color, baseStyle, bold: bold);
  tp.paint(canvas, topLeft);
}

double _round1(double v) => (v * 10).roundToDouble() / 10;
double _round2(double v) => (v * 100).roundToDouble() / 100;

String _fmt(double v, {int digits = 2}) {
  if ((v - v.roundToDouble()).abs() < 1e-6) return v.round().toString();
  final fixed = v.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

String _pct(double p, {int digits = 1}) => '${(p * 100).toStringAsFixed(digits)}%';
