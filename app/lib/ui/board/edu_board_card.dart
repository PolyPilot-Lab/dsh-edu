// Single step zone rendered on the infinite whiteboard.
// Styled as an authentic board-writing section (lightweight paper wash +
// left marker accent bar, crisp chalk/marker active outline, and smooth
// chalkboard surface adaptation) rather than a heavy nested SaaS box.

import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../board/edu_board_beats.dart';
import '../../board/edu_board_choreography.dart';
import '../../board/edu_board_cue.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_visual_frame.dart';
import '../../speech/read_aloud.dart';
import '../chat/dsh_ui/dsh_ui_live.dart' show DshUiQuizState;
import '../chat/dsh_ui/dsh_ui_model.dart';
import '../chat/dsh_ui/dsh_ui_plugin_controls.dart' show PluginControlsScope;
import '../chat/dsh_ui/dsh_ui_widgets.dart';
import '../chat/render/markdown_body.dart';
import '../chat/render/markdown_math.dart';
import '../common/stylus_slider.dart';
import '../edu/edu_source_viewer_sheet.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_handwrite_reveal.dart';
import 'edu_board_handwritten_math.dart';
import 'edu_board_labs.dart';
import 'edu_board_motion.dart';
import 'edu_board_scratchpad.dart';
import 'edu_board_stroke_font.dart';
import 'edu_board_title_brush.dart';
import 'edu_board_visual_anchors.dart';
import 'labs/edu_lab_humanities.dart' show EduPredictGateCard, EduPredictResponse;

class EduBoardCard extends StatefulWidget {
  const EduBoardCard({
    super.key,
    required this.step,
    this.hostScope,
    this.sessionId,
    this.boardId,
    required this.active,
    required this.readingPhase,
    required this.onSelect,
    required this.onReadStep,
    this.onAskStep,
    this.surface = EduBoardSurface.whiteboard,
    double writeProgress = 1.0,
    bool writingActive = false,
    this.restingNib = false,
    this.lecturePaused = false,
    this.explainingPrediction = false,
    this.writeProgressListenable,
    this.visualFrames,
    this.beatTimeline,
    this.onAnchorsMeasured,
    this.onVisualAnchorsMeasured,
    this.contentRevision = 0,
    this.scratchpadController,
    this.onScratchpadSubmit,
    this.onLabInteraction,
    this.predictResponse,
    this.onPredictUnlockedChanged,
    this.onOpenClosedBook,
    this.onOpenSource,
    // Public named params back private fallbacks so getters reflect writeProgressListenable live.
    // ignore: prefer_initializing_formals
  }) : _writeProgress = writeProgress,
       // ignore: prefer_initializing_formals
       _writingActive = writingActive;

  final EduBoardStep step;

  final String? hostScope;
  final String? sessionId;
  final String? boardId;
  final bool active;
  final bool lecturePaused;
  final bool explainingPrediction;
  final ReadAloudPhase readingPhase;
  final VoidCallback onSelect;
  final VoidCallback onReadStep;
  final VoidCallback? onAskStep;
  final EduBoardSurface surface;
  final double _writeProgress;
  final bool _writingActive;

  /// Park a single pen on the last written section of the active card.
  final bool restingNib;

  /// Optional per-card progressive writing listenable (`EduBoardWritingNotifier.progressFor(step.id)`)
  /// so only the active card rebuilds during 60/120fps board writing animations.
  final ValueListenable<double>? writeProgressListenable;
  final ValueListenable<List<EduBoardVisualFrame>>? visualFrames;

  /// Optional voice-anchored beat timeline mapping linear [writeProgress] onto
  /// per-slot reveal windows (`title`, `formula`, `body`, `why`, `lab`). When null
  /// or unmatched, falls back to the card's default weight-proportional slicing.
  final EduBoardBeatTimeline? beatTimeline;

  /// Progressive teacher board-writing reveal (`0.0..1.0`). Defaults to `1.0` (fully written).
  double get writeProgress => writeProgressListenable?.value ?? _writeProgress;

  /// Whether the moving teacher chalk/pen nib indicator is actively writing this card.
  bool get writingActive =>
      writeProgressListenable != null ? writeProgressListenable!.value < 0.999 : _writingActive;

  /// Reports measured card-local bounding boxes for cue sub-regions (`formula`, `lab`).
  final ValueChanged<EduBoardCardAnchors>? onAnchorsMeasured;
  final ValueChanged<EduBoardVisualAnchors>? onVisualAnchorsMeasured;
  final int contentRevision;

  /// Only request the page's ink history for a card that has a scratchpad.
  final ValueGetter<EduInkController>? scratchpadController;

  /// Fired when the student submits handwritten strokes from the inline scratchpad for AI grading.
  final void Function(List<EduInkStroke> strokes, Size size)? onScratchpadSubmit;

  /// Fired when the student interacts with an embedded lab or predict micro-gate.
  final ValueChanged<String>? onLabInteraction;

  final EduPredictResponse? predictResponse;

  /// Fired whenever a `predict` micro-gate changes its revealed state
  /// (`true` on pick/skip, `false` when the student taps re-guess).
  final ValueChanged<bool>? onPredictUnlockedChanged;

  /// Opens the closed-book variant check sheet for this step.
  final VoidCallback? onOpenClosedBook;

  /// The page binds source actions to the board and selection at tap time.
  final ValueChanged<EduSourceSnippet>? onOpenSource;

  @override
  State<EduBoardCard> createState() => _EduBoardCardState();
}

/// Keep the equation number clear of strokes without adding a new cue target.
final class EduBoardCardAnchors extends UnmodifiableMapView<EduCueTarget, Rect> {
  EduBoardCardAnchors(super.source, {this.formulaTag});

  final Rect? formulaTag;
}

class _EduBoardCardState extends State<EduBoardCard> {
  final GlobalKey _cardKey = GlobalKey();
  final GlobalKey _titleKey = GlobalKey();
  final GlobalKey _formulaKey = GlobalKey();
  final GlobalKey _formulaTagKey = GlobalKey();
  final GlobalKey _bodyKey = GlobalKey();
  final GlobalKey _whyKey = GlobalKey();
  final GlobalKey _labKey = GlobalKey();
  final GlobalKey _embeddedUiKey = GlobalKey();
  final _carriedVisuals = <EduBoardVisualTarget>{};
  ({bool title, bool formula, bool body, bool why, bool lab, bool embeddedUi})? _revealed;
  EduBoardCardAnchors _lastAnchors = EduBoardCardAnchors(const {});
  bool _anchorMeasureScheduled = false;
  String? _uiMemoryKey;

  @override
  void initState() {
    super.initState();
    _scheduleAnchorMeasure();
  }

  @override
  void didUpdateWidget(covariant EduBoardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final uiChanged = oldWidget.step.id != widget.step.id ||
        oldWidget.hostScope != widget.hostScope ||
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.boardId != widget.boardId ||
        oldWidget.step.uiJson != widget.step.uiJson;
    if (uiChanged) _uiMemoryKey = null;
    final newScope = oldWidget.step.id != widget.step.id ||
        oldWidget.boardId != widget.boardId ||
        oldWidget.contentRevision != widget.contentRevision;
    final frames = widget.visualFrames;
    if (newScope || oldWidget.visualFrames != frames || oldWidget.explainingPrediction != widget.explainingPrediction) {
      _carriedVisuals.clear();
      // A lecture starting under a finger freezes its new clock at zero.
      // Keep that already usable control visible through the first resume.
      if (!newScope && oldWidget.visualFrames == null && frames != null) {
        for (final frame in frames.value) {
          if (frame.stepId == widget.step.id && frame.frozenByLearner) _carriedVisuals.add(frame.target);
        }
      }
    }
    if (newScope ||
        uiChanged ||
        oldWidget.onVisualAnchorsMeasured != widget.onVisualAnchorsMeasured ||
        oldWidget.step.formula != widget.step.formula ||
        oldWidget.step.title != widget.step.title ||
        oldWidget.step.body != widget.step.body ||
        oldWidget.step.tag != widget.step.tag ||
        oldWidget.step.why != widget.step.why ||
        oldWidget.step.lab != widget.step.lab ||
        oldWidget.active != widget.active ||
        (oldWidget.onAnchorsMeasured == null) != (widget.onAnchorsMeasured == null)) {
      if (newScope) {
        _lastAnchors = EduBoardCardAnchors(const {});
      }
      _scheduleAnchorMeasure();
    }
  }

  void _scheduleAnchorMeasure() {
    if (_anchorMeasureScheduled || (widget.onAnchorsMeasured == null && widget.onVisualAnchorsMeasured == null)) return;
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
    if (!mounted) return;
    final cb = widget.onAnchorsMeasured;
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
    if (localRectOf(_titleKey) case final t?) next[EduCueTarget.title] = t;
    if (localRectOf(_formulaKey) case final f?) next[EduCueTarget.formula] = f;
    if (localRectOf(_bodyKey) case final b?) next[EduCueTarget.body] = b;
    final lab = localRectOf(_labKey);
    final embeddedUi = localRectOf(_embeddedUiKey);
    // Existing cues and lassos have a single interactive slot, native first.
    if ((lab ?? embeddedUi) case final visual?) next[EduCueTarget.lab] = visual;
    if (_revealed case final shown?) {
      widget.onVisualAnchorsMeasured?.call((
        title: shown.title ? next[EduCueTarget.title] : null,
        formula: shown.formula ? next[EduCueTarget.formula] : null,
        body: shown.body ? next[EduCueTarget.body] : null,
        why: shown.why ? localRectOf(_whyKey) : null,
        lab: shown.lab ? lab : null,
        embeddedUi: shown.embeddedUi ? embeddedUi : null,
      ));
    }
    if (cb == null) return;
    final tag = localRectOf(_formulaTagKey);
    if (_lastAnchors.formulaTag == tag && _anchorsClose(_lastAnchors, next)) return;
    _lastAnchors = EduBoardCardAnchors(next, formulaTag: tag);
    cb(_lastAnchors);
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
    final surfaceTheme = chalk
        ? _chalkThemeFrom(baseTheme.brightness == Brightness.dark ? baseTheme : _darkBaseTheme())
        : (baseTheme.brightness == Brightness.dark ? _lightPaperTheme() : baseTheme);
    final effectiveTheme = _withBoardHandTextTheme(surfaceTheme);

    return Theme(
      data: effectiveTheme,
      child: EduBoardHandwrittenMathScope(
        chalk: chalk,
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.writeProgressListenable, widget.visualFrames]),
          builder: (context, _) => _buildZone(
            context,
            chalk,
            rawProgress: widget.writeProgress,
            isWritingActive: widget.writingActive,
          ),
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

    final uiJson = step.uiJson;
    final parsedUi = uiJson == null ? null : parseDshUi(uiJson);
    final embeddedView = parsedUi is DshUiParsed ? parsedUi.view : null;

    // Pre-lay out every section so lines never jump, then progressively sweep
    // left-to-right / line-by-line with a live chalk/pen nib while writing.
    final disableAnim = EduBoardMotion.reduced(context);
    final wp = disableAnim ? 1.0 : rawProgress.clamp(0.0, 1.0);
    final beat = widget.beatTimeline;
    final useBeats = beat != null && beat.hasMatchedBeats;
    final revealRunning = !disableAnim && wp < (useBeats ? 1.0 : 0.999);
    final resting = widget.restingNib && active && !disableAnim && !revealRunning;
    final showPenFrontier = revealRunning && (isWritingActive || wp > 0.001);

    final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
    final hasBody = step.body.trim().isNotEmpty;
    final hasWhy = step.why != null && step.why!.trim().isNotEmpty;
    final hasInteractive = step.lab != null || embeddedView != null;
    final predict = step.predict;
    final predictWrapsMedia = step.predictionWrapsMedia(hasUi: embeddedView != null);
    final showScratchpad =
        widget.onScratchpadSubmit != null &&
        (step.allowScratchpad || step.kind == EduStepKind.problem || step.kind == EduStepKind.check);

    // A reason attached to a formula reads directly under that formula, so its
    // writing slice follows the formula instead of waiting until after the body.
    final whyUnderFormula = hasWhy && hasFormula;
    // Allocate contiguous timeline slices across present sections in visual
    // top-to-bottom order so exactly one section holds the moving pen/chalk nib
    // at every instant in (0, 1). Scale prose body/why weights with their text
    // length so multi-line explanations get proportional time instead of rushing
    // past in < 1s, while preserving the exact 0.18:0.34 title/formula ratio
    // when body is absent.
    const titleWeight = 0.18;
    final formulaWeight = hasFormula ? 0.34 : 0.0;
    final whyFormulaWeight = whyUnderFormula
        ? (step.why!.trim().runes.length / 32.0).clamp(0.12, 0.85)
        : 0.0;
    final bodyWeight = hasBody
        ? (step.body.trim().runes.length / 22.0).clamp(0.36, 3.20)
        : 0.0;
    final whyWeight = hasWhy && !whyUnderFormula
        ? (step.why!.trim().runes.length / 32.0).clamp(0.14, 1.10)
        : 0.0;
    final interactiveWeight = step.lab != null ? 0.26 : (hasInteractive ? 0.16 : 0.0);
    final totalWeight = titleWeight + formulaWeight + whyFormulaWeight + bodyWeight + whyWeight + interactiveWeight;

    var cursor = 0.0;
    double takeSlice(EduBoardBeatSlot slot, double weight) {
      if (weight <= 0 || !revealRunning) return 1.0;
      // Restart only the answer clock. The student must still be able to
      // read the question and reset it while the explanation is loading.
      if (widget.explainingPrediction &&
          (slot == EduBoardBeatSlot.title ||
              (predict == null && slot != EduBoardBeatSlot.lab) ||
              (predictWrapsMedia && slot == EduBoardBeatSlot.body))) {
        cursor += weight;
        return 1.0;
      }
      if (useBeats) {
        final value = beat.progressFor(slot, wp);
        if (value != null) return value;
      }
      if (wp <= 0.001) return 0.0;
      final start = cursor / totalWeight;
      cursor += weight;
      final end = cursor / totalWeight;
      return ((wp - start) / math.max(0.001, end - start)).clamp(0.0, 1.0);
    }

    final titleProgress = takeSlice(EduBoardBeatSlot.title, titleWeight);
    final double formulaProgress;
    final double whyFormulaProgress;
    final double bodyProgress;
    if (predictWrapsMedia) {
      // When predict wraps the formula/lab, the prompt body renders above the
      // gate and should write before the gated formula + derivation reason.
      bodyProgress = takeSlice(EduBoardBeatSlot.body, bodyWeight);
      formulaProgress = takeSlice(EduBoardBeatSlot.formula, formulaWeight);
      whyFormulaProgress = takeSlice(EduBoardBeatSlot.why, whyFormulaWeight);
    } else {
      formulaProgress = takeSlice(EduBoardBeatSlot.formula, formulaWeight);
      whyFormulaProgress = takeSlice(EduBoardBeatSlot.why, whyFormulaWeight);
      bodyProgress = takeSlice(EduBoardBeatSlot.body, bodyWeight);
    }
    final whyProgress = takeSlice(EduBoardBeatSlot.why, whyWeight);
    // The lecture clock runs independently, even while ink waits on a
    // spoken beat. Standalone replay draws the visual alongside the ink.
    final frames = widget.visualFrames?.value.where((frame) => frame.stepId == step.id);
    final labFrame = frames?.where((frame) => frame.target == EduBoardVisualTarget.lab).firstOrNull;
    final uiFrame = frames?.where((frame) => frame.target == EduBoardVisualTarget.embeddedUi).firstOrNull;
    double progressFor(EduBoardVisualFrame? frame) {
      if (frame != null && _carriedVisuals.contains(frame.target)) return 1.0;
      final progress = frame?.revealProgress ?? wp;
      return disableAnim && progress > 0 ? 1.0 : progress;
    }
    final emphasis = disableAnim ? 0.0 : beat?.labEmphasis(wp) ?? 0.0;
    final labProgress = progressFor(labFrame);
    final uiProgress = progressFor(uiFrame);

    // Build reusable formula & interactive subtrees so step.predict can wrap them cleanly.
    Widget? formulaWidget;
    if (step.formula case final formula? when formula.trim().isNotEmpty) {
      final baseFont = theme.textTheme.bodyMedium?.fontSize ?? 15.0;
      final formulaStyle = theme.textTheme.bodyMedium!.copyWith(
        color: scheme.onSurface,
        fontSize: baseFont * 1.32,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: AppType.boardHandCnFallback,
      );
      final tag = step.tag?.trim();
      final Widget ink;
      if (normalizeTexForStrokeFont(formula.trim()) case final strokeFormula?) {
        // Keep stroke-capable formulas in their handwritten vector strokes
        // through completion, rebuild, pause, seek, skip, and reduced motion
        // instead of crossfading into Math.tex after the last stroke.
        final strokeProgress = revealRunning ? formulaProgress : 1.0;
        final strokeActive = showPenFrontier && strokeProgress > 0.001 && strokeProgress < 0.999;
        ink = EduBoardHandwriteReveal(
          progress: 1.0,
          singleLine: true,
          showNib: false,
          restingNib: resting && !hasBody && !hasWhy,
          nibColor: badgeColor,
          chalk: chalk,
          child: EduStrokeFormulaView(
            key: ValueKey('edu-stroke-formula-${step.id}'),
            formulaKey: _formulaKey,
            text: strokeFormula,
            semanticsLabel: strokeFormula,
            progress: strokeProgress,
            color: scheme.onSurface,
            fontSize: baseFont * 1.75,
            strokeWidth: chalk ? 2.15 : 2.0,
            chalk: chalk,
            nibColor: badgeColor,
            showNib: strokeActive,
          ),
        );
      } else {
        ink = EduBoardHandwriteReveal(
          progress: formulaProgress,
          singleLine: true,
          showNib: showPenFrontier,
          restingNib: resting && !hasBody && !hasWhy,
          nibColor: badgeColor,
          chalk: chalk,
          child: _BoardFormulaView(
            formulaKey: _formulaKey,
            tex: formula.trim(),
            style: formulaStyle,
          ),
        );
      }
      final core = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Center(child: ink),
      );
      formulaWidget = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: core),
          if (tag != null && tag.isNotEmpty)
            Opacity(
              opacity: formulaProgress,
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  tag,
                  key: _formulaTagKey,
                  style: AppType.tabular(
                    AppType.boardHandStyle(
                      size: 13.5,
                      weight: FontWeight.w600,
                      height: 1.2,
                      latinLead: true,
                      color: colors.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    Widget? labWidget;
    if (step.lab case final lab?) {
      final view = EduLabView(
        key: ValueKey((widget.hostScope, widget.sessionId, widget.boardId, step.id)),
        spec: lab,
        drawProgress: labProgress,
        emphasis: emphasis,
        controlledX: labFrame?.parameters?['x'],
        onInteractionReport: widget.onLabInteraction,
        suppressLabPredictGate: step.predict != null,
        predictResponse: widget.predictResponse,
        onPredictUnlockedChanged: widget.onPredictUnlockedChanged,
      );
      labWidget = KeyedSubtree(
        key: _labKey,
        child: view,
      );
    }

    Widget? embeddedUiWidget;
    if (embeddedView != null) {
      final uiMemoryKey = _uiMemoryKey ??= eduBoardUiMemoryKey(
        hostScope: widget.hostScope,
        sessionId: widget.sessionId,
        boardId: widget.boardId,
        stepId: step.id,
        uiJson: uiJson!,
      );
      final uiChild = EduBoardInteractiveZone(
        componentId: EduBoardVisualTarget.embeddedUi.name,
        child: DshUiCard(
          key: ValueKey(uiMemoryKey),
          view: embeddedView,
          memoryKey: uiMemoryKey,
          trailing: embeddedView.live == null ? null : const _LiveEditObserver(),
        ),
      );
      embeddedUiWidget = KeyedSubtree(
        key: _embeddedUiKey,
        child: EduBoardVisualStage(
          progress: uiProgress,
          emphasis: emphasis,
          target: EduBoardVisualTarget.embeddedUi,
          child: uiChild,
        ),
      );
    }

    Widget? whyUnderFormulaWidget;
    if (step.why case final why? when why.trim().isNotEmpty && whyUnderFormula) {
      whyUnderFormulaWidget = EduBoardHandwriteReveal(
        key: _whyKey,
        progress: whyFormulaProgress,
        restingNib: resting && !hasBody,
        lineHeight: 18.0,
        showNib: showPenFrontier,
        nibColor: badgeColor,
        chalk: chalk,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            why,
            textAlign: TextAlign.center,
            style: AppType.boardHandStyle(
              size: 13.5,
              weight: FontWeight.w500,
              height: 1.42,
              fontStyle: chalk ? FontStyle.normal : FontStyle.italic,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    Widget? bodyWidget;
    if (hasBody) {
      bodyWidget = KeyedSubtree(
        key: _bodyKey,
        child: EduBoardHandwriteReveal(
          progress: bodyProgress,
          restingNib: resting && (!hasWhy || whyUnderFormula),
          lineHeight: 22.0,
          showNib: showPenFrontier,
          nibColor: badgeColor,
          chalk: chalk,
          child: MarkdownBody(
            text: step.body,
            selectable: false,
          ),
        ),
      );
    }

    Widget? whyBelowBody;
    if (step.why case final why? when why.trim().isNotEmpty && !whyUnderFormula) {
      whyBelowBody = EduBoardHandwriteReveal(
        key: _whyKey,
        progress: whyProgress,
        restingNib: resting,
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
                style: AppType.boardHandStyle(
                  size: 13.5,
                  weight: FontWeight.w500,
                  height: 1.42,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    EduSourceSnippet? sourceSnippet;
    if (step.sourceRef case final sourceRef?) {
      final trimmedQuote = sourceRef.quote?.trim();
      final pageText = (trimmedQuote != null && trimmedQuote.isNotEmpty)
          ? trimmedQuote
          : (hasBody && !step.protectsBody(hasUi: embeddedView != null) ? step.body.trim() : step.title);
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

    // Board-writing rhythm: regular steps are written straight onto the board
    // paper (transparent, no box or card shadow) with only the active step's
    // left accent bar lit; sticky hint/note steps keep a soft paper sheet.
    final isSticky = step.kind == EduStepKind.hint || step.kind == EduStepKind.note;
    final zoneFill = isSticky
        ? (chalk
              ? scheme.surfaceContainerLow.withValues(alpha: 0.72)
              : const Color(0xFFFFFDF5).withValues(alpha: 0.86))
        : Colors.transparent;
    final sheetBorder = badgeColor.withValues(alpha: chalk ? 0.34 : 0.26);
    final accentAlpha = active ? 0.96 : (chalk ? 0.52 : 0.44);

    final cardContent = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _scheduleAnchorMeasure();
        return false;
      },
      child: SizeChangedLayoutNotifier(
        child: AnimatedContainer(
          key: _cardKey,
          duration: EduBoardMotion.of(context, EduBoardMotion.cardAccentShift),
          decoration: BoxDecoration(
            color: zoneFill,
            borderRadius: BorderRadius.circular(isSticky ? 12 : 6),
            border: isSticky ? Border.all(color: sheetBorder, width: 1.0) : null,
            boxShadow: isSticky
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: chalk ? 0.18 : 0.06),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : const [],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(isSticky ? 11 : 4),
            child: Container(
              // Tactile left marker/chalk accent margin
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: badgeColor.withValues(alpha: accentAlpha),
                    width: active ? 3.2 : 2.2,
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
                        child: KeyedSubtree(
                          key: _titleKey,
                          child: EduBoardHandwriteReveal(
                            progress: titleProgress,
                            restingNib: resting && !hasFormula && !hasBody && !hasWhy,
                            lineHeight: 22.0,
                            showNib: showPenFrontier,
                            nibColor: badgeColor,
                            chalk: chalk,
                            child: EduBoardTitleBrush(
                              progress: revealRunning ? (titleProgress * 1.35).clamp(0.0, 1.0) : 1.0,
                              color: chalk ? const Color(0xFFFCD34D) : const Color(0xFFFFD95A),
                              chalk: chalk,
                              child: Text(
                                step.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.boardHandStyle(
                                  size: 16.5,
                                  weight: FontWeight.w700,
                                  height: 1.38,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Source provenance badge (clickable -> 原页溯源层 sheet/drawer)
                  if (sourceSnippet case final snippet?) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: EduSourceBadgeChip.fromSnippet(
                        key: ValueKey('edu-card-source-${step.id}'),
                        snippet: snippet,
                        compact: true,
                        onTap: widget.onOpenSource == null ? null : () => widget.onOpenSource?.call(snippet),
                      ),
                    ),
                  ],

                  if (predict != null) ...[
                    if (predictWrapsMedia && bodyWidget != null) ...[
                      const SizedBox(height: 8),
                      bodyWidget,
                    ],
                    const SizedBox(height: 9),
                    EduPredictGateCard(
                      key: ValueKey('edu-card-predict-${step.id}'),
                      challenge: predict,
                      response: widget.predictResponse,
                      onRevealedChanged: widget.onPredictUnlockedChanged,
                      onPicked: (idx) {
                        widget.onLabInteraction?.call(
                          '先猜后看：选择了「${predict.options[idx]}」',
                        );
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!predictWrapsMedia) ?bodyWidget,
                          ?formulaWidget,
                          if (whyUnderFormulaWidget != null) ...[
                            const SizedBox(height: 3),
                            whyUnderFormulaWidget,
                          ],
                          if (whyBelowBody != null) ...[
                            const SizedBox(height: 7),
                            whyBelowBody,
                          ],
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

                    // Derivation reason attached to the formula sits directly beneath it so
                    // visual order matches the title -> formula -> why -> body writing timeline.
                    if (whyUnderFormulaWidget != null) ...[
                      const SizedBox(height: 3),
                      whyUnderFormulaWidget,
                    ],

                    // Step body (native Markdown + inline LaTeX)
                    if (bodyWidget != null) ...[
                      const SizedBox(height: 8),
                      bodyWidget,
                    ],
                    if (whyBelowBody != null) ...[
                      const SizedBox(height: 7),
                      whyBelowBody,
                    ],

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
                      controller: widget.scratchpadController?.call(),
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
                            key: ValueKey('edu-card-ask-${step.id}'),
                            icon: AppIcons.quote,
                            label: '追问',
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
    );

    // An already-visible prediction must not disappear at the start of its
    // explanation. Other voice-held cards retain only their layout geometry.
    final visible = rawProgress > 0 ||
        widget.explainingPrediction ||
        _carriedVisuals.isNotEmpty ||
        (hasInteractive && (frames?.any((frame) => frame.revealProgress > 0) ?? false));
    if (widget.onVisualAnchorsMeasured != null) {
      final revealed = (
        title: visible && titleProgress > 0,
        formula: visible && hasFormula && formulaProgress > 0,
        body: visible && hasBody && bodyProgress > 0,
        why: visible && hasWhy && (whyUnderFormula ? whyFormulaProgress : whyProgress) > 0,
        lab: visible && labWidget != null && labProgress > 0,
        embeddedUi: visible && embeddedUiWidget != null && uiProgress > 0,
      );
      if (_revealed != revealed) {
        _revealed = revealed;
        _scheduleAnchorMeasure();
      }
    }
    final gatedCard = Stack(
      clipBehavior: Clip.none,
      children: [
        Visibility(
          visible: visible,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: cardContent,
        ),
        if (active && widget.lecturePaused && !visible)
          Positioned.fill(
            child: Center(
              child: Text(
                '第 ${step.order + 1} 步已暂停',
                style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
      ],
    );
    final enterDuration = EduBoardMotion.of(context, EduBoardMotion.cardEnter);
    return GestureDetector(
      supportedDevices: StylusControlScope.surfaceDevicesOf(context),
      onTap: widget.onSelect,
      child: enterDuration == Duration.zero
          ? gatedCard
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: enterDuration,
              curve: EduBoardMotion.cardEnterCurve,
              builder: (context, t, child) => Opacity(
                opacity: t.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, (1 - t) * EduBoardMotion.cardEnterRise),
                  child: child,
                ),
              ),
              child: gatedCard,
            ),
    );
  }
}

/// Observe the existing live host from inside its inherited scopes. A tap
/// on whitespace or a static chart is not evidence of a learner edit.
class _LiveEditObserver extends StatefulWidget {
  const _LiveEditObserver();

  @override
  State<_LiveEditObserver> createState() => _LiveEditObserverState();
}

class _LiveEditObserverState extends State<_LiveEditObserver> {
  Listenable? _changes;

  late VoidCallback _edited;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changes?.removeListener(_edited);
    final controls = PluginControlsScope.maybeOf(context);
    final quiz = DshUiQuizState.maybeOf(context);
    var drafts = controls?.draftValues;
    var picks = quiz?.picks;
    _edited = () {
      // Validation, busy status and delayed acknowledgements also notify.
      final nextDrafts = controls?.draftValues;
      final nextPicks = quiz?.picks;
      if (mapEquals(drafts, nextDrafts) && mapEquals(picks, nextPicks)) return;
      drafts = nextDrafts;
      picks = nextPicks;
      EduBoardGestureLock.edited(context, componentId: EduBoardVisualTarget.embeddedUi.name);
    };
    _changes = Listenable.merge([controls, quiz])..addListener(_edited);
  }

  @override
  void dispose() {
    _changes?.removeListener(_edited);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Auto-fitting display formula for board cards: stays full display size when
/// it fits, and smoothly scales down (rather than silently clipping) when wide.
class _BoardFormulaView extends StatelessWidget {
  const _BoardFormulaView({
    required this.tex,
    required this.style,
    required this.formulaKey,
  });

  final String tex;
  final TextStyle style;
  final GlobalKey formulaKey;

  static final _asciiTextRe = RegExp(r'\\text\{([A-Za-z0-9 \-\.,;:]+)\}');

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize ?? 15.0;
    final color = style.color ?? Theme.of(context).colorScheme.onSurface;
    final chalk = EduBoardHandwrittenMathScope.maybeOf(context)?.chalk ?? false;
    // Render ASCII math operators like \text{rank} with \mathrm{rank} so they
    // use upright handwritten glyphs cleanly everywhere.
    final normalized = tex.replaceAllMapped(_asciiTextRe, (m) => '\\mathrm{${m.group(1)}}');
    return FittedBox(
      key: formulaKey,
      fit: BoxFit.scaleDown,
      alignment: Alignment.center,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: EduBoardHandwrittenMathView(
          normalized,
          displayMode: true,
          chalk: chalk,
          textStyle: TextStyle(
            fontSize: fontSize * mathScale,
            color: color,
            fontFamily: style.fontFamily,
            fontFamilyFallback: style.fontFamilyFallback ?? AppType.boardHandCnFallback,
          ),
          parseOptions: const ParseOptions(strict: Strict.ignore, streaming: false),
          onError: (context, _) => MathSource(source: tex, style: style, display: true),
        ),
      ),
    );
  }
}

/// Applies the bundled handwriting typeface (`EduHandCn`) to board prose styles
/// (`bodyLarge`, `bodyMedium`, `bodySmall`) while keeping UI label chips in sans
/// and code blocks in `JetBrainsMono`.
ThemeData _withBoardHandTextTheme(ThemeData base) {
  final t = base.textTheme;
  TextStyle? handBody(TextStyle? s, double fallbackSize, double fallbackHeight) {
    return (s ?? TextStyle(fontSize: fallbackSize, height: fallbackHeight)).copyWith(
      fontFamily: AppType.boardHandCnFamily,
      fontFamilyFallback: AppType.boardHandCnFallback,
      fontWeight: FontWeight.w500,
    );
  }

  return base.copyWith(
    textTheme: t.copyWith(
      bodyLarge: handBody(t.bodyLarge, 15.0, 1.58),
      bodyMedium: handBody(t.bodyMedium, 15.0, 1.58),
      bodySmall: handBody(t.bodySmall, 13.5, 1.42),
    ),
  );
}

ThemeData? _cachedLightPaperTheme;
ThemeData _lightPaperTheme() => _cachedLightPaperTheme ??= buildLightTheme();

ThemeData? _cachedDarkBaseTheme;
ThemeData _darkBaseTheme() => _cachedDarkBaseTheme ??= buildDarkTheme();

ThemeData _chalkThemeFrom(ThemeData base) {
  if (base.extension<EduStudioPalette>()?.isDark == true) return base;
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
