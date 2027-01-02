// Compact native floating/dockable whiteboard live-pacing bar (`快点` / `慢点` / `来一道`)
// displaying live depth (`精简过 / 重点过 / 拆细讲`), supporting busy-state local
// command queuing without blocking student taps, and preserving step-cursor
// continuity + closed-book verification honesty.

import 'package:flutter/material.dart';

import '../../edu/edu_lesson_pacing.dart';
import '../../feel/feel.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';

/// Compact native whiteboard pacing chip strip (`快点` / `慢点` / `来一道`) with
/// live depth indicator (`精简过 / 重点过 / 拆细讲`) and busy-safe command queuing.
class EduBoardPacingBar extends StatelessWidget {
  const EduBoardPacingBar({
    super.key,
    required this.state,
    this.onPaceChanged,
    this.onUndo,
    this.busy = false,
    this.enabled = true,
    this.compact = false,
    this.chalk,
    this.bg,
    this.border,
    this.fg,
    this.subFg,
    this.accent,
  });

  final EduLessonPaceState state;

  /// Fired on `快点`, `慢点`, `来一道`, or `恢复默认` with both the next
  /// [EduLessonPaceState] and the structured [EduPaceCommand].
  ///
  /// When [busy] is `true`, taps remain interactive and queue commands locally
  /// (`queueIfBusy: true`) so pacing adjustments are never dropped during streaming.
  final ValueChanged<EduPaceTransition>? onPaceChanged;

  /// Optional undo callback; shown when provided and [EduLessonPaceState.canUndo] is true.
  final VoidCallback? onUndo;

  /// True while the lecture/board stream is actively writing. Does NOT block
  /// tapping pacing controls — queues directives locally instead.
  final bool busy;

  /// When `false` (e.g. archived/read-only board), all pacing buttons are disabled.
  final bool enabled;

  /// Forces compact phone presentation; narrow containers (`< 380px`) also adapt automatically.
  final bool compact;

  /// Chalkboard dark-surface mode; defaults to active theme brightness.
  final bool? chalk;

  final Color? bg;
  final Color? border;
  final Color? fg;
  final Color? subFg;
  final Color? accent;

  void _dispatch(EduPaceTransition transition) {
    Feel.tick();
    onPaceChanged?.call(transition);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isChalk = chalk ?? theme.brightness == Brightness.dark;
    final targetBrightness = isChalk ? Brightness.dark : Brightness.light;
    final palette = theme.brightness == targetBrightness
        ? EduStudioPalette.of(context)
        : EduStudioPalette.forBrightness(targetBrightness);

    final surfaceBg = bg ?? (isChalk ? palette.card : palette.surfaceLow);
    final isDarkSurface = surfaceBg.computeLuminance() < 0.5;
    final surfaceBorder = border ?? palette.hairline;
    final primaryFg = fg ?? palette.ink;
    final mutedFg = subFg ?? palette.inkTertiary;
    final primaryAccent = accent ?? palette.accent;

    final (depthBg, depthFg) = switch (state.depth) {
      EduReviewDepth.kept => (palette.masteryContainer, palette.onMasteryContainer),
      EduReviewDepth.rusty => (palette.accentContainer, palette.onAccentContainer),
      EduReviewDepth.lost => (palette.amberContainer, palette.onAmberContainer),
    };

    final depthSuffix = state.wrapUpRequested
        ? ' · 收尾'
        : state.depth == EduReviewDepth.lost && state.extraExpansionLevel > 0
        ? ' +${state.extraExpansionLevel}'
        : '';

    final interactive = enabled && onPaceChanged != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = compact || (constraints.hasBoundedWidth && constraints.maxWidth < 380);
        final queuedCount = state.queuedCommands.length;

        final depthPill = Container(
          key: const ValueKey('edu-board-pacing-depth-badge'),
          padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 10, vertical: 5),
          decoration: BoxDecoration(
            color: depthBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                state.depth == EduReviewDepth.kept
                    ? AppIcons.running
                    : state.depth == EduReviewDepth.lost
                    ? AppIcons.tip
                    : AppIcons.plan,
                size: 13,
                color: depthFg,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  '${state.depth.label}$depthSuffix',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: depthFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        );

        final queuedBadge = (busy || queuedCount > 0)
            ? Container(
                key: const ValueKey('edu-board-pacing-queued-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(
                  color: primaryAccent.withValues(alpha: isDarkSurface ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.queued, size: 12, color: primaryAccent),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        queuedCount > 0 ? '已排队 $queuedCount' : '讲课中 · 可排队',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: primaryAccent,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : null;

        final fasterChip = _PacingActionChip(
          key: const ValueKey('edu-board-pacing-faster'),
          icon: AppIcons.forward,
          label: EduPaceAction.compress.label,
          tooltip: state.depth == EduReviewDepth.kept ? '已是最简，点此直接精简收尾' : '加快节奏，压缩冗余推导',
          fg: primaryFg,
          border: surfaceBorder,
          accent: primaryAccent,
          chalk: isDarkSurface,
          compact: isCompact,
          enabled: interactive,
          onTap: interactive ? () => _dispatch(state.faster(queueIfBusy: busy)) : null,
        );

        final slowerChip = _PacingActionChip(
          key: const ValueKey('edu-board-pacing-slower'),
          icon: AppIcons.expand,
          label: EduPaceAction.expand.label,
          tooltip: '放慢拆细，从当前第 ${state.activeStepIndex + 1} 步展开细讲',
          fg: primaryFg,
          border: surfaceBorder,
          accent: primaryAccent,
          chalk: isDarkSurface,
          compact: isCompact,
          enabled: interactive,
          onTap: interactive ? () => _dispatch(state.slower(queueIfBusy: busy)) : null,
        );

        final questionChip = _PacingActionChip(
          key: const ValueKey('edu-board-pacing-question'),
          icon: AppIcons.question,
          label: state.pendingCheckCount > 0
              ? '${EduPaceAction.oneQuestion.label} (${state.pendingCheckCount})'
              : EduPaceAction.oneQuestion.label,
          tooltip: '立刻闭卷检验 1 题，保留当前讲课进度',
          fg: primaryAccent,
          border: primaryAccent.withValues(alpha: isDarkSurface ? 0.52 : 0.40),
          accent: primaryAccent,
          fill: primaryAccent.withValues(alpha: isDarkSurface ? 0.18 : 0.09),
          chalk: isDarkSurface,
          compact: isCompact,
          enabled: interactive,
          onTap: interactive ? () => _dispatch(state.requestOneQuestion(queueIfBusy: busy)) : null,
        );

        final undoChip = onUndo != null && state.canUndo && enabled
            ? _PacingIconAction(
                key: const ValueKey('edu-board-pacing-undo'),
                icon: AppIcons.back,
                tooltip: '撤销上一步节奏调整',
                color: mutedFg,
                onTap: () {
                  Feel.tick();
                  onUndo!();
                },
              )
            : null;

        final resetChip = !state.isDefault && interactive
            ? _PacingIconAction(
                key: const ValueKey('edu-board-pacing-reset'),
                icon: AppIcons.restart,
                tooltip: '恢复默认节奏',
                color: mutedFg,
                onTap: () => _dispatch(state.resetToDefault(queueIfBusy: busy)),
              )
            : null;

        return Material(
          color: Colors.transparent,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.55,
            child: Container(
              key: const ValueKey('edu-board-pacing-bar'),
              padding: EdgeInsets.symmetric(
                horizontal: isCompact ? 9 : 11,
                vertical: isCompact ? 7 : 8,
              ),
              decoration: BoxDecoration(
                color: surfaceBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: surfaceBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDarkSurface ? 0.28 : 0.08),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: isCompact ? 6 : 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      depthPill,
                      fasterChip,
                      slowerChip,
                      questionChip,
                      ?queuedBadge,
                      ?undoChip,
                      ?resetChip,
                    ],
                  ),
                  if (state.pendingCheckCount > 0) ...[
                    const SizedBox(height: 5),
                    Row(
                      key: const ValueKey('edu-board-pacing-check-reminder'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.done, size: 12, color: palette.mastery),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            state.honestStatusNote,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mutedFg,
                              height: 1.25,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PacingActionChip extends StatelessWidget {
  const _PacingActionChip({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.fg,
    required this.border,
    required this.accent,
    required this.chalk,
    required this.compact,
    required this.enabled,
    this.fill,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final Color fg;
  final Color border;
  final Color accent;
  final bool chalk;
  final bool compact;
  final bool enabled;
  final Color? fill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bgColor = fill ?? (chalk ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.035));

    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        shape: StadiumBorder(side: BorderSide(color: border, width: 0.9)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          splashColor: accent.withValues(alpha: 0.16),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 9 : 11,
              vertical: compact ? 5 : 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13, color: fg),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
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

class _PacingIconAction extends StatelessWidget {
  const _PacingIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Icon(icon, size: 14, color: color),
      ),
    ),
  );
}
