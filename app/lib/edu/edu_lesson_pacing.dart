// Pure-Dart deterministic live lesson pacing state machine (`快点 / 慢点 / 来一道`)
// for DSH-EDU. Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.
// Colloquial study-duration parsing lives in `edu_duration_parser.dart` and is
// re-exported here for callers that import `edu_lesson_pacing.dart`.

import 'dart:math' as math;

export 'edu_duration_parser.dart';

/// Active explanation granularity level during an interactive study lesson.
enum EduReviewDepth {
  /// Concise wrap-up / formula & opening-step summary only.
  kept('精简过', 1),

  /// Balanced focus on core derivations and common pitfalls (default).
  rusty('重点过', 2),

  /// Step-by-step expansion from foundational definitions.
  lost('拆细讲', 4);

  const EduReviewDepth(this.label, this.targetSubStepsPerConcept);

  final String label;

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

/// Structured pacing directive payload emitted on each state transition for
/// downstream lecture/board consumers.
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

  static const int maxReminderLength = 256;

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
    final rawReminder = raw['honestCheckReminder'] is String ? raw['honestCheckReminder'] as String : '';
    final reminder = rawReminder.length > maxReminderLength
        ? rawReminder.substring(0, maxReminderLength)
        : rawReminder;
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
      honestCheckReminder: reminder,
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

List<int> _parsePendingSequences(Object? raw) {
  final unique = <int>{
    if (raw is List)
      for (final item in raw)
        if (item is int && item > 0) item,
  }.toList(growable: false);
  if (unique.length > EduLessonPaceState.maxPendingChecks) {
    return List.unmodifiable(unique.sublist(unique.length - EduLessonPaceState.maxPendingChecks));
  }
  return List.unmodifiable(unique);
}

List<EduPaceCommand> _parseQueuedCommands(Object? raw) {
  final commands = <EduPaceCommand>[
    if (raw is List)
      for (final item in raw) ?EduPaceCommand.tryFromJson(item),
  ];
  if (commands.length > EduLessonPaceState.maxQueuedCommands) {
    return List.unmodifiable(commands.sublist(commands.length - EduLessonPaceState.maxQueuedCommands));
  }
  return List.unmodifiable(commands);
}

/// Lightweight undo snapshot stored inside [EduLessonPaceState.history].
final class EduLessonPaceMemento {
  const EduLessonPaceMemento({
    required this.depth,
    required this.activeStepIndex,
    required this.wrapUpRequested,
    required this.extraExpansionLevel,
    required this.pendingCheckSequences,
    this.pausedLectureStepIndex,
    this.lastCommand,
    this.queuedCommands = const [],
  });

  final EduReviewDepth depth;
  final int activeStepIndex;
  final bool wrapUpRequested;
  final int extraExpansionLevel;
  final List<int> pendingCheckSequences;
  int get pendingCheckCount => pendingCheckSequences.length;
  final int? pausedLectureStepIndex;
  final EduPaceCommand? lastCommand;
  final List<EduPaceCommand> queuedCommands;

  // Undo may restore a pacing change, but never an already settled check.
  EduLessonPaceMemento _withoutCheck(int sequence) {
    final hasPending = pendingCheckSequences.contains(sequence);
    final hasQueued = queuedCommands.any((c) => c.sequence == sequence);
    if (!hasPending && !hasQueued) return this;
    final remaining = hasPending
        ? List<int>.unmodifiable(pendingCheckSequences.where((s) => s != sequence))
        : pendingCheckSequences;
    final remainingQueued = hasQueued
        ? List<EduPaceCommand>.unmodifiable(queuedCommands.where((c) => c.sequence != sequence))
        : queuedCommands;
    return EduLessonPaceMemento(
      depth: depth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: wrapUpRequested,
      extraExpansionLevel: extraExpansionLevel,
      pendingCheckSequences: remaining,
      pausedLectureStepIndex: remaining.isEmpty ? null : pausedLectureStepIndex,
      lastCommand: lastCommand,
      queuedCommands: remainingQueued,
    );
  }

  Map<String, Object?> toJson() => {
    'depth': depth.name,
    'activeStepIndex': activeStepIndex,
    if (wrapUpRequested) 'wrapUpRequested': true,
    if (extraExpansionLevel > 0) 'extraExpansionLevel': extraExpansionLevel,
    if (pendingCheckCount > 0) 'pendingCheckSequences': pendingCheckSequences,
    if (pausedLectureStepIndex != null) 'pausedLectureStepIndex': pausedLectureStepIndex,
    if (lastCommand != null) 'lastCommand': lastCommand!.toJson(),
    if (queuedCommands.isNotEmpty) 'queuedCommands': [for (final c in queuedCommands) c.toJson()],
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
      extraExpansionLevel: (_parseNonNegativeInt(raw['extraExpansionLevel']) ?? 0).clamp(0, 2),
      pendingCheckSequences: pending,
      pausedLectureStepIndex: pending.isEmpty ? null : _parseNonNegativeInt(raw['pausedLectureStepIndex']),
      lastCommand: EduPaceCommand.tryFromJson(raw['lastCommand']),
      queuedCommands: _parseQueuedCommands(raw['queuedCommands']),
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
          lastCommand == other.lastCommand &&
          _listEquals(queuedCommands, other.queuedCommands);

  @override
  int get hashCode => Object.hash(
    depth,
    activeStepIndex,
    wrapUpRequested,
    extraExpansionLevel,
    Object.hashAll(pendingCheckSequences),
    pausedLectureStepIndex,
    lastCommand,
    Object.hashAll(queuedCommands),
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
    this.lastFlushedSeq = 0,
    this.lastCommand,
    this.queuedCommands = const [],
    this.history = const [],
  });

  static const int maxHistoryDepth = 16;
  static const int maxQueuedCommands = 32;
  static const int maxPendingChecks = 32;

  final EduReviewDepth depth;
  final EduReviewDepth defaultDepth;
  final int activeStepIndex;
  final bool wrapUpRequested;
  final int extraExpansionLevel;
  final List<int> pendingCheckSequences;
  int get pendingCheckCount => pendingCheckSequences.length;

  /// Session-local UI counter of completed independent closed-book checks.
  /// Callers must only set `passedIndependently: true` after verified
  /// closed-book/ledger confirmation (`EduGateOutcome.independentPass`).
  final int completedCheckCount;

  final int? pausedLectureStepIndex;
  final int commandSeq;

  /// Highest command sequence already drained by [flushQueuedCommands],
  /// ensuring [undo] never resurrects already-dispatched directives.
  final int lastFlushedSeq;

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
      final resumeStep = (pausedLectureStepIndex ?? activeStepIndex) + 1;
      return '待闭卷检验 $pendingCheckCount 题 · 保留第 $resumeStep 步进度';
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
    lastCommand: lastCommand,
    queuedCommands: queuedCommands,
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
      lastFlushedSeq: lastFlushedSeq,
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
      lastFlushedSeq: lastFlushedSeq,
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
      lastFlushedSeq: lastFlushedSeq,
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
    final remainingQueued = queuedCommands.any((c) => c.sequence == sequence)
        ? List<EduPaceCommand>.unmodifiable(queuedCommands.where((c) => c.sequence != sequence))
        : queuedCommands;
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
      lastFlushedSeq: lastFlushedSeq,
      lastCommand: lastCommand,
      queuedCommands: remainingQueued,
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
      lastFlushedSeq: lastFlushedSeq,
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
    final maxFlushed = flushed.fold<int>(lastFlushedSeq, (acc, c) => math.max(acc, c.sequence));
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
      lastFlushedSeq: maxFlushed,
      lastCommand: lastCommand,
      queuedCommands: const [],
      history: history,
    );
    return (state: cleared, flushed: flushed);
  }

  /// Reverts the most recent pacing adjustment (`faster`/`slower`/`oneQuestion`/`reset`)
  /// without rewinding [activeStepIndex] or resurrecting already-flushed directives.
  EduLessonPaceState undo() {
    if (history.isEmpty) return this;
    final prev = history.last;
    final restoredQueued = List<EduPaceCommand>.unmodifiable(
      prev.queuedCommands.where((c) => c.sequence > lastFlushedSeq),
    );
    return EduLessonPaceState(
      depth: prev.depth,
      defaultDepth: defaultDepth,
      activeStepIndex: activeStepIndex,
      wrapUpRequested: prev.activeStepIndex == activeStepIndex && prev.wrapUpRequested,
      extraExpansionLevel: prev.extraExpansionLevel,
      pendingCheckSequences: prev.pendingCheckSequences,
      completedCheckCount: completedCheckCount,
      pausedLectureStepIndex: prev.pausedLectureStepIndex,
      commandSeq: commandSeq,
      lastFlushedSeq: lastFlushedSeq,
      lastCommand: prev.lastCommand,
      queuedCommands: restoredQueued,
      history: List.unmodifiable(history.sublist(0, history.length - 1)),
    );
  }

  /// Resets pacing back to [defaultDepth], superseding any prior unflushed
  /// directives while preserving undo history.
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
      lastFlushedSeq: lastFlushedSeq,
      lastCommand: cmd,
      queuedCommands: queueIfBusy ? List.unmodifiable([cmd]) : const [],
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
    if (lastFlushedSeq > 0) 'lastFlushedSeq': lastFlushedSeq,
    if (lastCommand != null) 'lastCommand': lastCommand!.toJson(),
    if (queuedCommands.isNotEmpty) 'queuedCommands': [for (final c in queuedCommands) c.toJson()],
    if (history.isNotEmpty) 'history': [for (final h in history) h.toJson()],
  };

  static EduLessonPaceState? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final depth = EduReviewDepth.tryParse(raw['depth']);
    if (depth == null) return null;
    final defaultDepth = EduReviewDepth.tryParse(raw['defaultDepth']) ?? EduReviewDepth.rusty;
    final queued = _parseQueuedCommands(raw['queuedCommands']);
    final hist = <EduLessonPaceMemento>[
      if (raw['history'] case final List list)
        for (final item in list) ?EduLessonPaceMemento.tryFromJson(item),
    ];
    final boundedHist = List<EduLessonPaceMemento>.unmodifiable(
      hist.length > maxHistoryDepth ? hist.sublist(hist.length - maxHistoryDepth) : hist,
    );
    // A legacy count alone cannot identify an outstanding request.
    final pending = _parsePendingSequences(raw['pendingCheckSequences']);
    final lastCmd = EduPaceCommand.tryFromJson(raw['lastCommand']);
    final parsedFlushedSeq = _parseNonNegativeInt(raw['lastFlushedSeq']) ?? 0;

    // Enforce monotonic commandSeq floor across all restored sequences so the
    // next emitted command can never collide with a pending or queued sequence.
    var maxSeenSeq = parsedFlushedSeq;
    for (final seq in pending) {
      if (seq > maxSeenSeq) maxSeenSeq = seq;
    }
    if (lastCmd != null && lastCmd.sequence > maxSeenSeq) {
      maxSeenSeq = lastCmd.sequence;
    }
    for (final cmd in queued) {
      if (cmd.sequence > maxSeenSeq) maxSeenSeq = cmd.sequence;
    }
    for (final h in boundedHist) {
      for (final seq in h.pendingCheckSequences) {
        if (seq > maxSeenSeq) maxSeenSeq = seq;
      }
      if (h.lastCommand != null && h.lastCommand!.sequence > maxSeenSeq) {
        maxSeenSeq = h.lastCommand!.sequence;
      }
      for (final cmd in h.queuedCommands) {
        if (cmd.sequence > maxSeenSeq) maxSeenSeq = cmd.sequence;
      }
    }
    final commandSeq = math.max(_parseNonNegativeInt(raw['commandSeq']) ?? 0, maxSeenSeq);

    return EduLessonPaceState(
      depth: depth,
      defaultDepth: defaultDepth,
      activeStepIndex: _parseNonNegativeInt(raw['activeStepIndex']) ?? 0,
      wrapUpRequested: raw['wrapUpRequested'] == true,
      extraExpansionLevel: (_parseNonNegativeInt(raw['extraExpansionLevel']) ?? 0).clamp(0, 2),
      pendingCheckSequences: pending,
      completedCheckCount: _parseNonNegativeInt(raw['completedCheckCount']) ?? 0,
      pausedLectureStepIndex: pending.isEmpty ? null : _parseNonNegativeInt(raw['pausedLectureStepIndex']),
      commandSeq: commandSeq,
      lastFlushedSeq: math.min(parsedFlushedSeq, commandSeq),
      lastCommand: lastCmd,
      queuedCommands: queued,
      history: boundedHist,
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
          lastFlushedSeq == other.lastFlushedSeq &&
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
    lastFlushedSeq,
    lastCommand,
    Object.hashAll(queuedCommands),
    Object.hashAll(history),
  );
}

int? _parsePositiveInt(Object? raw) {
  if (raw is int) return raw > 0 ? raw : null;
  if (raw is num && raw.isFinite) {
    final v = raw.toInt();
    return v > 0 ? v : null;
  }
  return null;
}

int? _parseNonNegativeInt(Object? raw) {
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num && raw.isFinite) {
    final v = raw.toInt();
    return v >= 0 ? v : null;
  }
  return null;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
