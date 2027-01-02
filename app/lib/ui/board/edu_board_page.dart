// Fullscreen DSH-EDU Infinite Whiteboard Page:
// - 2D multi-column infinite canvas (pan, focal pinch-zoom, 3 board surfaces, minimap, fit-all)
// - Tablet Handwriting Focus Mode (92% pure writing surface + left-edge floating side pen case + auto palm rejection)
// - Variable-width calligraphy nibs, 3 shapes (自由/直线/箭头), multiply highlighter, fading laser pointer, hover preview
// - AI Teacher Dynamic Annotations layer (animated red circles, wavy underlines, curved callout arrows, laser sweeps)
// - Embedded Full-Duplex Voice Lecture Dock (reusing VoiceCallController + AEC + two-stage barge-in + live cue sync)
// - Tap / circle-to-ask lasso quoting back into the chat composer draft

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../board/edu_board_archive.dart';
import '../../board/edu_board_beats.dart';
import '../../board/edu_board_choreography.dart';
import '../../board/edu_board_cue.dart';
import '../../board/edu_board_encoding.dart';
import '../../board/edu_board_exporter.dart';
import '../../board/edu_board_gestures.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_intent.dart' show buildEduBoardFollowUpPayload;
import '../../board/edu_board_lasso.dart';
import '../../board/edu_board_layout.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart' show EduBoardBranchLink;
import '../../board/edu_board_player.dart';
import '../../board/edu_board_store.dart';
import '../../board/edu_board_timeref.dart';
import '../../board/edu_board_vision_payload.dart';
import '../../board/edu_board_visual_frame.dart';
import '../../board/edu_math_expr.dart' show EduMathVerifier;
import '../../edu/edu_bookshelf_store.dart' show eduBookshelfProvider;
import '../../edu/edu_cheatsheet_exporter.dart';
import '../../edu/edu_workspace_bridge.dart' show bumpEduBoardArchive, eduBoardArchiveProvider;
import '../../feel/feel.dart';
import '../../speech/call/voice_call.dart';
import '../../speech/read_aloud.dart';
import '../../state/attachments.dart' show DraftAttachment;
import '../../state/edu_board_split_state.dart';
import '../../state/hosts_state.dart' show HostRef, activeHostProvider;
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../state/study_ledger_state.dart' show StudyItemStatus, studyLedgerProvider, studyLedgerWriterProvider;
import '../chat/dsh_ui/dsh_ui_model.dart' show DshUiParsed, parseDshUi;
import '../edu/edu_source_viewer_sheet.dart';
import '../speech/speech_ui.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../edu/edu_studio_tokens.dart';
import 'edu_board_canvas.dart';
import 'edu_board_card.dart';
import 'edu_board_controllers.dart';
import 'edu_board_curtain.dart';
import 'edu_board_followup_box.dart';
import 'edu_board_hero_tile.dart' show EduBoardTilePalette;
import 'edu_board_ink_snapshot.dart';
import 'edu_board_minimap.dart';
import 'edu_board_motion.dart';
import 'edu_board_rail_hint.dart';
import 'edu_board_visual_anchors.dart';
import 'edu_board_voice_dock.dart';
import 'edu_board_study.dart';
import 'edu_closed_book_gate.dart';
import 'labs/edu_lab_humanities.dart' show EduPredictResponse;

bool _canRenderUi(String json) => parseDshUi(json) is DshUiParsed;

/// Pushes a nested lecture interrupt checkpoint onto [EduBoardPage]'s active
/// [EduBoardPlayer] for regression testing multi-level resume behavior.
@visibleForTesting
void debugPushNestedLectureInterrupt(State<EduBoardPage> state) {
  (state as _EduBoardPageState)._interruptLectureForQuestion();
}

class EduBoardPage extends ConsumerStatefulWidget {
  const EduBoardPage({
    super.key,
    required this.doc,
    this.onQuote,
    this.onFollowUp,
    this.followUpRunning = false,
    this.onAssistReveal,
    this.study,
    this.callConversationFactory,
    this.voiceControllerFactory,
    this.initialCues = const [],
    this.embedded = false,
    this.onClose,
    this.initialSurface,
    this.onSurfaceChanged,
    this.autoStartLecture = false,
    this.chatRailCollapsed = false,
    this.onToggleChatRail,
    this.hasUnreadChat = false,
    this.showChatRailHint = false,
    this.onDismissChatRailHint,
    this.onSubmitInkVision,
    this.onClosedBookResult,
    this.branchLinks = const [],
    this.isStreaming = false,
    this.pendingStepTitle,
    this.rawBoardJson,
    this.archive,
    this.onLabInteraction,
  });

  final EduBoardDoc doc;

  /// Sends a quoted step excerpt back into the chat composer draft without auto-sending.
  final ValueChanged<String>? onQuote;

  /// Dispatches a direct in-board follow-up from the quick-ask box so the teacher
  /// streams a branch patch and starts lecturing immediately without leaving the board.
  final EduBoardFollowUpHandler? onFollowUp;

  /// Whether the hosting conversation currently has an assistant reply in flight.
  final bool followUpRunning;

  /// Optional guardrail hook invoked when a hint/result step is revealed for the first time.
  final ValueChanged<EduBoardStep>? onAssistReveal;
  final EduBoardStudy? study;

  /// Optional live conversation factory enabling embedded full-duplex voice lecturing.
  final CallConversation? Function()? callConversationFactory;

  /// Optional test hook to inject a deterministic [VoiceCallController].
  final EduBoardVoiceControllerFactory? voiceControllerFactory;

  /// Optional initial AI teacher dynamic annotations to animate on entry.
  final List<EduBoardCue> initialCues;

  /// Renders as an embedded split-view pane instead of a standalone pushed route.
  /// When true, close invokes [onClose] and quoting invokes [onQuote] without popping navigation.
  final bool embedded;

  /// Called when the close button is tapped while [embedded] is true.
  final VoidCallback? onClose;

  /// Optional initial surface preset overriding saved/system defaults.
  final EduBoardSurface? initialSurface;

  /// Notified on initial surface resolution and whenever the user switches board surfaces.
  final ValueChanged<EduBoardSurface>? onSurfaceChanged;

  /// When true, automatically starts the step-by-step teacher walkthrough (write -> laser -> circle -> read -> advance).
  final bool autoStartLecture;

  /// Whether the sibling right-hand chat rail is currently collapsed (embedded split mode).
  final bool chatRailCollapsed;

  /// Toggles collapsing/expanding the right-hand chat rail in embedded split mode.
  final VoidCallback? onToggleChatRail;

  /// Shows a subtle unread dot on the expand-chat button when an AI reply arrived while collapsed.
  final bool hasUnreadChat;

  /// Plays the one-time first-entry elastic bounce & "对话在这里" hint when the rail auto-hides.
  final bool showChatRailHint;

  /// Called when the one-time rail hint finishes or is dismissed.
  final VoidCallback? onDismissChatRailHint;

  /// Delivers a high-contrast cropped handwriting PNG attachment + surgical grading prompt to chat.
  final void Function(DraftAttachment snapshot, String prompt)? onSubmitInkVision;

  /// Reports honest mastery verification outcomes from [EduClosedBookGatePanel].
  final void Function(EduClosedBookResult result)? onClosedBookResult;

  /// Spatial side-branch connectors drawn as curved dashed arrows with label pills.
  final List<EduBoardBranchLink> branchLinks;

  /// Whether new steps are actively streaming onto this whiteboard.
  final bool isStreaming;

  /// Optional title of the next step currently being streamed.
  final String? pendingStepTitle;

  /// Original chat fence, which may predate the resolved [doc].
  final String? rawBoardJson;

  /// Optional file-backed archive instance (defaults to app-support `edu_boards/`).
  final EduBoardArchive? archive;

  /// Reports student interactions inside interactive labs or "先猜后看" micro-gates.
  final ValueChanged<String>? onLabInteraction;

  static Route<void> route({
    required EduBoardDoc doc,
    ValueChanged<String>? onQuote,
    ValueChanged<EduBoardStep>? onAssistReveal,
    EduBoardStudy? study,
    CallConversation? Function()? callConversationFactory,
    EduBoardVoiceControllerFactory? voiceControllerFactory,
    List<EduBoardCue> initialCues = const [],
    EduBoardSurface? initialSurface,
    ValueChanged<EduBoardSurface>? onSurfaceChanged,
    bool autoStartLecture = false,
    void Function(DraftAttachment snapshot, String prompt)? onSubmitInkVision,
    void Function(EduClosedBookResult result)? onClosedBookResult,
    List<EduBoardBranchLink> branchLinks = const [],
    bool isStreaming = false,
    String? pendingStepTitle,
    String? rawBoardJson,
    EduBoardArchive? archive,
    ValueChanged<String>? onLabInteraction,
  }) => routeFor(
    EduBoardPage(
      doc: doc,
      onQuote: onQuote,
      onAssistReveal: onAssistReveal,
      study: study,
      callConversationFactory: callConversationFactory,
      voiceControllerFactory: voiceControllerFactory,
      initialCues: initialCues,
      initialSurface: initialSurface,
      onSurfaceChanged: onSurfaceChanged,
      autoStartLecture: autoStartLecture,
      onSubmitInkVision: onSubmitInkVision,
      onClosedBookResult: onClosedBookResult,
      branchLinks: branchLinks,
      isStreaming: isStreaming,
      pendingStepTitle: pendingStepTitle,
      rawBoardJson: rawBoardJson,
      archive: archive,
      onLabInteraction: onLabInteraction,
    ),
  );

  static Route<void> routeFor(Widget page) => PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 190),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (context, animation, _, child) {
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );

  @override
  ConsumerState<EduBoardPage> createState() => _EduBoardPageState();
}

enum _ManualSwitchPlayback { none, speak, autoPlay }

final class _CurtainedClosedBookGate {
  const _CurtainedClosedBookGate({
    required this.step,
    required this.variantKey,
    required this.originalKey,
    required this.binding,
    required this.restoreGeneration,
    required this.isCurrent,
  });

  final EduBoardStep step;
  final String variantKey;
  final String originalKey;
  final EduBoardCurtainGateBinding? binding;
  final int restoreGeneration;
  final bool Function() isCurrent;
}

class _EduBoardPageState extends ConsumerState<EduBoardPage> with TickerProviderStateMixin {
  final EduInkController _ink = EduInkController();
  // A later check can leave the visible prefix during replay, then remount.
  final _scratchpads = <String, EduInkController>{};
  final Map<String, double> _measuredHeights = {};
  final Map<String, Map<EduCueTarget, Rect>> _measuredAnchors = {};
  int _anchorVersion = 0;
  final _reportedAssistIds = <(int, String, EduStepKind)>{};
  final _assistWrites = <(int, String, EduStepKind), Future<bool>>{};
  bool _assistFailed = false;
  int _selectionRevision = 0;
  int? _pendingManualSelection;
  _ManualSwitchPlayback _pendingSwitchPlayback = _ManualSwitchPlayback.none;
  // Only an unchanged prefix can keep an outstanding ledger request. A new
  // walkthrough takes over visibility without discarding that request.
  int _contentRevision = 0;
  int _lectureRevision = 0;
  int _furthestReveal = 0;
  int _cueRevision = 0;
  final Set<String> _peekedVariantKeys = {};
  final Set<String> _peekedBoardVariantKeys = {};
  final Set<String> _missedChoiceKeys = {};
  _CurtainedClosedBookGate? _curtainedGate;
  bool _closedBookModalOpen = false;
  int _inkVersion = 0;
  (EduBoardDoc, int)? _inkPlacement;
  int _restoreGeneration = 0;
  String? _legacyStorageId;
  late Future<void> _restoration;
  late HostRef _restoreHost;
  late EduBoardArchive _archive;
  EduBoardSnapshot? _retestSource;
  final _legacyRetestSources = <EduBoardSnapshot>[];

  ProviderContainer get _owner => widget.study?.container ?? ProviderScope.containerOf(context, listen: false);

  // A late anonymous draft still needs the original fence, even after the
  // current session has saved a canonical copy of the base document.
  EduBoardRetestHistory? get _pendingRetests {
    final sessionId = widget.study?.sessionId;
    final doc = _archiveDoc;
    final scoped = _retestSource?.retestHistoryFor(doc, sessionId: sessionId);
    if (scoped != null) return scoped;
    for (final source in _legacyRetestSources) {
      // Use the storage identity for validation, keeping the chat row's ID
      // stable on screen. The ledger still verifies both rows and the session.
      if (source.id != doc.id && source.id != _doc.legacyId) continue;
      final candidate = source.id == doc.id ? doc : doc.copyWith(id: source.id);
      final history = source.retestHistoryFor(candidate, sessionId: sessionId);
      if (history != null) return history;
    }
    return null;
  }

  bool _ownsRestore(int gen) => gen == _restoreGeneration && _owner.read(activeHostProvider) == _restoreHost;

  bool get _restoring => !_ink.inputEnabled;
  bool _revealChangedWhileRestoring = false;
  bool _liveUpdateWhileRestoring = false;

  late final EduBoardCameraNotifier _cameraNotifier = EduBoardCameraNotifier();
  late final EduBoardWritingNotifier _writingNotifier = EduBoardWritingNotifier(vsync: this);
  // Shared per-step progress listenables fed by EduBoardPlayer during voice-gated
  // lectures and by _writingNotifier during standalone replay, so cards never
  // drift across dual clocks or detach on mode transitions.
  final Map<String, ValueNotifier<double>> _cardWriteProgress = {};
  final _visualFrames = ValueNotifier<List<EduBoardVisualFrame>>(const []);
  String? _playerWriteStepId;
  // The latest schedule can lag the visible ink after a chunk arrives or
  // a manual resume starts a fresh utterance. Keep its clock separate.
  EduBoardBeatTimeline? _audioBeatTimeline;
  EduBoardBeatTimeline? _beatTimeline;
  double? _beatProgress;
  late final EduBoardCueOverlayNotifier _cueOverlay = EduBoardCueOverlayNotifier(vsync: this)
    ..addListener(_onCueOverlayChanged);
  late final EduBoardAutoPlayNotifier _autoPlayNotifier = EduBoardAutoPlayNotifier(
    vsync: this,
    onStepComplete: _advanceAutoPlayStep,
  );
  final ValueNotifier<int> _cueCountNotifier = ValueNotifier<int>(0);

  late EduBoardDoc _doc = widget.doc;
  bool get _isPlayerPaused =>
      _player?.phase == EduPlayerPhase.paused || _player?.phase == EduPlayerPhase.stepPaused;
  // A paused walkthrough still owns the visible prefix when a late archive read completes.
  bool get _lectureControlsReveal =>
      widget.autoStartLecture ||
      _pendingAutoLectureStart ||
      _pendingSwitchPlayback == _ManualSwitchPlayback.autoPlay ||
      _isPlayerRunning ||
      _isPlayerPaused ||
      (_player?.hasCheckpoint ?? false);
  int get _openingCount =>
      _doc.steps.isEmpty ? 0 : (_doc.revealStepByStep || _lectureControlsReveal ? 1 : _doc.steps.length);
  late int _revealedCount = _authorizedPrefix(_openingCount);
  int _activeIndex = 0;
  EduBoardTool _tool = EduBoardTool.pan;
  EduBoardTool _lastPenTool = EduBoardTool.bluePen;
  EduInkWeight _inkWeight = EduInkWeight.medium;
  EduBoardSurface _surface = EduBoardSurface.whiteboard;
  bool _surfaceInitialized = false;
  String? _cueClearNotice;
  Timer? _cueClearNoticeTimer;
  EduBoardSurface? _lastNotifiedSurface;
  late final ThemeData _boardLightTheme = buildLightTheme();
  late final ThemeData _boardDarkTheme = buildDarkTheme();
  bool _showInk = true;
  EduStrokeShape _strokeShape = EduStrokeShape.freehand;
  bool _stylusOnly = false;
  GlobalKey _voiceDockKey = GlobalKey();
  bool _tabletHandwriteMode = false;
  bool _penCaseOnRight = false;
  bool _voiceCallActive = false;
  Set<String> _circledStepIds = const {};
  EduLassoRegionHit? _activeLassoRegion;
  List<EduBoardStep>? _followUpTargetSteps;
  String? _followUpRegionLabel;
  bool _awaitingFollowUpLecture = false;
  bool _submittingFollowUp = false;
  int? _continueAt;
  Set<String> _followUpBaselineStepIds = const {};
  List<Offset> _activeLassoPolygon = const [];
  EduLassoGesture? _activeLassoGesture;
  List<EduInkStroke> _circledInkStrokes = const [];
  double _activeLassoZoom = 1.0;
  final Map<String, EduPredictResponse> _unlockedPredictions = {};
  Set<String> get _unlockedPredictStepIds => _unlockedPredictions.keys.toSet();

  void _clearLassoSelection() {
    _circledStepIds = const {};
    _activeLassoRegion = null;
    _activeLassoPolygon = const [];
    _activeLassoGesture = null;
    _circledInkStrokes = const [];
    _activeLassoZoom = 1.0;
  }

  void _reconcileCircledInk() {
    if (_circledInkStrokes.isEmpty) return;
    final current = _showInk ? _ink.strokes.toSet() : const <EduInkStroke>{};
    final remaining = [
      for (final stroke in _circledInkStrokes)
        if (current.contains(stroke)) stroke,
    ];
    if (remaining.length == _circledInkStrokes.length) return;
    if (remaining.isEmpty && _circledStepIds.isEmpty) {
      _clearLassoSelection();
    } else {
      _circledInkStrokes = List.unmodifiable(remaining);
    }
  }

  Size _viewport = Size.zero;
  Size _fullViewport = Size.zero;
  EduBoardVisualFollow? _visualFollow;
  bool _detached = false;
  bool _overview = false;
  bool _autoPlayHeardSpeech = false;
  int? _lastFocusedIndex;

  // Voice-gated lecture timeline & LIFO interrupt checkpoint engine.
  EduBoardPlayer? _player;
  // The player advances before the ledger responds. Keep the transition
  // separately so resume can re-enter the gate without showing its target.
  (EduPlayerAdvanceEffect, int)? _pendingAdvance;
  bool get _awaitingLedger => _pendingAdvance != null;
  Ticker? _playerTicker;
  int _playerEpochMs = 0;

  // WordBoundary TimeRef synchronization state for standalone single-step read-aloud.
  String? _timeRefStepId;
  List<EduCueTiming> _timeRefTimings = const [];
  final Set<String> _timeRefFiredCueIds = {};

  late final ReadAloudController _readAloud;
  int? _ownedSpeechRun;

  EduBoardCamera get _camera => _cameraNotifier.value;

  String get _readPrefix => 'edu_board:${_doc.id}:';

  static int _nextAttempt = 0;
  int _speechAttempt = ++_nextAttempt;
  String? _prefetchId;

  bool _locked(EduBoardStep step) => step.predictionLocked(_unlockedPredictions.containsKey(step.id));

  EduStepNarrationSegment _segmentFor(EduBoardStep step) {
    if (_player?.currentStepId == step.id) return _player!.segment;
    // The voice controller publishes the ID synchronously. Match the exact
    // standalone run for captions and cue timing, then revert on stop/replay.
    if (_player == null &&
        step.activePrediction != null &&
        !_locked(step) &&
        ref.read(readAloudProvider).id == _predictionReadId(step, EduStepNarrationSegment.explanation)) {
      return EduStepNarrationSegment.explanation;
    }
    return step.initialSegment(committed: _unlockedPredictions.containsKey(step.id));
  }

  String _predictionReadId(EduBoardStep step, EduStepNarrationSegment segment) =>
      '${_readPrefix}predict:$_contentRevision:${segment.name}:$_speechAttempt:${step.id}';

  // Ordinary read IDs remain stable so a lecture can adopt a single-step read.
  String _readIdFor(EduBoardStep step, {EduStepNarrationSegment? segment}) => step.activePrediction == null
      ? '$_readPrefix${step.id}'
      : _predictionReadId(step, segment ?? _segmentFor(step));

  void _cancelPrefetch() {
    if (_prefetchId case final id?) _readAloud.cancelPrefetch(id);
    _prefetchId = null;
  }

  bool get _hasChapters => _doc.columns.length > 1;

  bool get _isInkOrLasso => _tool != EduBoardTool.pan;

  List<EduBoardBranchLink> get _effectiveBranchLinks {
    if (!identical(_doc, widget.doc)) return _doc.branchLinks;
    if (_doc.branchLinks.isEmpty) return widget.branchLinks;
    if (widget.branchLinks.isEmpty) return _doc.branchLinks;
    final merged = <EduBoardBranchLink>[];
    final seen = <String>{};
    for (final link in [..._doc.branchLinks, ...widget.branchLinks]) {
      if (seen.add('${link.fromStepId}=>${link.toColumnId}')) {
        merged.add(link);
      }
    }
    return merged;
  }

  bool _hasClosedBookFor(EduBoardStep step) =>
      step.closedBook != null ||
      (step.order == _doc.steps.length - 1 && _doc.ledgerKey != null && _doc.ledgerKey!.trim().isNotEmpty);

  void _onCueOverlayChanged() {
    final nextCount = _cueOverlay.length;
    if (_cueCountNotifier.value != nextCount) {
      _cueCountNotifier.value = nextCount;
    }
  }

  /// The floating top chrome (title row + chapter/cue strip) covers the canvas, so
  /// the focused column header must start below it, including the status-bar pad.
  double get _focusTopInset {
    final topPad = MediaQuery.paddingOf(context).top;
    if (_tabletHandwriteMode) {
      final w = _viewport.width > 0 ? _viewport.width : MediaQuery.sizeOf(context).width;
      return topPad + (w < 520 ? 104 : 54);
    }
    final activeStep = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    final hasSub = _hasChapters || _cueOverlay.isNotEmpty || _hasClosedBookFor(activeStep);
    return topPad + (hasSub ? 88 : 58);
  }

  double get _focusBottomInset => _tabletHandwriteMode ? 32.0 : 126.0 + MediaQuery.paddingOf(context).bottom;

  EduBoardLayout get _layout => EduBoardLayout.compute(
    _doc,
    measuredHeights: _measuredHeights,
    visibleStepCount: _revealedCount,
  );

  @override
  void initState() {
    super.initState();
    _writingNotifier.addListener(_mirrorStandaloneWriteProgress);
    _readAloud = ref.read(readAloudProvider.notifier);
    _restoration = _restoreState();
    _scheduleInitialPresentation();
  }

  void _notifySurfaceChangedPostFrame(EduBoardSurface surface) {
    if (_lastNotifiedSurface == surface) return;
    _lastNotifiedSurface = surface;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _surface == surface) widget.onSurfaceChanged?.call(surface);
    });
  }

  void _stopReadAloudDeferred() {
    _cancelPrefetch();
    final run = _ownedSpeechRun;
    if (run == null) return;
    Future<void>.microtask(() {
      try {
        _readAloud.stopWhere((_) => _readAloud.activeRun == run);
      } on StateError catch (_) {
        // ProviderContainer already disposed during app/test teardown.
      }
    });
  }

  // Synchronous builds (first frame, stream replacement, voice board switch)
  // can render only a prefix whose assisted steps have already been recorded.
  int _authorizedPrefix(int count) {
    if (widget.study == null) return count;
    for (final step in _doc.steps.take(count)) {
      if (step.kind.isAssistedReveal && !_reportedAssistIds.contains((step.order, step.id, step.kind))) {
        return step.order;
      }
    }
    return count;
  }

  void _resetVoiceDock() {
    _voiceDockKey = GlobalKey();
    _voiceCallActive = false;
  }

  void _adoptAuthorizedPrefix(int count) {
    _revealedCount = _authorizedPrefix(count);
    // The ledger waiting screen disposes the dock without a parent callback.
    // Reject late replies from that call even after a retry restores the board.
    if (_revealedCount == 0) _resetVoiceDock();
  }

  Future<bool> _recordAssist(EduBoardDoc doc, EduBoardStep step) async {
    try {
      if (doc.legacyId != null && _restoring) {
        final gen = _restoreGeneration;
        final revision = _contentRevision;
        await _restoration;
        if (!mounted || !_ownsRestore(gen) || revision != _contentRevision) return false;
      }
      return await widget.study!.reveal(_legacyStorageId == null ? doc : _archiveDoc, step);
    } on Object {
      return false;
    }
  }

  // A modal sheet can outlive the card, and the active chat can change
  // before an embedded board is rebuilt. Bind both owners at the tap.
  bool Function() _captureSheetOwner() {
    final doc = _doc;
    final generation = _restoreGeneration;
    final session = widget.study?.sessionId;
    final host = ref.read(activeHostProvider);
    final selected = ref.read(currentSessionProvider);
    final revision = ref.read(currentSessionProvider.notifier).selectionRevision;
    return () =>
        mounted &&
        generation == _restoreGeneration &&
        identical(doc, _doc) &&
        session == widget.study?.sessionId &&
        host == ref.read(activeHostProvider) &&
        selected == ref.read(currentSessionProvider) &&
        revision == ref.read(currentSessionProvider.notifier).selectionRevision;
  }

  void _openSource(EduBoardStep step, EduSourceSnippet snippet) {
    final doc = _doc;
    final current = _captureSheetOwner();

    unawaited(showEduSourceViewerSheet(
      context,
      snippet: snippet,
      isCurrent: current,
      onRevealMaskedAnswer: () async {
        if (!current()) return false;
        if (widget.study != null && !await _recordAssist(doc, step)) return false;
        if (!current()) return false;
        widget.onAssistReveal?.call(step);
        return true;
      },
      onSendToBoard: widget.onQuote == null
          ? null
          : (source) {
              if (current()) _sendSourceSnippetToBoard(source);
            },
    ));
  }

  /// Authorize the whole newly visible range, including steps skipped by a jump.
  /// Share in-flight writes across simultaneous restore, cue and user requests.
  Future<void> _revealThrough(
    int count, {
    VoidCallback? onReady,
    bool Function()? stillWanted,
    bool persist = true,
  }) async {
    final doc = _doc;
    final content = _contentRevision;
    final lecture = _lectureRevision;
    // Resolving a draft's storage alias starts another archive read, but
    // does not replace this owner's board or invalidate its approved prefix.
    bool current() =>
        mounted &&
        content == _contentRevision &&
        lecture == _lectureRevision &&
        (stillWanted?.call() ?? true);
    if (!current()) return;
    final target = count.clamp(0, doc.steps.length);
    for (final step in doc.steps.take(target)) {
      if (!step.kind.isAssistedReveal) continue;
      final key = (step.order, step.id, step.kind);
      if (_reportedAssistIds.contains(key)) continue;
      if (widget.study != null) {
        final write = _assistWrites.putIfAbsent(key, () => _recordAssist(_doc, step));
        final ok = await write;
        if (current() && _restoring && _doc.legacyId != null) await _restoration;
        if (!ok && identical(_assistWrites[key], write)) _assistWrites.remove(key);
        if (!mounted || !current()) return;
        if (!ok) {
          _stopAutoPlay();
          setState(() => _assistFailed = true);
          if (_revealedCount > 0) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('学习账本写入失败，本次未展开。请重试。')),
            );
          }
          return;
        }
      }
    }
    if (target > _revealedCount) {
      setState(() {
        _revealedCount = target;
        _assistFailed = false;
      });
      if (persist) unawaited(_persistRevealedCount(target));
    }
    // Only report visible steps. Keep successful writes for retry if a
    // later step in the same jump failed before the range could be shown.
    for (final step in doc.steps.take(target)) {
      if (!step.kind.isAssistedReveal) continue;
      final key = (step.order, step.id, step.kind);
      _assistWrites.remove(key);
      if (_reportedAssistIds.add(key)) widget.onAssistReveal?.call(step);
      if (!current()) return;
    }
    onReady?.call();
  }

  void _scheduleInitialPresentation({bool forceAutoStart = false}) {
    final doc = _doc;
    final startNow = (widget.autoStartLecture || forceAutoStart) && !_voiceCallActive && doc.steps.isNotEmpty;
    if (startNow) {
      _pendingAutoLectureStart = true;
      _writingNotifier.holdForVoice(doc.steps.first.id);
    } else if (_pendingAutoLectureStart) {
      _pendingAutoLectureStart = false;
      _writingNotifier.finishNow();
    }
    final generation = _restoreGeneration;
    final selection = _selectionRevision;
    bool stillCurrent() =>
        mounted && generation == _restoreGeneration && selection == _selectionRevision && identical(doc, _doc);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!stillCurrent()) return;
      void revealAndPresent() {
        if (!stillCurrent()) return;
        unawaited(
          _revealThrough(
            _openingCount,
            stillWanted: stillCurrent,
            onReady: () => _presentInitial(forceAutoStart: forceAutoStart),
          ),
        );
      }

      final paceCtrl = ref.read(eduBoardWritePaceProvider.notifier);
      final advanceCtrl = ref.read(eduBoardAdvanceModeProvider.notifier);
      if (paceCtrl.isLoaded && advanceCtrl.isLoaded) {
        revealAndPresent();
      } else {
        unawaited(
          Future.wait<void>([
            if (!paceCtrl.isLoaded) paceCtrl.ensureLoaded(),
            if (!advanceCtrl.isLoaded) advanceCtrl.ensureLoaded(),
          ]).then((_) => revealAndPresent()),
        );
      }
    });
  }

  void _presentInitial({bool forceAutoStart = false}) {
    if ((widget.autoStartLecture || forceAutoStart) && !_voiceCallActive && _doc.steps.isNotEmpty) {
      _startLectureWalkthrough(glideCamera: false);
    } else {
      if (_pendingAutoLectureStart) {
        _pendingAutoLectureStart = false;
        _writingNotifier.finishNow();
      }
      if (widget.initialCues.isNotEmpty) {
        var firstCueDelay = 0;
        if (_doc.steps.isNotEmpty) {
          final writeMs = _writingDurationMsFor(_doc.steps.first);
          _startWritingForStep(_doc.steps.first, durationMs: writeMs);
          firstCueDelay = (writeMs * 0.45).round();
        }
        _applyCues(widget.initialCues, initialDelayMs: firstCueDelay);
      } else if (_doc.steps.isNotEmpty) {
        _playStepChoreography(_doc.steps.first, glideCamera: false);
      }
    }
  }

  bool _sameCueList(List<EduBoardCue> a, List<EduBoardCue> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final ca = a[i];
      final cb = b[i];
      if (ca.id != cb.id ||
          ca.kind != cb.kind ||
          ca.stepId != cb.stepId ||
          ca.stepOrder != cb.stepOrder ||
          ca.target != cb.target ||
          ca.note != cb.note ||
          ca.color != cb.color ||
          ca.reveal != cb.reveal ||
          ca.until != cb.until ||
          ca.leadMs != cb.leadMs ||
          ca.word != cb.word ||
          ca.toStepId != cb.toStepId ||
          ca.toTarget != cb.toTarget) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant EduBoardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSurface != widget.initialSurface) {
      final next = widget.initialSurface ??
          resolveEduBoardSurface(ref.read(eduBoardActiveSurfaceProvider), Theme.of(context).brightness);
      if (next != _surface) {
        _surface = next;
        _notifySurfaceChangedPostFrame(next);
      }
    }
    final ownerChanged =
        oldWidget.archive != widget.archive ||
        (widget.archive == null && _restoreHost != _owner.read(activeHostProvider)) ||
        oldWidget.study?.sessionId != widget.study?.sessionId ||
        oldWidget.study?.container != widget.study?.container;
    if (ownerChanged) {
      // Unmount the previous call and invalidate its callbacks, even on a later return to the same session.
      _resetVoiceDock();
    }
    if (ownerChanged ||
        (!identical(oldWidget.doc, widget.doc) &&
            (_doc.id != widget.doc.id || _doc.effectiveLedgerKey != widget.doc.effectiveLedgerKey))) {
      final startFreshFollowUp =
          !ownerChanged && !_predictionOwnsLecture && _awaitingFollowUpLecture && widget.doc.steps.isNotEmpty;
      _awaitingFollowUpLecture = false;
      _followUpBaselineStepIds = const {};
      _submittingFollowUp = false;
      _followUpTargetSteps = null;
      _followUpRegionLabel = null;
      // A stream can receive its final board ID after its first complete step.
      // Only a completion from the same owner can supersede a longer archive.
      _switchDocument(widget.doc, liveUpdate: !ownerChanged && oldWidget.isStreaming && !widget.isStreaming);
      _scheduleInitialPresentation(forceAutoStart: startFreshFollowUp);
    } else if (!identical(oldWidget.doc, widget.doc) || (oldWidget.isStreaming && !widget.isStreaming)) {
      final receivedAlias = oldWidget.doc.legacyId == null && widget.doc.legacyId != null;
      // The committed message can arrive after an in-place voice correction.
      // Its newly available storage alias does not supersede that correction.
      if (receivedAlias && !identical(_doc, oldWidget.doc)) return;
      final lectureControlsReveal = _lectureControlsReveal;
      final hadPendingLecture = _pendingAutoLectureStart;
      if (hadPendingLecture && !identical(_doc, widget.doc)) _stopAutoPlay();
      final player = _player;
      if (player != null && !identical(_doc, widget.doc)) {
        // The chat may reparse a closed fence as more prose arrives.
        if (!player.followStream(widget.doc)) {
          _stopAutoPlay();
        }
      }
      final prevLen = _doc.steps.length;
      final replacing = widget.doc.steps.length < prevLen || !sameEduBoardStepPrefix(_doc, widget.doc);
      final previous = _doc;
      final firstNewFollowUpIdx = !replacing && _awaitingFollowUpLecture
          ? widget.doc.steps.indexWhere((step) => !_followUpBaselineStepIds.contains(step.id))
          : -1;
      final resumeAt = _continueAt;
      final startIdx = _predictionOwnsLecture
          ? null
          : firstNewFollowUpIdx >= 0
          ? firstNewFollowUpIdx
          : !replacing && resumeAt != null && resumeAt < widget.doc.steps.length
          ? resumeAt
          : null;
      if (replacing || !widget.isStreaming || startIdx != null) _continueAt = null;
      _doc = widget.doc;
      if (firstNewFollowUpIdx >= 0 || replacing) {
        _awaitingFollowUpLecture = false;
        _followUpBaselineStepIds = const {};
      }
      if (replacing) {
        _followUpTargetSteps = null;
        _followUpRegionLabel = null;
        _submittingFollowUp = false;
        // Riverpod may only be updated after this widget rebuild completes.
        _stopReadAloudDeferred();
        _resetTimeRefState();
        // A delayed focus on the previous answer can still resolve to the same step ID.
        _clearActiveCues(notify: false, immediate: true);
        _resetAssistAuthorization(previous: previous);
      }
      final doc = _doc;
      final resolveAlias = receivedAlias && !_ink.hasActive && !_ink.hasPendingTap &&
          !_ink.canUndo && !_ink.canRedo && _ink.strokes.isEmpty;
      final lecture = _lectureRevision;
      final streamUpdate = oldWidget.isStreaming || widget.isStreaming;
      final revealAllOnUpdate = !doc.revealStepByStep && !lectureControlsReveal;
      final target = startIdx != null
          ? startIdx + 1
          : revealAllOnUpdate
          ? doc.steps.length
          : replacing
          ? 1
          : _revealedCount.clamp(1, doc.steps.length);
      _adoptAuthorizedPrefix(target);
      _activeIndex = _activeIndex.clamp(0, math.max(0, _revealedCount - 1));
      // A complete replacement can arrive in one frame. Rebuilding the
      // embedded view for the same fence does not confer write authority.
      final newFence = widget.embedded && widget.rawBoardJson != null && oldWidget.rawBoardJson != widget.rawBoardJson;
      if (resolveAlias) {
        // Resolve the final key before an empty draft snapshot masks the archive.
        _restoration = _restoreState(liveUpdate: oldWidget.isStreaming, receivedAlias: true);
      } else {
        _saveDocument(liveUpdate: oldWidget.isStreaming || newFence);
      }
      if (startIdx == null && hadPendingLecture && widget.autoStartLecture && !_voiceCallActive && doc.steps.isNotEmpty) {
        _scheduleInitialPresentation();
        return;
      }
      final content = _contentRevision;
      // A call or another read can revoke speech while a manual selection
      // still owns focus. The append may reveal new cards in the meantime.
      final selection = _selectionRevision;
      final followAppend =
          streamUpdate &&
          revealAllOnUpdate &&
          doc.steps.length > prevLen &&
          _pendingManualSelection == null &&
          !_ownsSpeech;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (resolveAlias) await _restoration;
        if (!mounted || content != _contentRevision || lecture != _lectureRevision) return;
        unawaited(_revealThrough(target, onReady: () {
          if (startIdx != null) {
            if (selection == _selectionRevision) _startLectureWalkthrough(startIndex: startIdx);
            return;
          }
          if (followAppend && selection == _selectionRevision && doc.steps.length == _doc.steps.length) {
            final nextIdx = doc.steps.last.order;
            _startWritingForStep(doc.steps.last);
            if (!_detached && !_overview) {
              final prevIndex = _activeIndex;
              if (_activeIndex != nextIdx) {
                setState(() => _activeIndex = nextIdx);
              }
              _focusStep(nextIdx, fromIndex: prevIndex);
            }
          }
        }));
      });
    } else if (!oldWidget.autoStartLecture && widget.autoStartLecture && !_voiceCallActive && _doc.steps.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_voiceCallActive && !_predictionOwnsLecture) _startLectureWalkthrough(glideCamera: true);
      });
    } else if (widget.initialCues.isNotEmpty && !_sameCueList(oldWidget.initialCues, widget.initialCues)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyCues(widget.initialCues);
      });
    }
    if (oldWidget.followUpRunning && !widget.followUpRunning && _awaitingFollowUpLecture) {
      _awaitingFollowUpLecture = false;
      _followUpBaselineStepIds = const {};
    }
  }

  // Step IDs and kinds can survive a replacement even when the answer changes.
  void _resetAssistAuthorization({EduBoardDoc? previous}) {
    _contentRevision++;
    _cameraNotifier.stopGlide();
    _measuredAnchors.clear();
    _anchorVersion++;
    _ownedSpeechRun = null;
    _pendingManualSelection = null;
    _pendingSwitchPlayback = _ManualSwitchPlayback.none;
    // A revision can update one hint without changing the student's problem.
    // A new document or session never receives the previous page's work.
    if (previous == null) {
      _scratchpads.clear();
      _unlockedPredictions.clear();
    } else {
      final before = {for (final step in previous.steps) step.id: step};
      final after = {for (final step in _doc.steps) step.id: step};
      bool changed(String id) {
        final oldStep = before[id];
        final newStep = after[id];
        return oldStep == null || newStep == null || !sameEduBoardStepContent(oldStep, newStep);
      }

      _scratchpads.removeWhere((id, _) => changed(id));
      _unlockedPredictions.removeWhere((id, _) => changed(id));
    }
    _clearLassoSelection();
    _furthestReveal = 0;
    _reportedAssistIds.clear();
    _assistWrites.clear();
    _assistFailed = false;
  }

  void _switchDocument(EduBoardDoc doc, {bool liveUpdate = false}) {
    _stopAutoPlay();
    _resetTimeRefState();
    _writingNotifier.clear();
    _resetCardWriteProgress();
    _stopReadAloudDeferred();
    _clearActiveCues(notify: false, immediate: true);
    _measuredHeights.clear();
    _resetAssistAuthorization();
    _peekedVariantKeys.clear();
    _peekedBoardVariantKeys.clear();
    _missedChoiceKeys.clear();
    _curtainedGate = null;
    _clearLassoSelection();
    _lastFocusedIndex = null;
    _ink.loadJson('[]');
    _inkPlacement = null;
    _inkVersion++;
    _doc = doc;
    _adoptAuthorizedPrefix(_openingCount);
    _activeIndex = 0;
    _overview = false;
    _detached = false;
    if (_viewport.width > 0 && _viewport.height > 0) {
      final revision = _contentRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && revision == _contentRevision && _activeIndex == 0) _focusStep(0, instant: true);
      });
    }
    _restoration = _restoreState(liveUpdate: liveUpdate);
  }

  bool get _isTutorial => _doc.id.startsWith('edu-sample');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    if (!_surfaceInitialized || widget.initialSurface == null) {
      final next = widget.initialSurface ?? resolveEduBoardSurface(ref.read(eduBoardActiveSurfaceProvider), brightness);
      if (!_surfaceInitialized || next != _surface) {
        _surfaceInitialized = true;
        _surface = next;
        _notifySurfaceChangedPostFrame(next);
      }
    }
  }

  Future<void> _notifyArchiveSaved(EduBoardSnapshot saved) async {
    if (!mounted) return;
    try {
      bumpEduBoardArchive(ref);
    } catch (_) {}
    final subj = saved.subject?.trim();
    if (subj != null && subj.isNotEmpty) {
      try {
        final bookshelf = ref.read(eduBookshelfProvider.notifier);
        final book = await bookshelf.ensureSubject(subj);
        if (!mounted) return;
        await bookshelf.linkBoard(book.id, saved.shelfKey);
      } catch (_) {}
    }
  }

  EduBoardDoc get _archiveDoc {
    final links = _effectiveBranchLinks;
    if (_legacyStorageId == null && identical(links, _doc.branchLinks)) return _doc;
    return _doc.copyWith(id: _legacyStorageId, branchLinks: links);
  }

  void _saveDocument({bool liveUpdate = false}) {
    if (_isTutorial || (identical(_doc, widget.doc) && widget.isStreaming)) return;
    if (_restoring) {
      // If the stream closes before the disk read returns, the final write is still a live update.
      _liveUpdateWhileRestoring = liveUpdate;
      return;
    }
    final snapshot = EduBoardSnapshot.fromDoc(
      _archiveDoc,
      rawBoardJson: identical(_doc, widget.doc) ? widget.rawBoardJson : null,
      sessionId: widget.study?.sessionId,
      revealedCount: math.max(_revealedCount, _furthestReveal),
      surface: _surface,
    );
    unawaited(_writeDocument(snapshot, liveUpdate: liveUpdate || !identical(_doc, widget.doc)));
  }

  Future<bool> _preserveRetests(EduBoardRetestHistory history, int gen) async {
    final result = await _owner.read(studyLedgerWriterProvider).preserveRetestHistory(history);
    return result.ok && mounted && _ownsRestore(gen);
  }

  Future<void> _writeDocument(EduBoardSnapshot snapshot, {required bool liveUpdate}) async {
    try {
      final gen = _restoreGeneration;
      if (!mounted || !_ownsRestore(gen)) return;
      final doc = _doc;
      if (_retestSource?.protectsLegacyRetestsFrom(doc) ?? false) return;
      final history = _pendingRetests;
      if (history != null && (!await _preserveRetests(history, gen) || !identical(doc, _doc))) return;
      final saved = await _archive.saveDocument(snapshot, liveUpdate: liveUpdate);
      if (saved != null && mounted && _ownsRestore(gen)) {
        _retestSource = saved;
        await _notifyArchiveSaved(saved);
      }
    } catch (_) {
      // Ink and progress can still use the legacy store if the archive is unavailable.
    }
  }

  Future<void> _restoreState({bool liveUpdate = false, bool receivedAlias = false}) async {
    final gen = ++_restoreGeneration;
    final content = _contentRevision;
    _restoreHost = _owner.read(activeHostProvider);
    _archive = widget.archive ?? _owner.read(eduBoardArchiveProvider);
    _retestSource = null;
    _legacyRetestSources.clear();
    _revealChangedWhileRestoring = receivedAlias && _restoring && _revealChangedWhileRestoring;
    _ink.inputEnabled = false;
    _liveUpdateWhileRestoring = liveUpdate;
    _legacyStorageId = null;
    final pageDoc = _doc;
    final doc = _archiveDoc;
    final revealStepByStep = doc.revealStepByStep;
    final archive = _archive;
    final sessionId = widget.study?.sessionId;

    final data = await archive.loadDocumentState(doc, sessionId: sessionId);
    if (!mounted || !_ownsRestore(gen)) return;
    final previous = doc.legacyId;
    final docId = data.id;
    if (docId != doc.id) _legacyStorageId = docId;
    final legacyInk = data.ink;
    final legacyReveal = data.reveal;
    var archiveSnap = data.snapshot;
    try {
      if (sessionId != null) {
        // An old message-keyed fence can still be the only evidence for a
        // late retest. Sessionless snapshots never supply ink or progress.
        for (final id in {docId, ?previous}) {
          final legacy = await archive.loadSnapshot(id);
          if (!mounted || !_ownsRestore(gen)) return;
          if (legacy != null && legacy.sessionId == null && legacy.id == id) {
            _legacyRetestSources.add(legacy);
          }
        }
      }
      final hasLegacyData = (legacyInk != null && legacyInk.isNotEmpty && legacyInk != '[]') ||
          (legacyReveal != null && legacyReveal > 0);
      // Tutorial progress must never allocate an archive slot or evict a lesson.
      if (hasLegacyData && !_isTutorial) {
        final migrated = await archive.migrateLegacyInk(
          docId,
          legacyInkJson: legacyInk,
          legacyReveal: legacyReveal,
          title: doc.title,
          subject: doc.subject,
          ledgerKey: doc.ledgerKey,
          rawBoardJson: encodeEduBoard(doc.copyWith(id: docId)),
          stepCount: doc.steps.length,
          sessionId: sessionId,
          surface: _surface,
        );
        if (!mounted || !_ownsRestore(gen)) return;
        if (migrated != null && migrated.id == docId && migrated.sessionId == sessionId) {
          archiveSnap = migrated;
          unawaited(_notifyArchiveSaved(migrated));
          if (legacyInk != null && legacyInk == migrated.inkJson) {
            // A legacy merge may retain the existing archive instead of our fallback.
            unawaited(EduBoardStore.saveInk(docId, '[]', sessionId: sessionId, hostScope: archive.hostScope));
          }
        }
      }
    } catch (_) {
      // Headless tests without path_provider fall back gracefully to EduBoardStore.
    }

    // Ignore stale async disk loads if the embedded board switched documents mid-flight.
    if (!mounted || !_ownsRestore(gen) || _doc.id != doc.id) return;
    _retestSource = archiveSnap;
    final effectiveInk = (archiveSnap != null && archiveSnap.inkJson.trim().isNotEmpty && archiveSnap.inkJson.trim() != '[]')
        ? archiveSnap.inkJson
        : legacyInk;
    final effectiveReveal = (revealStepByStep && archiveSnap != null && archiveSnap.revealedCount > 0)
        ? archiveSnap.revealedCount
        : legacyReveal;

    int? restoreCount;
    if (effectiveInk != null && effectiveInk.isNotEmpty) {
      _ink.loadJson(effectiveInk);
      _inkPlacement = null;
      // Only seed off-screen heights. Mounted cards may already have been
      // measured with a collapsed scratchpad while the archive was loading.
      if (archiveSnap != null) {
        for (final entry in archiveSnap.inkCardHeights.entries) {
          _measuredHeights.putIfAbsent(entry.key, () => entry.value);
        }
      }
    }
    if (effectiveReveal != null && _doc.revealStepByStep && content == _contentRevision) {
      final limit = archiveSnap == null
          ? _doc.steps.length
          : sharedEduBoardStepCount(archiveSnap.parseBoardDoc(), _archiveDoc);
      if (limit != null && limit > 0) {
        final progress = effectiveReveal.clamp(1, limit);
        _furthestReveal = math.max(_furthestReveal, progress);
        if (!_revealChangedWhileRestoring) restoreCount = progress;
      }
    }
    setState(() => _ink.inputEnabled = true);
    final resolvedAlias = receivedAlias && identical(pageDoc, _doc);
    // Recovering an existing archive must not roll a voice revision back to
    // the original fence. A subsequent live change still has write authority.
    _saveDocument(liveUpdate: _liveUpdateWhileRestoring && !(resolvedAlias && archiveSnap != null));
    if (_revealChangedWhileRestoring) unawaited(_persistRevealedCount(_revealedCount));
    if (restoreCount != null && restoreCount > _revealedCount && !_lectureControlsReveal) {
      unawaited(_revealThrough(restoreCount, persist: false));
    }
  }

  Future<void> _persistInk() async {
    if (_restoring) return;
    final doc = _archiveDoc.copyWith(
      inkCardHeights: _ink.strokes.isEmpty ? const {} : Map.unmodifiable(_measuredHeights),
    );
    final source = identical(_doc, widget.doc) ? widget.rawBoardJson : null;
    final reveal = math.max(_revealedCount, _furthestReveal);
    final surface = _surface;
    final archive = _archive;
    final encoded = _ink.encodeJson();
    final strokeCount = _ink.strokes.length;
    final sessionId = widget.study?.sessionId;
    final tutorial = _isTutorial;
    try {
      var saved = await archive.updateInk(
        doc.id,
        encoded,
        strokeCount,
        sessionId: sessionId,
        inkCardHeights: doc.inkCardHeights,
      );
      // Older builds may already have a saved tutorial. Update it in place,
      // but keep new examples out of the archive's capacity limit.
      if (saved == null && tutorial) {
        await EduBoardStore.saveInk(doc.id, encoded, sessionId: sessionId, hostScope: archive.hostScope);
        return;
      }
      saved ??= await archive.saveSnapshot(
        EduBoardSnapshot.fromDoc(
          doc,
          rawBoardJson: source,
          sessionId: sessionId,
          inkJson: encoded,
          inkStrokeCount: strokeCount,
          revealedCount: reveal,
          surface: surface,
        ),
      );
      unawaited(EduBoardStore.saveInk(doc.id, '[]', sessionId: sessionId, hostScope: archive.hostScope));
      await _notifyArchiveSaved(saved);
    } catch (_) {
      await EduBoardStore.saveInk(doc.id, encoded, sessionId: sessionId, hostScope: archive.hostScope);
    }
  }

  Future<void> _persistRevealedCount(int count) async {
    _furthestReveal = math.max(_furthestReveal, count);
    if (_restoring) {
      _revealChangedWhileRestoring = true;
      return;
    }
    final doc = _archiveDoc;
    final docId = doc.id;
    final sessionId = widget.study?.sessionId;
    final archive = _archive;
    final content = _contentRevision;
    final generation = _restoreGeneration;
    try {
      final saved = await archive.updateRevealedCount(docId, _furthestReveal, sessionId: sessionId, source: doc);
      if (saved != null) {
        await _notifyArchiveSaved(saved);
        return;
      }
    } catch (_) {}
    // Replaying a lecture must not roll back progress in preferences either.
    if (content != _contentRevision || generation != _restoreGeneration) return;
    await EduBoardStore.saveRevealedCount(docId, _furthestReveal, sessionId: sessionId, hostScope: archive.hostScope);
  }

  @override
  void dispose() {
    _cueClearNoticeTimer?.cancel();
    _cueClearNoticeTimer = null;
    _playerTicker?.dispose();
    _playerTicker = null;
    _player?.dispose();
    _player = null;
    _cueOverlay.removeListener(_onCueOverlayChanged);
    _cueOverlay.dispose();
    _cueCountNotifier.dispose();
    _autoPlayNotifier.dispose();
    _writingNotifier.removeListener(_mirrorStandaloneWriteProgress);
    _writingNotifier.dispose();
    _visualFrames.dispose();
    for (final notifier in _cardWriteProgress.values) {
      notifier.dispose();
    }
    _cardWriteProgress.clear();
    _cameraNotifier.dispose();
    _stopReadAloudDeferred();
    super.dispose();
  }

  void _showNotice(String text, {Duration duration = EduBoardMotion.toastHold}) {
    if (!mounted) return;
    _cueClearNoticeTimer?.cancel();
    setState(() => _cueClearNotice = text);
    _cueClearNoticeTimer = Timer(duration, () {
      if (mounted) setState(() => _cueClearNotice = null);
    });
  }

  void _resetTimeRefState() {
    _timeRefStepId = null;
    _timeRefTimings = const [];
    _timeRefFiredCueIds.clear();
    _cueOverlay.cancelScheduled();
  }

  void _clearActiveCues({bool notify = true, bool showNotice = false, bool immediate = false}) {
    // A due cue can still be waiting on the ledger after its timer has fired.
    _cueRevision++;
    _timeRefTimings = const [];
    final hadCues = _cueOverlay.isNotEmpty;
    _cueOverlay.clear(notify: notify, immediate: immediate);
    if (_cueCountNotifier.value != 0) {
      _cueCountNotifier.value = 0;
    }
    if (showNotice && hadCues && mounted) {
      _showNotice('已清空老师批注', duration: const Duration(milliseconds: 1600));
    }
  }

  ValueNotifier<double> _cardProgressFor(String stepId) => _cardWriteProgress.putIfAbsent(
    stepId,
    () => ValueNotifier<double>(_currentWriteProgressFor(stepId)),
  );

  double _currentWriteProgressFor(String stepId) {
    final player = _player;
    if (player != null && !player.isDisposed) {
      return player.currentStepId == stepId ? _effectivePlayerWriteProgress(player) : 1.0;
    }
    return _writingNotifier.progressOf(stepId);
  }

  double _effectivePlayerWriteProgress(EduBoardPlayer player) {
    final raw = player.currentProgress;
    if (raw <= 0.0) {
      final waitingForVoice =
          player.phase == EduPlayerPhase.awaitingVoice ||
          player.phase == EduPlayerPhase.paused ||
          (player.phase == EduPlayerPhase.interrupted &&
              player.breakStack.isNotEmpty &&
              player.breakStack.last.previousPhase == EduPlayerPhase.awaitingVoice);
      if (waitingForVoice) return 0.0;
    }
    if (mounted && AppMotion.reduced(context)) return 1.0;
    if (player.currentStepId != _playerWriteStepId) return raw;
    final beat = _beatProgress;
    if (beat != null) return beat;
    final step = player.currentStep;
    // A slow first chunk can outlast the handwriting fallback timer. Do
    // not expose an anchored answer while this utterance is still loading.
    if (step != null &&
        step.blockPhrases.isNotEmpty &&
        player.currentWriteDurationMs > 0 &&
        ref.read(readAloudProvider).phaseOf(_readIdFor(step)) == ReadAloudPhase.loading) {
      return 0.0;
    }
    return raw;
  }

  bool _isStepWriting(String stepId) {
    final progress = _cardWriteProgress[stepId]?.value ?? _currentWriteProgressFor(stepId);
    return progress < (stepId == _playerWriteStepId && _beatTimeline != null ? 1.0 : 0.999);
  }

  void _clearBeats() {
    _audioBeatTimeline = null;
    _beatTimeline = null;
    _beatProgress = null;
  }

  void _mirrorStandaloneWriteProgress() {
    if (_player != null && !_player!.isDisposed) return;
    for (final entry in _cardWriteProgress.entries) {
      final next = _writingNotifier.progressOf(entry.key);
      if (entry.value.value != next) entry.value.value = next;
    }
  }

  void _syncPlayerWriteProgress() {
    final player = _player;
    if (player == null || player.isDisposed) return;
    final frames = player.visualFrames;
    if (!listEquals(_visualFrames.value, frames)) _visualFrames.value = frames;
    final activeId = player.currentStepId;
    final prevId = _playerWriteStepId;
    if (prevId != null && prevId != activeId) {
      _clearBeats();
      _cardWriteProgress[prevId]?.value = 1.0;
    }
    _playerWriteStepId = activeId;
    if (activeId == null) return;
    if (_revealedCount > 0 && activeId == _doc.steps[_activeIndex].id) {
      _activeFollow.beat(_beatTimeline, _beatProgress);
    }
    final next = _effectivePlayerWriteProgress(player);
    final existing = _cardWriteProgress[activeId];
    if (existing != null) {
      if (existing.value != next) existing.value = next;
    } else {
      _cardWriteProgress[activeId] = ValueNotifier<double>(next);
    }
  }

  void _resetCardWriteProgress() {
    _clearBeats();
    _playerWriteStepId = null;
    if (_cardWriteProgress.isEmpty) return;
    final stale = List<ValueNotifier<double>>.of(_cardWriteProgress.values);
    _cardWriteProgress.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final notifier in stale) {
        notifier.dispose();
      }
    });
  }

  /// Immediately completes an in-progress writing animation without disturbing
  /// scheduled laser/red-circle teacher cues (tap-to-skip for impatient students).
  void _finishWritingNow() {
    if (_pendingAutoLectureStart) return;
    final player = _player;
    if (player != null && !player.isDisposed) {
      // Timed handwriting can be done while the last spoken beats are still revealing.
      final revealingBeats = player.phase == EduPlayerPhase.speaking &&
          player.currentStepId == _playerWriteStepId &&
          _beatProgress != null;
      if (player.phase != EduPlayerPhase.writing && !revealingBeats) return;
      // Do not let another playback tick undo a deliberate tap-to-skip.
      _beatProgress = 1.0;
      final effects = player.finishWritingNow(nowMs: _playerNowMs());
      _syncPlayerWriteProgress();
      _autoPlayNotifier.setProgress(_playerBarProgress());
      if (effects.isNotEmpty) _handlePlayerEffects(effects);
      return;
    }
    _writingNotifier.finishNow();
  }

  EduBoardWritePace _currentWritePace() => ref.read(eduBoardWritePaceProvider);

  EduLectureAdvanceMode _currentAdvanceMode() => ref.read(eduBoardAdvanceModeProvider);

  /// Scales progressive writing duration proportionally to the step's visible text length
  /// using the active [EduBoardWritePace] preference.
  int _writingDurationMsFor(EduBoardStep step) =>
      EduBoardWritingNotifier.durationMsForStep(step, pace: _currentWritePace());

  /// Starts the finite content-proportional progressive writing animation for [step].
  void _startWritingForStep(EduBoardStep step, {int? durationMs}) {
    _writingNotifier.startWritingForStep(
      step,
      vsync: this,
      durationMs: durationMs,
      pace: _currentWritePace(),
      reducedMotion: AppMotion.reduced(context),
    );
  }

  /// Returns explicit cues on [step], or synthesizes a clean 2-cue sequence
  /// (laser sweep + hand-drawn red circle/underline) so AI-generated boards that
  /// omit `cues` still play a vivid teacher annotation walkthrough.
  List<EduBoardCue> _cuesForStep(EduBoardStep step) {
    if (_locked(step)) return const [];
    if (step.cues.isNotEmpty) return step.cues;
    final hasFormula = step.formula != null && step.formula!.trim().isNotEmpty;
    final target = hasFormula ? EduCueTarget.formula : EduCueTarget.card;
    return [
      EduBoardCue(
        id: 'auto_${step.id}_laser',
        kind: EduCueKind.laser,
        stepId: step.id,
        target: target,
        color: 'red',
      ),
      EduBoardCue(
        id: 'auto_${step.id}_${hasFormula ? 'circle' : 'underline'}',
        kind: hasFormula ? EduCueKind.circle : EduCueKind.underline,
        stepId: step.id,
        target: target,
        color: 'red',
      ),
    ];
  }

  /// Plays the full choreographed teacher sequence for [step]:
  /// content-proportional writing -> laser sweep (@ ~45% of write) -> red circle/underline/arrow (+450ms stagger).
  void _playStepChoreography(
    EduBoardStep step, {
    bool glideCamera = false,
    bool replayWriting = true,
    bool scheduleCues = true,
  }) {
    if (!mounted) return;
    final writeMs = _writingDurationMsFor(step);
    if (replayWriting) {
      _startWritingForStep(step, durationMs: writeMs);
    }
    if (!scheduleCues) return;
    _applyCues(
      _cuesForStep(step),
      glideCamera: glideCamera,
      initialDelayMs: replayWriting ? (writeMs * 0.45).round() : 0,
      staggerMs: 450,
    );
  }

  /// Applies live AI teacher dynamic annotations (focus, red circle, wavy underline,
  /// curved callout arrow, sweeping crimson laser, or clear).
  void _applyCues(
    List<EduBoardCue> cues, {
    bool glideCamera = true,
    int initialDelayMs = 0,
    int staggerMs = 420,
  }) {
    if (!mounted || cues.isEmpty) return;
    // Delay authorization as well as painting. A future hint is not viewed until the cue fires.
    final reduced = AppMotion.reduced(context);
    var stagger = 0;
    for (final cue in cues) {
      if (cue.kind == EduCueKind.clear) {
        _clearActiveCues(immediate: reduced);
        stagger = 0;
        continue;
      }
      if (cue.resolveStep(_doc) == null) continue;
      final delay = initialDelayMs + stagger * staggerMs;
      if (cue.kind != EduCueKind.focus && !(reduced && cue.kind == EduCueKind.laser)) stagger++;
      _cueOverlay.scheduleTimedCue(
        cue,
        delay,
        doc: _doc,
        currentDoc: () => _doc,
        onDue: () => _presentCue(cue, glideCamera: glideCamera),
      );
    }
  }

  void _presentCue(EduBoardCue cue, {required bool glideCamera}) {
    if (!mounted) return;
    if (cue.kind == EduCueKind.clear) {
      _clearActiveCues(immediate: AppMotion.reduced(context));
      return;
    }
    final source = cue.resolveStep(_doc);
    if (source != null && _locked(source)) return;
    if (cue.toStepId != null && _doc.steps.any((step) => step.id == cue.toStepId && _locked(step))) return;
    final target = cue.requiredVisibleCount(_doc);
    if (target == null) return;
    if (target > _revealedCount) {
      if ((_player?.predictionLocked ?? false) || !cue.reveal || _currentAdvanceMode().pausesAfterStep) return;
      final selection = _selectionRevision;
      final revision = _cueRevision;
      unawaited(_revealThrough(
        target,
        stillWanted: () =>
            selection == _selectionRevision &&
            revision == _cueRevision &&
            _currentAdvanceMode() != EduLectureAdvanceMode.stepByStep,
        onReady: () {
          _startWritingForStep(_doc.steps[target - 1]);
          _presentCue(cue, glideCamera: glideCamera);
        },
      ));
      return;
    }
    final result = _cueOverlay.applyCues([cue], doc: _doc, vsync: this, reducedMotion: AppMotion.reduced(context));
    final focusTarget = result.focusStepOrder;
    if (focusTarget == null || focusTarget >= _revealedCount) return;
    if (focusTarget != _activeIndex) {
      if (!glideCamera || !_canFollow) return;
      setState(() => _activeIndex = focusTarget);
      final revision = _contentRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && revision == _contentRevision && _activeIndex == focusTarget) _focusStep(focusTarget);
      });
    }
    // Playback owns step navigation, but its cues still point within the card.
    _activeFollow.cue(cue.target);
  }

  void _onLiveBoardUpdated(String rawReply) {
    final updated = extractLatestEduBoard([rawReply], fallbackId: _doc.id);
    if (updated == null || !mounted) return;
    if (_predictionOwnsLecture && updated.id == _doc.id && _player!.followStream(updated)) {
      setState(() => _doc = updated);
      _saveDocument(liveUpdate: true);
      return;
    }
    setState(() {
      if (updated.id != _doc.id || updated.effectiveLedgerKey != _doc.effectiveLedgerKey) {
        _switchDocument(updated, liveUpdate: true);
      } else {
        _stopAutoPlay(stopSpeech: true);
        _clearActiveCues(notify: false, immediate: true);
        final continuing = updated.steps.length >= _doc.steps.length && sameEduBoardStepPrefix(_doc, updated);
        final previous = _doc;
        _doc = updated;
        if (!continuing) _resetAssistAuthorization(previous: previous);
        final target = continuing && updated.revealStepByStep
            ? _revealedCount.clamp(1, updated.steps.length)
            : _openingCount;
        _adoptAuthorizedPrefix(target);
        _activeIndex = 0;
        _saveDocument(liveUpdate: true);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_doc, updated)) return;
      unawaited(_revealThrough(_openingCount, onReady: () {
        _focusStep(0);
        _playStepChoreography(updated.steps.first, glideCamera: false);
      }));
    });
  }

  void _animateTo(EduBoardCamera target, {bool instant = false, bool subCardPan = false}) {
    if (instant) {
      _cameraNotifier.jumpTo(target);
      return;
    }
    final dx = target.x - _camera.x;
    final dy = target.y - _camera.y;
    final dist = math.sqrt(dx * dx + dy * dy) + (target.zoom - _camera.zoom).abs() * 240.0;
    _cameraNotifier.glideTo(
      target,
      this,
      reducedMotion: EduBoardMotion.reduced(context),
      duration: EduBoardMotion.cameraDurationForDistance(dist, context: context),
      curve: EduBoardMotion.cameraGlideCurve,
      subCardPan: subCardPan,
    );
  }

  bool get _interactionInProgress =>
      _ink.hasActive ||
      (_doc.steps.isNotEmpty &&
          (_activeFollow.standaloneInhibited || (_player?.advancementInhibited ?? false)));
  bool get _canFollow => !_detached && !_overview && !_interactionInProgress;

  EduBoardVisualFollow get _activeFollow {
    final step = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    final scope = (docId: _doc.id, contentRevision: _contentRevision, stepId: step.id);
    if (_visualFollow?.scope != scope) _visualFollow = EduBoardVisualFollow(scope, _followMeasured);
    return _visualFollow!;
  }

  void _followMeasured(EduBoardVisualFollow source) {
    if (!mounted || _doc.steps.isEmpty || _revealedCount == 0 || !_canFollow || !identical(source, _activeFollow)) {
      return;
    }
    final placed = _layout.steps[source.scope.stepId];
    if (placed == null) return;
    // Scaffold already shortens the canvas for the keyboard. Use the full
    // pane here so that the keyboard is deducted exactly once.
    EduBoardCamera? correction(EduBoardCamera from) => source.resolve(
      current: from,
      viewport: _fullViewport,
      topInset: _focusTopInset,
      bottomInset: _focusBottomInset + MediaQuery.viewInsetsOf(context).bottom,
      origin: placed.rect.topLeft,
      predictionLocked: _locked(placed.step),
    );
    final destination = _cameraNotifier.destination;
    final target = correction(destination);
    if (target == null) return;
    // Only an active sub-card pan may be cancelled from the live pose when a
    // second cue targets an already-visible section. An explicit step-framing
    // glide (recenter or column switch) must preserve its destination framing.
    final redirect = _cameraNotifier.isSubCardGlide && destination.zoom == _camera.zoom;
    final subCardPan = !_cameraNotifier.isGliding || _cameraNotifier.isSubCardGlide;
    _animateTo(
      redirect ? correction(_camera) ?? _camera : target,
      instant: EduBoardMotion.reduced(context),
      subCardPan: subCardPan,
    );
  }

  void _reattach() {
    if (!_detached && !_overview) return;
    setState(() {
      _detached = false;
      _overview = false;
    });
  }

  void _returnToActiveStep() {
    if (_doc.steps.isEmpty || _revealedCount == 0 || _viewport.isEmpty || _interactionInProgress) return;
    _reattach();
    _focusStep(_activeIndex);
  }

  void _focusStep(int index, {bool instant = false, int? fromIndex}) {
    if (_doc.steps.isEmpty || _revealedCount == 0 || _viewport.isEmpty || !_canFollow || index != _activeIndex) return;
    final layout = _layout;
    final clamped = index.clamp(0, _revealedCount - 1);
    final step = _doc.steps[clamped];
    final placed = layout.steps[step.id];
    if (placed == null) return;
    final isTopOfColumn = placed.rect.top <= EduBoardMetrics.boardOriginY + EduBoardMetrics.columnHeaderHeight + 4;
    final targetRect = isTopOfColumn
        ? Rect.fromLTRB(
            placed.rect.left,
            placed.rect.top - EduBoardMetrics.columnHeaderHeight - 6,
            placed.rect.right,
            placed.rect.bottom,
          )
        : placed.rect;

    // When advancing into a new column while the prior column is still visible,
    // use EduBoardCamera.followRect so both columns stay comfortably framed
    // instead of jumping abruptly to blank canvas space.
    Rect? previousColumn;
    final prevIdx = fromIndex ?? _lastFocusedIndex;
    if (!instant && prevIdx != null && prevIdx != clamped && prevIdx >= 0 && prevIdx < _doc.steps.length) {
      final prevPlaced = layout.steps[_doc.steps[prevIdx].id];
      if (prevPlaced != null && prevPlaced.visualColumn != placed.visualColumn) {
        for (final col in layout.columns) {
          if (col.visualIndex == prevPlaced.visualColumn) {
            previousColumn = Rect.fromLTRB(col.left, EduBoardMetrics.boardOriginY, col.left + col.width, col.bottom);
            break;
          }
        }
      }
    }
    _lastFocusedIndex = clamped;

    _animateTo(
      EduBoardCamera.followRect(
        targetRect,
        _viewport,
        current: _camera,
        previousColumn: previousColumn,
        topInset: _focusTopInset,
        bottomInset: _focusBottomInset,
        gap: layout.columnGap,
      ),
      instant: instant,
    );
    _activeFollow.request();
  }

  void _toggleOverview() {
    Feel.tick();
    _stopAutoPlay(stopSpeech: _autoPlayNotifier.active || _isPlayerRunning);
    if (_overview) {
      _returnToActiveStep();
      return;
    }
    if (_viewport.width <= 0 || _viewport.height <= 0) return;
    var bounds = _layout.bounds;
    if (_showInk) {
      if (_ink.bounds() case final inkBounds?) {
        bounds = bounds.expandToInclude(inkBounds);
      }
    }
    setState(() {
      _overview = true;
      _detached = true;
      if (!_tabletHandwriteMode) _tool = EduBoardTool.pan;
    });
    _animateTo(
      EduBoardCamera.fitBounds(
        bounds,
        _viewport,
        topInset: 58,
        bottomInset: _tabletHandwriteMode ? 36 : 118,
        pad: 18,
      ),
    );
  }

  void _zoomBy(double factor) {
    if (_viewport.width <= 0 || _viewport.height <= 0) return;
    Feel.tick();
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    setState(() {
      _detached = true;
      _overview = false;
    });
    _animateTo(_camera.zoomAround(center, factor));
  }

  void _resetZoom() {
    if (_viewport.width <= 0 || _viewport.height <= 0) return;
    final base = EduBoardCamera.baseZoomFor(_viewport);
    _zoomBy(base / _camera.zoom);
  }

  void _cycleSurface() {
    Feel.tick();
    final next = _surface.next();
    _lastNotifiedSurface = next;
    setState(() => _surface = next);
    ref.read(eduBoardActiveSurfaceProvider.notifier).select(next);
    widget.onSurfaceChanged?.call(next);
  }

  void _toggleTabletHandwriteMode() {
    Feel.tick();
    final next = !_tabletHandwriteMode;
    setState(() {
      _tabletHandwriteMode = next;
      if (next) {
        _stylusOnly = true;
        _tool = _lastPenTool;
        _showInk = true;
      } else {
        _tool = EduBoardTool.pan;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_overview && !_detached) _focusStep(_activeIndex);
    });
  }

  void _selectTool(EduBoardTool next) {
    setState(() {
      _tool = next;
      if (next == EduBoardTool.bluePen || next == EduBoardTool.redPen || next == EduBoardTool.highlighter) {
        _lastPenTool = next;
      }
      if (next == EduBoardTool.lasso) {
        _clearLassoSelection();
      }
      if (next != EduBoardTool.pan && next != EduBoardTool.lasso && next != EduBoardTool.laser && !_showInk) {
        _showInk = true;
      }
    });
  }

  void _handleEditShortcut(EduBoardEditShortcut shortcut) {
    switch (shortcut) {
      case EduBoardEditShortcut.undo:
        if (_ink.undo()) {
          Feel.tick();
          setState(() {
            _inkVersion++;
            _reconcileCircledInk();
          });
          unawaited(_persistInk());
          _showNotice('已撤销');
        }
      case EduBoardEditShortcut.redo:
        if (_ink.redo()) {
          Feel.tick();
          setState(() {
            _inkVersion++;
            _reconcileCircledInk();
          });
          unawaited(_persistInk());
          _showNotice('已重做');
        }
      case EduBoardEditShortcut.toggleEraser:
        Feel.tap();
        if (_tool == EduBoardTool.eraser) {
          _selectTool(_lastPenTool);
          final penName = switch (_lastPenTool) {
            EduBoardTool.redPen => _surface == EduBoardSurface.chalkboard ? '红粉笔' : '红笔',
            EduBoardTool.highlighter => '荧光笔',
            _ => _surface == EduBoardSurface.chalkboard ? '蓝粉笔' : '蓝笔',
          };
          _showNotice('已切回$penName');
        } else {
          _selectTool(EduBoardTool.eraser);
          _showNotice('已切至橡皮擦');
        }
    }
  }

  bool get _ownsSpeech => _ownedSpeechRun != null && _ownedSpeechRun == _readAloud.activeRun;

  void _stopBoardSpeech() {
    if (_ownsSpeech) _readAloud.stop();
  }

  void _switchStepManually(int index, {bool replayWriting = true}) {
    if (_doc.steps.isEmpty) return;
    // A second tap can supersede a switch whose ledger write is still pending.
    final mode = _autoPlayNotifier.active || _isPlayerRunning
        ? _ManualSwitchPlayback.autoPlay
        : _ownsSpeech
        ? _ManualSwitchPlayback.speak
        : _pendingSwitchPlayback;
    _stopAutoPlay(stopSpeech: true);
    _resetTimeRefState();

    final audioBusy = _voiceCallActive || ref.read(readAloudProvider).phase != ReadAloudPhase.idle;
    _selectStep(
      index,
      manualPlayback: audioBusy ? _ManualSwitchPlayback.none : mode,
      silentIfUnconfigured: true,
      replayWriting: replayWriting,
    );
  }

  void _selectStep(
    int index, {
    bool speak = false,
    bool silentIfUnconfigured = false,
    bool replayWriting = true,
    _ManualSwitchPlayback? manualPlayback,
    VoidCallback? onSelected,
  }) {
    final prevIndex = _activeIndex;
    final target = index.clamp(0, _doc.steps.length - 1);
    final selection = ++_selectionRevision;
    // Null denotes an automatic transition. A silent manual tap still selects a card.
    _pendingManualSelection = manualPlayback == null ? null : selection;
    _pendingSwitchPlayback = manualPlayback ?? _ManualSwitchPlayback.none;
    final step = _doc.steps[target];
    unawaited(_revealThrough(target + 1, stillWanted: () => selection == _selectionRevision, onReady: () {
      // Only reattach after reveal authorization succeeds so a failed ledger
      // write leaves the learner's detached view and return action intact.
      if (manualPlayback != null) _reattach();
      // New audio revokes playback, not the selection. An unchanged streaming
      // prefix keeps both across reparses and storage alias changes.
      final playback = _pendingSwitchPlayback;
      _pendingSwitchPlayback = _ManualSwitchPlayback.none;
      if (playback == _ManualSwitchPlayback.autoPlay) {
        _startLectureWalkthrough(startIndex: target, fromIndex: prevIndex);
        return;
      }
      setState(() {
        _activeIndex = target;
        _clearLassoSelection();
      });
      _resetTimeRefState();
      if (!replayWriting) _finishWritingNow();
      final readStep = speak || playback == _ManualSwitchPlayback.speak;
      final voiceOwnsCues = readStep && silentIfUnconfigured;
      _playStepChoreography(step, replayWriting: replayWriting, scheduleCues: !voiceOwnsCues);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // The shared ledger write can finish before the append rebuilds in this frame.
        if (_pendingManualSelection == selection) _pendingManualSelection = null;
        if (mounted && _activeIndex == target && !_overview) _focusStep(target, fromIndex: prevIndex);
      });
      if (readStep) {
        final revision = _cueRevision;
        _speakStep(
          step,
          forceStart: true,
          silentIfUnconfigured: silentIfUnconfigured,
          onUnavailable: () {
            // Loading never became playback. Restore only this selection's
            // silent marks, without restarting the handwriting or a stopped read.
            if (!mounted || selection != _selectionRevision || revision != _cueRevision) return;
            if (_activeIndex != target || _doc.steps.elementAtOrNull(target)?.id != step.id) return;
            _applyCues(
              _cuesForStep(step),
              glideCamera: false,
              initialDelayMs: replayWriting ? (_writingDurationMsFor(step) * 0.45).round() : 0,
              staggerMs: 450,
            );
          },
        );
      }
      onSelected?.call();
    }));
  }

  void _replayCurrentStep() {
    if (_doc.steps.isEmpty) return;
    Feel.tick();
    _stopAutoPlay(stopSpeech: true);
    _resetTimeRefState();
    final step = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    setState(() {
      _overview = false;
      _detached = false;
    });
    _playStepChoreography(step, glideCamera: false, replayWriting: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_overview) _focusStep(_activeIndex);
    });
  }

  void _jumpToColumn(int columnIndex) {
    Feel.tick();
    final col = _doc.columns[columnIndex.clamp(0, _doc.columns.length - 1)];
    if (col.steps.isEmpty) return;
    _switchStepManually(col.steps.first.order);
  }

  void _revealAll() {
    Feel.tick();
    _stopAutoPlay(stopSpeech: _autoPlayNotifier.active || _isPlayerRunning);
    unawaited(_revealThrough(_doc.steps.length));
  }

  int _playerNowMs() => math.max(0, clock.now().millisecondsSinceEpoch - _playerEpochMs);

  bool get _isPlayerRunning => (_player?.isActive ?? false) || _player?.phase == EduPlayerPhase.awaitingInteraction;

  bool get _predictionOwnsLecture => _player != null && _player!.segment != EduStepNarrationSegment.full;

  bool _pendingAutoLectureStart = false;

  void _stopPlayer() {
    final hadPendingLecture = _pendingAutoLectureStart;
    final prevPlayerStep = _playerWriteStepId;
    _pendingAutoLectureStart = false;
    _pendingAdvance = null;
    _clearBeats();
    _playerWriteStepId = null;
    _playerTicker?.stop();
    // Discarding a paused checkpoint, manual pause, or pre-player lecture hold
    // (awaiting preference hydration or initial study-ledger authorization)
    // also discards the only way to finish the held/partial card.
    if (hadPendingLecture ||
        _player?.phase == EduPlayerPhase.awaitingVoice ||
        _player?.phase == EduPlayerPhase.interrupted ||
        _player?.phase == EduPlayerPhase.paused) {
      _writingNotifier.finishNow();
    }
    _player?.dispose();
    _player = null;
    if (prevPlayerStep != null) {
      _cardWriteProgress[prevPlayerStep]?.value = 1.0;
    }
    _mirrorStandaloneWriteProgress();
  }

  void _stopAutoPlay({bool stopSpeech = false}) {
    _continueAt = null;
    _selectionRevision++;
    _pendingManualSelection = null;
    _pendingSwitchPlayback = _ManualSwitchPlayback.none;
    _autoPlayHeardSpeech = false;
    _stopPlayer();
    _autoPlayNotifier.stop();
    if (stopSpeech) {
      _cancelPrefetch();
      _stopBoardSpeech();
    }
  }

  double _playerBarProgress() {
    final p = _player;
    if (p == null) return 0.0;
    return switch (p.phase) {
      EduPlayerPhase.idle => 0.0,
      EduPlayerPhase.awaitingVoice => 0.08,
      EduPlayerPhase.writing => (0.10 + p.currentProgress * 0.72).clamp(0.10, 0.85),
      EduPlayerPhase.speaking => 0.90,
      EduPlayerPhase.awaitingInteraction => 1.0,
      EduPlayerPhase.interrupted => (0.10 + p.currentProgress * 0.72).clamp(0.10, 0.90),
      EduPlayerPhase.paused => (0.10 + p.currentProgress * 0.72).clamp(0.10, 0.90),
      EduPlayerPhase.stepPaused => 1.0,
      EduPlayerPhase.done => 1.0,
    };
  }

  void _ensurePlayerTickerRunning() {
    _playerTicker ??= createTicker((_) => _drivePlayerTick());
    if (!_playerTicker!.isActive) {
      _playerTicker!.start();
    }
  }

  void _holdStandaloneEdit(String stepId) {
    if (_doc.steps.isEmpty) return;
    final follow = _activeFollow;
    if (stepId != follow.scope.stepId || follow.standaloneHeld) return;
    final step = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    if (_locked(step) || ref.read(readAloudProvider).phaseOf(_readIdFor(step)) == ReadAloudPhase.idle) return;
    _cameraNotifier.stopGlide();
    setState(() => follow.standaloneHeld = true);
  }

  void _onInteractionContact(EduBoardInteractionContact contact, EduBoardContactPhase phase) {
    if (_doc.steps.isEmpty) return;
    final edited = _activeFollow.recordContact(contact, phase);
    if (phase == EduBoardContactPhase.down && _activeFollow.hasActiveContact) {
      _cameraNotifier.stopGlide();
    }
    final player = _player;
    if (player == null) {
      if (edited) _holdStandaloneEdit(contact.stepId);
      return;
    }
    final held = player.interactionHeld;
    player.onInteractionContact(contact, phase);
    if (phase == EduBoardContactPhase.cancel) {
      // Zone disposal can cancel a contact while Flutter is finalizing the tree.
      scheduleMicrotask(() {
        if (mounted && identical(_player, player)) _syncPlayerWriteProgress();
      });
      return;
    }
    _syncPlayerWriteProgress();
    if (held != player.interactionHeld) setState(() {});
  }

  void _continueFromInteractionHold() {
    final player = _player;
    if (player == null) {
      if (_doc.steps.isNotEmpty) setState(() => _activeFollow.standaloneHeld = false);
      return;
    }
    _handlePlayerEffects(player.continueFromInteractionHold(nowMs: _playerNowMs()));
    _syncPlayerWriteProgress();
    setState(() {});
  }

  void _drivePlayerTick() {
    final player = _player;
    if (!mounted || player == null || !player.isActive) {
      _playerTicker?.stop();
      return;
    }
    final effects = player.tick(_playerNowMs());
    _syncPlayerWriteProgress();
    _autoPlayNotifier.setProgress(_playerBarProgress());
    if (effects.isNotEmpty) {
      _handlePlayerEffects(effects);
    }
  }

  void _changePrediction(EduBoardStep step, EduPredictResponse response, bool unlocked) {
    final previous = _unlockedPredictions[step.id];
    if (unlocked ? !response.revealed || previous != null : !identical(previous, response)) return;

    final player = _player;
    final active = player?.currentStepId == step.id;
    final reading = _ownsSpeech && ref.read(readAloudProvider).id == _readIdFor(step);
    setState(() {
      if (unlocked) {
        _unlockedPredictions[step.id] = response;
      } else {
        _unlockedPredictions.remove(step.id);
      }
    });
    _cancelPrefetch();
    final effects = unlocked
        ? player?.onPredictionCommitted(step.id, nowMs: _playerNowMs())
        : player?.onPredictionReset(step.id, nowMs: _playerNowMs());
    if (active || reading) {
      // Invalidate before stop() synchronously publishes idle. The previous
      // attempt cannot finish or interrupt the new segment on this same card.
      _speechAttempt = ++_nextAttempt;
      _autoPlayHeardSpeech = false;
      _clearBeats();
      _resetTimeRefState();
      if (reading) _stopBoardSpeech();
    }
    if (!unlocked) _clearActiveCues(immediate: true);
    if (effects != null) _handlePlayerEffects(effects);
    if (unlocked && reading && player == null) {
      // The first standalone answer uses the same fallback as a lecture.
      // A subsequent manual replay still reads the full card.
      _speakStep(
        step,
        forceStart: true,
        silentIfUnconfigured: true,
        segment: EduStepNarrationSegment.explanation,
      );
    }
  }

  void _cancelExpiredLectureLoad() {
    // The voice deadline can expire before the first audio frame. A different
    // board may already be loading the very same step ID in the shared provider.
    final read = ref.read(readAloudProvider);
    if (read.phase == ReadAloudPhase.loading && _ownsSpeech) {
      _stopBoardSpeech();
    }
  }

  void _handlePlayerEffects(List<EduBoardPlayerEffect> effects) {
    if (!mounted || effects.isEmpty) return;
    for (final effect in effects) {
      switch (effect) {
        case EduPlayerAwaitInteractionEffect():
          _clearBeats();
          _playerTicker?.stop();
          _autoPlayHeardSpeech = false;
          _autoPlayNotifier.stop();
          // A toolbar restart can wrap a playing last card to a silent prompt.
          _cancelPrefetch();
          _stopBoardSpeech();
          _syncPlayerWriteProgress();
          setState(() {});
        case EduPlayerStartExplanationEffect(:final stepId):
          final player = _player;
          if (player != null && player.currentStepId == stepId) _startPlayerSpeech(player, player.currentStep!);
        case EduPlayerStartWritingEffect():
          _syncPlayerWriteProgress();
        case EduPlayerCueEffect(:final cue):
          // The player already accounts for buffering and every paused span.
          _presentCue(cue, glideCamera: false);
        case EduPlayerAdvanceEffect(:final toIndex):
          _cancelExpiredLectureLoad();
          if (toIndex < 0 || toIndex >= _doc.steps.length) {
            _stopAutoPlay();
            continue;
          }
          final otherAudio = ref.read(readAloudProvider).phase != ReadAloudPhase.idle;
          final prevIndex = _activeIndex;
          final nextStep = _doc.steps[toIndex];
          final stopAfterNext = nextStep.activePrediction == null &&
              (nextStep.kind == EduStepKind.problem || nextStep.kind == EduStepKind.check);
          if (stopAfterNext) {
            _stopAutoPlay();
            _selectStep(toIndex, speak: !otherAudio, silentIfUnconfigured: true);
          } else {
            final player = _player;
            if (player == null) continue;
            // Freeze the voice timeout until the new card is authorized.
            final pausedAt = _playerNowMs();
            _pendingAdvance = (effect, pausedAt);
            if (otherAudio) {
              _interruptLectureForQuestion();
              continue;
            }
            _playerTicker?.stop();
            unawaited(_revealThrough(toIndex + 1, stillWanted: () => identical(_player, player), onReady: () {
              _pendingAdvance = null;
              _playerEpochMs += _playerNowMs() - pausedAt;
              _syncPlayerWriteProgress();
              setState(() {
                _activeIndex = toIndex;
                _clearLassoSelection();
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && identical(_player, player) && _activeIndex == toIndex && !_overview) {
                  _focusStep(toIndex, fromIndex: prevIndex);
                }
              });
              _startPlayerSpeech(player, nextStep);
            }));
          }
        case EduPlayerResumeEffect(:final stepId, :final stepIndex):
          // An interruption stops speech. On the final pop the player resumes
          // the remaining silent handwriting, without a stale audio clock.
          if (!(_player?.hasCheckpoint ?? false)) _clearBeats();
          final prevIndex = _activeIndex;
          final clampedIndex = stepIndex.clamp(0, math.max(0, _doc.steps.length - 1)).toInt();
          setState(() {
            _activeIndex = clampedIndex;
            _clearLassoSelection();
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_overview) _focusStep(clampedIndex, fromIndex: prevIndex);
          });
          _syncPlayerWriteProgress();
          if (_player != null && _player!.isActive) {
            _autoPlayNotifier.startStep(stepId, vsync: this, startProgress: false);
            _autoPlayNotifier.setProgress(_playerBarProgress());
            _ensurePlayerTickerRunning();
          }
        case EduPlayerStepPausedEffect():
          _cancelExpiredLectureLoad();
          // The last tick may have hidden finished ink behind a pending
          // voice load. There is no next tick while waiting for the student.
          _beatProgress = 1.0;
          _syncPlayerWriteProgress();
          _lectureRevision++;
          _playerTicker?.stop();
          _cueOverlay.cancelScheduled();
          _autoPlayHeardSpeech = false;
          _autoPlayNotifier.stop();
          if (mounted) setState(() {});
        case EduPlayerCompleteEffect():
          _cancelExpiredLectureLoad();
          _stopAutoPlay();
          if (widget.isStreaming && _activeIndex == _doc.steps.length - 1) {
            _continueAt = _doc.steps.length;
          }
      }
    }
  }

  /// Pushes the active lecture playback point onto [EduBoardPlayer.breakStack]
  /// (LIFO) so a student question or lasso interruption freezes the timeline
  /// without losing progress or repeating cues on resume.
  void _interruptLectureForQuestion() {
    final player = _player;
    if (player == null || player.isDisposed || player.phase == EduPlayerPhase.idle || player.phase == EduPlayerPhase.done) {
      // Before pace or ledger approval there is no checkpoint. Invalidate the pending start instead.
      if (_pendingAutoLectureStart || _autoPlayNotifier.active) _stopAutoPlay(stopSpeech: true);
      return;
    }
    // An explicit nested interrupt still needs a checkpoint while paused.
    // Do not let a late cue or hint approval reveal cards while paused.
    _lectureRevision++;
    player.onInterrupt(nowMs: _pendingAdvance?.$2 ?? _playerNowMs());
    _playerTicker?.stop();
    _syncPlayerWriteProgress();
    _writingNotifier.pauseWriting();
    _autoPlayHeardSpeech = false;
    _autoPlayNotifier.stop();
    // While authorizing an advance, the previous utterance has already retired.
    // Any current read belongs to someone else, even if its step ID matches.
    if (!_awaitingLedger) _stopBoardSpeech();
    if (mounted) setState(() {});
  }

  /// Pops the latest LIFO checkpoint from [EduBoardPlayer] and resumes cleanly.
  void _resumeLectureFromCheckpoint() {
    final player = _player;
    if (player == null || player.isDisposed || !player.hasCheckpoint) return;
    Feel.tick();
    final advance = _pendingAdvance;
    if (advance != null) _playerEpochMs += _playerNowMs() - advance.$2;
    final effects = player.onInterruptAnswered(nowMs: _playerNowMs(), voiceStopped: true);
    if (advance != null) {
      if (!player.hasCheckpoint) {
        // The checkpoint points at an as-yet invisible step. Retry the same
        // transition using its shared write, never the ungated resume effect.
        _autoPlayNotifier.startStep(_doc.steps[_activeIndex].id, vsync: this, startProgress: false);
        _handlePlayerEffects([advance.$1]);
      }
    } else {
      _handlePlayerEffects(effects);
    }
    if (mounted) setState(() {});
  }

  static const _boardPrefetchMaxChunks = 2;

  String _spokenTextForStep(EduBoardStep step) => step.speechFor(_segmentFor(step));

  bool get _hasPlaybackIntent {
    final read = ref.read(readAloudProvider);
    final readingThisBoard =
        _ownsSpeech && read.phase != ReadAloudPhase.idle;
    return _pendingAutoLectureStart || _isPlayerRunning || _autoPlayNotifier.active || readingThisBoard;
  }

  void _prefetchNextStepFor(int stepIndex, {bool hasIntent = false}) {
    if (!hasIntent && !_hasPlaybackIntent) return;
    final nextIndex = stepIndex + 1;
    if (nextIndex >= _doc.steps.length || _locked(_doc.steps[stepIndex])) return;
    if (_authorizedPrefix(nextIndex + 1) <= nextIndex) return;
    final nextStep = _doc.steps[nextIndex];
    final spoken = _spokenTextForStep(nextStep);
    if (spoken.isEmpty) return;
    final id = 'prefetch:$_speechAttempt:$_contentRevision:${_readIdFor(nextStep)}';
    if (_prefetchId != id) _cancelPrefetch();
    _prefetchId = id;
    unawaited(
      _readAloud.prefetch(
        id,
        spoken,
        maxChunks: _boardPrefetchMaxChunks,
      ),
    );
  }

  void _syncPlayerReadAloudState(
    EduBoardPlayer player,
    EduBoardStep step,
    ReadAloudState? prev,
    ReadAloudState next, {
    required bool justStartedPlaying,
  }) {
    final nowMs = _playerNowMs();
    final boundariesChanged =
        justStartedPlaying ||
        prev == null ||
        !identical(next.playbackBoundaries, prev.playbackBoundaries) ||
        next.boundariesComplete != prev.boundariesComplete;

    // A writing duration calibrated to 88% of speech can finish long before
    // the last word. Beat windows use the media clock and its matching word
    // offsets, never the handwriting estimate or offsets including buffering.
    if (player.currentWriteDurationMs > 0 && _beatProgress != 1.0) {
      if (boundariesChanged || prev.audioDurationMs != next.audioDurationMs) {
        final duration = next.audioDurationMs;
        final prefix = !next.boundariesComplete && step.blockPhrases.isNotEmpty;
        _audioBeatTimeline = null;
        if ((prefix || (next.boundariesComplete && duration != null)) && next.playbackBoundaries.isNotEmpty) {
          final timeline = resolveStepBeatTimeline(
            step,
            boundaries: next.playbackBoundaries,
            totalAudioMs: duration,
            followCardOrder: true,
            includeEmbeddedUi: step.uiJson != null && _canRenderUi(step.uiJson!),
            boundariesComplete: next.boundariesComplete,
          );
          if (timeline.hasMatchedBeats) _audioBeatTimeline = timeline;
        }
        if (_beatTimeline == null) _beatProgress = prefix ? 0.0 : null;
      }
      if (_audioBeatTimeline case final timeline?) {
        // Exhausting a known prefix is not utterance completion. In particular
        // progress == 1 releases every slot, including pending anchors.
        final ceiling = next.boundariesComplete ? 1.0 : 1.0 - 1e-9;
        final ratio = (next.elapsedMs / timeline.totalAudioMs).clamp(0.0, ceiling);
        // Compare in card coordinates, not fractions of different recordings.
        // Keep the displayed timeline until the new speech catches up.
        final visible = _beatTimeline;
        // The first complete chunk can discover a heuristic anchor after
        // the ordinary writing clock has already revealed the same text.
        final previous = _beatProgress ?? _cardWriteProgress[step.id]?.value ?? 0.0;
        if (identical(visible, timeline)
            ? ratio >= previous
            : resolveBeatRevealProgress(ratio, timeline) >= resolveBeatRevealProgress(previous, visible)) {
          _beatTimeline = timeline;
          _beatProgress = ratio;
        }
      }
    }

    // Install the latest chunk's schedule before advancing the clock. A late
    // boundary or fallback must never fire a cue from the previous schedule.
    if (boundariesChanged &&
        (next.playbackBoundaries.isNotEmpty || next.boundariesComplete || (prev?.playbackBoundaries.isNotEmpty ?? false))) {
      _handlePlayerEffects(
        player.onWordBoundaries(
          step.id,
          next.playbackBoundaries,
          elapsedMs: next.elapsedMs,
          nowMs: nowMs,
          boundariesComplete: next.boundariesComplete,
          audioDurationMs: next.audioDurationMs,
          hasFinalBoundary: next.hasFinalBoundary,
        ),
      );
    }
    _handlePlayerEffects(
      player.tickAudioClock(
        step.id,
        elapsedMs: next.elapsedMs,
        audioDurationMs: next.audioDurationMs,
        nowMs: nowMs,
      ),
    );

    _syncPlayerWriteProgress();
    _autoPlayNotifier.setProgress(_playerBarProgress());
  }

  void _onReadAloudChanged(ReadAloudState? prev, ReadAloudState next) {
    if (!mounted || _doc.steps.isEmpty) return;
    if (prev?.id != next.id || next.phase == ReadAloudPhase.idle) _visualFollow?.standaloneHeld = false;
    if (next.phase != ReadAloudPhase.idle) {
      _pendingSwitchPlayback = _ManualSwitchPlayback.none;
      if (_awaitingLedger && _isPlayerRunning) _interruptLectureForQuestion();
    }
    if (_awaitingLedger) return;

    // 0. Voice-gated EduBoardPlayer synchronization (when lecture playback is active).
    final player = _player;
    if (player != null && player.isActive) {
      final currentStep = player.currentStep;
      if (currentStep != null) {
        final activeReadId = _readIdFor(currentStep);
        final eventId = next.id ?? next.completedId;
        if (currentStep.activePrediction != null && eventId != null && eventId != activeReadId) return;
        final prevPhase = prev?.phaseOf(activeReadId) ?? ReadAloudPhase.idle;
        final nextPhase = next.phaseOf(activeReadId);
        if (nextPhase == ReadAloudPhase.loading) {
          if (prevPhase != ReadAloudPhase.loading) {
            _handlePlayerEffects(
              player.onVoiceLoadingChanged(currentStep.id, loading: true, nowMs: _playerNowMs()),
            );
          }
        } else if (nextPhase == ReadAloudPhase.playing) {
          final justStartedPlaying = prevPhase != ReadAloudPhase.playing;
          if (justStartedPlaying) {
            _autoPlayHeardSpeech = true;
            _prefetchNextStepFor(currentStep.order, hasIntent: true);
            _handlePlayerEffects(
              player.onVoiceStarted(
                currentStep.id,
                nowMs: _playerNowMs(),
                audioDurationMs: next.audioDurationMs,
              ),
            );
          }
          _syncPlayerReadAloudState(
            player,
            currentStep,
            prev,
            next,
            justStartedPlaying: justStartedPlaying,
          );
        } else if (prevPhase == ReadAloudPhase.loading && nextPhase == ReadAloudPhase.idle) {
          _handlePlayerEffects(
            player.onVoiceLoadingChanged(currentStep.id, loading: false, nowMs: _playerNowMs()),
          );
        } else if (_autoPlayHeardSpeech &&
            prevPhase == ReadAloudPhase.playing &&
            nextPhase == ReadAloudPhase.idle) {
          _autoPlayHeardSpeech = false;
          if (next.completedId == activeReadId) {
            // A final audio sample may precede the last word's end timestamp.
            if (_beatProgress != null) {
              _beatProgress = 1.0;
              _syncPlayerWriteProgress();
            }
            _handlePlayerEffects(player.onVoiceEnded(currentStep.id, nowMs: _playerNowMs()));
          } else {
            _interruptLectureForQuestion();
          }
        }
      }
      return;
    }

    // A paused lecture retains its own cue schedule. A different read
    // cannot restart it via the standalone path.
    if (player != null) return;

    // Standalone read-aloud also consumes media samples directly. Never arm
    // a future wall timer for a word that may not have played yet.
    if (next.id != null && next.id!.startsWith(_readPrefix)) {
      final step = _doc.steps.where((s) => _readIdFor(s) == next.id).firstOrNull;
      if (step != null) {
        if (next.phase == ReadAloudPhase.loading && prev?.phaseOf(next.id!) != ReadAloudPhase.loading) {
          _resetTimeRefState();
        }
        if (next.phase == ReadAloudPhase.playing) {
          final starting = _timeRefStepId != step.id || prev?.phaseOf(next.id!) != ReadAloudPhase.playing;
          if (starting) {
            _resetTimeRefState();
            _timeRefStepId = step.id;
            _prefetchNextStepFor(step.order, hasIntent: true);
          }
          if (starting ||
              !identical(prev?.playbackBoundaries, next.playbackBoundaries) ||
              prev?.boundariesComplete != next.boundariesComplete) {
            final timings = resolveCueTimings(
              cues: _cuesForStep(step),
              spokenText: _spokenTextForStep(step),
              boundaries: next.playbackBoundaries,
              cuePhrases: step.cuePhrases,
              fallbackStartMs: (_writingDurationMsFor(step) * 0.45).round(),
              fallbackStaggerMs: 450,
            );
            _timeRefTimings = [
              for (final timing in timings)
                if (timing.matchedPhrase || next.boundariesComplete) timing,
            ]..sort((a, b) => a.triggerMs.compareTo(b.triggerMs));
          }
          for (final timing in _timeRefTimings) {
            if (timing.triggerMs > next.elapsedMs) break;
            final cue = timing.cue;
            if (!_timeRefFiredCueIds.add(cue.id)) continue;
            // Word-boundary callbacks must never bypass the study ledger.
            if (cue.kind != EduCueKind.clear && !cue.targetsVisible(_doc, _revealedCount)) continue;
            _presentCue(cue, glideCamera: false);
          }
        }
      }
    } else if (_timeRefStepId != null) {
      _resetTimeRefState();
    }

    // 2. Legacy AutoPlay speech-completion handoff (when not driven by EduBoardPlayer).
    if (!_autoPlayNotifier.active) return;
    final step = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    if (_autoPlayNotifier.currentStepId != step.id) return;
    final activeReadId = _readIdFor(step);
    final prevPhase = prev?.phaseOf(activeReadId) ?? ReadAloudPhase.idle;
    final nextPhase = next.phaseOf(activeReadId);

    if (nextPhase == ReadAloudPhase.playing) {
      _autoPlayHeardSpeech = true;
      _autoPlayNotifier.pauseForSpeech(watchdogTimeout: const Duration(seconds: 45));
    } else if (_autoPlayHeardSpeech &&
        prevPhase == ReadAloudPhase.playing &&
        nextPhase == ReadAloudPhase.idle) {
      _autoPlayHeardSpeech = false;
      if (next.completedId != activeReadId) {
        _stopAutoPlay();
        return;
      }
      _autoPlayNotifier.runCompletionBreath(
        duration: const Duration(milliseconds: 600),
        vsync: this,
      );
    }
  }

  void _advanceAutoPlayStep() {
    if (!mounted || !_autoPlayNotifier.active || _player != null) return;
    if (_activeIndex + 1 >= _doc.steps.length) {
      _stopAutoPlay();
      return;
    }
    final nextStep = _doc.steps[_activeIndex + 1];
    final stopAfterNext = nextStep.kind == EduStepKind.problem || nextStep.kind == EduStepKind.check;
    _autoPlayHeardSpeech = false;
    _selectStep(
      _activeIndex + 1,
      speak: true,
      silentIfUnconfigured: true,
      onSelected: () {
        if (stopAfterNext) {
          _stopAutoPlay();
        } else {
          _scheduleAutoAdvance(forStep: nextStep);
        }
      },
    );
  }

  void _startLectureWalkthrough({bool glideCamera = true, int? startIndex, int? fromIndex}) {
    _continueAt = null;
    if (_revealedCount == 0 || !mounted || _voiceCallActive) {
      if (_pendingAutoLectureStart) {
        _pendingAutoLectureStart = false;
        _writingNotifier.finishNow();
      }
      return;
    }
    _lectureRevision++;
    _selectionRevision++;
    _pendingManualSelection = null;
    _pendingSwitchPlayback = _ManualSwitchPlayback.none;
    // Only a toolbar restart may wrap from the last card back to the first.
    final prevIndex = fromIndex ?? _activeIndex;
    // A drag belongs to the visible card. Wrapping now would unmount it and
    // hand the pointer to a player that rejects the old step's edit event.
    final wrap = _activeIndex >= _doc.steps.length - 1 && _doc.steps.length > 1 && !_activeFollow.hasActiveContact;
    final startIdx = startIndex ?? (wrap ? 0 : _activeIndex);
    final paceCtrl = ref.read(eduBoardWritePaceProvider.notifier);
    final advanceCtrl = ref.read(eduBoardAdvanceModeProvider.notifier);
    if (!paceCtrl.isLoaded || !advanceCtrl.isLoaded) {
      final doc = _doc;
      final generation = _restoreGeneration;
      final selection = _selectionRevision;
      _pendingAutoLectureStart = true;
      _writingNotifier.holdForVoice(_doc.steps[startIdx].id);
      unawaited(
        Future.wait<void>([
          if (!paceCtrl.isLoaded) paceCtrl.ensureLoaded(),
          if (!advanceCtrl.isLoaded) advanceCtrl.ensureLoaded(),
        ]).then((_) {
          if (!mounted ||
              _voiceCallActive ||
              generation != _restoreGeneration ||
              selection != _selectionRevision ||
              !identical(doc, _doc)) {
            if (_pendingAutoLectureStart && _voiceCallActive) {
              _pendingAutoLectureStart = false;
              _writingNotifier.finishNow();
            }
            return;
          }
          _startLectureWalkthrough(glideCamera: glideCamera, startIndex: startIndex, fromIndex: prevIndex);
        }),
      );
      return;
    }
    // Clear pending hold before _stopPlayer so handing off to EduBoardPlayer
    // does not briefly flash finishNow() before holdForVoice(step.id).
    _pendingAutoLectureStart = false;
    final step = _doc.steps[startIdx];
    final lectureReveal = (startIdx + 1).clamp(1, _doc.steps.length);

    _stopPlayer();
    _playerEpochMs = clock.now().millisecondsSinceEpoch;
    final player = EduBoardPlayer(
      doc: _doc,
      pace: _currentWritePace(),
      advanceMode: _currentAdvanceMode(),
      fallbackCues: _cuesForStep,
      committedPredictions: _unlockedPredictStepIds,
    )..start(fromIndex: startIdx, nowMs: 0);
    _activeFollow.handOffToLecture(player.onInteractionContact);
    _player = player;
    _syncPlayerWriteProgress();
    _writingNotifier.finishNow();
    _clearActiveCues(immediate: true);

    setState(() {
      _activeIndex = startIdx;
      // Keep unreached future cards hidden during a walkthrough so each card
      // appears and writes only when the teacher reaches it.
      if (_revealedCount > lectureReveal) {
        _revealedCount = lectureReveal;
      }
      _clearLassoSelection();
    });
    if (glideCamera) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeIndex == startIdx && !_overview) _focusStep(startIdx, fromIndex: prevIndex);
      });
    }
    _startPlayerSpeech(player, step);
  }

  void _startPlayerSpeech(EduBoardPlayer player, EduBoardStep step) {
    if (player.phase == EduPlayerPhase.awaitingInteraction) {
      _handlePlayerEffects([EduPlayerAwaitInteractionEffect(step.id)]);
      return;
    }
    if (player.segment == EduStepNarrationSegment.explanation &&
        !_ownsSpeech &&
        ref.read(readAloudProvider).phase != ReadAloudPhase.idle) {
      _interruptLectureForQuestion();
      return;
    }
    _syncPlayerWriteProgress();
    _autoPlayHeardSpeech = false;
    _resetTimeRefState();
    _autoPlayNotifier.startStep(step.id, vsync: this, startProgress: false);
    _autoPlayNotifier.setProgress(_playerBarProgress());
    _ensurePlayerTickerRunning();

    _speakStep(step, forceStart: true, silentIfUnconfigured: true);
    final readState = ref.read(readAloudProvider);
    final phase = readState.phaseOf(_readIdFor(step));
    if (phase == ReadAloudPhase.loading) {
      _handlePlayerEffects(player.onVoiceLoadingChanged(step.id, loading: true, nowMs: _playerNowMs()));
    } else if (phase == ReadAloudPhase.playing) {
      _autoPlayHeardSpeech = true;
      _handlePlayerEffects(
        player.onVoiceStarted(
          step.id,
          nowMs: _playerNowMs(),
          audioDurationMs: readState.audioDurationMs,
        ),
      );
      _syncPlayerReadAloudState(player, step, null, readState, justStartedPlaying: true);
    }
  }

  void _pauseAutoPlayManually() {
    final player = _player;
    if (player == null || !player.isActive) return;
    // Do not let a late cue or hint approval reveal cards while paused.
    _lectureRevision++;
    // Freeze the player before stopping ReadAloud so the synchronous idle
    // transition does not register as an unexpected speech interruption.
    player.pause(nowMs: _pendingAdvance?.$2 ?? _playerNowMs());
    _playerTicker?.stop();
    _syncPlayerWriteProgress();
    _writingNotifier.pauseWriting();
    _cueOverlay.cancelScheduled();
    _autoPlayHeardSpeech = false;
    _autoPlayNotifier.stop();
    // While authorizing an advance, the previous utterance has already retired.
    // Any current read belongs to someone else, even if its step ID matches.
    if (!_awaitingLedger) _stopBoardSpeech();
    if (mounted) setState(() {});
  }

  void _resumeManualPause() {
    final player = _player;
    if (player == null || player.isDisposed || player.phase != EduPlayerPhase.paused) return;
    final step = player.currentStep;
    if (step == null) {
      _stopAutoPlay();
      return;
    }
    final advance = _pendingAdvance;
    if (advance != null) _playerEpochMs += _playerNowMs() - advance.$2;
    player.setAdvanceMode(_currentAdvanceMode());
    if (!player.resumeFromPause(nowMs: _playerNowMs())) return;

    if (advance != null) {
      // The paused advance targets an unauthorized step. Retry the same
      // transition using its shared write instead of speaking ungated.
      _autoPlayNotifier.startStep(_doc.steps[_activeIndex].id, vsync: this, startProgress: false);
      _handlePlayerEffects([advance.$1]);
      if (mounted) setState(() {});
      return;
    }

    setState(() {
      _activeIndex = player.currentIndex.clamp(0, _doc.steps.length - 1);
      _circledStepIds = const {};
      _activeLassoRegion = null;
    });
    _startPlayerSpeech(player, step);
  }

  void _advanceFromStepPause() {
    final player = _player;
    if (_awaitingLedger ||
        player == null ||
        player.isDisposed ||
        player.phase != EduPlayerPhase.stepPaused ||
        player.advancementInhibited) {
      return;
    }
    player.setAdvanceMode(_currentAdvanceMode());
    final effect = player.continueFromStepPause(nowMs: _playerNowMs());
    if (effect == null) {
      _stopAutoPlay();
      return;
    }
    _autoPlayNotifier.startStep(_doc.steps[_activeIndex].id, vsync: this, startProgress: false);
    _handlePlayerEffects([effect]);
    if (mounted) setState(() {});
  }

  void _toggleAutoPlay() {
    Feel.tick();
    if (_autoPlayNotifier.active) {
      if (_player != null && _player!.isActive) {
        _pauseAutoPlayManually();
      } else {
        _stopAutoPlay(stopSpeech: true);
      }
      return;
    }
    final player = _player;
    if (player != null && !player.isDisposed) {
      if (player.phase == EduPlayerPhase.awaitingInteraction) {
        _returnToActiveStep();
        return;
      }
      if (player.phase == EduPlayerPhase.paused) {
        _resumeManualPause();
        return;
      }
      if (player.phase == EduPlayerPhase.stepPaused) {
        _advanceFromStepPause();
        return;
      }
      if (player.hasCheckpoint) {
        _resumeLectureFromCheckpoint();
        return;
      }
    }
    _startLectureWalkthrough(glideCamera: true);
  }

  void _scheduleAutoAdvance({EduBoardStep? forStep}) {
    if (!mounted || _doc.steps.isEmpty) return;
    final step = forStep ?? _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    final alreadyPlaying = ref.read(readAloudProvider).phaseOf(_readIdFor(step)) == ReadAloudPhase.playing;
    if (alreadyPlaying || _autoPlayHeardSpeech) {
      _autoPlayHeardSpeech = true;
      _autoPlayNotifier.startStep(step.id, vsync: this, startProgress: false);
      _autoPlayNotifier.pauseForSpeech(watchdogTimeout: const Duration(seconds: 45));
      return;
    }
    final writeSec = _writingDurationMsFor(step) / 1000.0;
    final textSec = (_spokenTextForStep(step).length / 7.5).clamp(3.6, 8.0);
    final fallbackMs = (math.max(textSec, writeSec + 1.4) * 1000).round();
    _autoPlayNotifier.startStep(
      step.id,
      duration: Duration(milliseconds: fallbackMs),
      vsync: this,
      startProgress: true,
    );
  }

  void _toggleStepRead(EduBoardStep step) {
    final stopping = ref.read(readAloudProvider).id == _readIdFor(step) && _ownsSpeech;
    // Retire this page's run even when the new prompt is silent and no
    // replacement toggle will be sent to the speech controller.
    _stopAutoPlay(stopSpeech: true);
    if (_activeIndex != step.order) {
      _resetTimeRefState();
      setState(() => _activeIndex = step.order);
    }
    if (!stopping) _speakStep(step);
  }

  void _speakStep(
    EduBoardStep step, {
    bool forceStart = false,
    bool silentIfUnconfigured = false,
    VoidCallback? onUnavailable,
    EduStepNarrationSegment? segment,
  }) {
    final current = ref.read(readAloudProvider).phaseOf(_readIdFor(step));
    if (forceStart && current != ReadAloudPhase.idle) return;
    final starting = current == ReadAloudPhase.idle;
    final spoken = step.speechFor(segment ?? _segmentFor(step));
    if (spoken.isEmpty) {
      onUnavailable?.call();
      return;
    }
    if (starting) _speechAttempt = ++_nextAttempt;
    final id = _readIdFor(step, segment: segment);
    if (silentIfUnconfigured) {
      unawaited(_readAloud.toggle(id, spoken, onError: (error) {
        if (error is ReadAloudNotSetUp && mounted && id == _readIdFor(step)) onUnavailable?.call();
      }));
    } else {
      readAloudReply(context, id, spoken);
    }
    // A lecture can adopt this page's in-flight single-step read without
    // issuing another toggle. Never claim a pre-existing read by its ID alone.
    _ownedSpeechRun = _readAloud.activeRun;
    if (starting) {
      _prefetchNextStepFor(step.order, hasIntent: true);
    }
  }

  Map<String, double> _visionWriteProgressMap() {
    final activeId = _player?.currentStepId ?? _writingNotifier.activeStepId;
    if (activeId == null) return const {};
    final raw = _currentWriteProgressFor(activeId);
    if (raw <= 0.0) return {activeId: 0.0};
    if (EduBoardMotion.reduced(context)) return {activeId: 1.0};
    final beat = _beatTimeline;
    if (activeId == _playerWriteStepId && beat != null && raw < 1.0) {
      if ((beat.progressFor(EduBoardBeatSlot.title, raw) ?? 0.0) <= 0.001) return {activeId: 0.0};
      // The vision filter expects the card's default slice coordinates. Clamp
      // below its completion threshold until all spoken slots have finished.
      return {activeId: math.min(0.998, resolveBeatRevealProgress(raw, beat))};
    }
    return raw < 0.999 ? {activeId: raw} : const {};
  }

  bool _isStepVisibleForInteraction(String stepId) {
    for (final step in _doc.steps) {
      if (step.id == stepId) {
        return step.order < _revealedCount && (_visionWriteProgressMap()[stepId] ?? 1.0) > 0.0;
      }
    }
    return false;
  }

  ({
    EduBoardDoc doc,
    Map<String, Rect> stepRects,
    List<EduInkStroke> strokes,
  }) _visibleVisionScope() {
    final visibleDoc = visibleBoardForVision(
      _doc,
      revealedCount: _revealedCount,
      stepWriteProgress: _visionWriteProgressMap(),
      unlockedPredictStepIds: _unlockedPredictStepIds,
      canRenderUi: _canRenderUi,
    );
    final allStepRects = {for (final entry in _layout.steps.entries) entry.key: entry.value.rect};
    return (
      doc: visibleDoc,
      stepRects: visibleStepRectsForDoc(allStepRects, visibleDoc),
      strokes: _showInk ? visibleInkStrokesForDoc(_ink.strokes, visibleDoc) : const <EduInkStroke>[],
    );
  }

  Future<void> _submitInkVision({
    required Set<String> targetStepIds,
    List<EduInkStroke>? overrideStrokes,
    Size? scratchpadSize,
    List<Offset> lassoPolygon = const [],
    EduLassoGesture? lassoGesture,
    double lassoZoom = 1.0,
    bool fromLasso = false,
    String? customQuestion,
  }) async {
    final onVision = widget.onSubmitInkVision;
    if (onVision == null) return;
    Feel.tick();

    final scope = _visibleVisionScope();
    final visibleDoc = scope.doc;
    final visibleStepIds = {for (final s in visibleDoc.steps) s.id};
    final visibleTargetIds = {
      for (final id in targetStepIds)
        if (visibleStepIds.contains(id)) id,
    };

    final List<EduInkStroke> strokes;
    final List<EduBoardStep> steps;
    final Rect worldRect;
    final List<({EduBoardStep step, Rect rect})> stepHeaders;
    final List<Offset> overlayPolygon;

    if (overrideStrokes != null) {
      strokes = overrideStrokes;
      steps = [
        for (final s in visibleDoc.steps)
          if (visibleTargetIds.contains(s.id)) s,
      ];
      overlayPolygon = const [];
      final rawBounds = computeCaptureWorldRect(strokes: strokes, stepRects: const [], padding: 20.0);
      final inkBounds = rawBounds == Rect.zero
          ? Rect.fromLTWH(0, 0, scratchpadSize?.width ?? 320.0, scratchpadSize?.height ?? 196.0)
          : rawBounds;
      if (steps.isNotEmpty) {
        final headerRect = Rect.fromLTWH(
          inkBounds.left,
          inkBounds.top - 78.0,
          math.max(inkBounds.width, 320.0),
          68.0,
        );
        stepHeaders = [(step: steps.first, rect: headerRect)];
        worldRect = inkBounds.expandToInclude(headerRect).inflate(16.0);
      } else {
        stepHeaders = const [];
        worldRect = inkBounds;
      }
    } else {
      final capture = captureEduInkRegion(
        doc: visibleDoc,
        allStrokes: scope.strokes,
        stepRects: scope.stepRects,
        targetStepIds: visibleTargetIds,
        lassoPolygon: fromLasso ? lassoPolygon : null,
        lassoGesture: fromLasso ? lassoGesture : null,
        lassoZoom: lassoZoom,
        allowLatestClusterFallback: !fromLasso,
        studentIntent: customQuestion,
      );
      if (fromLasso && capture.steps.isEmpty && capture.strokes.isEmpty) {
        setState(_clearLassoSelection);
        _showNotice('未圈中卡片或手写笔迹，请重新圈选');
        return;
      }
      strokes = capture.strokes;
      steps = capture.steps;
      worldRect = capture.worldBounds;
      overlayPolygon = capture.lassoPolygon;
      stepHeaders = [
        for (final s in steps)
          if (scope.stepRects[s.id] case final rect?) (step: s, rect: rect),
      ];
    }

    final prompt = buildInkVisionPrompt(
      doc: visibleDoc,
      steps: steps,
      strokeCount: strokes.length,
      surface: _surface,
      customQuestion: customQuestion,
      hasLassoOverlay: overlayPolygon.isNotEmpty,
    );

    final attachment = await buildInkDraftAttachment(
      worldRect: worldRect,
      strokes: strokes,
      stepHeaders: stepHeaders,
      lassoPolygon: overlayPolygon,
      lassoGesture: fromLasso ? lassoGesture : null,
      lassoZoom: fromLasso ? lassoZoom : null,
      surface: _surface,
      stepId: steps.isNotEmpty ? steps.first.id : null,
    );
    if (!mounted) return;
    onVision(attachment, prompt);

    if (!mounted) return;
    if (_circledStepIds.isNotEmpty || _circledInkStrokes.isNotEmpty || _activeLassoPolygon.isNotEmpty) {
      setState(_clearLassoSelection);
    }
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  EduClosedBookTask? _closedBookTaskFor(EduBoardStep step) {
    final canonicalOriginalKey = _doc.effectiveLedgerKey;
    if (step.closedBook case final spec?) {
      final kind = switch (spec.kind.trim().toLowerCase()) {
        'choice' => EduVariantKind.choice,
        'essay' => EduVariantKind.essay,
        _ => EduVariantKind.calculation,
      };
      return EduClosedBookTask(
        variantKey: spec.variantKey,
        originalKey: canonicalOriginalKey,
        stem: spec.stem,
        kind: kind,
        options: spec.options,
        correctOptionIndex: spec.correctOptionIndex,
        expectedAnswer: spec.expectedAnswer,
        referencePoints: spec.referencePoints,
        structureNote: spec.structureNote,
        hint: spec.hint ?? step.why,
      );
    }
    if (step.order == _doc.steps.length - 1 && _doc.ledgerKey != null && _doc.ledgerKey!.trim().isNotEmpty) {
      final key = canonicalOriginalKey;
      final refParts = <String>[
        if (step.formula != null && step.formula!.trim().isNotEmpty) '关键式子：${step.formula!.trim()}',
        if (step.body.trim().isNotEmpty) step.body.trim(),
        if (step.why != null && step.why!.trim().isNotEmpty) '易错点：${step.why!.trim()}',
      ];
      return EduClosedBookTask(
        variantKey: '${key}_closed_book',
        originalKey: key,
        stem: '合上刚才的白板推导，请独立复述「${_doc.title}」的核心思路、关键条件与最终结论。',
        kind: EduVariantKind.essay,
        referencePoints: refParts.isEmpty ? null : refParts.join('\n'),
        structureNote: '闭卷复述与迁移自检',
        hint: step.why,
      );
    }
    return null;
  }

  void _recordBoardPeek({required String variantKey, required String originalKey}) {
    _peekedVariantKeys.add(variantKey);
    if (_peekedBoardVariantKeys.add(variantKey)) {
      widget.onClosedBookResult?.call(
        EduClosedBookResult(
          variantKey: variantKey,
          originalKey: originalKey,
          outcome: EduGateOutcome.peekedHint,
        ),
      );
    }
  }

  void _releaseBoardCurtainFor(String variantKey) {
    if (_curtainedGate?.variantKey != variantKey) return;
    if (mounted) {
      setState(() {
        if (_curtainedGate?.variantKey == variantKey) _curtainedGate = null;
      });
    } else {
      _curtainedGate = null;
    }
  }

  Future<bool> _authorizeLiveCurtainPeek(_CurtainedClosedBookGate curtained) async {
    if (!mounted || !curtained.isCurrent()) return false;
    final saved = await curtained.binding?.onPeekBoard(reason: '闭卷跳过后查看白板推导') ?? true;
    if (!saved || !mounted || !curtained.isCurrent()) return false;
    _recordBoardPeek(variantKey: curtained.variantKey, originalKey: curtained.originalKey);
    _releaseBoardCurtainFor(curtained.variantKey);
    return true;
  }

  Future<void> _openClosedBook(EduBoardStep step) async {
    if (_closedBookModalOpen) return;
    // Stopping playback clears writing progress. Freeze the same public slices
    // as export before that happens, including the prediction locks.
    final visibleDoc = _visibleStudySheet();
    final visibleStep = visibleDoc.steps.where((s) => s.id == step.id).firstOrNull;
    if (visibleStep == null) return;
    final task = _closedBookTaskFor(visibleStep);
    if (task == null || !mounted) return;
    Feel.tick();
    _stopAutoPlay(stopSpeech: true);

    final ownsSheet = _captureSheetOwner();
    final gen = _restoreGeneration;
    bool current() => ownsSheet() && _ownsRestore(gen);
    if (!current()) return;
    final existingCurtain = _curtainedGate;
    final binding = (existingCurtain != null &&
            existingCurtain.variantKey == task.variantKey &&
            existingCurtain.restoreGeneration == gen &&
            existingCurtain.binding != null)
        ? existingCurtain.binding
        : widget.study?.openTrackedGate(_archiveDoc, variantKey: task.variantKey);
    Future<String?> save(EduClosedBookResult result) async {
      if (!current()) return '白板已切换，请重新打开复测。';
      final error = await binding?.saveOutcome(result);
      if (error == null && mounted && current() && result.outcome != EduGateOutcome.skipped) {
        _releaseBoardCurtainFor(task.variantKey);
      }
      return error;
    }

    final anonymous = step.closedBook?.anonymousKeyFor(task.originalKey) == task.variantKey;
    if (anonymous) await _restoration;
    if (!current()) return;
    final history = _pendingRetests;
    if (history != null && history.aliases.containsValue(task.variantKey) && !await _preserveRetests(history, gen)) {
      if (mounted && current()) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('无法读取复测记录，请稍后重试。')));
      }
      return;
    }
    if (!current()) return;
    final ledger = anonymous || binding != null
        ? await _owner.read(studyLedgerProvider.future)
        : _owner.read(studyLedgerProvider).value;
    if (!mounted || !current() || _closedBookModalOpen) return;
    final existing = ledger?.findByKey(task.variantKey);
    final initiallyWrong = task.kind == EduVariantKind.choice &&
        (_missedChoiceKeys.contains(task.variantKey) || existing?.status == StudyItemStatus.needsReview);
    final initiallyPeekedBoard = _peekedBoardVariantKeys.contains(task.variantKey) ||
        (existing != null && existing.assisted && (existing.mistake?.contains('白板') ?? false));
    final initiallyPeeked = initiallyPeekedBoard ||
        _peekedVariantKeys.contains(task.variantKey) ||
        (!initiallyWrong && existing != null &&
            (existing.assisted || existing.seenAnswer || existing.status == StudyItemStatus.viewed));
    final durablyResolved = existing != null &&
        (existing.assisted ||
            existing.seenAnswer ||
            existing.status == StudyItemStatus.viewed ||
            existing.status == StudyItemStatus.needsReview ||
            existing.status == StudyItemStatus.independentPass ||
            existing.status == StudyItemStatus.selfChecked);
    final needsBoardCurtain =
        !durablyResolved && !(binding == null && (initiallyPeeked || initiallyWrong));

    Future<void> reportExposure(EduClosedBookResult result) async {
      if (!current()) return;
      widget.onClosedBookResult?.call(result);
      final error = await save(result);
      if (mounted && current() && error != null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error)));
      }
    }

    final preview = [
      for (final s in visibleDoc.steps)
        [s.title, s.formula, s.body, s.why]
            .nonNulls
            .map((text) => text.trim())
            .where((text) => text.isNotEmpty)
            .join('\n'),
    ].where((section) => section.isNotEmpty).join('\n\n');
    // The global ledger can contain notes from other boards or sessions.
    final entries = EduCheatSheetExporter.fromBoardDocsAndLedger(boards: [visibleDoc]);
    final peekResult = EduClosedBookResult(
      variantKey: task.variantKey,
      originalKey: task.originalKey,
      outcome: EduGateOutcome.peekedHint,
    );
    setState(() {
      _closedBookModalOpen = true;
      if (needsBoardCurtain) {
        _curtainedGate = _CurtainedClosedBookGate(
          step: step,
          variantKey: task.variantKey,
          originalKey: task.originalKey,
          binding: binding,
          restoreGeneration: gen,
          isCurrent: current,
        );
      }
    });
    try {
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        // A drag or barrier tap would expose the live board before recording exposure.
        barrierColor: Theme.of(context).colorScheme.surface.withAlpha(255),
        sheetAnimationStyle: AnimationStyle.noAnimation,
        isDismissible: false,
        enableDrag: false,
        showDragHandle: false,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (sheetCtx) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
            child: EduClosedBookGatePanel(
              task: task,
              isCurrent: current,
              surface: _surface,
              initiallyPeeked: initiallyPeeked,
              initiallyPeekedBoard: initiallyPeekedBoard,
              initiallyWrongChoice: initiallyWrong,
              verifier: (expected, actual) => EduMathVerifier.checkEquivalence(expected, actual).equivalent,
              onSave: binding == null ? null : save,
              boardPreview: preview.isEmpty
                  ? null
                  : Text(preview, style: TextStyle(color: EduBoardTilePalette.of(_surface).inkPrimary)),
              beforePeekBoard: () async {
                if (!current()) return false;
                final saved = await binding?.onPeekBoard() ?? true;
                if (saved && mounted && current()) {
                  _recordBoardPeek(variantKey: task.variantKey, originalKey: task.originalKey);
                  _releaseBoardCurtainFor(task.variantKey);
                }
                return saved && current() && sheetCtx.mounted && ModalRoute.of(sheetCtx)?.isCurrent == true;
              },
              onPeekBoard: () {
                if (!current()) return;
                _recordBoardPeek(variantKey: task.variantKey, originalKey: task.originalKey);
                if (binding == null) _releaseBoardCurtainFor(task.variantKey);
              },
              cheatSheetEntries: entries,
              onAttemptEvaluated: (result) {
                if (!current()) return;
                if (task.kind != EduVariantKind.choice || result.outcome != EduGateOutcome.needsReview ||
                    !_missedChoiceKeys.add(task.variantKey)) {
                  return;
                }
                if (binding == null) _releaseBoardCurtainFor(task.variantKey);
                unawaited(reportExposure(result));
              },
              onPeekHint: () {
                if (!current()) return;
                _peekedVariantKeys.add(task.variantKey);
                if (binding == null) _releaseBoardCurtainFor(task.variantKey);
                unawaited(reportExposure(peekResult));
              },
              onCompleted: (result) {
                if (!current()) return;
                if (result.outcome == EduGateOutcome.peekedHint) {
                  _peekedVariantKeys.add(task.variantKey);
                } else if (result.outcome == EduGateOutcome.needsReview) {
                  if (task.kind == EduVariantKind.choice) {
                    _missedChoiceKeys.add(task.variantKey);
                  } else {
                    _peekedVariantKeys.add(task.variantKey);
                  }
                }
                if (binding == null && result.outcome != EduGateOutcome.skipped) {
                  _releaseBoardCurtainFor(task.variantKey);
                }
                widget.onClosedBookResult?.call(result);
              },
              onReviewLecture: () {
                Navigator.of(sheetCtx).maybePop();
              },
              onClose: () {
                Navigator.of(sheetCtx).maybePop();
              },
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _closedBookModalOpen = false);
      } else {
        _closedBookModalOpen = false;
      }
    }
  }

  static String _safeExportTempStem(String rawId) {
    final id = rawId.trim().isEmpty ? 'board' : rawId;
    final sanitized = EduBoardArchive.sanitizeBoardId(id);
    if (sanitized.length <= 40) return sanitized;
    final hash = sanitized.substring(sanitized.length - 16);
    final prefix = sanitized.substring(0, 40 - 17).replaceAll(RegExp(r'_+$'), '');
    return prefix.isEmpty ? 'board_$hash' : '${prefix}_$hash';
  }

  static String _safeExportFileName(String rawTitle, String ext) {
    var stem = rawTitle
        .replaceAll(RegExp(r'[\x00-\x1F\x7F/\\:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[\s._]+|[\s._]+$'), '');
    if (stem.isEmpty) stem = 'edu_board';
    if (stem.length > 48) stem = stem.substring(0, 48).trimRight();
    if (stem.isEmpty) stem = 'edu_board';
    return '$stem.$ext';
  }

  EduBoardDoc _visibleStudySheet() => visibleBoardForExport(
    _doc.copyWith(inkCardHeights: Map.unmodifiable(_measuredHeights)),
    _revealedCount,
    stepWriteProgress: _visionWriteProgressMap(),
    unlockedPredictStepIds: _unlockedPredictStepIds,
    canRenderUi: _canRenderUi,
  );

  Future<void> _showExportSheet(BuildContext context) async {
    Feel.tick();
    final theme = Theme.of(context);
    final visibleDoc = _visibleStudySheet();
    // Freeze geometry and ink at the same reveal boundary as the exported text.
    final strokes = _showInk ? visibleInkStrokesForDoc(_ink.strokes, visibleDoc) : const <EduInkStroke>[];
    final surface = _surface;
    final safeBase = _safeExportTempStem(visibleDoc.id);

    void showNotice(String msg) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(this.context)?.showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }

    Future<void> shareContent({
      required String content,
      required String ext,
      required String mimeType,
      required String fallbackCopiedMsg,
    }) async {
      try {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}${Platform.pathSeparator}dsh_edu_$safeBase.$ext');
        await file.writeAsString(content, flush: true);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: mimeType, name: _safeExportFileName(visibleDoc.title, ext))],
            subject: visibleDoc.title,
          ),
        );
      } catch (_) {
        await Clipboard.setData(ClipboardData(text: content));
        showNotice(fallbackCopiedMsg);
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '导出学习单',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                '${visibleDoc.title} · ${visibleDoc.steps.length} 步'
                '${strokes.isNotEmpty ? ' · ${strokes.length} 笔手写批注' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              ListTile(
                key: const ValueKey('edu-export-copy-md'),
                leading: const Icon(AppIcons.copy),
                title: const Text('复制 Markdown 学习单'),
                subtitle: const Text('含已展开的推导步骤、易错点与手写摘要'),
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  final md = exportBoardToMarkdown(visibleDoc, strokes: strokes);
                  await Clipboard.setData(ClipboardData(text: md));
                  showNotice('已复制 Markdown 学习单');
                },
              ),
              ListTile(
                key: const ValueKey('edu-export-share-md'),
                leading: const Icon(AppIcons.shareFile),
                title: const Text('分享 Markdown 文件 (.md)'),
                subtitle: const Text('发送到笔记软件或电脑整理'),
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  final md = exportBoardToMarkdown(visibleDoc, strokes: strokes);
                  await shareContent(
                    content: md,
                    ext: 'md',
                    mimeType: 'text/markdown',
                    fallbackCopiedMsg: '已复制 Markdown 学习单',
                  );
                },
              ),
              ListTile(
                key: const ValueKey('edu-export-share-html'),
                leading: const Icon(AppIcons.share),
                title: const Text('导出可打印 HTML（含矢量笔迹）'),
                subtitle: const Text('离线单文件，保留板面风格与 SVG 手写批注'),
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  final html = exportBoardToHtml(visibleDoc, strokes: strokes, surface: surface);
                  await shareContent(
                    content: html,
                    ext: 'html',
                    mimeType: 'text/html',
                    fallbackCopiedMsg: '已复制可打印 HTML 学习单',
                  );
                },
              ),
              ListTile(
                key: const ValueKey('edu-export-copy-html'),
                leading: const Icon(AppIcons.code),
                title: const Text('复制可打印 HTML 源码'),
                subtitle: const Text('离线打印或导出 PDF 复习单'),
                onTap: () async {
                  Navigator.of(sheetCtx).pop();
                  final html = exportBoardToHtml(visibleDoc, strokes: strokes, surface: surface);
                  await Clipboard.setData(ClipboardData(text: html));
                  showNotice('已复制可打印 HTML 源码');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _sendSourceSnippetToBoard(EduSourceSnippet snippet) {
    final onQuote = widget.onQuote;
    if (onQuote == null) return;
    Feel.tick();
    final excerpt = snippet.pageText.trim();
    final quote = '请结合原页「${snippet.fileName} ${snippet.pageLabel}」送上白板细讲：\n$excerpt';
    onQuote(quote);
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  String _lassoTargetLabel(EduCueTarget target) => switch (target) {
    EduCueTarget.formula => '公式区',
    EduCueTarget.lab => '互动实验',
    EduCueTarget.title => '标题',
    EduCueTarget.body => '正文',
    EduCueTarget.card => '整步',
  };

  void _handleLassoCompleted(EduLassoSelection selection) {
    final scope = _visibleVisionScope();
    final visibleStepIds = {for (final s in scope.doc.steps) s.id};
    final visibleHits = [
      for (final id in selection.stepIds)
        if (visibleStepIds.contains(id)) id,
    ];
    final regionHit = selection.regionHit != null && visibleStepIds.contains(selection.regionHit!.stepId)
        ? selection.regionHit
        : null;
    final visibleStrokeSet = scope.strokes.toSet();
    final selectedInk = _showInk
        ? List<EduInkStroke>.unmodifiable([
            for (final stroke in selection.inkStrokes)
              if (visibleStrokeSet.contains(stroke)) stroke,
          ])
        : const <EduInkStroke>[];

    // An unrevealed first card is intentionally absent from the vision
    // payload. Its lasso gesture must still cancel a pending lecture.
    if (_pendingAutoLectureStart && !selection.isEmpty) _interruptLectureForQuestion();
    if (visibleHits.isEmpty && selectedInk.isEmpty) {
      setState(_clearLassoSelection);
      _showNotice('未圈中卡片或手写笔迹，请重新圈选');
      return;
    }
    if (_isPlayerRunning || _pendingAutoLectureStart || _autoPlayNotifier.active) {
      _interruptLectureForQuestion();
    }
    Feel.tick();
    setState(() {
      _circledStepIds = visibleHits.toSet();
      _activeLassoRegion = regionHit;
      _activeLassoPolygon = List<Offset>.unmodifiable(selection.lassoPolygon);
      _activeLassoGesture = selection.gesture;
      _circledInkStrokes = selectedInk;
      _activeLassoZoom = selection.zoom;
      if (!_tabletHandwriteMode) _tool = EduBoardTool.pan;
    });
  }

  void _quoteBlankCanvasInk(int strokeCount) {
    final onQuote = widget.onQuote;
    if (onQuote == null) return;
    Feel.tick();
    final scope = _visibleVisionScope();
    final visibleSteps = scope.doc.steps;
    final activeVisible =
        visibleSteps.where((s) => s.order == _activeIndex).firstOrNull ??
        (visibleSteps.isNotEmpty ? visibleSteps.last : null);
    final buf = StringBuffer('我在白板空白区圈出了一段手写演算（共 $strokeCount 笔），请帮我看看思路对不对：');
    if (activeVisible != null) {
      buf
        ..writeln()
        ..write(activeVisible.quoteExcerpt());
    } else {
      buf
        ..writeln()
        ..write('【白板课题】${scope.doc.title}');
    }
    onQuote(buf.toString());
    setState(_clearLassoSelection);
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  String get _closeTooltip => widget.embedded ? '收起白板' : '返回对话';

  void _handleClose() {
    _stopAutoPlay(stopSpeech: true);
    if (widget.embedded) {
      widget.onClose?.call();
    } else {
      Navigator.of(context).pop();
    }
  }

  List<EduBoardStep> _visibleFollowUpSteps(List<EduBoardStep> targets) {
    final visible = _visibleVisionScope().doc.steps;
    final byId = {for (final step in visible) step.id: step};
    return [for (final target in targets) ?byId[target.id]];
  }

  void _openFollowUpBox(List<EduBoardStep> targets, {String? regionLabel}) {
    final steps = _visibleFollowUpSteps(targets);
    if (steps.isEmpty) return;
    if (_submittingFollowUp || (widget.onFollowUp == null && widget.onQuote == null)) return;
    Feel.tick();
    if (_isPlayerRunning) {
      _interruptLectureForQuestion();
    }
    setState(() {
      _followUpTargetSteps = List.unmodifiable(steps);
      _followUpRegionLabel = regionLabel;
    });
  }

  void _closeFollowUpBox() {
    if (_followUpTargetSteps == null || _submittingFollowUp) return;
    setState(() {
      _followUpTargetSteps = null;
      _followUpRegionLabel = null;
    });
  }

  Future<void> _submitFollowUp(String typed) async {
    final targets = _followUpTargetSteps;
    final region = _followUpRegionLabel;
    if (targets == null || targets.isEmpty || _submittingFollowUp) return;
    // The student may have reset a prediction while the question was open.
    final steps = _visibleFollowUpSteps(targets);
    if (steps.length != targets.length) {
      _showNotice('所选步骤已隐藏，请重新选择');
      return;
    }
    Feel.tick();
    final onFollowUp = widget.onFollowUp;
    if (onFollowUp != null) {
      setState(() {
        _submittingFollowUp = true;
        _awaitingFollowUpLecture = true;
        _followUpBaselineStepIds = {for (final s in _doc.steps) s.id};
      });
      var ok = false;
      try {
        ok = await onFollowUp(
          EduBoardFollowUpRequest(steps: steps, regionLabel: region, question: typed),
        );
      } on Exception {
        // A disconnected transport can throw instead of returning false.
        ok = false;
      } finally {
        if (mounted && identical(targets, _followUpTargetSteps)) {
          setState(() {
            _submittingFollowUp = false;
            if (ok) {
              _followUpTargetSteps = null;
              _followUpRegionLabel = null;
              _clearLassoSelection();
            } else {
              _awaitingFollowUpLecture = false;
              _followUpBaselineStepIds = const {};
            }
          });
          if (!ok) _showNotice('追问发送失败，请重试');
        }
      }
      return;
    }

    setState(() {
      _followUpTargetSteps = null;
      _followUpRegionLabel = null;
      _clearLassoSelection();
    });
    final onQuote = widget.onQuote;
    if (onQuote == null) return;
    final payload = buildEduBoardFollowUpPayload(
      steps: steps,
      regionLabel: region,
      question: typed,
    );
    final excerpts = steps.map((step) => step.quoteExcerpt()).join('\n\n');
    onQuote('${payload.visibleMessage}\n$excerpts');
    if (!widget.embedded) {
      Navigator.of(context).pop();
    }
  }

  String _voiceContext() {
    final rects = {for (final entry in _layout.steps.entries) entry.key: entry.value.rect};
    return buildBoardVoiceContext(
      doc: _doc,
      activeIndex: _activeIndex,
      revealedCount: _revealedCount,
      strokes: _showInk ? _ink.strokes : const <EduInkStroke>[],
      cardRects: rects,
      circledStepIds: _circledStepIds,
      surfaceLabel: _surface.label,
    );
  }

  String _toolHintText(bool narrow) => switch (_tool) {
    EduBoardTool.bluePen || EduBoardTool.redPen => _stylusOnly
        ? (narrow ? '仅笔书写 · 单指可拖' : '防掌触已开：手写笔直接写，单指平滑拖白板')
        : switch (_strokeShape) {
            EduStrokeShape.line => narrow ? '直线标尺吸附' : '直线/下划线标尺吸附 · 双指缩放',
            EduStrokeShape.arrow => narrow ? '手绘箭头模式' : '拖出带笔锋的手绘箭头 · 双指缩放',
            EduStrokeShape.freehand => narrow ? '直接手写演算' : '直接手写演算 · 笔触随速度出锋',
          },
    EduBoardTool.highlighter => narrow ? '荧光高亮公式' : '透底荧光高亮公式 · 双指缩放',
    EduBoardTool.laser => narrow ? '激光指点（自动淡出）' : '拖出红色激光指示尾迹 · 1秒自动淡出不留痕',
    EduBoardTool.eraser => narrow ? '划过笔迹擦除' : '划过笔迹即擦除 · 支持撤销',
    EduBoardTool.lasso => narrow ? '圈选步骤或手写' : '用手指圈出步骤卡片或空白区手写即可截图批改/追问',
    EduBoardTool.pan => '',
  };

  @override
  Widget build(BuildContext context) {
    ref.listen<ReadAloudState>(readAloudProvider, _onReadAloudChanged);
    ref.listen<EduLectureAdvanceMode>(eduBoardAdvanceModeProvider, (_, mode) {
      _player?.setAdvanceMode(mode);
    });
    if (widget.initialSurface == null) {
      ref.listen(eduBoardActiveSurfaceProvider, (_, surface) {
        final next = resolveEduBoardSurface(surface, Theme.of(context).brightness);
        if (next == _surface) return;
        setState(() => _surface = next);
        _notifySurfaceChangedPostFrame(next);
      });
    }
    // Whiteboard/grid paper always pair with light theme & dark status-bar icons;
    // chalkboard pairs with dark theme & light status-bar icons.
    if (_revealedCount == 0) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_assistFailed ? '学习账本写入失败，尚未展开提示或结论。' : '正在记录本次查看…'),
                if (_assistFailed)
                  TextButton(
                    key: const ValueKey('edu-board-retry-reveal'),
                    onPressed: () {
                      setState(() => _assistFailed = false);
                      _scheduleInitialPresentation();
                    },
                    child: const Text('重试'),
                  ),
                TextButton(onPressed: _handleClose, child: Text(_closeTooltip)),
              ],
            ),
          ),
        ),
      );
    }
    final appTheme = Theme.of(context);
    // Keep the board's typography consistent while the controls animate
    // between chalk and paper. Only inherit matching desk colors.
    final base = _surface.isDarkBoard ? _boardDarkTheme : _boardLightTheme;
    final boardTheme = appTheme.extension<EduStudioPalette>() != null && base.brightness == appTheme.brightness
        ? base.copyWith(colorScheme: appTheme.colorScheme, extensions: appTheme.extensions.values)
        : base;
    final overlayStyle = (_surface.isDarkBoard ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: _surface.isDarkBoard ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Theme(
        data: boardTheme,
        child: Builder(builder: _buildBoard),
      ),
    );
  }

  Widget _buildBoard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final readState = ref.watch(readAloudProvider);
    final advanceMode = ref.watch(eduBoardAdvanceModeProvider);
    final stepByStep = advanceMode.pausesAfterStep;
    final pad = MediaQuery.paddingOf(context);
    final topPad = pad.top;
    final bottomPad = pad.bottom;
    final screenWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Use the allocated pane width so embedded split mode adapts to its real column width.
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : screenWidth;
        final narrow = width < 520;
        // During a rail animation the pane can be much narrower than the window.
        // Leave room for both the title and the reveal button at intermediate widths.
        final hasChatRail = widget.embedded && widget.onToggleChatRail != null;
        final textScale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
        final compactTop = width < (hasChatRail ? 760 * textScale : 600);
        final tabletOrWide = width >= 640;
        // A live capsule can occupy 390dp before the title and rail get a turn.
        final callInTitle = _voiceCallActive && width < 1024 * textScale;
        // Leave the chapter strip in place whenever the title can hold the reveal button.
        final tightTitle = compactTop && width < (hasChatRail ? 400 : 360) * textScale;
        final chalk = _surface == EduBoardSurface.chalkboard;

        EduBoardVoiceDock voiceDock({required bool compact}) {
          // A live conversation retains these callbacks across rebuilds and may finish after hang-up.
          final key = _voiceDockKey;
          bool isCurrent() => mounted && identical(_voiceDockKey, key);
          final factory = widget.callConversationFactory;
          return EduBoardVoiceDock(
            key: key,
            boardTitle: _doc.title,
            contextBuilder: () => isCurrent() ? _voiceContext() : '',
            onCues: (cues) {
              if (isCurrent()) _applyCues(cues);
            },
            onBoardUpdated: (reply) {
              if (isCurrent()) _onLiveBoardUpdated(reply);
            },
            onActiveChanged: (on) {
              if (!isCurrent()) return;
              if (on) {
                _pendingSwitchPlayback = _ManualSwitchPlayback.none;
                // A cold-start lecture may still be waiting for the saved writing pace.
                if (_pendingAutoLectureStart) _stopAutoPlay();
                if (_isPlayerRunning || _autoPlayNotifier.active) {
                  _interruptLectureForQuestion();
                }
              }
              if (_voiceCallActive != on) setState(() => _voiceCallActive = on);
            },
            playbackSpeed: readState.playbackRate,
            onPlaybackSpeedChanged: (next) {
              if (!isCurrent()) return;
              _readAloud.setPlaybackRate(next);
              if (_hasPlaybackIntent) {
                _prefetchNextStepFor(_activeIndex);
              }
            },
            conversationFactory: factory == null ? null : () => isCurrent() ? factory() : null,
            controllerFactory: widget.voiceControllerFactory,
            chalk: chalk,
            compact: compact,
          );
        }

    final layout = _layout;
    final follow = _activeFollow;
    final revision = _contentRevision;
    // Batch all measurements from the last frame into the same placement
    // the canvas will paint. Pen moves and camera changes reuse it.
    if (_inkPlacement != (_doc, _revealedCount)) {
      _ink.placeCards({for (final entry in layout.steps.entries) entry.key: entry.value.rect});
      _inkPlacement = (_doc, _revealedCount);
      _inkVersion++;
    }
    final activeStep = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
    final activeColIndex = activeStep.columnIndex;
    final activeReadingPhase = readState.phaseOf(_readIdFor(activeStep));
    final canRevealMore = _revealedCount < _doc.steps.length;
    final revealInStrip = canRevealMore && (tightTitle || callInTitle);
    final hasClosedBook = _hasClosedBookFor(activeStep);
    final canSubmitVision = widget.onSubmitInkVision != null;
    final circledSteps = [
      for (final step in _doc.steps.take(_revealedCount))
        if (_circledStepIds.contains(step.id) && _isStepVisibleForInteraction(step.id)) step,
    ];
    final hasBlankInkSelection = circledSteps.isEmpty && _circledInkStrokes.isNotEmpty;
    final blankInkBounds = hasBlankInkSelection
        ? computeCaptureWorldRect(strokes: _circledInkStrokes, stepRects: const [], padding: 0.0)
        : Rect.zero;

    final studio = theme.extension<EduStudioPalette>();
    final chromeBg = (studio?.card ?? scheme.surface).withValues(alpha: 0.94);
    final chromeBorder = scheme.outlineVariant;
    final chromeFg = scheme.onSurface;
    final chromeSubFg = colors.textTertiary;
    final chromeAccent = scheme.primary;
    final tonalBtnBg = scheme.primaryContainer;
    final tonalBtnFg = scheme.onPrimaryContainer;
    final primaryPillBg = scheme.primary;
    final primaryPillFg = scheme.onPrimary;

    final curtained = _curtainedGate;
    final hideBoardForCurtain = curtained != null;
    final boardStack = Stack(
        fit: StackFit.expand,
        children: [
          // 1. 2D Infinite Canvas
          EduBoardCanvas(
            // A pending stylus tap belongs to its original host and session, even when the document ID is reused.
            key: ValueKey((_doc.id, _restoreGeneration)),
            doc: _doc,
            layout: layout,
            camera: _camera,
            cameraListenable: _cameraNotifier,
            tool: _tool,
            ink: _ink,
            inkVersion: _inkVersion,
            surface: _surface,
            inkWeight: _inkWeight,
            showInk: _showInk,
            strokeShape: _strokeShape,
            stylusOnly: _stylusOnly,
            quickStylusTool: _lastPenTool,
            branchLinks: _effectiveBranchLinks,
            cueOverlayListenable: _cueOverlay,
            teacherCuesGetter: () => _cueOverlay.visibleCues,
            showTeacherCues: _cueOverlay.showCues,
            stepAnchors: _measuredAnchors,
            anchorVersion: _anchorVersion,
            onInteractionContact: (contact, phase) {
              if (mounted && revision == _contentRevision) _onInteractionContact(contact, phase);
            },
            onLiveEdit: (stepId) {
              if (!mounted || revision != _contentRevision) return;
              final player = _player;
              if (player == null || player.currentStepId != stepId) {
                if (_doc.steps.isNotEmpty) {
                  final step = _doc.steps[_activeIndex.clamp(0, _doc.steps.length - 1)];
                  if (step.id == stepId && !_locked(step)) {
                    // Keyboard edits have no pointer-down event to interrupt a pan.
                    _cameraNotifier.stopGlide();
                  }
                }
                if (player == null) _holdStandaloneEdit(stepId);
                return;
              }
              if (!player.onLiveEdit(stepId)) return;
              // Keyboard edits have no pointer-down event to interrupt a pan.
              _cameraNotifier.stopGlide();
              _syncPlayerWriteProgress();
              setState(() {});
            },
            onVisualUsable: _player?.setVisualUsable,
            onInteractiveTouch: () {
              if (_player == null) _finishWritingNow();
            },
            activeStepId: activeStep.id,
            circledStepIds: _circledStepIds,
            activeLassoPolygon: hasBlankInkSelection && _activeLassoGesture == EduLassoGesture.loop
                ? _activeLassoPolygon
                : const [],
            activeLassoHighlightRect:
                hasBlankInkSelection && _activeLassoGesture != EduLassoGesture.loop && blankInkBounds != Rect.zero
                ? blankInkBounds
                : null,
            isStepVisibleForLasso: _isStepVisibleForInteraction,
            unlockedPredictStepIds: _unlockedPredictStepIds,
            onCameraChanged: _cameraNotifier.jumpTo,
            onCameraSettle: (target) => _cameraNotifier.settleTo(
              target,
              this,
              reducedMotion: EduBoardMotion.reduced(context),
            ),
            onPointerInteractionStart: _cameraNotifier.stopGlide,
            onEditShortcut: _handleEditShortcut,
            onLassoCompleted: _handleLassoCompleted,
            onUserMoved: () {
              if (_tool != EduBoardTool.lasso && (_pendingAutoLectureStart || _autoPlayNotifier.active)) {
                _interruptLectureForQuestion();
              }
              if (!_detached || _overview) {
                setState(() {
                  _detached = true;
                  _overview = false;
                });
              }
            },
            onInkChanged: () => setState(() {
              _inkVersion++;
              _reconcileCircledInk();
            }),
            onInkCommitted: () => unawaited(_persistInk()),
            onCardMeasured: (id, h) {
              if (!mounted || revision != _contentRevision) return;
              final prev = _measuredHeights[id];
              if (prev == null || (prev - h).abs() >= 2) {
                setState(() {
                  _measuredHeights[id] = h;
                  _inkPlacement = null;
                });
                // A sibling above the active step can also shift its origin.
                follow.request();
              }
            },
            onLassoHits: (_) {},
            onViewportChanged: (size) {
              if (!mounted) return;
              // Viewport dimensions are a physical canvas property; dropping this
              // callback after a same-frame content revision would leave _viewport
              // permanently desynced from EduBoardCanvas._lastViewport.
              final full = Size(width, constraints.maxHeight.isFinite ? constraints.maxHeight : size.height);
              final resized = full != _fullViewport;
              setState(() {
                _viewport = size;
                _fullViewport = full;
              });
              if (resized) {
                _focusStep(_activeIndex, instant: true);
              } else if (_doc.steps.isNotEmpty) {
                _activeFollow.request();
              }
            },
            cardBuilder: (context, step, active) {
              final response = step.activePrediction != null
                  ? _unlockedPredictions[step.id] ?? EduPredictResponse()
                  : null;
              return EduBoardCard(
                step: step,
                hostScope: _archive.hostScope,
                sessionId: widget.study?.sessionId,
                boardId: _doc.id,
                scratchpadController: () => _scratchpads.putIfAbsent(step.id, EduInkController.new),
                active: active,
                surface: _surface,
                explainingPrediction: _player?.currentStepId == step.id &&
                    _player?.segment == EduStepNarrationSegment.explanation,
                lecturePaused: (_player?.hasCheckpoint ?? false) || _player?.phase == EduPlayerPhase.paused,
                writeProgressListenable: _cardProgressFor(step.id),
                visualFrames: _player?.currentStepId == step.id ? _visualFrames : null,
                beatTimeline: step.id == _playerWriteStepId ? _beatTimeline : null,
                readingPhase: readState.phaseOf(_readIdFor(step)),
                contentRevision: revision,
                onVisualAnchorsMeasured: active ? follow.measure : null,
                onAnchorsMeasured: (anchors) {
                  if (!mounted || revision != _contentRevision) return;
                  setState(() {
                    _measuredAnchors[step.id] = anchors;
                    _anchorVersion++;
                  });
                },
                onSelect: () {
                  if (_detached && _activeIndex == step.order) _returnToActiveStep();
                  if (_isStepWriting(step.id)) {
                    _finishWritingNow();
                    if (_activeIndex == step.order) return;
                  }
                  if (_activeIndex != step.order) {
                    _switchStepManually(step.order, replayWriting: false);
                    return;
                  }
                  if (!_predictionOwnsLecture) _stopAutoPlay(stopSpeech: _autoPlayNotifier.active || _isPlayerRunning);
                },
                onReadStep: () => _toggleStepRead(step),
                onAskStep: (widget.onFollowUp == null && widget.onQuote == null)
                    ? null
                    : () => _openFollowUpBox([step]),
                onScratchpadSubmit: canSubmitVision
                    ? (strokes, size) => unawaited(
                          _submitInkVision(
                            targetStepIds: {step.id},
                            overrideStrokes: strokes,
                            scratchpadSize: size,
                          ),
                        )
                    : null,
                onLabInteraction: widget.onLabInteraction,
                predictResponse: response,
                onPredictUnlockedChanged: response == null
                    ? null
                    : (unlocked) {
                        if (!mounted || revision != _contentRevision) return;
                        _changePrediction(step, response, unlocked);
                      },
                onOpenClosedBook: _hasClosedBookFor(step) ? () => unawaited(_openClosedBook(step)) : null,
                onOpenSource: (snippet) => _openSource(step, snippet),
              );
            },
          ),

          // 2. Top chrome bar (minimal in Tablet Handwriting Mode; full with chapters & voice dock otherwise)
          Positioned(
            top: topPad + 6,
            left: 10,
            right: 10,
            child: _tabletHandwriteMode
                ? Builder(
                    builder: (context) {
                      final closeBtn = _CircleGlassKey(
                        key: const ValueKey('edu-board-close'),
                        icon: widget.embedded ? AppIcons.close : AppIcons.back,
                        tooltip: _closeTooltip,
                        size: 38,
                        bg: chromeBg,
                        border: chromeBorder,
                        fg: chromeFg,
                        onTap: _handleClose,
                      );
                      final exitHandwriteBtn = InkWell(
                        key: const ValueKey('edu-board-tablet-handwrite'),
                        onTap: _toggleTabletHandwriteMode,
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: chromeBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: chromeAccent),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(AppIcons.rename, size: 15, color: chromeAccent),
                              const SizedBox(width: 6),
                              Text(
                                !tabletOrWide
                                    ? '退出手写'
                                    : width < 960
                                    ? '手写中（退出）'
                                    : '平板手写中${_stylusOnly ? ' · 防掌触' : ''}（点此退出）',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: chromeFg,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      final clearCuesBtn = ValueListenableBuilder<int>(
                        valueListenable: _cueCountNotifier,
                        builder: (context, cueCount, _) {
                          if (cueCount <= 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: _InlinePillChip(
                              key: const ValueKey('edu-board-clear-cues'),
                              label: width < 960 ? '清批注($cueCount)' : '清除老师批注 ($cueCount)',
                              selected: false,
                              accent: chromeAccent,
                              fg: chromeFg,
                              border: chromeBorder,
                              onTap: () {
                                Feel.tick();
                                _clearActiveCues(showNotice: true);
                              },
                            ),
                          );
                        },
                      );
                      final surfaceBtn = Tooltip(
                        message: '切换纸面（暖白板 / 方格纸 / 黑板）',
                        child: InkWell(
                          key: const ValueKey('side-surface'),
                          onTap: _cycleSurface,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            height: 36,
                            width: width >= 960 ? 84 : null,
                            padding: EdgeInsets.symmetric(horizontal: width < 960 ? 8 : 10),
                            decoration: BoxDecoration(
                              color: chromeBg,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: chromeBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: switch (_surface) {
                                      EduBoardSurface.whiteboard => const Color(0xFFF3EFE6),
                                      EduBoardSurface.gridPaper => const Color(0xFFD6E6FA),
                                      EduBoardSurface.chalkboard => scheme.primaryContainer,
                                    },
                                    border: Border.all(color: chromeAccent, width: 1.2),
                                  ),
                                ),
                                if (width >= 960) ...[
                                  const SizedBox(width: 5),
                                  Text(
                                    _surface.label,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: chromeFg,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                      final railToggleBtn = hasChatRail
                          ? EduBoardRailTogglePill(
                              collapsed: widget.chatRailCollapsed,
                              hasUnread: widget.hasUnreadChat,
                              compact: width < 720,
                              bg: chromeBg,
                              border: chromeBorder,
                              fg: chromeFg,
                              accent: chromeAccent,
                              chalk: chalk,
                              pulseHint: widget.showChatRailHint,
                              onTap: () {
                                Feel.tick();
                                widget.onDismissChatRailHint?.call();
                                widget.onToggleChatRail!.call();
                              },
                            )
                          : null;

                      if (width < 520) {
                        // Narrow portrait / split handwrite view: give voice call controls
                        // their own full-width row clear of the side pen case so 320dp
                        // rotations never collapse hang-up or mute controls to 0 width.
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                closeBtn,
                                const SizedBox(width: 6),
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        exitHandwriteBtn,
                                        clearCuesBtn,
                                        const SizedBox(width: 6),
                                        surfaceBtn,
                                      ],
                                    ),
                                  ),
                                ),
                                if (railToggleBtn != null) ...[
                                  const SizedBox(width: 6),
                                  railToggleBtn,
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Padding(
                              padding: EdgeInsets.only(
                                left: _penCaseOnRight ? 0 : 62,
                                right: _penCaseOnRight ? 62 : 0,
                              ),
                              child: Align(
                                alignment: Alignment.topRight,
                                child: voiceDock(compact: true),
                              ),
                            ),
                          ],
                        );
                      }

                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          closeBtn,
                          const SizedBox(width: 8),
                          exitHandwriteBtn,
                          clearCuesBtn,
                          const SizedBox(width: 6),
                          surfaceBtn,
                          const SizedBox(width: 8),
                          Expanded(
                            child: Align(
                              alignment: Alignment.topRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    child: voiceDock(compact: width < 760),
                                  ),
                                  // The compact rail toggle and its gap already reserve 42dp of the pen case column.
                                  if (_penCaseOnRight && _voiceCallActive) SizedBox(width: hasChatRail ? 20 : 62),
                                  if (railToggleBtn != null) ...[
                                    const SizedBox(width: 6),
                                    railToggleBtn,
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _CircleGlassKey(
                            key: const ValueKey('edu-board-close'),
                            icon: widget.embedded ? AppIcons.close : AppIcons.back,
                            tooltip: _closeTooltip,
                            size: compactTop ? 36 : 42,
                            bg: chromeBg,
                            border: chromeBorder,
                            fg: chromeFg,
                            onTap: _handleClose,
                          ),
                          const SizedBox(width: 6),
                          if (callInTitle)
                            Expanded(
                              child: voiceDock(compact: true),
                            )
                          else ...[
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(21),
                                child: Container(
                                  constraints: BoxConstraints(minHeight: compactTop ? 36 : 42),
                                  decoration: BoxDecoration(
                                    color: chromeBg,
                                    borderRadius: BorderRadius.circular(21),
                                    border: Border.all(color: chromeBorder),
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: width < 360 ? 6 : (compactTop ? 10 : 14),
                                          vertical: compactTop ? 4 : 5,
                                        ),
                                        child: LayoutBuilder(
                                          builder: (context, titleBox) {
                                            final scale = MediaQuery.textScalerOf(context).scale(1.0);
                                            final showCompactCounter = !compactTop || titleBox.maxWidth >= 72 * scale;
                                            final showInlineReveal = canRevealMore && !revealInStrip;
                                            return Row(
                                              children: [
                                                Expanded(
                                                  child: compactTop
                                                      ? Row(
                                                          children: [
                                                            Expanded(
                                                              child: Text(
                                                                _doc.title,
                                                                maxLines: 1,
                                                                overflow: TextOverflow.ellipsis,
                                                                style: theme.textTheme.labelMedium?.copyWith(
                                                                  color: chromeFg,
                                                                  fontWeight: FontWeight.w700,
                                                                ),
                                                              ),
                                                            ),
                                                            if (showCompactCounter) ...[
                                                              const SizedBox(width: 4),
                                                              Text(
                                                                '${_activeIndex + 1}/${_doc.steps.length}',
                                                                style: AppType.tabular(
                                                                  theme.textTheme.labelSmall!.copyWith(
                                                                    color: chromeSubFg,
                                                                    fontSize: 10.5,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ],
                                                        )
                                                      : Column(
                                                          mainAxisSize: MainAxisSize.min,
                                                          mainAxisAlignment: MainAxisAlignment.center,
                                                          crossAxisAlignment: CrossAxisAlignment.start,
                                                          children: [
                                                            Text(
                                                              _doc.title,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: theme.textTheme.titleSmall?.copyWith(
                                                                color: chromeFg,
                                                                fontWeight: FontWeight.w600,
                                                              ),
                                                            ),
                                                            Text(
                                                              '${_isTutorial ? '教程示例 · ' : ''}第 ${_activeIndex + 1} / ${_doc.steps.length} 步'
                                                              '${canRevealMore ? '（已展示 $_revealedCount 步）' : ''}',
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: AppType.tabular(
                                                                theme.textTheme.labelSmall!.copyWith(color: chromeSubFg),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                ),
                                                if (showInlineReveal) ...[
                                                  const SizedBox(width: 4),
                                                  InkWell(
                                                    key: const ValueKey('edu-board-reveal-all'),
                                                    onTap: _revealAll,
                                                    borderRadius: BorderRadius.circular(10),
                                                    child: Padding(
                                                      padding: EdgeInsets.symmetric(
                                                        horizontal: compactTop ? 4 : 8,
                                                        vertical: 3,
                                                      ),
                                                      child: Text(
                                                        compactTop ? '全展' : '全部展开',
                                                        style: theme.textTheme.labelSmall?.copyWith(
                                                          color: chromeAccent,
                                                          fontWeight: FontWeight.w700,
                                                          fontSize: compactTop ? 11 : null,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        height: 2,
                                        child: FractionallySizedBox(
                                          alignment: Alignment.centerLeft,
                                          widthFactor: ((_activeIndex + 1) / _doc.steps.length).clamp(0.0, 1.0),
                                          child: ColoredBox(color: chromeAccent.withValues(alpha: 0.72)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (tabletOrWide) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: '开启平板手写专注模式（侧边笔盒 + 防掌触 + 最大书写区）',
                              child: InkWell(
                                key: const ValueKey('edu-board-tablet-handwrite'),
                                onTap: _toggleTabletHandwriteMode,
                                borderRadius: BorderRadius.circular(11),
                                child: Container(
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  decoration: BoxDecoration(
                                    color: chromeBg,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: chromeBorder),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(AppIcons.rename, size: 15, color: chromeAccent),
                                      const SizedBox(width: 5),
                                      Text(
                                        '平板手写',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: chromeFg,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (!callInTitle) ...[
                            const SizedBox(width: 5),
                            // Embedded Full-Duplex Voice Lecture Capsule + Playback Speed (0.8×–1.5×)
                            voiceDock(compact: compactTop),
                          ],
                          const SizedBox(width: 5),
                          // Board surface switcher: 暖白板 / 方格纸 / 黑板
                          Tooltip(
                            message: '切换纸面（暖白板 / 方格纸 / 黑板）',
                            child: InkWell(
                              key: const ValueKey('edu-board-surface'),
                              onTap: _cycleSurface,
                              borderRadius: BorderRadius.circular(11),
                              child: Container(
                                height: compactTop ? 32 : 36,
                                width: compactTop ? null : 84,
                                padding: EdgeInsets.symmetric(horizontal: compactTop ? 7 : 10),
                                decoration: BoxDecoration(
                                  color: chromeBg,
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: chromeBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: switch (_surface) {
                                          EduBoardSurface.whiteboard => const Color(0xFFF3EFE6),
                                          EduBoardSurface.gridPaper => const Color(0xFFD6E6FA),
                                          EduBoardSurface.chalkboard => scheme.primaryContainer,
                                        },
                                        border: Border.all(color: chromeAccent, width: 1.2),
                                      ),
                                    ),
                                    if (!compactTop) ...[
                                      const SizedBox(width: 5),
                                      Text(
                                        _surface.label,
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: chromeFg,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (!callInTitle) ...[
                            const SizedBox(width: 5),
                            // Compact Study-Sheet Exporter (Markdown & Print-ready HTML)
                            Tooltip(
                              message: '导出学习单（Markdown / 可打印 HTML）',
                              child: InkWell(
                                key: const ValueKey('edu-board-export'),
                                onTap: () => unawaited(_showExportSheet(context)),
                                borderRadius: BorderRadius.circular(11),
                                child: Container(
                                  width: compactTop ? 32 : 36,
                                  height: compactTop ? 32 : 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: chromeBg,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: chromeBorder),
                                  ),
                                  child: Icon(AppIcons.share, size: 15, color: chromeFg),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            EduBoardMinimap(
                              layout: layout,
                              camera: _camera,
                              cameraListenable: _cameraNotifier,
                              viewport: _viewport,
                              activeStepId: activeStep.id,
                              compact: compactTop,
                              surface: _surface,
                              onTap: _toggleOverview,
                            ),
                          ],
                          if (hasChatRail) ...[
                            const SizedBox(width: 5),
                            EduBoardRailTogglePill(
                              collapsed: widget.chatRailCollapsed,
                              hasUnread: widget.hasUnreadChat,
                              compact: compactTop,
                              bg: chromeBg,
                              border: chromeBorder,
                              fg: chromeFg,
                              accent: chromeAccent,
                              chalk: chalk,
                              pulseHint: widget.showChatRailHint,
                              onTap: () {
                                Feel.tick();
                                widget.onDismissChatRailHint?.call();
                                widget.onToggleChatRail!.call();
                              },
                            ),
                          ],
                        ],
                      ),
                      // Clickable chapter strip + closed-book gate pill + teacher cue clear chip
                      ValueListenableBuilder<int>(
                        valueListenable: _cueCountNotifier,
                        builder: (context, cueCount, _) {
                          final showSub = !_overview && (_hasChapters || cueCount > 0 || hasClosedBook);
                          if (!showSub && !revealInStrip) return const SizedBox.shrink();
                          final chapterCount = showSub && _hasChapters ? _doc.columns.length : 0;
                          final items = <Widget>[
                            if (revealInStrip)
                              _InlinePillChip(
                                key: const ValueKey('edu-board-reveal-all'),
                                label: '全部展开',
                                selected: true,
                                accent: chromeAccent,
                                fg: chromeFg,
                                border: chromeBorder,
                                onTap: _revealAll,
                              ),
                            for (var idx = 0; idx < chapterCount; idx++)
                              Builder(
                                builder: (context) {
                                  final col = _doc.columns[idx];
                                  final selected = idx == activeColIndex;
                                  final unlocked = col.steps.isNotEmpty && col.steps.first.order < _revealedCount;
                                  return InkWell(
                                    key: ValueKey('edu-board-chapter-$idx'),
                                    onTap: () => _jumpToColumn(idx),
                                    borderRadius: BorderRadius.circular(999),
                                    child: Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: narrow ? 9 : 10,
                                        vertical: narrow ? 2 : 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: selected ? chromeAccent.withValues(alpha: chalk ? 0.24 : 0.14) : chromeBg,
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: selected ? chromeAccent : chromeBorder.withValues(alpha: 0.75),
                                        ),
                                      ),
                                      child: Text(
                                        unlocked || widget.study == null ? col.title : '第 ${idx + 1} 栏',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          fontSize: narrow ? 11 : null,
                                          color: selected
                                              ? chromeAccent
                                              : unlocked
                                              ? chromeFg
                                              : chromeSubFg,
                                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            if (showSub && hasClosedBook)
                              InkWell(
                                key: const ValueKey('edu-board-closed-book'),
                                onTap: () => unawaited(_openClosedBook(activeStep)),
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: chromeAccent.withValues(alpha: chalk ? 0.24 : 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: chromeAccent.withValues(alpha: 0.65)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(AppIcons.verified, size: 12, color: chromeAccent),
                                      const SizedBox(width: 4),
                                      Text(
                                        '闭卷自测',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          fontSize: narrow ? 10.5 : null,
                                          color: chromeAccent,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (showSub && cueCount > 0)
                              InkWell(
                                key: const ValueKey('edu-board-clear-cues'),
                                onTap: () {
                                  Feel.tick();
                                  _clearActiveCues(showNotice: true);
                                },
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE03E2D).withValues(alpha: chalk ? 0.24 : 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: const Color(0xFFE03E2D).withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Text(
                                    '清除老师批注 ($cueCount)',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: narrow ? 10.5 : null,
                                      color: chalk ? const Color(0xFFFF9080) : const Color(0xFFD9402B),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ];
                          return Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: SizedBox(
                              key: const ValueKey('edu-board-chapters'),
                              height: revealInStrip ? 36 : (narrow ? 24 : 26),
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: items.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 6),
                                itemBuilder: (_, i) => items[i],
                              ),
                            ),
                          );
                        },
                      ),
                      if (widget.isStreaming)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              key: const ValueKey('edu-board-streaming-pill'),
                              constraints: BoxConstraints(maxWidth: math.min(width - 24, 340)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: chromeBg,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: chromeAccent.withValues(alpha: 0.55)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: chromeAccent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      '正在边写边讲…'
                                      '${widget.study == null && widget.pendingStepTitle != null && widget.pendingStepTitle!.trim().isNotEmpty ? ' ${widget.pendingStepTitle!.trim()}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: chromeFg,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),

          // 2.3 First-time elastic hint bubble anchored directly beneath the top-right rail toggle pill
          if (hasChatRail)
            Positioned(
              top: topPad + 45,
              right: 10,
              child: EduBoardRailHintBubble(
                visible: widget.showChatRailHint && widget.chatRailCollapsed,
                bg: chromeBg,
                fg: chromeFg,
                accent: chromeAccent,
                chalk: chalk,
                onTap: () {
                  Feel.tick();
                  widget.onDismissChatRailHint?.call();
                  widget.onToggleChatRail!.call();
                },
                onDismiss: () => widget.onDismissChatRailHint?.call(),
              ),
            ),

          // 2.4 Transient top-center notice (teacher marks cleared / undo / redo / eraser toggle)
          Positioned(
            left: 0,
            right: 0,
            top: topPad + (_tabletHandwriteMode ? 50 : 96),
            child: IgnorePointer(
              child: Center(
                child: AnimatedSwitcher(
                  duration: EduBoardMotion.of(context, EduBoardMotion.toastIn),
                  reverseDuration: EduBoardMotion.of(context, EduBoardMotion.toastOut),
                  switchInCurve: EduBoardMotion.toastInCurve,
                  switchOutCurve: EduBoardMotion.toastOutCurve,
                  transitionBuilder: (child, animation) {
                    if (EduBoardMotion.reduced(context)) return child;
                    return FadeTransition(
                      opacity: animation,
                      child: AnimatedBuilder(
                        animation: animation,
                        builder: (context, inner) => Transform.translate(
                          offset: Offset(0, -(1.0 - animation.value) * EduBoardMotion.toastSlideOffset),
                          child: inner,
                        ),
                        child: child,
                      ),
                    );
                  },
                  child: _cueClearNotice == null
                      ? const SizedBox.shrink(key: ValueKey('edu-board-notice-empty'))
                      : Container(
                          key: ValueKey('edu-board-notice-$_cueClearNotice'),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: chromeBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: chromeBorder),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 12,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Text(
                            _cueClearNotice!,
                            key: const ValueKey('edu-board-notice'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: chromeFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),

          // 2.5 Left/Right-Hand Floating Side Pen Case (Tablet Handwriting Focus Mode!)
          if (_tabletHandwriteMode)
            AnimatedPositioned(
              duration: EduBoardMotion.of(context, EduBoardMotion.penCaseFlip),
              curve: EduBoardMotion.penCaseFlipCurve,
              left: _penCaseOnRight ? math.max(12.0, width - 64.0) : 12.0,
              top: topPad + 66,
              bottom: bottomPad + 54,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: EduBoardMotion.of(context, EduBoardMotion.penCaseSlide),
                curve: EduBoardMotion.penCaseSlideCurve,
                builder: (context, t, child) {
                  if (EduBoardMotion.reduced(context)) return child!;
                  final dir = _penCaseOnRight ? 1.0 : -1.0;
                  return Opacity(
                    opacity: t.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(dir * (1.0 - t) * EduBoardMotion.penCaseSlideOffset, 0),
                      child: child,
                    ),
                  );
                },
                child: Center(
                  child: Container(
                    key: const ValueKey('edu-board-side-pencase'),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  decoration: BoxDecoration(
                    color: chromeBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: chromeBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.10),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SideToolIcon(
                          key: const ValueKey('side-tool-blue'),
                          icon: AppIcons.edit,
                          tooltip: chalk ? '蓝粉笔' : '蓝笔',
                          tint: chalk ? const Color(0xFF7FD0FF) : const Color(0xFF2754C9),
                          selected: _tool == EduBoardTool.bluePen,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.bluePen),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-red'),
                          icon: AppIcons.edit,
                          tooltip: chalk ? '红粉笔' : '红笔',
                          tint: chalk ? const Color(0xFFFF9080) : const Color(0xFFDB4B37),
                          selected: _tool == EduBoardTool.redPen,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.redPen),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-highlighter'),
                          icon: AppIcons.tip,
                          tooltip: '荧光笔',
                          tint: const Color(0xFFD97706),
                          selected: _tool == EduBoardTool.highlighter,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.highlighter),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-laser'),
                          icon: AppIcons.featured,
                          tooltip: '红色激光指示笔',
                          tint: const Color(0xFFFF3B30),
                          selected: _tool == EduBoardTool.laser,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.laser),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-eraser'),
                          icon: AppIcons.clearAll,
                          tooltip: '橡皮擦',
                          selected: _tool == EduBoardTool.eraser,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.eraser),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-lasso'),
                          icon: AppIcons.quote,
                          tooltip: '圈选追问',
                          selected: _tool == EduBoardTool.lasso,
                          defaultFg: chromeFg,
                          onTap: () => _selectTool(EduBoardTool.lasso),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Container(width: 22, height: 1, color: chromeBorder),
                        ),
                        // 3 nib weight dots
                        for (final w in EduInkWeight.values)
                          InkWell(
                            key: ValueKey('side-weight-${w.name}'),
                            onTap: () {
                              Feel.tick();
                              setState(() => _inkWeight = w);
                            },
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              width: 28,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _inkWeight == w ? chromeAccent.withValues(alpha: 0.18) : null,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Container(
                                width: switch (w) {
                                  EduInkWeight.fine => 5,
                                  EduInkWeight.medium => 8,
                                  EduInkWeight.bold => 11.5,
                                },
                                height: switch (w) {
                                  EduInkWeight.fine => 5,
                                  EduInkWeight.medium => 8,
                                  EduInkWeight.bold => 11.5,
                                },
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _inkWeight == w ? chromeAccent : chromeSubFg,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 4),
                        _InlinePillChip(
                          key: const ValueKey('side-stroke-shape'),
                          label: _strokeShape.label,
                          selected: _strokeShape != EduStrokeShape.freehand,
                          accent: chromeAccent,
                          fg: chromeFg,
                          border: chromeBorder,
                          onTap: () {
                            Feel.tick();
                            setState(() => _strokeShape = _strokeShape.next());
                          },
                        ),
                        const SizedBox(height: 4),
                        _InlinePillChip(
                          key: const ValueKey('side-stylus-only'),
                          label: '仅笔',
                          selected: _stylusOnly,
                          accent: chromeAccent,
                          fg: chromeFg,
                          border: chromeBorder,
                          onTap: () {
                            Feel.tick();
                            setState(() => _stylusOnly = !_stylusOnly);
                          },
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Container(width: 22, height: 1, color: chromeBorder),
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-undo'),
                          icon: AppIcons.skipBack,
                          tooltip: '撤销',
                          selected: false,
                          defaultFg: _ink.canUndo ? chromeFg : chromeFg.withValues(alpha: 0.28),
                          onTap: _ink.canUndo
                              ? () {
                                  if (_ink.undo()) {
                                    setState(() {
                                      _inkVersion++;
                                      _reconcileCircledInk();
                                    });
                                    unawaited(_persistInk());
                                  }
                                }
                              : () {},
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-tool-redo'),
                          icon: AppIcons.retry,
                          tooltip: '重做',
                          selected: false,
                          defaultFg: _ink.canRedo ? chromeFg : chromeFg.withValues(alpha: 0.28),
                          onTap: _ink.canRedo
                              ? () {
                                  if (_ink.redo()) {
                                    setState(() {
                                      _inkVersion++;
                                      _reconcileCircledInk();
                                    });
                                    unawaited(_persistInk());
                                  }
                                }
                              : () {},
                        ),
                        _SideToolIcon(
                          icon: AppIcons.fullscreen,
                          tooltip: '全览白板',
                          selected: _overview,
                          defaultFg: chromeFg,
                          onTap: _toggleOverview,
                        ),
                        _SideToolIcon(
                          key: const ValueKey('side-dock-flip'),
                          icon: AppIcons.swap,
                          tooltip: _penCaseOnRight ? '移至左侧（右手握笔推荐）' : '移至右侧（左手握笔推荐）',
                          selected: false,
                          defaultFg: chromeSubFg,
                          onTap: () {
                            Feel.tick();
                            setState(() => _penCaseOnRight = !_penCaseOnRight);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ),

          // 2.6 Minimal floating bottom-center Step Navigator in Tablet Handwriting Mode
          if (_tabletHandwriteMode && _doc.steps.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomPad + 12,
              child: Center(
                child: Container(
                  key: const ValueKey('edu-board-handwrite-stepper'),
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: chromeBg,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: chromeBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SmallIconKey(
                        key: const ValueKey('handwrite-prev'),
                        icon: AppIcons.back,
                        tooltip: '上一步',
                        fg: chromeFg,
                        accent: chromeAccent,
                        onTap: _activeIndex > 0 ? () => _switchStepManually(_activeIndex - 1) : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '第 ${_activeIndex + 1} / ${_doc.steps.length} 步',
                          style: AppType.tabular(
                            theme.textTheme.labelSmall!.copyWith(
                              color: chromeFg,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      _SmallIconKey(
                        key: const ValueKey('handwrite-next'),
                        icon: AppIcons.forward,
                        tooltip: _activeIndex + 1 < _revealedCount ? '下一步' : '揭示下一步',
                        fg: chromeFg,
                        accent: chromeAccent,
                        onTap: _activeIndex + 1 < _doc.steps.length
                            ? () => _switchStepManually(_activeIndex + 1)
                            : null,
                      ),
                      _SmallIconKey(
                        key: const ValueKey('handwrite-replay'),
                        icon: AppIcons.replay,
                        tooltip: '重播板书与老师批注',
                        fg: chromeFg,
                        accent: chromeAccent,
                        onTap: _replayCurrentStep,
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // 3. Floating Circle-to-Ask bar & Back-to-step pill
          Positioned(
            left: _tabletHandwriteMode && !_penCaseOnRight ? 72 : 10,
            right: _tabletHandwriteMode && _penCaseOnRight ? 72 : 10,
            bottom: bottomPad + (_tabletHandwriteMode ? 56 : 114),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (circledSteps.isNotEmpty || hasBlankInkSelection)
                  Align(
                    alignment: Alignment.center,
                    child: Container(
                      key: const ValueKey('edu-board-lasso-bar'),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: chromeBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: chromeAccent),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            hasBlankInkSelection
                                ? '已圈选：手写演算（${_circledInkStrokes.length} 笔）'
                                : '已圈选：${circledSteps.map((s) => '第${s.order + 1}步').join('、')}'
                                      '${_activeLassoRegion != null && _activeLassoRegion!.target != EduCueTarget.card ? ' · ${_lassoTargetLabel(_activeLassoRegion!.target)}' : ''}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: chromeFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (canSubmitVision)
                            FilledButton.icon(
                              key: const ValueKey('edu-board-lasso-vision'),
                              style: FilledButton.styleFrom(
                                backgroundColor: primaryPillBg,
                                foregroundColor: primaryPillFg,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              ),
                              onPressed: () => unawaited(
                                _submitInkVision(
                                  targetStepIds: hasBlankInkSelection
                                      ? const {}
                                      : {for (final s in circledSteps) s.id},
                                  lassoPolygon: _activeLassoPolygon,
                                  lassoGesture: _activeLassoGesture,
                                  lassoZoom: _activeLassoZoom,
                                  fromLasso: true,
                                ),
                              ),
                              icon: const Icon(AppIcons.camera, size: 15),
                              label: Text(hasBlankInkSelection ? '截图批改手写' : '截图批改'),
                            ),
                          if (widget.onQuote != null || (!hasBlankInkSelection && widget.onFollowUp != null))
                            FilledButton.tonalIcon(
                              key: const ValueKey('edu-board-lasso-followup'),
                              style: FilledButton.styleFrom(
                                backgroundColor: tonalBtnBg,
                                foregroundColor: tonalBtnFg,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              ),
                              onPressed: hasBlankInkSelection
                                  ? () => _quoteBlankCanvasInk(_circledInkStrokes.length)
                                  : () {
                                      final region =
                                          _activeLassoRegion != null &&
                                              _activeLassoRegion!.target != EduCueTarget.card
                                          ? _lassoTargetLabel(_activeLassoRegion!.target)
                                          : null;
                                      _openFollowUpBox(circledSteps, regionLabel: region);
                                    },
                              icon: const Icon(AppIcons.quote, size: 15),
                              label: Text(hasBlankInkSelection ? '带入草稿追问' : '追问'),
                            ),
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: chromeSubFg,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => setState(_clearLassoSelection),
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_awaitingFollowUpLecture)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      key: const ValueKey('edu-board-followup-waiting'),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: chromeBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: chromeAccent.withValues(alpha: 0.45)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2, color: chromeAccent),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '正在准备追问讲解…',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: chromeFg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () => setState(() {
                              _awaitingFollowUpLecture = false;
                              _followUpBaselineStepIds = const {};
                            }),
                            borderRadius: BorderRadius.circular(10),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(AppIcons.close, size: 13, color: chromeSubFg),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_player?.interactionHeld ?? follow.standaloneHeld)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ActionChip(
                      key: const ValueKey('edu-board-continue-interaction'),
                      avatar: const Icon(AppIcons.play, size: 16),
                      label: const Text('试完继续'),
                      onPressed: _continueFromInteractionHold,
                    ),
                  ),
                // Hide checkpoint resume while voice call owns narration so users do not tap a dead button.
                if (!_voiceCallActive && _player != null && _player!.hasCheckpoint)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('edu-board-resume-checkpoint'),
                      style: FilledButton.styleFrom(
                        backgroundColor: chalk
                            ? const Color(0xFF42351A).withValues(alpha: 0.94)
                            : const Color(0xFFFEF3C7),
                        foregroundColor: chalk ? const Color(0xFFFCD34D) : const Color(0xFF92400E),
                        side: BorderSide(
                          color: (chalk ? const Color(0xFFFCD34D) : const Color(0xFFD97706)).withValues(alpha: 0.55),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _resumeLectureFromCheckpoint,
                      icon: const Icon(AppIcons.play, size: 14),
                      label: Text(
                        '主线已暂停 · 继续第 ${_player!.breakStack.last.stepOrder + 1} 步'
                        '${_player!.breakStack.length > 1 ? ' (${_player!.breakStack.length})' : ''}',
                      ),
                    ),
                  ),
                if (_detached)
                  FilledButton.icon(
                    key: const ValueKey('edu-board-return-live'),
                    style: FilledButton.styleFrom(
                      backgroundColor: primaryPillBg,
                      foregroundColor: primaryPillFg,
                      side: chalk ? BorderSide(color: chromeAccent.withValues(alpha: 0.45)) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _returnToActiveStep,
                    icon: const Icon(AppIcons.fullscreen, size: 15),
                    label: const Text('回到当前步骤'),
                  ),
              ],
            ),
          ),

          // 4. Bottom Dock (hidden in Tablet Handwriting Mode so writing canvas reaches ~92%!)
          if (!_tabletHandwriteMode)
            Positioned(
              left: 10,
              right: 10,
              bottom: bottomPad + 8,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isInkOrLasso)
                    Container(
                      key: const ValueKey('edu-board-tool-hint'),
                      padding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: chromeBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: chromeBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          if (_tool == EduBoardTool.bluePen ||
                              _tool == EduBoardTool.redPen ||
                              _tool == EduBoardTool.highlighter) ...[
                            for (final w in EduInkWeight.values)
                              InkWell(
                                key: ValueKey('ink-weight-${w.name}'),
                                onTap: () {
                                  Feel.tick();
                                  setState(() => _inkWeight = w);
                                },
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _inkWeight == w ? chromeAccent.withValues(alpha: 0.18) : null,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Container(
                                    width: switch (w) {
                                      EduInkWeight.fine => 5,
                                      EduInkWeight.medium => 8,
                                      EduInkWeight.bold => 11.5,
                                    },
                                    height: switch (w) {
                                      EduInkWeight.fine => 5,
                                      EduInkWeight.medium => 8,
                                      EduInkWeight.bold => 11.5,
                                    },
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _inkWeight == w ? chromeAccent : chromeSubFg,
                                    ),
                                  ),
                                ),
                              ),
                            const SizedBox(width: 4),
                            _InlinePillChip(
                              key: const ValueKey('ink-stroke-shape'),
                              label: _strokeShape.label,
                              selected: _strokeShape != EduStrokeShape.freehand,
                              accent: chromeAccent,
                              fg: chromeFg,
                              border: chromeBorder,
                              onTap: () {
                                Feel.tick();
                                setState(() => _strokeShape = _strokeShape.next());
                              },
                            ),
                            if (!narrow) ...[
                              const SizedBox(width: 4),
                              _InlinePillChip(
                                key: const ValueKey('ink-stylus-only'),
                                label: '仅笔',
                                selected: _stylusOnly,
                                accent: chromeAccent,
                                fg: chromeFg,
                                border: chromeBorder,
                                onTap: () {
                                  Feel.tick();
                                  setState(() => _stylusOnly = !_stylusOnly);
                                },
                              ),
                            ],
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              _toolHintText(narrow),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(color: chromeSubFg),
                            ),
                          ),
                          if (_ink.strokes.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            _InlinePillChip(
                              key: const ValueKey('tool-toggle-ink'),
                              label: _showInk ? '隐迹' : '显迹',
                              selected: !_showInk,
                              accent: chromeAccent,
                              fg: chromeFg,
                              border: chromeBorder,
                              onTap: () {
                                Feel.tick();
                                setState(() {
                                  _showInk = !_showInk;
                                  if (!_showInk) _reconcileCircledInk();
                                });
                              },
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              key: const ValueKey('tool-clear-ink'),
                              onTap: () {
                                Feel.tick();
                                if (_ink.clearAll()) {
                                  setState(() {
                                    _inkVersion++;
                                    _reconcileCircledInk();
                                  });
                                  unawaited(_persistInk());
                                }
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Text(
                                  '清空',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: chalk ? const Color(0xFFFF9080) : const Color(0xFFDB4B37),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 4),
                          FilledButton.tonal(
                            key: const ValueKey('tool-finish-ink'),
                            style: FilledButton.styleFrom(
                              backgroundColor: tonalBtnBg,
                              foregroundColor: tonalBtnFg,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              minimumSize: const Size(0, 28),
                            ),
                            onPressed: () => _selectTool(EduBoardTool.pan),
                            child: const Text('完成'),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: narrow ? 6 : 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: chromeBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: chromeBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: LayoutBuilder(
                        builder: (context, barConstraints) {
                          final barChildren = <Widget>[
                            _SmallIconKey(
                              key: const ValueKey('edu-board-prev'),
                              icon: AppIcons.back,
                              tooltip: '上一步',
                              fg: chromeFg,
                              accent: chromeAccent,
                              onTap: _activeIndex > 0 ? () => _switchStepManually(_activeIndex - 1) : null,
                            ),
                            const SizedBox(width: 2),
                            _SmallIconKey(
                              key: const ValueKey('edu-board-speak'),
                              icon: activeReadingPhase == ReadAloudPhase.idle ? AppIcons.readAloud : AppIcons.stop,
                              tooltip: activeReadingPhase == ReadAloudPhase.idle ? '语音朗读当前步（Edge TTS）' : '停止朗读',
                              active: activeReadingPhase != ReadAloudPhase.idle,
                              fg: chromeFg,
                              accent: chromeAccent,
                              onTap: () => _toggleStepRead(activeStep),
                            ),
                            if (!_voiceCallActive) ...[
                              SizedBox(width: narrow ? 2 : 4),
                            // Clear teacher lecture walkthrough CTA: write -> laser -> circle -> read -> advance
                            ListenableBuilder(
                              listenable: _autoPlayNotifier,
                              builder: (context, _) {
                                final autoPlay = _autoPlayNotifier.active;
                                final autoProgress = _autoPlayNotifier.progress.clamp(0.0, 1.0);
                                final playerPhase = _player?.phase;
                                final waiting = playerPhase == EduPlayerPhase.awaitingInteraction;
                                final isStepPaused = !autoPlay && playerPhase == EduPlayerPhase.stepPaused;
                                final isManualPaused = !autoPlay && playerPhase == EduPlayerPhase.paused;
                                final ctaLabel = waiting
                                    ? '先猜后看'
                                    : autoPlay
                                    ? (narrow ? '暂停' : '暂停讲解')
                                    : isStepPaused
                                    ? (narrow ? '下一段' : '继续下一段')
                                    : isManualPaused
                                    ? (narrow ? '继续' : '继续讲解')
                                    : (narrow ? '讲解' : '开始讲解');
                                final ctaIcon = autoPlay
                                    ? AppIcons.pause
                                    : isStepPaused
                                    ? AppIcons.forward
                                    : AppIcons.play;
                                final ctaTooltip = waiting
                                    ? '回到预测题，选择或跳过后继续讲解'
                                    : autoPlay
                                    ? '暂停当前讲解（保留板书进度）'
                                    : isStepPaused
                                    ? '进入下一步讲解'
                                    : isManualPaused
                                    ? '从当前步继续讲解（保留已有板书进度）'
                                    : '开始逐步讲解（逐笔板书 + 激光红圈 + 朗读）';
                                return Semantics(
                                  button: true,
                                  label: autoPlay
                                      ? '暂停逐步板书讲解'
                                      : waiting || isStepPaused || isManualPaused
                                      ? ctaLabel
                                      : '开始逐步讲解',
                                  child: Tooltip(
                                    excludeFromSemantics: true,
                                    message: ctaTooltip,
                                    child: Material(
                                      type: MaterialType.transparency,
                                      child: InkWell(
                                        key: const ValueKey('edu-board-autoplay'),
                                        onTap: _toggleAutoPlay,
                                        borderRadius: BorderRadius.circular(16),
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                          child: Center(
                                            widthFactor: 1,
                                            heightFactor: 1,
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(15),
                                              child: Container(
                                                constraints: const BoxConstraints(minHeight: 34),
                                                decoration: BoxDecoration(
                                                  color: autoPlay
                                                      ? chromeAccent.withValues(alpha: chalk ? 0.28 : 0.16)
                                                      : primaryPillBg,
                                                  borderRadius: BorderRadius.circular(15),
                                                  border: Border.all(
                                                    color: autoPlay ? chromeAccent : primaryPillBg,
                                                  ),
                                                ),
                                                child: Stack(
                                                  alignment: Alignment.center,
                                                  children: [
                                                    Padding(
                                                      padding: EdgeInsets.symmetric(
                                                        horizontal: narrow ? 8 : 10,
                                                        vertical: 6,
                                                      ),
                                                      child: Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Icon(
                                                            ctaIcon,
                                                            size: 13,
                                                            color: autoPlay ? chromeAccent : primaryPillFg,
                                                          ),
                                                          const SizedBox(width: 4),
                                                          ExcludeSemantics(
                                                            child: Text(
                                                              ctaLabel,
                                                              maxLines: 1,
                                                              softWrap: false,
                                                              style: theme.textTheme.labelSmall?.copyWith(
                                                                color: autoPlay ? chromeAccent : primaryPillFg,
                                                                fontWeight: FontWeight.w700,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    if (autoPlay)
                                                      Positioned(
                                                        left: 0,
                                                        right: 0,
                                                        bottom: 0,
                                                        height: 2,
                                                        child: FractionallySizedBox(
                                                          alignment: Alignment.centerLeft,
                                                          widthFactor: autoProgress,
                                                          child: ColoredBox(color: chromeAccent),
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
                                  ),
                                );
                              },
                            ),
                          ],
                          SizedBox(width: narrow ? 2 : 4),
                            Tooltip(
                              message: stepByStep
                                  ? '一步一停：每讲完一步自动停下（点此切为连着讲）'
                                  : '连着讲：讲完当前步后自动继续（点此切为一步一停）',
                              child: InkWell(
                                key: const ValueKey('edu-board-advance-mode'),
                                onTap: () {
                                  Feel.tick();
                                  ref.read(eduBoardAdvanceModeProvider.notifier).toggle();
                                },
                                borderRadius: BorderRadius.circular(14),
                                child: Container(
                                  height: 30,
                                  padding: EdgeInsets.symmetric(horizontal: narrow ? 7 : 9),
                                  decoration: BoxDecoration(
                                    color: stepByStep
                                        ? chromeAccent.withValues(alpha: chalk ? 0.24 : 0.14)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: stepByStep ? chromeAccent : chromeBorder,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!narrow) ...[
                                        Icon(
                                          stepByStep ? AppIcons.paused : AppIcons.play,
                                          size: 12,
                                          color: stepByStep ? chromeAccent : chromeSubFg,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Text(
                                        advanceMode.label,
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          fontSize: narrow ? 11 : null,
                                          color: stepByStep ? chromeAccent : chromeFg,
                                          fontWeight: stepByStep ? FontWeight.w700 : FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (width >= 680)
                              Tooltip(
                                message: '重播当前步板书、激光与红圈批注',
                                child: InkWell(
                                  key: const ValueKey('edu-board-replay'),
                                  onTap: _replayCurrentStep,
                                  borderRadius: BorderRadius.circular(14),
                                  child: Container(
                                    height: 30,
                                    padding: const EdgeInsets.symmetric(horizontal: 9),
                                    decoration: BoxDecoration(
                                      color: Colors.transparent,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: chromeBorder),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(AppIcons.replay, size: 13, color: chromeFg),
                                        const SizedBox(width: 4),
                                        Text(
                                          '重播板书',
                                          style: theme.textTheme.labelSmall?.copyWith(
                                            color: chromeFg,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            else
                              _SmallIconKey(
                                key: const ValueKey('edu-board-replay'),
                                icon: AppIcons.replay,
                                tooltip: '重播板书',
                                fg: chromeFg,
                                accent: chromeAccent,
                                onTap: _replayCurrentStep,
                              ),
                            const SizedBox(width: 6),
                            if (width >= 430)
                              Expanded(
                                child: Text(
                                  activeStep.captionFor(_segmentFor(activeStep)),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: chromeSubFg, height: 1.3),
                                ),
                              ),
                            const SizedBox(width: 6),
                            FilledButton.tonal(
                              key: const ValueKey('edu-board-next'),
                              style: FilledButton.styleFrom(
                                backgroundColor: tonalBtnBg,
                                foregroundColor: tonalBtnFg,
                                side: chalk ? BorderSide(color: chromeBorder) : null,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 12, vertical: 7),
                              ),
                              onPressed: _activeIndex + 1 < _doc.steps.length
                                  ? () => _switchStepManually(_activeIndex + 1)
                                  : null,
                              child: Text(
                                _activeIndex + 1 < _revealedCount
                                    ? '下一步'
                                    : canRevealMore
                                    ? (narrow ? '下一步' : '展开下一步')
                                    : '已是末步',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ];
                          if (width >= 430) {
                            return Row(children: barChildren);
                          }
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(minWidth: barConstraints.maxWidth),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: barChildren.sublist(0, barChildren.length - 2),
                                  ),
                                  const SizedBox(width: 6),
                                  barChildren.last,
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 6),
                  // Tool & Zoom Dock
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: narrow ? 4 : 6, vertical: 4),
                    decoration: BoxDecoration(
                      color: chromeBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: chromeBorder),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ToolKey(
                            key: const ValueKey('tool-pan'),
                            icon: AppIcons.phoneControl,
                            label: '拖动',
                            compact: narrow && _tool != EduBoardTool.pan,
                            selected: _tool == EduBoardTool.pan,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.pan),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-blue'),
                            icon: AppIcons.edit,
                            label: chalk ? '蓝粉笔' : '蓝笔',
                            compact: narrow && _tool != EduBoardTool.bluePen,
                            tint: chalk ? const Color(0xFF7FD0FF) : const Color(0xFF2754C9),
                            selected: _tool == EduBoardTool.bluePen,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.bluePen),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-red'),
                            icon: AppIcons.edit,
                            label: chalk ? '红粉笔' : '红笔',
                            compact: narrow && _tool != EduBoardTool.redPen,
                            tint: chalk ? const Color(0xFFFF9080) : const Color(0xFFDB4B37),
                            selected: _tool == EduBoardTool.redPen,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.redPen),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-highlighter'),
                            icon: AppIcons.tip,
                            label: '荧光',
                            compact: narrow && _tool != EduBoardTool.highlighter,
                            tint: const Color(0xFFD97706),
                            selected: _tool == EduBoardTool.highlighter,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.highlighter),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-laser'),
                            icon: AppIcons.featured,
                            label: '激光',
                            compact: narrow && _tool != EduBoardTool.laser,
                            tint: const Color(0xFFFF3B30),
                            selected: _tool == EduBoardTool.laser,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.laser),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-eraser'),
                            icon: AppIcons.clearAll,
                            label: '橡皮',
                            compact: narrow && _tool != EduBoardTool.eraser,
                            selected: _tool == EduBoardTool.eraser,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.eraser),
                          ),
                          _ToolKey(
                            key: const ValueKey('tool-lasso'),
                            icon: AppIcons.quote,
                            label: '圈问',
                            compact: narrow && _tool != EduBoardTool.lasso,
                            selected: _tool == EduBoardTool.lasso,
                            defaultFg: chromeFg,
                            onTap: () => _selectTool(EduBoardTool.lasso),
                          ),
                          _DockDivider(color: chromeBorder),
                          _SmallIconKey(
                            key: const ValueKey('tool-undo'),
                            icon: AppIcons.skipBack,
                            tooltip: '撤销笔迹',
                            fg: chromeFg,
                            accent: chromeAccent,
                            onTap: _ink.canUndo
                                ? () {
                                    if (_ink.undo()) {
                                      setState(() {
                                        _inkVersion++;
                                        _reconcileCircledInk();
                                      });
                                      unawaited(_persistInk());
                                    }
                                  }
                                : null,
                          ),
                          if (!narrow) ...[
                            _SmallIconKey(
                              key: const ValueKey('tool-redo'),
                              icon: AppIcons.skipForward,
                              tooltip: '重做笔迹',
                              fg: chromeFg,
                              accent: chromeAccent,
                              onTap: _ink.canRedo
                                  ? () {
                                      if (_ink.redo()) {
                                        setState(() {
                                          _inkVersion++;
                                          _reconcileCircledInk();
                                        });
                                        unawaited(_persistInk());
                                      }
                                    }
                                  : null,
                            ),
                            _DockDivider(color: chromeBorder),
                            ValueListenableBuilder<EduBoardCamera>(
                              valueListenable: _cameraNotifier,
                              builder: (context, cam, _) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _SmallIconKey(
                                    key: const ValueKey('tool-zoom-out'),
                                    icon: AppIcons.decrement,
                                    tooltip: '缩小',
                                    fg: chromeFg,
                                    accent: chromeAccent,
                                    onTap: cam.zoom > EduBoardMetrics.minZoom + 0.01 ? () => _zoomBy(0.8) : null,
                                  ),
                                  InkWell(
                                    onTap: _resetZoom,
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                      child: Text(
                                        '${(cam.zoom * 100).round()}%',
                                        style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: chromeFg)),
                                      ),
                                    ),
                                  ),
                                  _SmallIconKey(
                                    key: const ValueKey('tool-zoom-in'),
                                    icon: AppIcons.increment,
                                    tooltip: '放大',
                                    fg: chromeFg,
                                    accent: chromeAccent,
                                    onTap: cam.zoom < EduBoardMetrics.maxZoom - 0.01 ? () => _zoomBy(1.25) : null,
                                  ),
                                ],
                              ),
                            ),
                          ],
                          _ToolKey(
                            key: const ValueKey('tool-fit'),
                            icon: AppIcons.fullscreen,
                            label: '全览',
                            compact: narrow && !_overview,
                            selected: _overview,
                            defaultFg: chromeFg,
                            onTap: _toggleOverview,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 5. Compact quick-follow-up popover (topmost layer above Bottom Dock so its
          // right-side "开讲" button is never obscured on tablet or phone viewports).
          if (_followUpTargetSteps != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: math.max(
                bottomPad + (_tabletHandwriteMode ? 18 : 118),
                MediaQuery.viewInsetsOf(context).bottom + 12,
              ),
              child: Center(
                child: EduBoardFollowUpBox(
                  steps: _followUpTargetSteps!,
                  regionLabel: _followUpRegionLabel,
                  bg: chromeBg,
                  border: chromeBorder,
                  fg: chromeFg,
                  subFg: chromeSubFg,
                  accent: primaryPillBg,
                  accentFg: primaryPillFg,
                  chalk: chalk,
                  onSubmit: (q) => unawaited(_submitFollowUp(q)),
                  onCancel: _closeFollowUpBox,
                  submitting: _submittingFollowUp,
                ),
              ),
            ),
        ],
      );

    return Scaffold(
      backgroundColor: studio?.boardPaper ?? switch (_surface) {
        EduBoardSurface.chalkboard => const Color(0xFF182822),
        EduBoardSurface.gridPaper => const Color(0xFFF6F9FC),
        EduBoardSurface.whiteboard => const Color(0xFFFAF9F5),
      },
      body: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: hideBoardForCurtain,
            child: ExcludeSemantics(
              excluding: hideBoardForCurtain,
              child: IgnorePointer(
                ignoring: hideBoardForCurtain,
                child: boardStack,
              ),
            ),
          ),
          if (curtained != null && !_closedBookModalOpen)
            Positioned.fill(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: EduBoardCurtain(
                    key: ValueKey(('edu-board-live-curtain', curtained.variantKey, curtained.restoreGeneration)),
                    covered: true,
                    surface: _surface,
                    title: '闭卷复测尚未完成 · 白板推导已遮盖',
                    subtitle: '跳过或暂离闭卷题后白板保持遮盖；可继续闭卷作答，或查看白板（将诚实记入辅助）。',
                    secondaryActionKey: const ValueKey('edu-board-closed-book'),
                    secondaryActionLabel: '继续闭卷复测',
                    onSecondaryAction: () => unawaited(_openClosedBook(curtained.step)),
                    beforePeek: () => _authorizeLiveCurtainPeek(curtained),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          if (curtained != null &&
              !_closedBookModalOpen &&
              ((widget.embedded && widget.onClose != null) || (!widget.embedded && Navigator.canPop(context))))
            Positioned(
              top: topPad + 10,
              left: 14,
              child: _CircleGlassKey(
                key: const ValueKey('edu-board-close'),
                icon: widget.embedded ? AppIcons.close : AppIcons.back,
                tooltip: _closeTooltip,
                size: 38,
                bg: chromeBg,
                border: chromeBorder,
                fg: chromeFg,
                onTap: _handleClose,
              ),
            ),
        ],
      ),
    );
      },
    );
  }
}

class _SideToolIcon extends StatelessWidget {
  const _SideToolIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.defaultFg,
    required this.onTap,
    this.tint,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final Color defaultFg;
  final VoidCallback onTap;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final activeColor = tint ?? Theme.of(context).colorScheme.primary;
    final fg = selected ? activeColor : (tint ?? defaultFg);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () {
          Feel.tick();
          onTap();
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 34,
          height: 34,
          margin: const EdgeInsets.symmetric(vertical: 2),
          decoration: BoxDecoration(
            color: selected ? activeColor.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 17, color: fg),
        ),
      ),
    );
  }
}

class _InlinePillChip extends StatelessWidget {
  const _InlinePillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.accent,
    required this.fg,
    required this.border,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final Color fg;
  final Color border;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? accent : border),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: selected ? accent : fg,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _CircleGlassKey extends StatelessWidget {
  const _CircleGlassKey({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.bg,
    required this.border,
    required this.fg,
    this.size = 42,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color bg;
  final Color border;
  final Color fg;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: border),
        ),
        child: Icon(icon, size: 18, color: fg),
      ),
    ),
  );
}

class _SmallIconKey extends StatelessWidget {
  const _SmallIconKey({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.fg,
    required this.accent,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color fg;
  final Color accent;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final color = disabled
        ? fg.withValues(alpha: 0.28)
        : active
        ? accent
        : fg;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 32,
          height: 32,
          decoration: active
              ? BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
  }
}

class _ToolKey extends StatelessWidget {
  const _ToolKey({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.defaultFg,
    this.tint,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color defaultFg;
  final Color? tint;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeColor = tint ?? theme.colorScheme.primary;
    final fg = selected ? activeColor : (tint ?? defaultFg);
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: () {
          Feel.tick();
          onTap();
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 9, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? activeColor.withValues(alpha: 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              if (!compact) ...[
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DockDivider extends StatelessWidget {
  const _DockDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 18,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: color,
  );
}
