// Pure-Dart deterministic live lesson pacing state machine (`快点 / 慢点 / 来一道`)
// and colloquial Chinese/English study-duration parser with strict recurring-rate
// ambiguity rejection for DSH-EDU.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:math' as math;

/// Active explanation granularity level during an interactive study lesson.
enum EduReviewDepth {
  /// Concise wrap-up / formula & opening-step summary only.
  kept('精简过', 2, 1),

  /// Balanced focus on core derivations and common pitfalls (default).
  rusty('重点过', 1, 2),

  /// Step-by-step expansion from foundational definitions.
  lost('拆细讲', 0, 4);

  const EduReviewDepth(
    this.label,
    this.compressionLevel,
    this.targetSubStepsPerConcept,
  );

  final String label;

  /// Higher means tighter compression (`kept = 2`, `rusty = 1`, `lost = 0`).
  final int compressionLevel;

  /// Baseline sub-step expansion target per concept.
  final int targetSubStepsPerConcept;

  static EduReviewDepth? tryParse(Object? raw) => switch (raw) {
    'kept' => kept,
    'rusty' => rusty,
    'lost' => lost,
    _ => null,
  };
}

/// Structured live-pacing intent emitted by [EduLessonPaceState].
enum EduPaceAction {
  compress('快点'),
  wrapUp('收尾精简'),
  expand('慢点'),
  elaborateMore('再拆细'),
  oneQuestion('来一道'),
  reset('恢复默认');

  const EduPaceAction(this.label);

  final String label;

  static EduPaceAction? tryParse(Object? raw) => switch (raw) {
    'compress' => compress,
    'wrapUp' => wrapUp,
    'expand' => expand,
    'elaborateMore' => elaborateMore,
    'oneQuestion' => oneQuestion,
    'reset' => reset,
    _ => null,
  };
}

/// Machine-readable pacing directive emitted on each state transition.
/// Replaces brittle free-text prompt hacks with explicit structured parameters.
final class EduPaceCommand {
  const EduPaceCommand({
    required this.sequence,
    required this.action,
    required this.targetDepth,
    required this.anchorStepIndex,
    this.requestConciseWrapUp = false,
    this.expandFromAnchor = false,
    required this.subStepGranularity,
    this.requireClosedBookCheck = false,
    this.preservesLectureCursor = false,
    this.honestCheckReminder = '',
  });

  final int sequence;
  final EduPaceAction action;
  final EduReviewDepth targetDepth;

  /// 0-based active board step anchor where this directive applies.
  final int anchorStepIndex;

  /// True when `faster()` is triggered while already at [EduReviewDepth.kept].
  final bool requestConciseWrapUp;

  /// True when `slower()` expands the current concept from [anchorStepIndex].
  final bool expandFromAnchor;

  /// Target sub-step count per concept (`1`, `2`, `4`, `6`, `8`).
  final int subStepGranularity;

  /// True on `oneQuestion`, enforcing closed-book verification before marking done.
  final bool requireClosedBookCheck;

  /// True when the active lecture step cursor must remain intact across the check.
  final bool preservesLectureCursor;

  /// Explicit anti-self-deception reminder paired with closed-book check requests.
  final String honestCheckReminder;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'action': action.name,
    'targetDepth': targetDepth.name,
    'anchorStepIndex': anchorStepIndex,
    if (requestConciseWrapUp) 'requestConciseWrapUp': true,
    if (expandFromAnchor) 'expandFromAnchor': true,
    'subStepGranularity': subStepGranularity,
    if (requireClosedBookCheck) 'requireClosedBookCheck': true,
    if (preservesLectureCursor) 'preservesLectureCursor': true,
    if (honestCheckReminder.isNotEmpty) 'honestCheckReminder': honestCheckReminder,
  };

  static EduPaceCommand? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final seq = _parsePositiveInt(raw['sequence']);
    final action = EduPaceAction.tryParse(raw['action']);
    final depth = EduReviewDepth.tryParse(raw['targetDepth']);
    final anchor = _parseNonNegativeInt(raw['anchorStepIndex']);
    final granularity = _parsePositiveInt(raw['subStepGranularity']);
    if (seq == null || action == null || depth == null || anchor == null || granularity == null) {
      return null;
    }
    return EduPaceCommand(
      sequence: seq,
      action: action,
      targetDepth: depth,
      anchorStepIndex: anchor,
      requestConciseWrapUp: raw['requestConciseWrapUp'] == true,
      expandFromAnchor: raw['expandFromAnchor'] == true,
      subStepGranularity: granularity,
      requireClosedBookCheck: raw['requireClosedBookCheck'] == true,
      preservesLectureCursor: raw['preservesLectureCursor'] == true,
      honestCheckReminder: raw['honestCheckReminder'] is String ? raw['honestCheckReminder'] as String : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPaceCommand &&
          sequence == other.sequence &&
          action == other.action &&
          targetDepth == other.targetDepth &&
          anchorStepIndex == other.anchorStepIndex &&
          requestConciseWrapUp == other.requestConciseWrapUp &&
          expandFromAnchor == other.expandFromAnchor &&
          subStepGranularity == other.subStepGranularity &&
          requireClosedBookCheck == other.requireClosedBookCheck &&
          preservesLectureCursor == other.preservesLectureCursor &&
          honestCheckReminder == other.honestCheckReminder;

  @override
  int get hashCode => Object.hash(
    sequence,
    action,
    targetDepth,
    anchorStepIndex,
    requestConciseWrapUp,
    expandFromAnchor,
    subStepGranularity,
    requireClosedBookCheck,
    preservesLectureCursor,
    honestCheckReminder,
  );
}

List<int> _parsePendingSequences(Object? raw) => List.unmodifiable({
  if (raw is List)
    for (final item in raw)
      if (item is int && item > 0) item,
});

/// Lightweight undo snapshot stored inside [EduLessonPaceState.history].
final class EduLessonPaceMemento {
  const EduLessonPaceMemento({
    required this.depth,
    required this.activeStepIndex,
    required this.wrapUpRequested,
    required this.extraExpansionLevel,
    required this.pendingCheckSequences,
    this.pausedLectureStepIndex,
    this.queuedCommandCount = 0,
  });

  final EduReviewDepth depth;
  final int activeStepIndex;
  final bool wrapUpRequested;
  final int extraExpansionLevel;
  final List<int> pendingCheckSequences;
  int get pendingCheckCount => pendingCheckSequences.length;
  final int? pausedLectureStepIndex;
  final int queuedCommandCount;

  // Undo may restore a pacing change, but never an already settled check.
  EduLessonPaceMemento _withoutCheck(int sequence) {
    if (!pendingCheckSequences.contains(sequence)) return this;
    return EduLessonPaceMemento(
      depth: depth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wrapUpRequested,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: List.unmodifiable(pendingCheckSequences.where((s) => s != sequence)),
      pausedLectureStepIndex: pendingCheckCount == 1 ? null : pausedLectureStepIndex,
      queuedCommandCount: queuedCommandCount,
    );
  }

  Map<String, Object?> toJson() => {
    'depth': depth.name,
    'activeStepIndex': activeStepIndex,
    if (wrapUpRequested) 'wrapUpRequested': true,
    if (extraExpansionLevel > 0) 'extraExpansionLevel': extraExpansionLevel,
    if (pendingCheckCount > 0) 'pendingCheckSequences': pendingCheckSequences,
    if (pausedLectureStepIndex != null) 'pausedLectureStepIndex': pausedLectureStepIndex,
    if (queuedCommandCount > 0) 'queuedCommandCount': queuedCommandCount,
  };

  static EduLessonPaceMemento? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final depth = EduReviewDepth.tryParse(raw['depth']);
    final step = _parseNonNegativeInt(raw['activeStepIndex']);
    if (depth == null || step == null) return null;
    final pending = _parsePendingSequences(raw['pendingCheckSequences']);
    return EduLessonPaceMemento(
      depth: depth,
      activeStepIndex: step,
      wrapUpRequested: raw['wrapUpRequested'] == true,
      extraExpansionLevel: _parseNonNegativeInt(raw['extraExpansionLevel']) ?? 0,
      pendingCheckSequences: pending,
      pausedLectureStepIndex: pending.isEmpty ? null : _parseNonNegativeInt(raw['pausedLectureStepIndex']),
      queuedCommandCount: _parseNonNegativeInt(raw['queuedCommandCount']) ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduLessonPaceMemento &&
          depth == other.depth &&
          activeStepIndex == other.activeStepIndex &&
          wrapUpRequested == other.wrapUpRequested &&
          extraExpansionLevel == other.extraExpansionLevel &&
          _listEquals(pendingCheckSequences, other.pendingCheckSequences) &&
          pausedLectureStepIndex == other.pausedLectureStepIndex &&
          queuedCommandCount == other.queuedCommandCount;

  @override
  int get hashCode => Object.hash(
    depth,
    activeStepIndex,
    wrapUpRequested,
    extraExpansionLevel,
    Object.hashAll(pendingCheckSequences),
    pausedLectureStepIndex,
    queuedCommandCount,
  );
}

/// Pair returned by every pacing transition: updated state + structured command.
final class EduPaceTransition {
  const EduPaceTransition({
    required this.state,
    required this.command,
  });

  final EduLessonPaceState state;
  final EduPaceCommand command;
}

/// Immutable live in-lesson pacing state machine supporting `快点`, `慢点`,
/// `来一道` (preserving step cursor + closed-book verification honesty), busy
/// command queuing, multi-step `undo()`, `resetToDefault()`, and JSON round-trip.
final class EduLessonPaceState {
  const EduLessonPaceState({
    this.depth = EduReviewDepth.rusty,
    this.defaultDepth = EduReviewDepth.rusty,
    this.activeStepIndex = 0,
    this.wrapUpRequested = false,
    this.extraExpansionLevel = 0,
    this.pendingCheckSequences = const [],
    this.completedCheckCount = 0,
    this.pausedLectureStepIndex,
    this.commandSeq = 0,
    this.lastCommand,
    this.queuedCommands = const [],
    this.history = const [],
  });

  static const int maxHistoryDepth = 16;

  final EduReviewDepth depth;
  final EduReviewDepth defaultDepth;
  final int activeStepIndex;
  final bool wrapUpRequested;
  final int extraExpansionLevel;
  final List<int> pendingCheckSequences;
  int get pendingCheckCount => pendingCheckSequences.length;
  final int completedCheckCount;
  final int? pausedLectureStepIndex;
  final int commandSeq;
  final EduPaceCommand? lastCommand;
  final List<EduPaceCommand> queuedCommands;
  final List<EduLessonPaceMemento> history;

  bool get canUndo => history.isNotEmpty;

  bool get isDefault =>
      depth == defaultDepth &&
      !wrapUpRequested &&
      extraExpansionLevel == 0 &&
      pendingCheckCount == 0;

  /// Effective sub-step target combining active [depth] and extra elaborations.
  int get effectiveSubStepGranularity =>
      depth.targetSubStepsPerConcept + (depth == EduReviewDepth.lost ? extraExpansionLevel * 2 : 0);

  /// Honest reminder preventing the `done = taught` illusion.
  String get honestStatusNote {
    if (pendingCheckCount > 0) {
      return '待闭卷检验 $pendingCheckCount 题 · 保留第 ${activeStepIndex + 1} 步进度';
    }
    if (completedCheckCount == 0) {
      return '听懂不等于独立会做，可随时点「来一道」闭卷验真';
    }
    return '已独立完成 $completedCheckCount 次闭卷检验';
  }

  EduLessonPaceMemento _snapshot() => EduLessonPaceMemento(
    depth: depth,
    activeStepIndex: activeStepIndex,
    wrapUpRequested: wrapUpRequested,
    extraExpansionLevel: extraExpansionLevel,
    pendingCheckSequences: pendingCheckSequences,
    pausedLectureStepIndex: pausedLectureStepIndex,
    queuedCommandCount: queuedCommands.length,
  );

  List<EduLessonPaceMemento> _pushHistory() {
    final next = [...history, _snapshot()];
    if (next.length > maxHistoryDepth) {
      return List.unmodifiable(next.sublist(next.length - maxHistoryDepth));
    }
    return List.unmodifiable(next);
  }

  /// Steps depth toward [EduReviewDepth.kept], or requests a concise wrap-up
  /// when already at [EduReviewDepth.kept].
  EduPaceTransition faster({bool queueIfBusy = false}) {
    final wasKept = depth == EduReviewDepth.kept;
    final nextDepth = switch (depth) {
      EduReviewDepth.lost => EduReviewDepth.rusty,
      EduReviewDepth.rusty => EduReviewDepth.kept,
      EduReviewDepth.kept => EduReviewDepth.kept,
    };
    final nextSeq = commandSeq + 1;
    final cmd = EduPaceCommand(
      sequence: nextSeq,
      action: wasKept ? EduPaceAction.wrapUp : EduPaceAction.compress,
      targetDepth: nextDepth,
      anchorStepIndex: activeStepIndex,
      requestConciseWrapUp: wasKept,
      expandFromAnchor: false,
      subStepGranularity: nextDepth.targetSubStepsPerConcept,
    );
    final nextState = EduLessonPaceState(
      depth: nextDepth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wasKept,
      extraExpansionLevel: 0,
      pendingCheckSequences: pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: pausedLectureStepIndex,
      commandSeq: nextSeq,
      lastCommand: cmd,
      queuedCommands: queueIfBusy ? List.unmodifiable([...queuedCommands, cmd]) : queuedCommands,
      history: _pushHistory(),
    );
    return EduPaceTransition(state: nextState, command: cmd);
  }

  /// Steps depth toward [EduReviewDepth.lost], expanding the active concept
  /// into finer sub-steps from [activeStepIndex].
  EduPaceTransition slower({bool queueIfBusy = false}) {
    final wasLost = depth == EduReviewDepth.lost;
    final nextDepth = switch (depth) {
      EduReviewDepth.kept => EduReviewDepth.rusty,
      EduReviewDepth.rusty => EduReviewDepth.lost,
      EduReviewDepth.lost => EduReviewDepth.lost,
    };
    final nextExtra = wasLost ? math.min(2, extraExpansionLevel + 1) : 0;
    final nextSeq = commandSeq + 1;
    final cmd = EduPaceCommand(
      sequence: nextSeq,
      action: wasLost ? EduPaceAction.elaborateMore : EduPaceAction.expand,
      targetDepth: nextDepth,
      anchorStepIndex: activeStepIndex,
      requestConciseWrapUp: false,
      expandFromAnchor: true,
      subStepGranularity: nextDepth.targetSubStepsPerConcept + (nextDepth == EduReviewDepth.lost ? nextExtra * 2 : 0),
    );
    final nextState = EduLessonPaceState(
      depth: nextDepth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: false,
      extraExpansionLevel: nextExtra,
      pendingCheckSequences: pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: pausedLectureStepIndex,
      commandSeq: nextSeq,
      lastCommand: cmd,
      queuedCommands: queueIfBusy ? List.unmodifiable([...queuedCommands, cmd]) : queuedCommands,
      history: _pushHistory(),
    );
    return EduPaceTransition(state: nextState, command: cmd);
  }

  /// Requests an immediate 1-item closed-book verification check without
  /// losing [activeStepIndex], incrementing [pendingCheckCount].
  EduPaceTransition requestOneQuestion({bool queueIfBusy = false}) {
    final nextSeq = commandSeq + 1;
    final anchor = pausedLectureStepIndex ?? activeStepIndex;
    final cmd = EduPaceCommand(
      sequence: nextSeq,
      action: EduPaceAction.oneQuestion,
      targetDepth: depth,
      anchorStepIndex: anchor,
      requestConciseWrapUp: false,
      expandFromAnchor: false,
      subStepGranularity: effectiveSubStepGranularity,
      requireClosedBookCheck: true,
      preservesLectureCursor: true,
      honestCheckReminder: '听懂不等于会做：请先闭卷独立完成这道检验题，再从第 ${anchor + 1} 步继续主线讲解。',
    );
    final nextState = EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wrapUpRequested,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: List.unmodifiable([...pendingCheckSequences, nextSeq]),
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: anchor,
      commandSeq: nextSeq,
      lastCommand: cmd,
      queuedCommands: queueIfBusy ? List.unmodifiable([...queuedCommands, cmd]) : queuedCommands,
      history: _pushHistory(),
    );
    return EduPaceTransition(state: nextState, command: cmd);
  }

  /// Pass the original [EduPaceCommand.sequence] for asynchronous callbacks.
  /// Only a single pending question can be settled without an explicit ID.
  EduLessonPaceState completeClosedBookCheck({required bool passedIndependently, int? requestSequence}) {
    final sequence = requestSequence ?? (pendingCheckCount == 1 ? pendingCheckSequences.single : null);
    if (sequence == null || !pendingCheckSequences.contains(sequence)) return this;
    final remaining = List<int>.unmodifiable(pendingCheckSequences.where((s) => s != sequence));
    return EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wrapUpRequested,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: remaining,
      completedCheckCount: passedIndependently ? completedCheckCount + 1 : completedCheckCount,
      pausedLectureStepIndex: remaining.isEmpty ? null : pausedLectureStepIndex,
      commandSeq: commandSeq,
      lastCommand: lastCommand,
      queuedCommands: queuedCommands,
      history: List.unmodifiable(history.map((snapshot) => snapshot._withoutCheck(sequence))),
    );
  }

  /// Advances the active lecture anchor cursor cleanly and clears any stale
  /// wrap-up request from the prior step.
  EduLessonPaceState advanceToStep(int stepIndex) {
    final clamped = math.max(0, stepIndex);
    return EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: clamped,
      wrapUpRequested: false,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: pausedLectureStepIndex,
      commandSeq: commandSeq,
      lastCommand: lastCommand,
      queuedCommands: queuedCommands,
      history: history,
    );
  }

  /// Drains commands queued while the lecture/board stream was busy.
  ({EduLessonPaceState state, List<EduPaceCommand> flushed}) flushQueuedCommands() {
    if (queuedCommands.isEmpty) {
      return (state: this, flushed: const <EduPaceCommand>[]);
    }
    final flushed = queuedCommands;
    final cleared = EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wrapUpRequested,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: pausedLectureStepIndex,
      commandSeq: commandSeq,
      lastCommand: lastCommand,
      queuedCommands: const [],
      history: history,
    );
    return (state: cleared, flushed: flushed);
  }

  /// Reverts the most recent pacing adjustment (`faster`/`slower`/`oneQuestion`/`reset`)
  /// and drops any still-queued command added by that undone transition.
  EduLessonPaceState undo() {
    if (history.isEmpty) return this;
    final prev = history.last;
    final keepQueued = math.min(queuedCommands.length, prev.queuedCommandCount);
    return EduLessonPaceState(
      depth: prev.depth,
      defaultDepth: defaultDepth,
      activeStepIndex: prev.activeStepIndex,
      wrapUpRequested: prev.wrapUpRequested,
      extraExpansionLevel: prev.extraExpansionLevel,
      pendingCheckSequences: prev.pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: prev.pausedLectureStepIndex,
      commandSeq: commandSeq,
      lastCommand: lastCommand,
      queuedCommands: keepQueued == queuedCommands.length
          ? queuedCommands
          : List.unmodifiable(queuedCommands.sublist(0, keepQueued)),
      history: List.unmodifiable(history.sublist(0, history.length - 1)),
    );
  }

  /// Resets pacing back to [defaultDepth], preserving undo history.
  EduPaceTransition resetToDefault({bool queueIfBusy = false}) {
    final nextSeq = commandSeq + 1;
    final cmd = EduPaceCommand(
      sequence: nextSeq,
      action: EduPaceAction.reset,
      targetDepth: defaultDepth,
      anchorStepIndex: activeStepIndex,
      subStepGranularity: defaultDepth.targetSubStepsPerConcept,
    );
    final nextState = EduLessonPaceState(
      depth: defaultDepth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: false,
      extraExpansionLevel: 0,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: null,
      commandSeq: nextSeq,
      lastCommand: cmd,
      queuedCommands: queueIfBusy ? List.unmodifiable([...queuedCommands, cmd]) : const [],
      history: _pushHistory(),
    );
    return EduPaceTransition(state: nextState, command: cmd);
  }

  Map<String, Object?> toJson() => {
    'depth': depth.name,
    'defaultDepth': defaultDepth.name,
    'activeStepIndex': activeStepIndex,
    if (wrapUpRequested) 'wrapUpRequested': true,
    if (extraExpansionLevel > 0) 'extraExpansionLevel': extraExpansionLevel,
    if (pendingCheckCount > 0) 'pendingCheckSequences': pendingCheckSequences,
    if (completedCheckCount > 0) 'completedCheckCount': completedCheckCount,
    if (pausedLectureStepIndex != null) 'pausedLectureStepIndex': pausedLectureStepIndex,
    'commandSeq': commandSeq,
    if (lastCommand != null) 'lastCommand': lastCommand!.toJson(),
    if (queuedCommands.isNotEmpty) 'queuedCommands': [for (final c in queuedCommands) c.toJson()],
    if (history.isNotEmpty) 'history': [for (final h in history) h.toJson()],
  };

  static EduLessonPaceState? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final depth = EduReviewDepth.tryParse(raw['depth']);
    if (depth == null) return null;
    final defaultDepth = EduReviewDepth.tryParse(raw['defaultDepth']) ?? EduReviewDepth.rusty;
    final queued = <EduPaceCommand>[
      if (raw['queuedCommands'] case final List list)
        for (final item in list) ?EduPaceCommand.tryFromJson(item),
    ];
    final hist = <EduLessonPaceMemento>[
      if (raw['history'] case final List list)
        for (final item in list) ?EduLessonPaceMemento.tryFromJson(item),
    ];
    // A legacy count alone cannot identify an outstanding request.
    final pending = _parsePendingSequences(raw['pendingCheckSequences']);
    return EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: _parseNonNegativeInt(raw['activeStepIndex']) ?? 0,
      wrapUpRequested: raw['wrapUpRequested'] == true,
      extraExpansionLevel: (_parseNonNegativeInt(raw['extraExpansionLevel']) ?? 0).clamp(0, 2),
      pendingCheckSequences: pending,
      completedCheckCount: _parseNonNegativeInt(raw['completedCheckCount']) ?? 0,
      pausedLectureStepIndex: pending.isEmpty ? null : _parseNonNegativeInt(raw['pausedLectureStepIndex']),
      commandSeq: _parseNonNegativeInt(raw['commandSeq']) ?? 0,
      lastCommand: EduPaceCommand.tryFromJson(raw['lastCommand']),
      queuedCommands: List.unmodifiable(queued),
      history: List.unmodifiable(hist.length > maxHistoryDepth ? hist.sublist(hist.length - maxHistoryDepth) : hist),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduLessonPaceState &&
          depth == other.depth &&
          defaultDepth == other.defaultDepth &&
          activeStepIndex == other.activeStepIndex &&
          wrapUpRequested == other.wrapUpRequested &&
          extraExpansionLevel == other.extraExpansionLevel &&
          _listEquals(pendingCheckSequences, other.pendingCheckSequences) &&
          completedCheckCount == other.completedCheckCount &&
          pausedLectureStepIndex == other.pausedLectureStepIndex &&
          commandSeq == other.commandSeq &&
          lastCommand == other.lastCommand &&
          _listEquals(queuedCommands, other.queuedCommands) &&
          _listEquals(history, other.history);

  @override
  int get hashCode => Object.hash(
    depth,
    defaultDepth,
    activeStepIndex,
    wrapUpRequested,
    extraExpansionLevel,
    Object.hashAll(pendingCheckSequences),
    completedCheckCount,
    pausedLectureStepIndex,
    commandSeq,
    lastCommand,
    Object.hashAll(queuedCommands),
    Object.hashAll(history),
  );
}

// ---------------------------------------------------------------------------
// Colloquial Chinese & English Study-Duration Parser
// ---------------------------------------------------------------------------

/// Outcome status of [parseColloquialStudyMinutes].
enum EduDurationParseStatus {
  /// Parsed a concrete finite study budget cleanly.
  ok,

  /// Rejected a recurring/per-day rate (e.g. `每天2小时`, `2h per day`, `daily 1h`)
  /// so the caller asks the learner for a total review span instead of guessing.
  ambiguousRecurring,

  /// Empty, negative, zero, clock-time, absurd, or unrecognized input.
  invalid,
}

/// Structured output of [parseColloquialStudyMinutes], explicitly separating
/// realistic study-budget minutes from wall-clock multi-day spans.
final class EduDurationParseResult {
  const EduDurationParseResult._({
    required this.status,
    this.studyMinutes,
    this.wallClockMinutes,
    this.spanDays,
    this.isMultiDay = false,
    this.isApproximate = false,
    this.clarificationPrompt,
  });

  const EduDurationParseResult.ok({
    required int studyMinutes,
    int? wallClockMinutes,
    int? spanDays,
    bool isMultiDay = false,
    bool isApproximate = false,
  }) : this._(
         status: EduDurationParseStatus.ok,
         studyMinutes: studyMinutes,
         wallClockMinutes: wallClockMinutes ?? studyMinutes,
         spanDays: spanDays,
         isMultiDay: isMultiDay,
         isApproximate: isApproximate,
       );

  const EduDurationParseResult.ambiguousRecurring({
    String clarificationPrompt = '你说的是每天/每周的节奏，还需要告诉我总共有几天或一共能投入多少小时，我才能准确排路线。',
  }) : this._(
         status: EduDurationParseStatus.ambiguousRecurring,
         clarificationPrompt: clarificationPrompt,
       );

  const EduDurationParseResult.invalid({
    String clarificationPrompt = '未能识别有效的复习总时长，请告诉我具体时间（如「45 分钟」「2 小时」或「3 天」）。',
  }) : this._(
         status: EduDurationParseStatus.invalid,
         clarificationPrompt: clarificationPrompt,
       );

  final EduDurationParseStatus status;

  /// Realistic study-budget minutes (`360` per full study day, exact minutes
  /// for sub-day budgets). Null unless [status] is [EduDurationParseStatus.ok].
  final int? studyMinutes;

  /// Calendar wall-clock minutes (`1440` per full day; equals [studyMinutes]
  /// for single-session inputs).
  final int? wallClockMinutes;

  /// Whole-day span when expressed in days/weeks (`1` for `一天`, `3` for `三天`,
  /// `7` for `一周`), else `null`.
  final int? spanDays;

  /// True for multi-day spans (`spanDays != null && spanDays! > 1`).
  final bool isMultiDay;

  /// True for colloquial blocks (`一晚上`, `一下午`) or fuzzy ranges (`两三个小时`).
  final bool isApproximate;

  /// Actionable prompt for the UI when [status] is not [EduDurationParseStatus.ok].
  final String? clarificationPrompt;

  bool get isOk => status == EduDurationParseStatus.ok && studyMinutes != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDurationParseResult &&
          status == other.status &&
          studyMinutes == other.studyMinutes &&
          wallClockMinutes == other.wallClockMinutes &&
          spanDays == other.spanDays &&
          isMultiDay == other.isMultiDay &&
          isApproximate == other.isApproximate &&
          clarificationPrompt == other.clarificationPrompt;

  @override
  int get hashCode => Object.hash(
    status,
    studyMinutes,
    wallClockMinutes,
    spanDays,
    isMultiDay,
    isApproximate,
    clarificationPrompt,
  );

  @override
  String toString() =>
      'EduDurationParseResult(status: ${status.name}, studyMinutes: $studyMinutes, '
      'wallClockMinutes: $wallClockMinutes, spanDays: $spanDays, isMultiDay: $isMultiDay, '
      'isApproximate: $isApproximate)';
}

/// Sustainable study minutes assumed per full day (`6 hours / day`).
const int kEduStudyMinutesPerFullDay = 360;

/// Maximum accepted span (`60` calendar days) to reject absurd typos like `999天`.
const int _kMaxSpanDays = 60;
const int _kMaxDirectStudyMinutes = 24 * 60 * 14; // 14 full days of raw hours

// Strict recurring / per-day / per-week rate patterns (MUST reject!).
final _kChineseRecurringRe = RegExp(
  r'(?:每天|每日|每晚|每早|每上午|每下午|每周|每星期|每礼拜|每月|天天|日均|平均每(?:天|日|周)|每(?:天|日|晚|周)\s*[学看刷抽花]|/\s*(?:天|日|周|星期))',
);

// Colloquial Chinese per-day rate without `每`, e.g. `一天2小时`, `一天两小时`, `一天学1.5小时`, `一周3小时`.
final _kImplicitChineseRateRe = RegExp(
  r'(?:^|[^\d一二两三四五六七八九十])(?:一|1)\s*(?:天|日|周|星期|礼拜)(?:(?:学|看|刷|抽|花|大概|约|左右)?\s*)(?:半|[一二两三四五六七八九十]+|\d+(?:\.\d+)?)\s*(?:个?小时|钟头|分钟|分|(?:h|hr|hrs|hours?|min|mins|minutes?)\b)',
  caseSensitive: false,
);

final _kEnglishRecurringRe = RegExp(
  r'(?:\b(?:daily|nightly|weekly|monthly)\b|\b(?:per|every|each)\s+(?:day|night|morning|afternoon|evening|week|month)\b|/\s*(?:day|d|wk|week)\b|\b\d+(?:\.\d+)?\s*(?:h|hr|hrs|hours?|m|min|mins|minutes?)\s+a\s+(?:day|week|night)\b)',
  caseSensitive: false,
);

// Negative value guard (e.g. `-30分钟`, `-2h`, `负两小时`).
final _kNegativeDurationRe = RegExp(
  r'(?:(?:^|[\s,，(（])-\s*\d|负\s*[一二两三四五六七八九十\d])',
);

// Zero duration guard (e.g. `0分钟`, `0小时`, `0天`, `零分钟`, `0h`, `0 min`).
final _kZeroDurationRe = RegExp(
  r'(?:^|[^\d.])(?:0+(?:\.0+)?|零)\s*(?:个?小时|钟头|分钟|分|天|日|周|星期|h|hr|hrs|hours?|m|min|mins|minutes?|days?|weeks?)(?:\b|$|[^\d])',
  caseSensitive: false,
);

// Clock time guard (e.g. `下午3点`, `晚上8点半`, `14:30`, `3pm`) — not a duration!
final _kClockTimeRe = RegExp(
  r'(?:(?:\d{1,2}|[一二两三四五六七八九十]{1,3})\s*点(?:半|\d{1,2}分?)?|\b\d{1,2}:\d{2}\b|\b\d{1,2}\s*(?:am|pm)\b)',
  caseSensitive: false,
);

// Compound hours + minutes: `1小时30分`, `2小时15分钟`, `1h 30m`, `2h30min`, `一小时二十分钟`.
final _kCompoundHourMinRe = RegExp(
  r'([一二两三四五六七八九十百]+|\d+)\s*(?:个?小时|钟头|h|hr|hrs|hours?)\s*(?:零\s*)?(?:([一二两三四五六七八九十百]+|\d+)\s*(?:分钟|分(?![数钟])|minutes?|mins?|min|m(?![a-zA-Z]))|(半))',
  caseSensitive: false,
);

// Half-hour / N-and-a-half hours: `半小时`, `半个小时`, `一个半小时`, `两个半小时`, `1个半小时`, `1小时半`, `half an hour`.
final _kChineseHalfHourRe = RegExp(
  r'(?:([一二两三四五六七八九十]+|\d+)\s*个?\s*半\s*(?:小时|钟头)|([一二两三四五六七八九十]+|\d+)\s*(?:个?小时|钟头)\s*半|半\s*个?\s*(?:小时|钟头))',
);

final _kEnglishHalfHourRe = RegExp(r'\bhalf\s+(?:an?\s+)?hour\b', caseSensitive: false);

// Fuzzy Chinese adjacent-number hour range: `两三个小时`, `一两小时`, `三四个小时`, `一两个小时`.
final _kChineseFuzzyHourRangeRe = RegExp(
  r'([一二两三四五六七八九])([二三四五六七八九十])\s*个?\s*(?:小时|钟头)',
);

// Explicit numeric range with unit: `2-3小时`, `1.5~2.5h`, `30-45分钟`, `2-3天`, `2 to 3 hours`.
final _kNumericRangeRe = RegExp(
  r'(\d+(?:\.\d+)?)\s*(?:[-~～至到]|\bto\b)\s*(\d+(?:\.\d+)?)\s*(?:个?(小时)|钟头|(分钟)|分|(天)|日|(周|星期|礼拜)|(hours?|hrs?|h)|(minutes?|mins?|min|m)|(days?)|(weeks?|wks?))(?=$|[\s,，。！!？?]|[^\w])',
  caseSensitive: false,
);

// Standard single hour expression: `两小时`, `2h`, `2.5小时`, `1.5 hrs`, `两个小时`, `two hours`.
final _kHourRe = RegExp(
  r'(?:([一二两三四五六七八九十百]+|\d+(?:\.\d+)?)\s*(?:个?\s*(?:小时|钟头)|(?:hours?|hrs?|h)(?=$|[\s,，。！!？?]|[^a-zA-Z]))|\b(an?|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:hours?|hrs?)\b)',
  caseSensitive: false,
);

// Score phrase guard so exam targets like `目标考90分` or `满分100分` are never misread as minutes.
final _kExamScorePhraseRe = RegExp(
  r'(?:考|拿|得|满分|目标|总分|及格|提|涨|差|丢)\s*(?:[一二两三四五六七八九十百]+|\d+(?:\.\d+)?)\s*分(?!钟)',
);

// Standard minute expression: `四十五分钟`, `90min`, `45m`, `30 minutes`, `十五分`.
final _kMinuteRe = RegExp(
  r'(?:([一二两三四五六七八九十百]+|\d+(?:\.\d+)?)\s*(?:分钟|分(?![数钟])|(?:minutes?|mins?|min|m)(?=$|[\s,，。！!？?]|[^a-zA-Z]))|\b(fifteen|twenty|thirty|forty(?:-five)?|fifty|sixty|ninety)\s+(?:minutes?|mins?)\b)',
  caseSensitive: false,
);

// Quarter-hour expressions: `一刻钟` (15), `三刻钟` (45).
final _kQuarterHourRe = RegExp(r'([一二两三123])\s*刻钟');

// Fuzzy Chinese day range: `两三天`, `一两天`, `三四天`.
final _kChineseFuzzyDayRangeRe = RegExp(r'([一二两三四五六七八九])([二三四五六七八九十])\s*(?:天|日)');

// Half-day / N-and-a-half days: `一天半`, `两天半`, `1.5天`, `半天`.
final _kChineseHalfDayRe = RegExp(r'([一二两三四五六七八九十]+|\d+)\s*(?:天|日)\s*半');

// Full/multi-day expressions: `一整天`, `一天`, `三天`, `2 days`, `one day`, `full day`.
final _kDayRe = RegExp(
  r'(?:(一整|整整一|整|全)\s*(?:天|日)|([一二两三四五六七八九十百]+|\d+(?:\.\d+)?)\s*(?:整?天|日)|(?:(\d+(?:\.\d+)?|one|two|three|four|five|six|seven|a|an|full)\s*days?)\b)',
  caseSensitive: false,
);

// Week expressions: `一周`, `一个星期`, `两周`, `半周`, `1 week`, `two weeks`.
final _kWeekRe = RegExp(
  r'(?:(半)\s*(?:个?星期|周|个?礼拜)|([一二两三四五六七八九十]+|\d+(?:\.\d+)?)\s*(?:个?星期|周|个?礼拜)|\b(\d+(?:\.\d+)?|one|two|three|four|a)\s*(?:weeks?|wks?)\b)',
  caseSensitive: false,
);

// Colloquial time-of-day blocks (`一晚上`, `今晚`, `一下午`, `一上午`, `半天`, `通宵`).
final _kEveningAfternoonMorningRe = RegExp(
  r'(?:一(?:个|整)?(?:晚上|晚|下午|上午|早上)|今(?:天)?(?:晚上|晚|下午|上午)|半(?:天|日)|\b(?:tonight|this\s+(?:evening|afternoon|morning)|(?:one|an?)\s+(?:evening|afternoon|morning)|half\s+(?:a\s+)?day)\b)',
  caseSensitive: false,
);

final _kAllNighterRe = RegExp(r'(?:通宵|一整夜|一宿|\ball[- ]?nighter\b)', caseSensitive: false);

/// Deterministically parses colloquial Chinese and English total study duration
/// strings into structured [EduDurationParseResult].
///
/// Explicitly distinguishes realistic study-budget minutes from multi-day
/// calendar spans (`一整天` -> `360` study-min / `1440` wall-clock; `三天` ->
/// `1080` study-min / `4320` wall-clock, `isMultiDay: true`) and rejects
/// recurring per-day rates (`每天2小时`, `2h per day`, `daily 1h`) as
/// [EduDurationParseStatus.ambiguousRecurring].
EduDurationParseResult parseColloquialStudyMinutes(String rawInput) {
  final normalized = _normalizeDurationInput(rawInput);
  if (normalized.isEmpty) return const EduDurationParseResult.invalid();

  // 1. Reject recurring / per-day / per-week rates first.
  if (_kChineseRecurringRe.hasMatch(normalized) ||
      _kEnglishRecurringRe.hasMatch(normalized) ||
      _kImplicitChineseRateRe.hasMatch(normalized)) {
    return const EduDurationParseResult.ambiguousRecurring();
  }

  // 2. Reject negative or explicit zero durations.
  if (_kNegativeDurationRe.hasMatch(normalized) || _kZeroDurationRe.hasMatch(normalized)) {
    return const EduDurationParseResult.invalid();
  }

  // 3. Explicit numeric range with unit (`2-3小时`, `30-45分钟`, `2-3天`).
  final rangeMatch = _kNumericRangeRe.firstMatch(normalized);
  if (rangeMatch != null) {
    final low = double.tryParse(rangeMatch.group(1)!);
    final high = double.tryParse(rangeMatch.group(2)!);
    if (low == null || high == null || low <= 0 || high <= 0 || high < low) {
      return const EduDurationParseResult.invalid();
    }
    final mid = (low + high) / 2.0;
    final isHour = rangeMatch.group(3) != null || rangeMatch.group(7) != null || rangeMatch.group(0)!.contains('钟头');
    final isMin = rangeMatch.group(4) != null || rangeMatch.group(8) != null || rangeMatch.group(0)!.contains('分');
    final isDay = rangeMatch.group(5) != null || rangeMatch.group(9) != null || rangeMatch.group(0)!.contains('日');
    final isWeek = rangeMatch.group(6) != null || rangeMatch.group(10) != null;
    if (isWeek) return _buildDayScaleResult(mid * 7.0, isApproximate: true);
    if (isDay) return _buildDayScaleResult(mid, isApproximate: true);
    if (isHour) return _buildSubDayResult((mid * 60.0).round(), isApproximate: true);
    if (isMin) return _buildSubDayResult(mid.round(), isApproximate: true);
  }

  // 4. Fuzzy Chinese hour range (`两三个小时`, `一两小时`).
  final fuzzyHourMatch = _kChineseFuzzyHourRangeRe.firstMatch(normalized);
  if (fuzzyHourMatch != null) {
    final a = _parseChineseNumber(fuzzyHourMatch.group(1)!);
    final b = _parseChineseNumber(fuzzyHourMatch.group(2)!);
    if (a != null && b != null && b > a && b - a <= 2) {
      final midHours = (a + b) / 2.0;
      return _buildSubDayResult((midHours * 60.0).round(), isApproximate: true);
    }
  }

  // 5. Fuzzy Chinese day range (`两三天`, `一两天`).
  final fuzzyDayMatch = _kChineseFuzzyDayRangeRe.firstMatch(normalized);
  if (fuzzyDayMatch != null) {
    final a = _parseChineseNumber(fuzzyDayMatch.group(1)!);
    final b = _parseChineseNumber(fuzzyDayMatch.group(2)!);
    if (a != null && b != null && b > a && b - a <= 2) {
      return _buildDayScaleResult((a + b) / 2.0, isApproximate: true);
    }
  }

  // 6. Half-hour / N-and-a-half hours (`半小时`, `半个小时`, `一个半小时`, `1小时半`, `half an hour`).
  final cnHalfHour = _kChineseHalfHourRe.firstMatch(normalized);
  if (cnHalfHour != null) {
    final prefix = cnHalfHour.group(1) ?? cnHalfHour.group(2);
    if (prefix == null) {
      return const EduDurationParseResult.ok(studyMinutes: 30);
    }
    final whole = _parseFlexibleNumber(prefix);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult(((whole + 0.5) * 60.0).round());
  }
  if (_kEnglishHalfHourRe.hasMatch(normalized)) {
    return const EduDurationParseResult.ok(studyMinutes: 30);
  }

  // 7. Compound hours + minutes (`1小时30分`, `2h30m`, `1小时半`).
  final compoundMatch = _kCompoundHourMinRe.firstMatch(normalized);
  if (compoundMatch != null) {
    final hours = _parseFlexibleNumber(compoundMatch.group(1)!);
    final minToken = compoundMatch.group(2);
    final halfToken = compoundMatch.group(3);
    if (hours != null && hours > 0) {
      if (halfToken != null) {
        return _buildSubDayResult(((hours + 0.5) * 60.0).round());
      }
      if (minToken != null) {
        final mins = _parseFlexibleNumber(minToken);
        if (mins != null && mins >= 0 && mins < 60) {
          return _buildSubDayResult((hours * 60.0 + mins).round());
        }
      }
    }
  }

  // 8. Standard explicit hours (`两小时`, `2h`, `2.5小时`, `1.5 hrs`, `two hours`).
  final hourMatch = _kHourRe.firstMatch(normalized);
  if (hourMatch != null) {
    final rawNum = hourMatch.group(1) ?? hourMatch.group(2);
    final hours = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (hours == null || hours <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult((hours * 60.0).round());
  }

  // 9. Standard explicit minutes (`四十五分钟`, `90min`, `45m`, `30 minutes`, `thirty minutes`).
  final withoutScores = normalized.replaceAll(_kExamScorePhraseRe, ' ');
  final minuteMatch = _kMinuteRe.firstMatch(withoutScores);
  if (minuteMatch != null && !_kClockTimeRe.hasMatch(withoutScores)) {
    final rawNum = minuteMatch.group(1) ?? minuteMatch.group(2);
    final mins = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (mins == null || mins <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult(mins.round());
  }

  // 10. Quarter-hour colloquial (`一刻钟`, `三刻钟`).
  final quarterMatch = _kQuarterHourRe.firstMatch(normalized);
  if (quarterMatch != null) {
    final q = _parseFlexibleNumber(quarterMatch.group(1)!);
    if (q != null && q > 0) return _buildSubDayResult((q * 15.0).round());
  }

  // 11. Weeks (`一周`, `一个星期`, `2 weeks`, `半周`).
  final weekMatch = _kWeekRe.firstMatch(normalized);
  if (weekMatch != null) {
    if (weekMatch.group(1) != null) {
      return _buildDayScaleResult(3.5, isApproximate: true);
    }
    final rawNum = weekMatch.group(2) ?? weekMatch.group(3);
    final weeks = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (weeks == null || weeks <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult(weeks * 7.0);
  }

  // 12. Half-day compound (`一天半`, `两天半`).
  final halfDayMatch = _kChineseHalfDayRe.firstMatch(normalized);
  if (halfDayMatch != null) {
    final whole = _parseFlexibleNumber(halfDayMatch.group(1)!);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult(whole + 0.5);
  }

  // 13. Full / multi-day spans (`一整天`, `一天`, `三天`, `3 days`).
  // Check before colloquial time-of-day blocks only when not `今天晚上`/`半天`.
  if (!_kEveningAfternoonMorningRe.hasMatch(normalized)) {
    final dayMatch = _kDayRe.firstMatch(normalized);
    if (dayMatch != null) {
      if (dayMatch.group(1) != null) {
        return _buildDayScaleResult(1.0);
      }
      final rawNum = dayMatch.group(2) ?? dayMatch.group(3);
      final days = rawNum == null ? null : _parseFlexibleNumber(rawNum);
      if (days == null || days <= 0) return const EduDurationParseResult.invalid();
      return _buildDayScaleResult(days);
    }
  }

  // 14. Reject pure clock times (`下午3点`, `晚上8点半`, `14:30`) before colloquial blocks.
  if (_kClockTimeRe.hasMatch(normalized)) {
    return const EduDurationParseResult.invalid();
  }

  // 15. Colloquial time-of-day blocks (`一晚上`, `今晚`, `一下午`, `一上午`, `半天`, `通宵`).
  if (_kAllNighterRe.hasMatch(normalized)) {
    return const EduDurationParseResult.ok(studyMinutes: 300, isApproximate: true);
  }
  if (_kEveningAfternoonMorningRe.hasMatch(normalized)) {
    return const EduDurationParseResult.ok(studyMinutes: 180, isApproximate: true);
  }

  return const EduDurationParseResult.invalid();
}

EduDurationParseResult _buildSubDayResult(int minutes, {bool isApproximate = false}) {
  if (minutes < 1 || minutes > _kMaxDirectStudyMinutes) {
    return const EduDurationParseResult.invalid();
  }
  return EduDurationParseResult.ok(
    studyMinutes: minutes,
    wallClockMinutes: minutes,
    isApproximate: isApproximate,
  );
}

EduDurationParseResult _buildDayScaleResult(double days, {bool isApproximate = false}) {
  if (!days.isFinite || days <= 0 || days > _kMaxSpanDays) {
    return const EduDurationParseResult.invalid();
  }
  final studyMins = (days * kEduStudyMinutesPerFullDay).round();
  final wallMins = (days * 1440.0).round();
  final spanDays = days.ceil();
  return EduDurationParseResult.ok(
    studyMinutes: studyMins,
    wallClockMinutes: wallMins,
    spanDays: spanDays,
    isMultiDay: spanDays > 1,
    isApproximate: isApproximate,
  );
}

String _normalizeDurationInput(String raw) {
  final buf = StringBuffer();
  for (final code in raw.trim().runes) {
    if (code >= 0xFF10 && code <= 0xFF19) {
      // Full-width digits ０..９ -> 0..9.
      buf.writeCharCode(code - 0xFF10 + 0x30);
    } else if (code == 0xFF0E) {
      buf.write('.');
    } else if (code == 0x3000) {
      buf.write(' ');
    } else {
      buf.writeCharCode(code);
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

double? _parseFlexibleNumber(String raw) {
  final clean = raw.trim().toLowerCase();
  if (clean.isEmpty) return null;
  final direct = double.tryParse(clean);
  if (direct != null) return direct;
  const englishWords = <String, double>{
    'a': 1,
    'an': 1,
    'full': 1,
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
    'fifteen': 15,
    'twenty': 20,
    'thirty': 30,
    'forty': 40,
    'forty-five': 45,
    'fifty': 50,
    'sixty': 60,
    'ninety': 90,
  };
  if (englishWords.containsKey(clean)) return englishWords[clean];
  return _parseChineseNumber(clean);
}

double? _parseChineseNumber(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return null;
  const digits = <String, int>{
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '俩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  const units = <String, int>{'十': 10, '百': 100};

  var total = 0;
  var current = 0;
  var sawAny = false;

  for (var i = 0; i < clean.length; i++) {
    final ch = clean[i];
    if (digits.containsKey(ch)) {
      current = digits[ch]!;
      sawAny = true;
    } else if (units.containsKey(ch)) {
      final unit = units[ch]!;
      if (current == 0 && ch == '十' && !sawAny) {
        total += 10;
      } else {
        total += (current == 0 ? 1 : current) * unit;
      }
      current = 0;
      sawAny = true;
    } else {
      return null;
    }
  }
  if (!sawAny) return null;
  return (total + current).toDouble();
}

int? _parsePositiveInt(Object? raw) {
  final v = raw is int ? raw : (raw is num ? raw.toInt() : null);
  return v != null && v > 0 ? v : null;
}

int? _parseNonNegativeInt(Object? raw) {
  final v = raw is int ? raw : (raw is num ? raw.toInt() : null);
  return v != null && v >= 0 ? v : null;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
