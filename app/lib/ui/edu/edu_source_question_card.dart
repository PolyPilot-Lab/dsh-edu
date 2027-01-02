part of 'edu_source_viewer_sheet.dart';

class _SourceQuestionCard extends StatelessWidget {
  const _SourceQuestionCard({
    required this.question,
    required this.showPageLabel,
    required this.visible,
    required this.viewed,
    required this.failed,
    required this.onToggle,
  });

  final EduParsedQuestion question;
  final bool showPageLabel;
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
              if (showPageLabel) Text(question.pageLabel, style: text.labelSmall?.copyWith(color: palette.mutedInk)),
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
            if (!viewed && !failed) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                l10n.localeName == 'en' ? 'Only this question will count as viewed.' : '查看后只有本题算已看。',
                style: text.bodySmall?.copyWith(color: palette.mutedInk),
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
