// Calm, distraction-free Academic Studio 3-Minute Daily Closed-Book Micro-Retest
// Arena paired with the 5-class Cognitive Mistake Taxonomy & End-of-Sprint
// Summary Report.
//
// Adapts cleanly across 360x640, 768x1024, and 1280x800 in both light warm
// ivory paper and dark chalk-slate studio modes with zero RenderFlex overflow.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../edu/edu_micro_retest_queue.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_dictation_mic_button.dart';
import 'edu_studio_tokens.dart';

/// A null answer means an explicit reveal. Return an error to withhold
/// feedback and keep the current attempt open for a retry.
typedef EduMicroRetestRecorder = Future<String?> Function(EduMicroRetestItem item, String? answer, bool passed);

/// Opens [EduMicroRetestSheet] in a distraction-free Academic Studio container:
/// a centered study modal dialog on tablet/desktop widths (`>= 720`) and a tall
/// warm-paper bottom sheet on phone widths.
Future<EduMicroRetestSummary?> showEduMicroRetestSheet(
  BuildContext context, {
  required List<EduMicroRetestItem> items,
  bool autoBuildQueue = true,
  int maxItems = 6,
  Duration timeBudget = eduDefaultMicroRetestBudget,
  String? focusSubject,
  DateTime? now,
  bool enableCountdownTimer = true,
  EduMicroRetestVerifier? verifyAnswer,
  EduMicroRetestRecorder? onRecord,
  Widget Function(Widget sheet)? wrap,
  ValueChanged<EduMicroRetestSummary>? onCompleted,
  ValueChanged<String>? onSendWeaknessToTutor,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  Widget panel(BuildContext routeContext) {
    final sheet = EduMicroRetestSheet(
      items: items,
      autoBuildQueue: autoBuildQueue,
      maxItems: maxItems,
      timeBudget: timeBudget,
      focusSubject: focusSubject,
      now: now,
      enableCountdownTimer: enableCountdownTimer,
      isModalContainer: true,
      verifyAnswer: verifyAnswer,
      onRecord: onRecord,
      onCompleted: onCompleted,
      onSendWeaknessToTutor: onSendWeaknessToTutor,
      onClose: () => Navigator.of(routeContext).maybePop(),
    );
    return wrap?.call(sheet) ?? sheet;
  }

  if (size.width >= 720) {
    final dialogWidth = math.min(680.0, size.width - 48);
    final dialogHeight = math.min(760.0, size.height - 48);
    return showGeneralDialog<EduMicroRetestSummary>(
      context: context,
      barrierDismissible: false,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogContext, _, _) => Center(
        child: SizedBox(width: dialogWidth, height: dialogHeight, child: panel(dialogContext)),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduced) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.sheetRise,
          reverseCurve: AppMotion.sheetFall,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved), child: child),
        );
      },
    );
  }

  return showModalBottomSheet<EduMicroRetestSummary>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    sheetAnimationStyle: reduced
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.sheetIn,
            reverseDuration: AppMotion.sheetOut,
            curve: AppMotion.sheetRise,
            reverseCurve: AppMotion.sheetFall,
          ),
    builder: (sheetContext) => FractionallySizedBox(heightFactor: 0.92, child: panel(sheetContext)),
  );
}

/// Calm, distraction-free Academic Studio 3-minute closed-book recall arena.
class EduMicroRetestSheet extends StatefulWidget {
  const EduMicroRetestSheet({
    super.key,
    required this.items,
    this.sessionId,
    this.autoBuildQueue = true,
    this.maxItems = 6,
    this.timeBudget = eduDefaultMicroRetestBudget,
    this.focusSubject,
    this.now,
    this.enableCountdownTimer = true,
    this.isModalContainer = false,
    this.verifyAnswer,
    this.onRecord,
    this.onCompleted,
    this.onSendWeaknessToTutor,
    this.onClose,
  });

  static const Key answerFieldKey = ValueKey<String>('edu_micro_retest_answer_field');
  static const Key submitButtonKey = ValueKey<String>('edu_micro_retest_submit_button');
  static const Key revealButtonKey = ValueKey<String>('edu_micro_retest_reveal_button');
  static const Key nextButtonKey = ValueKey<String>('edu_micro_retest_next_button');
  static const Key passBannerKey = ValueKey<String>('edu_micro_retest_pass_banner');
  static const Key summaryCardKey = ValueKey<String>('edu_micro_retest_summary_card');
  static const Key sendToTutorButtonKey = ValueKey<String>('edu_micro_retest_send_to_tutor');
  static const Key countdownPillKey = ValueKey<String>('edu_micro_retest_countdown_pill');

  static Key mistakeChipKey(EduMistakeCategory category) =>
      ValueKey<String>('edu_micro_retest_mistake_${category.wireValue}');

  static Key ratingButtonKey(EduRecallRating rating) => ValueKey<String>('edu_micro_retest_rating_${rating.wireValue}');

  final List<EduMicroRetestItem> items;

  /// Change this when reusing the same questions in a different conversation.
  final String? sessionId;

  /// When `true` (default), runs [EduMicroRetestQueue.buildQueue] to apply
  /// urgency scoring, deduplication, interleaving, and [timeBudget] capping.
  final bool autoBuildQueue;
  final int maxItems;
  final Duration timeBudget;
  final String? focusSubject;
  final DateTime? now;

  /// Starts a calm 1-second countdown ticker while the arena is active.
  final bool enableCountdownTimer;

  /// Adds rounded modal container chrome when hosted inside a sheet/dialog.
  final bool isModalContainer;

  /// Optional authoritative grader shared by pre-record checks and session scoring.
  final EduMicroRetestVerifier? verifyAnswer;

  /// When provided, persist the first verdict before displaying feedback.
  final EduMicroRetestRecorder? onRecord;

  /// Invoked once when the final card is committed and the summary card opens.
  final ValueChanged<EduMicroRetestSummary>? onCompleted;

  /// Invoked when the student taps the end-of-sprint AI tutor CTA.
  final ValueChanged<String>? onSendWeaknessToTutor;

  /// Optional close handler; falls back to [Navigator.maybePop].
  final VoidCallback? onClose;

  @override
  State<EduMicroRetestSheet> createState() => _EduMicroRetestSheetState();
}

class _EduMicroRetestSheetState extends State<EduMicroRetestSheet> {
  late EduMicroRetestSession _session;
  late List<EduMicroRetestItem> _sourceItems;
  late TextEditingController _answerController;
  late FocusNode _answerFocusNode;

  Timer? _timer;
  int _totalElapsedSeconds = 0;
  int _cardElapsedSeconds = 0;
  int get _remainingSeconds => math.max(0, widget.timeBudget.inSeconds - _totalElapsedSeconds);
  EduMicroRetestSummary? _summary;
  bool _completedNotified = false;
  bool _blockedByRevealBanner = false;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _answerController = TextEditingController();
    _answerFocusNode = FocusNode();
    _initSession(_resolveQueue());
  }

  @override
  void didUpdateWidget(EduMicroRetestSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ownerChanged = widget.sessionId != oldWidget.sessionId;
    final buildSettingsChanged =
        widget.autoBuildQueue &&
        (widget.timeBudget != oldWidget.timeBudget ||
            widget.maxItems != oldWidget.maxItems ||
            widget.focusSubject != oldWidget.focusSubject);
    if (ownerChanged ||
        widget.autoBuildQueue != oldWidget.autoBuildQueue ||
        buildSettingsChanged ||
        !listEquals(widget.items, _sourceItems)) {
      final queue = _resolveQueue();
      if (ownerChanged || !listEquals(queue, _session.queue)) {
        _initSession(queue, previousRun: ownerChanged ? null : _session);
        return;
      }
    }
    if (widget.enableCountdownTimer != oldWidget.enableCountdownTimer) {
      _startTickerIfNeeded();
    }
  }

  List<EduMicroRetestItem> _resolveQueue() {
    _sourceItems = List.unmodifiable(widget.items);
    if (!widget.autoBuildQueue) return _sourceItems;
    return EduMicroRetestQueue.buildQueue(
      _sourceItems,
      maxItems: widget.maxItems,
      timeBudget: widget.timeBudget,
      focusSubject: widget.focusSubject,
      now: widget.now,
    );
  }

  EduAnswerVerification _verifyAnswer(EduMicroRetestItem item, String answer) =>
      widget.verifyAnswer?.call(item, answer) ??
      verifyMicroRetestAnswer(item.expectedAnswer, answer, acceptedAliases: item.acceptedAliases);

  void _initSession(List<EduMicroRetestItem> queue, {EduMicroRetestSession? previousRun}) {
    _session = EduMicroRetestSession(
      queue: queue,
      timeBudget: widget.timeBudget,
      startedAt: widget.now,
      previousRun: previousRun,
      verifyAnswer: _verifyAnswer,
    );
    _totalElapsedSeconds = 0;
    _cardElapsedSeconds = 0;
    _summary = null;
    _completedNotified = false;
    _blockedByRevealBanner = false;
    _saving = false;
    _saveError = null;
    _answerController.clear();
    _startTickerIfNeeded();
  }

  void _startTickerIfNeeded() {
    _timer?.cancel();
    if (!widget.enableCountdownTimer || _session.isCompleted) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _session.isCompleted) {
        _timer?.cancel();
        return;
      }
      setState(() {
        _totalElapsedSeconds += 1;
        _cardElapsedSeconds += 1;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _answerController.dispose();
    _answerFocusNode.dispose();
    super.dispose();
  }

  Future<void> _check(String? answer) async {
    if (EduDictationArbiter.isBusy(_answerController)) return;
    final session = _session;
    final item = session.currentItem;
    if (_saving || item == null || session.isCurrentIndependentPass || answer == '') return;
    if (answer == null && session.hasSubmittedOrRevealed) return;

    final record = widget.onRecord;
    if (record != null && !session.hasSubmittedOrRevealed) {
      // Mutating the live session before the await would expose feedback on
      // the next timer tick, even if the ledger write eventually fails.
      final verification = answer == null ? null : session.evaluateAnswer(item, answer);
      if (verification != null && verification.isCorrect == null) {
        setState(() => _saveError = verification.detail);
        return;
      }
      final passed = verification?.isCorrect == true;
      setState(() {
        _saving = true;
        _saveError = null;
      });
      String? error;
      try {
        error = await record(item, answer, passed);
      } catch (_) {
        error = '复测记录未保存，请重试。';
      }
      if (!mounted || session != _session) return;
      _saving = false;
      if (error != null) {
        setState(() => _saveError = error);
        return;
      }
    }

    setState(() {
      _saveError = null;
      if (answer == null) {
        session.revealAnswer();
        _blockedByRevealBanner = false;
      } else {
        _blockedByRevealBanner = session.submitAnswer(answer).blockedByReveal;
      }
    });
  }

  void _handleSelectMistake(EduMistakeCategory category) {
    if (_session.isCompleted) return;
    _session.selectMistakeCategory(category);
    setState(() {});
  }

  void _handleSelectRating(EduRecallRating rating) {
    if (_session.isCompleted) return;
    _session.selectRecallRating(rating);
    setState(() {});
  }

  void _handleCommitAndAdvance(EduMicroRetestSession session, int index) {
    if (EduDictationArbiter.isBusy(_answerController)) return;
    if (!mounted || session != _session || index != session.currentIndex || !session.canCommitCurrent) return;
    final cardSeconds = math.max(1, _cardElapsedSeconds);
    _session.commitCurrentItem(elapsedSeconds: cardSeconds, now: widget.now);
    _cardElapsedSeconds = 0;
    _blockedByRevealBanner = false;
    _answerController.clear();

    if (_session.isCompleted) {
      _timer?.cancel();
      final computedElapsed = math.max(_totalElapsedSeconds, _session.totalElapsedSeconds);
      final summary = _session.buildSummary(overrideElapsedSeconds: computedElapsed);
      setState(() {
        _summary = summary;
      });
      if (!_completedNotified) {
        _completedNotified = true;
        widget.onCompleted?.call(summary);
      }
    } else {
      setState(() {});
    }
  }

  void _handleClose() {
    if (widget.onClose != null) {
      widget.onClose!.call();
    } else {
      Navigator.of(context).maybePop(_summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final theme = Theme.of(context);

    final decoration = widget.isModalContainer
        ? BoxDecoration(
            color: palette.canvas,
            borderRadius: AppShape.radiusXl,
            border: Border.all(color: palette.hairline, width: 0.75),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: palette.isDark ? 0.36 : 0.10),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          )
        : BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [palette.canvas, palette.canvasBottom],
            ),
          );

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: decoration,
        clipBehavior: widget.isModalContainer ? Clip.antiAlias : Clip.none,
        child: SafeArea(
          top: !widget.isModalContainer,
          bottom: true,
          child: _session.queue.isEmpty
              ? _buildEmptyState(context, theme, palette)
              : _summary != null
              ? _buildSummaryView(context, theme, palette, _summary!)
              : _buildActiveArena(context, theme, palette, _session.currentItem!),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, ThemeData theme, EduStudioPalette palette) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xxl),
          child: Container(
            padding: const EdgeInsets.all(AppSpace.xxl),
            decoration: BoxDecoration(
              color: palette.card,
              borderRadius: AppShape.radiusLg,
              border: Border.all(color: palette.hairline, width: 0.8),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: palette.masteryContainer, shape: BoxShape.circle),
                  child: Icon(AppIcons.completed, color: palette.onMasteryContainer, size: 24),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  '今天没有待复测的题目',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  '当前错题队列已经清零，保持节奏，下次新错题到期后会自动装入 3 分钟闪测队列。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
                ),
                const SizedBox(height: AppSpace.xl),
                FilledButton(onPressed: _handleClose, child: const Text('返回书桌')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveArena(BuildContext context, ThemeData theme, EduStudioPalette palette, EduMicroRetestItem item) {
    final subjectColor = eduSubjectSpineColorFor(item.subject, dark: palette.isDark);
    final progress = _session.totalItems <= 0
        ? 0.0
        : (_session.currentIndex + (_session.hasSubmittedOrRevealed ? 0.5 : 0.0)) / _session.totalItems;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 460;
        final hPad = compact ? AppSpace.lg : AppSpace.xxl;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTopHeader(
              theme: theme,
              palette: palette,
              subject: item.subject,
              subjectColor: subjectColor,
              progress: progress.clamp(0.0, 1.0),
              compact: compact,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(hPad, AppSpace.lg, hPad, AppSpace.xxl),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildPromptCard(theme, palette, item, subjectColor, compact),
                        const SizedBox(height: AppSpace.lg),
                        _buildAnswerWorkspace(theme, palette, item, compact),
                        if (_session.hasSubmittedOrRevealed) ...[
                          const SizedBox(height: AppSpace.lg),
                          _buildFeedbackCard(theme, palette, item, compact),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopHeader({
    required ThemeData theme,
    required EduStudioPalette palette,
    required String subject,
    required Color subjectColor,
    required double progress,
    required bool compact,
  }) {
    final lowTime = _remainingSeconds <= 30;
    final clockBg = lowTime ? palette.amberContainer : palette.surfaceContainer;
    final clockFg = lowTime ? palette.onAmberContainer : palette.inkSecondary;

    return Container(
      decoration: BoxDecoration(
        color: palette.card.withValues(alpha: palette.isDark ? 0.92 : 0.94),
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.75)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 14 : 20, 12, compact ? 10 : 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '第 ${_session.displayIndex} / ${_session.totalItems} 题',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: palette.ink,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Container(
                        key: EduMicroRetestSheet.countdownPillKey,
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: ShapeDecoration(color: clockBg, shape: AppShape.pill),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(AppIcons.commandTimeout, size: 13, color: clockFg),
                            const SizedBox(width: 4),
                            Text(
                              formatMicroRetestClock(_remainingSeconds),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: clockFg,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: compact ? 132 : 200),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: ShapeDecoration(
                            color: subjectColor.withValues(alpha: palette.isDark ? 0.20 : 0.12),
                            shape: StadiumBorder(
                              side: BorderSide(
                                color: subjectColor.withValues(alpha: palette.isDark ? 0.42 : 0.30),
                                width: 0.75,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(color: subjectColor, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  subject,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: palette.ink,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '关闭微复测',
                  visualDensity: VisualDensity.compact,
                  onPressed: _handleClose,
                  icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
                ),
              ],
            ),
          ),
          // Calm 3px progress rail.
          SizedBox(
            height: 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: palette.surfaceContainer),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress,
                  child: ColoredBox(color: subjectColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPromptCard(
    ThemeData theme,
    EduStudioPalette palette,
    EduMicroRetestItem item,
    Color subjectColor,
    bool compact,
  ) {
    final hasFormula = item.formulaPreview != null && item.formulaPreview!.trim().isNotEmpty;
    final hasTopic = item.topic.trim().isNotEmpty;
    final hasSource = item.sourceRef != null && item.sourceRef!.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.85),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.22 : 0.04),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Quiet notebook spine accent stripe.
            Container(
              width: 4,
              decoration: BoxDecoration(
                color: subjectColor,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(AppShape.lg),
                  bottomLeft: Radius.circular(AppShape.lg),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(compact ? 16 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: palette.surfaceLow,
                            borderRadius: AppShape.radiusXs,
                            border: Border.all(color: palette.hairline, width: 0.75),
                          ),
                          child: Text(
                            '闭卷闪测',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: palette.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (hasTopic)
                          Text(
                            item.topic.trim(),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: palette.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (hasSource)
                          Text(
                            '· ${item.sourceRef!.trim()}',
                            style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.md),
                    Text(
                      item.prompt,
                      style: (compact ? theme.textTheme.titleMedium : theme.textTheme.titleLarge)?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                      ),
                    ),
                    if (hasFormula) ...[
                      const SizedBox(height: AppSpace.md),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: palette.codeWellBg,
                          borderRadius: AppShape.radiusMd,
                          border: Border.all(color: palette.codeWellBorder, width: 0.8),
                        ),
                        child: Text(
                          item.formulaPreview!.trim(),
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: palette.ink,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAnswerWorkspace(ThemeData theme, EduStudioPalette palette, EduMicroRetestItem item, bool compact) {
    final lockedPassed = _session.isCurrentIndependentPass;
    final hasText = _answerController.text.trim().isNotEmpty;

    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.edit, size: 15, color: palette.inkSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '闭卷作答区',
                  style: theme.textTheme.labelLarge?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '预计 ${item.estimatedSeconds}s',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (item.expectedAnswer == null && !lockedPassed) ...[
                const SizedBox(width: 8),
                EduDictationMicButton(
                  controller: _answerController,
                  scopeKey: (_session, _session.currentIndex, item.id),
                  enabled: !_saving,
                  compact: true,
                  iconColor: palette.inkSecondary,
                  activeColor: palette.accent,
                  surfaceColor: palette.surfaceLow,
                  borderColor: palette.hairline,
                  onTextChanged: (_) => setState(() {}),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          TextField(
            key: EduMicroRetestSheet.answerFieldKey,
            controller: _answerController,
            focusNode: _answerFocusNode,
            enabled: !lockedPassed && !_saving,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: (text) => _check(text.trim()),
            decoration: InputDecoration(
              hintText: widget.onRecord != null
                  ? '输入选项字母、数值或判断结果'
                  : item.expectedAnswer != null
                  ? '输入最终结果或等价表达式（如 (x-1)(x+1)）'
                  : '写下你的核心结论或第一步切入思路…',
              filled: true,
              fillColor: palette.surfaceLow,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
          if (_saveError case final error?) ...[
            const SizedBox(height: AppSpace.sm),
            Text(error, style: theme.textTheme.bodySmall?.copyWith(color: palette.onTeacherRedContainer)),
          ],
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: EduMicroRetestSheet.submitButtonKey,
                onPressed: !lockedPassed && hasText && !_saving ? () => _check(_answerController.text.trim()) : null,
                icon: const Icon(AppIcons.verified, size: 16),
                label: const Text('提交答案'),
              ),
              OutlinedButton.icon(
                key: EduMicroRetestSheet.revealButtonKey,
                onPressed: !_session.hasSubmittedOrRevealed && !_saving ? () => _check(null) : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.isDark ? palette.amber : palette.onAmberContainer,
                  side: BorderSide(color: palette.amber.withValues(alpha: palette.isDark ? 0.55 : 0.45)),
                ),
                icon: const Icon(AppIcons.preview, size: 16),
                label: const Text('看解析（不算独立过）'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackCard(ThemeData theme, EduStudioPalette palette, EduMicroRetestItem item, bool compact) {
    final session = _session;
    final index = session.currentIndex;
    final isIndependentPass = session.isCurrentIndependentPass;
    final isRevealed = session.currentPendingOutcome == EduRetestOutcome.revealedMiss;
    final verification = _session.currentVerification;

    final Color bannerBg;
    final Color bannerFg;
    final IconData bannerIcon;
    final String bannerTitle;
    final String bannerSubtitle;

    if (isIndependentPass) {
      bannerBg = palette.masteryContainer;
      bannerFg = palette.onMasteryContainer;
      bannerIcon = AppIcons.success;
      bannerTitle = '独立答对';
      bannerSubtitle = verification?.detail ?? '闭卷核验通过。';
    } else if (isRevealed) {
      final hasExplanation = item.solutionSteps.trim().isNotEmpty;
      bannerBg = palette.amberContainer;
      bannerFg = palette.onAmberContainer;
      bannerIcon = AppIcons.warning;
      if (hasExplanation) {
        bannerTitle = _blockedByRevealBanner ? '已看解析 · 本题不算独立过' : '已看解析（不算独立过）';
        bannerSubtitle = _blockedByRevealBanner
            ? '看过解析后答对仅作跟练，请标出错因，下次独立再测一次。'
            : '本题不算独立过关，标一下卡住的原因，方便下次重点练。';
      } else if (item.hasReference) {
        bannerTitle = _blockedByRevealBanner ? '已看参考答案 · 本题不算独立过' : '已看参考答案（不算独立过）';
        bannerSubtitle = _blockedByRevealBanner
            ? '看过参考答案后答对仅作跟练，请标出错因，下次独立再测一次。'
            : '本题不算独立过关，标一下卡住的原因，方便下次重点练。';
      } else {
        bannerTitle = _blockedByRevealBanner ? '非首次独立作答 · 本题不算独立过' : '已结束独立作答（不算独立过）';
        bannerSubtitle = _blockedByRevealBanner
            ? '本题已非首次独立作答，答对仅作跟练，请标出错因，下次独立再测一次。'
            : '本题暂无参考解析，本次不算独立过关，标一下卡住的原因，方便下次重点练。';
      }
    } else {
      bannerBg = palette.teacherRedContainer;
      bannerFg = palette.onTeacherRedContainer;
      bannerIcon = AppIcons.error;
      bannerTitle = '答案有误';
      bannerSubtitle = verification?.detail ?? '对照解析，选择错因。';
    }

    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(
          color: isIndependentPass
              ? palette.mastery.withValues(alpha: 0.45)
              : (isRevealed ? palette.amber.withValues(alpha: 0.45) : palette.teacherRed.withValues(alpha: 0.40)),
          width: 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: isIndependentPass ? EduMicroRetestSheet.passBannerKey : null,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: bannerBg, borderRadius: AppShape.radiusMd),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(bannerIcon, size: 19, color: bannerFg),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bannerTitle,
                        style: theme.textTheme.titleSmall?.copyWith(color: bannerFg, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(bannerSubtitle, style: theme.textTheme.bodySmall?.copyWith(color: bannerFg)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // A successful scheduled retest must remain eligible for the next
          // interval, so do not expose a fresh solution after a saved pass.
          if (item.hasReference && (!isIndependentPass || widget.onRecord == null)) ...[
            const SizedBox(height: AppSpace.md),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.codeWellBg,
                borderRadius: AppShape.radiusMd,
                border: Border.all(color: palette.codeWellBorder, width: 0.75),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.expectedAnswer != null) ...[
                    Text(
                      '参考答案：${item.expectedAnswer!}',
                      style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                    ),
                    if (item.solutionSteps.trim().isNotEmpty) const SizedBox(height: 6),
                  ],
                  if (item.solutionSteps.trim().isNotEmpty)
                    Text(
                      item.solutionSteps.trim(),
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.55),
                    ),
                ],
              ),
            ),
          ],
          if (_session.requiresMistakeTag) ...[
            const SizedBox(height: AppSpace.lg),
            Row(
              children: [
                Icon(AppIcons.diagnostics, size: 15, color: palette.inkSecondary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '选择错因（必选）',
                    style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in EduMistakeCategory.values)
                  _MistakeTagChip(
                    key: EduMicroRetestSheet.mistakeChipKey(category),
                    category: category,
                    selected: _session.selectedMistakeCategory == category,
                    palette: palette,
                    onTap: () => _handleSelectMistake(category),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            if (_session.selectedMistakeCategory != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: palette.accentContainer.withValues(alpha: palette.isDark ? 0.45 : 0.65),
                  borderRadius: AppShape.radiusSm,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(AppIcons.tip, size: 15, color: palette.onAccentContainer),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _session.selectedMistakeCategory!.diagnosticHint,
                        style: theme.textTheme.bodySmall?.copyWith(color: palette.onAccentContainer),
                      ),
                    ),
                  ],
                ),
              )
            else
              Text('请先选一个最贴近的错因标签，再进入下一题。', style: theme.textTheme.bodySmall?.copyWith(color: palette.inkTertiary)),
          ],
          const SizedBox(height: AppSpace.lg),
          Text(
            '提取手感自评',
            style: theme.textTheme.labelLarge?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final rating in EduRecallRating.values)
                _RecallRatingPill(
                  key: EduMicroRetestSheet.ratingButtonKey(rating),
                  rating: rating,
                  selected: _session.selectedRecallRating == rating,
                  palette: palette,
                  onTap: () => _handleSelectRating(rating),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: EduMicroRetestSheet.nextButtonKey,
              onPressed: session.canCommitCurrent ? () => _handleCommitAndAdvance(session, index) : null,
              icon: Icon(_session.isLastItem ? AppIcons.chart : AppIcons.forward, size: 16),
              label: Text(_session.isLastItem ? '查看复盘小结' : '下一题'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryView(
    BuildContext context,
    ThemeData theme,
    EduStudioPalette palette,
    EduMicroRetestSummary summary,
  ) {
    final passPct = (summary.independentPassRate * 100).round();
    final deltaPct = summary.masteryDelta * 100;
    final deltaSign = deltaPct >= 0 ? '+' : '';
    final dominant = summary.dominantMistakeCategory;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 460;
        final hPad = compact ? AppSpace.lg : AppSpace.xxl;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(compact ? 16 : 20, 14, compact ? 10 : 16, 12),
              decoration: BoxDecoration(
                color: palette.card,
                border: Border(bottom: BorderSide(color: palette.hairline, width: 0.75)),
              ),
              child: Row(
                children: [
                  Icon(AppIcons.badgeEarned, size: 20, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '微复测 · 复盘小结',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭小结',
                    visualDensity: VisualDensity.compact,
                    onPressed: _handleClose,
                    icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(hPad, AppSpace.lg, hPad, AppSpace.xxl),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Column(
                      key: EduMicroRetestSheet.summaryCardKey,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildSummaryMetricsCard(
                          theme: theme,
                          palette: palette,
                          summary: summary,
                          passPct: passPct,
                          deltaText: '$deltaSign${deltaPct.toStringAsFixed(1)}%',
                          dominantLabel: dominant?.label ?? '无失误',
                          compact: compact,
                        ),
                        const SizedBox(height: AppSpace.lg),
                        _buildMistakeBreakdownCard(theme, palette, summary, compact),
                        if (summary.attempts.isNotEmpty) ...[
                          const SizedBox(height: AppSpace.lg),
                          _buildAttemptDigestCard(theme, palette, summary, compact),
                        ],
                        const SizedBox(height: AppSpace.xl),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.end,
                          children: [
                            OutlinedButton(onPressed: _handleClose, child: const Text('完成复盘')),
                            FilledButton.icon(
                              key: EduMicroRetestSheet.sendToTutorButtonKey,
                              onPressed: widget.onSendWeaknessToTutor == null
                                  ? null
                                  : () {
                                      if (mounted && identical(_summary, summary)) {
                                        widget.onSendWeaknessToTutor?.call(summary.buildTargetedTutorPrompt());
                                      }
                                    },
                              icon: const Icon(AppIcons.askAi, size: 16),
                              label: Text(dominant == null ? '请 AI 导师出进阶变式' : '针对薄弱点再练几道'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSummaryMetricsCard({
    required ThemeData theme,
    required EduStudioPalette palette,
    required EduMicroRetestSummary summary,
    required int passPct,
    required String deltaText,
    required String dominantLabel,
    required bool compact,
  }) {
    final metrics = [
      (
        title: '独立过关率',
        value: '$passPct%',
        sub: '${summary.independentPassCount} / ${summary.completedCount} 题',
        accent: palette.mastery,
      ),
      (
        title: '掌握度变化',
        value: deltaText,
        sub: '平均每题变化',
        accent: summary.masteryDelta >= 0 ? palette.mastery : palette.amber,
      ),
      (
        title: '本次用时',
        value: formatMicroRetestClock(summary.totalElapsedSeconds),
        sub: '提示查看 ${summary.revealedCount} 题',
        accent: palette.accent,
      ),
      (
        title: '首要错因',
        value: dominantLabel,
        sub: '共标注 ${summary.mistakeProfile.totalMistakes} 次',
        accent: summary.dominantMistakeCategory == null ? palette.mastery : palette.teacherRed,
      ),
    ];

    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 520 ? 4 : 2;
          const gap = 10.0;
          final tileWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;

          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final metric in metrics)
                SizedBox(
                  width: tileWidth,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.surfaceLow,
                      borderRadius: AppShape.radiusMd,
                      border: Border.all(color: palette.hairline, width: 0.75),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          metric.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          metric.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: metric.accent,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          metric.sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(color: palette.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMistakeBreakdownCard(
    ThemeData theme,
    EduStudioPalette palette,
    EduMicroRetestSummary summary,
    bool compact,
  ) {
    final profile = summary.mistakeProfile;
    final total = profile.totalMistakes;
    final dominant = profile.dominantCategory;

    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.chart, size: 16, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '5 类认知错因分布图',
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                total == 0 ? '全绿通关' : '$total 处待防踩坑',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: total == 0 ? palette.mastery : palette.inkSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          if (total == 0)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: palette.masteryContainer, borderRadius: AppShape.radiusMd),
              child: Row(
                children: [
                  Icon(AppIcons.success, size: 18, color: palette.onMasteryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '本轮所有题目均在闭卷状态下独立通过，零错因记录！',
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.onMasteryContainer),
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < EduMistakeCategory.values.length; i++) ...[
                  _MistakeBarRow(
                    category: EduMistakeCategory.values[i],
                    count: profile.countFor(EduMistakeCategory.values[i]),
                    fraction: profile.shareOf(EduMistakeCategory.values[i]),
                    isDominant: dominant == EduMistakeCategory.values[i],
                    palette: palette,
                  ),
                  if (i < EduMistakeCategory.values.length - 1) const SizedBox(height: 10),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildAttemptDigestCard(
    ThemeData theme,
    EduStudioPalette palette,
    EduMicroRetestSummary summary,
    bool compact,
  ) {
    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '逐题复盘明细',
            style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpace.sm),
          for (var i = 0; i < summary.attempts.length; i++) ...[
            _AttemptDigestRow(index: i + 1, attempt: summary.attempts[i], palette: palette),
            if (i < summary.attempts.length - 1) Divider(height: 14, thickness: 0.5, color: palette.hairline),
          ],
        ],
      ),
    );
  }
}

class _MistakeTagChip extends StatelessWidget {
  const _MistakeTagChip({
    super.key,
    required this.category,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final EduMistakeCategory category;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.teacherRedContainer : palette.surfaceLow;
    final fg = selected ? palette.onTeacherRedContainer : palette.ink;
    final border = selected ? palette.teacherRed : palette.hairline;

    return Semantics(
      button: true,
      selected: selected,
      label: category.label,
      child: Material(
        color: bg,
        shape: AppShape.outlined(border, radius: AppShape.sm, width: selected ? 1.25 : 0.85),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[Icon(AppIcons.selected, size: 13, color: fg), const SizedBox(width: 5)],
                Text(
                  category.shortLabel,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecallRatingPill extends StatelessWidget {
  const _RecallRatingPill({
    super.key,
    required this.rating,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final EduRecallRating rating;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.accentContainer : palette.surfaceLow;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent : palette.hairline;

    return Semantics(
      button: true,
      selected: selected,
      label: rating.label,
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side: BorderSide(color: border, width: selected ? 1.2 : 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Text(
              rating.label,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
            ),
          ),
        ),
      ),
    );
  }
}

class _MistakeBarRow extends StatelessWidget {
  const _MistakeBarRow({
    required this.category,
    required this.count,
    required this.fraction,
    required this.isDominant,
    required this.palette,
  });

  final EduMistakeCategory category;
  final int count;
  final double fraction;
  final bool isDominant;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final barColor = isDominant ? palette.teacherRed : (count > 0 ? palette.amber : palette.surfaceHighest);
    final pct = (fraction * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                category.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: count > 0 ? palette.ink : palette.inkTertiary,
                  fontWeight: isDominant ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$count 次${count > 0 ? ' ($pct%)' : ''}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: isDominant ? palette.teacherRed : palette.inkSecondary,
                fontWeight: isDominant ? FontWeight.w700 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: AppShape.radiusXs,
          child: SizedBox(
            height: 7,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: palette.surfaceContainer),
                if (count > 0)
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction.clamp(0.06, 1.0),
                    child: ColoredBox(color: barColor),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AttemptDigestRow extends StatelessWidget {
  const _AttemptDigestRow({required this.index, required this.attempt, required this.palette});

  final int index;
  final EduMicroRetestAttempt attempt;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final passed = attempt.independentPass;
    final badgeBg = passed ? palette.masteryContainer : palette.amberContainer;
    final badgeFg = passed ? palette.onMasteryContainer : palette.onAmberContainer;
    final tagText = passed
        ? '独立过关 · ${attempt.recallRating.label}'
        : '${attempt.mistakeCategory?.shortLabel ?? attempt.outcome.label} · ${attempt.recallRating.label}';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
          child: Icon(passed ? AppIcons.done : AppIcons.attention, size: 12, color: badgeFg),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$index. [${attempt.subject}] ${attempt.prompt}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: badgeBg, borderRadius: AppShape.radiusXs),
                child: Text(
                  tagText,
                  style: theme.textTheme.labelSmall?.copyWith(color: badgeFg, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
