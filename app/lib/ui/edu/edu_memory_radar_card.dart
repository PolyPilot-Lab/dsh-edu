// Academic Studio Knowledge Health & Forgetting Radar card for DSH-EDU.
// Surfaces FSRS-5 overall mastery retention, 7-day decay sparkline with an 85%
// dashed alert line, per-subject spine pills, top urgent forgetting countdowns,
// and a one-tap "90秒闭卷保鲜" micro-retest CTA.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edu/edu_fsrs_scheduler.dart';
import '../theme/app_icons.dart';
import 'edu_studio_tokens.dart';

/// Calm, editorial Academic Studio card summarizing FSRS-5 memory health and
/// upcoming forgetting alerts across 360px, 768px, and 1280px viewports.
class EduMemoryRadarCard extends StatelessWidget {
  const EduMemoryRadarCard({
    super.key,
    required this.snapshot,
    this.onStartMicroRetest,
    this.onSelectCard,
    this.maxUrgentItems = 3,
    this.title = '遗忘雷达 · 记忆保鲜',
    this.examDateIso,
    this.examDaysRemaining,
    this.onSetExamDate,
    this.repeatSlipCount = 0,
    this.onTapRepeatSlips,
  });

  static const cardKey = ValueKey<String>('edu_memory_radar_card');
  static const retentionRingKey = ValueKey<String>('edu_memory_radar_ring');
  static const sparklineKey = ValueKey<String>('edu_memory_radar_sparkline');
  static const microRetestCtaKey = ValueKey<String>('edu_memory_radar_micro_retest_cta');
  static const examDateBadgeKey = ValueKey<String>('edu_memory_radar_exam_date_badge');
  static const repeatSlipChipKey = ValueKey<String>('edu_memory_radar_repeat_slip_chip');

  static ValueKey<String> urgentItemKey(String cardKey) => ValueKey<String>('edu_memory_radar_urgent_$cardKey');
  static ValueKey<String> subjectPillKey(String subject) => ValueKey<String>('edu_memory_radar_subject_$subject');

  final EduFsrsRadarSnapshot snapshot;
  final ValueChanged<List<EduFsrsCardState>>? onStartMicroRetest;
  final ValueChanged<EduFsrsCardState>? onSelectCard;
  final int maxUrgentItems;
  final String title;

  /// Optional exam date (`yyyy-MM-dd`) shown as a countdown/date badge.
  final String? examDateIso;

  /// Optional whole-day countdown to exam (`0` today, `< 0` past).
  final int? examDaysRemaining;

  /// Optional tap handler on the exam-date badge to open [EduExamDatePickerDialog].
  final VoidCallback? onSetExamDate;

  /// Count of repeat-slip concepts escalated (`recentWrongs >= 2`).
  final int repeatSlipCount;

  /// Optional tap handler on the repeat-slip escalation chip.
  final VoidCallback? onTapRepeatSlips;

  bool get _showExamBadge =>
      onSetExamDate != null ||
      examDaysRemaining != null ||
      (examDateIso != null && examDateIso!.trim().isNotEmpty);

  bool get _showHeaderBadges => _showExamBadge || repeatSlipCount > 0;

  Color _toneForRetention(double retention, EduStudioPalette palette) {
    if (retention >= snapshot.alertThreshold) return palette.mastery;
    if (retention >= 0.70) return palette.amber;
    return palette.teacherRed;
  }

  List<EduFsrsCardState> _ctaTargets() {
    if (snapshot.urgentCards.isNotEmpty) return snapshot.urgentCards;
    return List.unmodifiable([for (final item in snapshot.reviewQueue.take(maxUrgentItems)) item.card]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final theme = Theme.of(context);
    final thresholdPct = (snapshot.alertThreshold * 100).round();
    final overallPct = (snapshot.overallRetention * 100).round();
    final ringTone = snapshot.isEmpty ? palette.inkDisabled : _toneForRetention(snapshot.overallRetention, palette);

    return Semantics(
      container: true,
      label: snapshot.isEmpty
          ? '$title，暂无记忆记录'
          : '$title，整体留存率 $overallPct%，${snapshot.urgentItems.length} 项待保鲜'
              '${repeatSlipCount > 0 ? '，反复错 $repeatSlipCount 处' : ''}',
      child: Container(
        key: cardKey,
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: palette.hairline, width: 0.9),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.24 : 0.045),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth;
            final isWide = maxWidth >= 680;
            final isUltraCompact = maxWidth < 310;
            final pad = isWide ? 18.0 : 14.0;

            return Padding(
              padding: EdgeInsets.all(pad),
              child: snapshot.isEmpty
                  ? _buildEmptyState(theme, palette)
                  : isWide
                  ? _buildWideBody(theme, palette, ringTone, overallPct, thresholdPct)
                  : _buildCompactBody(theme, palette, ringTone, overallPct, thresholdPct, isUltraCompact),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, EduStudioPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderTitle(theme, palette, subtitle: '完成首道闭卷复测后自动生成遗忘曲线'),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: palette.surfaceLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.hairline, width: 0.75),
          ),
          child: Row(
            children: [
              Icon(AppIcons.sessionDetails, size: 18, color: palette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '做完一道题后，FSRS-5 会跟踪每个考点的记忆稳定度，在跌破 85% 前提醒你 90 秒保鲜。',
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWideBody(ThemeData theme, EduStudioPalette palette, Color ringTone, int overallPct, int thresholdPct) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _buildHeaderTitle(
                theme,
                palette,
                subtitle: '共 ${snapshot.totalCards} 个考点 · ${snapshot.stableCards} 个稳定在 $thresholdPct% 以上',
              ),
            ),
            const SizedBox(width: 12),
            _buildMicroRetestCta(theme, palette, fullWidth: false),
          ],
        ),
        const SizedBox(height: 14),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildRingAndSparklineRow(
                      theme,
                      palette,
                      ringTone,
                      overallPct,
                      thresholdPct,
                      ringSize: 94,
                      stacked: false,
                    ),
                    if (snapshot.subjects.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _buildSubjectPills(theme, palette),
                    ],
                  ],
                ),
              ),
              Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 16), color: palette.hairline),
              Expanded(flex: 6, child: _buildUrgentSection(theme, palette, thresholdPct)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCompactBody(
    ThemeData theme,
    EduStudioPalette palette,
    Color ringTone,
    int overallPct,
    int thresholdPct,
    bool isUltraCompact,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeaderTitle(
          theme,
          palette,
          subtitle: '${snapshot.stableCards}/${snapshot.totalCards} 考点稳固 · 警戒线 $thresholdPct%',
        ),
        const SizedBox(height: 12),
        _buildRingAndSparklineRow(
          theme,
          palette,
          ringTone,
          overallPct,
          thresholdPct,
          ringSize: 82,
          stacked: isUltraCompact,
        ),
        if (snapshot.subjects.isNotEmpty) ...[const SizedBox(height: 12), _buildSubjectPills(theme, palette)],
        const SizedBox(height: 12),
        _buildUrgentSection(theme, palette, thresholdPct),
        const SizedBox(height: 12),
        _buildMicroRetestCta(theme, palette, fullWidth: true),
      ],
    );
  }

  Widget _buildHeaderTitle(ThemeData theme, EduStudioPalette palette, {required String subtitle}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(AppIcons.sessionDetails, size: 15, color: palette.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: palette.inkSecondary,
            fontSize: 12,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (_showHeaderBadges) ...[
          const SizedBox(height: 8),
          _buildHeaderBadges(theme, palette),
        ],
      ],
    );
  }

  String _examBadgeLabel() {
    if (examDaysRemaining case final days?) {
      return switch (days) {
        < 0 => '考试已过',
        0 => '今日考试',
        1 => '明天考试',
        _ => '距考 $days 天',
      };
    }
    final iso = examDateIso?.trim() ?? '';
    if (iso.isNotEmpty) return '考期 $iso';
    return '设考期';
  }

  Widget _buildHeaderBadges(ThemeData theme, EduStudioPalette palette) {
    final days = examDaysRemaining;
    final hasDate = days != null || (examDateIso != null && examDateIso!.trim().isNotEmpty);
    final isUrgentExam = days != null && days >= 0 && days <= 7;
    final examBg = isUrgentExam
        ? palette.amberContainer
        : (hasDate ? palette.accentContainer : palette.surfaceLow);
    final examBorder = isUrgentExam
        ? palette.amber.withValues(alpha: 0.45)
        : (hasDate ? palette.accent.withValues(alpha: 0.35) : palette.hairline);
    final examFg = isUrgentExam
        ? (palette.isDark ? palette.amber : palette.onAmberContainer)
        : (hasDate ? palette.onAccentContainer : palette.inkSecondary);

    return Wrap(
      spacing: 7,
      runSpacing: 6,
      children: [
        if (_showExamBadge)
          Material(
            color: examBg,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: examDateBadgeKey,
              onTap: onSetExamDate,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: examBorder, width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.calendar, size: 12.5, color: examFg),
                    const SizedBox(width: 5),
                    Text(
                      _examBadgeLabel(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: examFg,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (repeatSlipCount > 0)
          Material(
            color: palette.teacherRedContainer,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: repeatSlipChipKey,
              onTap: onTapRepeatSlips,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: palette.teacherRed.withValues(alpha: 0.45), width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.warning, size: 12.5, color: palette.teacherRed),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '反复错 $repeatSlipCount 处 · 需 2 道新题验真',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.onTeacherRedContainer,
                          fontWeight: FontWeight.w600,
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRingAndSparklineRow(
    ThemeData theme,
    EduStudioPalette palette,
    Color ringTone,
    int overallPct,
    int thresholdPct, {
    required double ringSize,
    required bool stacked,
  }) {
    final ring = SizedBox(
      key: retentionRingKey,
      width: ringSize,
      height: ringSize,
      child: CustomPaint(
        painter: _RetentionRingPainter(
          retention: snapshot.overallRetention,
          activeColor: ringTone,
          trackColor: palette.surfaceHigh,
          strokeWidth: 7.5,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$overallPct%',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                  fontSize: ringSize >= 90 ? 20 : 17,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 1),
              Text('记忆留存', style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary, fontSize: 10)),
            ],
          ),
        ),
      ),
    );

    final sparklineBox = Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '7日留存趋势',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.inkSecondary,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                ),
              ),
              Text(
                '警戒 $thresholdPct%',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.amber,
                  fontSize: 10.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            key: sparklineKey,
            height: 52,
            width: double.infinity,
            child: CustomPaint(
              painter: _RetentionSparklinePainter(
                points: snapshot.forecast7Days,
                threshold: snapshot.alertThreshold,
                lineColor: palette.accent,
                warningColor: palette.amber,
                thresholdColor: palette.amber.withValues(alpha: palette.isDark ? 0.85 : 0.78),
                fillTopColor: palette.accent.withValues(alpha: palette.isDark ? 0.24 : 0.16),
                fillBottomColor: palette.accent.withValues(alpha: 0.0),
                gridColor: palette.hairline,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('今天', style: _axisStyle(theme, palette)),
              Text('+3天', style: _axisStyle(theme, palette)),
              Text('+7天', style: _axisStyle(theme, palette)),
            ],
          ),
        ],
      ),
    );

    if (stacked) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(child: ring),
          const SizedBox(height: 10),
          sparklineBox,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ring,
        const SizedBox(width: 12),
        Expanded(child: sparklineBox),
      ],
    );
  }

  TextStyle? _axisStyle(ThemeData theme, EduStudioPalette palette) => theme.textTheme.labelSmall?.copyWith(
    color: palette.inkTertiary,
    fontSize: 10,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  Widget _buildSubjectPills(ThemeData theme, EduStudioPalette palette) {
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [for (final subj in snapshot.subjects) _buildSubjectPill(theme, palette, subj)],
    );
  }

  Widget _buildSubjectPill(ThemeData theme, EduStudioPalette palette, EduFsrsSubjectSummary subj) {
    final spineColor = eduSubjectSpineColorFor(subj.subject, dark: palette.isDark);
    final pct = (subj.weightedRetention * 100).round();
    final isLow = subj.weightedRetention < snapshot.alertThreshold;

    return Container(
      key: subjectPillKey(subj.subject),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: isLow ? palette.amberContainer.withValues(alpha: palette.isDark ? 0.55 : 0.65) : palette.surfaceLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: isLow ? palette.amber.withValues(alpha: 0.45) : palette.hairline, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: spineColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 112),
            child: Text(
              subj.subject,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.ink,
                fontWeight: FontWeight.w500,
                fontSize: 11.5,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '$pct%',
            style: theme.textTheme.labelSmall?.copyWith(
              color: isLow ? (palette.isDark ? palette.amber : palette.onAmberContainer) : palette.inkSecondary,
              fontWeight: FontWeight.w600,
              fontSize: 11.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (subj.atRiskCount > 0) ...[
            const SizedBox(width: 4),
            Text(
              '·${subj.atRiskCount}急',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.teacherRed,
                fontWeight: FontWeight.w600,
                fontSize: 10.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUrgentSection(ThemeData theme, EduStudioPalette palette, int thresholdPct) {
    final visibleUrgent = snapshot.urgentItems.take(maxUrgentItems).toList(growable: false);
    if (visibleUrgent.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: palette.masteryContainer.withValues(alpha: palette.isDark ? 0.45 : 0.65),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.mastery.withValues(alpha: 0.35), width: 0.8),
        ),
        child: Row(
          children: [
            Icon(AppIcons.verified, size: 17, color: palette.mastery),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '记忆状态稳固 · 未来 48 小时暂无跌破 $thresholdPct% 的考点',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.onMasteryContainer,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(AppIcons.commandTimeout, size: 14, color: palette.amber),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '优先保鲜提醒',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '${snapshot.urgentItems.length} 项',
              style: theme.textTheme.labelSmall?.copyWith(
                color: palette.inkTertiary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < visibleUrgent.length; i++) ...[
          if (i > 0) const SizedBox(height: 7),
          _buildUrgentRow(theme, palette, visibleUrgent[i]),
        ],
      ],
    );
  }

  Widget _buildUrgentRow(ThemeData theme, EduStudioPalette palette, EduFsrsUrgentItem item) {
    final spineColor = eduSubjectSpineColorFor(item.card.subject, dark: palette.isDark);
    final retentionPct = (item.retrievability * 100).round();
    final isDropped = item.retrievability < snapshot.alertThreshold;
    final cueColor = isDropped ? palette.teacherRed : (palette.isDark ? palette.amber : palette.onAmberContainer);
    final countdownText = item.countdownLabel(threshold: snapshot.alertThreshold);

    return Material(
      color: palette.surfaceLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: urgentItemKey(item.card.key),
        onTap: onSelectCard != null ? () => onSelectCard!(item.card) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDropped ? palette.teacherRed.withValues(alpha: 0.35) : palette.hairline,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 30,
                decoration: BoxDecoration(color: spineColor, borderRadius: BorderRadius.circular(999)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item.card.subject} · ${item.card.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      countdownText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cueColor,
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isDropped ? palette.teacherRedContainer : palette.amberContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$retentionPct%',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isDropped ? palette.onTeacherRedContainer : palette.onAmberContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(AppIcons.disclosure, size: 14, color: palette.inkTertiary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMicroRetestCta(ThemeData theme, EduStudioPalette palette, {required bool fullWidth}) {
    final targets = _ctaTargets();
    final enabled = onStartMicroRetest != null && targets.isNotEmpty;

    final button = Material(
      color: enabled ? palette.accent : palette.surfaceHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: microRetestCtaKey,
        onTap: enabled ? () => onStartMicroRetest!(targets) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(AppIcons.running, size: 15, color: enabled ? palette.onAccent : palette.inkDisabled),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '90秒闭卷保鲜',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: enabled ? palette.onAccent : palette.inkDisabled,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
              if (targets.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: (enabled ? palette.onAccent : palette.inkDisabled).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${targets.length}题',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: enabled ? palette.onAccent : palette.inkDisabled,
                      fontWeight: FontWeight.w600,
                      fontSize: 10.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return fullWidth ? SizedBox(width: double.infinity, child: button) : button;
  }
}

class _RetentionRingPainter extends CustomPainter {
  const _RetentionRingPainter({
    required this.retention,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double retention;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.max(1.0, (math.min(size.width, size.height) - strokeWidth) / 2);
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    final clamped = retention.clamp(0.0, 1.0);
    if (clamped <= 0.0) return;

    final sweep = 2 * math.pi * clamped;
    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -math.pi / 2, sweep, false, activePaint);
  }

  @override
  bool shouldRepaint(_RetentionRingPainter oldDelegate) =>
      oldDelegate.retention != retention ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _RetentionSparklinePainter extends CustomPainter {
  const _RetentionSparklinePainter({
    required this.points,
    required this.threshold,
    required this.lineColor,
    required this.warningColor,
    required this.thresholdColor,
    required this.fillTopColor,
    required this.fillBottomColor,
    required this.gridColor,
  });

  final List<EduFsrsForecastPoint> points;
  final double threshold;
  final Color lineColor;
  final Color warningColor;
  final Color thresholdColor;
  final Color fillTopColor;
  final Color fillBottomColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const topPad = 4.0;
    const bottomPad = 4.0;
    final chartHeight = math.max(1.0, size.height - topPad - bottomPad);

    double yFor(double retention) => topPad + (1.0 - retention.clamp(0.0, 1.0)) * chartHeight;

    // Subtle bottom baseline.
    final basePaint = Paint()
      ..color = gridColor.withValues(alpha: 0.65)
      ..strokeWidth = 0.75;
    canvas.drawLine(Offset(0, size.height - bottomPad), Offset(size.width, size.height - bottomPad), basePaint);

    // Dashed alert threshold line (default 85%).
    final thresholdY = yFor(threshold);
    final dashPaint = Paint()
      ..color = thresholdColor
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    const dashWidth = 4.0;
    const dashGap = 3.0;
    var x = 0.0;
    while (x < size.width) {
      final endX = math.min(x + dashWidth, size.width);
      canvas.drawLine(Offset(x, thresholdY), Offset(endX, thresholdY), dashPaint);
      x += dashWidth + dashGap;
    }

    if (points.isEmpty) return;

    final count = points.length;
    final coords = <Offset>[
      for (var i = 0; i < count; i++)
        Offset(count == 1 ? size.width / 2 : (i / (count - 1)) * size.width, yFor(points[i].projectedRetention)),
    ];

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 1; i < coords.length; i++) {
      final prev = coords[i - 1];
      final curr = coords[i];
      final midX = (prev.dx + curr.dx) / 2;
      linePath.cubicTo(midX, prev.dy, midX, curr.dy, curr.dx, curr.dy);
    }

    final fillPath = Path.from(linePath)
      ..lineTo(coords.last.dx, size.height - bottomPad)
      ..lineTo(coords.first.dx, size.height - bottomPad)
      ..close();
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [fillTopColor, fillBottomColor],
      ).createShader(Rect.fromLTWH(0, topPad, size.width, chartHeight));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);

    // Highlight endpoints and any point dipping below threshold.
    for (var i = 0; i < coords.length; i++) {
      final below = points[i].projectedRetention < threshold;
      if (i == 0 || i == coords.length - 1 || below) {
        final dotPaint = Paint()..color = below ? warningColor : lineColor;
        canvas.drawCircle(coords[i], below ? 2.6 : 2.3, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_RetentionSparklinePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.threshold != threshold ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.warningColor != warningColor ||
      oldDelegate.thresholdColor != thresholdColor;
}
