// Standalone 1-tap past-paper mock exam launch banner built on public
// EduStudioPalette tokens (zero dependency on edu_source_viewer_sheet.dart or
// private _SourcePaperPalette so UI imports stay strictly acyclic).

import 'package:flutter/material.dart';

import '../../edu/edu_exam_splitter.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// 1-tap past-paper mock exam entry banner displaying question/point/verified-key
/// counts and invoking [onStartMockExam] to open the timed closed-book arena.
class EduPaperMockExamBanner extends StatelessWidget {
  const EduPaperMockExamBanner({
    super.key,
    required this.paperTitle,
    required this.questions,
    required this.onStartMockExam,
    this.subject,
    this.compact = false,
  });

  static const Key startButtonKey = ValueKey<String>('edu_paper_mock_exam_banner_start');

  final String paperTitle;
  final List<EduParsedQuestion> questions;
  final VoidCallback? onStartMockExam;
  final String? subject;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (questions.isEmpty) return const SizedBox.shrink();
    final palette = EduStudioPalette.of(context);
    final theme = Theme.of(context);

    var verifiedCount = 0;
    var explicitPoints = 0.0;
    var hasExplicitPoints = false;
    for (final q in questions) {
      if (q.hasVerifiedAnswer) {
        verifiedCount++;
      }
      final pts = q.points;
      if (pts != null && pts.isFinite && pts > 0) {
        hasExplicitPoints = true;
        explicitPoints += pts;
      }
    }

    final pointsLabel = hasExplicitPoints
        ? '${explicitPoints == explicitPoints.roundToDouble() ? explicitPoints.round() : explicitPoints.toStringAsFixed(1)} 分'
        : null;
    final metaParts = <String>[
      '${questions.length} 题',
      ?pointsLabel,
      if (verifiedCount > 0) '$verifiedCount 题含核验答案',
    ];

    return Container(
      margin: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.sm),
      padding: EdgeInsets.all(compact ? AppSpace.sm : AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(palette.amber.withValues(alpha: 0.45), radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpace.sm),
                decoration: ShapeDecoration(
                  color: palette.amberContainer,
                  shape: AppShape.outlined(palette.amber.withValues(alpha: 0.4), radius: AppShape.sm),
                ),
                child: Icon(AppIcons.commandTimeout, size: 18, color: palette.onAmberContainer),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      paperTitle.trim().isEmpty ? '往年卷限时闭卷模考' : '${paperTitle.trim()} · 闭卷模考',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${metaParts.join(' · ')} · 提交前隐藏答案，交卷后自动算分与定位丢分章节',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.inkSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.lock, size: 13, color: palette.mastery),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      subject != null && subject!.trim().isNotEmpty ? '${subject!.trim()} · 离线计时判分' : '离线计时判分',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.mastery,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              FilledButton.icon(
                key: startButtonKey,
                onPressed: onStartMockExam,
                icon: const Icon(AppIcons.play, size: 15),
                label: const Text('开始限时模考'),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
