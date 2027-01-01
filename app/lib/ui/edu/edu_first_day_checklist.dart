// Calm, collapsible, 1-tap dismissible Day-1 Exploration Checklist surfaced on
// EduStudyDesk until the student completes 3 core study actions or hides it.

import 'package:flutter/material.dart';

import '../../edu/edu_onboarding_profile.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Progressive day-one onboarding strip for the Personal Study Desk.
class EduFirstDayChecklist extends StatefulWidget {
  const EduFirstDayChecklist({
    super.key,
    required this.profile,
    required this.onTriggerMilestone,
    required this.onDismiss,
    this.onReplayOnboarding,
    this.english = false,
  });

  final EduOnboardingProfile profile;
  final ValueChanged<EduFirstDayMilestone> onTriggerMilestone;
  final VoidCallback onDismiss;
  final VoidCallback? onReplayOnboarding;
  final bool english;

  @override
  State<EduFirstDayChecklist> createState() => _EduFirstDayChecklistState();
}

class _EduFirstDayChecklistState extends State<EduFirstDayChecklist> {
  bool _collapsed = false;

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    if (!profile.shouldShowFirstDayChecklist) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final english = widget.english;
    final done = profile.checklistCompletedCount;
    final total = profile.checklistTotalCount;

    return DecoratedBox(
      key: const ValueKey('edu-first-day-checklist'),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: Squircle.border(
          AppShape.lg,
          side: BorderSide(color: palette.hairline, width: 0.8),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(AppIcons.write, size: 15, color: palette.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    english ? 'First-day studio guide ($done/$total)' : '首日上手 3 步体验（$done/$total）',
                    style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  key: const ValueKey('edu-checklist-toggle'),
                  tooltip: _collapsed ? (english ? 'Expand' : '展开') : (english ? 'Collapse' : '收起'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _collapsed = !_collapsed),
                  icon: Icon(_collapsed ? AppIcons.expand : AppIcons.collapse, size: 16, color: palette.inkSecondary),
                ),
                IconButton(
                  key: const ValueKey('edu-checklist-dismiss'),
                  tooltip: english ? 'Dismiss' : '不再提示',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDismiss,
                  icon: Icon(AppIcons.close, size: 16, color: palette.inkTertiary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : done / total,
                minHeight: 4,
                backgroundColor: palette.surfaceLow,
                valueColor: AlwaysStoppedAnimation<Color>(palette.mastery),
              ),
            ),
            if (!_collapsed) ...[
              const SizedBox(height: 10),
              for (final milestone in EduFirstDayMilestone.values) ...[
                _MilestoneRow(
                  key: ValueKey('edu-checklist-item-${milestone.name}'),
                  milestone: milestone,
                  completed: profile.completedMilestones.contains(milestone),
                  english: english,
                  palette: palette,
                  onTap: () => widget.onTriggerMilestone(milestone),
                ),
                if (milestone != EduFirstDayMilestone.values.last)
                  Divider(height: 1, thickness: 0.5, color: palette.hairline),
              ],
              if (widget.onReplayOnboarding != null) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('edu-checklist-replay'),
                    onPressed: widget.onReplayOnboarding,
                    child: Text(
                      english ? 'Revisit studio setup' : '重新定制书桌偏好',
                      style: theme.textTheme.labelSmall?.copyWith(color: palette.accent),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _MilestoneRow extends StatelessWidget {
  const _MilestoneRow({
    super.key,
    required this.milestone,
    required this.completed,
    required this.english,
    required this.palette,
    required this.onTap,
  });

  final EduFirstDayMilestone milestone;
  final bool completed;
  final bool english;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: AppShape.radiusSm,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: completed ? palette.mastery : Colors.transparent,
                  border: Border.all(
                    color: completed ? palette.mastery : palette.outline,
                    width: 1.4,
                  ),
                ),
                child: SizedBox.square(
                  dimension: 18,
                  child: completed ? Icon(AppIcons.done, size: 12, color: palette.onMastery) : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    milestone.title(english: english),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: completed ? palette.inkTertiary : palette.ink,
                      decoration: completed ? TextDecoration.lineThrough : null,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    milestone.hint(english: english),
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                  ),
                ],
              ),
            ),
            if (!completed)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(AppIcons.disclosure, size: 15, color: palette.inkTertiary),
              ),
          ],
        ),
      ),
    );
  }
}
