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

  /// True for multi-day / week review cycles (`>= 1 天`) where showing an anxious
  /// marathon stopwatch (`168:00:00`) would be misleading.
  bool get isCyclePlan => totalMinutes >= 24 * 60;

  /// Smooth remaining-time fraction in `[0.0, 1.0]`.
  double get remainingFraction {
    final totalSec = totalMinutes * 60;
    if (totalSec <= 0) return 0.0;
    return (clampedRemainingSeconds / totalSec).clamp(0.0, 1.0);
  }

  /// Tabular `MM:SS` (or `H:MM:SS` when >= 1 hour and < 1 day).
  String get formattedClock {
    final total = clampedRemainingSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  /// Human-readable remaining duration scaled naturally across 分钟 / 小时 / 天 / 周.
  String get formattedRemainingSpan {
    final mins = remainingMinutes;
    if (mins <= 0) return '0 分钟';
    if (mins >= 10080 && mins % 10080 == 0) {
      return '${mins ~/ 10080} 周';
    }
    if (mins >= 1440) {
      final days = mins ~/ 1440;
      final remHours = (mins % 1440) ~/ 60;
      final remMins = mins % 60;
      return [
        '$days 天',
        if (remHours > 0) '$remHours 小时',
        if (remMins > 0) '$remMins 分钟',
      ].join(' ');
    }
    if (mins >= 60) {
      final hours = mins ~/ 60;
      final remMins = mins % 60;
      return remMins > 0 ? '$hours 小时 $remMins 分钟' : '$hours 小时';
    }
    return '$mins 分钟';
  }

  /// Concise Chinese remaining description (`剩余 24 分钟`, `剩余 2 小时`, `剩余 1 周`).
  String get remainingDescription => clampedRemainingSeconds <= 0 ? '已到计划时长' : '剩余 $formattedRemainingSpan';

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

  /// Ends the sprint and opens its summary, either early or on the last question.
  final VoidCallback? onViewSummary;

  /// Optional board surface for palette harmonization; null follows app brightness.
  final EduBoardSurface? surface;

  /// Optional override for the primary advance button label.
  final String? nextLabel;

  @override
  Widget build(BuildContext context) {
    final palette = EduBoardTilePalette.forContext(context, surface);
    final theme = Theme.of(context);
    final effectiveNext = state.isLastQuestion ? (onViewSummary ?? onNext) : onNext;
    final effectiveNextLabel = nextLabel ?? (state.isLastQuestion ? '看复习单' : '下一题 →');

    return Semantics(
      container: true,
      label: '${state.subject} 考前复习，第 ${state.displayIndex} 题，共 ${state.totalQuestions} 题，${state.remainingDescription}',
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
                    child: ColoredBox(
                      color: state.paused ? palette.inkMuted : palette.accent.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                // A cycle can show days, hours and minutes alongside pause state.
                final wide = !state.isCyclePlan && constraints.maxWidth >= 600 * textScale;
                final showTimerSuffix = constraints.maxWidth >= 760 * textScale;
                final showInlineTally = constraints.maxWidth >= 780 * textScale;
                final tightWide = wide && constraints.maxWidth < 740 * textScale;
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: wide ? (tightWide ? 12 : 14) : 12,
                    vertical: wide ? 9 : 9,
                  ),
                  child: wide
                      ? _buildWideLayout(
                          theme,
                          palette,
                          effectiveNext,
                          effectiveNextLabel,
                          showTimerSuffix: showTimerSuffix,
                          showInlineTally: showInlineTally,
                          tight: tightWide,
                        )
                      : _buildCompactLayout(
                          theme,
                          palette,
                          effectiveNext,
                          effectiveNextLabel,
                          constraints.maxWidth,
                          textScale,
                          showTimerSuffix: showTimerSuffix,
                        ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  bool get _showEarlySummaryButton => onViewSummary != null && !state.isLastQuestion;

  Widget _buildWideLayout(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? effectiveNext,
    String effectiveNextLabel, {
    required bool showTimerSuffix,
    required bool showInlineTally,
    required bool tight,
  }) {
    final preview = state.nextQuestionPreview?.trim();
    final hasPreview = preview != null && preview.isNotEmpty;
    final hasTally = state.independentPassed > 0 || state.assistedCount > 0;
    final showSecondaryTally = hasTally && !showInlineTally;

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
                  SizedBox(width: tight ? 6 : 8),
                  Text(
                    '第 ${state.displayIndex} / ${state.totalQuestions} 题',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: palette.inkPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (hasTally && showInlineTally) ...[
                    const SizedBox(width: 10),
                    _MasteryTally(
                      independentPassed: state.independentPassed,
                      assistedCount: state.assistedCount,
                      palette: palette,
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: tight ? 8 : 10),
            _QuietTimerReadout(
              state: state,
              palette: palette,
              compact: tight,
              showRemainingMinutesSuffix: showTimerSuffix,
            ),
            SizedBox(width: tight ? 8 : 12),
            _buildPauseButton(theme, palette, compact: tight),
            const SizedBox(width: 6),
            _buildDeferButton(theme, palette, compact: tight),
            if (_showEarlySummaryButton) ...[
              const SizedBox(width: 6),
              _buildSummaryButton(theme, palette, compact: tight),
            ],
            SizedBox(width: tight ? 6 : 8),
            _buildNextButton(theme, palette, effectiveNext, effectiveNextLabel, compact: tight),
          ],
        ),
        if (hasPreview || showSecondaryTally) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (hasPreview)
                Expanded(child: _NextPreviewLine(preview: preview, palette: palette))
              else
                const Spacer(),
              if (showSecondaryTally) ...[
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
      ],
    );
  }

  Widget _buildCompactLayout(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? effectiveNext,
    String effectiveNextLabel,
    double maxWidth,
    double textScale, {
    required bool showTimerSuffix,
  }) {
    final preview = state.nextQuestionPreview?.trim();
    final hasPreview = preview != null && preview.isNotEmpty;
    final hasTally = state.independentPassed > 0 || state.assistedCount > 0;
    final wrapThreshold = _showEarlySummaryButton ? 440.0 : 330.0;
    final ultraNarrow = maxWidth < wrapThreshold * textScale;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _SubjectChip(subject: state.subject, palette: palette)),
                const SizedBox(width: 7),
                Text(
                  '第 ${state.displayIndex} / ${state.totalQuestions} 题',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.inkPrimary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            _QuietTimerReadout(
              state: state,
              palette: palette,
              compact: true,
              showRemainingMinutesSuffix: showTimerSuffix,
            ),
          ],
        ),
        if (hasPreview || hasTally) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              if (hasPreview)
                Expanded(child: _NextPreviewLine(preview: preview, palette: palette))
              else
                const Spacer(),
              if (hasTally) ...[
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
              if (_showEarlySummaryButton) _buildSummaryButton(theme, palette, compact: true),
              _buildNextButton(theme, palette, effectiveNext, effectiveNextLabel, compact: true),
            ],
          )
        else
          Row(
            children: [
              _buildPauseButton(theme, palette, compact: true),
              const SizedBox(width: 6),
              _buildDeferButton(theme, palette, compact: true),
              if (_showEarlySummaryButton) ...[
                const SizedBox(width: 6),
                _buildSummaryButton(theme, palette, compact: true),
              ],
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
          foregroundColor: state.paused ? palette.accent : palette.inkPrimary,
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

  Widget _buildSummaryButton(ThemeData theme, EduBoardTilePalette palette, {required bool compact}) =>
      OutlinedButton.icon(
        key: const ValueKey('edu-sprint-bar-summary'),
        onPressed: onViewSummary == null
            ? null
            : () {
                Feel.tick();
                onViewSummary!();
              },
        style: OutlinedButton.styleFrom(
          backgroundColor: palette.secondaryBtnBg,
          foregroundColor: palette.inkSecondary,
          side: BorderSide(color: palette.secondaryBtnBorder),
          minimumSize: Size(0, compact ? 34 : 36),
          padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 11, vertical: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 12.5),
        ),
        icon: const Icon(AppIcons.school, size: 13.5),
        label: const Text('结束并总结'),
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
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: palette.inkSecondary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _QuietTimerReadout extends StatelessWidget {
  const _QuietTimerReadout({
    required this.state,
    required this.palette,
    this.compact = false,
    this.showRemainingMinutesSuffix = true,
  });

  final EduSprintSessionState state;
  final EduBoardTilePalette palette;
  final bool compact;
  final bool showRemainingMinutesSuffix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final timeUp = state.clampedRemainingSeconds <= 0;
    final isCycle = state.isCyclePlan;
    final primaryReadout = isCycle
        ? (timeUp ? '已到周期' : state.remainingDescription)
        : state.formattedClock;
    final statusSuffix = state.paused
        ? '已暂停'
        : timeUp
        ? (isCycle ? '可查看复习单' : '到点可收尾')
        : isCycle
        ? (showRemainingMinutesSuffix ? '分阶段复习' : null)
        : showRemainingMinutesSuffix
        ? state.remainingDescription
        : null;

    return Tooltip(
      message: state.paused
          ? '考前复习已暂停 · ${state.remainingDescription}'
          : timeUp
          ? '本次考前复习计划已到点，可随时查看复习单收尾'
          : isCycle
          ? '${state.remainingDescription} · 可分段完成，随时暂停，无需连续作答'
          : state.remainingDescription,
      child: Container(
        key: const ValueKey('edu-sprint-bar-timer'),
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 4),
        decoration: BoxDecoration(
          color: palette.stageBg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: palette.pillBorder),
        ),
        child: Wrap(
          spacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(
              state.paused ? AppIcons.paused : AppIcons.commandTimeout,
              size: 13.5,
              color: state.paused ? palette.inkMuted : palette.inkSecondary,
            ),
            Text(
              primaryReadout,
              style: theme.textTheme.labelMedium?.copyWith(
                color: state.paused ? palette.inkMuted : palette.inkPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (statusSuffix != null) ...[
              Text(
                '· $statusSuffix',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkMuted,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MasteryTally extends StatelessWidget {
  const _MasteryTally({
    required this.independentPassed,
    required this.assistedCount,
    required this.palette,
  });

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
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.inkMuted,
          ),
        ),
      ),
    ],
  );
}
