// Interactive Step-by-Step Mathematical Derivation Pad for DSH-EDU.
//
// Combines the <5ms offline [EduDerivationChecker] with the Academic Studio
// [EduMathKeyboardBar] so students get instant per-line algebraic/domain/root
// verification and targeted diagnostics before escalating a single broken step
// to the AI tutor (`问老师这一步`).

import 'package:flutter/material.dart';

import '../../board/edu_derivation_checker.dart';
import '../../feel/feel.dart';
import '../../themes/semantic_colors.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/typography.dart';
import 'edu_math_keyboard_bar.dart';

/// Academic Studio interactive line-by-line derivation pad with live offline
/// equivalence & error-class diagnostics and a docked STEM formula keyboard bar.
class EduDerivationPad extends StatefulWidget {
  const EduDerivationPad({
    super.key,
    this.problemTitle = '逐步推导自检',
    this.problemExpression,
    this.targetAnswer,
    this.initialSteps = const <String>[''],
    this.onReportChanged,
    this.onAskTutor,
    this.showKeyboardBar = true,
    this.compactKeyboard,
    this.placeholderHint = '输入这一步的表达式或等式…',
  });

  /// Header label displayed at the top of the derivation card.
  final String problemTitle;

  /// Optional starting problem expression/equation shown in the header and used
  /// as the verification baseline for Step 1.
  final String? problemExpression;

  /// Optional expected final expression/equation to detect completion.
  final String? targetAnswer;

  /// Initial step lines populated into the pad (defaults to one empty row).
  final List<String> initialSteps;

  /// Fired whenever live offline verification recomputes [EduDerivationReport].
  final ValueChanged<EduDerivationReport>? onReportChanged;

  /// Fired when the student taps 「问老师这一步」 on a diagnosed step, receiving
  /// a compact prompt targeting ONLY that broken transition.
  final ValueChanged<String>? onAskTutor;

  /// Whether to dock [EduMathKeyboardBar] at the bottom of the pad.
  final bool showKeyboardBar;

  /// Explicit compact toggle for [EduMathKeyboardBar]; defaults to auto-compact
  /// below `440dp` width.
  final bool? compactKeyboard;

  /// Placeholder hint displayed inside empty step fields.
  final String placeholderHint;

  static ValueKey<String> stepFieldKey(int index) => ValueKey('derivation-step-field-$index');
  static ValueKey<String> stepBadgeKey(int index) => ValueKey('derivation-step-badge-$index');
  static ValueKey<String> stepHintKey(int index) => ValueKey('derivation-step-hint-$index');
  static ValueKey<String> stepDeleteKey(int index) => ValueKey('derivation-step-delete-$index');
  static ValueKey<String> askTutorKey(int index) => ValueKey('derivation-ask-tutor-$index');
  static const ValueKey<String> addStepKey = ValueKey('derivation-add-step');
  static const ValueKey<String> statusSummaryKey = ValueKey('derivation-status-summary');

  @override
  State<EduDerivationPad> createState() => _EduDerivationPadState();
}

class _StepRowEntry {
  _StepRowEntry({required this.id, required this.controller, required this.focusNode});

  final int id;
  final TextEditingController controller;
  final FocusNode focusNode;
  bool hintExpanded = true;

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

class _EduDerivationPadState extends State<EduDerivationPad> {
  static const _narrowBreakpoint = 440.0;

  final List<_StepRowEntry> _rows = <_StepRowEntry>[];
  int _nextRowId = 0;
  int _activeIndex = 0;
  late EduDerivationReport _report;

  @override
  void initState() {
    super.initState();
    final seed = widget.initialSteps.isEmpty ? const <String>[''] : widget.initialSteps;
    for (var i = 0; i < seed.length; i++) {
      _rows.add(_createEntry(seed[i]));
    }
    _report = _computeReport();
  }

  @override
  void didUpdateWidget(covariant EduDerivationPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.problemExpression != widget.problemExpression || oldWidget.targetAnswer != widget.targetAnswer) {
      _reverify(notify: true);
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  _StepRowEntry _createEntry(String initialText) {
    final id = _nextRowId++;
    final controller = TextEditingController(text: initialText);
    final focusNode = FocusNode();
    final entry = _StepRowEntry(id: id, controller: controller, focusNode: focusNode);

    controller.addListener(() => _onRowTextChanged(entry));
    focusNode.addListener(() {
      if (!focusNode.hasFocus) return;
      final idx = _rows.indexOf(entry);
      if (idx >= 0 && idx != _activeIndex && mounted) {
        setState(() => _activeIndex = idx);
      }
    });
    return entry;
  }

  void _onRowTextChanged(_StepRowEntry entry) {
    if (!mounted) return;
    final idx = _rows.indexOf(entry);
    if (idx < 0) return;
    _reverify(notify: true);
  }

  EduDerivationReport _computeReport() {
    return EduDerivationChecker.check(
      <String>[for (final r in _rows) r.controller.text],
      initialExpression: widget.problemExpression,
      targetAnswer: widget.targetAnswer,
    );
  }

  void _reverify({required bool notify}) {
    final next = _computeReport();
    setState(() {
      _report = next;
      // Automatically expand newly failing step hints so students see feedback
      // right away without extra taps.
      for (var i = 0; i < _rows.length && i < next.steps.length; i++) {
        if (next.steps[i].status.isError) {
          _rows[i].hintExpanded = true;
        }
      }
    });
    if (notify) {
      widget.onReportChanged?.call(next);
    }
  }

  void _addStep({bool focusNew = true}) {
    Feel.tick();
    final entry = _createEntry('');
    setState(() {
      _rows.add(entry);
      _activeIndex = _rows.length - 1;
      _report = _computeReport();
    });
    widget.onReportChanged?.call(_report);
    if (focusNew) {
      entry.focusNode.requestFocus();
    }
  }

  void _removeStep(int index) {
    if (_rows.length <= 1 || index < 0 || index >= _rows.length) return;
    Feel.tick();
    final removed = _rows.removeAt(index);
    removed.dispose();
    setState(() {
      if (_activeIndex >= _rows.length) {
        _activeIndex = _rows.length - 1;
      }
      _report = _computeReport();
    });
    widget.onReportChanged?.call(_report);
  }

  void _toggleHint(int index) {
    if (index < 0 || index >= _rows.length) return;
    Feel.tick();
    setState(() {
      _rows[index].hintExpanded = !_rows[index].hintExpanded;
    });
  }

  void _handleAskTutor(int stepIndex) {
    final cb = widget.onAskTutor;
    if (cb == null) return;
    Feel.tap();
    final prompt = _report.buildCoachSummaryPrompt(focusStepIndex: stepIndex);
    cb(prompt);
  }

  TextEditingController get _activeController {
    final safeIdx = _activeIndex.clamp(0, _rows.length - 1);
    return _rows[safeIdx].controller;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = theme.extension<DshColors>();
    final isDark = theme.brightness == Brightness.dark;
    final palette = _PadTonePalette.resolve(scheme, dsh, isDark);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth.isFinite && constraints.maxWidth < _narrowBreakpoint;
        final compactKb = widget.compactKeyboard ?? isNarrow;
        final pad = isNarrow ? AppSpace.md : AppSpace.lg;

        final stepsColumn = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _rows.length; i++) ...[
              _DerivationStepRow(
                key: ValueKey('derivation-row-${_rows[i].id}'),
                index: i,
                entry: _rows[i],
                result: i < _report.steps.length ? _report.steps[i] : null,
                isActive: i == _activeIndex,
                canDelete: _rows.length > 1,
                isNarrow: isNarrow,
                placeholderHint: widget.placeholderHint,
                palette: palette,
                onTapField: () {
                  if (_activeIndex != i) {
                    setState(() => _activeIndex = i);
                  }
                },
                onSubmitted: () {
                  if (i == _rows.length - 1) {
                    _addStep(focusNew: true);
                  } else {
                    _rows[i + 1].focusNode.requestFocus();
                  }
                },
                onToggleHint: () => _toggleHint(i),
                onDelete: () => _removeStep(i),
                onAskTutor: widget.onAskTutor == null ? null : () => _handleAskTutor(i),
              ),
              const SizedBox(height: AppSpace.sm),
            ],
            _AddStepButton(key: EduDerivationPad.addStepKey, palette: palette, onTap: () => _addStep(focusNew: true)),
          ],
        );

        final header = _PadHeader(
          title: widget.problemTitle,
          problemExpression: widget.problemExpression,
          report: _report,
          palette: palette,
          isNarrow: isNarrow,
        );

        final keyboard = widget.showKeyboardBar
            ? Padding(
                padding: EdgeInsets.only(top: isNarrow ? AppSpace.sm : AppSpace.md),
                child: EduMathKeyboardBar(controller: _activeController, compact: compactKb),
              )
            : null;

        // Adapt seamlessly to both bounded viewport containers (e.g. phone/tablet
        // sheet or split pane) and unbounded scroll views (e.g. embedded in a card).
        final Widget body;
        if (constraints.hasBoundedHeight) {
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              SizedBox(height: isNarrow ? AppSpace.sm : AppSpace.md),
              Expanded(child: SingleChildScrollView(child: stepsColumn)),
              ?keyboard,
            ],
          );
        } else {
          body = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              SizedBox(height: isNarrow ? AppSpace.sm : AppSpace.md),
              stepsColumn,
              ?keyboard,
            ],
          );
        }

        return Container(
          decoration: BoxDecoration(
            color: palette.cardBg,
            borderRadius: AppShape.radiusLg,
            border: Border.all(color: palette.cardBorder, width: 0.85),
          ),
          padding: EdgeInsets.all(pad),
          child: body,
        );
      },
    );
  }
}

class _PadHeader extends StatelessWidget {
  const _PadHeader({
    required this.title,
    required this.problemExpression,
    required this.report,
    required this.palette,
    required this.isNarrow,
  });

  final String title;
  final String? problemExpression;
  final EduDerivationReport report;
  final _PadTonePalette palette;
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final summary = _summaryDescriptor(report, palette);
    final hasProblem = problemExpression != null && problemExpression!.trim().isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.xs + 2,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.write, size: 17, color: palette.accent),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isNarrow ? 14.5 : 15.5,
                      fontWeight: FontWeight.w600,
                      color: palette.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
            Container(
              key: EduDerivationPad.statusSummaryKey,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: summary.bg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: summary.border, width: 0.75),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(summary.icon, size: 13.5, color: summary.fg),
                  const SizedBox(width: 5),
                  Text(
                    summary.label,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: summary.fg, height: 1.2),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (hasProblem) ...[
          const SizedBox(height: AppSpace.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.problemWellBg,
              borderRadius: AppShape.radiusSm,
              border: Border.all(color: palette.cardBorder, width: 0.75),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: palette.accentSoft, borderRadius: AppShape.radiusXs),
                  child: Text(
                    '题目',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: palette.accent),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    problemExpression!.trim(),
                    style: AppType.mono(
                      size: isNarrow ? 13.5 : 14.5,
                      weight: FontWeight.w600,
                      color: palette.inkPrimary,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  _StatusVisual _summaryDescriptor(EduDerivationReport r, _PadTonePalette p) {
    if (!r.hasNonEmptySteps) {
      return _StatusVisual(
        icon: AppIcons.pending,
        label: '本地实时验算',
        bg: p.neutralBg,
        fg: p.inkMuted,
        border: p.cardBorder,
      );
    }
    if (r.firstErrorIndex != null) {
      return _StatusVisual(
        icon: AppIcons.warning,
        label: '第 ${r.firstErrorIndex! + 1} 步需检查',
        bg: p.amberBg,
        fg: p.amberFg,
        border: p.amberBorder,
      );
    }
    if (r.reachedTarget) {
      return _StatusVisual(
        icon: AppIcons.success,
        label: '推导完成 · 已达目标',
        bg: p.emeraldBg,
        fg: p.emeraldFg,
        border: p.emeraldBorder,
      );
    }
    if (r.allValid) {
      final validCount = r.steps.where((s) => s.status == EduDerivationStatus.equivalent).length;
      return _StatusVisual(
        icon: AppIcons.success,
        label: '前 $validCount 步均等价',
        bg: p.emeraldBg,
        fg: p.emeraldFg,
        border: p.emeraldBorder,
      );
    }
    return _StatusVisual(
      icon: AppIcons.info,
      label: '存在待确认步骤',
      bg: p.neutralBg,
      fg: p.inkSecondary,
      border: p.cardBorder,
    );
  }
}

class _DerivationStepRow extends StatelessWidget {
  const _DerivationStepRow({
    super.key,
    required this.index,
    required this.entry,
    required this.result,
    required this.isActive,
    required this.canDelete,
    required this.isNarrow,
    required this.placeholderHint,
    required this.palette,
    required this.onTapField,
    required this.onSubmitted,
    required this.onToggleHint,
    required this.onDelete,
    required this.onAskTutor,
  });

  final int index;
  final _StepRowEntry entry;
  final EduDerivationStepResult? result;
  final bool isActive;
  final bool canDelete;
  final bool isNarrow;
  final String placeholderHint;
  final _PadTonePalette palette;
  final VoidCallback onTapField;
  final VoidCallback onSubmitted;
  final VoidCallback onToggleHint;
  final VoidCallback onDelete;
  final VoidCallback? onAskTutor;

  @override
  Widget build(BuildContext context) {
    final status = result?.status ?? EduDerivationStatus.empty;
    final visual = _statusVisual(status, result?.isBaseline ?? false, palette);
    final showDiagnosticDrawer = result != null && (status.isError || status == EduDerivationStatus.undecided);

    final rowBorder = isActive
        ? palette.accent
        : status.isError
        ? palette.amberBorder
        : status == EduDerivationStatus.equivalent
        ? palette.emeraldBorder.withValues(alpha: 0.7)
        : palette.cardBorder;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        color: palette.rowBg,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: rowBorder, width: isActive ? 1.25 : 0.8),
      ),
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 10 : 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Step badge (`Step 1`, `Step 2`, ...).
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isActive ? palette.accentSoft : palette.neutralBg,
                  borderRadius: AppShape.radiusXs,
                ),
                child: Text(
                  'Step ${index + 1}',
                  style: AppType.tabular(
                    TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isActive ? palette.accent : palette.inkSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Editable math formula line.
              Expanded(
                child: TextField(
                  key: EduDerivationPad.stepFieldKey(index),
                  controller: entry.controller,
                  focusNode: entry.focusNode,
                  onTap: onTapField,
                  onSubmitted: (_) => onSubmitted(),
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: AppType.mono(size: isNarrow ? 13.5 : 14.5, color: palette.inkPrimary, height: 1.35),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    hintText: placeholderHint,
                    hintStyle: TextStyle(fontSize: 13, color: palette.inkMuted),
                  ),
                ),
              ),

              const SizedBox(width: 6),

              // Live status pill (clickable to toggle hint drawer when diagnostic exists).
              Pressable(
                key: EduDerivationPad.stepBadgeKey(index),
                onTap: showDiagnosticDrawer ? onToggleHint : null,
                enabled: showDiagnosticDrawer,
                haptic: false,
                semanticLabel: '第 ${index + 1} 步状态：${visual.label}',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: visual.bg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: visual.border, width: 0.75),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(visual.icon, size: 13, color: visual.fg),
                      if (!isNarrow || status.isError || status == EduDerivationStatus.undecided) ...[
                        const SizedBox(width: 4),
                        Text(
                          visual.label,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: visual.fg, height: 1.2),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              if (canDelete) ...[
                const SizedBox(width: 4),
                Pressable(
                  key: EduDerivationPad.stepDeleteKey(index),
                  onTap: onDelete,
                  haptic: false,
                  semanticLabel: '删除第 ${index + 1} 步',
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: Icon(AppIcons.close, size: 14, color: palette.inkMuted),
                  ),
                ),
              ],
            ],
          ),

          // Expandable inline diagnostic hint + counterexample + 「问老师这一步」 CTA.
          if (showDiagnosticDrawer && entry.hintExpanded) ...[
            const SizedBox(height: 8),
            Container(
              key: EduDerivationPad.stepHintKey(index),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: visual.bg,
                borderRadius: AppShape.radiusSm,
                border: Border.all(color: visual.border, width: 0.75),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(result!.message, style: TextStyle(fontSize: 12.5, color: visual.fg, height: 1.45)),
                  if (result!.counterexampleX != null) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: palette.rowBg.withValues(alpha: 0.8),
                            borderRadius: AppShape.radiusXs,
                            border: Border.all(color: visual.border, width: 0.6),
                          ),
                          child: Text(
                            _counterexampleBadgeText(result!),
                            style: AppType.mono(size: 11.5, weight: FontWeight.w600, color: visual.fg, height: 1.3),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (onAskTutor != null) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Pressable(
                        key: EduDerivationPad.askTutorKey(index),
                        onTap: onAskTutor,
                        haptic: false,
                        semanticLabel: '问老师第 ${index + 1} 步',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: palette.accent, borderRadius: BorderRadius.circular(999)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(AppIcons.askAi, size: 13.5, color: palette.onAccent),
                              const SizedBox(width: 5),
                              Text(
                                '问老师这一步',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: palette.onAccent,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _counterexampleBadgeText(EduDerivationStepResult r) {
    final v = r.counterexampleVariable ?? 'x';
    final x = EduDerivationChecker.formatNumber(r.counterexampleX!);
    final prevVal = r.counterexamplePrevValue == null
        ? '无定义'
        : EduDerivationChecker.formatNumber(r.counterexamplePrevValue!);
    final currVal = r.counterexampleCurrValue == null
        ? '无定义'
        : EduDerivationChecker.formatNumber(r.counterexampleCurrValue!);
    return '反例 $v = $x（前 $prevVal → 现 $currVal）';
  }

  _StatusVisual _statusVisual(EduDerivationStatus status, bool isBaseline, _PadTonePalette p) {
    return switch (status) {
      EduDerivationStatus.equivalent => _StatusVisual(
        icon: AppIcons.success,
        label: isBaseline ? '基准' : '等价',
        bg: p.emeraldBg,
        fg: p.emeraldFg,
        border: p.emeraldBorder,
      ),
      EduDerivationStatus.signFlipSuspected ||
      EduDerivationStatus.constantOffsetError ||
      EduDerivationStatus.rootSetChanged ||
      EduDerivationStatus.domainMismatch ||
      EduDerivationStatus.notEquivalent => _StatusVisual(
        icon: AppIcons.warning,
        label: status.badgeLabel,
        bg: p.amberBg,
        fg: p.amberFg,
        border: p.amberBorder,
      ),
      EduDerivationStatus.syntaxError => _StatusVisual(
        icon: AppIcons.error,
        label: status.badgeLabel,
        bg: p.dangerBg,
        fg: p.dangerFg,
        border: p.dangerBorder,
      ),
      EduDerivationStatus.undecided => _StatusVisual(
        icon: AppIcons.info,
        label: status.badgeLabel,
        bg: p.neutralBg,
        fg: p.inkSecondary,
        border: p.cardBorder,
      ),
      EduDerivationStatus.empty => _StatusVisual(
        icon: AppIcons.pending,
        label: status.badgeLabel,
        bg: p.neutralBg,
        fg: p.inkMuted,
        border: p.cardBorder,
      ),
    };
  }
}

class _AddStepButton extends StatelessWidget {
  const _AddStepButton({super.key, required this.palette, required this.onTap});

  final _PadTonePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      haptic: false,
      semanticLabel: '添加下一步',
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.neutralBg,
          borderRadius: AppShape.radiusMd,
          border: Border.all(color: palette.cardBorder, width: 0.85),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.add, size: 15, color: palette.accent),
            const SizedBox(width: 6),
            Text(
              '添加下一步',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: palette.accent),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusVisual {
  const _StatusVisual({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
    required this.border,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;
  final Color border;
}

class _PadTonePalette {
  const _PadTonePalette({
    required this.cardBg,
    required this.cardBorder,
    required this.rowBg,
    required this.problemWellBg,
    required this.neutralBg,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.emeraldBg,
    required this.emeraldFg,
    required this.emeraldBorder,
    required this.amberBg,
    required this.amberFg,
    required this.amberBorder,
    required this.dangerBg,
    required this.dangerFg,
    required this.dangerBorder,
  });

  final Color cardBg;
  final Color cardBorder;
  final Color rowBg;
  final Color problemWellBg;
  final Color neutralBg;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color emeraldBg;
  final Color emeraldFg;
  final Color emeraldBorder;
  final Color amberBg;
  final Color amberFg;
  final Color amberBorder;
  final Color dangerBg;
  final Color dangerFg;
  final Color dangerBorder;

  static _PadTonePalette resolve(ColorScheme scheme, DshColors? dsh, bool isDark) {
    final emeraldFg = dsh?.onSuccessContainer ?? (isDark ? const Color(0xFF86EFAC) : const Color(0xFF065F46));
    final emeraldBg = dsh?.successContainer ?? (isDark ? const Color(0xFF132E24) : const Color(0xFFECFDF5));
    final emeraldBorder = (dsh?.success ?? (isDark ? const Color(0xFF34D399) : const Color(0xFF10B981))).withValues(
      alpha: isDark ? 0.45 : 0.35,
    );

    final amberFg = dsh?.onWarningContainer ?? (isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E));
    final amberBg = dsh?.warningContainer ?? (isDark ? const Color(0xFF2F2312) : const Color(0xFFFFFBEB));
    final amberBorder = (dsh?.warning ?? (isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706))).withValues(
      alpha: isDark ? 0.5 : 0.38,
    );

    final dangerFg = dsh?.onDangerContainer ?? scheme.onErrorContainer;
    final dangerBg = dsh?.dangerContainer ?? scheme.errorContainer;
    final dangerBorder = (dsh?.danger ?? scheme.error).withValues(alpha: isDark ? 0.5 : 0.4);

    return _PadTonePalette(
      cardBg: isDark ? scheme.surfaceContainerLow : scheme.surface,
      cardBorder: scheme.outlineVariant,
      rowBg: isDark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
      problemWellBg: isDark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow,
      neutralBg: scheme.surfaceContainerHighest.withValues(alpha: isDark ? 0.4 : 0.55),
      inkPrimary: scheme.onSurface,
      inkSecondary: scheme.onSurfaceVariant,
      inkMuted: dsh?.textTertiary ?? scheme.onSurfaceVariant.withValues(alpha: 0.72),
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      accentSoft: scheme.primary.withValues(alpha: isDark ? 0.2 : 0.1),
      emeraldBg: emeraldBg,
      emeraldFg: emeraldFg,
      emeraldBorder: emeraldBorder,
      amberBg: amberBg,
      amberFg: amberFg,
      amberBorder: amberBorder,
      dangerBg: dangerBg,
      dangerFg: dangerFg,
      dangerBorder: dangerBorder,
    );
  }
}
