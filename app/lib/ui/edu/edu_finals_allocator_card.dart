// Academic Studio card visualizing the Joint Cross-Subject Marginal-ROI
// Finals-Week Allocator: interactive daily budget presets (2h / 4h / 6h / 8h),
// per-subject allocated minutes & before->after FSRS-5 retention bars, overload
// warnings, and expandable day-by-day cross-subject study blocks.

import 'package:flutter/material.dart';

import '../../edu/edu_finals_time_allocator.dart';
import '../../edu/edu_fsrs_scheduler.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Supported one-tap daily Finals Week study budget presets (`2h / 4h / 6h / 8h`).
const List<int> eduAllocatorDailyBudgetPresets = <int>[120, 240, 360, 480];

/// Calm Academic Studio card rendering a joint cross-subject Finals Week
/// allocation plan with zero RenderFlex overflow across phone, tablet, and desktop.
class EduFinalsAllocatorCard extends StatefulWidget {
  const EduFinalsAllocatorCard({
    super.key,
    required this.subjects,
    required this.startDate,
    this.initialDailyMinutes = 240,
    this.practiceReserveRatio = eduDefaultPracticeReserveRatio,
    this.scheduler = const EduFsrsScheduler(),
    this.onDailyMinutesChanged,
    this.onSelectBlock,
    this.title = '多科考前时间分配 · 边际留存优先',
  });

  static const cardKey = ValueKey<String>('edu_finals_allocator_card');
  static const emptyStateKey = ValueKey<String>('edu_finals_allocator_empty');
  static const overloadBannerKey = ValueKey<String>('edu_finals_allocator_overload_banner');

  static ValueKey<String> budgetPresetKey(int minutes) =>
      ValueKey<String>('edu_finals_allocator_budget_$minutes');
  static ValueKey<String> subjectRowKey(String subjectId) =>
      ValueKey<String>('edu_finals_allocator_subject_$subjectId');
  static ValueKey<String> dayHeaderKey(int dayIndex) =>
      ValueKey<String>('edu_finals_allocator_day_$dayIndex');
  static ValueKey<String> blockRowKey(String subjectId, String topicId) =>
      ValueKey<String>('edu_finals_allocator_block_${subjectId}_$topicId');

  final List<EduAllocatorSubject> subjects;
  final DateTime startDate;
  final int initialDailyMinutes;
  final double practiceReserveRatio;
  final EduFsrsScheduler scheduler;
  final ValueChanged<int>? onDailyMinutesChanged;
  final ValueChanged<EduAllocatedBlock>? onSelectBlock;
  final String title;

  @override
  State<EduFinalsAllocatorCard> createState() => _EduFinalsAllocatorCardState();
}

class _EduFinalsAllocatorCardState extends State<EduFinalsAllocatorCard> {
  late int _dailyMinutes;
  late EduFinalsAllocationPlan _plan;
  final Set<int> _expandedDays = <int>{};
  bool _initializedExpansion = false;

  @override
  void initState() {
    super.initState();
    _dailyMinutes = widget.initialDailyMinutes;
    _recomputePlan();
  }

  @override
  void didUpdateWidget(covariant EduFinalsAllocatorCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    var needsRecompute = false;
    if (oldWidget.initialDailyMinutes != widget.initialDailyMinutes) {
      _dailyMinutes = widget.initialDailyMinutes;
      needsRecompute = true;
    }
    if (needsRecompute ||
        oldWidget.subjects != widget.subjects ||
        oldWidget.startDate != widget.startDate ||
        oldWidget.practiceReserveRatio != widget.practiceReserveRatio ||
        oldWidget.scheduler != widget.scheduler) {
      _recomputePlan();
    }
  }

  void _recomputePlan() {
    _plan = allocateFinalsWeekBudget(
      subjects: widget.subjects,
      dailyMinutes: _dailyMinutes,
      startDate: widget.startDate,
      practiceReserveRatio: widget.practiceReserveRatio,
      scheduler: widget.scheduler,
    );
    final activeDayIndices = <int>{
      for (final day in _plan.days)
        if (day.blocks.isNotEmpty) day.dayIndex,
    };
    _expandedDays.retainAll(activeDayIndices);
    if (activeDayIndices.isEmpty) {
      _initializedExpansion = false;
    } else if (!_initializedExpansion || _expandedDays.isEmpty) {
      for (final day in _plan.days) {
        if (day.blocks.isNotEmpty) {
          _expandedDays.add(day.dayIndex);
          break;
        }
      }
      _initializedExpansion = true;
    }
  }

  String _formatMinutes(int minutes) {
    if (minutes <= 0) return '0 分钟';
    if (minutes >= 60 && minutes % 60 == 0) return '${minutes ~/ 60} 小时';
    if (minutes >= 60) return '${minutes ~/ 60}h${minutes % 60}m';
    return '$minutes 分钟';
  }

  String _formatHoursChip(int minutes) => '${minutes ~/ 60}h';

  String _formatDateLabel(DateTime date, int dayIndex) =>
      'Day ${dayIndex + 1} · ${date.month}月${date.day}日';

  String _countdownLabel(int days) => switch (days) {
    <= 0 => '考期已到',
    1 => '明天考',
    _ => '$days 天后考',
  };

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final theme = Theme.of(context);
    final plan = _plan;
    final reservePct = (plan.practiceReserveRatio * 100).round();

    return Semantics(
      container: true,
      label: plan.isEmpty
          ? '${widget.title}，暂无可分配科目'
          : '${widget.title}，每日 ${_formatMinutes(plan.dailyMinutes)}，按 FSRS-5 估算考前留存 '
              '${(plan.beforeRetentionRatio * 100).round()}% → ${(plan.afterRetentionRatio * 100).round()}%',
      child: Container(
        key: EduFinalsAllocatorCard.cardKey,
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(AppShape.lg),
          border: Border.all(color: palette.hairline, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.22 : 0.04),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: plan.isEmpty
              ? _buildEmptyState(theme, palette, reservePct)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(theme, palette, reservePct),
                    const SizedBox(height: 12),
                    _buildBudgetSelector(theme, palette, plan, reservePct),
                    if (plan.isOverloaded) ...[
                      const SizedBox(height: 12),
                      _buildOverloadBanner(theme, palette, plan.overloadWarnings),
                    ],
                    const SizedBox(height: 14),
                    _buildSubjectsSection(theme, palette, plan),
                    if (plan.days.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _buildDaysSection(theme, palette, plan),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, EduStudioPalette palette, int reservePct) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(AppIcons.plan, size: 16, color: palette.accent),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          '按 FSRS-5 考前留存增量 ΔR/分钟启发式排程 · 每日预留 $reservePct% 闭卷自测，不虚报保分',
          style: theme.textTheme.bodySmall?.copyWith(
            color: palette.inkSecondary,
            fontSize: 12,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(ThemeData theme, EduStudioPalette palette, int reservePct) {
    return Column(
      key: EduFinalsAllocatorCard.emptyStateKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(theme, palette, reservePct),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surfaceLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.hairline, width: 0.8),
          ),
          child: Row(
            children: [
              Icon(AppIcons.school, size: 18, color: palette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '添加带考期的科目和考点后，系统会自动按考前留存增益为你分配每天的跨科复习时长。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBudgetSelector(
    ThemeData theme,
    EduStudioPalette palette,
    EduFinalsAllocationPlan plan,
    int reservePct,
  ) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.commandTimeout, size: 14, color: palette.inkSecondary),
                  const SizedBox(width: 5),
                  Text(
                    '每日投入预算',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: palette.inkSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Text(
                '核心 ${plan.dailyStudyBudgetMinutes}m + 自测 ${plan.dailyPracticeReserveMinutes}m ($reservePct%)',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkTertiary,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in eduAllocatorDailyBudgetPresets)
                _BudgetChip(
                  key: EduFinalsAllocatorCard.budgetPresetKey(preset),
                  label: _formatHoursChip(preset),
                  selected: _dailyMinutes == preset,
                  palette: palette,
                  onTap: () {
                    if (_dailyMinutes == preset) return;
                    setState(() {
                      _dailyMinutes = preset;
                      _recomputePlan();
                    });
                    widget.onDailyMinutesChanged?.call(preset);
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOverloadBanner(
    ThemeData theme,
    EduStudioPalette palette,
    List<EduAllocatorWarning> warnings,
  ) {
    return Container(
      key: EduFinalsAllocatorCard.overloadBannerKey,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.teacherRedContainer.withValues(alpha: palette.isDark ? 0.55 : 0.78),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.teacherRed.withValues(alpha: 0.45), width: 0.9),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(AppIcons.warning, size: 16, color: palette.teacherRed),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '考前预算超载提醒（${warnings.length} 科存在缺口）',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: palette.onTeacherRedContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 4),
                for (var i = 0; i < warnings.length; i++) ...[
                  if (i > 0) const SizedBox(height: 3),
                  Text(
                    warnings[i].message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.onTeacherRedContainer,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubjectsSection(
    ThemeData theme,
    EduStudioPalette palette,
    EduFinalsAllocationPlan plan,
  ) {
    final beforePct = (plan.beforeRetentionRatio * 100).round();
    final afterPct = (plan.afterRetentionRatio * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(AppIcons.sessionDetails, size: 14, color: palette.inkSecondary),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '各科配额与考前留存变化',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '整体 $beforePct% → $afterPct%',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.mastery,
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < plan.subjects.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildSubjectRow(theme, palette, plan.subjects[i]),
        ],
      ],
    );
  }

  Widget _buildSubjectRow(
    ThemeData theme,
    EduStudioPalette palette,
    EduSubjectAllocationSummary subj,
  ) {
    final spineColor = eduSubjectSpineColorFor(subj.subjectName, dark: palette.isDark);
    final beforePct = (subj.beforeRetentionRatio * 100).round();
    final afterPct = (subj.afterRetentionRatio * 100).round();
    final deltaPct = afterPct - beforePct;
    final skippedAllRetained = subj.allocatedMinutes == 0 &&
        subj.alreadyRetainedTopicIds.isNotEmpty &&
        subj.deferredTopicIds.isEmpty;

    return Container(
      key: EduFinalsAllocatorCard.subjectRowKey(subj.subjectId),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: subj.isOverloaded ? palette.teacherRed.withValues(alpha: 0.4) : palette.hairline,
          width: 0.85,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: spineColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      subj.subjectName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _countdownLabel(subj.daysUntilExam),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: subj.daysUntilExam <= 2 && subj.daysUntilExam > 0
                          ? (palette.isDark ? palette.amber : palette.onAmberContainer)
                          : palette.inkTertiary,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: skippedAllRetained ? palette.masteryContainer : palette.accentContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      skippedAllRetained ? '已稳固 · 0m' : '已配 ${_formatMinutes(subj.allocatedMinutes)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: skippedAllRetained ? palette.onMasteryContainer : palette.onAccentContainer,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          _BeforeAfterRetentionBar(
            before: subj.beforeRetentionRatio,
            after: subj.afterRetentionRatio,
            palette: palette,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                deltaPct > 0
                    ? '考前留存 $beforePct% → $afterPct% (+$deltaPct%)'
                    : '考前留存 $beforePct%',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (subj.alreadyRetainedTopicIds.isNotEmpty)
                Text(
                  '免重复 ${subj.alreadyRetainedTopicIds.length} 项',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.mastery,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (subj.deferredTopicIds.isNotEmpty)
                Text(
                  '延后 ${subj.deferredTopicIds.length} 项 (${subj.deferredMinutes}m)',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.teacherRed,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDaysSection(
    ThemeData theme,
    EduStudioPalette palette,
    EduFinalsAllocationPlan plan,
  ) {
    final activeDays = plan.days.where((d) => d.blocks.isNotEmpty).toList(growable: false);
    if (activeDays.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(AppIcons.calendar, size: 14, color: palette.inkSecondary),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '按日跨科排程（点击展开详情）',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '共 ${activeDays.length} 天',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < activeDays.length; i++) ...[
          if (i > 0) const SizedBox(height: 7),
          _buildDayAccordion(theme, palette, activeDays[i]),
        ],
      ],
    );
  }

  Widget _buildDayAccordion(
    ThemeData theme,
    EduStudioPalette palette,
    EduAllocatedDay day,
  ) {
    final expanded = _expandedDays.contains(day.dayIndex);
    final subjectNames = <String>{for (final b in day.blocks) b.subjectName}.toList(growable: false);

    return Container(
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: EduFinalsAllocatorCard.dayHeaderKey(day.dayIndex),
              onTap: () {
                setState(() {
                  if (expanded) {
                    _expandedDays.remove(day.dayIndex);
                  } else {
                    _expandedDays.add(day.dayIndex);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      expanded ? AppIcons.collapse : AppIcons.expand,
                      size: 14,
                      color: palette.inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _formatDateLabel(day.date, day.dayIndex),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${subjectNames.join(' · ')} · ${day.blocks.length} 块',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inkTertiary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${day.allocatedStudyMinutes}/${day.studyBudgetMinutes}m',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 11.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < day.blocks.length; i++) ...[
                    if (i > 0) const SizedBox(height: 6),
                    _buildBlockRow(theme, palette, day.blocks[i]),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(AppIcons.verified, size: 13, color: palette.mastery),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '预留 ${day.practiceReserveMinutes} 分钟闭卷自测与错题复核',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.inkSecondary,
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBlockRow(
    ThemeData theme,
    EduStudioPalette palette,
    EduAllocatedBlock block,
  ) {
    final spineColor = eduSubjectSpineColorFor(block.subjectName, dark: palette.isDark);
    final beforePct = (block.beforeRetention * 100).round();
    final afterPct = (block.afterRetention * 100).round();

    return Material(
      color: palette.card,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: EduFinalsAllocatorCard.blockRowKey(block.subjectId, block.topicId),
        onTap: widget.onSelectBlock != null ? () => widget.onSelectBlock!(block) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: block.repeatSlipEscalated ? palette.teacherRed.withValues(alpha: 0.4) : palette.hairline,
              width: 0.75,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 28,
                decoration: BoxDecoration(color: spineColor, borderRadius: BorderRadius.circular(999)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${block.subjectName} · ${block.topicTitle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        Text(
                          '留存 $beforePct% → $afterPct%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.mastery,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (block.repeatSlipEscalated)
                          Text(
                            '反复错优先',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.teacherRed,
                              fontWeight: FontWeight.w700,
                              fontSize: 10.5,
                            ),
                          ),
                        if (block.isPrerequisiteSupport)
                          Text(
                            '前置铺垫',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inkTertiary,
                              fontSize: 10.5,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: palette.surfaceHigh,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${block.costMinutes}m',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetChip extends StatelessWidget {
  const _BudgetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? palette.accent : palette.card,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? palette.accent : palette.hairline,
              width: 0.9,
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: selected ? palette.onAccent : palette.ink,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _BeforeAfterRetentionBar extends StatelessWidget {
  const _BeforeAfterRetentionBar({
    required this.before,
    required this.after,
    required this.palette,
  });

  final double before;
  final double after;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final clampedBefore = before.clamp(0.0, 1.0);
    final clampedAfter = after.clamp(clampedBefore, 1.0);
    final beforeFlex = (clampedBefore * 1000).round();
    final gainFlex = ((clampedAfter - clampedBefore) * 1000).round();
    final restFlex = 1000 - beforeFlex - gainFlex;

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 7,
        child: Row(
          children: [
            if (beforeFlex > 0)
              Expanded(
                flex: beforeFlex,
                child: ColoredBox(
                  color: clampedBefore >= 0.85 ? palette.mastery.withValues(alpha: 0.75) : palette.amber,
                ),
              ),
            if (gainFlex > 0) Expanded(flex: gainFlex, child: ColoredBox(color: palette.mastery)),
            if (restFlex > 0) Expanded(flex: restFlex, child: ColoredBox(color: palette.surfaceHigh)),
          ],
        ),
      ),
    );
  }
}
