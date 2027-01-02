import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/edu_edition.dart';
import '../../state/edu_onboarding_state.dart';
import '../common/fade_in.dart';
import '../edu/edu_studio_tokens.dart';
import '../fx/metal/metal_text.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_onboarding_sandbox.dart';
import 'onboarding_scaffold.dart';
import 'usage_notice_row.dart';

/// First screen on a fresh install: mostly empty space, the brand mark easing
/// in, one sentence and one button. Over the button, the one thing everyone
/// is told on first run: anonymous usage statistics, with their switch. The
/// slogan sits quietly at the bottom.
class WelcomePage extends ConsumerWidget {
  const WelcomePage({super.key, required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final edu = ref.watch(eduEditionProvider);
    final english = Localizations.localeOf(context).languageCode == 'en';
    final studio = edu ? EduStudioPalette.of(context) : null;
    return OnboardingScaffold(
      children: [
        Spacer(flex: edu ? 3 : 5),
        const Center(child: _BrandArrival()),
        SizedBox(height: edu ? 24 : 36),
        FadeSlideIn(
          delay: const Duration(milliseconds: 180),
          // Letter spacing also trails the last letter: pad the leading side
          // by the same amount so the word sits on the centre line.
          child: Padding(
            padding: const EdgeInsets.only(left: 3),
            child: Text(
              AppInfo.wordmark,
              textAlign: TextAlign.center,
              style: AppType.wordmark(
                size: 15,
                color: studio?.inkTertiary ?? colors.textTertiary,
              ).copyWith(letterSpacing: 3),
            ),
          ),
        ),
        if (edu) ...[
          const SizedBox(height: 6),
          FadeSlideIn(
            delay: const Duration(milliseconds: 200),
            child: Text(
              english ? 'Personal Study Studio' : '私人互动自习室',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: studio!.accent,
                letterSpacing: english ? 0.6 : 1.4,
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        FadeSlideIn(
          delay: const Duration(milliseconds: 220),
          // The one metal word on this page (Libraries.dev Metal).
          child: MetalText(
            edu ? l10n.eduWelcomeTagline : l10n.shellWelcomeMessage,
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall?.copyWith(height: 1.35),
          ),
        ),
        if (edu) ...[
          const SizedBox(height: 20),
          FadeSlideIn(
            delay: const Duration(milliseconds: 250),
            child: _EduStudioHighlights(english: english, palette: studio!),
          ),
          const SizedBox(height: 14),
          FadeSlideIn(
            delay: const Duration(milliseconds: 265),
            child: _EduWelcomeLivePreview(english: english, palette: studio),
          ),
        ],
        Spacer(flex: edu ? 3 : 6),
        const FadeSlideIn(delay: Duration(milliseconds: 280), child: UsageNoticeRow()),
        const SizedBox(height: 20),
        FadeSlideIn(
          delay: const Duration(milliseconds: 320),
          child: FilledButton(onPressed: onStart, child: Text(l10n.shellGetStarted)),
        ),
        const SizedBox(height: 16),
        Text(
          edu ? l10n.eduAppSlogan : AppInfo.slogan,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
        ),
      ],
    );
  }
}

/// Expandable 10-second offline sandbox embedded on DSH-EDU WelcomePage.
/// Expands automatically on roomy screens and starts as a calm 1-tap studio
/// pill on ultra-compact / large-font viewports so 320dp @ 2x never overflows.
class _EduWelcomeLivePreview extends ConsumerStatefulWidget {
  const _EduWelcomeLivePreview({required this.english, required this.palette});

  final bool english;
  final EduStudioPalette palette;

  @override
  ConsumerState<_EduWelcomeLivePreview> createState() => _EduWelcomeLivePreviewState();
}

class _EduWelcomeLivePreviewState extends ConsumerState<_EduWelcomeLivePreview> {
  bool? _expandedOverride;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final roomy = size.width >= 380 && size.height >= 720 && textScale <= 1.3;
    final expanded = _expandedOverride ?? roomy;
    final theme = Theme.of(context);
    final palette = widget.palette;

    if (!expanded) {
      return OutlinedButton.icon(
        key: const ValueKey('edu-welcome-try-sandbox'),
        onPressed: () => setState(() => _expandedOverride = true),
        icon: Icon(AppIcons.write, size: 15, color: palette.accent),
        label: Text(
          widget.english ? 'Try 10s interactive board preview' : '先试 10 秒：活体公式 / 笔迹规整 / 逐行查错',
          style: theme.textTheme.labelMedium?.copyWith(color: palette.ink),
        ),
      );
    }

    return EduOnboardingSandbox(
      compact: true,
      english: widget.english,
      onInteracted: (toyId) => unawaited(
        ref.read(eduOnboardingProvider.notifier).recordSandboxInteraction(toyId),
      ),
    );
  }
}

/// Three quiet personal-tutor studio pillars shown only on DSH-EDU first run.
class _EduStudioHighlights extends StatelessWidget {
  const _EduStudioHighlights({required this.english, required this.palette});

  final bool english;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = english
        ? const [
            (
              AppIcons.write,
              0,
              'Interactive whiteboard tutoring',
              'Live step-by-step derivations — circle any line to ask',
            ),
            (
              AppIcons.document,
              1,
              'Original pages, answers covered',
              'Import exams or slides with space to think first',
            ),
            (
              AppIcons.verified,
              2,
              'Honest independent retesting',
              'Separate assisted steps from mastery on fresh variants',
            ),
          ]
        : const [
            (AppIcons.write, 0, '互动白板边写边讲', '概念直觉与公式推导逐步板书，随时圈画追问'),
            (AppIcons.document, 1, '原卷导入遮答案', '贴题或拍讲义先留思考位，查完原页随时可走'),
            (AppIcons.verified, 2, '闭卷换题复测', '看过提示的不凑数，换一道新题独立做对才算过'),
          ];

    return DecoratedBox(
      key: const ValueKey('edu-welcome-highlights'),
      decoration: ShapeDecoration(
        color: palette.isDark
            ? palette.card.withValues(alpha: 0.78)
            : palette.card.withValues(alpha: 0.88),
        shape: AppShape.outlined(palette.hairline, radius: AppShape.md, width: 0.75),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Divider(height: 1, thickness: 0.5, color: palette.hairline),
                ),
              _EduHighlightRow(
                icon: items[i].$1,
                tint: eduSubjectSpineColor(items[i].$2, dark: palette.isDark),
                title: items[i].$3,
                subtitle: items[i].$4,
                palette: palette,
                theme: theme,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EduHighlightRow extends StatelessWidget {
  const _EduHighlightRow({
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.theme,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final EduStudioPalette palette;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: tint.withValues(alpha: palette.isDark ? 0.18 : 0.12),
              shape: Squircle.border(AppShape.sm),
            ),
            child: SizedBox.square(
              dimension: 28,
              child: Icon(icon, size: 15, color: tint),
            ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, height: 1.35),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.45),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The brand mark (the colour glyph) over a soft glow, easing in (fade + a slight
/// grow) the first time the page shows. Still under reduced motion.
class _BrandArrival extends StatefulWidget {
  const _BrandArrival();

  @override
  State<_BrandArrival> createState() => _BrandArrivalState();
}

class _BrandArrivalState extends State<_BrandArrival> with SingleTickerProviderStateMixin {
  late final AnimationController _arrive = AnimationController(vsync: this, duration: AppMotion.slow);
  late final Animation<double> _curve = CurvedAnimation(parent: _arrive, curve: AppMotion.enter);

  static const _mark = 60.0;
  static const _glow = 220.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _arrive.value = 1;
    } else if (_arrive.isDismissed) {
      _arrive.forward();
    }
  }

  @override
  void dispose() {
    _arrive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return SizedBox(
      // Layout keeps the mark's size; the glow spills around it unclipped.
      width: _mark * BrandMark.aspect,
      height: _mark,
      child: AnimatedBuilder(
        animation: _curve,
        builder: (context, child) => Opacity(
          opacity: _curve.value,
          child: Transform.scale(scale: 0.92 + 0.08 * _curve.value, child: child),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              // The glow centres on the glyph's visual centre, not its box.
              child: Transform.translate(
                offset: -BrandMark.opticalShift(_mark),
                child: OverflowBox(
                  maxWidth: _glow,
                  maxHeight: _glow,
                  child: IgnorePointer(
                    child: SizedBox.square(
                      dimension: _glow,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              scheme.primary.withValues(alpha: dark ? 0.22 : 0.16),
                              scheme.primary.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const BrandMark(size: _mark),
          ],
        ),
      ),
    );
  }
}
