// Non-intrusive exam sprint time-box bar for DSH-EDU.
// Designed for calm focus under exam pressure:
// - Quiet tabular countdown + "第 3 / 8 题" + remaining minutes (zero red-flashing anxiety).
// - Immediate one-tap 暂停/继续, 稍后再看, and 下一题 → (or 看复习单 on the final question)
//   with ZERO confirmation dialogs, matching the finals exam sprint UX spec.
// - Responsive across 390px phones and tablet/desktop widths with zero RenderFlex overflow.

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../feel/feel.dart';
import '../board/edu_board_hero_tile.dart';
import '../theme/app_icons.dart';

/// Immutable snapshot of an active exam-sprint time-box session.
@immutable
class EduSprintSessionState {
  const EduSprintSessionState({
    required this.subject,
    required this.totalMinutes,
    required this.remainingSeconds,
    required this.currentIndex,
    required this.totalQuestions,
    this.independentPassed = 0,
    this.assistedCount = 0,
    this.paused = false,
    this.nextQuestionPreview,
  });

  final String subject;
  final int totalMinutes;
  final int remainingSeconds;

  /// 0-based index of the current question (`0` displays as `第 1 / N 题`).
  final int currentIndex;
  final int totalQuestions;
  final int independentPassed;
  final int assistedCount;
  final bool paused;
  final String? nextQuestionPreview;

  /// 1-based display index clamped to `[1, totalQuestions]` (or `0` when empty).
  int get displayIndex => totalQuestions <= 0 ? 0 : (currentIndex + 1).clamp(1, totalQuestions);

  bool get isLastQuestion => totalQuestions > 0 && displayIndex >= totalQuestions;

  int get clampedRemainingSeconds => remainingSeconds < 0 ? 0 : remainingSeconds;

  /// Remaining whole minutes rounded up while seconds remain (`0` when time is up).
  int get remainingMinutes => clampedRemainingSeconds <= 0 ? 0 : (clampedRemainingSeconds + 59) ~/ 60;

  /// Smooth remaining-time fraction in `[0.0, 1.0]`.
  double get remainingFraction {
    final totalSec = totalMinutes * 60;
    if (totalSec <= 0) return 0.0;
    return (clampedRemainingSeconds / totalSec).clamp(0.0, 1.0);
  }

  /// Tabular `MM:SS` (or `H:MM:SS` when >= 1 hour).
  String get formattedClock {
    final total = clampedRemainingSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  EduSprintSessionState copyWith({
    String? subject,
    int? totalMinutes,
    int? remainingSeconds,
    int? currentIndex,
    int? totalQuestions,
    int? independentPassed,
    int? assistedCount,
    bool? paused,
    String? nextQuestionPreview,
    bool clearNextQuestionPreview = false,
  }) => EduSprintSessionState(
    subject: subject ?? this.subject,
    totalMinutes: totalMinutes ?? this.totalMinutes,
    remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    currentIndex: currentIndex ?? this.currentIndex,
    totalQuestions: totalQuestions ?? this.totalQuestions,
    independentPassed: independentPassed ?? this.independentPassed,
    assistedCount: assistedCount ?? this.assistedCount,
    paused: paused ?? this.paused,
    nextQuestionPreview: clearNextQuestionPreview ? null : (nextQuestionPreview ?? this.nextQuestionPreview),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSprintSessionState &&
          other.subject == subject &&
          other.totalMinutes == totalMinutes &&
          other.remainingSeconds == remainingSeconds &&
          other.currentIndex == currentIndex &&
          other.totalQuestions == totalQuestions &&
          other.independentPassed == independentPassed &&
          other.assistedCount == assistedCount &&
          other.paused == paused &&
          other.nextQuestionPreview == nextQuestionPreview;

  @override
  int get hashCode => Object.hash(
    subject,
    totalMinutes,
    remainingSeconds,
    currentIndex,
    totalQuestions,
    independentPassed,
    assistedCount,
    paused,
    nextQuestionPreview,
  );
}

/// Compact, calm floating time-box control bar for exam sprint mode.
///
/// Supports both phone (390px) and tablet/desktop widths without overflow,
/// adapts cleanly to any [EduBoardSurface] (or ambient app brightness when null),
/// and performs immediate one-tap pause, defer, and next-question actions with
/// zero confirmation dialogs.
class EduSprintBar extends StatelessWidget {
  const EduSprintBar({
    super.key,
    required this.state,
    this.onTogglePause,
    this.onDefer,
    this.onNext,
    this.onViewSummary,
    this.onCancel,
    this.timerOnly = false,
    this.surface,
    this.nextLabel,
  });

  final EduSprintSessionState state;

  /// One-tap pause / resume toggle.
  final VoidCallback? onTogglePause;

  /// One-tap 「稍后再看」 — immediately moves on while keeping the current question for review.
  final VoidCallback? onDefer;

  /// One-tap 「下一题 →」 — immediately advances with zero confirmation dialog.
  final VoidCallback? onNext;

  /// Optional handler invoked on the final question（「看复习单」）; falls back to [onNext].
  final VoidCallback? onViewSummary;

  /// Optional one-tap cancel/exit handler to stop and dismiss the countdown immediately.
  final VoidCallback? onCancel;

  /// Optional board surface for palette harmonization; null follows app brightness.
  final EduBoardSurface? surface;

  /// Optional override for the primary advance button label.
  final String? nextLabel;
  final bool timerOnly;

  @override
  Widget build(BuildContext context) {
    final palette = EduBoardTilePalette.forContext(context, surface);
    final theme = Theme.of(context);
    final effectiveNext = state.isLastQuestion ? (onViewSummary ?? onNext) : onNext;
    final effectiveNextLabel = nextLabel ?? (state.isLastQuestion ? '看复习单' : '下一题 →');

    return Semantics(
      container: true,
      label:
          '${state.subject} 冲刺时间盒，第 ${state.displayIndex} 题，共 ${state.totalQuestions} 题，剩余 ${state.remainingMinutes} 分钟',
      child: Container(
        decoration: BoxDecoration(
          color: palette.boardBg.withValues(alpha: palette.isDark ? 0.96 : 0.97),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: palette.frameBorder, width: 1.05),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.28 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Calm 2.5px hairline time indicator (quiet accent tone — never anxious red).
            SizedBox(
              height: 2.5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: palette.pillBorder.withValues(alpha: 0.45)),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: state.remainingFraction,
                    child: ColoredBox(color: state.paused ? palette.inkMuted : palette.accent.withValues(alpha: 0.72)),
                  ),
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                if (timerOnly) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: _QuietTimerReadout(state: state, palette: palette, compact: true),
                            ),
                          ),
                        ),
                        if (onCancel != null) ...[
                          const SizedBox(width: 6),
                          _buildCancelButton(palette, compact: true),
                        ],
                      ],
                    ),
                  );
                }
                final wide = constraints.maxWidth >= (onCancel != null ? 780 : 720) * textScale;
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 12, vertical: wide ? 10 : 9),
                  child: wide
                      ? _buildWideLayout(theme, palette, effectiveNext, effectiveNextLabel)
                      : _buildCompactLayout(
                          theme,
                          palette,
                          effectiveNext,
                          effectiveNextLabel,
                          constraints.maxWidth,
                          textScale,
                        ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideLayout(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? effectiveNext,
    String effectiveNextLabel,
  ) {
    final preview = state.nextQuestionPreview?.trim();
    final hasPreview = preview != null && preview.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: _SubjectChip(subject: state.subject, palette: palette),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '第 ${state.displayIndex} / ${state.totalQuestions} 题',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: palette.inkPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (state.independentPassed > 0 || state.assistedCount > 0) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: _MasteryTally(
                        independentPassed: state.independentPassed,
                        assistedCount: state.assistedCount,
                        palette: palette,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            _QuietTimerReadout(state: state, palette: palette),
            const SizedBox(width: 12),
            _buildPauseButton(theme, palette, compact: false),
            const SizedBox(width: 6),
            _buildDeferButton(theme, palette, compact: false),
            const SizedBox(width: 8),
            _buildNextButton(theme, palette, effectiveNext, effectiveNextLabel, compact: false),
            if (onCancel != null) ...[
              const SizedBox(width: 6),
              _buildCancelButton(palette, compact: false),
            ],
          ],
        ),
        if (hasPreview) ...[const SizedBox(height: 6), _NextPreviewLine(preview: preview, palette: palette)],
      ],
    );
  }

  Widget _buildCompactLayout(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? effectiveNext,
    String effectiveNextLabel,
    double maxWidth,
    double textScale,
  ) {
    final preview = state.nextQuestionPreview?.trim();
    final hasPreview = preview != null && preview.isNotEmpty;
    final hasTally = state.independentPassed > 0 || state.assistedCount > 0;
    final ultraNarrow = maxWidth < 360 * textScale;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: _SubjectChip(subject: state.subject, palette: palette),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      '第 ${state.displayIndex} / ${state.totalQuestions} 题',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.inkPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!ultraNarrow) ...[
              const SizedBox(width: 8),
              _QuietTimerReadout(state: state, palette: palette, compact: true),
            ],
            if (onCancel != null) ...[
              const SizedBox(width: 4),
              _buildCancelButton(palette, compact: true),
            ],
          ],
        ),
        if (ultraNarrow) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _QuietTimerReadout(state: state, palette: palette, compact: true),
              if (hasTally)
                _MasteryTally(
                  independentPassed: state.independentPassed,
                  assistedCount: state.assistedCount,
                  palette: palette,
                ),
            ],
          ),
        ],
        if (hasPreview || (!ultraNarrow && hasTally)) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (hasPreview)
                Expanded(
                  child: _NextPreviewLine(preview: preview, palette: palette),
                )
              else
                const Spacer(),
              if (!ultraNarrow && hasTally) ...[
                if (hasPreview) const SizedBox(width: 8),
                _MasteryTally(
                  independentPassed: state.independentPassed,
                  assistedCount: state.assistedCount,
                  palette: palette,
                ),
              ],
            ],
          ),
        ],
        const SizedBox(height: 8),
        if (ultraNarrow)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildPauseButton(theme, palette, compact: true),
              _buildDeferButton(theme, palette, compact: true),
              _buildNextButton(theme, palette, effectiveNext, effectiveNextLabel, compact: true),
            ],
          )
        else
          Row(
            children: [
              _buildPauseButton(theme, palette, compact: true),
              const SizedBox(width: 6),
              _buildDeferButton(theme, palette, compact: true),
              const Spacer(),
              _buildNextButton(theme, palette, effectiveNext, effectiveNextLabel, compact: true),
            ],
          ),
      ],
    );
  }

  Widget _buildPauseButton(ThemeData theme, EduBoardTilePalette palette, {required bool compact}) =>
      OutlinedButton.icon(
        key: const ValueKey('edu-sprint-bar-pause'),
        onPressed: onTogglePause == null
            ? null
            : () {
                Feel.tick();
                onTogglePause!();
              },
        style: OutlinedButton.styleFrom(
          backgroundColor: state.paused ? palette.accentSoft : palette.secondaryBtnBg,
          foregroundColor: state.paused ? palette.onAccentSoft : palette.inkPrimary,
          side: BorderSide(color: state.paused ? palette.accent.withValues(alpha: 0.6) : palette.secondaryBtnBorder),
          minimumSize: Size(0, compact ? 34 : 36),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 12.5),
        ),
        icon: Icon(state.paused ? AppIcons.play : AppIcons.pause, size: 14),
        label: Text(state.paused ? '继续' : '暂停'),
      );

  Widget _buildDeferButton(ThemeData theme, EduBoardTilePalette palette, {required bool compact}) =>
      OutlinedButton.icon(
        key: const ValueKey('edu-sprint-bar-defer'),
        onPressed: onDefer == null
            ? null
            : () {
                Feel.tick();
                onDefer!();
              },
        style: OutlinedButton.styleFrom(
          backgroundColor: palette.secondaryBtnBg,
          foregroundColor: palette.inkSecondary,
          side: BorderSide(color: palette.secondaryBtnBorder),
          minimumSize: Size(0, compact ? 34 : 36),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 12.5),
        ),
        icon: const Icon(AppIcons.bookmark, size: 13.5),
        label: const Text('稍后再看'),
      );

  Widget _buildNextButton(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? handler,
    String label, {
    required bool compact,
  }) => FilledButton(
    key: const ValueKey('edu-sprint-bar-next'),
    onPressed: handler == null
        ? null
        : () {
            Feel.tick();
            handler();
          },
    style: FilledButton.styleFrom(
      backgroundColor: palette.accent,
      foregroundColor: palette.onAccent,
      disabledBackgroundColor: palette.pillBg,
      disabledForegroundColor: palette.inkMuted,
      minimumSize: Size(0, compact ? 34 : 36),
      padding: EdgeInsets.symmetric(horizontal: compact ? 13 : 15, vertical: 6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 13),
    ),
    child: Text(label),
  );

  Widget _buildCancelButton(EduBoardTilePalette palette, {required bool compact}) {
    void cancel() {
      Feel.tick();
      onCancel!();
    }

    final size = compact ? 36.0 : 38.0;
    return Tooltip(
      message: '取消倒计时',
      excludeFromSemantics: true,
      child: MergeSemantics(
        child: Semantics(
          button: true,
          enabled: true,
          label: '取消倒计时',
          child: Material(
            color: Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('edu-sprint-bar-cancel'),
              onTap: cancel,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(AppIcons.close, size: compact ? 15 : 16, color: palette.inkMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubjectChip extends StatelessWidget {
  const _SubjectChip({required this.subject, required this.palette});

  final String subject;
  final EduBoardTilePalette palette;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: palette.pillBg,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: palette.pillBorder),
    ),
    child: Text(
      subject,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w600),
    ),
  );
}

class _QuietTimerReadout extends StatelessWidget {
  const _QuietTimerReadout({required this.state, required this.palette, this.compact = false});

  final EduSprintSessionState state;
  final EduBoardTilePalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final timeUp = state.clampedRemainingSeconds <= 0;
    final statusSuffix = state.paused
        ? '已暂停'
        : timeUp
        ? '到点可收尾'
        : '剩余 ${state.remainingMinutes} 分钟';

    return Container(
      key: const ValueKey('edu-sprint-bar-timer'),
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.stageBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.pillBorder),
      ),
      child: Tooltip(
        message: statusSuffix,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              state.paused ? AppIcons.paused : AppIcons.commandTimeout,
              size: 13.5,
              color: state.paused ? palette.inkMuted : palette.inkSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              state.formattedClock,
              style: theme.textTheme.labelMedium?.copyWith(
                color: state.paused ? palette.inkMuted : palette.inkPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (!compact) const SizedBox(width: 5),
            if (!compact)
              Text(
                '· $statusSuffix',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkMuted,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MasteryTally extends StatelessWidget {
  const _MasteryTally({required this.independentPassed, required this.assistedCount, required this.palette});

  final int independentPassed;
  final int assistedCount;
  final EduBoardTilePalette palette;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      if (independentPassed > 0) '✓ $independentPassed 独立',
      if (assistedCount > 0) '$assistedCount 辅助',
    ];
    return Text(
      parts.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: palette.inkMuted,
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _NextPreviewLine extends StatelessWidget {
  const _NextPreviewLine({required this.preview, required this.palette});

  final String preview;
  final EduBoardTilePalette palette;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(AppIcons.forward, size: 12, color: palette.inkMuted),
      const SizedBox(width: 5),
      Expanded(
        child: Text(
          '下一题预告：$preview',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: palette.inkMuted),
        ),
      ),
    ],
  );
}
