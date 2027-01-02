// Academic Studio Feynman Reverse Teach-Back modal sheet & slide-over drawer
// ("费曼讲题").
//
// Hides the teacher's board explanation behind an anti-self-deception peek
// guardrail, guides the student through each checkpoint in their own words,
// renders an instant 3-pillar mastery radar bar + amber diagnostic pills, and
// hands off a laser-focused AI "curious student" follow-up prompt.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_board_model.dart';
import '../../edu/edu_feynman_session.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_dictation_mic_button.dart';
import 'edu_studio_tokens.dart';

/// Quick structural starters inserted into the student's Feynman explanation box.
const List<({String chipLabel, String insertText})> kEduFeynmanStarters = [
  (chipLabel: '本质上是因为…', insertText: '本质上是因为'),
  (chipLabel: '前提条件是…', insertText: '前提条件是'),
  (chipLabel: '反例/边界在于…', insertText: '反例/边界在于'),
];

/// Opens the Feynman Reverse Teach-Back Studio: a right-edge slide-over drawer
/// on wide viewports (`>= 760`) and a warm-paper modal bottom sheet on narrow
/// phone widths.
Future<EduFeynmanReport?> showEduFeynmanSheet(
  BuildContext context, {
  EduBoardDoc? boardDoc,
  EduFeynmanSession? initialSession,
  ValueChanged<String>? onSendToAiStudent,
  ValueChanged<EduFeynmanReport>? onCompleted,
}) {
  assert(boardDoc != null || initialSession != null, 'Provide either boardDoc or initialSession.');
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  if (size.width >= 760) {
    final drawerWidth = math.min(600.0, size.width * 0.62);
    final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    return showGeneralDialog<EduFeynmanReport>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogContext, _, _) => Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: drawerWidth,
          height: double.infinity,
          child: EduFeynmanSheet(
            boardDoc: boardDoc,
            initialSession: initialSession,
            isSideDrawer: true,
            onSendToAiStudent: onSendToAiStudent,
            onCompleted: onCompleted,
          ),
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduced) return child;
        final slide = Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: AppMotion.sheetRise, reverseCurve: AppMotion.sheetFall));
        return SlideTransition(position: slide, child: child);
      },
    );
  }

  return showModalBottomSheet<EduFeynmanReport>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    sheetAnimationStyle: reduced
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.sheetIn,
            reverseDuration: AppMotion.sheetOut,
            curve: AppMotion.sheetRise,
            reverseCurve: AppMotion.sheetFall,
          ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.92,
      child: EduFeynmanSheet(
        boardDoc: boardDoc,
        initialSession: initialSession,
        isSideDrawer: false,
        onSendToAiStudent: onSendToAiStudent,
        onCompleted: onCompleted,
      ),
    ),
  );
}

/// Interactive Feynman Teach-Back studio widget. Can be presented via
/// [showEduFeynmanSheet] or embedded directly in custom layouts.
class EduFeynmanSheet extends StatefulWidget {
  const EduFeynmanSheet({
    super.key,
    this.boardDoc,
    this.initialSession,
    this.isSideDrawer = false,
    this.onSendToAiStudent,
    this.onCompleted,
  }) : assert(boardDoc != null || initialSession != null, 'Provide either boardDoc or initialSession.');

  final EduBoardDoc? boardDoc;
  final EduFeynmanSession? initialSession;
  final bool isSideDrawer;
  final ValueChanged<String>? onSendToAiStudent;
  final ValueChanged<EduFeynmanReport>? onCompleted;

  @override
  State<EduFeynmanSheet> createState() => _EduFeynmanSheetState();
}

class _EduFeynmanSheetState extends State<EduFeynmanSheet> {
  late EduFeynmanSession _session;
  late final TextEditingController _controller;
  final Map<String, String> _drafts = <String, String>{};
  final Set<String> _expandedReferences = <String>{};
  String? _confirmedDraftBeforeSpeech;
  bool _hasProvisionalSpeech = false;
  bool _showingReport = false;
  bool _completionReported = false;

  @override
  void initState() {
    super.initState();
    _session = widget.initialSession ?? EduFeynmanSession.fromBoardDoc(widget.boardDoc!);
    for (final cp in _session.checkpoints) {
      final st = _session.stateFor(cp.stepId);
      if (st.latestExplanation.isNotEmpty) {
        _drafts[cp.stepId] = st.latestExplanation;
      }
      if (st.peeked) {
        _expandedReferences.add(cp.stepId);
      }
    }
    _controller = TextEditingController(text: _drafts[_session.currentCheckpoint.stepId] ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _switchCheckpoint(int index) {
    final currentId = _session.currentCheckpoint.stepId;
    final textToSave =
        EduDictationArbiter.isBusy(_controller) && _hasProvisionalSpeech && _confirmedDraftBeforeSpeech != null
        ? _confirmedDraftBeforeSpeech!
        : _controller.text;
    _drafts[currentId] = textToSave;
    _confirmedDraftBeforeSpeech = null;
    _hasProvisionalSpeech = false;
    final nextSession = _session.selectCheckpoint(index);
    final nextId = nextSession.currentCheckpoint.stepId;
    final nextDraft = _drafts[nextId] ?? nextSession.stateFor(nextId).latestExplanation;
    setState(() {
      _showingReport = false;
      _session = nextSession;
      _controller.value = TextEditingValue(
        text: nextDraft,
        selection: TextSelection.collapsed(offset: nextDraft.length),
      );
    });
  }

  void _insertStarter(String starter) {
    if (EduDictationArbiter.isBusy(_controller)) return;
    final current = _controller.text;
    final prefix = current.isEmpty || current.endsWith('\n') || current.endsWith(' ') ? '' : '\n';
    final nextText = '$current$prefix$starter';
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _drafts[_session.currentCheckpoint.stepId] = nextText;
    setState(() {});
  }

  void _togglePeekReference() {
    final stepId = _session.currentCheckpoint.stepId;
    final currentlyExpanded = _expandedReferences.contains(stepId);
    setState(() {
      if (currentlyExpanded) {
        _expandedReferences.remove(stepId);
      } else {
        // Permanently record peek in session state (cannot be undone by hiding later).
        _session = _session.peekReference(stepId);
        _expandedReferences.add(stepId);
      }
    });
  }

  void _submitCurrentExplanation() {
    if (EduDictationArbiter.isBusy(_controller)) return;
    final stepId = _session.currentCheckpoint.stepId;
    final text = _controller.text;
    _drafts[stepId] = text;
    setState(() {
      _session = _session.submitExplanation(stepId, text);
    });
  }

  void _openReport() {
    if (EduDictationArbiter.isBusy(_controller)) return;
    _drafts[_session.currentCheckpoint.stepId] = _controller.text;
    setState(() => _showingReport = true);
  }

  void _finishSession() {
    if (_completionReported) return;
    _completionReported = true;
    final report = _session.overallReport;
    widget.onCompleted?.call(report);
    final nav = Navigator.maybeOf(context);
    if (nav != null && nav.canPop()) {
      nav.pop(report);
    }
  }

  void _closeSheet() {
    final nav = Navigator.maybeOf(context);
    if (nav != null && nav.canPop()) {
      nav.pop(_session.evaluatedCount > 0 ? _session.overallReport : null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final borderRadius = widget.isSideDrawer
        ? const BorderRadius.horizontal(left: Radius.circular(AppShape.lg))
        : const BorderRadius.vertical(top: Radius.circular(AppShape.xl));

    return Material(
      color: palette.canvas,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: palette.hairline, width: 0.75),
      ),
      child: SafeArea(
        top: widget.isSideDrawer,
        bottom: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 420;
            final horizontalPad = compact ? AppSpace.md : AppSpace.xl;
            final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.isSideDrawer) _buildDragPill(palette),
                _buildEditorialHeader(context, palette, horizontalPad, compact),
                Divider(height: 1, thickness: 0.75, color: palette.hairline),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad,
                      AppSpace.md,
                      horizontalPad,
                      AppSpace.lg + viewInsetsBottom,
                    ),
                    child: _showingReport
                        ? _buildReportBody(context, palette, constraints.maxWidth - horizontalPad * 2)
                        : _buildCheckpointBody(context, palette, constraints.maxWidth - horizontalPad * 2, compact),
                  ),
                ),
                Divider(height: 1, thickness: 0.75, color: palette.hairline),
                _buildFooterBar(context, palette, horizontalPad, compact),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDragPill(EduStudioPalette palette) => Padding(
    padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.xs),
    child: Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: palette.inkDisabled.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(99),
        ),
      ),
    ),
  );

  Widget _buildEditorialHeader(BuildContext context, EduStudioPalette palette, double horizontalPad, bool compact) {
    final textTheme = Theme.of(context).textTheme;
    final cpState = _session.currentState;
    final assisted = cpState.peeked || cpState.hasHint;
    final guardrailFill = assisted ? palette.amberContainer : palette.masteryContainer;
    final guardrailInk = assisted ? palette.onAmberContainer : palette.onMasteryContainer;
    final guardrailIcon = assisted ? AppIcons.warning : AppIcons.verified;
    final guardrailText = switch (cpState) {
      EduFeynmanCheckpointState(peeked: true) => '看过原板书 · 不算独立',
      EduFeynmanCheckpointState(hasBoundaryHint: true) => '看过条件提示 · 不算独立',
      EduFeynmanCheckpointState(hasConceptHint: true) => '看过概念提示 · 不算独立',
      _ => compact ? '合书独立讲' : '合书自讲 · 独立计分',
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPad, AppSpace.sm, horizontalPad, AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.accentContainer,
                  borderRadius: AppShape.radiusSm,
                  border: Border.all(color: palette.accent.withValues(alpha: 0.25)),
                ),
                child: Icon(AppIcons.school, size: 19, color: palette.onAccentContainer),
              ),
              const SizedBox(width: AppSpace.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '费曼讲题',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.xs),
              IconButton(
                tooltip: '关闭费曼讲题',
                onPressed: _closeSheet,
                visualDensity: VisualDensity.compact,
                icon: Icon(AppIcons.close, size: 19, color: palette.inkSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs + 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StudioPill(
                fill: palette.surfaceContainer,
                border: palette.hairline,
                foreground: palette.ink,
                icon: AppIcons.timeline,
                label: '第 ${_session.currentIndex + 1} / ${_session.checkpoints.length} 关',
              ),
              if (_session.subject != null && _session.subject!.trim().isNotEmpty)
                _StudioPill(
                  fill: palette.accentContainer,
                  border: palette.accent.withValues(alpha: 0.24),
                  foreground: palette.onAccentContainer,
                  label: _session.subject!.trim(),
                ),
              _StudioPill(
                fill: guardrailFill,
                border: guardrailInk.withValues(alpha: 0.22),
                foreground: guardrailInk,
                icon: guardrailIcon,
                label: guardrailText,
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm + 2),
          _buildStepperStrip(context, palette),
        ],
      ),
    );
  }

  Widget _buildStepperStrip(BuildContext context, EduStudioPalette palette) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (idx, cp) in _session.checkpoints.indexed) ...[
            if (idx > 0) const SizedBox(width: AppSpace.xs + 2),
            _buildStepChip(context, palette, idx, cp),
          ],
          const SizedBox(width: AppSpace.xs + 2),
          _buildReportChip(context, palette),
        ],
      ),
    );
  }

  Widget _buildStepChip(BuildContext context, EduStudioPalette palette, int index, EduFeynmanCheckpoint cp) {
    final state = _session.stateFor(cp.stepId);
    final selected = !_showingReport && _session.currentIndex == index;
    final Color fill;
    final Color border;
    final Color fg;
    final IconData icon;

    if (state.passedIndependently) {
      fill = selected ? palette.mastery : palette.masteryContainer;
      border = palette.mastery;
      fg = selected ? palette.onMastery : palette.onMasteryContainer;
      icon = AppIcons.success;
    } else if (state.peeked || state.isEvaluated) {
      fill = selected ? palette.amber : palette.amberContainer;
      border = palette.amber;
      fg = selected ? palette.onAmber : palette.onAmberContainer;
      icon = state.peeked ? AppIcons.warning : AppIcons.caution;
    } else if (selected) {
      fill = palette.accent;
      border = palette.accent;
      fg = palette.onAccent;
      icon = AppIcons.inProgress;
    } else {
      fill = palette.card;
      border = palette.hairline;
      fg = palette.inkSecondary;
      icon = AppIcons.pending;
    }

    return Material(
      color: fill,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: selected ? 1.2 : 0.75),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _switchCheckpoint(index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: Text(
                  '${index + 1}. ${cp.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReportChip(BuildContext context, EduStudioPalette palette) {
    final enabled = _session.evaluatedCount > 0;
    final selected = _showingReport;
    final fill = selected ? palette.accent : (enabled ? palette.surfaceContainer : palette.surfaceLow);
    final fg = selected ? palette.onAccent : (enabled ? palette.ink : palette.inkDisabled);

    return Material(
      color: fill,
      shape: AppShape.outlined(
        selected ? palette.accent : palette.hairline,
        radius: AppShape.sm,
        width: selected ? 1.2 : 0.75,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? _openReport : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.chart, size: 13, color: fg),
              const SizedBox(width: 5),
              Text(
                '总评 (${_session.independentPassCount}/${_session.checkpoints.length})',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCheckpointBody(BuildContext context, EduStudioPalette palette, double contentWidth, bool compact) {
    final cp = _session.currentCheckpoint;
    final cpState = _session.currentState;
    final score = cpState.latestScore;
    final refExpanded = _expandedReferences.contains(cp.stepId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSkeletonPromptCard(context, palette, cp, cpState, refExpanded),
        const SizedBox(height: AppSpace.md),
        _buildExplanationComposer(context, palette, compact),
        if (score != null) ...[
          const SizedBox(height: AppSpace.md),
          _buildDiagnosticCard(context, palette, score, contentWidth),
        ],
      ],
    );
  }

  Widget _buildSkeletonPromptCard(
    BuildContext context,
    EduStudioPalette palette,
    EduFeynmanCheckpoint cp,
    EduFeynmanCheckpointState cpState,
    bool refExpanded,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final peekToggleLabel = refExpanded ? '收起原板书（已看）' : (cpState.peeked ? '展开原板书（已看）' : '查看原板书（不算独立）');
    final showPeekWarning = refExpanded || cpState.peeked;
    final refHeaderText = refExpanded
        ? '原板书已展开，这一步不算独立讲透'
        : cpState.peeked
        ? '原板书已收起（已看过，这一步不算独立讲透）'
        : '先合书，用自己的话讲一遍';

    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      padding: const EdgeInsets.all(AppSpace.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StudioPill(
                fill: palette.accentContainer,
                border: palette.accent.withValues(alpha: 0.25),
                foreground: palette.onAccentContainer,
                label: cp.stepKind.label,
              ),
              if (cp.boundaryTraps.isNotEmpty)
                _StudioPill(
                  fill: palette.amberContainer,
                  border: palette.amber.withValues(alpha: 0.28),
                  foreground: palette.onAmberContainer,
                  icon: AppIcons.attention,
                  label: '含 ${cp.boundaryTraps.length} 处边界/前提考点',
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            cp.title,
            style: textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpace.xs + 2),
          Text(cp.promptQuestion, style: textTheme.bodyMedium?.copyWith(color: palette.inkSecondary)),
          const SizedBox(height: AppSpace.md),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: showPeekWarning ? palette.amberContainer.withValues(alpha: 0.42) : palette.codeWellBg,
              borderRadius: AppShape.radiusSm,
              border: Border.all(
                color: showPeekWarning ? palette.amber.withValues(alpha: 0.55) : palette.codeWellBorder,
                width: 0.75,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      refExpanded ? AppIcons.showSecret : (cpState.peeked ? AppIcons.warning : AppIcons.lock),
                      size: 15,
                      color: showPeekWarning ? palette.onAmberContainer : palette.inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        refHeaderText,
                        style: textTheme.labelMedium?.copyWith(
                          color: showPeekWarning ? palette.onAmberContainer : palette.inkSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (refExpanded) ...[
                  const SizedBox(height: AppSpace.sm),
                  SelectableText(
                    cp.hiddenReference.isEmpty ? '（本步无额外板书正文）' : cp.hiddenReference,
                    style: textTheme.bodySmall?.copyWith(color: palette.ink, height: 1.6),
                  ),
                ],
                const SizedBox(height: AppSpace.sm),
                OutlinedButton.icon(
                  key: const Key('feynman_peek_toggle'),
                  onPressed: _togglePeekReference,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.onAmberContainer,
                    backgroundColor: palette.amberContainer.withValues(alpha: refExpanded ? 0.5 : 0.8),
                    side: BorderSide(color: palette.amber.withValues(alpha: 0.55), width: 0.85),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    visualDensity: VisualDensity.compact,
                    shape: AppShape.outlined(palette.amber, radius: AppShape.sm, width: 0.85),
                  ),
                  icon: Icon(refExpanded ? AppIcons.hideSecret : AppIcons.showSecret, size: 15),
                  label: Text(
                    peekToggleLabel,
                    style: textTheme.labelMedium?.copyWith(
                      color: palette.onAmberContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExplanationComposer(BuildContext context, EduStudioPalette palette, bool compact) {
    final textTheme = Theme.of(context).textTheme;
    final charCount = _controller.text.trim().length;

    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      padding: const EdgeInsets.all(AppSpace.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.write, size: 16, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '你的费曼讲解',
                  style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                ),
              ),
              Text('$charCount 字', style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary)),
              const SizedBox(width: 8),
              EduDictationMicButton(
                controller: _controller,
                scopeKey: _session.currentCheckpoint.stepId,
                compact: true,
                iconColor: palette.inkSecondary,
                activeColor: palette.accent,
                surfaceColor: palette.surfaceLow,
                borderColor: palette.hairline,
                onBeforeStart: () {
                  _confirmedDraftBeforeSpeech = _controller.text;
                  _hasProvisionalSpeech = false;
                },
                onTextChanged: (value) {
                  _hasProvisionalSpeech = true;
                  _drafts[_session.currentCheckpoint.stepId] = value;
                  setState(() {});
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.xs + 2,
            runSpacing: AppSpace.xs + 2,
            children: [
              for (final starter in kEduFeynmanStarters)
                ActionChip(
                  avatar: Icon(AppIcons.tip, size: 14, color: palette.accent),
                  label: Text(starter.chipLabel),
                  onPressed: () => _insertStarter(starter.insertText),
                  backgroundColor: palette.surfaceLow,
                  side: BorderSide(color: palette.hairline, width: 0.75),
                  labelStyle: textTheme.labelMedium?.copyWith(color: palette.ink),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm + 2),
          TextField(
            key: const Key('feynman_explanation_input'),
            controller: _controller,
            minLines: compact ? 4 : 5,
            maxLines: 8,
            onChanged: (value) {
              if (EduDictationArbiter.isBusy(_controller)) {
                _confirmedDraftBeforeSpeech = value;
                _hasProvisionalSpeech = false;
              }
              _drafts[_session.currentCheckpoint.stepId] = value;
              setState(() {});
            },
            decoration: InputDecoration(
              hintText: '把 AI 当成零基础同学，用自己的话讲清这一步为什么成立、前提边界是什么…',
              filled: true,
              fillColor: palette.surfaceLow,
              contentPadding: const EdgeInsets.all(AppSpace.md),
              border: OutlineInputBorder(
                borderRadius: AppShape.radiusSm,
                borderSide: BorderSide(color: palette.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: AppShape.radiusSm,
                borderSide: BorderSide(color: palette.hairline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: AppShape.radiusSm,
                borderSide: BorderSide(color: palette.accent, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const Key('feynman_evaluate_button'),
                onPressed: _submitCurrentExplanation,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                ),
                icon: const Icon(AppIcons.askAi, size: 16),
                label: const Text('请 AI 学生验收'),
              ),
              if (_session.currentState.isEvaluated && _session.currentIndex + 1 < _session.checkpoints.length)
                OutlinedButton.icon(
                  key: const Key('feynman_next_checkpoint_inline'),
                  onPressed: () => _switchCheckpoint(_session.currentIndex + 1),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.ink,
                    side: BorderSide(color: palette.outline.withValues(alpha: 0.6)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                  ),
                  icon: const Icon(AppIcons.forward, size: 15),
                  label: const Text('进入下一关'),
                ),
              if (_session.isComplete)
                OutlinedButton.icon(
                  key: const Key('feynman_open_report_inline'),
                  onPressed: _openReport,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.onMasteryContainer,
                    backgroundColor: palette.masteryContainer,
                    side: BorderSide(color: palette.mastery.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                  ),
                  icon: const Icon(AppIcons.chart, size: 15),
                  label: const Text('查看总评报告'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDiagnosticCard(
    BuildContext context,
    EduStudioPalette palette,
    EduFeynmanRubricScore score,
    double contentWidth,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final passed = score.passedIndependently;
    final badgeFill = passed ? palette.masteryContainer : palette.amberContainer;
    final badgeInk = passed ? palette.onMasteryContainer : palette.onAmberContainer;
    final statusLabel = switch (score) {
      EduFeynmanRubricScore(passedIndependently: true) => '独立讲透',
      _ when score.flags.contains(EduFeynmanDiagnosticFlag.peekedReference) => '已看板书 · 非独立',
      _ when score.flags.any((flag) => flag.isHint) => '已用提示，不计独立分',
      _ => '待补强',
    };
    final challengePrompt = score.buildAiStudentChallengePrompt(boardTitle: _session.title);

    return Container(
      key: const Key('feynman_diagnostic_card'),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(
          color: passed ? palette.mastery.withValues(alpha: 0.55) : palette.amber.withValues(alpha: 0.55),
          width: 1.0,
        ),
      ),
      padding: const EdgeInsets.all(AppSpace.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.chart, size: 16, color: palette.accent),
                  const SizedBox(width: 6),
                  Text(
                    '3 维费曼诊断雷达',
                    style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              _StudioPill(
                fill: badgeFill,
                border: badgeInk.withValues(alpha: 0.25),
                foreground: badgeInk,
                icon: passed ? AppIcons.success : AppIcons.warning,
                label: '${score.weightedScore} 分，$statusLabel',
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _ThreePillarRadarSection(
            intuition: score.intuitionClarity,
            boundary: score.boundaryRigor,
            noHandWaving: score.noHandWaving,
            palette: palette,
            showMiniRadar: contentWidth >= 430,
          ),
          if (score.flags.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            Wrap(
              spacing: AppSpace.xs + 2,
              runSpacing: AppSpace.xs + 2,
              children: [for (final flag in score.flags) _DiagnosticWarningPill(flag: flag, palette: palette)],
            ),
          ],
          if (score.feedbackBullets.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            for (final bullet in score.feedbackBullets) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.xs + 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        passed ? AppIcons.completed : AppIcons.tip,
                        size: 14,
                        color: passed ? palette.mastery : palette.amber,
                      ),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: Text(
                        bullet,
                        style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
          const SizedBox(height: AppSpace.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpace.sm + 4),
            decoration: BoxDecoration(
              color: palette.surfaceLow,
              borderRadius: AppShape.radiusSm,
              border: Border.all(color: palette.hairline, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AI 学生定向追问草稿',
                  style: textTheme.labelMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  challengePrompt,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                ),
                if (widget.onSendToAiStudent != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  OutlinedButton.icon(
                    key: const Key('feynman_send_step_prompt'),
                    onPressed: () => widget.onSendToAiStudent?.call(challengePrompt),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.accent,
                      side: BorderSide(color: palette.accent.withValues(alpha: 0.5)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                    ),
                    icon: const Icon(AppIcons.send, size: 14),
                    label: const Text('把本步追问发给 AI 学生'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReportBody(BuildContext context, EduStudioPalette palette, double contentWidth) {
    final report = _session.overallReport;
    final textTheme = Theme.of(context).textTheme;
    final prompt = report.buildAiStudentChallengePrompt();
    final isMaster = report.allPassedIndependently;
    final bannerFill = isMaster ? palette.masteryContainer : palette.accentContainer;
    final bannerInk = isMaster ? palette.onMasteryContainer : palette.onAccentContainer;

    return Column(
      key: const Key('feynman_final_report'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(AppSpace.md + 2),
          decoration: BoxDecoration(
            color: bannerFill,
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: bannerInk.withValues(alpha: 0.25), width: 0.85),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(isMaster ? AppIcons.verified : AppIcons.school, size: 20, color: bannerInk),
                  Text(
                    '讲题总评  ${report.masteryTier.label}',
                    style: textTheme.titleMedium?.copyWith(color: bannerInk, fontWeight: FontWeight.w700),
                  ),
                  _StudioPill(
                    fill: palette.card.withValues(alpha: 0.85),
                    border: bannerInk.withValues(alpha: 0.25),
                    foreground: palette.ink,
                    label: '${report.overallWeightedScore} 分',
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.sm),
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.xs,
                children: [
                  _StudioPill(
                    fill: palette.card.withValues(alpha: 0.72),
                    border: palette.hairline,
                    foreground: palette.ink,
                    icon: AppIcons.success,
                    label: '独立讲透 ${report.independentPassCount}/${report.totalCheckpoints}',
                  ),
                  _StudioPill(
                    fill: report.peekedCount > 0 ? palette.amberContainer : palette.card.withValues(alpha: 0.72),
                    border: report.peekedCount > 0 ? palette.amber : palette.hairline,
                    foreground: report.peekedCount > 0 ? palette.onAmberContainer : palette.inkSecondary,
                    icon: report.peekedCount > 0 ? AppIcons.warning : AppIcons.lock,
                    label: '看过板书 ${report.peekedCount} 关',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Container(
          padding: const EdgeInsets.all(AppSpace.md + 2),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: palette.hairline, width: 0.75),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '全程 3 维费曼诊断均值',
                style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpace.md),
              _ThreePillarRadarSection(
                intuition: report.averageIntuitionClarity,
                boundary: report.averageBoundaryRigor,
                noHandWaving: report.averageNoHandWaving,
                palette: palette,
                showMiniRadar: contentWidth >= 430,
              ),
              if (report.recurringFlags.isNotEmpty) ...[
                const SizedBox(height: AppSpace.md),
                Wrap(
                  spacing: AppSpace.xs + 2,
                  runSpacing: AppSpace.xs + 2,
                  children: [
                    for (final flag in report.recurringFlags) _DiagnosticWarningPill(flag: flag, palette: palette),
                  ],
                ),
              ],
              const SizedBox(height: AppSpace.md),
              for (final bullet in report.summaryBullets)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.xs + 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Icon(AppIcons.tip, size: 14, color: palette.accent),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(bullet, style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Container(
          padding: const EdgeInsets.all(AppSpace.md + 2),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: palette.hairline, width: 0.75),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '各关讲透情况（点击可回炉重写）',
                style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpace.sm),
              for (final (idx, cp) in _session.checkpoints.indexed) ...[
                _buildReportCheckpointRow(context, palette, idx, cp),
                if (idx + 1 < _session.checkpoints.length)
                  Divider(height: AppSpace.sm + 4, thickness: 0.5, color: palette.hairline),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Container(
          padding: const EdgeInsets.all(AppSpace.md + 2),
          decoration: BoxDecoration(
            color: palette.surfaceLow,
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: palette.hairline, width: 0.75),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(AppIcons.askAi, size: 16, color: palette.accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '发给 AI 学生的定向追问',
                      style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.sm),
              SelectableText(prompt, style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.55)),
              const SizedBox(height: AppSpace.md),
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  if (widget.onSendToAiStudent != null)
                    FilledButton.icon(
                      key: const Key('feynman_send_report_prompt'),
                      onPressed: () => widget.onSendToAiStudent?.call(prompt),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.onAccent,
                        shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                      ),
                      icon: const Icon(AppIcons.send, size: 15),
                      label: const Text('发给 AI 学生深度追问'),
                    ),
                  OutlinedButton.icon(
                    key: const Key('feynman_complete_button'),
                    onPressed: _finishSession,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.ink,
                      side: BorderSide(color: palette.outline.withValues(alpha: 0.6)),
                      shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
                    ),
                    icon: const Icon(AppIcons.done, size: 15),
                    label: const Text('完成并记录本次讲题'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReportCheckpointRow(BuildContext context, EduStudioPalette palette, int index, EduFeynmanCheckpoint cp) {
    final st = _session.stateFor(cp.stepId);
    final score = st.latestScore;
    final passed = st.passedIndependently;
    final fg = passed ? palette.mastery : (st.isEvaluated ? palette.amber : palette.inkTertiary);

    return InkWell(
      onTap: () => _switchCheckpoint(index),
      borderRadius: AppShape.radiusSm,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(
              passed ? AppIcons.success : (st.isEvaluated ? AppIcons.warning : AppIcons.pending),
              size: 16,
              color: fg,
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                '${index + 1}. ${cp.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.ink),
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Text(
              score == null ? '未作答' : '${score.weightedScore} 分',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterBar(BuildContext context, EduStudioPalette palette, double horizontalPad, bool compact) {
    final hasPrev = !_showingReport && _session.currentIndex > 0;
    final hasNext = !_showingReport && _session.currentIndex + 1 < _session.checkpoints.length;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: AppSpace.sm + 2),
      child: Row(
        children: [
          if (_showingReport)
            TextButton.icon(
              onPressed: () => setState(() => _showingReport = false),
              icon: const Icon(AppIcons.back, size: 15),
              label: const Text('返回关卡'),
            )
          else
            TextButton.icon(
              onPressed: hasPrev ? () => _switchCheckpoint(_session.currentIndex - 1) : null,
              icon: const Icon(AppIcons.back, size: 15),
              label: Text(compact ? '上一关' : '上一关'),
            ),
          const Spacer(),
          if (!_showingReport && hasNext)
            TextButton.icon(
              onPressed: () => _switchCheckpoint(_session.currentIndex + 1),
              icon: const Icon(AppIcons.forward, size: 15),
              label: const Text('下一关'),
            )
          else if (!_showingReport && _session.evaluatedCount > 0)
            FilledButton.tonalIcon(
              key: const Key('feynman_footer_report_button'),
              onPressed: _openReport,
              icon: const Icon(AppIcons.chart, size: 15),
              label: const Text('总评报告'),
            )
          else if (_showingReport)
            FilledButton.icon(
              onPressed: _finishSession,
              style: FilledButton.styleFrom(
                backgroundColor: palette.mastery,
                foregroundColor: palette.onMastery,
                shape: RoundedRectangleBorder(borderRadius: AppShape.radiusSm),
              ),
              icon: const Icon(AppIcons.done, size: 15),
              label: const Text('完成'),
            ),
        ],
      ),
    );
  }
}

/// 3-pillar mastery radar bars with an optional compact triangular radar glyph
/// on wider viewports.
class _ThreePillarRadarSection extends StatelessWidget {
  const _ThreePillarRadarSection({
    required this.intuition,
    required this.boundary,
    required this.noHandWaving,
    required this.palette,
    required this.showMiniRadar,
  });

  final int intuition;
  final int boundary;
  final int noHandWaving;
  final EduStudioPalette palette;
  final bool showMiniRadar;

  @override
  Widget build(BuildContext context) {
    final bars = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PillarBarRow(label: '核心直觉', score: intuition, palette: palette),
        const SizedBox(height: AppSpace.sm),
        _PillarBarRow(label: '边界严谨', score: boundary, palette: palette),
        const SizedBox(height: AppSpace.sm),
        _PillarBarRow(label: '零套话', score: noHandWaving, palette: palette),
      ],
    );

    if (!showMiniRadar) return bars;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: bars),
        const SizedBox(width: AppSpace.lg),
        SizedBox(
          width: 96,
          height: 88,
          child: CustomPaint(
            painter: _TriRadarPainter(
              intuition: intuition / 100.0,
              boundary: boundary / 100.0,
              noHandWaving: noHandWaving / 100.0,
              gridColor: palette.hairline,
              fillColor: palette.accent.withValues(alpha: 0.24),
              strokeColor: palette.accent,
            ),
          ),
        ),
      ],
    );
  }
}

class _PillarBarRow extends StatelessWidget {
  const _PillarBarRow({required this.label, required this.score, required this.palette});

  final String label;
  final int score;
  final EduStudioPalette palette;

  Color get _barColor {
    if (score >= 80) return palette.mastery;
    if (score >= 55) return palette.amber;
    return palette.teacherRed;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '$score / 100',
              style: textTheme.labelMedium?.copyWith(color: _barColor, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: (score / 100.0).clamp(0.0, 1.0),
            minHeight: 7,
            backgroundColor: palette.surfaceContainer,
            valueColor: AlwaysStoppedAnimation<Color>(_barColor),
          ),
        ),
      ],
    );
  }
}

class _TriRadarPainter extends CustomPainter {
  const _TriRadarPainter({
    required this.intuition,
    required this.boundary,
    required this.noHandWaving,
    required this.gridColor,
    required this.fillColor,
    required this.strokeColor,
  });

  final double intuition;
  final double boundary;
  final double noHandWaving;
  final Color gridColor;
  final Color fillColor;
  final Color strokeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.56);
    final radius = math.min(size.width, size.height) * 0.44;
    const angles = [-math.pi / 2, math.pi / 6, 5 * math.pi / 6];

    Offset pointAt(int axis, double ratio) => Offset(
      center.dx + radius * ratio * math.cos(angles[axis]),
      center.dy + radius * ratio * math.sin(angles[axis]),
    );

    final gridPaint = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final ring in [0.5, 1.0]) {
      final path = Path()
        ..moveTo(pointAt(0, ring).dx, pointAt(0, ring).dy)
        ..lineTo(pointAt(1, ring).dx, pointAt(1, ring).dy)
        ..lineTo(pointAt(2, ring).dx, pointAt(2, ring).dy)
        ..close();
      canvas.drawPath(path, gridPaint);
    }

    for (var i = 0; i < 3; i++) {
      canvas.drawLine(center, pointAt(i, 1.0), gridPaint);
    }

    final vals = [intuition.clamp(0.08, 1.0), boundary.clamp(0.08, 1.0), noHandWaving.clamp(0.08, 1.0)];
    final dataPath = Path()
      ..moveTo(pointAt(0, vals[0]).dx, pointAt(0, vals[0]).dy)
      ..lineTo(pointAt(1, vals[1]).dx, pointAt(1, vals[1]).dy)
      ..lineTo(pointAt(2, vals[2]).dx, pointAt(2, vals[2]).dy)
      ..close();

    canvas.drawPath(dataPath, Paint()..color = fillColor);
    canvas.drawPath(
      dataPath,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(_TriRadarPainter oldDelegate) =>
      intuition != oldDelegate.intuition ||
      boundary != oldDelegate.boundary ||
      noHandWaving != oldDelegate.noHandWaving ||
      strokeColor != oldDelegate.strokeColor;
}

class _DiagnosticWarningPill extends StatelessWidget {
  const _DiagnosticWarningPill({required this.flag, required this.palette});

  final EduFeynmanDiagnosticFlag flag;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final isRed = flag == EduFeynmanDiagnosticFlag.peekedReference;
    final fill = isRed ? palette.teacherRedContainer : palette.amberContainer;
    final fg = isRed ? palette.onTeacherRedContainer : palette.onAmberContainer;
    final border = isRed ? palette.teacherRed.withValues(alpha: 0.45) : palette.amber.withValues(alpha: 0.48);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: AppShape.radiusSm,
        border: Border.all(color: border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isRed ? AppIcons.caution : AppIcons.warning, size: 13, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              flag.label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _StudioPill extends StatelessWidget {
  const _StudioPill({
    required this.fill,
    required this.border,
    required this.foreground,
    required this.label,
    this.icon,
  });

  final Color fill;
  final Color border;
  final Color foreground;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: AppShape.radiusSm,
        border: Border.all(color: border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12.5, color: foreground), const SizedBox(width: 5)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: foreground, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
