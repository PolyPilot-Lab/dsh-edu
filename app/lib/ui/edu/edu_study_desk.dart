// Personal Study Desk home experience for DSH-EDU («学习书桌首页»).
//
// Replaces the generic chatbot empty state ("今天想做点什么？" + 2x2 prompt grid)
// with a calm, tactile, studio-grade academic desk:
// - Deterministic warm editorial time-of-day heading
// - Gentle top status strip (resume last item + due spaced-retest warm amber pill)
// - Tablet/Desktop centerpiece: live EduBoardHeroTile paired with a tactile
//   "一拍 / 一拖进卷" dashed intake card
// - Phone centerpiece: prominent "导入试卷/拍一道题" primary CTA + compact
//   surface-matched whiteboard card
// - Narrow ~256dp split-rail mode (compactRail): calm vertical quick-ask desk
// - Horizontal subject notebook shelf with exam countdown & pending badges
// - 3-pill focused study starters (只给一步提示 / 查讲义原页 / 考前时间盒冲刺)

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../edu/edu_onboarding_profile.dart';
import '../../feel/feel.dart';
import '../../state/study_ledger_state.dart';
import '../board/edu_board_hero_tile.dart';
import '../common/fade_in.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_first_day_checklist.dart';

/// Lightweight summary of a subject notebook shown on [EduStudyDesk]'s shelf.
@immutable
class EduDeskSubjectChip {
  const EduDeskSubjectChip({
    required this.id,
    required this.name,
    this.pendingCount = 0,
    this.dueRetestCount = 0,
    this.daysUntilExam,
    this.materialCount = 0,
  });

  final String id;
  final String name;
  final int pendingCount;
  final int dueRetestCount;
  final int? daysUntilExam;
  final int materialCount;

  EduDeskSubjectChip copyWith({
    String? id,
    String? name,
    int? pendingCount,
    int? dueRetestCount,
    int? daysUntilExam,
    bool clearDaysUntilExam = false,
    int? materialCount,
  }) => EduDeskSubjectChip(
    id: id ?? this.id,
    name: name ?? this.name,
    pendingCount: pendingCount ?? this.pendingCount,
    dueRetestCount: dueRetestCount ?? this.dueRetestCount,
    daysUntilExam: clearDaysUntilExam ? null : (daysUntilExam ?? this.daysUntilExam),
    materialCount: materialCount ?? this.materialCount,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDeskSubjectChip &&
          other.id == id &&
          other.name == name &&
          other.pendingCount == pendingCount &&
          other.dueRetestCount == dueRetestCount &&
          other.daysUntilExam == daysUntilExam &&
          other.materialCount == materialCount;

  @override
  int get hashCode => Object.hash(id, name, pendingCount, dueRetestCount, daysUntilExam, materialCount);

  @override
  String toString() =>
      'EduDeskSubjectChip(id: $id, name: $name, pending: $pendingCount, dueRetest: $dueRetestCount, daysUntilExam: $daysUntilExam, materials: $materialCount)';
}

/// Editorial time-of-day study desk copy.
@immutable
class EduDeskGreeting {
  const EduDeskGreeting({
    required this.eyebrow,
    required this.headline,
    required this.subtitle,
    required this.compactHeadline,
  });

  final String eyebrow;
  final String headline;
  final String subtitle;
  final String compactHeadline;
}

/// Deterministic warm academic heading for [now].
EduDeskGreeting eduStudyDeskGreeting(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 9) {
    return const EduDeskGreeting(
      eyebrow: '晨间自习 · 书桌已备好',
      headline: '早安，趁清醒先啃一道硬骨头',
      compactHeadline: '早安，挑一道卡住的题',
      subtitle: '拍照或拖入试卷自动遮答案，只给一步提示，不直接泄底',
    );
  }
  if (h >= 9 && h < 12) {
    return const EduDeskGreeting(
      eyebrow: '上午自习 · 书桌已备好',
      headline: '上午好，挑一道卡住的题开始',
      compactHeadline: '上午好，先理清卡住的一步',
      subtitle: '发题、核对讲义原页，或在互动白板桌上边写边推导',
    );
  }
  if (h >= 12 && h < 14) {
    return const EduDeskGreeting(
      eyebrow: '午间自习 · 轻量复盘',
      headline: '午安，用一刻钟过一道错题',
      compactHeadline: '午安，趁间隙过一道错题',
      subtitle: '不赶题海，换题无提示独立做对才算真正过关',
    );
  }
  if (h >= 14 && h < 18) {
    return const EduDeskGreeting(
      eyebrow: '午后自习 · 书桌已备好',
      headline: '下午好，书桌已准备好',
      compactHeadline: '下午好，书桌已准备好',
      subtitle: '拖入试卷自动遮答案，读出第 1 题就能直接开练',
    );
  }
  if (h >= 18 && h < 22) {
    return const EduDeskGreeting(
      eyebrow: '晚间自习 · 专注节奏',
      headline: '晚上好，挑一道卡住的题开始',
      compactHeadline: '晚上好，挑一道题接着练',
      subtitle: '一步步推导，讲义原页与白板板书随时并排对照',
    );
  }
  return const EduDeskGreeting(
    eyebrow: '夜读自习 · 护眼节奏',
    headline: '晚安，挑一道卡住的题开始',
    compactHeadline: '晚安，把这一步彻底弄懂',
    subtitle: '夜深了不刷题海，把卡壳的那一步在白板上彻底理顺',
  );
}

/// Calm color tone for one of the 3 focused study starter pills.
enum EduDeskStarterTone { sage, ink, amber }

/// Descriptor for a focused study starter pill on [EduStudyDesk].
@immutable
class EduDeskQuickStarter {
  const EduDeskQuickStarter({
    required this.id,
    required this.key,
    required this.label,
    required this.prompt,
    required this.icon,
    required this.tone,
    this.triggersSprint = false,
  });

  final String id;
  final ValueKey<String> key;
  final String label;
  final String prompt;
  final IconData icon;
  final EduDeskStarterTone tone;
  final bool triggersSprint;
}

/// The 3 focused study starters replacing the generic 2×2 chat suggestion grid.
const List<EduDeskQuickStarter> eduDeskQuickStarters = [
  EduDeskQuickStarter(
    id: 'hint',
    key: EduStudyDesk.starterHintKey,
    label: '解题提示',
    prompt: '只提示下一步，暂不显示完整解答。题目：',
    icon: AppIcons.tip,
    tone: EduDeskStarterTone.sage,
  ),
  EduDeskQuickStarter(
    id: 'source',
    key: EduStudyDesk.starterSourceKey,
    label: '查找讲义原文',
    prompt: '请查找讲义中的相关原文，并标明出处和页码。查询内容：',
    icon: AppIcons.skill,
    tone: EduDeskStarterTone.ink,
  ),
  EduDeskQuickStarter(
    id: 'sprint',
    key: EduStudyDesk.starterSprintKey,
    label: '考前复习',
    prompt: '请按考前复习安排薄弱题目的练习顺序。',
    icon: AppIcons.commandTimeout,
    tone: EduDeskStarterTone.amber,
    triggersSprint: true,
  ),
];

/// Personal Study Desk home widget for DSH-EDU («学习书桌首页»).
class EduStudyDesk extends StatelessWidget {
  const EduStudyDesk({
    super.key,
    this.ledger = StudyLedger.empty,
    this.subjects = const [],
    this.compactRail = false,
    this.connected = true,
    this.connectionBanner,
    this.onOpenBoard,
    this.onStartBoardLecture,
    this.onImportMaterial,
    this.onStartSprint,
    this.onToggleStepHint,
    this.stepHintActive = false,
    this.onSearchSource,
    this.onResumeLast,
    this.onOpenSubject,
    this.onQuickPrompt,
    this.onOpenDueRetest,
    this.boardSurface,
    this.now,
    this.dueRetestCount,
    this.onboardingProfile,
    this.onTriggerMilestone,
    this.onDismissFirstDayChecklist,
    this.onReplayOnboarding,
  });

  static const resumePillKey = ValueKey('edu-desk-resume-pill');
  static const dueRetestPillKey = ValueKey('edu-desk-due-retest-pill');
  static const boardHeroKey = ValueKey('edu-board-hero-tile');
  static const compactBoardCardKey = ValueKey('edu-desk-board-compact');
  static const compactBoardOpenKey = ValueKey('edu-desk-board-compact-open');
  static const compactBoardLectureKey = ValueKey('edu-desk-board-compact-lecture');
  static const importCardKey = ValueKey('edu-desk-import-card');
  static const importPrimaryKey = ValueKey('edu-desk-import-primary');
  static const subjectShelfEmptyKey = ValueKey('edu-desk-subjects-empty');
  static const starterHintKey = ValueKey('edu-desk-starter-hint');
  static const starterSourceKey = ValueKey('edu-desk-starter-source');
  static const starterSprintKey = ValueKey('edu-desk-starter-sprint');
  static const disconnectedBannerKey = ValueKey('edu-desk-disconnected-banner');

  static ValueKey<String> subjectChipKey(String id) => ValueKey('edu-desk-subject-$id');

  static const double _maxDeskWidth = 880.0;
  static const double _railBreakpoint = 340.0;
  static const double _tabletBreakpoint = 600.0;
  static const double _diptychBreakpoint = 740.0;

  final StudyLedger ledger;
  final List<EduDeskSubjectChip> subjects;

  /// When true (or available width < 340dp), collapses to a calm vertical quick-ask rail.
  final bool compactRail;
  final bool connected;

  /// Optional engine-starting / reconnect banner supplied by the host screen.
  final Widget? connectionBanner;

  final VoidCallback? onOpenBoard;
  final VoidCallback? onStartBoardLecture;
  final VoidCallback? onImportMaterial;
  final VoidCallback? onStartSprint;
  final VoidCallback? onToggleStepHint;
  final bool stepHintActive;
  final VoidCallback? onSearchSource;
  final ValueChanged<StudyLedgerItem>? onResumeLast;
  final ValueChanged<String>? onOpenSubject;
  final ValueChanged<String>? onQuickPrompt;
  final VoidCallback? onOpenDueRetest;
  final EduBoardSurface? boardSurface;

  /// Deterministic clock override for time-of-day study greetings.
  final DateTime? now;

  /// Optional explicit count for the due-retest pill; defaults to summing [subjects].
  final int? dueRetestCount;

  /// Optional onboarding profile powering the collapsible day-one exploration
  /// checklist on non-rail Study Desk layouts.
  final EduOnboardingProfile? onboardingProfile;
  final ValueChanged<EduFirstDayMilestone>? onTriggerMilestone;
  final VoidCallback? onDismissFirstDayChecklist;
  final VoidCallback? onReplayOnboarding;

  /// Effective count of due spaced-retest items shown in the amber status pill.
  int get effectiveDueRetestCount {
    if (dueRetestCount != null) return math.max(0, dueRetestCount!);
    var total = 0;
    for (final s in subjects) {
      if (s.dueRetestCount > 0) total += s.dueRetestCount;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final effectiveNow = now ?? DateTime.now();
    final greeting = eduStudyDeskGreeting(effectiveNow);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final palette = _DeskPalette.of(context);
    final resumeItem = ledger.resumeItem;
    final dueCount = effectiveDueRetestCount;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final isRail = compactRail || availableWidth < _railBreakpoint;
        final isPhone = !isRail && availableWidth < _tabletBreakpoint;
        final isDiptych = !isRail && !isPhone && availableWidth >= _diptychBreakpoint;

        var staggerIndex = 0;
        Widget enter(Widget child) {
          if (reducedMotion) return child;
          return FadeSlideIn(index: staggerIndex++, child: child);
        }

        final horizontalPad = isRail ? 12.0 : (isPhone ? 16.0 : 24.0);
        final verticalPad = isRail ? 14.0 : (isPhone ? 16.0 : 20.0);

        final statusStrip = _buildStatusStrip(
          context: context,
          palette: palette,
          resumeItem: resumeItem,
          dueCount: dueCount,
          compact: isRail,
        );

        final banner = _buildConnectionSection(context, palette, isRail: isRail);

        final showChecklist =
            !compactRail && onboardingProfile != null && onboardingProfile!.shouldShowFirstDayChecklist;
        final showStandaloneReplayEntry = !compactRail && !showChecklist && onReplayOnboarding != null;
        final english = Localizations.localeOf(context).languageCode == 'en';

        Widget buildOnboardingFooter(double topGap) {
          if (showChecklist) {
            return Padding(
              padding: EdgeInsets.only(top: topGap),
              child: enter(
                EduFirstDayChecklist(
                  profile: onboardingProfile!,
                  english: english,
                  onTriggerMilestone: onTriggerMilestone ?? (_) {},
                  onDismiss: onDismissFirstDayChecklist ?? () {},
                  onReplayOnboarding: onReplayOnboarding,
                ),
              ),
            );
          }
          if (showStandaloneReplayEntry) {
            return Padding(
              padding: EdgeInsets.only(top: topGap * 0.75),
              child: enter(
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('edu-desk-replay-onboarding'),
                    onPressed: onReplayOnboarding,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      english ? 'Revisit studio setup' : '重新定制书桌偏好',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.inkMuted,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return const SizedBox.shrink();
        }

        final deskBody = AnimatedOpacity(
          opacity: connected ? 1.0 : 0.54,
          duration: reducedMotion ? Duration.zero : AppMotion.quick,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (statusStrip != null) ...[
                enter(statusStrip),
                SizedBox(height: isRail ? 12 : (isPhone ? 14 : 18)),
              ],
              if (isRail) ...[
                enter(
                  _CompactImportTile(
                    key: importCardKey,
                    palette: palette,
                    enabled: connected && onImportMaterial != null,
                    onTap: onImportMaterial,
                  ),
                ),
                const SizedBox(height: 12),
                enter(
                  _SubjectNotebookShelf(
                    subjects: subjects,
                    palette: palette,
                    compact: true,
                    enabled: connected && onOpenSubject != null,
                    onOpenSubject: onOpenSubject,
                  ),
                ),
                const SizedBox(height: 12),
                enter(
                  _FocusedStartersBlock(
                    palette: palette,
                    stacked: true,
                    enabled: connected,
                    onQuickPrompt: onQuickPrompt,
                    onStartSprint: onStartSprint,
                    onToggleStepHint: onToggleStepHint,
                    stepHintActive: stepHintActive,
                    onSearchSource: onSearchSource,
                  ),
                ),
                buildOnboardingFooter(12),
              ] else if (isPhone) ...[
                enter(
                  _PhoneImportPrimaryAction(
                    key: importPrimaryKey,
                    palette: palette,
                    enabled: connected && onImportMaterial != null,
                    onTap: onImportMaterial,
                  ),
                ),
                const SizedBox(height: 12),
                enter(
                  _CompactBoardHeroCard(
                    key: compactBoardCardKey,
                    surface: boardSurface,
                    enabled: connected,
                    onOpen: onOpenBoard,
                    onStartLecture: onStartBoardLecture,
                  ),
                ),
                const SizedBox(height: 16),
                enter(
                  _SubjectNotebookShelf(
                    subjects: subjects,
                    palette: palette,
                    compact: false,
                    enabled: connected && onOpenSubject != null,
                    onOpenSubject: onOpenSubject,
                  ),
                ),
                const SizedBox(height: 14),
                enter(
                  _FocusedStartersBlock(
                    palette: palette,
                    stacked: false,
                    enabled: connected,
                    onQuickPrompt: onQuickPrompt,
                    onStartSprint: onStartSprint,
                    onToggleStepHint: onToggleStepHint,
                    stepHintActive: stepHintActive,
                    onSearchSource: onSearchSource,
                  ),
                ),
                buildOnboardingFooter(14),
              ] else ...[
                enter(
                  _buildWideCenterpiece(
                    palette: palette,
                    diptych: isDiptych,
                  ),
                ),
                const SizedBox(height: 18),
                enter(
                  _SubjectNotebookShelf(
                    subjects: subjects,
                    palette: palette,
                    compact: false,
                    enabled: connected && onOpenSubject != null,
                    onOpenSubject: onOpenSubject,
                  ),
                ),
                const SizedBox(height: 16),
                enter(
                  _FocusedStartersBlock(
                    palette: palette,
                    stacked: false,
                    enabled: connected,
                    onQuickPrompt: onQuickPrompt,
                    onStartSprint: onStartSprint,
                    onToggleStepHint: onToggleStepHint,
                    stepHintActive: stepHintActive,
                    onSearchSource: onSearchSource,
                  ),
                ),
                buildOnboardingFooter(16),
              ],
            ],
          ),
        );

        final content = Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: verticalPad),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isRail ? availableWidth : _maxDeskWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  enter(
                    _EditorialHeader(
                      greeting: greeting,
                      now: effectiveNow,
                      palette: palette,
                      isRail: isRail,
                      isPhone: isPhone,
                    ),
                  ),
                  if (banner != null) ...[
                    SizedBox(height: isRail ? 10 : 12),
                    enter(banner),
                  ],
                  SizedBox(height: isRail ? 12 : (isPhone ? 12 : 16)),
                  deskBody,
                ],
              ),
            ),
          ),
        );

        if (constraints.hasBoundedHeight) {
          return SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Align(
                alignment: isRail ? Alignment.topCenter : const Alignment(0, -0.15),
                child: content,
              ),
            ),
          );
        }
        return content;
      },
    );
  }

  Widget? _buildConnectionSection(BuildContext context, _DeskPalette palette, {required bool isRail}) {
    if (connectionBanner != null) return connectionBanner;
    if (connected) return null;
    return _DisconnectedNotice(key: disconnectedBannerKey, palette: palette, compact: isRail);
  }

  Widget? _buildStatusStrip({
    required BuildContext context,
    required _DeskPalette palette,
    required StudyLedgerItem? resumeItem,
    required int dueCount,
    required bool compact,
  }) {
    if (resumeItem == null && dueCount <= 0) return null;
    return Wrap(
      spacing: compact ? 6 : 8,
      runSpacing: compact ? 6 : 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (resumeItem != null)
          _ResumeStudyPill(
            key: resumePillKey,
            item: resumeItem,
            palette: palette,
            compact: compact,
            enabled: connected && onResumeLast != null,
            onTap: onResumeLast == null ? null : () => onResumeLast!(resumeItem),
          ),
        if (dueCount > 0)
          _DueRetestPill(
            key: dueRetestPillKey,
            count: dueCount,
            palette: palette,
            compact: compact,
            enabled: connected && onOpenDueRetest != null,
            onTap: onOpenDueRetest,
          ),
      ],
    );
  }

  Widget _buildWideCenterpiece({required _DeskPalette palette, required bool diptych}) {
    final openBoard = onOpenBoard ?? onStartBoardLecture ?? _noop;
    final startLecture = onStartBoardLecture ?? onOpenBoard ?? _noop;
    final boardEnabled = connected && (onOpenBoard != null || onStartBoardLecture != null);

    final heroTile = EduBoardHeroTile(
      key: boardHeroKey,
      surface: boardSurface,
      enabled: boardEnabled,
      onOpen: openBoard,
      onStartLecture: startLecture,
    );

    final intakeCard = _MaterialIntakeCard(
      key: importCardKey,
      palette: palette,
      horizontal: !diptych,
      enabled: connected && onImportMaterial != null,
      onTap: onImportMaterial,
    );

    if (!diptych) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heroTile,
          const SizedBox(height: 12),
          intakeCard,
        ],
      );
    }

    // Avoid IntrinsicHeight around EduBoardHeroTile because it uses LayoutBuilder internally.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 13, child: heroTile),
        const SizedBox(width: 14),
        Expanded(flex: 7, child: intakeCard),
      ],
    );
  }

  static void _noop() {}
}

// ── Warm Academic Color Tokens ────────────────────────────────────────────────

@immutable
class _DeskPalette {
  const _DeskPalette({
    required this.isDark,
    required this.scheme,
    required this.dsh,
    required this.paperCard,
    required this.paperCardMuted,
    required this.hairline,
    required this.dashBorder,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.warmAmberBg,
    required this.warmAmberBorder,
    required this.warmAmberFg,
    required this.warmAmberIcon,
    required this.resumeBg,
    required this.resumeBorder,
    required this.eyebrowTint,
  });

  final bool isDark;
  final ColorScheme scheme;
  final DshColors dsh;
  final Color paperCard;
  final Color paperCardMuted;
  final Color hairline;
  final Color dashBorder;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color warmAmberBg;
  final Color warmAmberBorder;
  final Color warmAmberFg;
  final Color warmAmberIcon;
  final Color resumeBg;
  final Color resumeBorder;
  final Color eyebrowTint;

  static _DeskPalette of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);

    final paperCard = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.03), scheme.surfaceContainerLow)
        : Color.alphaBlend(const Color(0x0A9B7D4E), scheme.surfaceContainerLowest);
    final paperCardMuted = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.045), scheme.surfaceContainer)
        : Color.alphaBlend(const Color(0x0E9B7D4E), scheme.surfaceContainerLow);

    return _DeskPalette(
      isDark: isDark,
      scheme: scheme,
      dsh: dsh,
      paperCard: paperCard,
      paperCardMuted: paperCardMuted,
      hairline: scheme.outlineVariant.withValues(alpha: isDark ? 0.65 : 0.78),
      dashBorder: isDark
          ? scheme.primary.withValues(alpha: 0.34)
          : Color.alphaBlend(scheme.primary.withValues(alpha: 0.28), scheme.outlineVariant),
      inkPrimary: scheme.onSurface,
      inkSecondary: scheme.onSurfaceVariant,
      inkMuted: dsh.textTertiary,
      warmAmberBg: dsh.warningContainer,
      warmAmberBorder: dsh.warning.withValues(alpha: isDark ? 0.42 : 0.30),
      warmAmberFg: dsh.onWarningContainer,
      warmAmberIcon: dsh.warning,
      resumeBg: isDark
          ? scheme.surfaceContainerHigh.withValues(alpha: 0.78)
          : Color.alphaBlend(const Color(0x0A8F7347), scheme.surfaceContainerHigh),
      resumeBorder: scheme.outlineVariant.withValues(alpha: isDark ? 0.58 : 0.72),
      eyebrowTint: isDark ? scheme.primary : Color.alphaBlend(scheme.primary.withValues(alpha: 0.75), dsh.success),
    );
  }

  (Color fg, Color bg) starterColors(EduDeskStarterTone tone) => switch (tone) {
    EduDeskStarterTone.sage => (dsh.success, dsh.successContainer),
    EduDeskStarterTone.ink => (dsh.info, dsh.infoContainer),
    EduDeskStarterTone.amber => (dsh.warning, dsh.warningContainer),
  };

  (Color spine, Color softBg, Color onSoft) subjectAccent(String id) {
    final idx = DshColors.identityIndex(id, dsh.identity.length);
    final softBg = dsh.identity[idx];
    final onSoft = dsh.onIdentity[idx];
    return (onSoft, softBg, onSoft);
  }
}

// ── Editorial Header ──────────────────────────────────────────────────────────

class _EditorialHeader extends StatelessWidget {
  const _EditorialHeader({
    required this.greeting,
    required this.now,
    required this.palette,
    required this.isRail,
    required this.isPhone,
  });

  final EduDeskGreeting greeting;
  final DateTime now;
  final _DeskPalette palette;
  final bool isRail;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeStyle = DshThemeStyle.of(context);

    final baseHeadline = isRail
        ? (theme.textTheme.titleLarge ?? const TextStyle(fontSize: 19)).copyWith(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            height: 1.26,
            letterSpacing: -0.2,
            color: palette.inkPrimary,
          )
        : (isPhone ? theme.textTheme.headlineSmall : theme.textTheme.headlineMedium)?.copyWith(
              fontSize: isPhone ? 23 : 28,
              fontWeight: FontWeight.w700,
              height: 1.22,
              letterSpacing: -0.35,
              color: palette.inkPrimary,
            ) ??
            TextStyle(
              fontSize: isPhone ? 23 : 28,
              fontWeight: FontWeight.w700,
              height: 1.22,
              letterSpacing: -0.35,
              color: palette.inkPrimary,
            );

    final headlineStyle = !isRail && themeStyle.emptyState.useReadingFontForGreeting
        ? themeStyle.readingTextStyle(baseHeadline)
        : baseHeadline;

    final dateTag = '${now.month}月${now.day}日';

    return Semantics(
      header: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: isRail ? 20 : 22,
                height: isRail ? 20 : 22,
                decoration: BoxDecoration(
                  color: palette.eyebrowTint.withValues(alpha: palette.isDark ? 0.16 : 0.12),
                  borderRadius: BorderRadius.circular(AppShape.xs),
                ),
                child: Icon(AppIcons.school, size: isRail ? 12 : 13, color: palette.eyebrowTint),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  isRail ? greeting.eyebrow : '$dateTag · ${greeting.eyebrow}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.inkMuted,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: isRail ? 6 : 8),
          Text(
            isRail ? greeting.compactHeadline : greeting.headline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: headlineStyle,
          ),
          if (!isRail) ...[
            const SizedBox(height: 5),
            Text(
              greeting.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.inkMuted,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Disconnected Fallback Notice ──────────────────────────────────────────────

class _DisconnectedNotice extends StatelessWidget {
  const _DisconnectedNotice({super.key, required this.palette, required this.compact});

  final _DeskPalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14, vertical: compact ? 8 : 10),
      decoration: ShapeDecoration(
        color: palette.paperCardMuted,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.md, width: 0.9),
      ),
      child: Row(
        children: [
          Icon(AppIcons.reconnecting, size: 15, color: palette.inkSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              compact ? '学习引擎连接中…' : '学习引擎正在准备中，连接完成后即可开始板书与解题',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.inkSecondary,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Gentle Top Status Pills (Resume + Due Retest) ─────────────────────────────

class _ResumeStudyPill extends StatelessWidget {
  const _ResumeStudyPill({
    super.key,
    required this.item,
    required this.palette,
    required this.compact,
    required this.enabled,
    required this.onTap,
  });

  final StudyLedgerItem item;
  final _DeskPalette palette;
  final bool compact;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = '继续上次：${item.label}';
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    return Semantics(
      button: true,
      enabled: tap != null,
      label: '$label，${item.status.badge}',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: Material(
          color: palette.resumeBg,
          shape: StadiumBorder(side: BorderSide(color: palette.resumeBorder, width: 0.85)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 6 : 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.history, size: compact ? 14 : 15, color: palette.scheme.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.inkPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(AppIcons.disclosure, size: 13, color: palette.inkMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DueRetestPill extends StatelessWidget {
  const _DueRetestPill({
    super.key,
    required this.count,
    required this.palette,
    required this.compact,
    required this.enabled,
    required this.onTap,
  });

  final int count;
  final _DeskPalette palette;
  final bool compact;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = '今日到期复测 ($count)';
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    return Semantics(
      button: true,
      enabled: tap != null,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: Material(
          color: palette.warmAmberBg,
          shape: StadiumBorder(side: BorderSide(color: palette.warmAmberBorder, width: 0.9)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 6 : 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.reminder, size: compact ? 14 : 15, color: palette.warmAmberIcon),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.warmAmberFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(AppIcons.disclosure, size: 13, color: palette.warmAmberIcon),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Tactile "一拍/一拖进卷" Intake Card (Tablet/Desktop) ──────────────────────

class _MaterialIntakeCard extends StatelessWidget {
  const _MaterialIntakeCard({
    super.key,
    required this.palette,
    required this.horizontal,
    required this.enabled,
    required this.onTap,
  });

  final _DeskPalette palette;
  final bool horizontal;
  final bool enabled;
  final VoidCallback? onTap;

  static const _formats = ['PDF', 'PPTX', 'DOCX', '拍照'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    return Semantics(
      button: true,
      enabled: tap != null,
      label: '一拍或一拖进卷，支持 PDF、PPTX、DOCX 与拍照，自动遮答案，读出第 1 题就开练',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: CustomPaint(
          foregroundPainter: _DashedRoundedRectPainter(
            color: palette.dashBorder,
            radius: 22,
            strokeWidth: 1.2,
            dashLength: 6.5,
            gapLength: 4.5,
          ),
          child: Material(
            color: palette.paperCard,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tap,
              borderRadius: BorderRadius.circular(22),
              child: horizontal ? _buildHorizontal(theme) : _buildVertical(theme),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVertical(ThemeData theme) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 238),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _PaperMaskGlyph(palette: palette),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: palette.dsh.successContainer.withValues(alpha: palette.isDark ? 0.75 : 0.85),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.hideSecret, size: 12, color: palette.dsh.onSuccessContainer),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '自动遮答案',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.dsh.onSuccessContainer,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '一拍 / 一拖进卷',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              color: palette.inkPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'PDF · PPTX · DOCX · 拍照，自动遮答案，读出第 1 题就开练',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: palette.inkSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final fmt in _formats)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: palette.paperCardMuted,
                    borderRadius: BorderRadius.circular(AppShape.xs),
                    border: Border.all(color: palette.hairline, width: 0.7),
                  ),
                  child: Text(
                    fmt,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: palette.inkMuted,
                      fontWeight: FontWeight.w600,
                      fontSize: 10.5,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: palette.scheme.primaryContainer.withValues(alpha: palette.isDark ? 0.65 : 0.78),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.fileNew, size: 14, color: palette.scheme.onPrimaryContainer),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '导入试卷 / 拍一道题',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: palette.scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildHorizontal(ThemeData theme) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    child: Row(
      children: [
        _PaperMaskGlyph(palette: palette),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '一拍 / 一拖进卷',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: palette.inkPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'PDF · PPTX · DOCX · 拍照，自动遮答案，读出第 1 题就开练',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Icon(AppIcons.disclosure, size: 16, color: palette.inkMuted),
      ],
    ),
  );
}

/// Tactile miniature sheet icon with a masked-answer strip.
class _PaperMaskGlyph extends StatelessWidget {
  const _PaperMaskGlyph({required this.palette});

  final _DeskPalette palette;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: palette.scheme.primaryContainer.withValues(alpha: palette.isDark ? 0.55 : 0.72),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: palette.scheme.primary.withValues(alpha: 0.22)),
    ),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Icon(AppIcons.camera, size: 19, color: palette.scheme.primary),
        Positioned(
          bottom: 5,
          right: 5,
          child: Container(
            width: 10,
            height: 3.5,
            decoration: BoxDecoration(
              color: palette.dsh.warning,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ],
    ),
  );
}

// ── Phone Prominent Intake CTA ────────────────────────────────────────────────

class _PhoneImportPrimaryAction extends StatelessWidget {
  const _PhoneImportPrimaryAction({
    super.key,
    required this.palette,
    required this.enabled,
    required this.onTap,
  });

  final _DeskPalette palette;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    return Semantics(
      button: true,
      enabled: tap != null,
      label: '导入试卷或拍一道题，支持 PDF、PPTX、DOCX 与拍照，自动遮答案',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: Material(
          color: palette.scheme.primary,
          shape: Squircle.border(AppShape.lg),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: Squircle.border(AppShape.lg),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: palette.scheme.onPrimary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(AppIcons.camera, size: 20, color: palette.scheme.onPrimary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '导入试卷/拍一道题',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: palette.scheme.onPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'PDF · PPTX · DOCX · 拍照，自动遮答案',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.scheme.onPrimary.withValues(alpha: 0.86),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(AppIcons.disclosure, size: 17, color: palette.scheme.onPrimary.withValues(alpha: 0.9)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Phone Compact Hero Board Card ─────────────────────────────────────────────

class _CompactBoardHeroCard extends StatelessWidget {
  const _CompactBoardHeroCard({
    super.key,
    required this.surface,
    required this.enabled,
    required this.onOpen,
    required this.onStartLecture,
  });

  final EduBoardSurface? surface;
  final bool enabled;
  final VoidCallback? onOpen;
  final VoidCallback? onStartLecture;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final boardPalette = EduBoardTilePalette.forContext(context, surface);
    final openHandler = enabled && (onOpen != null || onStartLecture != null)
        ? () {
            Feel.tick();
            (onOpen ?? onStartLecture)!();
          }
        : null;
    final lectureHandler = enabled && (onStartLecture != null || onOpen != null)
        ? () {
            Feel.tick();
            (onStartLecture ?? onOpen)!();
          }
        : null;

    return Semantics(
      container: true,
      label: '互动白板桌，边写边讲，支持开始讲解或展开白板',
      child: Pressable(
        enabled: openHandler != null,
        child: Container(
          decoration: BoxDecoration(
            color: boardPalette.boardBg,
            borderRadius: BorderRadius.circular(AppShape.lg),
            border: Border.all(color: boardPalette.frameBorder, width: 1.15),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: openHandler,
              borderRadius: BorderRadius.circular(AppShape.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: boardPalette.pillBg,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: boardPalette.pillBorder),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(color: boardPalette.accent, shape: BoxShape.circle),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '互动白板桌',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: boardPalette.inkSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                boardPalette.isDark ? '护眼黑板' : '暖白板',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(color: boardPalette.inkMuted),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '边写边讲 · 手写验算',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: boardPalette.inkPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '逐笔板书、红圈批注与随时追问',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: boardPalette.inkSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: EduStudyDesk.compactBoardLectureKey,
                              onPressed: lectureHandler,
                              style: FilledButton.styleFrom(
                                backgroundColor: boardPalette.accent,
                                foregroundColor: boardPalette.onAccent,
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                                shape: const StadiumBorder(),
                                textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              icon: const Icon(AppIcons.play, size: 13),
                              label: const Text('开始讲解'),
                            ),
                            OutlinedButton.icon(
                              key: EduStudyDesk.compactBoardOpenKey,
                              onPressed: openHandler,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: boardPalette.secondaryBtnBg,
                                foregroundColor: boardPalette.inkPrimary,
                                side: BorderSide(color: boardPalette.secondaryBtnBorder),
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                shape: const StadiumBorder(),
                                textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              icon: Icon(AppIcons.fullscreen, size: 13, color: boardPalette.inkSecondary),
                              label: const Text('展开白板'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  EduBoardDeskTrayRail(palette: boardPalette, compact: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Compact Rail Intake Tile (256dp Split Rail) ───────────────────────────────

class _CompactImportTile extends StatelessWidget {
  const _CompactImportTile({
    super.key,
    required this.palette,
    required this.enabled,
    required this.onTap,
  });

  final _DeskPalette palette;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    return Semantics(
      button: true,
      enabled: tap != null,
      label: '一拍或一拖进卷，自动遮答案，读出第 1 题就开练',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: CustomPaint(
          foregroundPainter: _DashedRoundedRectPainter(
            color: palette.dashBorder,
            radius: AppShape.md,
            strokeWidth: 1.0,
            dashLength: 5.0,
            gapLength: 4.0,
          ),
          child: Material(
            color: palette.paperCard,
            borderRadius: AppShape.radiusMd,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tap,
              borderRadius: AppShape.radiusMd,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: palette.scheme.primaryContainer.withValues(alpha: palette.isDark ? 0.55 : 0.78),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(AppIcons.camera, size: 16, color: palette.scheme.primary),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '一拍 / 一拖进卷',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: palette.inkPrimary,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '自动遮答案，第 1 题即开练',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inkMuted,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(AppIcons.disclosure, size: 14, color: palette.inkMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Horizontal Subject Notebook Shelf ─────────────────────────────────────────

class _SubjectNotebookShelf extends StatelessWidget {
  const _SubjectNotebookShelf({
    required this.subjects,
    required this.palette,
    required this.compact,
    required this.enabled,
    required this.onOpenSubject,
  });

  final List<EduDeskSubjectChip> subjects;
  final _DeskPalette palette;
  final bool compact;
  final bool enabled;
  final ValueChanged<String>? onOpenSubject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (subjects.isEmpty) {
      return Container(
        key: EduStudyDesk.subjectShelfEmptyKey,
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: compact ? 6 : 7),
        decoration: BoxDecoration(
          color: palette.paperCardMuted.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(AppShape.sm),
        ),
        child: Row(
          children: [
            Icon(AppIcons.skill, size: 14, color: palette.inkMuted),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                '导入课件或粘贴一道题，自动按科目整理',
                maxLines: compact ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkMuted,
                  fontSize: compact ? 11.5 : 12.5,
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
            Icon(AppIcons.skill, size: compact ? 13 : 14, color: palette.inkMuted),
            const SizedBox(width: 6),
            Text(
              '科目书架',
              style: theme.textTheme.labelMedium?.copyWith(
                color: palette.inkSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${subjects.length} 科',
              style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
            ),
          ],
        ),
        SizedBox(height: compact ? 7 : 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              for (var i = 0; i < subjects.length; i++) ...[
                if (i > 0) SizedBox(width: compact ? 7 : 9),
                _SubjectNotebookTab(
                  key: EduStudyDesk.subjectChipKey(subjects[i].id),
                  subject: subjects[i],
                  palette: palette,
                  compact: compact,
                  enabled: enabled,
                  onTap: onOpenSubject == null ? null : () => onOpenSubject!(subjects[i].id),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SubjectNotebookTab extends StatelessWidget {
  const _SubjectNotebookTab({
    super.key,
    required this.subject,
    required this.palette,
    required this.compact,
    required this.enabled,
    required this.onTap,
  });

  final EduDeskSubjectChip subject;
  final _DeskPalette palette;
  final bool compact;
  final bool enabled;
  final VoidCallback? onTap;

  String? get _examLabel {
    final days = subject.daysUntilExam;
    if (days == null) return null;
    if (days <= 0) return '今日考';
    return '$days天后考';
  }

  String get _metaSummary {
    final parts = <String>[];
    if (subject.pendingCount > 0) parts.add('待过 ${subject.pendingCount}');
    if (subject.dueRetestCount > 0) parts.add('复测 ${subject.dueRetestCount}');
    if (parts.isEmpty && subject.materialCount > 0) parts.add('${subject.materialCount} 份资料');
    if (parts.isEmpty) parts.add('已整理');
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (spineColor, _, _) = palette.subjectAccent(subject.id);
    final exam = _examLabel;
    final examUrgent = subject.daysUntilExam != null && subject.daysUntilExam! <= 7;
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    final semanticsParts = [
      subject.name,
      ?exam,
      _metaSummary,
    ];

    return Semantics(
      button: true,
      enabled: tap != null,
      label: semanticsParts.join('，'),
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: compact ? 116 : 138,
            maxWidth: compact ? 172 : 216,
          ),
          child: Material(
            color: palette.paperCard,
            shape: AppShape.outlined(palette.hairline, radius: AppShape.md, width: 0.85),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tap,
              customBorder: Squircle.border(AppShape.md),
              child: Padding(
                padding: EdgeInsets.fromLTRB(compact ? 9 : 11, compact ? 8 : 9, compact ? 10 : 12, compact ? 8 : 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 3.5,
                      height: compact ? 30 : 34,
                      decoration: BoxDecoration(
                        color: spineColor.withValues(alpha: palette.isDark ? 0.85 : 0.78),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    SizedBox(width: compact ? 8 : 9),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  subject.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: palette.inkPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: compact ? 12.5 : 13.5,
                                  ),
                                ),
                              ),
                              if (exam != null) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: examUrgent ? palette.warmAmberBg : palette.paperCardMuted,
                                    borderRadius: BorderRadius.circular(AppShape.xs),
                                  ),
                                  child: Text(
                                    exam,
                                    maxLines: 1,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: examUrgent ? palette.warmAmberFg : palette.inkMuted,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _metaSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: subject.dueRetestCount > 0 ? palette.warmAmberIcon : palette.inkMuted,
                              fontWeight: subject.dueRetestCount > 0 ? FontWeight.w600 : FontWeight.w500,
                              fontSize: compact ? 11 : 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 3-Pill Focused Study Starters ─────────────────────────────────────────────

class _FocusedStartersBlock extends StatelessWidget {
  const _FocusedStartersBlock({
    required this.palette,
    required this.stacked,
    required this.enabled,
    required this.onQuickPrompt,
    required this.onStartSprint,
    this.onToggleStepHint,
    this.stepHintActive = false,
    this.onSearchSource,
  });

  final _DeskPalette palette;
  final bool stacked;
  final bool enabled;
  final ValueChanged<String>? onQuickPrompt;
  final VoidCallback? onStartSprint;
  final VoidCallback? onToggleStepHint;
  final bool stepHintActive;
  final VoidCallback? onSearchSource;

  VoidCallback? _handlerFor(EduDeskQuickStarter starter) {
    if (starter.id == 'source' && onSearchSource != null) {
      return onSearchSource;
    }
    if (!enabled) return null;
    if (starter.id == 'hint' && onToggleStepHint != null) {
      return onToggleStepHint;
    }
    if (starter.triggersSprint && onStartSprint != null) {
      return onStartSprint;
    }
    if (onQuickPrompt != null) {
      return () => onQuickPrompt!(starter.prompt);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (stacked) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < eduDeskQuickStarters.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _StarterPill(
              key: eduDeskQuickStarters[i].key,
              starter: eduDeskQuickStarters[i],
              palette: palette,
              expand: true,
              selected: eduDeskQuickStarters[i].id == 'hint' && stepHintActive,
              onTap: _handlerFor(eduDeskQuickStarters[i]),
            ),
          ],
        ],
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final starter in eduDeskQuickStarters)
          _StarterPill(
            key: starter.key,
            starter: starter,
            palette: palette,
            expand: false,
            selected: starter.id == 'hint' && stepHintActive,
            onTap: _handlerFor(starter),
          ),
      ],
    );
  }
}

class _StarterPill extends StatelessWidget {
  const _StarterPill({
    super.key,
    required this.starter,
    required this.palette,
    required this.expand,
    required this.onTap,
    this.selected = false,
  });

  final EduDeskQuickStarter starter;
  final _DeskPalette palette;
  final bool expand;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (fg, bg) = palette.starterColors(starter.tone);
    final tap = onTap == null
        ? null
        : () {
            Feel.tick();
            onTap!();
          };

    final borderColor = selected ? fg.withValues(alpha: 0.72) : palette.hairline;
    final fillColor = selected ? bg.withValues(alpha: palette.isDark ? 0.42 : 0.65) : palette.paperCard;
    final borderShape = expand
        ? AppShape.outlined(borderColor, radius: AppShape.md, width: selected ? 1.15 : 0.85)
        : StadiumBorder(side: BorderSide(color: borderColor, width: selected ? 1.15 : 0.85));

    return Semantics(
      button: true,
      selected: selected,
      enabled: tap != null,
      label: starter.label,
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: Material(
          color: fillColor,
          shape: borderShape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: borderShape,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: expand ? 10 : 12,
                vertical: expand ? 8 : 7,
              ),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: bg.withValues(alpha: palette.isDark ? 0.72 : 0.90),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(starter.icon, size: 13.5, color: fg),
                  ),
                  const SizedBox(width: 8),
                  if (expand)
                    Expanded(
                      child: Text(
                        starter.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: palette.inkPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: Text(
                        starter.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: palette.inkPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  if (expand) ...[
                    const SizedBox(width: 4),
                    Icon(AppIcons.disclosure, size: 14, color: palette.inkMuted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Dashed Rounded Rect Painter ───────────────────────────────────────────────

class _DashedRoundedRectPainter extends CustomPainter {
  const _DashedRoundedRectPainter({
    required this.color,
    required this.radius,
    this.strokeWidth = 1.15,
    this.dashLength = 6.0,
    this.gapLength = 4.5,
  });

  final Color color;
  final double radius;
  final double strokeWidth;
  final double dashLength;
  final double gapLength;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(math.max(0, radius - strokeWidth / 2)),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRoundedRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.dashLength != dashLength ||
      oldDelegate.gapLength != gapLength;
}
