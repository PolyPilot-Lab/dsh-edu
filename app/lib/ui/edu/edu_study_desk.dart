// Personal Study Desk home experience for DSH-EDU («学习书桌首页»).
//
// Replaces the generic chatbot empty state ("今天想做点什么？" + 2x2 prompt grid)
// with a calm, tactile, studio-grade academic desk:
// - Deterministic warm editorial time-of-day heading
// - Gentle top status strip (resume last item + due spaced-retest warm amber pill)
// - Centerpiece: first visit shows interactive whiteboard tutorial; subsequent
//   visits enter a blank whiteboard ("今天想学点什么？") with unified click/drop
//   file upload and topic input
// - Narrow ~256dp split-rail mode (compactRail): calm vertical quick-ask desk
// - Horizontal subject notebook shelf with exam countdown & pending badges
// - 3-pill focused study starters (解题提示 / 查找讲义原文 / 考前复习)

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../desktop/desktop_file_drop.dart' show readDroppedDesktopFile;
import '../../edu/edu_onboarding_profile.dart';
import '../../feel/feel.dart';
import '../../state/study_ledger_state.dart';
import '../board/edu_board_hero_tile.dart';
import '../board/edu_home_blank_board_card.dart';
import '../common/desktop_file_drop_zone.dart';
import '../common/fade_in.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_first_day_checklist.dart';
import 'edu_desk_glass.dart';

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
      eyebrow: '晨间',
      headline: '早安',
      compactHeadline: '早安',
      subtitle: '',
    );
  }
  if (h >= 9 && h < 12) {
    return const EduDeskGreeting(
      eyebrow: '上午',
      headline: '上午好',
      compactHeadline: '上午好',
      subtitle: '',
    );
  }
  if (h >= 12 && h < 14) {
    return const EduDeskGreeting(
      eyebrow: '午间',
      headline: '午安',
      compactHeadline: '午安',
      subtitle: '',
    );
  }
  if (h >= 14 && h < 18) {
    return const EduDeskGreeting(
      eyebrow: '午后',
      headline: '下午好',
      compactHeadline: '下午好',
      subtitle: '',
    );
  }
  if (h >= 18 && h < 22) {
    return const EduDeskGreeting(
      eyebrow: '晚间',
      headline: '晚上好',
      compactHeadline: '晚上好',
      subtitle: '',
    );
  }
  return const EduDeskGreeting(
    eyebrow: '夜读',
    headline: '夜深了',
    compactHeadline: '夜深了',
    subtitle: '',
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
    this.showBoardTutorial = true,
    this.onBoardTutorialDisplayed,
    this.onOpenBoard,
    this.onStartBoardLecture,
    this.onDismissBoardTutorial,
    this.onReplayBoardTutorial,
    this.onImportMaterial,
    this.onDropFile,
    this.onDropFileError,
    this.captureDropScope,
    this.onSubmitBoardTopic,
    this.dropFileReader = readDroppedDesktopFile,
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
  static const blankBoardCardKey = EduHomeBlankBoardCard.cardKey;
  static const compactBoardCardKey = ValueKey('edu-desk-board-compact');
  static const compactBoardOpenKey = ValueKey('edu-desk-board-compact-open');
  static const compactBoardLectureKey = ValueKey('edu-desk-board-compact-lecture');
  static const compactBoardSkipTutorialKey = ValueKey('edu-desk-board-compact-skip-tutorial');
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
  static const double _diptychBreakpoint = 840.0;

  final StudyLedger ledger;
  final List<EduDeskSubjectChip> subjects;

  /// When true (or available width < 340dp), collapses to a calm vertical quick-ask rail.
  final bool compactRail;
  final bool connected;

  /// Optional engine-starting / reconnect banner supplied by the host screen.
  final Widget? connectionBanner;

  /// When `true` (first home visit), displays the interactive whiteboard
  /// tutorial showcase. When `false` (subsequent visits), displays the calm
  /// blank whiteboard ("今天想学点什么？") with unified drop/click upload &
  /// topic input.
  final bool showBoardTutorial;
  final VoidCallback? onBoardTutorialDisplayed;

  final VoidCallback? onOpenBoard;
  final VoidCallback? onStartBoardLecture;
  final VoidCallback? onDismissBoardTutorial;
  final VoidCallback? onReplayBoardTutorial;
  final VoidCallback? onImportMaterial;
  final ValueChanged<({String name, Uint8List bytes})>? onDropFile;
  final ValueChanged<String>? onDropFileError;
  final DesktopDropScope Function()? captureDropScope;
  final bool Function(String topic)? onSubmitBoardTopic;
  final DesktopFileDropReader dropFileReader;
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
    final effectiveNow = now ?? clock.now();
    final greeting = eduStudyDeskGreeting(effectiveNow);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final palette = _DeskPalette.of(context);
    final resumeItem = ledger.resumeItem;
    final dueCount = effectiveDueRetestCount;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
        final isRail = compactRail || availableWidth < _railBreakpoint;
        final isPhone = !isRail && availableWidth < _tabletBreakpoint;
        final isDiptych =
            !isRail &&
            !isPhone &&
            availableWidth >= _diptychBreakpoint &&
            MediaQuery.textScalerOf(context).scale(14) <= 18;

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
          showStandaloneSprint:
              !isRail &&
              onStartSprint != null &&
              (ledger.items.isNotEmpty ||
                  dueCount > 0 ||
                  subjects.any((s) => s.pendingCount > 0 || s.materialCount > 0)),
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
                      english ? 'Studio setup' : '书桌设置',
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
              if (statusStrip != null) ...[enter(statusStrip), SizedBox(height: isRail ? 12 : (isPhone ? 14 : 18))],
              if (isRail) ...[
                enter(
                  _CompactImportTile(
                    key: importCardKey,
                    palette: palette,
                    enabled: connected && onImportMaterial != null,
                    onTap: onImportMaterial,
                  ),
                ),
                if (!palette.simplified || subjects.isNotEmpty) ...[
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
                ],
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
                if (showBoardTutorial) ...[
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
                    _observeTutorial(
                      _CompactBoardHeroCard(
                        key: compactBoardCardKey,
                        surface: boardSurface,
                        enabled: connected,
                        onOpen: onOpenBoard,
                        onStartLecture: onStartBoardLecture,
                        onDismissTutorial: onDismissBoardTutorial,
                      ),
                    ),
                  ),
                ] else
                  enter(_buildBlankBoardCenterpiece(compact: true)),
                if (!palette.simplified || subjects.isNotEmpty) ...[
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
                ],
                buildOnboardingFooter(14),
              ] else ...[
                enter(_buildWideCenterpiece(palette: palette, diptych: isDiptych)),
                if (!palette.simplified || subjects.isNotEmpty) ...[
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
                ],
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
                  if (banner != null) ...[SizedBox(height: isRail ? 10 : 12), enter(banner)],
                  SizedBox(height: isRail || isPhone ? 12 : 24),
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
              child: Align(alignment: isRail ? Alignment.topCenter : const Alignment(0, -0.10), child: content),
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
    required bool showStandaloneSprint,
    required bool compact,
  }) {
    final showActions = !compact && (onToggleStepHint != null || onSearchSource != null);
    final showSprint = showStandaloneSprint || (showActions && onStartSprint != null);
    if (resumeItem == null && dueCount <= 0 && !showSprint && !showActions) return null;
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
        if (showActions)
          _FocusedStartersBlock(
            palette: palette,
            stacked: false,
            enabled: connected,
            onQuickPrompt: null,
            onStartSprint: null,
            onToggleStepHint: onToggleStepHint,
            stepHintActive: stepHintActive,
            onSearchSource: onSearchSource,
          ),
        if (showSprint)
          TextButton.icon(
            key: starterSprintKey,
            onPressed: connected ? onStartSprint : null,
            icon: const Icon(AppIcons.commandTimeout, size: 16),
            label: Text(Localizations.localeOf(context).languageCode == 'en' ? 'Exam review' : '考前复习'),
          ),
      ],
    );
  }

  Widget _buildBlankBoardCenterpiece({required bool compact}) => EduHomeBlankBoardCard(
    key: blankBoardCardKey,
    surface: boardSurface,
    enabled: connected,
    compact: compact,
    onImportMaterial: onImportMaterial,
    onDropFile: onDropFile,
    onDropError: onDropFileError,
    captureDropScope: captureDropScope,
    onSubmitTopic:
        onSubmitBoardTopic ??
        (onQuickPrompt == null
            ? null
            : (topic) {
                onQuickPrompt!(topic);
                return true;
              }),
    onOpenBoard: onOpenBoard,
    onReplayTutorial: onReplayBoardTutorial,
    fileReader: dropFileReader,
  );

  Widget _observeTutorial(Widget card) => _TutorialVisit(
    onDisplayed: onBoardTutorialDisplayed,
    child: card,
  );

  Widget _buildWideCenterpiece({required _DeskPalette palette, required bool diptych}) {
    if (!showBoardTutorial) {
      return _buildBlankBoardCenterpiece(compact: false);
    }

    final openBoard = onOpenBoard ?? onStartBoardLecture ?? _noop;
    final startLecture = onStartBoardLecture ?? onOpenBoard ?? _noop;
    final boardEnabled = connected && (onOpenBoard != null || onStartBoardLecture != null);

    final heroTile = _observeTutorial(
      EduBoardHeroTile(
        key: boardHeroKey,
        surface: boardSurface,
        enabled: boardEnabled,
        onOpen: openBoard,
        onStartLecture: startLecture,
        onDismissTutorial: onDismissBoardTutorial,
      ),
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
        children: [heroTile, const SizedBox(height: 12), intakeCard],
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

class _TutorialVisit extends StatefulWidget {
  const _TutorialVisit({required this.onDisplayed, required this.child});

  final VoidCallback? onDisplayed;
  final Widget child;

  @override
  State<_TutorialVisit> createState() => _TutorialVisitState();
}

class _TutorialVisitState extends State<_TutorialVisit> {
  bool _scheduled = false;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant _TutorialVisit oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onDisplayed == null) {
      _reported = false;
    } else if (!_reported) {
      _scheduleCheck();
    }
  }

  void _scheduleCheck() {
    if (_scheduled || _reported || widget.onDisplayed == null) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback(_checkVisibility);
  }

  void _checkVisibility(Duration _) {
    _scheduled = false;
    if (!mounted || _reported) return;
    final onDisplayed = widget.onDisplayed;
    if (onDisplayed == null) return;
    if (TickerMode.valuesOf(context).enabled && isForegroundRoute(context) && _visible()) {
      _reported = true;
      onDisplayed();
      return;
    }
    // Scrolling or uncovering an Offstage subtree need not rebuild the card.
    // Observe the next frame without requesting one, stopping on first exposure.
    _scheduleCheck();
  }

  bool _visible() {
    final card = context.findRenderObject();
    if (card is! RenderBox || !card.hasSize || !card.attached) return false;
    final view = View.of(context);
    var visible = MatrixUtils.transformRect(card.getTransformTo(null), Offset.zero & card.size);
    visible = visible.intersect(Offset.zero & (view.physicalSize / view.devicePixelRatio));
    RenderObject child = card;
    for (var parent = child.parent; parent != null; parent = child.parent) {
      if (visible.isEmpty || !parent.paintsChild(child)) return false;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) {
        visible = visible.intersect(MatrixUtils.transformRect(parent.getTransformTo(null), clip));
      }
      child = parent;
    }
    return visible.isFinite && !visible.isEmpty;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ── Warm Academic Color Tokens ────────────────────────────────────────────────

@immutable
class _DeskPalette {
  const _DeskPalette({
    required this.isDark,
    required this.simplified,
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
  final bool simplified;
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

    final paperCard = isDark ? theme.cardTheme.color ?? scheme.surfaceContainer : scheme.surfaceContainerLowest;
    final paperCardMuted = isDark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow;

    return _DeskPalette(
      isDark: isDark,
      simplified: EduDeskGlass.simplified(theme),
      scheme: scheme,
      dsh: dsh,
      paperCard: paperCard,
      paperCardMuted: paperCardMuted,
      hairline: scheme.outlineVariant.withValues(alpha: isDark ? 0.65 : 0.78),
      dashBorder: isDark
          ? scheme.outline.withValues(alpha: 0.46)
          : Color.alphaBlend(scheme.primary.withValues(alpha: 0.28), scheme.outlineVariant),
      inkPrimary: scheme.onSurface,
      inkSecondary: scheme.onSurfaceVariant,
      inkMuted: dsh.textTertiary,
      warmAmberBg: dsh.warningContainer,
      warmAmberBorder: dsh.warning.withValues(alpha: isDark ? 0.42 : 0.30),
      warmAmberFg: dsh.onWarningContainer,
      warmAmberIcon: dsh.warning,
      resumeBg: isDark ? scheme.surfaceContainerHigh.withValues(alpha: 0.78) : scheme.surfaceContainerHigh,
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
            letterSpacing: 0,
            color: palette.inkPrimary,
          )
        : (isPhone ? theme.textTheme.headlineSmall : theme.textTheme.headlineMedium)?.copyWith(
                fontSize: isPhone ? 24 : 32,
                fontWeight: FontWeight.w700,
                height: 1.32,
                letterSpacing: 0,
                color: palette.inkPrimary,
              ) ??
              TextStyle(
                fontSize: isPhone ? 24 : 32,
                fontWeight: FontWeight.w700,
                height: 1.32,
                letterSpacing: 0,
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
          if (!palette.simplified) ...[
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
          ],
          Text(
            isRail ? greeting.compactHeadline : greeting.headline.replaceFirst('，', '，\n'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: headlineStyle,
          ),
          if (!isRail && greeting.subtitle.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              greeting.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkMuted, height: 1.55),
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
              '引擎连接中…',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.35),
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
    final label = '继续：${item.label}';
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
          shape: RoundedRectangleBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: palette.resumeBorder, width: 0.85),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 13),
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
    final label = '到期复测 ($count)';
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
          shape: RoundedRectangleBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: palette.warmAmberBorder, width: 0.9),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 13),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tap = enabled && onTap != null
        ? () {
            Feel.tick();
            onTap!();
          }
        : null;

    final content = Material(
      color: palette.isDark ? Colors.transparent : palette.paperCard,
      borderRadius: AppShape.radiusMd,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        focusColor: palette.scheme.primary.withValues(alpha: 0.16),
        borderRadius: AppShape.radiusMd,
        child: horizontal ? _buildHorizontal(theme) : _buildVertical(theme),
      ),
    );

    return Semantics(
      button: true,
      enabled: tap != null,
      label: '导入资料，选择文件、上传图片或粘贴题目',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: palette.isDark ? EduDeskGlass(child: content) : content,
      ),
    );
  }

  Widget _buildVertical(ThemeData theme) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 238),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '试卷与讲义',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: palette.inkPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    height: 1.3,
                    letterSpacing: 0,
                  ),
                ),
                if (!palette.simplified) ...[
                  const SizedBox(height: 6),
                  Text(
                    '选择文件、上传图片或粘贴题目。',
                    style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary, height: 1.55),
                  ),
                ],
              ],
            ),
          ),
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: ShapeDecoration(
              color: palette.scheme.primaryContainer,
              shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.fileNew, size: 16, color: palette.scheme.onPrimaryContainer),
                const SizedBox(width: 7),
                Text(
                  '导入资料',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: palette.scheme.onPrimaryContainer,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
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
                '导入资料',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(color: palette.inkPrimary, fontWeight: FontWeight.w700),
              ),
              if (!palette.simplified) ...[
                const SizedBox(height: 3),
                Text(
                  '选择文件、上传图片或粘贴题目，自动遮挡答案。',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.4),
                ),
              ],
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
      borderRadius: AppShape.radiusMd,
      border: Border.all(color: palette.scheme.primary.withValues(alpha: 0.22)),
    ),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Icon(
          AppIcons.camera,
          size: 19,
          color: palette.isDark ? palette.scheme.primary : palette.scheme.onPrimaryContainer,
        ),
        Positioned(
          bottom: 5,
          right: 5,
          child: Container(
            width: 10,
            height: 3.5,
            decoration: BoxDecoration(color: palette.dsh.warning, borderRadius: BorderRadius.circular(2)),
          ),
        ),
      ],
    ),
  );
}

// ── Phone Prominent Intake CTA ────────────────────────────────────────────────

class _PhoneImportPrimaryAction extends StatelessWidget {
  const _PhoneImportPrimaryAction({super.key, required this.palette, required this.enabled, required this.onTap});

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
      label: '导入资料，选择文件、上传图片或粘贴题目',
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: Material(
          color: palette.scheme.primary,
          shape: Squircle.border(AppShape.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: tap,
            customBorder: Squircle.border(AppShape.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Icon(AppIcons.fileNew, size: 20, color: palette.scheme.onPrimary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '导入资料',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: palette.scheme.onPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        if (!palette.simplified) ...[
                          const SizedBox(height: 2),
                          Text(
                            '选择文件、图片或粘贴题目',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.scheme.onPrimary.withValues(alpha: 0.86),
                            ),
                          ),
                        ],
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
    this.onDismissTutorial,
  });

  final EduBoardSurface? surface;
  final bool enabled;
  final VoidCallback? onOpen;
  final VoidCallback? onStartLecture;
  final VoidCallback? onDismissTutorial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final boardPalette = EduBoardTilePalette.forContext(context, surface);
    final darkDesk = theme.brightness == Brightness.dark;
    final cardInk = darkDesk ? theme.colorScheme.onSurface : boardPalette.inkPrimary;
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
      explicitChildNodes: true,
      child: Pressable(
        enabled: openHandler != null,
        child: Container(
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainer : boardPalette.boardBg,
            borderRadius: AppShape.radiusMd,
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: openHandler,
              canRequestFocus: false,
              excludeFromSemantics: true,
              borderRadius: AppShape.radiusMd,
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
                        if (!EduDeskGlass.simplified(theme)) ...[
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
                                      '互动白板',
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
                        ],
                        Text(
                          onDismissTutorial != null ? '交互白板教程' : (EduDeskGlass.simplified(theme) ? '互动白板' : '边写边讲 · 手写验算'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(color: cardInk, fontWeight: FontWeight.w700),
                        ),
                        if (!EduDeskGlass.simplified(theme)) ...[
                          const SizedBox(height: 3),
                          Text(
                            '跟着板书推导，遇到难点随时提问。',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: boardPalette.inkSecondary, height: 1.4),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: EduStudyDesk.compactBoardLectureKey,
                              onPressed: lectureHandler,
                              style: FilledButton.styleFrom(
                                backgroundColor: theme.colorScheme.primaryContainer,
                                foregroundColor: theme.colorScheme.onPrimaryContainer,
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                                shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
                                textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              icon: const Icon(AppIcons.play, size: 13),
                              label: const Text('播放讲解'),
                            ),
                            OutlinedButton.icon(
                              key: EduStudyDesk.compactBoardOpenKey,
                              onPressed: openHandler,
                              style: OutlinedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                foregroundColor: cardInk,
                                side: BorderSide(color: theme.colorScheme.outlineVariant),
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
                                textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              icon: const Icon(AppIcons.fullscreen, size: 13),
                              label: const Text('打开白板'),
                            ),
                            if (onDismissTutorial != null)
                              TextButton(
                                key: EduStudyDesk.compactBoardSkipTutorialKey,
                                onPressed: enabled
                                    ? () {
                                        Feel.tick();
                                        onDismissTutorial!();
                                      }
                                    : null,
                                style: TextButton.styleFrom(
                                  foregroundColor: cardInk,
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  shape: const StadiumBorder(),
                                  textStyle: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                child: const Text('跳过'),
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
  const _CompactImportTile({super.key, required this.palette, required this.enabled, required this.onTap});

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
      label: '导入资料，选择文件、上传图片或粘贴题目',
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
                            '导入资料',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: palette.inkPrimary,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          if (!palette.simplified) ...[
                            const SizedBox(height: 1),
                            Text(
                              '文件、图片或文字',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted, fontSize: 12),
                            ),
                          ],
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
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 13),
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
                '导入资料后按科目整理',
                maxLines: compact ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkMuted,
                  fontSize: compact ? 12 : 13,
                  height: 1.5,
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
              style: theme.textTheme.labelMedium?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 6),
            Text('${subjects.length} 科', style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted)),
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
    if (subject.pendingCount > 0) parts.add('待练 ${subject.pendingCount}');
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

    final semanticsParts = [subject.name, ?exam, _metaSummary];

    return Semantics(
      button: true,
      enabled: tap != null,
      label: semanticsParts.join('，'),
      excludeSemantics: true,
      onTap: tap,
      child: Pressable(
        enabled: tap != null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: compact ? 116 : 138, maxWidth: compact ? 172 : 216),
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
                                      fontSize: 12,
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
                              fontSize: 12,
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
        for (final starter in eduDeskQuickStarters.where((s) => !s.triggersSprint))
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
        : RoundedRectangleBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: borderColor, width: selected ? 1.15 : 0.85),
          );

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
              padding: EdgeInsets.symmetric(horizontal: expand ? 10 : 12, vertical: 10),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: palette.simplified
                        ? null
                        : BoxDecoration(color: bg.withValues(alpha: 0.90), shape: BoxShape.circle),
                    child: Icon(starter.icon, size: 15, color: fg),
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
