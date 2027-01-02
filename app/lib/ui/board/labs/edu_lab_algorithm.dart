// Native Flutter interactive Algorithm & Data Structures Lab widget for DSH-EDU:
// - Deterministic step-by-step visualization for Bubble Sort, Insertion Sort,
//   Binary Search, and BFS Grid Shortest Path.
// - Live animated bar / grid CustomPainters with highlighted compare/swap/frontier states,
//   pseudocode line tracker, transport scrubber (上一步 / 下一步 / 重置),
//   comparison & swap counter pills, and Predict-Observe-Explain (POE) prediction card.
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

class EduAlgorithmLabWidget extends StatefulWidget {
  const EduAlgorithmLabWidget({
    super.key,
    required this.spec,
    this.drawProgress = 1.0,
    this.onInteractionReport,
  });

  final EduAlgorithmLabSpec spec;
  final double drawProgress;
  final ValueChanged<String>? onInteractionReport;

  @override
  State<EduAlgorithmLabWidget> createState() => _EduAlgorithmLabWidgetState();
}

class _EduAlgorithmLabWidgetState extends State<EduAlgorithmLabWidget> {
  late EduAlgorithmLabSpec _activeSpec;
  late List<EduAlgoFrame> _frames;
  int _stepIndex = 0;
  bool _poeEnabled = true;
  final Map<int, int> _poeAnswers = <int, int>{};

  @override
  void initState() {
    super.initState();
    _initFromSpec(widget.spec);
  }

  @override
  void didUpdateWidget(covariant EduAlgorithmLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _initFromSpec(widget.spec);
    }
  }

  void _initFromSpec(EduAlgorithmLabSpec spec) {
    _activeSpec = spec;
    _frames = EduAlgorithmSimulator.simulate(spec);
    _stepIndex = 0;
    _poeAnswers.clear();
  }

  EduAlgoFrame get _frame => _frames[_stepIndex.clamp(0, _frames.length - 1)];

  bool get _isDirty => _activeSpec.kind != widget.spec.kind || _stepIndex > 0 || _poeAnswers.isNotEmpty;

  void _switchKind(EduAlgorithmKind kind) {
    if (_activeSpec.kind == kind) return;
    Feel.tick();
    setState(() {
      _activeSpec = _activeSpec.copyWith(kind: kind);
      _frames = EduAlgorithmSimulator.simulate(_activeSpec);
      _stepIndex = 0;
      _poeAnswers.clear();
    });
    widget.onInteractionReport?.call('算法实验：切换至 ${kind.label}（共 ${_frames.length - 1} 步）');
  }

  void _setStep(int next) {
    final clamped = next.clamp(0, _frames.length - 1);
    if (clamped == _stepIndex) return;
    Feel.tick();
    setState(() => _stepIndex = clamped);
    final f = _frame;
    widget.onInteractionReport?.call(
      '算法实验（${_activeSpec.kind.label}）：步骤 $_stepIndex/${_frames.length - 1}，'
      '比较 ${f.comparisons}，交换/扩展 ${f.swaps}，${f.description}',
    );
  }

  void _resetStep() {
    Feel.tick();
    setState(() {
      _stepIndex = 0;
      _poeAnswers.clear();
    });
    widget.onInteractionReport?.call('算法实验：已重置回第 0 步');
  }

  void _resetAll() {
    Feel.tick();
    setState(() => _initFromSpec(widget.spec));
    widget.onInteractionReport?.call('算法实验：已复位初始配置');
  }

  void _selectPoeOption(int optionIndex) {
    final prompt = _frame.poePrompt;
    if (prompt == null) return;
    Feel.tick();
    setState(() => _poeAnswers[_stepIndex] = optionIndex);
    final correct = optionIndex == prompt.correctIndex;
    widget.onInteractionReport?.call(
      '算法 POE 预测（${_activeSpec.kind.label} 第$_stepIndex步）：'
      '${correct ? '预测正确' : '预测偏差'} — ${prompt.explanation}',
    );
  }

  (int correct, int total) _poeStats() {
    var correct = 0;
    for (final entry in _poeAnswers.entries) {
      if (entry.key >= 0 && entry.key < _frames.length) {
        final p = _frames[entry.key].poePrompt;
        if (p != null && entry.value == p.correctIndex) correct++;
      }
    }
    return (correct, _poeAnswers.length);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pal = _AlgoPalette.of(context);
    final dp = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.drawProgress.clamp(0.0, 1.0);
    final frame = _frame;
    final maxStep = math.max(1, _frames.length - 1);
    final pseudocode = EduAlgorithmSimulator.pseudocode(_activeSpec.kind);
    final (poeHits, poeTotal) = _poeStats();
    final selectedPoe = _poeAnswers[_stepIndex];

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
                Icon(AppIcons.code, size: 14, color: pal.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.spec.label ?? '算法与数据结构实验 · ${_activeSpec.kind.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: pal.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: pal.chipBg,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: pal.border),
                  ),
                  child: Text(
                    _activeSpec.kind.complexityBadge,
                    style: AppType.tabular(
                      (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10)).copyWith(
                        color: pal.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (_isDirty) ...[
                  const SizedBox(width: 4),
                  TextButton(
                    key: const ValueKey('algo-reset-all-btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: const Size(0, 26),
                    ),
                    onPressed: _resetAll,
                    child: const Text('复位'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),

            // Algorithm switch chips + POE toggle
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final kind in EduAlgorithmKind.values)
                  _AlgoChip(
                    key: ValueKey('algo-kind-${kind.name}'),
                    palette: pal,
                    label: kind.label,
                    selected: _activeSpec.kind == kind,
                    onTap: () => _switchKind(kind),
                  ),
                _AlgoChip(
                  key: const ValueKey('algo-poe-toggle'),
                  palette: pal,
                  label: poeTotal > 0 ? 'POE 预测 $poeHits/$poeTotal' : 'POE 预测',
                  selected: _poeEnabled,
                  icon: AppIcons.tip,
                  accentColor: pal.amber,
                  onTap: () {
                    Feel.tick();
                    EduBoardGestureLock.edited(context);
                    setState(() => _poeEnabled = !_poeEnabled);
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Visualization canvas
            RepaintBoundary(
              child: Container(
                height: 205,
                decoration: BoxDecoration(
                  color: pal.plotBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: pal.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _activeSpec.kind == EduAlgorithmKind.bfsGrid
                    ? CustomPaint(
                        painter: _BfsGridPainter(
                          spec: _activeSpec,
                          frame: frame,
                          palette: pal,
                          textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10),
                          drawProgress: dp,
                        ),
                        size: Size.infinite,
                      )
                    : CustomPaint(
                        painter: _ArrayBarsPainter(
                          kind: _activeSpec.kind,
                          target: _activeSpec.target,
                          frame: frame,
                          palette: pal,
                          textStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10),
                          drawProgress: dp,
                        ),
                        size: Size.infinite,
                      ),
              ),
            ),
            const SizedBox(height: 8),

            // Step description strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: frame.swapped ? pal.accentBg : pal.chipBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: frame.swapped ? pal.accent.withValues(alpha: 0.5) : pal.border),
              ),
              child: Row(
                children: [
                  Icon(
                    frame.swapped ? AppIcons.swap : AppIcons.info,
                    size: 13,
                    color: frame.swapped ? pal.accent : pal.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      frame.description,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: pal.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),

            // Transport controls + scrubber
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StepButton(
                  key: const ValueKey('algo-prev-btn'),
                  palette: pal,
                  icon: AppIcons.keyLeft,
                  label: '上一步',
                  enabled: _stepIndex > 0,
                  onTap: () => _setStep(_stepIndex - 1),
                ),
                _StepButton(
                  key: const ValueKey('algo-next-btn'),
                  palette: pal,
                  icon: AppIcons.keyRight,
                  label: '下一步',
                  enabled: _stepIndex < _frames.length - 1,
                  primary: true,
                  onTap: () => _setStep(_stepIndex + 1),
                ),
                _StepButton(
                  key: const ValueKey('algo-reset-step-btn'),
                  palette: pal,
                  icon: AppIcons.restart,
                  label: '重置',
                  enabled: _stepIndex > 0,
                  onTap: _resetStep,
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: pal.chipBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '步骤 $_stepIndex / ${_frames.length - 1}',
                    style: AppType.tabular(
                      (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                        color: pal.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            StylusSlider(
              child: Slider(
                key: const ValueKey('algo-step-slider'),
                value: _stepIndex.toDouble(),
                min: 0,
                max: maxStep.toDouble(),
                divisions: maxStep,
                onChanged: (v) => _setStep(v.round()),
              ),
            ),

            // Counter pills
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _StatPill(
                  palette: pal,
                  label: _activeSpec.kind == EduAlgorithmKind.bfsGrid ? '出队节点' : '比较次数',
                  value: '${frame.comparisons}',
                  valueColor: pal.primary,
                ),
                _StatPill(
                  palette: pal,
                  label: _activeSpec.kind == EduAlgorithmKind.bfsGrid ? '入队扩展' : '交换/移动',
                  value: '${frame.swaps}',
                  valueColor: pal.accent,
                ),
                if (_activeSpec.kind == EduAlgorithmKind.binarySearch)
                  _StatPill(
                    palette: pal,
                    label: '目标值',
                    value: '${_activeSpec.target}',
                    valueColor: pal.amber,
                  ),
                if (_activeSpec.kind == EduAlgorithmKind.bfsGrid)
                  _StatPill(
                    palette: pal,
                    label: '队列规模',
                    value: '${frame.frontier.length}',
                    valueColor: pal.secondary,
                  ),
                if (frame.foundIndex != null && frame.foundIndex! >= 0)
                  _StatPill(
                    palette: pal,
                    label: _activeSpec.kind == EduAlgorithmKind.bfsGrid ? '最短步数' : '命中下标',
                    value: '${frame.foundIndex}',
                    valueColor: pal.success,
                  ),
              ],
            ),

            // POE prediction card
            if (_poeEnabled && frame.poePrompt != null) ...[
              const SizedBox(height: 8),
              _PoePredictionCard(
                palette: pal,
                prompt: frame.poePrompt!,
                selectedIndex: selectedPoe,
                onSelect: _selectPoeOption,
              ),
            ],

            // Compact pseudocode trace
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: pal.plotBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: pal.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var idx = 0; idx < pseudocode.length; idx++)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: (idx + 1) == frame.activeLine
                          ? BoxDecoration(
                              color: pal.primary.withValues(alpha: pal.isDark ? 0.22 : 0.12),
                              borderRadius: BorderRadius.circular(4),
                            )
                          : null,
                      child: Text(
                        '${(idx + 1) == frame.activeLine ? '▸ ' : '  '}${pseudocode[idx]}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.tabular(
                          (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10.5)).copyWith(
                            fontSize: 10.5,
                            color: (idx + 1) == frame.activeLine ? pal.primary : pal.textMuted,
                            fontWeight: (idx + 1) == frame.activeLine ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── CustomPainters ──────────────────────────────────────────────────────────

class _ArrayBarsPainter extends CustomPainter {
  const _ArrayBarsPainter({
    required this.kind,
    required this.target,
    required this.frame,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduAlgorithmKind kind;
  final int target;
  final EduAlgoFrame frame;
  final _AlgoPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final arr = frame.array;
    if (arr.isEmpty || size.width <= 16 || size.height <= 32) return;

    const padX = 14.0;
    const padTop = 30.0;
    const padBottom = 26.0;
    final plotW = size.width - padX * 2;
    final plotH = size.height - padTop - padBottom;
    final n = arr.length;
    final slotW = plotW / n;
    final barW = (slotW * 0.68).clamp(12.0, 44.0);

    var minVal = arr.first;
    var maxVal = arr.first;
    for (final v in arr) {
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    final baseMin = math.min(0, minVal).toDouble();
    final span = math.max(1.0, maxVal - baseMin);

    // Baseline
    final baseY = padTop + plotH;
    canvas.drawLine(
      Offset(padX, baseY),
      Offset(size.width - padX, baseY),
      Paint()
        ..color = palette.grid
        ..strokeWidth = 1.0,
    );

    final centers = <Offset>[];
    for (var i = 0; i < n; i++) {
      final frac = ((arr[i] - baseMin) / span).clamp(0.12, 1.0);
      final h = (plotH * frac * drawProgress).clamp(6.0, plotH);
      final cx = padX + slotW * (i + 0.5);
      final left = cx - barW / 2;
      final top = baseY - h;
      centers.add(Offset(cx, top));

      final bool isSorted;
      final bool isDimmed;
      final bool isActive;
      final bool isFound = frame.foundIndex == i;

      if (kind == EduAlgorithmKind.bubbleSort) {
        isSorted = i >= frame.sortedBoundary;
        isDimmed = false;
        isActive = i == frame.activeI || i == frame.activeJ;
      } else if (kind == EduAlgorithmKind.insertionSort) {
        isSorted = i < frame.sortedBoundary;
        isDimmed = false;
        isActive = i == frame.activeI || i == frame.activeJ || i == frame.midIndex;
      } else {
        // Binary search
        final lo = frame.activeI ?? 0;
        final hi = frame.activeJ ?? (n - 1);
        isSorted = false;
        isDimmed = i < lo || i > hi;
        isActive = i == frame.midIndex;
      }

      Color fill;
      Color border;
      if (isFound) {
        fill = palette.success.withValues(alpha: palette.isDark ? 0.45 : 0.30);
        border = palette.success;
      } else if (isActive && frame.swapped) {
        fill = palette.accent.withValues(alpha: palette.isDark ? 0.50 : 0.32);
        border = palette.accent;
      } else if (isActive) {
        fill = palette.amber.withValues(alpha: palette.isDark ? 0.42 : 0.28);
        border = palette.amber;
      } else if (isSorted) {
        fill = palette.success.withValues(alpha: palette.isDark ? 0.26 : 0.18);
        border = palette.success.withValues(alpha: 0.7);
      } else if (isDimmed) {
        fill = palette.grid.withValues(alpha: 0.35);
        border = palette.grid;
      } else {
        fill = palette.primary.withValues(alpha: palette.isDark ? 0.28 : 0.18);
        border = palette.primary.withValues(alpha: 0.65);
      }

      final rrect = RRect.fromRectAndCorners(
        Rect.fromLTWH(left, top, barW, h),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );
      canvas.drawRRect(rrect, Paint()..color = fill);
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = (isActive || isFound) ? 1.8 : 1.1,
      );

      // Value above bar
      _paintCenteredText(
        canvas,
        '${arr[i]}',
        Offset(cx, top - 11),
        isDimmed ? palette.textMuted.withValues(alpha: 0.5) : palette.textPrimary,
        textStyle,
        bold: isActive || isFound,
      );

      // Index below baseline
      String idxTag = '$i';
      if (kind == EduAlgorithmKind.binarySearch) {
        if (i == frame.midIndex) {
          idxTag = 'M$i';
        } else if (i == frame.activeI && i == frame.activeJ) {
          idxTag = 'LR';
        } else if (i == frame.activeI) {
          idxTag = 'L$i';
        } else if (i == frame.activeJ) {
          idxTag = 'R$i';
        }
      }
      _paintCenteredText(
        canvas,
        idxTag,
        Offset(cx, baseY + 11),
        (kind == EduAlgorithmKind.binarySearch && i == frame.midIndex) ? palette.amber : palette.textMuted,
        textStyle,
        bold: kind == EduAlgorithmKind.binarySearch && i == frame.midIndex,
      );
    }

    // Draw compare/swap arc between activeI and activeJ for sorting algorithms
    if ((kind == EduAlgorithmKind.bubbleSort || kind == EduAlgorithmKind.insertionSort) &&
        frame.activeI != null &&
        frame.activeJ != null &&
        frame.activeI! >= 0 &&
        frame.activeJ! >= 0 &&
        frame.activeI! < centers.length &&
        frame.activeJ! < centers.length &&
        frame.activeI != frame.activeJ) {
      final a = centers[frame.activeI!];
      final b = centers[frame.activeJ!];
      final arcY = math.max(8.0, math.min(a.dy, b.dy) - 20.0);
      final arcColor = frame.swapped ? palette.accent : palette.amber;
      final path = Path()
        ..moveTo(a.dx, arcY + 7)
        ..quadraticBezierTo((a.dx + b.dx) * 0.5, arcY - 6, b.dx, arcY + 7);
      canvas.drawPath(
        path,
        Paint()
          ..color = arcColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      _paintCenteredText(
        canvas,
        frame.swapped ? '⇄ 交换' : '比较',
        Offset((a.dx + b.dx) * 0.5, math.max(7.0, arcY - 4)),
        arcColor,
        textStyle,
        bold: true,
      );
    }

    // Target badge for Binary Search
    if (kind == EduAlgorithmKind.binarySearch) {
      _paintCenteredText(
        canvas,
        'target = $target',
        Offset(size.width - 48, 12),
        palette.primary,
        textStyle,
        bold: true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ArrayBarsPainter oldDelegate) =>
      oldDelegate.frame != frame ||
      oldDelegate.kind != kind ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

class _BfsGridPainter extends CustomPainter {
  const _BfsGridPainter({
    required this.spec,
    required this.frame,
    required this.palette,
    required this.textStyle,
    required this.drawProgress,
  });

  final EduAlgorithmLabSpec spec;
  final EduAlgoFrame frame;
  final _AlgoPalette palette;
  final TextStyle textStyle;
  final double drawProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = frame.gridRows > 0 ? frame.gridRows : spec.gridRows;
    final cols = frame.gridCols > 0 ? frame.gridCols : spec.gridCols;
    if (rows <= 0 || cols <= 0) return;

    const pad = 12.0;
    final cellSize = math.min((size.width - pad * 2) / cols, (size.height - pad * 2) / rows);
    final gridW = cellSize * cols;
    final gridH = cellSize * rows;
    final originX = (size.width - gridW) / 2;
    final originY = (size.height - gridH) / 2;

    final wallSet = frame.walls.toSet();
    final visitedSet = frame.visited.toSet();
    final frontierSet = frame.frontier.toSet();
    final pathSet = frame.shortestPath.toSet();

    Offset cellCenter(EduGridPoint pt) => Offset(
      originX + (pt.col + 0.5) * cellSize,
      originY + (pt.row + 0.5) * cellSize,
    );

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final pt = EduGridPoint(r, c);
        final rect = Rect.fromLTWH(
          originX + c * cellSize + 1.5,
          originY + r * cellSize + 1.5,
          cellSize - 3.0,
          cellSize - 3.0,
        );
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5));

        Color bg = palette.chipBg;
        Color border = palette.grid;
        if (wallSet.contains(pt)) {
          bg = palette.textMuted.withValues(alpha: palette.isDark ? 0.45 : 0.35);
          border = palette.textMuted.withValues(alpha: 0.7);
        } else if (pathSet.contains(pt)) {
          bg = palette.success.withValues(alpha: palette.isDark ? 0.42 : 0.28);
          border = palette.success;
        } else if (pt == frame.currentCell) {
          bg = palette.accent.withValues(alpha: palette.isDark ? 0.44 : 0.26);
          border = palette.accent;
        } else if (frontierSet.contains(pt)) {
          bg = palette.amber.withValues(alpha: palette.isDark ? 0.32 : 0.22);
          border = palette.amber;
        } else if (visitedSet.contains(pt)) {
          bg = palette.primary.withValues(alpha: palette.isDark ? 0.22 : 0.14);
          border = palette.primary.withValues(alpha: 0.55);
        }

        canvas.drawRRect(rrect, Paint()..color = bg);
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = border
            ..style = PaintingStyle.stroke
            ..strokeWidth = (pt == frame.currentCell || pathSet.contains(pt)) ? 1.8 : 1.0,
        );

        final dist = frame.distances[pt.key];
        final String cellLabel;
        Color labelColor = palette.textPrimary;
        if (pt == spec.start) {
          cellLabel = 'S';
          labelColor = palette.primary;
        } else if (pt == spec.goal) {
          cellLabel = 'G';
          labelColor = palette.success;
        } else if (wallSet.contains(pt)) {
          cellLabel = '×';
          labelColor = palette.textMuted;
        } else if (dist != null) {
          cellLabel = '$dist';
          labelColor = palette.textPrimary;
        } else {
          cellLabel = '';
        }

        if (cellLabel.isNotEmpty) {
          _paintCenteredText(
            canvas,
            cellLabel,
            rect.center,
            labelColor,
            textStyle,
            bold: pt == spec.start || pt == spec.goal || pathSet.contains(pt),
          );
        }
      }
    }

    // Draw reconstructed shortest path polyline
    if (frame.shortestPath.length >= 2) {
      final path = Path();
      final totalSegs = frame.shortestPath.length - 1;
      final visibleSegs = (totalSegs * drawProgress).clamp(0.0, totalSegs.toDouble());
      final p0 = cellCenter(frame.shortestPath.first);
      path.moveTo(p0.dx, p0.dy);
      for (var i = 0; i < totalSegs; i++) {
        final a = cellCenter(frame.shortestPath[i]);
        final b = cellCenter(frame.shortestPath[i + 1]);
        if (i + 1 <= visibleSegs) {
          path.lineTo(b.dx, b.dy);
        } else if (i < visibleSegs) {
          final t = visibleSegs - i;
          path.lineTo(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.success
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BfsGridPainter oldDelegate) =>
      oldDelegate.frame != frame ||
      oldDelegate.drawProgress != drawProgress ||
      oldDelegate.palette.isDark != palette.isDark;
}

// ── Shared Subwidgets & Adaptive Palette ────────────────────────────────────

class _PoePredictionCard extends StatelessWidget {
  const _PoePredictionCard({
    required this.palette,
    required this.prompt,
    required this.selectedIndex,
    required this.onSelect,
  });

  final _AlgoPalette palette;
  final EduAlgoPoePrompt prompt;
  final int? selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final answered = selectedIndex != null;
    final isCorrect = answered && selectedIndex == prompt.correctIndex;
    final borderCol = !answered
        ? palette.amber.withValues(alpha: 0.55)
        : (isCorrect ? palette.success.withValues(alpha: 0.65) : palette.accent.withValues(alpha: 0.65));
    final bgCol = !answered
        ? palette.amberBg
        : (isCorrect ? palette.successBg : palette.accentBg);

    return Container(
      key: const ValueKey('algo-poe-card'),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: bgCol,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                answered ? (isCorrect ? AppIcons.success : AppIcons.warning) : AppIcons.tip,
                size: 13,
                color: answered ? (isCorrect ? palette.success : palette.accent) : palette.amber,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'POE 预测：${prompt.question}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < prompt.options.length; i++)
                _AlgoChip(
                  key: ValueKey('algo-poe-opt-$i'),
                  palette: palette,
                  label: prompt.options[i],
                  selected: selectedIndex == i,
                  accentColor: answered && i == prompt.correctIndex
                      ? palette.success
                      : (selectedIndex == i && !isCorrect ? palette.accent : palette.amber),
                  onTap: () => onSelect(i),
                ),
            ],
          ),
          if (answered) ...[
            const SizedBox(height: 5),
            Text(
              '${isCorrect ? '✓ 预测命中！' : '✗ 实际走向：${prompt.options[prompt.correctIndex]} · '}${prompt.explanation}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: isCorrect ? palette.success : palette.accent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    super.key,
    required this.palette,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.primary = false,
  });

  final _AlgoPalette palette;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = !enabled
        ? palette.textMuted.withValues(alpha: 0.45)
        : (primary ? palette.primary : palette.textPrimary);
    final bg = primary && enabled
        ? palette.primary.withValues(alpha: palette.isDark ? 0.22 : 0.12)
        : palette.chipBg;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: primary && enabled ? palette.primary.withValues(alpha: 0.55) : palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: primary ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlgoChip extends StatelessWidget {
  const _AlgoChip({
    super.key,
    required this.palette,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.accentColor,
  });

  final _AlgoPalette palette;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.palette,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final _AlgoPalette palette;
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
            TextSpan(
              text: '$label ',
              style: base.copyWith(color: palette.textMuted),
            ),
            TextSpan(
              text: value,
              style: AppType.tabular(
                base.copyWith(
                  fontWeight: FontWeight.w600,
                  color: valueColor ?? palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _AlgoPalette {
  const _AlgoPalette({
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
    required this.amberBg,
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
  final Color amberBg;
  final Color success;
  final Color successBg;
  final Color textPrimary;
  final Color textMuted;

  factory _AlgoPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);
    return _AlgoPalette(
      isDark: isDark,
      cardBg: scheme.surface.withValues(alpha: isDark ? 0.78 : 0.85),
      plotBg: isDark ? scheme.surfaceContainerLowest.withValues(alpha: 0.74) : scheme.surfaceContainerLowest,
      chipBg: scheme.surfaceContainerLow,
      border: scheme.outlineVariant.withValues(alpha: isDark ? 0.68 : 0.78),
      grid: scheme.outlineVariant.withValues(alpha: isDark ? 0.32 : 0.48),
      primary: isDark ? const Color(0xFF7CC6FE) : scheme.primary,
      secondary: isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0D9488),
      accent: isDark ? const Color(0xFFFF7B6B) : const Color(0xFFDB4B37),
      accentBg: isDark ? const Color(0xFF7F1D1D).withValues(alpha: 0.38) : dsh.dangerContainer,
      amber: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      amberBg: isDark ? const Color(0xFF78350F).withValues(alpha: 0.34) : const Color(0xFFFEF3C7),
      success: isDark ? const Color(0xFF6EE7B7) : dsh.success,
      successBg: isDark ? const Color(0xFF14532D).withValues(alpha: 0.45) : dsh.successContainer,
      textPrimary: scheme.onSurface,
      textMuted: dsh.textTertiary,
    );
  }
}

void _paintCenteredText(
  Canvas canvas,
  String text,
  Offset center,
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
  tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
}
