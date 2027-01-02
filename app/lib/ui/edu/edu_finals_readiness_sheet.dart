// Multi-subject Finals Week Readiness Dashboard sheet for DSH-EDU.
// Presents subjects sorted by nearest exam countdown, honest FSRS-5 `R(t_exam)`
// retention gauges, strict `仅听过/看过` vs `闭卷独立过` breakdowns, cross-lesson
// repeat-slip spotlights, 1-tap exam-date setting, and 1-tap 90-second closed-book
// micro-retest launch (compatible with EduMicroRetestSheet).

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_store.dart' show eduBookshelfProvider;
import '../../edu/edu_fsrs_scheduler.dart';
import '../../edu/edu_fsrs_store.dart';
import '../../edu/edu_micro_retest_queue.dart';
import '../../state/edu_fsrs_state.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'edu_exam_date_picker_dialog.dart';
import 'edu_studio_tokens.dart';

/// Adapts prioritized [EduFsrsCardState] targets (plus optional persisted
/// [EduFsrsRecord] metadata) into [EduMicroRetestItem] cards ready for
/// `showEduMicroRetestSheet` without leaking reference answers.
List<EduMicroRetestItem> buildMicroRetestItemsFromFsrs(
  List<EduFsrsCardState> cards, {
  Map<String, EduFsrsRecord> records = const {},
  Map<String, DateTime> subjectExamDates = const {},
  DateTime? now,
}) {
  final effectiveNow = (now ?? DateTime.now()).toUtc();
  return List<EduMicroRetestItem>.unmodifiable([
    for (final card in cards)
      () {
        final record = records[card.key];
        final mistakeMap = <EduMistakeCategory, int>{};
        if (record != null) {
          for (final entry in record.mistakeCounts.entries) {
            final category = EduMistakeCategory.tryParse(entry.key);
            if (category != null && entry.value > 0) {
              mistakeMap[category] = (mistakeMap[category] ?? 0) + entry.value;
            }
          }
        }
        return EduMicroRetestItem(
          id: card.key,
          subject: card.subject,
          topic: card.title,
          prompt: '请闭卷复现「${card.subject} · ${card.title}」的核心推导与关键边界条件，独立完成后再核验。',
          dueAt: recommendedReviewBeforeExam(
            card,
            now: effectiveNow,
            examDate: subjectExamDates[card.subject],
          ),
          lastReviewedAt: card.lastReviewedAt,
          pastAttempts: card.reps,
          pastMistakes: math.max(card.lapses, record?.recentWrongs ?? 0),
          pastMistakeCounts: mistakeMap,
          masteryScore: card.retrievabilityAt(effectiveNow),
        );
      }(),
  ]);
}

/// Opens the multi-subject Finals Week Readiness Dashboard using [showAppSheet].
Future<void> showEduFinalsReadinessSheet(
  BuildContext context, {
  ValueChanged<List<EduFsrsCardState>>? onStartMicroRetest,
  ValueChanged<List<EduMicroRetestItem>>? onStartMicroRetestItems,
  ValueChanged<EduFsrsRecord>? onPracticeRepeatSlip,
  ValueChanged<EduFsrsCardState>? onSelectCard,
  Future<void> Function(String subjectId, String subjectName, String? examDateIso)? onExamDateChanged,
  DateTime? now,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  heightFactor: 0.88,
  builder: (sheetContext) => EduFinalsReadinessSheet(
    onStartMicroRetest: onStartMicroRetest,
    onStartMicroRetestItems: onStartMicroRetestItems,
    onPracticeRepeatSlip: onPracticeRepeatSlip,
    onSelectCard: onSelectCard,
    onExamDateChanged: onExamDateChanged,
    onClose: () => Navigator.of(sheetContext).maybePop(),
    now: now,
  ),
);

/// Calm Academic Studio multi-subject Finals Week Readiness Dashboard.
class EduFinalsReadinessSheet extends ConsumerWidget {
  const EduFinalsReadinessSheet({
    super.key,
    this.onStartMicroRetest,
    this.onStartMicroRetestItems,
    this.onPracticeRepeatSlip,
    this.onSelectCard,
    this.onExamDateChanged,
    this.onClose,
    this.now,
  });

  static const sheetKey = ValueKey<String>('edu_finals_readiness_sheet');
  static const emptyStateKey = ValueKey<String>('edu_finals_readiness_empty');
  static const summaryStripKey = ValueKey<String>('edu_finals_readiness_summary');
  static const repeatSlipSpotlightKey = ValueKey<String>('edu_finals_readiness_repeat_slips');
  static const startMicroRetestCtaKey = ValueKey<String>('edu_finals_readiness_start_micro_retest');

  static ValueKey<String> subjectCardKey(String idOrName) =>
      ValueKey<String>('edu_finals_subject_$idOrName');
  static ValueKey<String> setExamDateButtonKey(String idOrName) =>
      ValueKey<String>('edu_finals_set_exam_date_$idOrName');
  static ValueKey<String> subjectRetestButtonKey(String idOrName) =>
      ValueKey<String>('edu_finals_subject_retest_$idOrName');
  static ValueKey<String> repeatSlipRowKey(String itemKey) =>
      ValueKey<String>('edu_finals_repeat_slip_$itemKey');

  final ValueChanged<List<EduFsrsCardState>>? onStartMicroRetest;
  final ValueChanged<List<EduMicroRetestItem>>? onStartMicroRetestItems;
  final ValueChanged<EduFsrsRecord>? onPracticeRepeatSlip;
  final ValueChanged<EduFsrsCardState>? onSelectCard;
  final Future<void> Function(String subjectId, String subjectName, String? examDateIso)? onExamDateChanged;
  final VoidCallback? onClose;

  /// Optional reference clock passed into [EduExamDatePickerDialog] and
  /// snapshot projection for deterministic tests.
  final DateTime? now;

  bool get _hasMicroRetestHandler => onStartMicroRetest != null || onStartMicroRetestItems != null;

  List<EduFsrsCardState> _prioritizedTargets(
    EduFinalsReadinessSnapshot readiness, {
    int maxCards = 6,
  }) {
    final ordered = <EduFsrsCardState>[];
    final seen = <String>{};
    for (final slip in readiness.escalatedSlips) {
      if (ordered.length >= maxCards) break;
      if (seen.add(slip.key)) ordered.add(slip.toCardState());
    }
    for (final card in readiness.radar.urgentCards) {
      if (ordered.length >= maxCards) break;
      if (seen.add(card.key)) ordered.add(card);
    }
    if (ordered.isEmpty) {
      for (final item in readiness.radar.reviewQueue) {
        if (ordered.length >= maxCards) break;
        if (seen.add(item.card.key)) ordered.add(item.card);
      }
    }
    return List<EduFsrsCardState>.unmodifiable(ordered);
  }

  void _launchMicroRetest(
    List<EduFsrsCardState> targets,
    Map<String, EduFsrsRecord> records,
    Map<String, DateTime> subjectExamDates,
    DateTime effectiveNow,
  ) {
    if (targets.isEmpty) return;
    onStartMicroRetest?.call(targets);
    onStartMicroRetestItems?.call(
      buildMicroRetestItemsFromFsrs(
        targets,
        records: records,
        subjectExamDates: subjectExamDates,
        now: effectiveNow,
      ),
    );
  }

  Future<void> _handleSetExamDate(
    BuildContext context,
    WidgetRef ref,
    EduSubjectFinalsReadiness subject,
    DateTime effectiveNow,
  ) async {
    final picked = await showEduExamDatePickerDialog(
      context,
      subjectName: subject.subjectName,
      initialExamDateIso: subject.examDateIso,
      now: effectiveNow,
    );
    if (picked == null || !context.mounted) return;
    final normalized = picked.trim().isEmpty ? null : picked.trim();
    if (onExamDateChanged != null) {
      await onExamDateChanged!(subject.subjectId ?? subject.subjectName, subject.subjectName, normalized);
      return;
    }
    final notifier = ref.read(eduBookshelfProvider.notifier);
    if (subject.subjectId != null) {
      await notifier.setExamDate(subject.subjectId!, picked);
    } else if (normalized != null) {
      await notifier.ensureSubject(subject.subjectName, examDateIso: normalized);
    }
  }

  Color _toneForRetention(double retention, EduStudioPalette palette) {
    if (retention >= EduFsrsScheduler.defaultAlertThreshold) return palette.mastery;
    if (retention >= 0.70) return palette.amber;
    return palette.teacherRed;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fsrsState = ref.watch(eduFsrsStateProvider);
    final notifier = ref.read(eduFsrsStateProvider.notifier);
    final effectiveNow = now ?? ref.read(eduFsrsClockProvider)();
    final readiness = notifier.overallFinalsRadar(now: effectiveNow);

    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final targets = _prioritizedTargets(readiness);
    final subjectExamDates = <String, DateTime>{
      ...fsrsState.subjectExamDates,
      for (final s in readiness.subjects)
        if (s.examInstantUtc != null) s.subjectName: s.examInstantUtc!,
    };

    return SafeArea(
      key: sheetKey,
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 10, 12, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: BoxDecoration(
                    color: palette.accentContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(AppIcons.school, size: 18, color: palette.onAccentContainer),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '期末复习准备度',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: palette.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '按最近考期排序 · 基于 FSRS-5 记忆留存与闭卷验真，不虚报估分',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: onClose ?? () => Navigator.of(context).maybePop(),
                  icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.hairline),
          Expanded(
            child: readiness.isEmpty
                ? _buildEmptyState(theme, palette)
                : ListView(
                    padding: const EdgeInsets.fromLTRB(kSheetGutter, 14, kSheetGutter, 16),
                    children: [
                      _buildSummaryStrip(theme, palette, readiness),
                      if (readiness.escalatedSlips.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _buildRepeatSlipSpotlight(theme, palette, readiness.escalatedSlips),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Icon(AppIcons.calendar, size: 14, color: palette.inkSecondary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '各科考期与留存雷达',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: palette.inkSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${readiness.subjects.length} 科',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inkTertiary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      for (var i = 0; i < readiness.subjects.length; i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        _buildSubjectCard(
                          context,
                          ref,
                          theme,
                          palette,
                          readiness.subjects[i],
                          fsrsState.records,
                          subjectExamDates,
                          effectiveNow,
                        ),
                      ],
                    ],
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 10, kSheetGutter, 14),
            decoration: BoxDecoration(
              color: palette.card,
              border: Border(top: BorderSide(color: palette.hairline, width: 0.8)),
            ),
            child: _buildPrimaryCta(theme, palette, targets, fsrsState.records, subjectExamDates, effectiveNow),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, EduStudioPalette palette) {
    return SingleChildScrollView(
      key: emptyStateKey,
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: palette.surfaceLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.hairline, width: 0.85),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.sessionDetails, size: 28, color: palette.accent),
              const SizedBox(height: 10),
              Text(
                '暂无期末追踪记录',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '在书架添加科目并设置考期，或完成首道闭卷复测后，这里会按考期迫近程度展示各科 FSRS-5 考前留存与反复错题警戒。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryStrip(
    ThemeData theme,
    EduStudioPalette palette,
    EduFinalsReadinessSnapshot readiness,
  ) {
    final hasExamRetention = readiness.avgExamRetention != null;
    final displayRetention = readiness.avgExamRetention ?? readiness.avgCurrentRetention;
    final retentionPct = readiness.totalItems > 0 ? '${(displayRetention * 100).round()}%' : '--';
    final retentionTone = readiness.totalItems > 0
        ? _toneForRetention(displayRetention, palette)
        : palette.inkTertiary;

    return Container(
      key: summaryStripKey,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.hairline, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 310;
              final tiles = [
                _SummaryMetricTile(
                  label: hasExamRetention ? '考前留存 R(t_exam)' : '当前记忆留存',
                  value: retentionPct,
                  caption: hasExamRetention ? '按已设考期测算' : '设考期后测算考前留存',
                  valueColor: retentionTone,
                  palette: palette,
                ),
                _SummaryMetricTile(
                  label: '闭卷独立过',
                  value: '${readiness.independentPassCount}',
                  caption: '零提示闭卷通过',
                  valueColor: palette.mastery,
                  palette: palette,
                ),
                _SummaryMetricTile(
                  label: '仅听过/看过',
                  value: '${readiness.viewedOnlyCount}',
                  caption: '受助或看答案未验真',
                  valueColor: palette.isDark ? palette.amber : palette.onAmberContainer,
                  palette: palette,
                ),
              ];
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      tiles[i],
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  for (var i = 0; i < tiles.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: tiles[i]),
                  ],
                ],
              );
            },
          ),
          if (readiness.totalItems > 0) ...[
            const SizedBox(height: 12),
            _HonestyBreakdownBar(
              independentPassCount: readiness.independentPassCount,
              viewedOnlyCount: readiness.viewedOnlyCount,
              needsConsolidationCount: readiness.needsConsolidationCount,
              palette: palette,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _LegendDot(
                  color: palette.mastery,
                  label: '闭卷独立过 ${readiness.independentPassCount}',
                  palette: palette,
                ),
                _LegendDot(
                  color: palette.amber,
                  label: '仅听过/看过 ${readiness.viewedOnlyCount}',
                  palette: palette,
                ),
                if (readiness.needsConsolidationCount > 0)
                  _LegendDot(
                    color: palette.teacherRed,
                    label: '待巩固 ${readiness.needsConsolidationCount}',
                    palette: palette,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRepeatSlipSpotlight(
    ThemeData theme,
    EduStudioPalette palette,
    List<EduFsrsRecord> slips,
  ) {
    final visible = slips.take(5).toList(growable: false);
    return Container(
      key: repeatSlipSpotlightKey,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.teacherRedContainer.withValues(alpha: palette.isDark ? 0.52 : 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.teacherRed.withValues(alpha: 0.45), width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.warning, size: 16, color: palette.teacherRed),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '反复错题警戒 · 需 2 道新题独立验真',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: palette.onTeacherRedContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: palette.teacherRed.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${slips.length} 处',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.onTeacherRedContainer,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0) const SizedBox(height: 7),
            _buildRepeatSlipRow(theme, palette, visible[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildRepeatSlipRow(
    ThemeData theme,
    EduStudioPalette palette,
    EduFsrsRecord record,
  ) {
    final settled = record.settledFreshQuestionIds.length;
    final spineColor = eduSubjectSpineColorFor(record.subject, dark: palette.isDark);
    final tapHandler = onPracticeRepeatSlip != null
        ? () => onPracticeRepeatSlip!(record)
        : (onSelectCard != null ? () => onSelectCard!(record.toCardState()) : null);

    return Material(
      color: palette.card.withValues(alpha: palette.isDark ? 0.86 : 0.94),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: repeatSlipRowKey(record.key),
        onTap: tapHandler,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 28,
                decoration: BoxDecoration(
                  color: spineColor,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${record.subject} · ${record.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '近期错 ${record.recentWrongs} 次 · 已过新题 $settled/$eduFsrsRepeatSlipClearVariants',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.teacherRed,
                        fontSize: 11,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var step = 0; step < eduFsrsRepeatSlipClearVariants; step++) ...[
                    if (step > 0) const SizedBox(width: 4),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: step < settled ? palette.mastery : palette.surfaceHighest,
                        border: Border.all(
                          color: step < settled ? palette.mastery : palette.teacherRed.withValues(alpha: 0.45),
                          width: 1,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (tapHandler != null) ...[
                const SizedBox(width: 4),
                Icon(AppIcons.disclosure, size: 14, color: palette.inkTertiary),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubjectCard(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    EduStudioPalette palette,
    EduSubjectFinalsReadiness subject,
    Map<String, EduFsrsRecord> records,
    Map<String, DateTime> subjectExamDates,
    DateTime effectiveNow,
  ) {
    final keyToken = subject.subjectId ?? subject.subjectName;
    final spineColor = subject.accentIndex != null
        ? eduSubjectSpineColor(subject.accentIndex!, dark: palette.isDark)
        : eduSubjectSpineColorFor(subject.subjectName, dark: palette.isDark);
    final countdownText = formatEduExamCountdownLabel(subject.daysUntilExam);
    final isUrgentCountdown = subject.hasUpcomingExam && subject.daysUntilExam != null && subject.daysUntilExam! <= 7;
    final gaugeValue = subject.avgExamRetention ?? subject.currentRetention;
    final gaugeTone = subject.totalItems > 0 ? _toneForRetention(gaugeValue, palette) : palette.inkDisabled;
    final subjectTargetSeen = <String>{};
    final subjectTargets = <EduFsrsCardState>[
      for (final slip in subject.escalatedSlips)
        if (subjectTargetSeen.add(slip.key)) slip.toCardState(subjectOverride: subject.subjectName),
      for (final card in subject.radar.urgentCards)
        if (subjectTargetSeen.add(card.key)) card,
      if (subjectTargetSeen.isEmpty)
        for (final item in subject.radar.reviewQueue.take(4))
          if (subjectTargetSeen.add(item.card.key)) item.card,
    ];

    return Container(
      key: subjectCardKey(keyToken),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: subject.escalatedCount > 0
              ? palette.teacherRed.withValues(alpha: 0.4)
              : palette.hairline,
          width: 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 4,
                height: 22,
                decoration: BoxDecoration(
                  color: spineColor,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subject.subjectName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isUrgentCountdown
                      ? palette.amberContainer
                      : (subject.hasUpcomingExam ? palette.accentContainer : palette.surfaceLow),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  countdownText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isUrgentCountdown
                        ? (palette.isDark ? palette.amber : palette.onAmberContainer)
                        : (subject.hasUpcomingExam ? palette.onAccentContainer : palette.inkSecondary),
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Material(
                color: palette.surfaceLow,
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: setExamDateButtonKey(keyToken),
                  onTap: () => _handleSetExamDate(context, ref, subject, effectiveNow),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: palette.hairline, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.calendar, size: 12, color: palette.accent),
                        const SizedBox(width: 4),
                        Text(
                          '设考期',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.accent,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  subject.totalItems == 0
                      ? '待首次闭卷测评'
                      : (subject.avgExamRetention != null
                          ? '考前留存 R(t_exam) ${(subject.avgExamRetention! * 100).round()}%'
                          : subject.isExamPast
                          ? '当前留存 ${(subject.currentRetention * 100).round()}% · 考试已过'
                          : '当前留存 ${(subject.currentRetention * 100).round()}% · 未设考期'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.inkSecondary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (subject.examDateIso != null && subject.examDateIso!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  subject.examDateIso!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: palette.inkTertiary,
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: subject.totalItems > 0 ? gaugeValue.clamp(0.0, 1.0) : 0.0,
              minHeight: 7,
              backgroundColor: palette.surfaceHigh,
              valueColor: AlwaysStoppedAnimation<Color>(gaugeTone),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusTag(
                icon: AppIcons.verified,
                label: '闭卷独立过 ${subject.independentPassCount}',
                fg: palette.onMasteryContainer,
                bg: palette.masteryContainer,
              ),
              _StatusTag(
                icon: AppIcons.preview,
                label: '仅听过/看过 ${subject.viewedOnlyCount}',
                fg: palette.onAmberContainer,
                bg: palette.amberContainer,
              ),
              if (subject.escalatedCount > 0)
                _StatusTag(
                  icon: AppIcons.warning,
                  label: '反复错 ${subject.escalatedCount} 处',
                  fg: palette.onTeacherRedContainer,
                  bg: palette.teacherRedContainer,
                ),
              if (_hasMicroRetestHandler && subjectTargets.isNotEmpty)
                Material(
                  color: palette.accentContainer,
                  borderRadius: BorderRadius.circular(999),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: subjectRetestButtonKey(keyToken),
                    onTap: () => _launchMicroRetest(subjectTargets, records, subjectExamDates, effectiveNow),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.running, size: 12, color: palette.onAccentContainer),
                          const SizedBox(width: 4),
                          Text(
                            '保鲜本课',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.onAccentContainer,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryCta(
    ThemeData theme,
    EduStudioPalette palette,
    List<EduFsrsCardState> targets,
    Map<String, EduFsrsRecord> records,
    Map<String, DateTime> subjectExamDates,
    DateTime effectiveNow,
  ) {
    final enabled = _hasMicroRetestHandler && targets.isNotEmpty;
    return Material(
      color: enabled ? palette.accent : palette.surfaceHigh,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: startMicroRetestCtaKey,
        onTap: enabled ? () => _launchMicroRetest(targets, records, subjectExamDates, effectiveNow) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(AppIcons.running, size: 16, color: enabled ? palette.onAccent : palette.inkDisabled),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '开始 90 秒闭卷保鲜',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: enabled ? palette.onAccent : palette.inkDisabled,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (targets.isNotEmpty) ...[
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (enabled ? palette.onAccent : palette.inkDisabled).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${targets.length} 题',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: enabled ? palette.onAccent : palette.inkDisabled,
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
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
  }
}

class _SummaryMetricTile extends StatelessWidget {
  const _SummaryMetricTile({
    required this.label,
    required this.value,
    required this.caption,
    required this.valueColor,
    required this.palette,
  });

  final String label;
  final String value;
  final String caption;
  final Color valueColor;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.inkSecondary,
              fontWeight: FontWeight.w600,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              color: valueColor,
              fontWeight: FontWeight.w800,
              fontSize: 21,
              height: 1.1,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.inkTertiary,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class _HonestyBreakdownBar extends StatelessWidget {
  const _HonestyBreakdownBar({
    required this.independentPassCount,
    required this.viewedOnlyCount,
    required this.needsConsolidationCount,
    required this.palette,
  });

  final int independentPassCount;
  final int viewedOnlyCount;
  final int needsConsolidationCount;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final total = independentPassCount + viewedOnlyCount + needsConsolidationCount;
    if (total <= 0) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 7,
        child: Row(
          children: [
            if (independentPassCount > 0)
              Expanded(flex: independentPassCount, child: ColoredBox(color: palette.mastery)),
            if (viewedOnlyCount > 0)
              Expanded(flex: viewedOnlyCount, child: ColoredBox(color: palette.amber)),
            if (needsConsolidationCount > 0)
              Expanded(flex: needsConsolidationCount, child: ColoredBox(color: palette.teacherRed)),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
    required this.palette,
  });

  final Color color;
  final String label;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.inkSecondary,
            fontSize: 11,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _StatusTag extends StatelessWidget {
  const _StatusTag({
    required this.icon,
    required this.label,
    required this.fg,
    required this.bg,
  });

  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
