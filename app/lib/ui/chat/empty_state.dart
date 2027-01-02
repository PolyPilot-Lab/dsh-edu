import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../pets/pet_signals.dart' show petTakesWhaleProvider;
import '../../state/edu_board_split_state.dart';
import '../../state/edu_edition.dart';
import '../../state/slim_mode_state.dart' show SlimFeature;
import '../../state/study_ledger_state.dart';
import '../board/edu_board_hero_tile.dart';
import '../common/expand_reveal.dart';
import '../common/fade_in.dart';
import '../common/pressable.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'empty_actions.dart';
import 'widgets/stream_row.dart' show StreamChevron;

enum EduSuggestionAction { stepHint, sourceSearch, examReview, boardTutorial }

/// Suggestions without a native action fill the composer with [ChatSuggestion.prompt].
class ChatSuggestion {
  const ChatSuggestion(
    this.icon,
    String label,
    String prompt, {
    this._detail,
    this.tint = SuggestionTint.blue,
    this.eduAction,
  }) : _label = label,
       _prompt = prompt,
       _defaultIndex = null;

  const ChatSuggestion._default(this.icon, this._defaultIndex, this.tint)
    : _label = null,
      _prompt = null,
      _detail = null,
      eduAction = null;

  final EduSuggestionAction? eduAction;
  final IconData icon;
  final SuggestionTint tint;
  final String? _label;
  final String? _prompt;
  final String? _detail;
  final int? _defaultIndex;

  String get label =>
      _label ??
      switch (_defaultIndex) {
        0 => appL10n.viewSuggestWorkspace,
        1 => appL10n.viewSuggestWordCount,
        2 => appL10n.viewSuggestNode,
        _ => appL10n.viewSuggestGit,
      };

  /// One line under the title: what the suggestion will do.
  String? get detail => _defaultIndex == null
      ? _detail
      : switch (_defaultIndex) {
          0 => appL10n.viewSuggestWorkspaceHint,
          1 => appL10n.viewSuggestWordCountHint,
          2 => appL10n.viewSuggestNodeHint,
          _ => appL10n.viewSuggestGitHint,
        };

  String get prompt =>
      _prompt ??
      switch (_defaultIndex) {
        0 => appL10n.viewSuggestWorkspacePrompt,
        1 => appL10n.viewSuggestWordCountPrompt,
        2 => appL10n.viewSuggestNodePrompt,
        _ => appL10n.viewSuggestGitPrompt,
      };
}

const defaultSuggestions = <ChatSuggestion>[
  ChatSuggestion._default(AppIcons.folderOpen, 0, SuggestionTint.teal),
  ChatSuggestion._default(AppIcons.code, 1, SuggestionTint.violet),
  ChatSuggestion._default(AppIcons.terminal, 2, SuggestionTint.amber),
  ChatSuggestion._default(AppIcons.tip, 3, SuggestionTint.blue),
];

const eduBoardTutorialLabel = '交互白板教程';

/// Minimal study starter cards shown in DSH-EDU empty chat state.
const eduDefaultSuggestions = <ChatSuggestion>[
  ChatSuggestion(
    AppIcons.tip,
    '解题提示',
    '只提示下一步，暂不显示完整解答。题目：',
    tint: SuggestionTint.teal,
    eduAction: EduSuggestionAction.stepHint,
  ),
  ChatSuggestion(
    AppIcons.folderOpen,
    '查找讲义原文',
    '请查找讲义中的相关原文，并标明出处和页码。查询内容：',
    tint: SuggestionTint.blue,
    eduAction: EduSuggestionAction.sourceSearch,
  ),
  ChatSuggestion(
    AppIcons.code,
    '考前复习',
    '请按考前复习安排薄弱题目的练习顺序。',
    tint: SuggestionTint.amber,
    eduAction: EduSuggestionAction.examReview,
  ),
  ChatSuggestion(
    AppIcons.edit,
    eduBoardTutorialLabel,
    '打开交互白板示例，体验拖动、手写与圈画提问。',
    tint: SuggestionTint.violet,
    eduAction: EduSuggestionAction.boardTutorial,
  ),
];

/// Focused study tips shown under DSH-EDU starter cards.
List<String> eduDefaultTips() => const [
  '学习中可随时发送新问题，当前草稿会自动保留',
  '点击输入框左下角可拍照或上传讲义',
  '看过提示或答案的题会留在待复测里，点「换题重测」独立做对才算过',
  '在左侧书架可按科目整理资料与待复习题目',
];

/// Tips about using DSH Go, one at a time under the suggestions. Each names
/// a gesture or entry the app really has (see the handlers it describes):
/// none about what 精简模式 put away ([hidden]), and on desktop none about
/// mobile-only gestures (long-press, swipe, launcher icon, floating pets).
List<String> defaultTips({Set<SlimFeature> hidden = const {}}) {
  if (isDesktop) {
    return [
      appL10n.desktopTipSteer,
      appL10n.viewTipMidRun,
      appL10n.viewTipSlash,
      appL10n.viewTipMention,
      appL10n.desktopTipReplyMenu,
      appL10n.desktopTipEditResend,
      appL10n.viewTipQuote,
      appL10n.viewTipTitleDetails,
      appL10n.viewTipContextRing,
      appL10n.desktopTipDrawerMenu,
      appL10n.desktopTipSearch,
      appL10n.viewTipSearch,
      appL10n.viewTipModelHere,
      appL10n.viewTipActivityStrip,
      appL10n.viewTipQueuedRecall,
      appL10n.desktopTipShortcuts,
      appL10n.viewTipChartDrag,
      appL10n.desktopTipCopyPath,
      appL10n.viewTipAnswerInline,
      appL10n.viewTipWallpaper,
    ];
  }
  return [
    appL10n.viewTipSteer,
    appL10n.viewTipMidRun,
    appL10n.viewTipSlash,
    appL10n.viewTipMention,
    appL10n.viewTipReplyMenu,
    appL10n.viewTipEditResend,
    appL10n.viewTipQuote,
    appL10n.viewTipTitleDetails,
    appL10n.viewTipContextRing,
    appL10n.viewTipDrawerMenu,
    appL10n.viewTipSearch,
    appL10n.viewTipSettingsSearch,
    appL10n.viewTipModelHere,
    appL10n.viewTipQuickPanel,
    appL10n.viewTipFolderNewChat,
    appL10n.viewTipSwitchHost,
    appL10n.viewTipPasteImage,
    appL10n.viewTipLauncher,
    if (!hidden.contains(SlimFeature.pets)) ...[appL10n.viewTipPetBubble, appL10n.viewTipPetPlay],
    appL10n.viewTipActivityStrip,
    appL10n.viewTipImageZoom,
    appL10n.viewTipQueuedRecall,
    appL10n.viewTipKeyboard,
    appL10n.viewTipShareIn,
    appL10n.viewTipShareSelect,
    appL10n.viewTipChartDrag,
    appL10n.viewTipCopyPath,
    if (!hidden.contains(SlimFeature.companion)) appL10n.viewTipCompanion,
    appL10n.viewTipAnswerInline,
    appL10n.viewTipWallpaper,
  ];
}

/// 当前时间的来源(测试里固定它,让问候语可复现)。
@visibleForTesting
DateTime Function() chatClock = DateTime.now;

/// 问候语:按本地时间。
String greetingFor(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 11) return appL10n.viewGreetingMorning;
  if (h >= 11 && h < 13) return appL10n.viewGreetingNoon;
  if (h >= 13 && h < 18) return appL10n.viewGreetingAfternoon;
  if (h >= 18 && h < 23) return appL10n.viewGreetingEvening;
  return appL10n.viewGreetingNight;
}

/// 新对话的空状态:居中偏上,一尾很淡的鲸尾 + 按时段的问候 + 一句短副标题,
/// 下面是几档控件(empty_actions.dart):
///
/// - 主操作至多一个,只在这一屏自己有出路时出现(连不上引擎:「重新连接」);
/// - 同一规格的安静胶囊:工作区胶囊,以及这次对话的选项(文件夹、预设、权限);
/// - 2×2 的建议卡片:带色底的小图标 + 标题 + 一行说明;
/// - 最下面一行小技巧,点一下换下一条。
///
/// 输入条才是这一屏的主角,这里只是安静地递几个起点。
///
/// ```
///                 ⌒)
///               下午好
///           今天想做点什么？
///         ( ▢ 在「dsh-app」中 ⌄ )        ← 断线时这里换成主色「重新连接」
///      ( ⚒ 标准模式 ⌄ ) ( ⛨ 完全权限 ⌄ )
///
///   ┌ ▣ 看看工作区   ┐ ┌ ▣ 写个小脚本    ┐
///   └ 列出文件和项目 ┘ └ 统计词频并跑一次 ┘
///   ┌ ▣ 新建项目     ┐ ┌ ▣ 讲讲 Git      ┐
///   └ Node.js + TS   ┘ └ rebase 和 merge ┘
///    💡 输入 @ 可以引用工作区里的文件…   3/12 ›
/// ```
///
/// 左右与顶栏、输入条一样离屏幕 12,宽屏时与输入条同宽居中;第一次出现时
/// 由上到下依次淡入。连不上引擎时建议、选项和小技巧都收起,只留「重新连接」。
class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({
    super.key,
    required this.connected,
    required this.onSuggestion,
    this.connecting = false,
    this.starting = false,
    this.tidying = false,
    this.onReconnect,
    this.idle,
    this.now,
    this.suggestions = defaultSuggestions,
    this.workspace,
    this.onWorkspace,
    this.options,
    this.tips,
    this.tipStart,
    this.hero,
    this.title,
    this.subtitle,
    this.onResumeLast,
    this.compactRail = false,
    this.onOpenBoard,
    this.onStartBoardLecture,
  });

  final bool connected;
  final bool connecting;

  /// The on-device engine is booting.
  final bool starting;

  /// Booting includes the one-time tidy of plugin files (RuntimeStatus.tidyingFiles).
  final bool tidying;

  /// The engine could not be reached: the one primary pill, 「重新连接」,
  /// where the workspace chip goes; the suggestions fold away.
  final VoidCallback? onReconnect;

  /// 本机 is down and won't come up by itself (not installed, or stopped
  /// with 打开 App 时自动启动 off): the subtitle says so and the one primary
  /// pill fixes it (「安装运行环境」 / 「启动引擎」).
  final ChatIdleAction? idle;
  final ValueChanged<ChatSuggestion> onSuggestion;

  /// The workspace the new conversation starts in (null: the default).
  final String? workspace;

  /// Switches [workspace].
  final VoidCallback? onWorkspace;

  /// The new conversation's options (folder, preset, permissions), one row of
  /// quiet chips under the workspace chip. Shown only while connected.
  final Widget? options;

  /// The tip line's tips; null = [defaultTips], empty = no tip line.
  final List<String>? tips;

  /// The first tip shown (tests); defaults to a random one.
  final int? tipStart;

  /// Another page's own head (an external agent's mark) in place of the
  /// theme's: shown whatever the theme's hero style, and kept while the pet
  /// is drawn. Null: the theme's whale tail, badge or glyph.
  final Widget? hero;

  /// In place of the greeting (an agent's name).
  final String? title;

  /// In place of the subtitle in every state, shown even where the theme
  /// hides the connected one; empty shows none.
  final String? subtitle;

  /// 测试注入;默认取当前时间。
  final DateTime? now;
  final List<ChatSuggestion> suggestions;

  /// DSH-EDU: the 「继续上次」 study capsule above the greeting; null hides it.
  final ValueChanged<StudyLedgerItem>? onResumeLast;

  /// Compact single-column layout for the ~30% (320-420dp) right-hand whiteboard split rail.
  final bool compactRail;

  /// DSH-EDU tablet home: expands the whiteboard desk from the large hero tile.
  final VoidCallback? onOpenBoard;

  /// DSH-EDU tablet home: expands the whiteboard desk and starts the teacher lecture.
  final VoidCallback? onStartBoardLecture;

  /// Same side margin and width cap as the header pills and the composer.
  static const sideMargin = AppSpace.floatInset;
  static const maxWidth = AppSpace.floatingWidth;

  /// Subtitle → the pill or chip under it.
  static const slotGap = 12.0;

  /// The workspace chip → the options row.
  static const optionsGap = 8.0;

  /// The pill or chips → the suggestions.
  static const suggestionsGap = 28.0;

  /// The suggestions → the tip line.
  static const tipGap = 6.0;

  /// The editorial layout's left line, from the column's edge.
  static const _editorialInset = SuggestionCardMetrics.padH;

  static Widget _startAligned(Widget? current, List<Widget> previous) =>
      Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final emptySpec = themeStyle.emptyState;
    final editorial = emptySpec.layout == ThemeEmptyLayout.editorial;
    final compact = compactRail || emptySpec.layout == ThemeEmptyLayout.compact;
    final textAlign = editorial ? TextAlign.start : TextAlign.center;
    final blockAlign = editorial ? Alignment.centerLeft : Alignment.center;
    final baseGreeting = (compact ? theme.textTheme.headlineMedium! : theme.textTheme.displaySmall!).copyWith(
      color: theme.colorScheme.onSurface,
    );
    final greetingStyle = compactRail
        ? baseGreeting.copyWith(fontSize: 22)
        : emptySpec.useReadingFontForGreeting
        ? themeStyle
              .readingTextStyle(baseGreeting)
              .copyWith(fontSize: (compact ? 24 : 32) * themeStyle.typography.headingScale)
        : baseGreeting;
    final effectiveSlotGap = compactRail ? 8.0 : (compact ? 10.0 : slotGap);
    final effectiveOptionsGap = compactRail ? 6.0 : (compact ? 8.0 : optionsGap);
    final effectiveSuggestionsGap = compactRail ? 12.0 : (compact ? 14.0 : suggestionsGap);
    final retry = connected ? null : onReconnect;
    final idle = connected || retry != null ? null : this.idle;
    final subtitle =
        this.subtitle ??
        (connected
            ? themeStyle.localized(emptySpec.subtitle) ?? l10n.viewEmptySubtitle
            : retry != null
            ? l10n.commonEngineUnreachable
            : idle != null
            ? idle.message
            : starting
            ? (tidying ? l10n.phoneEngineTidyingFilesEllipsis : l10n.viewEmptyStarting)
            : connecting
            ? l10n.viewEmptyConnecting
            : l10n.viewEmptyDisconnected);

    var order = 0;
    Widget enter(Widget child) => FadeSlideIn(index: order++, child: child);
    // Editorial: everything that reads as text starts on one line, the
    // suggestion cards' own content inset; [hang] is the air a control already
    // carries on that side.
    Widget onLine(Widget child, {double hang = 0}) => editorial
        ? Padding(
            padding: EdgeInsets.only(left: _editorialInset - hang, right: _editorialInset),
            child: child,
          )
        : child;
    final tipList = compactRail ? const <String>[] : (tips ?? defaultTips());

    // One slot under the subtitle: the primary pill or the workspace chip,
    // the same height, swapped in place.
    final Widget? slot = retry != null
        ? EmptyPrimaryPill(key: const ValueKey('reconnect'), label: l10n.viewEmptyReconnect, onTap: retry)
        : idle != null
        ? EmptyPrimaryPill(key: ValueKey(idle.label), label: idle.label, onTap: idle.onTap)
        : workspace != null && connected
        ? ConstrainedBox(
            key: const ValueKey('workspace'),
            constraints: const BoxConstraints(maxWidth: 280),
            child: QuietChip(
              icon: AppIcons.workspace,
              label: l10n.viewEmptyWorkspace(workspace!),
              trailing: onWorkspace == null ? null : AppIcons.expand,
              onTap: onWorkspace,
              onTapHint: l10n.viewEmptySwitchWorkspace,
            ),
          )
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: sideMargin),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // DSH-EDU: resume the last studied item; hidden with no ledger.
              if (onResumeLast case final resume?)
                enter(
                  onLine(
                    Align(
                      alignment: blockAlign,
                      child: _EduResumeCapsule(onResume: resume, bottomGap: compact ? 8 : 12),
                    ),
                  ),
                ),
              // The pet stands on the composer below: one mascot a screen,
              // so the still whale tail fades while the pet is drawn. Its
              // room stays, so nothing moves when the pet comes and goes.
              // A page's own head stands where the whale tail does.
              if (hero case final hero?)
                enter(
                  Padding(
                    padding: EdgeInsets.only(bottom: compact ? 8 : 12),
                    child: onLine(Align(alignment: blockAlign, child: hero)),
                  ),
                )
              else if (!compactRail && emptySpec.heroStyle != ThemeHeroStyle.hidden)
                enter(
                  Consumer(
                    builder: (context, ref, child) {
                      // DSH-EDU hides the upstream whale BrandMark on empty states.
                      if (ref.watch(eduEditionProvider)) return const SizedBox.shrink();
                      return AnimatedOpacity(
                        opacity: ref.watch(petTakesWhaleProvider) ? 0 : 1,
                        duration: AppMotion.of(context, AppMotion.standard),
                        curve: AppMotion.std,
                        child: child,
                      );
                    },
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: compact
                            ? 8
                            : switch (emptySpec.heroStyle) {
                                ThemeHeroStyle.badge || ThemeHeroStyle.seal => 18,
                                _ => 12,
                              },
                      ),
                      child: onLine(
                        Align(
                          alignment: blockAlign,
                          child: _buildHero(context, theme, themeStyle, emptySpec, compact: compact),
                        ),
                      ),
                    ),
                  ),
                ),
              enter(
                onLine(
                  Text(
                    title ?? themeStyle.localized(emptySpec.greeting) ?? greetingFor(now ?? chatClock()),
                    textAlign: textAlign,
                    style: greetingStyle,
                  ),
                ),
              ),
              if (subtitle.isNotEmpty && (emptySpec.showConnectedSubtitle || !connected || this.subtitle != null)) ...[
                const SizedBox(height: 4),
                enter(
                  onLine(
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      // The switcher centres its child by default, whatever the text's own alignment.
                      layoutBuilder: editorial ? _startAligned : AnimatedSwitcher.defaultLayoutBuilder,
                      child: Text(
                        subtitle,
                        key: ValueKey(subtitle),
                        textAlign: textAlign,
                        style: theme.textTheme.bodyLarge?.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                  ),
                ),
              ],
              if (slot != null) ...[
                SizedBox(height: effectiveSlotGap),
                enter(
                  onLine(
                    Align(
                      alignment: blockAlign,
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.quick),
                        layoutBuilder: editorial ? _startAligned : AnimatedSwitcher.defaultLayoutBuilder,
                        child: slot,
                      ),
                    ),
                  ),
                ),
              ],
              if (connected && options != null) ...[
                SizedBox(height: effectiveOptionsGap),
                // A setup item has no fill: its glyph sits 8 inside its tap area.
                enter(onLine(Align(alignment: blockAlign, child: options!), hang: 8)),
              ],
              if (emptySpec.suggestionsDisplay == ThemeSuggestionsDisplay.collapsible &&
                  connected &&
                  (suggestions.isNotEmpty || tipList.isNotEmpty))
                Padding(
                  padding: EdgeInsets.only(top: compact ? 14 : 24),
                  child: _CollapsibleSuggestions(
                    editorial: editorial,
                    label: AppLocale.isEnglish ? 'Quick start' : '快速上手',
                    child: _suggestionsBlock(order, tipList, editorial),
                  ),
                )
              else if (suggestions.isNotEmpty || tipList.isNotEmpty)
                ExpandReveal(
                  open: retry == null && idle == null,
                  child: Padding(
                    padding: EdgeInsets.only(top: effectiveSuggestionsGap),
                    child: _suggestionsBlock(order, tipList, editorial),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHero(
    BuildContext context,
    ThemeData theme,
    DshThemeStyle themeStyle,
    ThemeEmptyStateSpec emptySpec, {
    bool compact = false,
  }) {
    final scheme = theme.colorScheme;
    final scale = emptySpec.heroScale;
    Widget badge() => DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primaryContainer,
        shape: themeStyle.pack == null ? AppShape.card : themeStyle.cardShape(),
      ),
      child: Padding(
        padding: EdgeInsets.all((compact ? 8 : 10) * scale),
        child: BrandMark(size: (compact ? 22 : 28) * scale, color: scheme.primary),
      ),
    );
    final glyph = emptySpec.heroGlyph;
    // Display type carries the pack's heading font, weight and tracking.
    TextStyle glyphStyle(double size, Color color) =>
        theme.textTheme.displaySmall!.copyWith(fontSize: size * scale, height: 1.1, color: color);
    return switch (emptySpec.heroStyle) {
      ThemeHeroStyle.whale => BrandMark(
        size: (compact ? 34 : 44) * scale,
        tile: themeStyle.pack == null,
        color: themeStyle.pack == null
            ? null
            : scheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.85 : 0.7),
      ),
      ThemeHeroStyle.glyph when glyph != null => Text(glyph, style: glyphStyle(compact ? 32 : 40, scheme.primary)),
      ThemeHeroStyle.seal when glyph != null => Transform.rotate(
        angle: -4 * math.pi / 180,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.primary,
            shape: themeStyle.shapeFor(const BorderRadius.all(Radius.circular(10))),
          ),
          child: SizedBox.square(
            dimension: (compact ? 44 : 56) * scale,
            child: Padding(
              padding: EdgeInsets.all(8 * scale),
              child: FittedBox(
                child: Text(
                  // Four characters stack two by two, as a seal is cut.
                  glyph.runes.length == 4
                      ? '${String.fromCharCodes(glyph.runes.take(2))}\n${String.fromCharCodes(glyph.runes.skip(2))}'
                      : glyph,
                  textAlign: TextAlign.center,
                  style: glyphStyle(24, scheme.onPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
      ThemeHeroStyle.badge || ThemeHeroStyle.glyph || ThemeHeroStyle.seal => badge(),
      ThemeHeroStyle.customImage =>
        (themeStyle.folderPath != null && emptySpec.heroImage != null)
            ? ClipRRect(
                borderRadius: themeStyle.scaledBorderRadius(AppShape.md),
                child: Image.file(
                  File('${themeStyle.folderPath}/${emptySpec.heroImage}'),
                  key: ValueKey('${themeStyle.folderPath}/${emptySpec.heroImage}#${themeStyle.assetRevision}'),
                  height: (compact ? 48 : 64) * scale,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => badge(),
                ),
              )
            : badge(),
      ThemeHeroStyle.hidden => const SizedBox.shrink(),
    };
  }

  Widget _suggestionsBlock(int order, List<String> tipList, bool editorial) {
    final tutorialSuggestion = suggestions.where((s) => s.eduAction == EduSuggestionAction.boardTutorial).firstOrNull;
    final mayShowHero = !compactRail && connected && (onOpenBoard != null || tutorialSuggestion != null);

    Widget buildPlainSuggestions(List<ChatSuggestion> list, int firstIdx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (list.isNotEmpty)
          SuggestionCards(suggestions: list, enabled: connected, onSuggestion: onSuggestion, firstIndex: firstIdx),
        if (connected && tipList.isNotEmpty) ...[
          SizedBox(height: isDesktop ? 10 : tipGap),
          FadeSlideIn(
            index: firstIdx + list.length,
            // The tip's bulb sits 10 inside its tap area.
            child: editorial
                ? Padding(
                    padding: const EdgeInsets.only(left: _editorialInset - 10),
                    child: TipLine(tips: tipList, start: tipStart),
                  )
                : TipLine(tips: tipList, start: tipStart),
          ),
        ],
      ],
    );

    if (!mayShowHero) {
      return buildPlainSuggestions(suggestions, order);
    }

    return Consumer(
      builder: (context, ref, _) {
        final edu = ref.watch(eduEditionProvider);
        if (!edu) return buildPlainSuggestions(suggestions, order);
        final activeSurface = ref.watch(eduBoardActiveSurfaceProvider);
        final screenWide = MediaQuery.sizeOf(context).width >= 600;
        return LayoutBuilder(
          builder: (context, constraints) {
            final showHero = screenWide && constraints.maxWidth >= 520;
            if (!showHero) {
              return buildPlainSuggestions(suggestions, order);
            }
            final openBoard = onOpenBoard ?? () {
              if (tutorialSuggestion != null) onSuggestion(tutorialSuggestion);
            };
            final startLecture = onStartBoardLecture ?? openBoard;
            final quickCards = [
              for (final s in suggestions)
                if (s.eduAction != EduSuggestionAction.boardTutorial) s,
            ];
            final gap = isDesktop ? SuggestionCardMetrics.desktopGap : SuggestionCardMetrics.gap;
            final threeAcross = quickCards.length == 3 && constraints.maxWidth >= 540;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FadeSlideIn(
                  index: order,
                  child: EduBoardHeroTile(
                    key: const ValueKey('edu-board-hero-tile'),
                    surface: activeSurface,
                    enabled: connected,
                    badgeLabel: eduBoardTutorialLabel,
                    onOpen: openBoard,
                    onStartLecture: startLecture,
                  ),
                ),
                if (quickCards.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  if (threeAcross)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < quickCards.length; i++) ...[
                            if (i > 0) SizedBox(width: gap),
                            Expanded(
                              child: FadeSlideIn(
                                index: order + 1 + i,
                                child: SuggestionCard(
                                  suggestion: quickCards[i],
                                  enabled: connected,
                                  showDetail: true,
                                  detailMaxLines: 1,
                                  onTap: () => onSuggestion(quickCards[i]),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  else
                    SuggestionCards(
                      suggestions: quickCards,
                      enabled: connected,
                      onSuggestion: onSuggestion,
                      firstIndex: order + 1,
                    ),
                ],
                if (connected && tipList.isNotEmpty) ...[
                  SizedBox(height: isDesktop ? 10 : tipGap),
                  FadeSlideIn(
                    index: order + 1 + quickCards.length,
                    child: editorial
                        ? Padding(
                            padding: const EdgeInsets.only(left: _editorialInset - 10),
                            child: TipLine(tips: tipList, start: tipStart),
                          )
                        : TipLine(tips: tipList, start: tipStart),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// DSH-EDU: minimal 「继续上次：科目·题号」 capsule. Watches the local study
/// ledger and takes no room when there is nothing to resume.
class _EduResumeCapsule extends ConsumerWidget {
  const _EduResumeCapsule({required this.onResume, required this.bottomGap});

  final ValueChanged<StudyLedgerItem> onResume;
  final double bottomGap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(eduEditionProvider)) return const SizedBox.shrink();
    final item = ref.watch(studyLedgerProvider).value?.resumeItem;
    if (item == null) return const SizedBox.shrink();
    final label = '继续上次：${item.label}';
    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: QuietChip(
          key: const ValueKey('edu-resume-last'),
          icon: AppIcons.history,
          label: label,
          semanticsLabel: '$label，${item.status.badge}',
          onTap: () => onResume(item),
        ),
      ),
    );
  }
}

/// [ChatEmptyState.idle]: what the subtitle says and the pill under it.
class ChatIdleAction {
  const ChatIdleAction({required this.message, required this.label, required this.onTap});

  final String message;
  final String label;
  final VoidCallback onTap;
}

class _CollapsibleSuggestions extends StatefulWidget {
  const _CollapsibleSuggestions({required this.editorial, required this.label, required this.child});

  final bool editorial;
  final String label;
  final Widget child;

  @override
  State<_CollapsibleSuggestions> createState() => _CollapsibleSuggestionsState();
}

class _CollapsibleSuggestionsState extends State<_CollapsibleSuggestions> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = DshColors.of(context).textTertiary;
    void toggle() {
      Feel.tick();
      setState(() => _open = !_open);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: widget.label,
          excludeSemantics: true,
          onTap: toggle,
          child: Pressable(
            behavior: HitTestBehavior.translucent,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: toggle,
                splashFactory: rowSplash(context),
                customBorder: Squircle.border(AppShape.md),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: widget.editorial ? 16 : 8, vertical: 10),
                  child: Row(
                    children: [
                      Icon(AppIcons.tip, size: 17, color: muted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(widget.label, style: theme.textTheme.titleSmall?.copyWith(color: muted)),
                      ),
                      StreamChevron(open: _open),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        ExpandReveal(
          open: _open,
          child: Padding(padding: const EdgeInsets.only(top: 6), child: widget.child),
        ),
      ],
    );
  }
}
