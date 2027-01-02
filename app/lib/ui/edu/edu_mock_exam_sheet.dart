// Native Timed Closed-Book Mock Exam & Score-Gap Diagnostic Arena for DSH-EDU.
//
// Turns any imported past paper into an offline timed closed-book exam with
// pause-safe countdown, question navigator grid, confidence tracking, local
// choice/math grading, anti-self-deception essay self-check, score-vs-target
// gap diagnostics, topic-loss recovery ranking, and 1-tap ledger/retest bridge.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_bookshelf_store.dart' show EduPersistenceQueue;
import '../../edu/edu_exam_splitter.dart';
import '../../edu/edu_micro_retest_queue.dart' show EduMistakeCategory;
import '../../edu/edu_mock_exam_session.dart';
import '../../edu/edu_source_redaction.dart';
import '../../edu/edu_workspace_bridge.dart' show eduLedgerKeyForQuestion;
import '../../state/edu_host_scope.dart';
import '../../state/study_ledger_state.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_mock_exam_banner.dart';
import 'edu_studio_tokens.dart';

export '../../edu/edu_mock_exam_session.dart' show EduSourceMaterial;
export 'edu_mock_exam_banner.dart' show EduPaperMockExamBanner;

/// Opens [EduMockExamSheet] as a wide centered modal dialog on tablet/desktop
/// (`width >= 760`) and a full-height warm-paper modal sheet on phone widths.
Future<EduMockExamReport?> showEduMockExamSheet(
  BuildContext context, {
  required String paperTitle,
  List<EduParsedQuestion>? questions,
  EduSourceMaterial? sourceMaterial,
  EduMaterialRecord? materialRecord,
  String subject = '',
  int? initialDurationMinutes,
  double initialTargetScorePercent = 85.0,
  bool practiceMode = false,
  EduMockExamDraftRepository? draftRepository,
  String hostScope = 'local',
  StudyLedgerLocalWriter? ledgerWriter,
  String? sessionId,
  bool enableCountdownTimer = true,
  DateTime Function()? clock,
  Future<bool> Function(EduParsedQuestion question)? onRecordSolutionView,
  ValueChanged<EduMockExamReport>? onSubmitted,
  ValueChanged<EduMockMissedHandoff>? onRetestMissed,
  Future<EduMockLedgerSyncResult> Function(EduMockMissedHandoff handoff)? onSyncMissedToLedger,
}) {
  final resolvedQuestions = _resolveQuestions(
    questions: questions,
    sourceMaterial: sourceMaterial,
    materialRecord: materialRecord,
  );
  final effectiveRecordView =
      onRecordSolutionView ?? (sourceMaterial == null ? null : (q) => sourceMaterial.recordView(q));
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  Widget buildContent(BuildContext modalContext, {required bool isModal}) => EduMockExamSheet(
    paperTitle: paperTitle,
    questions: resolvedQuestions,
    subject: subject,
    initialDurationMinutes: initialDurationMinutes,
    initialTargetScorePercent: initialTargetScorePercent,
    practiceMode: practiceMode,
    draftRepository: draftRepository,
    hostScope: hostScope,
    ledgerWriter: ledgerWriter,
    sessionId: sessionId,
    enableCountdownTimer: enableCountdownTimer,
    clock: clock,
    isModalContainer: isModal,
    onRecordSolutionView: effectiveRecordView,
    onSubmitted: onSubmitted,
    onRetestMissed: onRetestMissed,
    onSyncMissedToLedger: onSyncMissedToLedger,
    onClose: (report) => Navigator.of(modalContext).maybePop(report),
  );

  if (size.width >= 760) {
    final dialogWidth = math.min(920.0, size.width - 48);
    final dialogHeight = math.min(820.0, size.height - 48);
    return showGeneralDialog<EduMockExamReport>(
      context: context,
      barrierDismissible: false,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogContext, _, _) => Center(
        child: SizedBox(
          width: dialogWidth,
          height: dialogHeight,
          child: buildContent(dialogContext, isModal: true),
        ),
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

  return showModalBottomSheet<EduMockExamReport>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    showDragHandle: false,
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
    builder: (sheetContext) => AnimatedPadding(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.94,
        child: buildContent(sheetContext, isModal: true),
      ),
    ),
  );
}

/// Drop-in 1-tap banner wired directly to [showEduMockExamSheet].
class EduMockExamLaunchBanner extends StatelessWidget {
  const EduMockExamLaunchBanner({
    super.key,
    required this.paperTitle,
    this.questions,
    this.sourceMaterial,
    this.materialRecord,
    this.subject = '',
    this.draftRepository,
    this.hostScope,
    this.ledgerWriter,
    this.sessionId,
    this.compact = false,
    this.onSubmitted,
    this.onRetestMissed,
  });

  final String paperTitle;
  final List<EduParsedQuestion>? questions;
  final EduSourceMaterial? sourceMaterial;
  final EduMaterialRecord? materialRecord;
  final String subject;
  final EduMockExamDraftRepository? draftRepository;
  final String? hostScope;
  final StudyLedgerLocalWriter? ledgerWriter;
  final String? sessionId;
  final bool compact;
  final ValueChanged<EduMockExamReport>? onSubmitted;
  final ValueChanged<EduMockMissedHandoff>? onRetestMissed;

  @override
  Widget build(BuildContext context) {
    final resolved = _resolveQuestions(
      questions: questions,
      sourceMaterial: sourceMaterial,
      materialRecord: materialRecord,
    );
    return EduPaperMockExamBanner(
      paperTitle: paperTitle,
      questions: resolved,
      subject: subject,
      compact: compact,
      onStartMockExam: () {
        final owner = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>()?.container;
        final resolvedScope = hostScope ?? owner?.read(eduHostScopeProvider) ?? 'local';
        final resolvedRepo = draftRepository ?? owner?.read(eduMockExamDraftRepoProvider);
        final resolvedWriter = ledgerWriter ?? owner?.read(studyLedgerWriterProvider);
        showEduMockExamSheet(
          context,
          paperTitle: paperTitle,
          questions: resolved,
          sourceMaterial: sourceMaterial,
          subject: subject,
          draftRepository: resolvedRepo,
          hostScope: resolvedScope,
          ledgerWriter: resolvedWriter,
          sessionId: sessionId,
          onSubmitted: onSubmitted,
          onRetestMissed: onRetestMissed,
        );
      },
    );
  }
}

List<EduParsedQuestion> _resolveQuestions({
  List<EduParsedQuestion>? questions,
  EduSourceMaterial? sourceMaterial,
  EduMaterialRecord? materialRecord,
}) {
  if (questions != null) return questions;
  if (sourceMaterial != null) return sourceMaterial.questions;
  if (materialRecord != null) return eduQuestionsFromRecord(materialRecord);
  return const [];
}

/// Full-featured native Timed Closed-Book Mock Exam & Diagnostic Arena widget.
class EduMockExamSheet extends StatefulWidget {
  const EduMockExamSheet({
    super.key,
    required this.paperTitle,
    required this.questions,
    this.subject = '',
    this.initialDurationMinutes,
    this.initialTargetScorePercent = 85.0,
    this.practiceMode = false,
    this.draftRepository,
    this.hostScope = 'local',
    this.ledgerWriter,
    this.sessionId,
    this.enableCountdownTimer = true,
    this.clock,
    this.isModalContainer = false,
    this.onRecordSolutionView,
    this.onSubmitted,
    this.onRetestMissed,
    this.onSyncMissedToLedger,
    this.onClose,
  });

  static const Key startButtonKey = ValueKey<String>('edu_mock_exam_start_button');
  static const Key restoreDraftButtonKey = ValueKey<String>('edu_mock_exam_restore_draft_button');
  static const Key discardDraftButtonKey = ValueKey<String>('edu_mock_exam_discard_draft_button');
  static const Key timerPillKey = ValueKey<String>('edu_mock_exam_timer_pill');
  static const Key pauseToggleKey = ValueKey<String>('edu_mock_exam_pause_toggle');
  static const Key pauseShieldKey = ValueKey<String>('edu_mock_exam_pause_shield');
  static const Key resumeFromShieldButtonKey = ValueKey<String>('edu_mock_exam_resume_button');
  static const Key submitButtonKey = ValueKey<String>('edu_mock_exam_submit_button');
  static const Key confirmSubmitButtonKey = ValueKey<String>('edu_mock_exam_confirm_submit_button');
  static const Key answerInputKey = ValueKey<String>('edu_mock_exam_answer_input');
  static const Key flagButtonKey = ValueKey<String>('edu_mock_exam_flag_button');
  static const Key prevButtonKey = ValueKey<String>('edu_mock_exam_prev_button');
  static const Key nextButtonKey = ValueKey<String>('edu_mock_exam_next_button');
  static const Key scoreCardKey = ValueKey<String>('edu_mock_exam_score_card');
  static const Key topicLossesCardKey = ValueKey<String>('edu_mock_exam_topic_losses');
  static const Key highConfidenceCardKey = ValueKey<String>('edu_mock_exam_high_confidence_traps');
  static const Key pacingCardKey = ValueKey<String>('edu_mock_exam_pacing_card');
  static const Key syncLedgerButtonKey = ValueKey<String>('edu_mock_exam_sync_ledger_button');
  static const Key retestMissedButtonKey = ValueKey<String>('edu_mock_exam_retest_missed_button');

  static Key durationChipKey(int minutes) => ValueKey<String>('edu_mock_exam_duration_$minutes');
  static Key targetChipKey(int percent) => ValueKey<String>('edu_mock_exam_target_$percent');
  static Key navTileKey(int index) => ValueKey<String>('edu_mock_exam_nav_$index');
  static Key optionCardKey(int optionIndex) => ValueKey<String>('edu_mock_exam_option_$optionIndex');
  static Key confidenceChipKey(EduMockConfidence c) => ValueKey<String>('edu_mock_exam_confidence_${c.wireValue}');
  static Key revealSelfCheckKey(String questionId) => ValueKey<String>('edu_mock_exam_reveal_self_check_$questionId');
  static Key revealReferenceKey(String questionId) => ValueKey<String>('edu_mock_exam_reveal_ref_$questionId');
  static Key revealErrorKey(String questionId) => ValueKey<String>('edu_mock_exam_reveal_error_$questionId');
  static Key practicePeekButtonKey(String questionId) => ValueKey<String>('edu_mock_exam_practice_peek_$questionId');
  static Key selfRateButtonKey(String questionId, int percent) =>
      ValueKey<String>('edu_mock_exam_self_rate_${questionId}_$percent');
  static Key reviewTileKey(String questionId) => ValueKey<String>('edu_mock_exam_review_$questionId');

  final String paperTitle;
  final List<EduParsedQuestion> questions;
  final String subject;
  final int? initialDurationMinutes;
  final double initialTargetScorePercent;
  final bool practiceMode;
  final EduMockExamDraftRepository? draftRepository;
  final String hostScope;
  final StudyLedgerLocalWriter? ledgerWriter;
  final String? sessionId;
  final bool enableCountdownTimer;
  final DateTime Function()? clock;
  final bool isModalContainer;
  final Future<bool> Function(EduParsedQuestion question)? onRecordSolutionView;
  final ValueChanged<EduMockExamReport>? onSubmitted;
  final ValueChanged<EduMockMissedHandoff>? onRetestMissed;
  final Future<EduMockLedgerSyncResult> Function(EduMockMissedHandoff handoff)? onSyncMissedToLedger;
  final void Function(EduMockExamReport? report)? onClose;

  @override
  State<EduMockExamSheet> createState() => _EduMockExamSheetState();
}

class _EduMockExamSheetState extends State<EduMockExamSheet> with WidgetsBindingObserver {
  late EduMockExamSession _session;
  late TextEditingController _answerController;
  Timer? _timer;
  Timer? _textPersistDebounce;
  bool _syncingAnswerField = false;
  int _ticksSincePersist = 0;

  final EduPersistenceQueue _draftWriteQueue = EduPersistenceQueue();
  final Map<String, int> _latestQueuedDraftEpoch = <String, int>{};
  EduMockExamDraftSnapshot? _recoverableDraft;
  int _knownEpochFloor = 0;
  _DraftProbeToken? _activeProbe;
  DateTime? _lastActiveClockAt;
  bool _confirmingSubmit = false;
  bool _submittedNotified = false;
  bool _syncingLedger = false;
  int _ledgerSyncGen = 0;
  String? _ledgerSyncFeedback;
  bool _ledgerSyncError = false;
  final Set<String> _expandedReviewIds = <String>{};

  int _revealGen = 0;
  String? _revealingQuestionId;
  final Set<String> _persistedViewIds = <String>{};
  final Set<String> _revealedObjectiveIds = <String>{};
  final Set<String> _failedRevealIds = <String>{};

  DateTime _now() => (widget.clock ?? DateTime.now)();

  bool get _hasDurableViewGate => widget.onRecordSolutionView != null || widget.ledgerWriter != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _answerController = TextEditingController();
    _session = EduMockExamSession.create(
      paperTitle: widget.paperTitle,
      questions: widget.questions,
      subject: widget.subject,
      durationMinutes: widget.initialDurationMinutes,
      targetScorePercent: widget.initialTargetScorePercent,
      practiceMode: widget.practiceMode,
      hostScope: widget.hostScope,
      now: _now(),
    );
    _probeExistingDraft();
  }

  @override
  void didUpdateWidget(EduMockExamSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.paperTitle != oldWidget.paperTitle ||
        widget.subject != oldWidget.subject ||
        widget.hostScope != oldWidget.hostScope ||
        widget.draftRepository != oldWidget.draftRepository ||
        !listEquals(widget.questions, oldWidget.questions)) {
      _textPersistDebounce?.cancel();
      _textPersistDebounce = null;
      _timer?.cancel();
      // Reconcile the OLD session's wall-clock elapsed time strictly against
      // oldWidget.clock and oldWidget.draftRepository (never calling setState
      // or touching the new widget's repository / callbacks).
      var outgoing = _session;
      if (outgoing.isInProgress && !outgoing.paused) {
        final nowUtc = (oldWidget.clock ?? DateTime.now)().toUtc();
        final anchor = _lastActiveClockAt;
        if (anchor != null) {
          final delta = nowUtc.difference(anchor).inSeconds;
          if (delta > 0) {
            outgoing = outgoing.tickSeconds(delta, now: nowUtc);
          }
        }
      }
      _lastActiveClockAt = null;
      final probe = _activeProbe;
      _activeProbe = null;
      final oldRepo = oldWidget.draftRepository;
      if (probe != null &&
          (probe.catchUpLiveSession || outgoing.epoch != probe.initialEpoch) &&
          (outgoing.isInProgress || outgoing.isSubmitted)) {
        probe.pendingExitSession = outgoing;
      } else if (oldRepo != null && outgoing.isInProgress) {
        unawaited(_safeSaveDraft(oldRepo, outgoing));
      } else if (oldRepo != null && outgoing.isSubmitted) {
        unawaited(_safeClearDraft(oldRepo, outgoing.examId, minEpoch: outgoing.epoch, hostScope: outgoing.hostScope));
      }

      _recoverableDraft = null;
      _knownEpochFloor = 0;
      _confirmingSubmit = false;
      _submittedNotified = false;
      _syncingLedger = false;
      _ledgerSyncGen++;
      _ledgerSyncFeedback = null;
      _ledgerSyncError = false;
      _expandedReviewIds.clear();
      _revealGen++;
      _revealingQuestionId = null;
      _persistedViewIds.clear();
      _revealedObjectiveIds.clear();
      _failedRevealIds.clear();
      _session = EduMockExamSession.create(
        paperTitle: widget.paperTitle,
        questions: widget.questions,
        subject: widget.subject,
        durationMinutes: widget.initialDurationMinutes,
        targetScorePercent: widget.initialTargetScorePercent,
        practiceMode: widget.practiceMode,
        hostScope: widget.hostScope,
        now: _now(),
      );
      _syncAnswerController();
      _probeExistingDraft();
    } else if (widget.enableCountdownTimer != oldWidget.enableCountdownTimer) {
      _ensureTicker();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _textPersistDebounce?.cancel();
    _textPersistDebounce = null;
    _timer?.cancel();
    if (_session.isInProgress && !_session.paused) {
      final nowUtc = _now().toUtc();
      final anchor = _lastActiveClockAt;
      if (anchor != null) {
        final delta = nowUtc.difference(anchor).inSeconds;
        if (delta > 0) {
          _session = _session.tickSeconds(delta, now: nowUtc);
        }
      }
    }
    _lastActiveClockAt = null;
    final probe = _activeProbe;
    _activeProbe = null;
    final repo = widget.draftRepository;
    if (probe != null &&
        (probe.catchUpLiveSession || _session.epoch != probe.initialEpoch) &&
        (_session.isInProgress || _session.isSubmitted)) {
      probe.pendingExitSession = _session;
    } else if (repo != null && _session.isInProgress) {
      unawaited(_safeSaveDraft(repo, _session));
    } else if (repo != null && _session.isSubmitted) {
      unawaited(_safeClearDraft(repo, _session.examId, minEpoch: _session.epoch, hostScope: _session.hostScope));
    }
    _answerController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_session.isInProgress) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _flushPendingTextDraftPersist();
        // Deduct elapsed time up to backgrounding and flush crash-safe draft.
        // Keep _lastActiveClockAt anchored while unpaused so wall-clock time
        // elapsed while backgrounded is deducted cleanly on resume.
        _reconcileWallClockElapsed(persist: true);
        if (_session.isInProgress) {
          _persistDraftAsync(_session);
        }
      case AppLifecycleState.resumed:
        // Deduct true wall-clock elapsed time across OS suspension (no-op if
        // explicitly user-paused because _lastActiveClockAt is null).
        _reconcileWallClockElapsed(persist: true);
    }
  }

  void _capturePendingExitIfMidProbe() {
    final probe = _activeProbe;
    if (probe != null &&
        (probe.catchUpLiveSession || _session.epoch != probe.initialEpoch) &&
        (_session.isInProgress || _session.isSubmitted)) {
      probe.pendingExitSession = _session;
    }
  }

  String _draftQueueKey(EduMockExamDraftRepository repo, String examId) => '${identityHashCode(repo)}:$examId';

  Future<bool> _safeSaveDraft(EduMockExamDraftRepository repo, EduMockExamSession snapshotSession) {
    if (snapshotSession.isEmpty) return Future<bool>.value(false);
    final snapshot = snapshotSession.toDraftSnapshot();
    final key = _draftQueueKey(repo, snapshot.examId);
    final prevQueued = _latestQueuedDraftEpoch[key] ?? 0;
    if (snapshot.epoch > prevQueued) {
      _latestQueuedDraftEpoch[key] = snapshot.epoch;
    }
    return _draftWriteQueue.run(() async {
      // Skip superseded intermediate snapshots when a newer save/clear is already queued.
      if ((_latestQueuedDraftEpoch[key] ?? 0) > snapshot.epoch) {
        return false;
      }
      try {
        return await repo.saveDraft(snapshot);
      } on Object {
        return false;
      }
    });
  }

  Future<bool> _safeClearDraft(
    EduMockExamDraftRepository repo,
    String examId, {
    required int minEpoch,
    required String hostScope,
  }) {
    final key = _draftQueueKey(repo, examId);
    final prevQueued = _latestQueuedDraftEpoch[key] ?? 0;
    if (minEpoch > prevQueued) {
      _latestQueuedDraftEpoch[key] = minEpoch;
    }
    return _draftWriteQueue.run(() async {
      try {
        return await repo.clearDraft(examId, minEpoch: minEpoch, hostScope: hostScope);
      } on Object {
        return false;
      }
    });
  }

  void _scheduleTextDraftPersist() {
    _textPersistDebounce?.cancel();
    _textPersistDebounce = Timer(const Duration(milliseconds: 450), () {
      _textPersistDebounce = null;
      if (!mounted || !_session.isInProgress) return;
      _ticksSincePersist = 0;
      _persistDraftAsync(_session);
    });
  }

  void _flushPendingTextDraftPersist() {
    if (_textPersistDebounce != null) {
      _textPersistDebounce?.cancel();
      _textPersistDebounce = null;
      if (_session.isInProgress) {
        _ticksSincePersist = 0;
        _persistDraftAsync(_session);
      }
    }
  }

  Future<void> _probeExistingDraft({bool catchUpLiveSession = false}) async {
    final repo = widget.draftRepository;
    if (repo == null || _session.isEmpty) return;
    final probeEpoch = _session.epoch;
    final probeExamId = _session.examId;
    final probeScope = _session.hostScope;
    final token = _DraftProbeToken(
      examId: probeExamId,
      hostScope: probeScope,
      initialEpoch: probeEpoch,
      catchUpLiveSession: catchUpLiveSession,
    );
    _activeProbe = token;

    final ({EduMockExamDraftSnapshot? draft, int epochFloor}) loaded;
    try {
      loaded = await repo.loadDraftWithFloor(probeExamId);
    } on Object {
      if (identical(_activeProbe, token)) {
        _activeProbe = null;
      }
      final exitSession = token.pendingExitSession;
      if (exitSession != null) {
        if (exitSession.isInProgress) {
          unawaited(_safeSaveDraft(repo, exitSession));
        } else if (exitSession.isSubmitted) {
          unawaited(_safeClearDraft(repo, exitSession.examId, minEpoch: exitSession.epoch, hostScope: exitSession.hostScope));
        }
      }
      return;
    }
    final (:draft, :epochFloor) = loaded;
    final stillSameTarget =
        mounted && identical(_activeProbe, token) && _session.examId == probeExamId && _session.hostScope == probeScope;
    if (stillSameTarget) {
      _activeProbe = null;
    }

    if (!stillSameTarget) {
      // Sheet closed or switched paper/host while probe was still in flight:
      // commit any live/submitted user mutations strictly above epochFloor so
      // leaving mid-probe NEVER drops new progress or leaves a stale draft.
      final exitSession = token.pendingExitSession;
      if (exitSession != null && exitSession.examId == probeExamId && exitSession.hostScope == probeScope) {
        final promoted = exitSession.epoch <= epochFloor
            ? exitSession.withMinEpoch(epochFloor, now: exitSession.updatedAt)
            : exitSession;
        if (promoted.isInProgress) {
          unawaited(_safeSaveDraft(repo, promoted));
        } else if (promoted.isSubmitted) {
          unawaited(_safeClearDraft(repo, promoted.examId, minEpoch: promoted.epoch, hostScope: promoted.hostScope));
        }
      }
      return;
    }

    if (epochFloor > _knownEpochFloor) {
      _knownEpochFloor = epochFloor;
    }
    if (catchUpLiveSession || _session.epoch != probeEpoch) {
      // Either a live retest catching up to its own examId watermark, or the
      // user already started/mutated/submitted while probe was in flight:
      // advance past the discovered watermark and persist/clear cleanly.
      var current = _session;
      if (current.epoch <= _knownEpochFloor) {
        current = current.withMinEpoch(_knownEpochFloor, now: _now());
        setState(() {
          _session = current;
        });
      }
      if (current.isInProgress) {
        _persistDraftAsync(current);
      } else if (current.isSubmitted) {
        unawaited(_safeClearDraft(repo, current.examId, minEpoch: current.epoch, hostScope: current.hostScope));
      }
      return;
    }
    if (draft != null && draft.status == EduMockExamStatus.inProgress) {
      setState(() {
        _recoverableDraft = draft;
      });
    }
  }

  void _persistDraftAsync(EduMockExamSession snapshotSession) {
    final repo = widget.draftRepository;
    if (repo == null || snapshotSession.isEmpty) return;
    unawaited(_safeSaveDraft(repo, snapshotSession));
  }

  void _applySession(EduMockExamSession next, {bool persist = false, bool syncField = false}) {
    final wasSubmitted = _session.isSubmitted;
    final prevQuestionId = _session.currentQuestion?.id;
    setState(() {
      _session = next;
      if (!next.isInProgress) {
        _confirmingSubmit = false;
      }
    });
    if (syncField || next.currentQuestion?.id != prevQuestionId) {
      _syncAnswerController();
    }
    if (next.isInProgress && !next.paused) {
      _lastActiveClockAt ??= _now().toUtc();
    } else {
      _lastActiveClockAt = null;
    }
    if (next.isInProgress) {
      _ensureTicker();
    } else {
      _timer?.cancel();
    }
    if (persist && next.isInProgress) {
      _textPersistDebounce?.cancel();
      _textPersistDebounce = null;
      _ticksSincePersist = 0;
      _persistDraftAsync(next);
    }
    if (!wasSubmitted && next.isSubmitted) {
      _onExamSubmitted(next);
    }
  }

  void _onExamSubmitted(EduMockExamSession submittedSession) {
    _textPersistDebounce?.cancel();
    _textPersistDebounce = null;
    _timer?.cancel();
    final repo = widget.draftRepository;
    if (repo != null) {
      unawaited(
        _safeClearDraft(
          repo,
          submittedSession.examId,
          minEpoch: submittedSession.epoch,
          hostScope: submittedSession.hostScope,
        ),
      );
    }
    final report = submittedSession.buildReport();
    // Auto-expand pending self-assessment items and missed traps for quick review.
    setState(() {
      _expandedReviewIds
        ..clear()
        ..addAll([
          for (final g in report.grades)
            if (g.isPendingSelfAssessment || g.isHighConfidenceMiss) g.question.id,
        ]);
    });
    if (!_submittedNotified) {
      _submittedNotified = true;
      widget.onSubmitted?.call(report);
    }
  }

  void _syncAnswerController() {
    final q = _session.currentQuestion;
    final text = q == null ? '' : _session.responseFor(q.id).userAnswer;
    if (_answerController.text == text) return;
    _syncingAnswerField = true;
    _answerController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _syncingAnswerField = false;
  }

  void _reconcileWallClockElapsed({bool persist = false, int fallbackMinSeconds = 0}) {
    if (!_session.isInProgress || _session.paused) {
      _lastActiveClockAt = null;
      return;
    }
    final nowUtc = _now().toUtc();
    final anchor = _lastActiveClockAt;
    final int delta;
    if (anchor == null) {
      _lastActiveClockAt = nowUtc;
      delta = fallbackMinSeconds;
    } else {
      final wallDelta = nowUtc.difference(anchor).inSeconds;
      if (wallDelta < 0) {
        // Guard against backwards OS clock jumps (NTP/manual time change).
        _lastActiveClockAt = nowUtc;
        delta = fallbackMinSeconds;
      } else if (wallDelta >= 1) {
        delta = wallDelta;
        _lastActiveClockAt = anchor.add(Duration(seconds: wallDelta));
      } else {
        delta = fallbackMinSeconds;
        if (delta > 0) {
          _lastActiveClockAt = nowUtc;
        }
      }
    }
    if (delta <= 0) return;
    final next = _session.tickSeconds(delta, now: nowUtc);
    _ticksSincePersist += delta;
    final shouldPersist = persist || (_ticksSincePersist >= 5 && next.isInProgress);
    _applySession(next, persist: shouldPersist);
  }

  void _ensureTicker() {
    if (!widget.enableCountdownTimer || !_session.isInProgress || _session.paused) {
      _timer?.cancel();
      return;
    }
    if (_timer?.isActive == true) return;
    _lastActiveClockAt ??= _now().toUtc();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_session.isInProgress || _session.paused) {
        _timer?.cancel();
        return;
      }
      _reconcileWallClockElapsed(fallbackMinSeconds: 1);
    });
  }

  void _handleTogglePause() {
    if (!_session.isInProgress) return;
    _flushPendingTextDraftPersist();
    if (!_session.paused) {
      // Capture elapsed wall-clock time up to exact pause instant before freezing clock.
      _reconcileWallClockElapsed(persist: false);
      if (!_session.isInProgress) return;
      _lastActiveClockAt = null;
    } else {
      _lastActiveClockAt = _now().toUtc();
    }
    final next = _session.togglePause(now: _now());
    _applySession(next, persist: true);
  }

  void _handleStartExam() {
    if (!_session.isConfiguring) return;
    var base = _session;
    if (_knownEpochFloor >= base.epoch) {
      base = base.withMinEpoch(_knownEpochFloor, now: _now());
    }
    _recoverableDraft = null;
    _lastActiveClockAt = _now().toUtc();
    final started = base.start(now: _now());
    _applySession(started, persist: true, syncField: true);
  }

  void _handleRestoreDraft() {
    final draft = _recoverableDraft;
    if (draft == null) return;
    _recoverableDraft = null;
    final restored = _session.restoreFromDraft(draft);
    _lastActiveClockAt = (restored.isInProgress && !restored.paused) ? _now().toUtc() : null;
    _applySession(restored, persist: false, syncField: true);
  }

  Future<void> _handleDiscardDraft() async {
    final draft = _recoverableDraft;
    if (draft == null) return;
    final repo = widget.draftRepository;
    _knownEpochFloor = math.max(_knownEpochFloor, draft.epoch);
    setState(() {
      _recoverableDraft = null;
      if (_session.epoch <= draft.epoch) {
        _session = _session.withMinEpoch(draft.epoch, now: _now());
      }
    });
    if (repo != null) {
      await _safeClearDraft(repo, draft.examId, minEpoch: draft.epoch, hostScope: draft.hostScope);
    }
  }

  void _handleRequestSubmit() {
    if (!_session.isInProgress) return;
    _flushPendingTextDraftPersist();
    if (!_session.paused) {
      _reconcileWallClockElapsed(persist: false);
      if (!_session.isInProgress) return;
    }
    if (_session.unansweredCount > 0 && !_confirmingSubmit) {
      setState(() => _confirmingSubmit = true);
      return;
    }
    _applySession(_session.submit(now: _now()));
  }

  void _handleConfirmSubmit() {
    if (!_session.isInProgress) return;
    _flushPendingTextDraftPersist();
    if (!_session.paused) {
      _reconcileWallClockElapsed(persist: false);
      if (!_session.isInProgress) return;
    }
    _applySession(_session.submit(now: _now()));
  }

  void _navigateToQuestion(int index) {
    if (!_session.isInProgress || _session.paused) return;
    _flushPendingTextDraftPersist();
    _reconcileWallClockElapsed(persist: false);
    if (!_session.isInProgress || _session.paused) return;
    _applySession(_session.goToQuestion(index, now: _now()), persist: true, syncField: true);
  }

  String _effectiveLedgerSubject() {
    final s = _session.subject.trim();
    if (s.isNotEmpty) return s;
    final t = _session.paperTitle.trim();
    return t.isEmpty ? '往年卷模考' : t;
  }

  /// Durable write-before-reveal mastery gate: records `seenAnswer: true` via
  /// `sourceMaterial.recordView` (preferred) or `ledgerWriter.recordView`
  /// BEFORE any reference answer or explanation is displayed. Fails closed on
  /// persistence errors so reference answers never leak unrecorded.
  Future<bool> _persistSolutionViewBeforeReveal(
    EduParsedQuestion question, {
    bool isPracticePeek = false,
  }) async {
    if (_revealingQuestionId != null) return false;
    if (!question.hasMaskedSolution) return true;
    if (!_hasDurableViewGate) return true;
    if (!isPracticePeek && _persistedViewIds.contains(question.id)) return true;

    final gen = _revealGen;
    setState(() {
      _revealingQuestionId = question.id;
      _failedRevealIds.remove(question.id);
    });

    var ok = false;
    try {
      final recordView = widget.onRecordSolutionView;
      if (recordView != null) {
        ok = await Future<bool>.sync(() => recordView(question)).catchError((Object _) => false);
      } else if (widget.ledgerWriter case final writer?) {
        final key = eduLedgerKeyForQuestion(subject: _effectiveLedgerSubject(), question: question);
        final sourceRef = '${question.sourceFile} · ${question.pageLabel}';
        final viewRes = await writer.recordView(
          key: key,
          sessionId: widget.sessionId,
          source: question.sourceFile,
          sourceRef: sourceRef,
          note: isPracticePeek ? '练习模式考中查看参考答案' : '模考交卷后查看原卷参考答案',
          now: _now(),
        );
        ok = viewRes.ok;
        if (ok && isPracticePeek) {
          final assistRes = await writer.recordAssist(
            key: key,
            sessionId: widget.sessionId,
            source: question.sourceFile,
            sourceRef: sourceRef,
            note: '练习模式考中查看参考答案',
            now: _now(),
          );
          ok = assistRes.ok;
        }
      }
    } on Object {
      ok = false;
    }

    if (!mounted || gen != _revealGen) return false;
    setState(() {
      _revealingQuestionId = null;
      if (ok) {
        _persistedViewIds.add(question.id);
        _failedRevealIds.remove(question.id);
      } else {
        _failedRevealIds.add(question.id);
      }
    });
    return ok;
  }

  Future<void> _handleRevealObjectiveReference(EduParsedQuestion question) async {
    final recorded = await _persistSolutionViewBeforeReveal(question);
    if (!mounted || !recorded) return;
    setState(() {
      _revealedObjectiveIds.add(question.id);
    });
  }

  Future<void> _handleRevealSelfCheck(EduParsedQuestion question) async {
    final recorded = await _persistSolutionViewBeforeReveal(question);
    if (!mounted || !recorded) return;
    _applySession(_session.revealSolutionForSelfCheck(question.id, now: _now()));
  }

  Future<void> _handleConcedeZeroAndReveal(EduParsedQuestion question) async {
    final recorded = await _persistSolutionViewBeforeReveal(question);
    if (!mounted || !recorded) return;
    _applySession(_session.recordSelfRating(question.id, 0.0, now: _now()));
  }

  Future<void> _handlePracticePeek(EduParsedQuestion question) async {
    if (!_session.practiceMode || !_session.isInProgress || _session.paused) return;
    final gen = _revealGen;
    final recorded = await _persistSolutionViewBeforeReveal(question, isPracticePeek: true);
    if (!mounted || gen != _revealGen || !recorded) return;
    final next = _session.peekAnswerInPracticeMode(question.id, now: _now());
    final repo = widget.draftRepository;
    if (repo != null) {
      await _safeSaveDraft(repo, next);
      if (!mounted || gen != _revealGen) return;
    }
    _applySession(next, persist: false);
  }

  Future<void> _handleSyncMissedToLedger(EduMockExamReport report) async {
    if (_syncingLedger) return;
    final handoff = report.buildMissedHandoff();
    if (handoff.isEmpty) return;

    final syncGen = ++_ledgerSyncGen;
    setState(() {
      _syncingLedger = true;
      _ledgerSyncFeedback = null;
      _ledgerSyncError = false;
    });

    try {
      final EduMockLedgerSyncResult result;
      if (widget.onSyncMissedToLedger != null) {
        result = await widget.onSyncMissedToLedger!(handoff);
      } else if (widget.ledgerWriter != null) {
        result = await report.syncMissedToStudyLedger(
          ledgerWriter: widget.ledgerWriter!,
          sessionId: widget.sessionId,
          revealedSolutionIds: {..._persistedViewIds, ..._revealedObjectiveIds},
          now: _now(),
        );
      } else {
        if (!mounted || syncGen != _ledgerSyncGen) return;
        setState(() {
          _syncingLedger = false;
          _ledgerSyncError = true;
          _ledgerSyncFeedback = '当前未连接学习账本存储，已生成 ${handoff.missedQuestions.length} 道丢分题清单可供重刷。';
        });
        return;
      }

      if (!mounted || syncGen != _ledgerSyncGen) return;
      setState(() {
        _syncingLedger = false;
        _ledgerSyncError = !result.ok;
        _ledgerSyncFeedback = result.ok
            ? '已将 ${result.writtenCount} 题写入待独立过账本（防自欺校验生效）'
            : '已写入 ${result.writtenCount} 题，${result.failedKeys.length} 题写入失败，请重试';
      });
    } on Object {
      if (!mounted || syncGen != _ledgerSyncGen) return;
      setState(() {
        _syncingLedger = false;
        _ledgerSyncError = true;
        _ledgerSyncFeedback = '写入学习账本失败，请稍后重试';
      });
    }
  }

  void _handleRetestMissed(EduMockExamReport report) {
    final handoff = report.buildMissedHandoff();
    if (handoff.isEmpty) return;
    if (widget.onRetestMissed != null) {
      widget.onRetestMissed!(handoff);
      return;
    }
    // Start a fresh in-place closed-book mock exam containing ONLY missed items,
    // and probe retest.examId's own epoch watermark so 2nd+ retests never stall.
    _textPersistDebounce?.cancel();
    _textPersistDebounce = null;
    _capturePendingExitIfMidProbe();
    _activeProbe = null;
    _timer?.cancel();
    _knownEpochFloor = 0;
    _recoverableDraft = null;
    final retest = EduMockExamSession.retestMissed(
      handoff,
      hostScope: widget.hostScope,
      initialEpoch: 1,
      now: _now(),
    ).start(now: _now());
    _submittedNotified = false;
    _syncingLedger = false;
    _ledgerSyncGen++;
    _ledgerSyncFeedback = null;
    _ledgerSyncError = false;
    _revealGen++;
    _revealingQuestionId = null;
    _persistedViewIds.clear();
    _revealedObjectiveIds.clear();
    _failedRevealIds.clear();
    _lastActiveClockAt = _now().toUtc();
    _expandedReviewIds.clear();
    _applySession(retest, persist: false, syncField: true);
    if (widget.draftRepository != null) {
      unawaited(_probeExistingDraft(catchUpLiveSession: true));
    }
  }

  void _handleClose() {
    final report = _session.isSubmitted ? _session.buildReport() : null;
    if (widget.onClose != null) {
      widget.onClose!(report);
    } else {
      Navigator.of(context).maybePop(report);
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
                color: Colors.black.withValues(alpha: palette.isDark ? 0.38 : 0.12),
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
          child: _session.isEmpty
              ? _buildEmptyState(context, theme, palette)
              : switch (_session.status) {
                  EduMockExamStatus.configuring => _buildPreStartView(context, theme, palette),
                  EduMockExamStatus.inProgress => _buildLiveExamView(context, theme, palette),
                  EduMockExamStatus.submitted => _buildReportView(context, theme, palette),
                },
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Empty State
  // -------------------------------------------------------------------------

  Widget _buildEmptyState(BuildContext context, ThemeData theme, EduStudioPalette palette) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.all(AppSpace.xxl),
            decoration: ShapeDecoration(
              color: palette.card,
              shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.empty, size: 32, color: palette.inkTertiary),
                const SizedBox(height: AppSpace.md),
                Text(
                  '当前试卷暂无可模考题目',
                  style: theme.textTheme.titleMedium?.copyWith(color: palette.ink),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  '请先导入包含题目的往年试卷或习题讲义，再启动限时闭卷模考。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
                ),
                const SizedBox(height: AppSpace.xl),
                FilledButton(onPressed: _handleClose, child: const Text('返回')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Pre-Start Configuration View
  // -------------------------------------------------------------------------

  Widget _buildPreStartView(BuildContext context, ThemeData theme, EduStudioPalette palette) {
    var choiceCount = 0;
    var calcCount = 0;
    var openCount = 0;
    for (final q in _session.questions) {
      switch (classifyMockQuestion(q)) {
        case EduMockQuestionKind.choice:
          choiceCount++;
        case EduMockQuestionKind.calculation:
          calcCount++;
        case EduMockQuestionKind.openEnded:
          openCount++;
      }
    }
    final maxScore = _session.maxScore;
    final targetPts = maxScore * (_session.targetScorePercent / 100.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTopBar(
          theme: theme,
          palette: palette,
          title: '往年卷闭卷模考配置',
          trailing: IconButton(
            tooltip: '关闭',
            onPressed: _handleClose,
            icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_recoverableDraft case final draft?) ...[
                      _buildDraftRecoveryBanner(theme, palette, draft),
                      const SizedBox(height: AppSpace.md),
                    ],
                    // Paper Overview Card
                    Container(
                      padding: const EdgeInsets.all(AppSpace.lg),
                      decoration: ShapeDecoration(
                        color: palette.card,
                        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: AppSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_session.subject.isNotEmpty)
                                _StudioBadge(
                                  label: _session.subject,
                                  bg: palette.accentContainer,
                                  fg: palette.onAccentContainer,
                                ),
                              _StudioBadge(
                                label: '${_session.totalQuestions} 题',
                                bg: palette.surfaceContainer,
                                fg: palette.inkSecondary,
                              ),
                              _StudioBadge(
                                label: '满分 ${formatMockPoints(maxScore)} 分',
                                bg: palette.surfaceContainer,
                                fg: palette.inkSecondary,
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.sm),
                          Text(
                            _session.paperTitle,
                            style: theme.textTheme.titleLarge?.copyWith(color: palette.ink),
                          ),
                          const SizedBox(height: AppSpace.xs),
                          Text(
                            [
                              if (choiceCount > 0) '选择 $choiceCount 题',
                              if (calcCount > 0) '计算/填空 $calcCount 题',
                              if (openCount > 0) '简答/自评 $openCount 题',
                            ].join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                          ),
                          const SizedBox(height: AppSpace.md),
                          Container(
                            padding: const EdgeInsets.all(AppSpace.md),
                            decoration: ShapeDecoration(
                              color: palette.amberContainer.withValues(alpha: palette.isDark ? 0.45 : 0.65),
                              shape: AppShape.outlined(palette.amber.withValues(alpha: 0.35), radius: AppShape.md),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(AppIcons.lock, size: 16, color: palette.onAmberContainer),
                                const SizedBox(width: AppSpace.sm),
                                Expanded(
                                  child: Text(
                                    '提交前隐藏答案，交卷后自动算分与定位丢分章节。',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: palette.onAmberContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpace.lg),
                    // Duration Selector
                    Container(
                      padding: const EdgeInsets.all(AppSpace.lg),
                      decoration: ShapeDecoration(
                        color: palette.card,
                        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(AppIcons.commandTimeout, size: 16, color: palette.accent),
                              const SizedBox(width: AppSpace.sm),
                              Expanded(
                                child: Text(
                                  '考试时长（智能建议 ${estimateMockExamMinutes(_session.questions)} 分钟）',
                                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.md),
                          Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: AppSpace.sm,
                            children: [
                              for (final mins in eduMockExamDurationPresets)
                                ChoiceChip(
                                  key: EduMockExamSheet.durationChipKey(mins),
                                  label: Text('$mins 分钟'),
                                  selected: _session.durationMinutes == mins,
                                  onSelected: (_) {
                                    _applySession(_session.withDurationMinutes(mins, now: _now()));
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.lg),
                          Divider(height: 1, color: palette.hairline),
                          const SizedBox(height: AppSpace.lg),
                          Row(
                            children: [
                              Icon(AppIcons.goal, size: 16, color: palette.accent),
                              const SizedBox(width: AppSpace.sm),
                              Expanded(
                                child: Text(
                                  '目标分数线：${_session.targetScorePercent.round()}%（${formatMockPoints(targetPts)} / ${formatMockPoints(maxScore)} 分）',
                                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.sm),
                          Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: AppSpace.sm,
                            children: [
                              for (final pct in eduMockExamTargetPercentPresets)
                                ChoiceChip(
                                  key: EduMockExamSheet.targetChipKey(pct),
                                  label: Text('$pct 分'),
                                  selected: (_session.targetScorePercent - pct).abs() < 0.5,
                                  onSelected: (_) {
                                    _applySession(_session.withTargetScorePercent(pct.toDouble(), now: _now()));
                                  },
                                ),
                            ],
                          ),
                          Slider(
                            value: _session.targetScorePercent.clamp(50.0, 100.0),
                            min: 50,
                            max: 100,
                            divisions: 10,
                            label: '${_session.targetScorePercent.round()}%',
                            onChanged: (value) {
                              _applySession(_session.withTargetScorePercent(value, now: _now()));
                            },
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
        _buildBottomBar(
          palette: palette,
          child: Row(
            children: [
              OutlinedButton(
                onPressed: _handleClose,
                child: const Text('取消'),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: FilledButton.icon(
                  key: EduMockExamSheet.startButtonKey,
                  onPressed: _handleStartExam,
                  icon: const Icon(AppIcons.play, size: 17),
                  label: Text('开始限时闭卷模考（${_session.durationMinutes} 分钟）'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDraftRecoveryBanner(
    ThemeData theme,
    EduStudioPalette palette,
    EduMockExamDraftSnapshot draft,
  ) {
    final answered = draft.responses.values.where((r) => r.hasAttempt).length;
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.accentContainer,
        shape: AppShape.outlined(palette.accent.withValues(alpha: 0.4), radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.history, size: 16, color: palette.onAccentContainer),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '检测到未交卷草稿：已答 $answered/${_session.totalQuestions} 题 · 剩余 ${formatMockExamClock(draft.remainingSeconds)}',
                  style: theme.textTheme.labelLarge?.copyWith(color: palette.onAccentContainer),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            children: [
              FilledButton.icon(
                key: EduMockExamSheet.restoreDraftButtonKey,
                onPressed: _handleRestoreDraft,
                icon: const Icon(AppIcons.play, size: 15),
                label: const Text('恢复上次进度'),
              ),
              OutlinedButton(
                key: EduMockExamSheet.discardDraftButtonKey,
                onPressed: _handleDiscardDraft,
                child: const Text('放弃草稿重新开考'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Live Exam Arena
  // -------------------------------------------------------------------------

  Widget _buildLiveExamView(BuildContext context, ThemeData theme, EduStudioPalette palette) {
    final q = _session.currentQuestion!;
    final resp = _session.responseFor(q.id);
    final kind = classifyMockQuestion(q);
    final pts = effectiveMockQuestionPoints(q);
    final lowTime = _session.remainingSeconds <= math.min(300, (_session.durationMinutes * 60) ~/ 10);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live Exam Header with Countdown & Submit
        Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
          decoration: BoxDecoration(
            color: palette.card,
            border: Border(bottom: BorderSide(color: palette.hairline, width: 0.75)),
          ),
          child: Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: EduMockExamSheet.timerPillKey,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: ShapeDecoration(
                      color: lowTime ? palette.teacherRedContainer : palette.surfaceContainer,
                      shape: AppShape.outlined(
                        lowTime ? palette.teacherRed.withValues(alpha: 0.45) : palette.hairline,
                        radius: AppShape.sm,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          AppIcons.commandTimeout,
                          size: 14,
                          color: lowTime ? palette.onTeacherRedContainer : palette.inkSecondary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          formatMockExamClock(_session.remainingSeconds),
                          style: AppType.tabular(
                            (theme.textTheme.labelLarge ?? const TextStyle(fontSize: 13)).copyWith(
                              color: lowTime ? palette.onTeacherRedContainer : palette.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: EduMockExamSheet.pauseToggleKey,
                    tooltip: _session.paused ? '继续计时' : '暂停计时',
                    visualDensity: VisualDensity.compact,
                    onPressed: _handleTogglePause,
                    icon: Icon(
                      _session.paused ? AppIcons.play : AppIcons.pause,
                      size: 17,
                      color: palette.accent,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: AppSpace.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '已答 ${_session.answeredCount}/${_session.totalQuestions}',
                    style: AppType.tabular(
                      (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  if (_session.flaggedCount > 0)
                    _StudioBadge(
                      label: '待查 ${_session.flaggedCount}',
                      bg: palette.amberContainer,
                      fg: palette.onAmberContainer,
                    ),
                  FilledButton(
                    key: EduMockExamSheet.submitButtonKey,
                    onPressed: _handleRequestSubmit,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    child: const Text('交卷判分'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_confirmingSubmit)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
            color: palette.amberContainer,
            child: Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  '还有 ${_session.unansweredCount} 题未作答，确认现在交卷判分？',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: palette.onAmberContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => setState(() => _confirmingSubmit = false),
                      child: const Text('继续检查'),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    FilledButton(
                      key: EduMockExamSheet.confirmSubmitButtonKey,
                      onPressed: _handleConfirmSubmit,
                      child: const Text('确认交卷'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        // Question Navigator Grid (locked & hidden while paused so students
        // cannot browse questions with the clock stopped)
        if (!_session.paused)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(
              color: palette.surfaceLow,
              border: Border(bottom: BorderSide(color: palette.hairline, width: 0.75)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _session.questions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    _buildNavigatorTile(theme, palette, i),
                  ],
                ],
              ),
            ),
          ),
        // Distraction-Free Question Body OR Opaque Pause Shield
        Expanded(
          child: _session.paused
              ? _buildPauseShield(theme, palette)
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Question Metadata Row
                          Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: AppSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '第 ${q.numberLabel} 题',
                                style: theme.textTheme.titleMedium?.copyWith(color: palette.ink),
                              ),
                              _StudioBadge(
                                label: '${formatMockPoints(pts)} 分',
                                bg: palette.accentContainer,
                                fg: palette.onAccentContainer,
                              ),
                              _StudioBadge(
                                label: kind.label,
                                bg: palette.surfaceContainer,
                                fg: palette.inkSecondary,
                              ),
                              if (q.topic.trim().isNotEmpty)
                                _StudioBadge(
                                  label: q.topic.trim(),
                                  bg: palette.surfaceContainer,
                                  fg: palette.inkSecondary,
                                ),
                              Text(
                                '本题 ${formatMockExamClock(resp.elapsedSeconds)}',
                                style: AppType.tabular(
                                  (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                                    color: palette.inkTertiary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.md),
                          // Question Stem Card (strictly zero answer leakage!)
                          Container(
                            padding: const EdgeInsets.all(AppSpace.lg),
                            decoration: ShapeDecoration(
                              color: palette.card,
                              shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (q.missingFigure) ...[
                                  Container(
                                    margin: const EdgeInsets.only(bottom: AppSpace.sm),
                                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 6),
                                    decoration: ShapeDecoration(
                                      color: palette.amberContainer,
                                      shape: AppShape.outlined(
                                        palette.amber.withValues(alpha: 0.35),
                                        radius: AppShape.sm,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(AppIcons.warning, size: 14, color: palette.onAmberContainer),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '原题提及配图，请对照原卷查看图形细节。',
                                            style: theme.textTheme.labelSmall?.copyWith(
                                              color: palette.onAmberContainer,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                SelectableText(
                                  sanitizeMockOptionText(q.studentStem),
                                  style: theme.textTheme.bodyLarge?.copyWith(color: palette.ink, height: 1.65),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpace.lg),
                          // Answer Input Area
                          if (kind == EduMockQuestionKind.choice)
                            _buildChoiceOptions(theme, palette, q, resp)
                          else
                            _buildTextAnswerInput(theme, palette, q, kind, resp),
                          const SizedBox(height: AppSpace.lg),
                          // Confidence Selector
                          _buildConfidenceRow(theme, palette, q, resp),
                          if (_session.practiceMode) ...[
                            const SizedBox(height: AppSpace.md),
                            _buildPracticePeekPanel(theme, palette, q, resp),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
        ),
        // Bottom Navigation Bar
        _buildBottomBar(
          palette: palette,
          child: Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                key: EduMockExamSheet.flagButtonKey,
                onPressed: _session.paused
                    ? null
                    : () {
                        _applySession(_session.toggleFlag(q.id, now: _now()), persist: true);
                      },
                icon: Icon(
                  resp.flaggedForReview ? AppIcons.bookmarkActive : AppIcons.bookmark,
                  size: 16,
                  color: resp.flaggedForReview ? palette.amber : palette.inkSecondary,
                ),
                label: Text(resp.flaggedForReview ? '已标待检查' : '标记待检查'),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    key: EduMockExamSheet.prevButtonKey,
                    onPressed: (_session.paused || _session.isFirstQuestion)
                        ? null
                        : () => _navigateToQuestion(_session.currentIndex - 1),
                    icon: const Icon(AppIcons.back, size: 15),
                    label: const Text('上一题'),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  FilledButton.icon(
                    key: EduMockExamSheet.nextButtonKey,
                    onPressed: _session.paused
                        ? null
                        : (_session.isLastQuestion
                            ? _handleRequestSubmit
                            : () => _navigateToQuestion(_session.currentIndex + 1)),
                    icon: Icon(_session.isLastQuestion ? AppIcons.done : AppIcons.forward, size: 15),
                    label: Text(_session.isLastQuestion ? '交卷判分' : '下一题'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPauseShield(ThemeData theme, EduStudioPalette palette) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.xxl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            key: EduMockExamSheet.pauseShieldKey,
            padding: const EdgeInsets.all(AppSpace.xxl),
            decoration: ShapeDecoration(
              color: palette.card,
              shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: palette.accentContainer, shape: BoxShape.circle),
                  child: Icon(AppIcons.paused, size: 26, color: palette.onAccentContainer),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  '模考已暂停 · 题干已遮挡',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(color: palette.ink),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  '暂停期间计时已停止且锁定作答，点击继续作答恢复闭卷计时。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary),
                ),
                const SizedBox(height: AppSpace.xl),
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      key: EduMockExamSheet.resumeFromShieldButtonKey,
                      onPressed: _handleTogglePause,
                      icon: const Icon(AppIcons.play, size: 16),
                      label: const Text('继续作答（恢复计时）'),
                    ),
                    OutlinedButton(
                      onPressed: _handleRequestSubmit,
                      child: const Text('直接交卷判分'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNavigatorTile(ThemeData theme, EduStudioPalette palette, int index) {
    final q = _session.questions[index];
    final resp = _session.responseFor(q.id);
    final isCurrent = index == _session.currentIndex;
    final answered = resp.hasAttempt;
    final flagged = resp.flaggedForReview;

    final Color bg;
    final Color border;
    final Color fg;
    if (isCurrent) {
      bg = palette.accent;
      border = palette.accent;
      fg = palette.onAccent;
    } else if (answered) {
      bg = palette.masteryContainer;
      border = palette.mastery.withValues(alpha: 0.45);
      fg = palette.onMasteryContainer;
    } else {
      bg = palette.card;
      border = palette.hairline;
      fg = palette.inkSecondary;
    }

    return InkWell(
      key: EduMockExamSheet.navTileKey(index),
      borderRadius: AppShape.radiusSm,
      onTap: () => _navigateToQuestion(index),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: bg,
              shape: AppShape.outlined(border, radius: AppShape.sm, width: isCurrent ? 1.5 : 1),
            ),
            child: Text(
              q.numberLabel,
              style: AppType.tabular(
                (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(color: fg),
              ),
            ),
          ),
          if (flagged)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: palette.amber,
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.surfaceLow, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChoiceOptions(
    ThemeData theme,
    EduStudioPalette palette,
    EduParsedQuestion q,
    EduMockQuestionResponse resp,
  ) {
    const letters = 'ABCDEFGH';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < q.options.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpace.sm),
          Builder(
            builder: (context) {
              final selected = resp.selectedOptionIndex == i;
              final letter = i < letters.length ? letters[i] : '${i + 1}';
              return Material(
                key: EduMockExamSheet.optionCardKey(i),
                color: selected ? palette.accentContainer : palette.card,
                shape: AppShape.outlined(
                  selected ? palette.accent : palette.hairline,
                  radius: AppShape.md,
                  width: selected ? 1.5 : 1,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    _applySession(_session.selectOption(q.id, i, now: _now()), persist: true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          selected ? AppIcons.radioOn : AppIcons.radioOff,
                          size: 18,
                          color: selected ? palette.accent : palette.inkTertiary,
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(
                          '$letter.',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: selected ? palette.onAccentContainer : palette.ink,
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Text(
                            sanitizeMockOptionText(q.options[i]),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: selected ? palette.onAccentContainer : palette.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildTextAnswerInput(
    ThemeData theme,
    EduStudioPalette palette,
    EduParsedQuestion q,
    EduMockQuestionKind kind,
    EduMockQuestionResponse resp,
  ) {
    final isOpen = kind == EduMockQuestionKind.openEnded;
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isOpen ? '写下你的核心解题要点（交卷后凭要点解锁参考答案自评）' : '输入最终计算结果（支持分数、小数、百分数与代数式）',
            style: theme.textTheme.labelMedium?.copyWith(color: palette.inkSecondary),
          ),
          const SizedBox(height: AppSpace.sm),
          TextField(
            key: EduMockExamSheet.answerInputKey,
            controller: _answerController,
            minLines: isOpen ? 4 : 1,
            maxLines: isOpen ? 8 : 3,
            decoration: InputDecoration(
              hintText: isOpen ? '例：先验证闭区间连续与开区间可导，再构造辅助函数...' : '例：3/8、37.5%、2x+1',
              filled: true,
              fillColor: palette.surfaceLow,
              border: OutlineInputBorder(
                borderRadius: AppShape.radiusMd,
                borderSide: BorderSide(color: palette.hairline),
              ),
            ),
            onChanged: (value) {
              if (_syncingAnswerField) return;
              _applySession(_session.updateAnswerText(q.id, value, now: _now()), persist: false);
              _scheduleTextDraftPersist();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildConfidenceRow(
    ThemeData theme,
    EduStudioPalette palette,
    EduParsedQuestion q,
    EduMockQuestionResponse resp,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
      decoration: ShapeDecoration(
        color: palette.surfaceLow,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
      ),
      child: Wrap(
        spacing: AppSpace.sm,
        runSpacing: AppSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('把握度：', style: theme.textTheme.labelMedium?.copyWith(color: palette.inkSecondary)),
          for (final level in EduMockConfidence.values)
            ChoiceChip(
              key: EduMockExamSheet.confidenceChipKey(level),
              label: Text(level.label),
              selected: resp.confidence == level,
              onSelected: (selected) {
                _applySession(
                  _session.setConfidence(q.id, selected ? level : null, now: _now()),
                  persist: true,
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildPracticePeekPanel(
    ThemeData theme,
    EduStudioPalette palette,
    EduParsedQuestion q,
    EduMockQuestionResponse resp,
  ) {
    final revealed = _session.isPreSubmitAnswerVisible(q.id) && (!_hasDurableViewGate || _persistedViewIds.contains(q.id));
    final saving = _revealingQuestionId == q.id;
    final failed = _failedRevealIds.contains(q.id);
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.amberContainer.withValues(alpha: 0.55),
        shape: AppShape.outlined(palette.amber.withValues(alpha: 0.4), radius: AppShape.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!revealed) ...[
            TextButton.icon(
              key: EduMockExamSheet.practicePeekButtonKey(q.id),
              onPressed: saving ? null : () => _handlePracticePeek(q),
              icon: const Icon(AppIcons.showSecret, size: 15),
              label: Text(saving ? '正在写入账本…' : '练习模式强看参考答案（本题将记 0 分且不计独立过）'),
            ),
            if (failed) _buildRevealFailedNotice(theme, palette, q.id),
          ] else ...[
            Text(
              '已偷看参考答案（本题已标记为失信，不计模考得分与独立过关）：',
              style: theme.textTheme.labelMedium?.copyWith(color: palette.onAmberContainer),
            ),
            const SizedBox(height: AppSpace.xs),
            SelectableText(
              q.maskedAnswer ?? '原卷未提供标准答案',
              style: theme.textTheme.bodyMedium?.copyWith(color: palette.ink),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Post-Submit Diagnostic Report
  // -------------------------------------------------------------------------

  Widget _buildReportView(BuildContext context, ThemeData theme, EduStudioPalette palette) {
    final report = _session.buildReport();
    final handoff = report.buildMissedHandoff();
    final hasMissed = handoff.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTopBar(
          theme: theme,
          palette: palette,
          title: '模考诊断报告 · ${_session.paperTitle}',
          trailing: IconButton(
            tooltip: '关闭',
            onPressed: _handleClose,
            icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildScoreGapCard(theme, palette, report),
                    const SizedBox(height: AppSpace.md),
                    if (report.highConfidenceMisses.isNotEmpty) ...[
                      _buildHighConfidenceTrapCard(theme, palette, report),
                      const SizedBox(height: AppSpace.md),
                    ],
                    if (report.topicLosses.isNotEmpty) ...[
                      _buildTopicLossCard(theme, palette, report),
                      const SizedBox(height: AppSpace.md),
                    ],
                    _buildPacingCard(theme, palette, report),
                    const SizedBox(height: AppSpace.lg),
                    Text(
                      '逐题解析与自评核对（共 ${report.totalQuestions} 题）',
                      style: theme.textTheme.titleMedium?.copyWith(color: palette.ink),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    for (final grade in report.grades) ...[
                      _buildReviewCard(theme, palette, grade),
                      const SizedBox(height: AppSpace.sm),
                    ],
                    if (_ledgerSyncFeedback case final feedback?) ...[
                      const SizedBox(height: AppSpace.sm),
                      Container(
                        padding: const EdgeInsets.all(AppSpace.md),
                        decoration: ShapeDecoration(
                          color: _ledgerSyncError ? palette.teacherRedContainer : palette.masteryContainer,
                          shape: AppShape.outlined(
                            (_ledgerSyncError ? palette.teacherRed : palette.mastery).withValues(alpha: 0.4),
                            radius: AppShape.md,
                          ),
                        ),
                        child: Text(
                          feedback,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _ledgerSyncError ? palette.onTeacherRedContainer : palette.onMasteryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        _buildBottomBar(
          palette: palette,
          child: Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton.icon(
                key: EduMockExamSheet.syncLedgerButtonKey,
                onPressed: (!hasMissed || _syncingLedger) ? null : () => _handleSyncMissedToLedger(report),
                icon: const Icon(AppIcons.todo, size: 16),
                label: Text(_syncingLedger ? '正在写入账本…' : '将丢分题写入待独立过账本'),
              ),
              FilledButton.icon(
                key: EduMockExamSheet.retestMissedButtonKey,
                onPressed: !hasMissed ? null : () => _handleRetestMissed(report),
                icon: const Icon(AppIcons.retry, size: 16),
                label: Text(hasMissed ? '只重刷丢分题（${handoff.missedQuestions.length} 题）' : '只重刷丢分题'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScoreGapCard(ThemeData theme, EduStudioPalette palette, EduMockExamReport report) {
    final met = report.metTarget;
    final gapLabel = met
        ? '已达成目标线（超出 +${formatMockPoints(report.signedTargetDeltaPoints)} 分）'
        : '距目标还差 ${formatMockPoints(report.scoreGapPoints)} 分（${report.scoreGapPercent.toStringAsFixed(0)}%）';

    return Container(
      key: EduMockExamSheet.scoreCardKey,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpace.md,
            runSpacing: AppSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.end,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('闭卷模考成绩', style: AppType.eyebrow(color: palette.inkTertiary)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      Text(
                        formatMockPoints(report.earnedScore),
                        style: AppType.tabular(
                          (theme.textTheme.displaySmall ?? const TextStyle(fontSize: 30)).copyWith(
                            color: met ? palette.mastery : palette.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '/ ${formatMockPoints(report.maxScore)} 分（${report.scorePercent.round()}%）',
                        style: AppType.tabular(
                          (theme.textTheme.titleSmall ?? const TextStyle(fontSize: 14)).copyWith(
                            color: palette.inkSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              _StudioBadge(
                label: gapLabel,
                bg: met ? palette.masteryContainer : palette.teacherRedContainer,
                fg: met ? palette.onMasteryContainer : palette.onTeacherRedContainer,
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            children: [
              _StudioBadge(
                label: '目标 ${report.targetScorePercent.round()}%（${formatMockPoints(report.targetScorePoints)} 分）',
                bg: palette.surfaceContainer,
                fg: palette.inkSecondary,
              ),
              _StudioBadge(
                label: report.isSamePaperRetest
                    ? '原题订正通过 ${report.grades.where((g) => g.verdict == EduMockGradeVerdict.correct).length} 题（不计独立过）'
                    : '自动独立过 ${report.independentPassCount} 题',
                bg: report.isSamePaperRetest ? palette.accentContainer : palette.masteryContainer,
                fg: report.isSamePaperRetest ? palette.onAccentContainer : palette.onMasteryContainer,
              ),
              _StudioBadge(
                label: '待跟进 ${report.missedQuestionIds.length} 题',
                bg: palette.amberContainer,
                fg: palette.onAmberContainer,
              ),
              if (report.autoSubmittedByTimeout)
                _StudioBadge(
                  label: '到时自动交卷',
                  bg: palette.teacherRedContainer,
                  fg: palette.onTeacherRedContainer,
                ),
            ],
          ),
          if (report.pendingSelfAssessmentCount > 0) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              '提示：还有 ${report.pendingSelfAssessmentCount} 道主观/无核验答案题待自评，完成自评后成绩与丢分章节将实时更新。',
              style: theme.textTheme.bodySmall?.copyWith(color: palette.amber),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHighConfidenceTrapCard(ThemeData theme, EduStudioPalette palette, EduMockExamReport report) {
    return Container(
      key: EduMockExamSheet.highConfidenceCardKey,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.teacherRedContainer,
        shape: AppShape.outlined(palette.teacherRed.withValues(alpha: 0.45), radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.caution, size: 17, color: palette.onTeacherRedContainer),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '高置信度陷阱（有把握却答错 · ${report.highConfidenceMisses.length} 题）',
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.onTeacherRedContainer),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          for (final g in report.highConfidenceMisses)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '• 第 ${g.question.numberLabel} 题（${g.question.topic.trim().isEmpty ? '综合题' : g.question.topic.trim()}）· 丢 ${formatMockPoints(g.lostPoints)} 分 · ${g.detail}',
                style: theme.textTheme.bodySmall?.copyWith(color: palette.onTeacherRedContainer),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTopicLossCard(ThemeData theme, EduStudioPalette palette, EduMockExamReport report) {
    return Container(
      key: EduMockExamSheet.topicLossesCardKey,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.chart, size: 16, color: palette.accent),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '章节丢分榜（按可追回分值从高到低）',
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          for (final loss in report.topicLosses) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    loss.topic,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Text(
                  loss.lostPoints > 0
                      ? '丢 ${formatMockPoints(loss.lostPoints)} 分（${formatMockPoints(loss.earned)}/${formatMockPoints(loss.max)}）'
                      : '满分（${formatMockPoints(loss.max)}/${formatMockPoints(loss.max)}）',
                  style: AppType.tabular(
                    (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                      color: loss.lostPoints > 0 ? palette.teacherRed : palette.mastery,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: AppShape.radiusXs,
              child: LinearProgressIndicator(
                value: loss.max > 0 ? (loss.earned / loss.max).clamp(0.0, 1.0) : 0.0,
                minHeight: 7,
                backgroundColor: loss.lostPoints > 0 ? palette.teacherRedContainer : palette.surfaceContainer,
                color: loss.lostPoints > 0 ? palette.accent : palette.mastery,
              ),
            ),
            const SizedBox(height: AppSpace.md),
          ],
        ],
      ),
    );
  }

  Widget _buildPacingCard(ThemeData theme, EduStudioPalette palette, EduMockExamReport report) {
    final overtimeGrades = [
      for (final id in report.overtimeQuestionIds) ?report.gradeById(id),
    ];
    return Container(
      key: EduMockExamSheet.pacingCardKey,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.time, size: 16, color: palette.accent),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  '考场节奏与耗时分析',
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            '总用时 ${formatMockExamClock(report.totalElapsedSeconds)} · 平均每题 ${formatMockExamClock(report.averageSecondsPerQuestion.round())}',
            style: AppType.tabular(
              (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(color: palette.inkSecondary),
            ),
          ),
          if (overtimeGrades.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              '耗时瓶颈：${overtimeGrades.map((g) => '第 ${g.question.numberLabel} 题 (${formatMockExamClock(g.response.elapsedSeconds)})').join(' · ')}',
              style: theme.textTheme.bodySmall?.copyWith(color: palette.amber, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReviewCard(ThemeData theme, EduStudioPalette palette, EduMockQuestionGrade grade) {
    final q = grade.question;
    final resp = grade.response;
    final expanded = _expandedReviewIds.contains(q.id);
    final isPass = grade.verdict == EduMockGradeVerdict.correct || grade.verdict == EduMockGradeVerdict.selfAssessedFull;

    final Color badgeBg;
    final Color badgeFg;
    if (isPass) {
      badgeBg = palette.masteryContainer;
      badgeFg = palette.onMasteryContainer;
    } else if (grade.isPendingSelfAssessment) {
      badgeBg = palette.amberContainer;
      badgeFg = palette.onAmberContainer;
    } else {
      badgeBg = palette.teacherRedContainer;
      badgeFg = palette.onTeacherRedContainer;
    }

    final canShowSelfCheckReference =
        (resp.solutionRevealed || resp.selfScoreRatio != null) &&
        (!_hasDurableViewGate || _persistedViewIds.contains(q.id) || !q.hasMaskedSolution);
    final canShowObjectiveReference =
        grade.independentPass ||
        !q.hasMaskedSolution ||
        (_revealedObjectiveIds.contains(q.id) && (!_hasDurableViewGate || _persistedViewIds.contains(q.id)));
    final isRevealing = _revealingQuestionId == q.id;
    final revealFailed = _failedRevealIds.contains(q.id);

    return Container(
      key: EduMockExamSheet.reviewTileKey(q.id),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: AppShape.outlined(
          grade.isHighConfidenceMiss ? palette.teacherRed.withValues(alpha: 0.45) : palette.hairline,
          radius: AppShape.md,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: AppShape.radiusMd,
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedReviewIds.remove(q.id);
                } else {
                  _expandedReviewIds.add(q.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: AppSpace.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('第 ${q.numberLabel} 题', style: theme.textTheme.titleSmall?.copyWith(color: palette.ink)),
                        _StudioBadge(label: grade.verdict.label, bg: badgeBg, fg: badgeFg),
                        if (grade.isHighConfidenceMiss)
                          _StudioBadge(
                            label: '有把握却答错',
                            bg: palette.teacherRedContainer,
                            fg: palette.onTeacherRedContainer,
                          ),
                        Text(
                          '${formatMockPoints(grade.earnedPoints)}/${formatMockPoints(grade.maxPoints)} 分 · ${formatMockExamClock(resp.elapsedSeconds)}',
                          style: AppType.tabular(
                            (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                              color: palette.inkTertiary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded ? AppIcons.collapse : AppIcons.expand,
                    size: 16,
                    color: palette.inkTertiary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    buildSanitizedMockPrompt(q),
                    style: theme.textTheme.bodyMedium?.copyWith(color: palette.ink),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    '你的作答：${resp.userAnswer.trim().isEmpty ? '（未作答）' : resp.userAnswer.trim()}',
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(grade.detail, style: theme.textTheme.bodySmall?.copyWith(color: palette.inkTertiary)),
                  const SizedBox(height: AppSpace.sm),
                  if (grade.isSelfAssessed && !resp.peekedAnswer) ...[
                    if (!canShowSelfCheckReference) ...[
                      if (_session.canRevealPostSubmitSolution(q.id))
                        FilledButton.tonalIcon(
                          key: EduMockExamSheet.revealSelfCheckKey(q.id),
                          onPressed: isRevealing ? null : () => _handleRevealSelfCheck(q),
                          icon: const Icon(AppIcons.showSecret, size: 15),
                          label: Text(isRevealing ? '正在写入账本…' : '已写要点 · 对照参考答案自评'),
                        )
                      else
                        Wrap(
                          spacing: AppSpace.sm,
                          runSpacing: AppSpace.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '本题未填写解题要点，无法直接自评得分；可诚实记 0 分并查看参考。',
                              style: theme.textTheme.bodySmall?.copyWith(color: palette.amber),
                            ),
                            OutlinedButton(
                              key: EduMockExamSheet.selfRateButtonKey(q.id, 0),
                              onPressed: isRevealing ? null : () => _handleConcedeZeroAndReveal(q),
                              child: Text(isRevealing ? '正在写入账本…' : '记 0% 并看解析'),
                            ),
                          ],
                        ),
                      if (revealFailed) _buildRevealFailedNotice(theme, palette, q.id),
                    ] else ...[
                      _buildReferenceBox(theme, palette, q),
                      const SizedBox(height: AppSpace.sm),
                      Text(
                        q.answerStatus != EduAnswerStatus.verified
                            ? '诚实自评（原卷无核验答案，仅用于估算分数，不计自动独立过关）：'
                            : '诚实自评（主观自评不计自动独立过关）：',
                        style: theme.textTheme.labelSmall?.copyWith(color: palette.inkSecondary),
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Wrap(
                        spacing: AppSpace.sm,
                        runSpacing: AppSpace.xs,
                        children: [
                          for (final pct in const [0, 50, 100])
                            ChoiceChip(
                              key: EduMockExamSheet.selfRateButtonKey(q.id, pct),
                              label: Text(
                                pct == 0 ? '0% 未掌握' : (pct == 50 ? '50% 部分对' : '100% 要点全对'),
                              ),
                              selected: resp.selfScoreRatio != null && ((resp.selfScoreRatio! * 100).round() == pct),
                              onSelected: (pct > 0 && resp.userAnswer.trim().isEmpty)
                                  ? null
                                  : (_) {
                                      _applySession(_session.recordSelfRating(q.id, pct / 100.0, now: _now()));
                                    },
                            ),
                        ],
                      ),
                    ],
                  ] else if (canShowObjectiveReference) ...[
                    _buildReferenceBox(theme, palette, q),
                  ] else ...[
                    OutlinedButton.icon(
                      key: EduMockExamSheet.revealReferenceKey(q.id),
                      onPressed: isRevealing ? null : () => _handleRevealObjectiveReference(q),
                      icon: const Icon(AppIcons.showSecret, size: 15),
                      label: Text(isRevealing ? '正在写入账本…' : '记录已看并查看参考答案与解析'),
                    ),
                    if (revealFailed) _buildRevealFailedNotice(theme, palette, q.id),
                  ],
                  if (grade.needsFollowUp) ...[
                    const SizedBox(height: AppSpace.sm),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('错因标签：', style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary)),
                        for (final cat in EduMistakeCategory.values)
                          ChoiceChip(
                            label: Text(cat.shortLabel),
                            selected: resp.mistakeCategory == cat,
                            visualDensity: VisualDensity.compact,
                            onSelected: (selected) {
                              _applySession(_session.setMistakeCategory(q.id, selected ? cat : null, now: _now()));
                            },
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRevealFailedNotice(ThemeData theme, EduStudioPalette palette, String questionId) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xs),
      child: Semantics(
        liveRegion: true,
        child: Text(
          '写入学习账本失败，暂不展示参考答案，请重试。',
          key: EduMockExamSheet.revealErrorKey(questionId),
          style: theme.textTheme.bodySmall?.copyWith(color: palette.teacherRed),
        ),
      ),
    );
  }

  Widget _buildReferenceBox(ThemeData theme, EduStudioPalette palette, EduParsedQuestion q) {
    final answerText = q.maskedAnswer?.trim();
    final explanationText = q.maskedExplanation?.trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.sm),
      decoration: ShapeDecoration(
        color: palette.surfaceLow,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            answerText != null && answerText.isNotEmpty ? '参考答案：$answerText' : '参考答案：原卷未提供标准答案',
            style: theme.textTheme.bodySmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
          ),
          if (explanationText != null && explanationText.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(
              '解析：$explanationText',
              style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Shared Chrome
  // -------------------------------------------------------------------------

  Widget _buildTopBar({
    required ThemeData theme,
    required EduStudioPalette palette,
    required String title,
    required Widget trailing,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
      decoration: BoxDecoration(
        color: palette.card,
        border: Border(bottom: BorderSide(color: palette.hairline, width: 0.75)),
      ),
      child: Row(
        children: [
          Icon(AppIcons.commandTimeout, size: 18, color: palette.accent),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(color: palette.ink),
            ),
          ),
          trailing,
        ],
      ),
    );
  }

  Widget _buildBottomBar({required EduStudioPalette palette, required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
      decoration: BoxDecoration(
        color: palette.card,
        border: Border(top: BorderSide(color: palette.hairline, width: 0.75)),
      ),
      child: child,
    );
  }
}

final class _DraftProbeToken {
  _DraftProbeToken({
    required this.examId,
    required this.hostScope,
    required this.initialEpoch,
    this.catchUpLiveSession = false,
  });

  final String examId;
  final String hostScope;
  final int initialEpoch;
  final bool catchUpLiveSession;
  EduMockExamSession? pendingExitSession;
}

class _StudioBadge extends StatelessWidget {
  const _StudioBadge({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: AppShape.radiusXs),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
