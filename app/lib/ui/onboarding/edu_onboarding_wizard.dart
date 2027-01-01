// Multi-step interactive Academic Studio onboarding wizard for DSH-EDU.
//
// Adapts seamlessly to both:
// - Desktop first run & Settings replay (`includeWelcomeSandbox: true`, 4 steps:
//   Live Sandbox -> Stage & Subjects -> Tutor & Paper -> Forged Studio Ready)
// - Mobile/tablet background unpack (`includeWelcomeSandbox: false`, 3 steps:
//   Stage & Subjects -> Tutor & Paper -> Forged Studio Ready), turning engine
//   unpack wait time into productive studio personalization.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_ink.dart';
import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_onboarding_profile.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/edu_onboarding_state.dart';
import '../../state/settings_state.dart';
import '../board/edu_paper_background.dart';
import '../edu/edu_studio_tokens.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_onboarding_sandbox.dart';

/// Maps a studio [EduPaperPreference] to the live whiteboard [EduBoardSurface]
/// persisted by `eduBoardActiveSurfaceProvider`.
EduBoardSurface eduBoardSurfaceForPaperPreference(EduPaperPreference paper) => switch (paper) {
  EduPaperPreference.plain => EduBoardSurface.whiteboard,
  EduPaperPreference.dotGrid || EduPaperPreference.graphGrid || EduPaperPreference.cornell => EduBoardSurface.gridPaper,
  EduPaperPreference.chalkboard => EduBoardSurface.chalkboard,
};

/// Unified Academic Studio onboarding wizard.
class EduOnboardingWizard extends ConsumerStatefulWidget {
  const EduOnboardingWizard({
    super.key,
    required this.onComplete,
    this.onLaunchStarterLesson,
    this.includeWelcomeSandbox = true,
    this.isReplay = false,
    this.statusFooter,
    this.primaryFinishKey,
    this.syncBookshelfOnComplete = true,
  });

  /// Invoked after the profile is saved (either completed or skipped).
  final VoidCallback onComplete;

  /// Optional callback when the student chooses to launch their personalized
  /// starter interactive whiteboard lesson right after finishing onboarding.
  final ValueChanged<EduOnboardingStarterLesson>? onLaunchStarterLesson;

  /// When `true`, step 0 presents the hero header and 10-second live sandbox.
  /// When `false` (e.g. mobile flow immediately after `WelcomePage`), starts
  /// directly at study stage & subject selection.
  final bool includeWelcomeSandbox;

  /// When `true`, skipping closes replay while preserving the student's prior
  /// `completed` flag and saved preferences instead of marking `skipped: true`.
  final bool isReplay;

  /// Optional status bar shown cleanly above the bottom action row (e.g.
  /// desktop local engine readiness indicator).
  final Widget? statusFooter;

  /// Optional key attached to the final completion CTA button.
  final Key? primaryFinishKey;

  /// Whether completing onboarding writes subjects and exam dates into
  /// `eduBookshelfProvider`.
  final bool syncBookshelfOnComplete;

  @override
  ConsumerState<EduOnboardingWizard> createState() => _EduOnboardingWizardState();
}

enum _WizardStep { welcome, studyGoal, studioFeel, ready }

class _EduOnboardingWizardState extends ConsumerState<EduOnboardingWizard> {
  final _customSubjectController = TextEditingController();
  late List<_WizardStep> _steps = _buildSteps();
  int _index = 0;
  bool _finishing = false;
  bool _addingSubject = false;
  bool _retryingHydrate = false;
  bool _finished = false;
  final _pressedPointers = <int>{};
  bool? _requestedVoice;
  Future<bool>? _voiceWrite;
  bool _themeTouched = false;
  Future<void> _themeOp = Future<void>.value();
  String? _submitError;
  String? _subjectEditError;
  ({bool skipped, bool launchStarter})? _failedAction;
  EduOnboardingProfile? _replayInitialProfile;
  ThemeMode? _replayInitialThemeMode;

  bool get _busy => _finishing || _finished || _addingSubject || _retryingHydrate;

  // Absorbing new downs cannot retire a gesture already tracking the footer
  // or an outgoing step. Cancel only pointers that started in this wizard.
  void _cancelGestures() {
    for (final pointer in _pressedPointers) {
      WidgetsBinding.instance.cancelPointer(pointer);
    }
    _pressedPointers.clear();
  }

  bool get _canEditNow {
    if (!mounted || _busy) return false;
    final onboarding = ref.read(eduOnboardingProvider);
    return onboarding.loaded && !onboarding.hydrateFailed;
  }

  /// Synchronously guards every interactive edit callback (including pointer-up
  /// events from gestures that started before `_busy` transitioned to `true`,
  /// which bypass `AbsorbPointer` in Flutter's gesture arena).
  void _runEdit(void Function() action) {
    if (!_canEditNow) return;
    _clearErrorOnEdit();
    action();
  }

  void _tryCaptureReplayBaseline(EduOnboardingState onboarding) {
    if (!widget.isReplay) return;
    if (_replayInitialProfile == null && onboarding.loaded && !onboarding.hydrateFailed) {
      _replayInitialProfile = onboarding.profile;
    }
    _replayInitialThemeMode ??= ref.read(settingsProvider).themeMode;
  }

  Future<void> _queueThemeMode(ThemeMode mode) {
    if (widget.isReplay) {
      _replayInitialThemeMode ??= ref.read(settingsProvider).themeMode;
    }
    _themeTouched = true;
    final run = _themeOp.then((_) async {
      if (!mounted) return;
      await ref.read(settingsProvider.notifier).setThemeMode(mode);
    });
    _themeOp = run.catchError((_) {});
    return run;
  }

  Future<void> _retryHydrate() async {
    if (_busy) return;
    _cancelGestures();
    setState(() {
      _retryingHydrate = true;
      _submitError = null;
      _failedAction = null;
    });
    try {
      final ok = await ref.read(eduOnboardingProvider.notifier).retryHydrate();
      if (!mounted) return;
      if (ok) {
        _tryCaptureReplayBaseline(ref.read(eduOnboardingProvider));
      }
    } finally {
      if (mounted) setState(() => _retryingHydrate = false);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.isReplay) {
      final onboarding = ref.read(eduOnboardingProvider);
      _tryCaptureReplayBaseline(onboarding);
      if (_replayInitialProfile == null) {
        unawaited(
          ref.read(eduOnboardingProvider.notifier).ready.then((_) {
            if (!mounted) return;
            final latest = ref.read(eduOnboardingProvider);
            if (latest.loaded && !latest.hydrateFailed && _replayInitialProfile == null) {
              setState(() => _tryCaptureReplayBaseline(latest));
            }
          }),
        );
      }
    }
  }

  List<_WizardStep> _buildSteps() => [
    if (widget.includeWelcomeSandbox) _WizardStep.welcome,
    _WizardStep.studyGoal,
    _WizardStep.studioFeel,
    _WizardStep.ready,
  ];

  @override
  void didUpdateWidget(covariant EduOnboardingWizard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.includeWelcomeSandbox != widget.includeWelcomeSandbox) {
      final current = _steps[_index];
      _steps = _buildSteps();
      final nextIdx = _steps.indexOf(current);
      _index = nextIdx >= 0 ? nextIdx : 0;
    }
  }

  @override
  void dispose() {
    _customSubjectController.dispose();
    super.dispose();
  }

  _WizardStep get _currentStep => _steps[_index];

  void _next() {
    if (_busy) return;
    final onboarding = ref.read(eduOnboardingProvider);
    if (!onboarding.loaded || onboarding.hydrateFailed) return;
    if (_index + 1 < _steps.length) {
      _cancelGestures();
      setState(() {
        _submitError = null;
        _failedAction = null;
        _index++;
      });
    }
  }

  void _back() {
    if (_busy) return;
    if (_index > 0) {
      _cancelGestures();
      setState(() {
        _submitError = null;
        _failedAction = null;
        _index--;
      });
    }
  }

  void _clearErrorOnEdit() {
    if (_submitError != null || _failedAction != null) {
      setState(() {
        _submitError = null;
        _failedAction = null;
      });
    }
  }

  Future<void> _finish({bool skipped = false, bool launchStarter = false}) async {
    if (_busy) return;
    final onboarding = ref.read(eduOnboardingProvider);
    final hydrateBlocked = !onboarding.loaded || onboarding.hydrateFailed;
    // Block finishing or non-replay skipping while initial hydration has not
    // succeeded; in replay mode, cancelling on hydrate failure closes cleanly
    // without touching profile storage because editing was locked.
    if (hydrateBlocked && !(skipped && widget.isReplay && onboarding.hydrateFailed)) {
      return;
    }
    _cancelGestures();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _finishing = true;
      _submitError = null;
      _failedAction = null;
    });
    try {
      final ctrl = ref.read(eduOnboardingProvider.notifier);
      if (skipped && widget.isReplay) {
        final prior = _replayInitialProfile;
        if (prior != null) {
          // Always restore through the controller's serialized FIFO queue
          // (never pre-comparing against an out-of-queue snapshot) so any
          // in-flight edit settles first and is cleanly reverted.
          final restored = await ctrl.restoreProfile(prior);
          if (!restored) {
            throw const EduOnboardingPersistenceException('恢复原有学习档案失败');
          }
        }
        await _themeOp;
        final priorTheme = _replayInitialThemeMode;
        if (priorTheme != null && (_themeTouched || ref.read(settingsProvider).themeMode != priorTheme)) {
          await ref.read(settingsProvider.notifier).setThemeMode(priorTheme);
        }
        if (!mounted) return;
        setState(() => _finished = true);
        widget.onComplete();
        return;
      }

      // A failed edit leaves the controller's old value in place. In particular,
      // do not launch a talking board after the student opted out of voice.
      if (_requestedVoice case final enabled?) {
        final saved = await (_voiceWrite ?? ctrl.setVoiceLecturing(enabled));
        if (!mounted) return;
        _voiceWrite = null;
        if (!saved) throw const EduOnboardingPersistenceException('保存开课语音偏好失败');
        _requestedVoice = null;
      }

      // Compute and commit strictly inside the controller's FIFO operation queue
      // so any queued edit (e.g. subject toggle or paper pick) lands first and
      // drives both the active board surface and starter lesson consistently.
      final committed = await ctrl.completeOnboarding(
        skipped: skipped,
        syncBookshelf: widget.syncBookshelfOnComplete,
      );
      await _themeOp;
      if (!mounted) return;
      if (!skipped) {
        ref.read(eduBoardActiveSurfaceProvider.notifier).select(
          eduBoardSurfaceForPaperPreference(committed.paperStyle),
        );
      }
      if (launchStarter) {
        widget.onLaunchStarterLesson?.call(committed.recommendedStarterLesson);
      }
      // The parent may keep this page mounted while it fades out.
      setState(() => _finished = true);
      widget.onComplete();
    } catch (error) {
      if (!mounted) return;
      final english = Localizations.localeOf(context).languageCode == 'en';
      setState(() {
        _finished = false;
        _failedAction = (skipped: skipped, launchStarter: launchStarter);
        _submitError = error is EduOnboardingPersistenceException
            ? (english ? 'Could not save your study profile. Please retry.' : '${error.message}，请重试')
            : (english ? 'Could not finish setup. Please retry.' : '保存学习档案失败，请重试');
      });
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  Future<void> _submitCustomSubject() async {
    if (_busy) return;
    final onboarding = ref.read(eduOnboardingProvider);
    if (!onboarding.loaded || onboarding.hydrateFailed) return;
    final text = _customSubjectController.text.trim();
    if (text.isEmpty) return;
    _clearErrorOnEdit();
    _cancelGestures();
    setState(() {
      _addingSubject = true;
      _subjectEditError = null;
    });
    try {
      final ok = await ref.read(eduOnboardingProvider.notifier).addCustomSubject(text);
      if (!mounted) return;
      if (ok) {
        _customSubjectController.clear();
        setState(() => _subjectEditError = null);
      } else {
        final english = Localizations.localeOf(context).languageCode == 'en';
        setState(() {
          _subjectEditError = english ? 'Could not save custom subject. Please retry.' : '保存自定义学科失败，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => _addingSubject = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final english = Localizations.localeOf(context).languageCode == 'en';
    final onboarding = ref.watch(eduOnboardingProvider);
    final profile = onboarding.profile;
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    if (widget.isReplay && _replayInitialProfile == null && onboarding.loaded && !onboarding.hydrateFailed) {
      _replayInitialProfile = profile;
      _replayInitialThemeMode ??= themeMode;
    }
    final hydrateBlocked = !onboarding.loaded || onboarding.hydrateFailed;
    final editingLocked = _busy || hydrateBlocked;

    final wizard = PopScope(
      canPop: widget.isReplay ? _finished : !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.isReplay && !_busy) {
          unawaited(_finish(skipped: true));
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 460;
          final horizontalPad = compact ? 16.0 : 28.0;
          return Material(
            color: palette.canvas,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(horizontalPad, compact ? 10 : 18, horizontalPad, 8),
                        child: _buildTopBar(theme, palette, english, onboarding),
                      ),
                      if (onboarding.hydrateFailed)
                        Padding(
                          padding: EdgeInsets.fromLTRB(horizontalPad, 0, horizontalPad, 8),
                          child: _buildHydrateErrorBanner(theme, palette, english, compact),
                        ),
                      Expanded(
                        child: FocusScope(
                          canRequestFocus: !editingLocked,
                          child: AbsorbPointer(
                            absorbing: editingLocked,
                            child: Opacity(
                              opacity: hydrateBlocked ? 0.55 : 1.0,
                              child: SingleChildScrollView(
                                padding: EdgeInsets.fromLTRB(horizontalPad, 8, horizontalPad, 16),
                                child: AnimatedSwitcher(
                                  duration: AppMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 220),
                                  child: switch (_currentStep) {
                                    _WizardStep.welcome => _buildWelcomeStep(theme, palette, english, compact, profile),
                                    _WizardStep.studyGoal => _buildStudyGoalStep(theme, palette, english, compact, profile),
                                    _WizardStep.studioFeel => _buildStudioFeelStep(
                                      theme,
                                      palette,
                                      english,
                                      compact,
                                      profile,
                                      themeMode,
                                    ),
                                    _WizardStep.ready => _buildReadyStep(theme, palette, english, compact, profile),
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(horizontalPad, 8, horizontalPad, compact ? 14 : 20),
                        child: _buildBottomBar(theme, palette, english, compact, profile, editingLocked),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    return Listener(
      onPointerDown: (event) => _pressedPointers.add(event.pointer),
      onPointerUp: (event) => _pressedPointers.remove(event.pointer),
      onPointerCancel: (event) => _pressedPointers.remove(event.pointer),
      child: wizard,
    );
  }

  Widget _buildHydrateErrorBanner(ThemeData theme, EduStudioPalette palette, bool english, bool compact) {
    return DecoratedBox(
      key: const ValueKey('edu-wizard-hydrate-error'),
      decoration: ShapeDecoration(
        color: palette.amberContainer,
        shape: Squircle.border(AppShape.md, side: BorderSide(color: palette.amber.withValues(alpha: 0.55))),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              english
                  ? 'Could not read your saved study profile. Retry before editing.'
                  : '读取原有学习档案失败，请先重试加载后再编辑。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: palette.onAmberContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextButton(
              key: const ValueKey('edu-wizard-hydrate-retry'),
              onPressed: _busy ? null : _retryHydrate,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              child: Text(
                _retryingHydrate ? (english ? 'Loading…' : '读取中…') : (english ? 'Retry load' : '重试读取'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(ThemeData theme, EduStudioPalette palette, bool english, EduOnboardingState onboarding) {
    final skipLocked =
        _busy ||
        (!widget.isReplay && (!onboarding.loaded || onboarding.hydrateFailed)) ||
        (widget.isReplay && !onboarding.loaded);
    return Row(
      children: [
        if (_index > 0) ...[
          IconButton(
            key: const ValueKey('edu-wizard-back'),
            tooltip: english ? 'Back' : '上一步',
            onPressed: _busy ? null : _back,
            icon: Icon(AppIcons.back, size: 18, color: palette.inkSecondary),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < _steps.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= _index ? palette.accent : palette.hairline,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        TextButton(
          key: const ValueKey('edu-wizard-skip'),
          onPressed: skipLocked ? null : () => _finish(skipped: true),
          child: Text(
            english ? 'Skip' : '直接进入',
            style: theme.textTheme.labelMedium?.copyWith(color: palette.inkSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildWelcomeStep(
    ThemeData theme,
    EduStudioPalette palette,
    bool english,
    bool compact,
    EduOnboardingProfile profile,
  ) {
    return Column(
      key: const ValueKey('edu-wizard-step-welcome'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const BrandMark(size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    english ? 'DSH-EDU · Personal Study Studio' : 'DSH-EDU · 私人互动自习室',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: palette.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    english ? 'Feel the whiteboard before setting up' : '先亲手试 10 秒，再铸造你的私人书桌',
                    style: (compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
                      color: palette.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        EduOnboardingSandbox(
          compact: compact,
          english: english,
          initialPaperStyle: EduPaperStyle.parse(profile.paperStyle.wireName),
          onInteracted: (toyId) => _runEdit(
            () => unawaited(ref.read(eduOnboardingProvider.notifier).recordSandboxInteraction(toyId)),
          ),
        ),
      ],
    );
  }

  Widget _buildStudyGoalStep(
    ThemeData theme,
    EduStudioPalette palette,
    bool english,
    bool compact,
    EduOnboardingProfile profile,
  ) {
    final now = ref.read(eduOnboardingClockProvider)();
    final ctrl = ref.read(eduOnboardingProvider.notifier);
    final selectedKeys = profile.subjects.map(normalizeEduSubjectName).toSet();
    final catalog = <String>[
      ...eduOnboardingSubjectCatalog,
      for (final s in profile.subjects)
        if (!eduOnboardingSubjectCatalog.any((c) => normalizeEduSubjectName(c) == normalizeEduSubjectName(s))) s,
    ];

    final examPresets = [
      (30, english ? '30 days' : '30 天冲刺'),
      (60, english ? '60 days' : '60 天期中/期末'),
      (90, english ? '90 days' : '90 天长线备考'),
      (180, english ? '180 days' : '180 天大考'),
    ];

    return Column(
      key: const ValueKey('edu-wizard-step-goal'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          english ? '1 · Set up your study shelf' : '1 · 铸造你的学科书架与考期',
          style: (compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
            color: palette.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          english
              ? 'We create dedicated subject notebooks and calibrate spaced-retest urgency automatically.'
              : '完成引导后会直接为你建好学科笔记本并挂载考试倒计时，随时可在书架调整。',
          style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.45),
        ),
        const SizedBox(height: 16),
        Text(
          english ? 'Learning stage' : '当前学习阶段',
          style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final stage in EduStudyStage.values)
              _StageOptionPill(
                key: ValueKey('edu-wizard-stage-${stage.name}'),
                title: stage.label(english: english),
                subtitle: stage.tagline(english: english),
                selected: profile.stage == stage,
                palette: palette,
                onTap: () => _runEdit(() => unawaited(ctrl.setStage(stage))),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              english
                  ? 'Main subjects (${profile.subjects.length}/$eduOnboardingMaxSubjects)'
                  : '主攻学科（已选 ${profile.subjects.length}/$eduOnboardingMaxSubjects）',
              style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
            ),
            Text(
              english ? 'Tap to toggle' : '点击增删笔记本',
              style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final subject in catalog)
              _SubjectSpineChip(
                key: ValueKey('edu-wizard-subject-$subject'),
                subject: subject,
                selected: selectedKeys.contains(normalizeEduSubjectName(subject)),
                palette: palette,
                onTap: () => _runEdit(() => unawaited(ctrl.toggleSubject(subject))),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('edu-wizard-custom-subject-field'),
                controller: _customSubjectController,
                enabled: !_busy,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_subjectEditError != null) setState(() => _subjectEditError = null);
                },
                onSubmitted: (_) => unawaited(_submitCustomSubject()),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: english ? 'Add custom subject (e.g. Organic Chem)' : '自定义学科（如：自动控制原理、宏观经济学）',
                  border: OutlineInputBorder(borderRadius: AppShape.radiusMd),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              key: const ValueKey('edu-wizard-add-subject-btn'),
              onPressed: _busy ? null : () => unawaited(_submitCustomSubject()),
              child: Text(english ? 'Add' : '添加'),
            ),
          ],
        ),
        if (_subjectEditError != null) ...[
          const SizedBox(height: 6),
          Wrap(
            key: const ValueKey('edu-wizard-subject-error'),
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                _subjectEditError!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.onAmberContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
              TextButton(
                key: const ValueKey('edu-wizard-subject-retry'),
                onPressed: _busy ? null : () => unawaited(_submitCustomSubject()),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                ),
                child: Text(english ? 'Retry' : '重试添加'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        Text(
          english ? 'Upcoming exam countdown (optional)' : '目标考试倒计时（可选，自动加权遗忘提醒）',
          style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (days, label) in examPresets)
              ChoiceChip(
                key: ValueKey('edu-wizard-exam-$days'),
                label: Text(label),
                selected: profile.examDateIso == eduSuggestedExamDateIso(now, days),
                onSelected: (_) => _runEdit(
                  () => unawaited(
                    ctrl.setExamGoal(
                      label: profile.stage.recommendedExamLabel(english: english),
                      examDateIso: eduSuggestedExamDateIso(now, days),
                    ),
                  ),
                ),
              ),
            ChoiceChip(
              key: const ValueKey('edu-wizard-exam-none'),
              label: Text(english ? 'No deadline yet' : '暂不设截止'),
              selected: profile.examDateIso == null,
              onSelected: (_) => _runEdit(() => unawaited(ctrl.setExamGoal(clear: true))),
            ),
          ],
        ),
        if (profile.examDateIso != null) ...[
          const SizedBox(height: 8),
          Text(
            english
                ? 'Target date: ${profile.examDateIso} (${profile.daysUntilExam(now) ?? 0} days left)'
                : '已设定目标日：${profile.examDateIso}（还有 ${profile.daysUntilExam(now) ?? 0} 天）',
            key: const ValueKey('edu-wizard-exam-readout'),
            style: theme.textTheme.bodySmall?.copyWith(color: palette.accent, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }

  Widget _buildStudioFeelStep(
    ThemeData theme,
    EduStudioPalette palette,
    bool english,
    bool compact,
    EduOnboardingProfile profile,
    ThemeMode themeMode,
  ) {
    final ctrl = ref.read(eduOnboardingProvider.notifier);
    final paperStyle = EduPaperStyle.parse(profile.paperStyle.wireName);
    final mappedSurface = eduBoardSurfaceForPaperPreference(profile.paperStyle);

    return Column(
      key: const ValueKey('edu-wizard-step-feel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          english ? '2 · Calibrate your tutor & canvas' : '2 · 调校导师风格与白板手感',
          style: (compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
            color: palette.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          english
              ? 'Theme, whiteboard surface, tutor prompts, and lecture auto-start apply immediately; preset options below are saved for upcoming studio engines.'
              : '主题、白板底面、导师提问策略与开课语音播报会在完成后立即生效；其余偏好项会先保存在档案中供预览。',
          style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.45),
        ),
        const SizedBox(height: 16),
        Text(
          english ? 'Tutor pedagogy style (applied to desk & starter prompts)' : '私人导师教学风格（应用于书桌提问与首课）',
          style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        for (final style in EduTutorStyle.values) ...[
          _TutorStyleCard(
            key: ValueKey('edu-wizard-tutor-${style.name}'),
            style: style,
            selected: profile.tutorStyle == style,
            english: english,
            palette: palette,
            onTap: () => _runEdit(() => unawaited(ctrl.setTutorStyle(style))),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 10),
        Text(
          english ? 'Theme & whiteboard surface' : '明暗主题与白板底面',
          style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (mode, zh, en) in const [
              (ThemeMode.light, '浅色暖纸', 'Warm Ivory'),
              (ThemeMode.dark, '深色石板', 'Chalk Slate'),
              (ThemeMode.system, '跟随系统', 'System'),
            ])
              ChoiceChip(
                key: ValueKey('edu-wizard-theme-${mode.name}'),
                label: Text(english ? en : zh),
                selected: themeMode == mode,
                onSelected: (_) => _runEdit(() => unawaited(_queueThemeMode(mode))),
              ),
          ],
        ),
        const SizedBox(height: 10),
        EduPaperStylePicker(
          selected: paperStyle,
          onChanged: (next) => _runEdit(
            () => unawaited(ctrl.setPaperStyle(EduPaperPreference.parse(next.wireName))),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          english
              ? 'Active whiteboard surface on finish: ${mappedSurface.label} (vector texture preview below)'
              : '完成后默认白板底面将同步为：${mappedSurface.label}（下方实时预览纸纹）',
          style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: AppShape.radiusMd,
          child: SizedBox(
            height: 76,
            child: Stack(
              fit: StackFit.expand,
              children: [
                EduPaperBackground(style: paperStyle),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        english
                            ? '∫ x·eˣ dx = (x − 1)eˣ + C'
                            : '∫ x·eˣ dx = (x − 1)eˣ + C  ·  ${paperStyle.label}预览',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontFamily: 'monospace',
                          color: paperStyle.isDarkSurface ? const Color(0xFFF3F4EE) : palette.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          english ? 'Preferred handwriting pace (saved preference · preview)' : '偏好板书节奏（档案预设 · 预览）',
          style: theme.textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final pace in EduWritingPace.values)
              ChoiceChip(
                key: ValueKey('edu-wizard-pace-${pace.name}'),
                label: Text('${pace.label(english: english)} · ${pace.detail(english: english)}'),
                selected: profile.writingPace == pace,
                onSelected: (_) => _runEdit(() => unawaited(ctrl.setWritingPace(pace))),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Material(
          color: palette.card,
          shape: Squircle.border(AppShape.md, side: BorderSide(color: palette.hairline, width: 0.7)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile.adaptive(
                key: const ValueKey('edu-wizard-voice-switch'),
                dense: true,
                title: Text(english ? 'Auto-start voice lecturing on starter board' : '开课自动开启 AI 语音边写边讲'),
                subtitle: Text(
                  english
                      ? 'Applies when opening your starter lesson whiteboard'
                      : '打开首节互动白板课时自动开始边写边讲（零密钥语音）',
                ),
                value: _requestedVoice ?? profile.voiceLecturingEnabled,
                onChanged: (enabled) => _runEdit(() {
                  setState(() {
                    _requestedVoice = enabled;
                    _voiceWrite = ctrl.setVoiceLecturing(enabled);
                  });
                }),
              ),
              Divider(height: 1, thickness: 0.5, color: palette.hairline),
              SwitchListTile.adaptive(
                key: const ValueKey('edu-wizard-ambient-switch'),
                dense: true,
                title: Text(english ? 'Focus ambient soundscape (preference preview)' : '专注环境微白噪音偏好（档案预览）'),
                subtitle: Text(
                  english
                      ? 'Saved to profile for focus-timer soundscapes; does not play during setup'
                      : '先记入学习档案供专注声景预设，引导阶段暂不播放音频',
                ),
                value: profile.ambientAudioEnabled,
                onChanged: (v) => _runEdit(() => unawaited(ctrl.setAmbientAudio(v))),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReadyStep(
    ThemeData theme,
    EduStudioPalette palette,
    bool english,
    bool compact,
    EduOnboardingProfile profile,
  ) {
    final now = ref.read(eduOnboardingClockProvider)();
    final starter = profile.recommendedStarterLesson;
    final days = profile.daysUntilExam(now);
    final cardPad = compact ? 12.0 : 16.0;

    return Column(
      key: const ValueKey('edu-wizard-step-ready'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          english ? 'Your Personal Study Desk is Ready' : '你的私人学习书桌已铸造就绪',
          style: (compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
            color: palette.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          english
              ? 'Subject notebooks, tutor rigor, and your first interactive lesson are lined up.'
              : '学科书架、导师策略与你的首节互动白板课都已备齐，现在即可开始。',
          style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.45),
        ),
        const SizedBox(height: 16),
        DecoratedBox(
          key: const ValueKey('edu-wizard-summary-card'),
          decoration: ShapeDecoration(
            color: palette.card,
            shape: Squircle.border(AppShape.lg, side: BorderSide(color: palette.hairline, width: 0.8)),
          ),
          child: Padding(
            padding: EdgeInsets.all(cardPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _MetaPill(
                      label: profile.stage.label(english: english),
                      bg: palette.accentContainer,
                      fg: palette.onAccentContainer,
                    ),
                    _MetaPill(
                      label: profile.tutorStyle.label(english: english),
                      bg: palette.masteryContainer,
                      fg: palette.onMasteryContainer,
                    ),
                    _MetaPill(
                      label: '${profile.paperStyle.label(english: english)} · ${profile.writingPace.label(english: english)}',
                      bg: palette.surfaceLow,
                      fg: palette.inkSecondary,
                    ),
                    if (days != null)
                      _MetaPill(
                        label: english ? '$days days to exam' : '距目标考试 $days 天',
                        bg: palette.amberContainer,
                        fg: palette.onAmberContainer,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  english ? 'Notebooks created on your shelf:' : '已为你备好的学科笔记本：',
                  style: theme.textTheme.labelMedium?.copyWith(color: palette.inkTertiary),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final subject in profile.subjects.isEmpty ? profile.stage.defaultSubjects : profile.subjects)
                      _SubjectSpineChip(
                        subject: subject,
                        selected: true,
                        palette: palette,
                        onTap: null,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        DecoratedBox(
          key: const ValueKey('edu-wizard-starter-lesson-card'),
          decoration: ShapeDecoration(
            color: palette.accentContainer.withValues(alpha: palette.isDark ? 0.35 : 0.45),
            shape: Squircle.border(AppShape.lg, side: BorderSide(color: palette.accent.withValues(alpha: 0.35), width: 0.9)),
          ),
          child: Padding(
            padding: EdgeInsets.all(cardPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(AppIcons.write, size: 16, color: palette.accent),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        english ? 'Recommended Starter Whiteboard' : '为你匹配的首节互动白板课',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  starter.title,
                  style: theme.textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  starter.tagline,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.45),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBottomBar(
    ThemeData theme,
    EduStudioPalette palette,
    bool english,
    bool compact,
    EduOnboardingProfile profile,
    bool editingLocked,
  ) {
    final isLast = _index == _steps.length - 1;
    final nextLabel = switch (_currentStep) {
      _WizardStep.welcome => english ? 'Personalize My Desk (30s)' : '30 秒定制我的书桌',
      _WizardStep.studyGoal => english ? 'Next: Tutor & Canvas' : '下一步：调校导师与纸张',
      _WizardStep.studioFeel => english ? 'Preview Forged Desk' : '生成我的私人书桌',
      _WizardStep.ready => _finishing
          ? (english ? 'Saving…' : '正在保存…')
          : (english ? 'Enter My Study Desk' : '进入我的书桌'),
    };
    final failedAction = _failedAction;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_submitError != null) ...[
          DecoratedBox(
            key: const ValueKey('edu-wizard-save-error'),
            decoration: ShapeDecoration(
              color: palette.amberContainer,
              shape: Squircle.border(AppShape.md, side: BorderSide(color: palette.amber.withValues(alpha: 0.5))),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 8),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Text(
                    _submitError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.onAmberContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('edu-wizard-retry'),
                    onPressed: _busy
                        ? null
                        : () => _finish(
                            skipped: failedAction?.skipped ?? false,
                            launchStarter: failedAction?.launchStarter ?? false,
                          ),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    child: Text(english ? 'Retry' : '重试保存'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (widget.statusFooter != null) ...[
          FocusScope(
            canRequestFocus: !_busy,
            child: AbsorbPointer(
              absorbing: _busy,
              child: Opacity(
                opacity: _busy ? 0.55 : 1.0,
                child: widget.statusFooter!,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (isLast && widget.onLaunchStarterLesson != null) ...[
          OutlinedButton.icon(
            key: const ValueKey('edu-wizard-launch-starter'),
            onPressed: editingLocked ? null : () => _finish(launchStarter: true),
            icon: const Icon(AppIcons.write, size: 16),
            label: Text(
              english ? 'Open Starter Board' : '立即打开首节互动白板课',
              textAlign: TextAlign.center,
              softWrap: true,
            ),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton(
          key: isLast ? (widget.primaryFinishKey ?? const ValueKey('edu-wizard-finish')) : const ValueKey('edu-wizard-next'),
          onPressed: editingLocked ? null : (isLast ? () => _finish() : _next),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_finishing && isLast) ...[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.onAccent,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  nextLabel,
                  textAlign: TextAlign.center,
                  softWrap: true,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StageOptionPill extends StatelessWidget {
  const _StageOptionPill({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected ? palette.accentContainer : palette.card,
      shape: Squircle.border(
        AppShape.md,
        side: BorderSide(color: selected ? palette.accent : palette.hairline, width: selected ? 1.2 : 0.7),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppShape.radiusMd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 140, maxWidth: 260),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: selected ? palette.onAccentContainer : palette.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? palette.onAccentContainer.withValues(alpha: 0.85) : palette.inkSecondary,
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

class _SubjectSpineChip extends StatelessWidget {
  const _SubjectSpineChip({
    super.key,
    required this.subject,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String subject;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spine = eduSubjectSpineColorFor(subject, dark: palette.isDark);
    return Material(
      color: selected ? spine.withValues(alpha: palette.isDark ? 0.24 : 0.14) : palette.card,
      shape: Squircle.border(
        AppShape.sm,
        side: BorderSide(color: selected ? spine : palette.hairline, width: selected ? 1.2 : 0.7),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppShape.radiusSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 4,
                height: 14,
                decoration: BoxDecoration(color: spine, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  subject,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.ink,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (selected && onTap != null) ...[
                const SizedBox(width: 4),
                Icon(AppIcons.done, size: 13, color: spine),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TutorStyleCard extends StatelessWidget {
  const _TutorStyleCard({
    super.key,
    required this.style,
    required this.selected,
    required this.english,
    required this.palette,
    required this.onTap,
  });

  final EduTutorStyle style;
  final bool selected;
  final bool english;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected ? palette.accentContainer.withValues(alpha: palette.isDark ? 0.5 : 0.65) : palette.card,
      shape: Squircle.border(
        AppShape.md,
        side: BorderSide(color: selected ? palette.accent : palette.hairline, width: selected ? 1.2 : 0.7),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppShape.radiusMd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? AppIcons.done : AppIcons.write,
                size: 17,
                color: selected ? palette.accent : palette.inkTertiary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          style.label(english: english),
                          style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                        ),
                        _MetaPill(
                          label: style.badge(english: english),
                          bg: selected ? palette.accent : palette.surfaceLow,
                          fg: selected ? palette.onAccent : palette.inkSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      style.subtitle(english: english),
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
