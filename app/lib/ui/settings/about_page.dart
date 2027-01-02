// About DSH Go: app information, the original author and personal profiles,
// then the brand mark, slogan and unofficial-app disclaimer.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/easter_egg_state.dart';
import '../../state/edu_edition.dart';
import '../../state/star_prompt.dart' show starLinkOpenerProvider;
import '../../state/update_state.dart';
import '../edu/edu_studio_tokens.dart';
import '../shell/brand_mark.dart';
import '../shell/page_frame.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../update/update_tiles.dart';
import 'easter_egg_sheet.dart';
import 'settings_widgets.dart';
import 'stargazer_plaque.dart';

/// The installed version as the app shows it: `0.9.6 (10271234)`.
String installedVersionLabel(WidgetRef ref) {
  // What Android reports as installed (the compiled-in constant until it does).
  final installed = ref.watch(appUpdateProvider.select((s) => s.current));
  return installed.build == null ? installed.name : '${installed.name} (${installed.build})';
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final version = installedVersionLabel(ref);
    final edu = ref.watch(eduEditionProvider);
    final english = Localizations.localeOf(context).languageCode == 'en';
    return AppPage.list(
      title: edu ? l10n.eduAboutTitle : l10n.hubAbout,
      children: [
        if (edu) _EduStudioAboutCard(english: english) else const StargazerPlaqueCard(),
        SettingsSection(
          children: [
            SettingsTile(
              spot: Spots.version,
              value: Text(version, style: AppType.tabular(theme.textTheme.bodyMedium!)),
            ),
            if (!edu) const AppUpdateTiles(),
            if (!edu)
              SettingsTile(
                key: const ValueKey('settings-star'),
                spot: Spots.star,
                onTap: () => unawaited(
                  openStarProject(
                    ProviderScope.containerOf(context, listen: false),
                    ScaffoldMessenger.maybeOf(context),
                  ),
                ),
              ),
            SettingsTile(
              spot: Spots.licenses,
              onTap: () => showLicensePage(
                context: context,
                applicationName: AppInfo.name,
                applicationVersion: version,
                applicationIcon: const Padding(padding: EdgeInsets.all(12), child: BrandMark(size: 56, tile: true)),
                applicationLegalese: '${AppInfo.disclaimer}\nAGPL-3.0 · Upstream: ${AppInfo.upstreamRepo}',
              ),
            ),
          ],
        ),
        if (edu)
          SettingsSection(
            title: english ? 'Open source & upstream credits' : '开源项目与上游致谢',
            children: [
              _authorLink(
                context,
                ref,
                'about-edu-repo',
                english ? 'DSH-EDU open-source repository' : 'DSH-EDU 开源仓库',
                AppInfo.projectRepo,
                AppInfo.projectRepoUrl,
              ),
              _authorLink(
                context,
                ref,
                'about-upstream-dsh-go',
                english ? 'Built on DSH Go (AGPL-3.0)' : '基于 DSH Go（AGPL-3.0）',
                '${AppInfo.upstreamRepo} · @${AppInfo.author}',
                AppInfo.upstreamRepoUrl,
              ),
            ],
          )
        else
          SettingsSection(
            title: l10n.hubAboutAuthor,
            children: [
              const _AuthorKnockTile(),
              _authorLink(
                context,
                ref,
                'about-author-website',
                l10n.hubAboutWebsite,
                AppInfo.authorWebsiteHost,
                AppInfo.authorWebsiteUrl,
                onVisited: () => ref.read(easterEggProvider.notifier).markHorizonVisited(),
              ),
              _authorLink(
                context,
                ref,
                'about-author-bilibili',
                l10n.hubAboutBilibili,
                AppInfo.authorBilibiliName,
                AppInfo.authorBilibiliUrl,
              ),
              _authorLink(context, ref, 'about-author-x', l10n.hubAboutX, AppInfo.authorXHandle, AppInfo.authorXUrl),
              _authorLink(
                context,
                ref,
                'about-author-github',
                l10n.hubAboutGithub,
                '@${AppInfo.author}',
                AppInfo.authorGithubUrl,
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Column(
            children: [
              BrandMark(size: 18, color: colors.textDisabled),
              const SizedBox(height: 10),
              Text(
                edu ? l10n.eduAppSlogan : AppInfo.slogan,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
              const SizedBox(height: 8),
              Text(
                AppInfo.disclaimer,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _authorLink(
    BuildContext context,
    WidgetRef ref,
    String key,
    String title,
    String handle,
    String url, {
    VoidCallback? onVisited,
  }) => Semantics(
    link: true,
    child: SettingsTile(
      key: ValueKey(key),
      title: title,
      subtitle: handle,
      trailing: Icon(AppIcons.openExternal, size: 18, color: DshColors.of(context).textTertiary),
      onTap: () {
        onVisited?.call();
        unawaited(_openAuthorLink(context, ref, Uri.parse(url)));
      },
    ),
  );

  Future<void> _openAuthorLink(BuildContext context, WidgetRef ref, Uri url) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (await ref.read(starLinkOpenerProvider)(url)) return;
    } catch (_) {
      // As with the project's link, fall back to copying when no browser opens.
    }
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: url.toString()));
    } catch (_) {
      copied = false;
    }
    if (messenger?.mounted ?? false) {
      messenger!.showSnackBar(
        SnackBar(content: Text(copied ? l10n.shellBrowserUrlCopied : l10n.stateBrowserOpenFailed)),
      );
    }
  }
}

/// The author's name row: completely quiet until tapped 4+ times in a row,
/// escalating in haptic crispness up to the 10th knock. Once unlocked, wears
/// a subtle keepsake pill that opens the Deep-Sea Keepsake Cabinet directly.
class _AuthorKnockTile extends ConsumerStatefulWidget {
  const _AuthorKnockTile();

  @override
  ConsumerState<_AuthorKnockTile> createState() => _AuthorKnockTileState();
}

class _AuthorKnockTileState extends ConsumerState<_AuthorKnockTile> {
  int _knocks = 0;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _onTap() async {
    final egg = ref.read(easterEggProvider);
    // Already unlocked: a single tap opens the keepsake cabinet right away.
    if (egg.isUnlocked && _knocks == 0) {
      Feel.tap();
      await showEasterEggCabinetSheet(context, ref);
      return;
    }

    _resetTimer?.cancel();
    final next = _knocks + 1;
    if (next >= easterEggRequiredKnocks) {
      setState(() => _knocks = 0);
      Feel.moment(Haptic.launch, Cue.done);
      final notifier = ref.read(easterEggProvider.notifier);
      await notifier.ready;
      final signals = await notifier.readAmbientSignals();
      notifier.unlockFromKnocks(
        hasCompanion: signals.hasCompanion,
        hasRemoteHost: signals.hasRemoteHost,
      );
      if (mounted) {
        await showEasterEggTicketDialog(context, ref);
      }
      return;
    }

    if (next <= 3) {
      Feel.tick();
    } else if (next <= 6) {
      Feel.tap();
    } else {
      Feel.press();
    }
    setState(() => _knocks = next);
    _resetTimer = Timer(easterEggKnockWindow, () {
      if (mounted) setState(() => _knocks = 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final egg = ref.watch(easterEggProvider);
    final total = EasterEggBadgeId.values.length;

    Widget? statusValue;
    if (_knocks >= 4) {
      final remaining = easterEggRequiredKnocks - _knocks;
      statusValue = Text(
        l10n.easterEggKnockHint(remaining),
        key: ValueKey('author-knock-$_knocks'),
        style: AppType.tabular(
          (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
            color: _knocks >= 7 ? theme.colorScheme.primary : colors.textTertiary,
            fontWeight: _knocks >= 7 ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      );
    } else if (egg.isUnlocked) {
      statusValue = Text(
        l10n.easterEggKeepsakePill(egg.unlockedCount, total),
        key: const ValueKey('author-keepsake-pill'),
        style: AppType.tabular(
          (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14)).copyWith(
            color: colors.textTertiary,
          ),
        ),
      );
    }

    return SettingsTile(
      key: const ValueKey('about-author-name'),
      title: AppInfo.author,
      chevron: egg.isUnlocked && _knocks == 0,
      value: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: statusValue ?? const SizedBox.shrink(),
      ),
      onTap: () => unawaited(_onTap()),
    );
  }
}

/// Calm academic studio identity card shown at the top of [AboutPage] in
/// DSH-EDU mode, framing the app in warm personal-tutor language.
class _EduStudioAboutCard extends StatelessWidget {
  const _EduStudioAboutCard({required this.english});

  final bool english;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final pillars = english
        ? const [
            (AppIcons.write, 0, 'Interactive whiteboard tutoring', 'Step-by-step live derivations; circle any line to ask'),
            (AppIcons.document, 1, 'Original pages, answers covered', 'Think first on imported sheets, or check and leave freely'),
            (AppIcons.verified, 2, 'Honest independent retesting', 'Local study ledger tracks assisted steps vs. fresh-variant mastery'),
          ]
        : const [
            (AppIcons.write, 0, '互动白板边写边讲', '逐步板书与动态批注，随时手写圈选追问'),
            (AppIcons.document, 1, '原卷导入遮答案', '先留独立思考位，只查讲义原页也可随时离开'),
            (AppIcons.verified, 2, '闭卷换题复测', '看过提示的题自动留档，换一道新题独立做对才算过'),
          ];

    return Padding(
      padding: kSettingsGroupMargin,
      child: DecoratedBox(
        key: const ValueKey('about-edu-studio-card'),
        decoration: ShapeDecoration(
          color: palette.isDark ? palette.card : palette.card.withValues(alpha: 0.94),
          shape: AppShape.outlined(palette.hairline, radius: AppShape.lg, width: 0.75),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BrandMark(size: 26),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          AppInfo.wordmark,
                          style: AppType.wordmark(size: 16, color: palette.ink),
                        ),
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: palette.accentContainer,
                            shape: const StadiumBorder(),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            child: Text(
                              english ? 'Personal Study Studio' : '私人互动自习室',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: palette.onAccentContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                english
                    ? 'A calm personal study studio for coursework and exam review — helping you turn concepts, derivations, and independent retests into real mastery.'
                    : '为自主学习与考前复习而设的私人互动自习室——陪你把概念直觉、例题推导与独立复测真正学透。',
                style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary, height: 1.55),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, thickness: 0.5, color: palette.hairline),
              const SizedBox(height: 10),
              for (var i = 0; i < pillars.length; i++) ...[
                if (i > 0) const SizedBox(height: 9),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: eduSubjectSpineColor(pillars[i].$2, dark: palette.isDark).withValues(
                            alpha: palette.isDark ? 0.18 : 0.12,
                          ),
                          shape: Squircle.border(AppShape.sm),
                        ),
                        child: SizedBox.square(
                          dimension: 26,
                          child: Icon(
                            pillars[i].$1,
                            size: 14,
                            color: eduSubjectSpineColor(pillars[i].$2, dark: palette.isDark),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pillars[i].$3,
                            style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, height: 1.35),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            pillars[i].$4,
                            style: theme.textTheme.bodySmall?.copyWith(color: palette.inkTertiary, height: 1.45),
                          ),
                        ],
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
  }
}
