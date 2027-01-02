part of 'edu_source_viewer_sheet.dart';

class _SourceQuestionCard extends StatelessWidget {
  const _SourceQuestionCard({
    required this.question,
    required this.visible,
    required this.viewed,
    required this.failed,
    required this.onToggle,
  });

  final EduParsedQuestion question;
  final bool visible;
  final bool viewed;
  final bool failed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = _SourcePaperPalette.of(context);
    final text = Theme.of(context).textTheme;
    final l10n = context.l10n;
    return Container(
      margin: const EdgeInsets.only(top: AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.pageBg,
        shape: AppShape.outlined(visible ? palette.highlightBannerBorder : palette.pageBorder, radius: AppShape.lg),
      ),
      padding: const EdgeInsets.all(AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.eduSourceTitle(question.numberLabel), style: text.titleSmall?.copyWith(color: palette.ink)),
              Text(question.pageLabel, style: text.labelSmall?.copyWith(color: palette.mutedInk)),
              if (viewed) Text(l10n.eduSourceSaved, style: text.labelSmall?.copyWith(color: palette.highlightInk)),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          SelectableText(
            question.buildStudentPrompt(),
            style: text.bodyMedium?.copyWith(color: palette.ink, height: 1.6),
          ),
          if (question.hasMaskedSolution) ...[
            if (visible) ...[
              Divider(height: AppSpace.xl, color: palette.hairline),
              SelectableText(
                [
                  ?question.maskedAnswer,
                  if (question.maskedExplanation case final explanation?) l10n.eduSourceExplanation(explanation),
                ].join('\n'),
                style: text.bodyMedium?.copyWith(color: palette.highlightInk, height: 1.6),
              ),
            ],
            if (failed)
              Semantics(
                liveRegion: true,
                child: Text(
                  l10n.eduSourceSaveFailed,
                  style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onToggle,
                style: TextButton.styleFrom(foregroundColor: palette.highlightInk),
                icon: Icon(visible ? AppIcons.hideSecret : AppIcons.showSecret, size: 16),
                label: Text(visible ? l10n.eduSourceHide : l10n.eduSourceRevealOne(question.numberLabel)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Non-breaking 1-tap past-paper mock exam entry banner exported from
/// `edu_source_viewer_sheet.dart`. Displays question/point/verified-key counts
/// and invokes [onStartMockExam] to open the timed closed-book arena.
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
    final palette = _SourcePaperPalette.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    var verifiedCount = 0;
    var explicitPoints = 0.0;
    var hasExplicitPoints = false;
    for (final q in questions) {
      if (q.answerStatus == EduAnswerStatus.verified && (q.maskedAnswer?.trim().isNotEmpty ?? false)) {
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
        color: palette.pageBg,
        shape: AppShape.outlined(palette.highlightBannerBorder, radius: AppShape.lg),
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
                  color: palette.highlightBannerBg,
                  shape: AppShape.outlined(palette.highlightBannerBorder, radius: AppShape.sm),
                ),
                child: Icon(AppIcons.commandTimeout, size: 18, color: palette.highlightInk),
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
                        color: palette.mutedInk,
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
                  Icon(AppIcons.lock, size: 13, color: palette.faithfulInk),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      subject != null && subject!.trim().isNotEmpty ? '${subject!.trim()} · 离线计时判分' : '离线计时判分',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.faithfulInk,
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
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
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

/// Compact clickable chip to launch a timed mock exam from a past-paper header.
class EduPaperMockExamActionChip extends StatelessWidget {
  const EduPaperMockExamActionChip({
    super.key,
    required this.questionCount,
    required this.onTap,
    this.label = '限时模考',
  });

  static const Key chipKey = ValueKey<String>('edu_paper_mock_exam_action_chip');

  final int questionCount;
  final VoidCallback? onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    if (questionCount <= 0) return const SizedBox.shrink();
    final palette = _SourcePaperPalette.of(context);
    return Semantics(
      button: onTap != null,
      label: '$label（$questionCount 题）',
      child: Material(
        key: chipKey,
        color: palette.badgeFill,
        shape: AppShape.outlined(palette.badgeBorder, radius: AppShape.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.commandTimeout, size: 14, color: palette.badgeInk),
                const SizedBox(width: 5),
                Text(
                  '$label · $questionCount 题',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: palette.badgeInk,
                    fontWeight: FontWeight.w600,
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
