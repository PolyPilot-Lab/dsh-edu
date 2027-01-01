// Single step zone rendered on the infinite whiteboard.
// Styled as an authentic board-writing section (lightweight paper wash +
// left marker accent bar, crisp chalk/marker active outline, and smooth
// chalkboard surface adaptation) rather than a heavy nested SaaS box.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_model.dart';
import '../../speech/read_aloud.dart';
import '../chat/dsh_ui/dsh_ui_model.dart';
import '../chat/dsh_ui/dsh_ui_widgets.dart';
import '../chat/render/markdown_body.dart';
import '../chat/render/markdown_math.dart';
import '../edu/edu_source_viewer_sheet.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_labs.dart';
import 'edu_board_scratchpad.dart';
import 'edu_board_stroke_font.dart';
import 'labs/edu_lab_humanities.dart' show EduPredictGateCard;

class EduBoardCard extends StatefulWidget {
  const EduBoardCard({
    super.key,
    required this.step,
    required this.active,
    required this.readingPhase,
    required this.onSelect,
    required this.onReadStep,
    this.onAskStep,
    this.surface = EduBoardSurface.whiteboard,
    double writeProgress = 1.0,
    bool writingActive = false,
    this.writeProgressListenable,
    this.onAnchorsMeasured,
    this.onScratchpadSubmit,
    this.onLabInteraction,
    this.onOpenClosedBook,
    this.onSourceAnswerReveal,
    this.onSendSourceToBoard,
    // Public named params back private fallbacks so getters reflect writeProgressListenable live.
    // ignore: prefer_initializing_formals
  }) : _writeProgress = writeProgress,
       // ignore: prefer_initializing_formals
       _writingActive = writingActive;

  final EduBoardStep step;
  final bool active;
  final ReadAloudPhase readingPhase;
  final VoidCallback onSelect;
  final VoidCallback onReadStep;
  final VoidCallback? onAskStep;
  final EduBoardSurface surface;
  final double _writeProgress;
  final bool _writingActive;

  /// Optional per-card progressive writing listenable (`EduBoardWritingNotifier.progressFor(step.id)`)
  /// so only the active card rebuilds during 60/120fps board writing animations.
  final ValueListenable<double>? writeProgressListenable;

  /// Progressive teacher board-writing reveal (`0.0..1.0`). Defaults to `1.0` (fully written).
  double get writeProgress => writeProgressListenable?.value ?? _writeProgress;

  /// Whether the moving teacher chalk/pen nib indicator is actively writing this card.
  bool get writingActive =>
      writeProgressListenable != null ? writeProgressListenable!.value < 0.999 : _writingActive;

  /// Reports measured card-local bounding boxes for cue sub-regions (`formula`, `lab`).
  final ValueChanged<Map<EduCueTarget, Rect>>? onAnchorsMeasured;

  /// Fired when the student submits handwritten strokes from the inline scratchpad for AI grading.
  final void Function(List<EduInkStroke> strokes, Size size)? onScratchpadSubmit;

  /// Fired when the student interacts with an embedded lab or predict micro-gate.
  final ValueChanged<String>? onLabInteraction;

  /// Opens the closed-book variant check sheet for this step.
  final VoidCallback? onOpenClosedBook;

  /// Guardrail callback invoked when a student reveals a masked reference answer in the source viewer.
  final Future<bool> Function()? onSourceAnswerReveal;

  /// Invoked when a student sends an original textbook/slide page snippet to the board.
  final ValueChanged<EduSourceSnippet>? onSendSourceToBoard;

  @override
  State<EduBoardCard> createState() => _EduBoardCardState();
}

class _EduBoardCardState extends State<EduBoardCard> {
  final GlobalKey _cardKey = GlobalKey();
  final GlobalKey _formulaKey = GlobalKey();
  final GlobalKey _labKey = GlobalKey();
  Map<EduCueTarget, Rect> _lastAnchors = const {};
  bool _anchorMeasureScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleAnchorMeasure();
  }

  @override
  void didUpdateWidget(covariant EduBoardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.step.id != widget.step.id ||
        oldWidget.step.formula != widget.step.formula ||
        oldWidget.step.title != widget.step.title ||
        oldWidget.active != widget.active ||
        (oldWidget.onAnchorsMeasured == null) != (widget.onAnchorsMeasured == null)) {
      if (oldWidget.step.id != widget.step.id) {
        _lastAnchors = const {};
      }
      _scheduleAnchorMeasure();
    }
  }

  void _scheduleAnchorMeasure() {
    if (widget.onAnchorsMeasured == null || _anchorMeasureScheduled) return;
    _anchorMeasureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorMeasureScheduled = false;
      _measureAnchors();
    });
  }

  static bool _anchorsClose(Map<EduCueTarget, Rect> a, Map<EduCueTarget, Rect> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null) return false;
      final r = entry.value;
      if ((r.left - other.left).abs() >= 1.5 ||
          (r.top - other.top).abs() >= 1.5 ||
          (r.width - other.width).abs() >= 1.5 ||
          (r.height - other.height).abs() >= 1.5) {
        return false;
      }
    }
    return true;
  }

  void _measureAnchors() {
    final cb = widget.onAnchorsMeasured;
    if (!mounted || cb == null) return;
    final cardBox = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    if (cardBox == null || !cardBox.hasSize) return;

    Rect? localRectOf(GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || box.size.width <= 0 || box.size.height <= 0) return null;
      final topLeft = box.localToGlobal(Offset.zero, ancestor: cardBox);
      if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
      return Rect.fromLTWH(topLeft.dx, topLeft.dy, box.size.width, box.size.height);
    }

    final next = <EduCueTarget, Rect>{};
    if (localRectOf(_formulaKey) case final f?) next[EduCueTarget.formula] = f;
    if (localRectOf(_labKey) case final l?) next[EduCueTarget.lab] = l;
    if (_anchorsClose(_lastAnchors, next)) return;
    _lastAnchors = next;
    cb(Map.unmodifiable(next));
  }

  Color _kindColor(BuildContext context, bool chalk) {
    final scheme = Theme.of(context).colorScheme;
    final colors = DshColors.of(context);
    if (chalk) {
      return switch (widget.step.kind) {
        EduStepKind.problem => const Color(0xFF8CD3FF),
        EduStepKind.concept => const Color(0xFF86EFAC),
        EduStepKind.hint => const Color(0xFFFCD34D),
        EduStepKind.derivation => const Color(0xFF93C5FD),
        EduStepKind.result => const Color(0xFFA5B4FC),
        EduStepKind.check => const Color(0xFFD8B4FE),
        EduStepKind.note => const Color(0xFFFCA5A5),
      };
    }
    return switch (widget.step.kind) {
      EduStepKind.problem => scheme.primary,
      EduStepKind.concept => const Color(0xFF1F9463),
      EduStepKind.hint => const Color(0xFFD97706),
      EduStepKind.derivation => scheme.primary,
      EduStepKind.result => const Color(0xFF2563EB),
      EduStepKind.check => const Color(0xFF7C3AED),
      EduStepKind.note => colors.warning,
    };
  }

  @override
  Widget build(BuildContext context) {
    final chalk = widget.surface == EduBoardSurface.chalkboard;
    final baseTheme = Theme.of(context);
    final effectiveTheme = chalk
        ? _chalkThemeFrom(baseTheme.brightness == Brightness.dark ? baseTheme : _darkBaseTheme())
        : (baseTheme.brightness == Brightness.dark ? _lightPaperTheme() : baseTheme);

    final listenable = widget.writeProgressListenable;
    if (listenable != null) {
      return Theme(
        data: effectiveTheme,
        child: ValueListenableBuilder<double>(
          valueListenable: listenable,
          builder: (context, progress, _) => _buildZone(
            context,
            chalk,
            rawProgress: progress,
            isWritingActive: progress < 0.999,
          ),
        ),
      );
    }

    return Theme(
      data: effectiveTheme,
      child: Builder(
        builder: (context) => _buildZone(
          context,
          chalk,
          rawProgress: widget.writeProgress,
          isWritingActive: widget.writingActive,
        ),
      ),
    );
  }

  Widget _buildZone(
    BuildContext context,
    bool chalk, {
    required double rawProgress,
    required bool isWritingActive,
  }) {
    final step = widget.step;
    final active = widget.active;
    final readingPhase = widget.readingPhase;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final badgeColor = _kindColor(context, chalk);
    final reading = readingPhase != ReadAloudPhase.idle;

    final parsedUi = step.uiJson == null ? null : parseDshUi(step.uiJson!);
    final embeddedView = parsedUi is DshUiParsed ? parsedUi.view : null;

    // Pre-lay out every section so lines never jump, then progressively sweep
    // left-to-right / line-by-line with a live chalk/pen nib while writing.
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final wp = disableAnim ? 1.0 : rawProgress.clamp(0.0, 1.0);
    final revealRunning = !disableAnim && wp < 0.999;
    final showPenFrontier = revealRunning && (isWritingActive || wp > 0.001);

    final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
    final hasBody = step.body.trim().isNotEmpty;
    final hasWhy = step.why != null && step.why!.trim().isNotEmpty;
    final hasInteractive = step.lab != null || embeddedView != null;
    final showScratchpad =
        widget.onScratchpadSubmit != null &&
        (step.allowScratchpad || step.kind == EduStepKind.problem || step.kind == EduStepKind.check);

    // Allocate contiguous timeline slices across present sections so exactly
    // one section holds the moving pen/chalk nib at every instant in (0, 1).
    const titleWeight = 0.18;
    final formulaWeight = hasFormula ? 0.34 : 0.0;
    final bodyWeight = hasBody ? 0.36 : 0.0;
    final whyWeight = hasWhy ? 0.14 : 0.0;
    final interactiveWeight = step.lab != null ? 0.26 : (hasInteractive ? 0.16 : 0.0);
    final totalWeight = titleWeight + formulaWeight + bodyWeight + whyWeight + interactiveWeight;

    var cursor = 0.0;
    double takeSlice(double weight) {
      if (weight <= 0 || !revealRunning) return 1.0;
      final start = cursor / totalWeight;
      cursor += weight;
      final end = cursor / totalWeight;
      return ((wp - start) / math.max(0.001, end - start)).clamp(0.0, 1.0);
    }

    final titleProgress = takeSlice(titleWeight);
    final formulaProgress = takeSlice(formulaWeight);
    final bodyProgress = takeSlice(bodyWeight);
    final whyProgress = takeSlice(whyWeight);
    final interactiveProgress = takeSlice(interactiveWeight);

    // Build reusable formula & interactive subtrees so step.predict can wrap them cleanly.
    Widget? formulaWidget;
    if (step.formula case final formula? when formula.trim().isNotEmpty) {
      if (normalizeTexForStrokeFont(formula.trim()) case final strokeFormula?
          when revealRunning && formulaProgress < 0.999) {
        formulaWidget = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: 0.0,
                child: _BoardFormulaView(
                  formulaKey: _formulaKey,
                  tex: formula.trim(),
                  style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
                ),
              ),
              if (formulaProgress > 0.001)
                EduStrokeFormulaView(
                  key: ValueKey('edu-stroke-formula-${step.id}'),
                  text: strokeFormula,
                  progress: formulaProgress,
                  color: scheme.onSurface,
                  fontSize: (theme.textTheme.bodyMedium?.fontSize ?? 15.0) * 1.48,
                  strokeWidth: chalk ? 2.15 : 2.0,
                  chalk: chalk,
                  nibColor: badgeColor,
                  showNib: showPenFrontier,
                ),
            ],
          ),
        );
      } else {
        formulaWidget = _WritingReveal(
          progress: formulaProgress,
          singleLine: true,
          showNib: showPenFrontier,
          nibColor: badgeColor,
          chalk: chalk,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: _BoardFormulaView(
              formulaKey: _formulaKey,
              tex: formula.trim(),
              style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface),
            ),
          ),
        );
      }
    }

    Widget? labWidget;
    if (step.lab case final lab?) {
      final view = EduLabView(
        spec: lab,
        drawProgress: revealRunning ? interactiveProgress : 1.0,
        onInteractionReport: widget.onLabInteraction,
        suppressLabPredictGate: step.predict != null,
      );
      labWidget = KeyedSubtree(
        key: _labKey,
        child: revealRunning
            ? Opacity(opacity: (interactiveProgress * 4.0).clamp(0.0, 1.0), child: view)
            : view,
      );
    }

    Widget? embeddedUiWidget;
    if (embeddedView != null) {
      final uiChild = EduBoardInteractiveZone(
        child: DshUiCard(
          view: embeddedView,
          memoryKey: 'board:${step.id}',
        ),
      );
      embeddedUiWidget = KeyedSubtree(
        key: step.lab == null ? _labKey : null,
        child: revealRunning ? Opacity(opacity: interactiveProgress, child: uiChild) : uiChild,
      );
    }

    Widget? bodyWidget;
    if (hasBody) {
      bodyWidget = _WritingReveal(
        progress: bodyProgress,
        lineHeight: 22.0,
        showNib: showPenFrontier,
        nibColor: badgeColor,
        chalk: chalk,
        child: MarkdownBody(
          text: step.body,
          selectable: false,
        ),
      );
    }

    final predict = step.predict;
    final predictWrapsMedia = predict != null && (formulaWidget != null || labWidget != null || embeddedUiWidget != null);
    final predictWrapsBodyOnly = predict != null && !predictWrapsMedia && bodyWidget != null;

    EduSourceSnippet? sourceSnippet;
    if (step.sourceRef case final sourceRef?) {
      final trimmedQuote = sourceRef.quote?.trim();
      final pageText = (trimmedQuote != null && trimmedQuote.isNotEmpty)
          ? trimmedQuote
          : (hasBody ? step.body.trim() : step.title);
      final highlightQuery = (trimmedQuote != null && trimmedQuote.isNotEmpty)
          ? trimmedQuote.split('\n').first.trim()
          : null;
      sourceSnippet = EduSourceSnippet(
        fileName: sourceRef.file,
        pageLabel: sourceRef.page,
        pageText: pageText,
        highlightQuery: highlightQuery,
        maskedAnswer: sourceRef.maskedAnswer,
      );
    }

    // Continuous board-writing rhythm: resting steps sit directly on the board
    // surface (transparent fill, no outer box border, clean 3dp left marker bar),
    // while the active step carries a soft focus highlight halo.
    final zoneFill = active
        ? (chalk ? const Color(0xFF21372F).withValues(alpha: 0.78) : Colors.white.withValues(alpha: 0.88))
        : Colors.transparent;

    final borderColor = active
        ? badgeColor.withValues(alpha: chalk ? (showPenFrontier ? 0.92 : 0.72) : (showPenFrontier ? 0.86 : 0.58))
        : Colors.transparent;

    return GestureDetector(
      onTap: widget.onSelect,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: AppMotion.of(context, const Duration(milliseconds: 240)),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: child),
        ),
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _scheduleAnchorMeasure();
            return false;
          },
          child: SizeChangedLayoutNotifier(
            child: AnimatedContainer(
              key: _cardKey,
              duration: AppMotion.of(context, AppMotion.quick),
              decoration: BoxDecoration(
                color: zoneFill,
                borderRadius: BorderRadius.circular(14),
                border: active
                    ? Border.all(
                        color: borderColor,
                        width: showPenFrontier ? 1.8 : 1.4,
                      )
                    : null,
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: badgeColor.withValues(
                            alpha: chalk ? (showPenFrontier ? 0.22 : 0.12) : (showPenFrontier ? 0.14 : 0.07),
                          ),
                          blurRadius: showPenFrontier ? 18 : 12,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : const [],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(active ? 13 : 4),
                child: Container(
                  // Tactile left marker/chalk accent margin
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: badgeColor.withValues(alpha: active ? 0.92 : (chalk ? 0.54 : 0.46)),
                        width: active ? 3.5 : 3.0,
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header: step number + kind pill + title
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active ? badgeColor : badgeColor.withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${step.order + 1}',
                              style: AppType.tabular(
                                theme.textTheme.labelSmall!.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: active ? (chalk ? const Color(0xFF14221C) : Colors.white) : badgeColor,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: chalk ? 0.16 : 0.11),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              step.kind.label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: badgeColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _WritingReveal(
                              progress: titleProgress,
                              lineHeight: 22.0,
                              showNib: showPenFrontier,
                              nibColor: badgeColor,
                              chalk: chalk,
                              child: Text(
                                step.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      // Source provenance badge (clickable -> 原页溯源层 sheet/drawer)
                      if (sourceSnippet != null) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: EduSourceBadgeChip.fromSnippet(
                            key: ValueKey('edu-card-source-${step.id}'),
                            snippet: sourceSnippet,
                            compact: true,
                            onRevealMaskedAnswer: widget.onSourceAnswerReveal,
                            onSendToBoard: widget.onSendSourceToBoard,
                          ),
                        ),
                      ],

                      if (predictWrapsMedia) ...[
                        if (bodyWidget != null) ...[
                          const SizedBox(height: 8),
                          bodyWidget,
                        ],
                        const SizedBox(height: 9),
                        EduPredictGateCard(
                          key: ValueKey('edu-card-predict-${step.id}'),
                          challenge: predict,
                          onPicked: (idx) => widget.onLabInteraction?.call(
                            '先猜后看：选择了「${predict.options[idx]}」',
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ?formulaWidget,
                              if (labWidget != null) ...[
                                if (formulaWidget != null) const SizedBox(height: 9),
                                labWidget,
                              ],
                              if (embeddedUiWidget != null) ...[
                                if (formulaWidget != null || labWidget != null) const SizedBox(height: 9),
                                embeddedUiWidget,
                              ],
                            ],
                          ),
                        ),
                      ] else ...[
                        // Display formula directly on the board surface (frameless lecture writing,
                        // auto-scaling native LaTeX, measured via [_formulaKey] for tight red circles!).
                        if (formulaWidget != null) ...[
                          const SizedBox(height: 8),
                          formulaWidget,
                        ],

                        // Step body (native Markdown + inline LaTeX)
                        if (bodyWidget != null) ...[
                          const SizedBox(height: 8),
                          if (predictWrapsBodyOnly)
                            EduPredictGateCard(
                              key: ValueKey('edu-card-predict-${step.id}'),
                              challenge: predict,
                              onPicked: (idx) => widget.onLabInteraction?.call(
                                '先猜后看：选择了「${predict.options[idx]}」',
                              ),
                              child: bodyWidget,
                            )
                          else
                            bodyWidget,
                        ],
                      ],

                      // Derivation reason note
                      if (step.why case final why? when why.trim().isNotEmpty) ...[
                        const SizedBox(height: 7),
                        _WritingReveal(
                          progress: whyProgress,
                          lineHeight: 18.0,
                          showNib: showPenFrontier,
                          nibColor: badgeColor,
                          chalk: chalk,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(AppIcons.tip, size: 14, color: colors.textTertiary),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  why,
                                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (!predictWrapsMedia) ...[
                        // Native movable math/physics/humanities lab
                        if (labWidget != null) ...[
                          const SizedBox(height: 9),
                          labWidget,
                        ],

                        // Embedded native dsh-ui v1/v2 card (reuses live sliders, plots, charts, tables!)
                        if (embeddedUiWidget != null) ...[
                          const SizedBox(height: 9),
                          embeddedUiWidget,
                        ],
                      ],

                      // Collapsible inline student scratchpad ("我的演算纸")
                      if (showScratchpad) ...[
                        const SizedBox(height: 8),
                        EduBoardScratchpad(
                          stepId: step.id,
                          surface: widget.surface,
                          initiallyExpanded: false,
                          onSubmitForCheck: widget.onScratchpadSubmit,
                        ),
                      ],

                      // Card footer: Read Aloud (Edge TTS) + Closed-Book Retest + Ask Here
                      const SizedBox(height: 7),
                      Opacity(
                        opacity: active ? 1.0 : 0.72,
                        child: Row(
                          children: [
                            _CardChipButton(
                              icon: reading ? AppIcons.stop : AppIcons.readAloud,
                              label: readingPhase == ReadAloudPhase.loading
                                  ? '准备朗读…'
                                  : reading
                                  ? '停止朗读'
                                  : '朗读',
                              highlighted: reading,
                              onTap: widget.onReadStep,
                            ),
                            if (step.closedBook != null && widget.onOpenClosedBook != null) ...[
                              const SizedBox(width: 6),
                              _CardChipButton(
                                key: ValueKey('edu-card-closed-book-${step.id}'),
                                icon: AppIcons.verified,
                                label: '闭卷复测',
                                highlighted: true,
                                onTap: widget.onOpenClosedBook!,
                              ),
                            ],
                            const Spacer(),
                            if (widget.onAskStep != null)
                              _CardChipButton(
                                icon: AppIcons.quote,
                                label: '问这一步',
                                onTap: widget.onAskStep!,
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
      ),
    );
  }
}

/// Pre-laid-out progressive left-to-right / line-by-line board writing reveal
/// inspired by Grind's `WriteCard`: keeps final text geometry locked so nothing
/// ever jumps lines while a tilted chalk/marker nib tracks the writing frontier.
class _WritingReveal extends StatelessWidget {
  const _WritingReveal({
    required this.progress,
    required this.showNib,
    required this.nibColor,
    required this.chalk,
    required this.child,
    this.lineHeight = 22.0,
    this.singleLine = false,
  });

  final double progress;
  final bool showNib;
  final Color nibColor;
  final bool chalk;
  final Widget child;
  final double lineHeight;
  final bool singleLine;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    if (p >= 0.999) return child;
    if (p <= 0.001) {
      // Reserve full final layout size with zero ink before this section's turn.
      return Opacity(opacity: 0.0, child: child);
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipPath(
          clipper: _WritingStaircaseClipper(
            progress: p,
            lineHeight: lineHeight,
            singleLine: singleLine,
          ),
          child: child,
        ),
        if (showNib)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _WritingNibPainter(
                  progress: p,
                  lineHeight: lineHeight,
                  singleLine: singleLine,
                  color: nibColor,
                  chalk: chalk,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

({int lineCount, int activeLine, double rowHeight, double lineFrac}) _writingCursorMetrics(
  Size size,
  double progress,
  double lineHeight,
  bool singleLine,
) {
  final lines = singleLine ? 1 : math.max(1, (size.height / lineHeight).round());
  final rowH = size.height / lines;
  final pos = progress.clamp(0.0, 1.0) * lines;
  final activeLine = pos.floor().clamp(0, lines - 1);
  final lineFrac = pos >= lines ? 1.0 : (pos - activeLine).clamp(0.0, 1.0);
  return (lineCount: lines, activeLine: activeLine, rowHeight: rowH, lineFrac: lineFrac);
}

class _WritingStaircaseClipper extends CustomClipper<Path> {
  const _WritingStaircaseClipper({
    required this.progress,
    required this.lineHeight,
    required this.singleLine,
  });

  final double progress;
  final double lineHeight;
  final bool singleLine;

  @override
  Path getClip(Size size) {
    final path = Path();
    if (size.width <= 0 || size.height <= 0) return path;
    final m = _writingCursorMetrics(size, progress, lineHeight, singleLine);
    if (m.activeLine > 0) {
      path.addRect(Rect.fromLTWH(-4, -4, size.width + 8, m.activeLine * m.rowHeight + 4));
    }
    final activeTop = m.activeLine * m.rowHeight;
    final revealW = (size.width * m.lineFrac).clamp(0.0, size.width);
    if (revealW > 0.2) {
      path.addRect(Rect.fromLTWH(-4, activeTop - 1, revealW + 4, m.rowHeight + 6));
    }
    return path;
  }

  @override
  bool shouldReclip(_WritingStaircaseClipper old) =>
      old.progress != progress || old.lineHeight != lineHeight || old.singleLine != singleLine;
}

class _WritingNibPainter extends CustomPainter {
  const _WritingNibPainter({
    required this.progress,
    required this.lineHeight,
    required this.singleLine,
    required this.color,
    required this.chalk,
  });

  final double progress;
  final double lineHeight;
  final bool singleLine;
  final Color color;
  final bool chalk;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final m = _writingCursorMetrics(size, progress, lineHeight, singleLine);
    final activeTop = m.activeLine * m.rowHeight;
    final tipX = (size.width * m.lineFrac).clamp(2.0, math.max(2.0, size.width - 1.0)).toDouble();
    final tipY = activeTop + m.rowHeight * 0.62;

    // Soft glowing writing frontier line along the active row.
    final beamPaint = Paint()
      ..color = (chalk ? const Color(0xFFF3FAF5) : color).withValues(alpha: chalk ? 0.34 : 0.26)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(tipX, activeTop + 2),
      Offset(tipX, activeTop + m.rowHeight - 2),
      beamPaint,
    );

    // Luminous ink/chalk contact spark right at the writing tip.
    canvas.drawCircle(
      Offset(tipX, tipY),
      9.0,
      Paint()..color = color.withValues(alpha: chalk ? 0.30 : 0.20),
    );
    canvas.drawCircle(
      Offset(tipX, tipY),
      4.2,
      Paint()..color = (chalk ? const Color(0xFFF8FCF9) : color).withValues(alpha: 0.78),
    );
    canvas.drawCircle(
      Offset(tipX, tipY),
      2.1,
      Paint()..color = Colors.white.withValues(alpha: 0.96),
    );

    // Tilted chalk stick (chalkboard) or dry-erase marker nib (whiteboard/grid).
    canvas.save();
    canvas.translate(tipX, tipY);
    canvas.rotate(0.64); // ~37° natural right-handed writing tilt
    if (chalk) {
      // Crisp white/tinted chalk stick angled up-right from the writing point.
      final stick = RRect.fromRectAndRadius(
        const Rect.fromLTRB(-2.6, -15.5, 2.6, -0.5),
        const Radius.circular(1.4),
      );
      canvas.drawRRect(stick, Paint()..color = const Color(0xFFF5FAF6));
      canvas.drawRRect(
        stick,
        Paint()
          ..color = color.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
    } else {
      // Tapered nib cone touching (0, 0).
      final nib = Path()
        ..moveTo(0, 0)
        ..lineTo(-2.4, -5.0)
        ..lineTo(2.4, -5.0)
        ..close();
      canvas.drawPath(nib, Paint()..color = color);
      // Marker barrel + metallic collar band.
      final barrel = RRect.fromRectAndRadius(
        const Rect.fromLTRB(-3.0, -17.0, 3.0, -4.6),
        const Radius.circular(1.6),
      );
      canvas.drawRRect(barrel, Paint()..color = const Color(0xFF2B3442));
      canvas.drawRect(
        const Rect.fromLTRB(-3.0, -9.2, 3.0, -7.2),
        Paint()..color = color.withValues(alpha: 0.92),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WritingNibPainter old) =>
      old.progress != progress ||
      old.lineHeight != lineHeight ||
      old.singleLine != singleLine ||
      old.color != color ||
      old.chalk != chalk;
}

/// Auto-fitting display formula for board cards: stays full display size when
/// it fits, and smoothly scales down (rather than silently clipping) when wide.
class _BoardFormulaView extends StatelessWidget {
  const _BoardFormulaView({
    required this.tex,
    required this.style,
    this.formulaKey,
  });

  final String tex;
  final TextStyle style;
  final GlobalKey? formulaKey;

  static final _asciiTextRe = RegExp(r'\\text\{([A-Za-z0-9 \-\.,;:]+)\}');

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize ?? 15.0;
    final color = style.color ?? Theme.of(context).colorScheme.onSurface;
    // Render ASCII math operators like \text{rank} with \mathrm{rank} so they
    // use the bundled Latin Modern Roman math font cleanly everywhere.
    final normalized = tex.replaceAllMapped(_asciiTextRe, (m) => '\\mathrm{${m.group(1)}}');
    return Center(
      child: FittedBox(
        key: formulaKey,
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Math.tex(
            normalized,
            displayMode: true,
            block: false,
            wrap: false,
            overflow: MathOverflow.visible,
            textStyle: TextStyle(
              fontSize: fontSize * mathScale,
              color: color,
              fontFamily: style.fontFamily,
              fontFamilyFallback: style.fontFamilyFallback,
            ),
            parseOptions: const ParseOptions(strict: Strict.ignore, streaming: false),
            onError: (context, _) => MathSource(source: tex, style: style, display: true),
          ),
        ),
      ),
    );
  }
}

ThemeData? _cachedLightPaperTheme;
ThemeData _lightPaperTheme() => _cachedLightPaperTheme ??= buildLightTheme();

ThemeData? _cachedDarkBaseTheme;
ThemeData _darkBaseTheme() => _cachedDarkBaseTheme ??= buildDarkTheme();

ThemeData _chalkThemeFrom(ThemeData base) {
  final darkScheme = ColorScheme.dark(
    primary: const Color(0xFF7CC4FF),
    onPrimary: const Color(0xFF10201A),
    primaryContainer: const Color(0xFF28473D),
    onPrimaryContainer: const Color(0xFFE2F5EE),
    secondary: const Color(0xFFFCD34D),
    surface: const Color(0xFF1E312A),
    onSurface: const Color(0xFFF1F5F0),
    onSurfaceVariant: const Color(0xFFC2D4CB),
    surfaceContainerLow: const Color(0xFF243B32),
    surfaceContainerHigh: const Color(0xFF2B463C),
    outlineVariant: const Color(0xFF436357),
  );
  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: darkScheme,
    textTheme: base.textTheme.apply(
      bodyColor: darkScheme.onSurface,
      displayColor: darkScheme.onSurface,
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: darkScheme.primary,
      thumbColor: darkScheme.primary,
      inactiveTrackColor: darkScheme.outlineVariant,
    ),
  );
}

class _CardChipButton extends StatelessWidget {
  const _CardChipButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = highlighted ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: highlighted
              ? theme.colorScheme.primary.withValues(alpha: 0.14)
              : theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
