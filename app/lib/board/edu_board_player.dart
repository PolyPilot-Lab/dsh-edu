// Pure-Dart voice-synchronized timeline and LIFO interrupt-checkpoint state
// machine for the infinite whiteboard. Time is supplied deterministically by
// callers so the engine stays independent of Timer/Widget and lib/ui/.

import 'dart:math' as math;

import '../speech/edge_tts.dart' show EdgeWordBoundary;
import 'edu_board_choreography.dart';
import 'edu_board_cue.dart';
import 'edu_board_encoding.dart' show sameEduBoardStepPrefix;
import 'edu_board_model.dart';
import 'edu_board_store.dart' show EduBoardWritePace;
import 'edu_board_timeref.dart';
import 'edu_board_visual_frame.dart';

/// Lifecycle phase of [EduBoardPlayer].
enum EduPlayerPhase {
  idle,
  awaitingVoice,
  writing,
  speaking,
  awaitingInteraction,
  interrupted,
  paused,
  stepPaused,
  done,
}

/// Controls whether [EduBoardPlayer] auto-advances across steps or pauses after
/// each step until the student explicitly continues.
enum EduLectureAdvanceMode {
  continuous(label: '连着讲', description: '讲完当前步后自动停顿片刻并继续下一步'),
  stepByStep(label: '一步一停', description: '每讲完一步自动停下，等你消化好再继续下一段');

  const EduLectureAdvanceMode({
    required this.label,
    required this.description,
  });

  final String label;
  final String description;

  bool get pausesAfterStep => this == EduLectureAdvanceMode.stepByStep;

  static EduLectureAdvanceMode fromName(String? raw) => switch (raw?.trim()) {
    'stepByStep' => EduLectureAdvanceMode.stepByStep,
    _ => EduLectureAdvanceMode.continuous,
  };
}

/// Deterministic side-effect emitted by [EduBoardPlayer] for the UI/audio host.
sealed class EduBoardPlayerEffect {
  const EduBoardPlayerEffect();
}

/// The question is visible, but only a pick or skip can release the answer.
final class EduPlayerAwaitInteractionEffect extends EduBoardPlayerEffect {
  const EduPlayerAwaitInteractionEffect(this.stepId);

  final String stepId;
}

/// A new utterance on the same card needs its own audio and beat clocks.
final class EduPlayerStartExplanationEffect extends EduBoardPlayerEffect {
  const EduPlayerStartExplanationEffect(this.stepId);

  final String stepId;
}

/// Signals that handwriting reveal should begin (or continue on resume) for [stepId].
final class EduPlayerStartWritingEffect extends EduBoardPlayerEffect {
  const EduPlayerStartWritingEffect({
    required this.stepId,
    required this.stepOrder,
    required this.durationMs,
    this.fromGateFallback = false,
    this.isResume = false,
  });

  final String stepId;
  final int stepOrder;
  final int durationMs;
  final bool fromGateFallback;
  final bool isResume;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPlayerStartWritingEffect &&
          other.stepId == stepId &&
          other.stepOrder == stepOrder &&
          other.durationMs == durationMs &&
          other.fromGateFallback == fromGateFallback &&
          other.isResume == isResume;

  @override
  int get hashCode => Object.hash(stepId, stepOrder, durationMs, fromGateFallback, isResume);

  @override
  String toString() =>
      'EduPlayerStartWritingEffect(stepId: $stepId, durationMs: $durationMs, '
      'fallback: $fromGateFallback, resume: $isResume)';
}

/// Signals that a dynamic whiteboard annotation [cue] is due to fire now.
final class EduPlayerCueEffect extends EduBoardPlayerEffect {
  const EduPlayerCueEffect({
    required this.stepId,
    required this.cue,
    required this.triggerMs,
    required this.matchedPhrase,
  });

  final String stepId;
  final EduBoardCue cue;
  final int triggerMs;
  final bool matchedPhrase;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPlayerCueEffect &&
          other.stepId == stepId &&
          other.cue == cue &&
          other.triggerMs == triggerMs &&
          other.matchedPhrase == matchedPhrase;

  @override
  int get hashCode => Object.hash(stepId, cue, triggerMs, matchedPhrase);

  @override
  String toString() =>
      'EduPlayerCueEffect(stepId: $stepId, cue: ${cue.id}, triggerMs: $triggerMs, matched: $matchedPhrase)';
}

/// Signals advancement from [fromStepId] to the next step [toStepId].
final class EduPlayerAdvanceEffect extends EduBoardPlayerEffect {
  const EduPlayerAdvanceEffect({
    required this.fromStepId,
    required this.toStepId,
    required this.toStepOrder,
    required this.toIndex,
    required this.pauseMs,
  });

  final String fromStepId;
  final String toStepId;
  final int toStepOrder;
  final int toIndex;
  final int pauseMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPlayerAdvanceEffect &&
          other.fromStepId == fromStepId &&
          other.toStepId == toStepId &&
          other.toStepOrder == toStepOrder &&
          other.toIndex == toIndex &&
          other.pauseMs == pauseMs;

  @override
  int get hashCode => Object.hash(fromStepId, toStepId, toStepOrder, toIndex, pauseMs);

  @override
  String toString() => 'EduPlayerAdvanceEffect($fromStepId -> $toStepId, index: $toIndex, pauseMs: $pauseMs)';
}

/// Signals that an interrupt checkpoint has been popped and playback resumed.
final class EduPlayerResumeEffect extends EduBoardPlayerEffect {
  const EduPlayerResumeEffect({
    required this.stepId,
    required this.stepOrder,
    required this.stepIndex,
    required this.elapsedMs,
    required this.writeProgress,
    required this.remainingWriteMs,
    required this.emittedCueIds,
    required this.restoredPhase,
    this.pendingEffects = const [],
  });

  final String stepId;
  final int stepOrder;
  final int stepIndex;
  final int elapsedMs;
  final double writeProgress;
  final int remainingWriteMs;
  final Set<String> emittedCueIds;
  final EduPlayerPhase restoredPhase;
  final List<EduBoardPlayerEffect> pendingEffects;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduPlayerResumeEffect) return false;
    if (other.stepId != stepId ||
        other.stepOrder != stepOrder ||
        other.stepIndex != stepIndex ||
        other.elapsedMs != elapsedMs ||
        other.writeProgress != writeProgress ||
        other.remainingWriteMs != remainingWriteMs ||
        other.restoredPhase != restoredPhase ||
        other.emittedCueIds.length != emittedCueIds.length ||
        other.pendingEffects.length != pendingEffects.length) {
      return false;
    }
    for (final id in emittedCueIds) {
      if (!other.emittedCueIds.contains(id)) return false;
    }
    for (var i = 0; i < pendingEffects.length; i++) {
      if (other.pendingEffects[i] != pendingEffects[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    stepId,
    stepOrder,
    stepIndex,
    elapsedMs,
    writeProgress,
    remainingWriteMs,
    restoredPhase,
    Object.hashAllUnordered(emittedCueIds),
    Object.hashAll(pendingEffects),
  );

  @override
  String toString() =>
      'EduPlayerResumeEffect(stepId: $stepId, elapsedMs: $elapsedMs, '
      'progress: ${writeProgress.toStringAsFixed(2)}, restored: ${restoredPhase.name})';
}

/// Signals that the current step finished under [EduLectureAdvanceMode.stepByStep]
/// and playback paused before entering [nextIndex] until the student continues.
final class EduPlayerStepPausedEffect extends EduBoardPlayerEffect {
  const EduPlayerStepPausedEffect({
    required this.stepId,
    required this.stepOrder,
    required this.nextIndex,
  });

  final String stepId;
  final int stepOrder;
  final int nextIndex;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPlayerStepPausedEffect &&
          other.stepId == stepId &&
          other.stepOrder == stepOrder &&
          other.nextIndex == nextIndex;

  @override
  int get hashCode => Object.hash(stepId, stepOrder, nextIndex);

  @override
  String toString() => 'EduPlayerStepPausedEffect(stepId: $stepId, stepOrder: $stepOrder, nextIndex: $nextIndex)';
}

/// Signals that the final step on the board has finished and the player is done.
final class EduPlayerCompleteEffect extends EduBoardPlayerEffect {
  const EduPlayerCompleteEffect({required this.lastStepId});

  final String lastStepId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is EduPlayerCompleteEffect && other.lastStepId == lastStepId;

  @override
  int get hashCode => lastStepId.hashCode;

  @override
  String toString() => 'EduPlayerCompleteEffect(lastStepId: $lastStepId)';
}

/// Immutable snapshot saved on [EduBoardPlayer.breakStack] during an interrupt.
final class EduPlayerCheckpoint {
  const EduPlayerCheckpoint({
    required this.stepId,
    required this.stepOrder,
    required this.stepIndex,
    required this.previousPhase,
    required this.elapsedMs,
    required this.writeProgress,
    required this.emittedCueIds,
    required this.interruptedAtMs,
  });

  final String stepId;
  final int stepOrder;
  final int stepIndex;
  final EduPlayerPhase previousPhase;
  final int elapsedMs;
  final double writeProgress;
  final Set<String> emittedCueIds;
  final int interruptedAtMs;
}

final class _InternalCheckpoint {
  const _InternalCheckpoint({
    required this.snapshot,
    required this.gateElapsedMs,
    required this.writeElapsedMs,
    required this.writeDurationMs,
    required this.writeStartMs,
    required this.writeStartProgress,
    required this.writePreVoiceElapsedMs,
    required this.audioDurationMs,
    required this.lastAudioClockMs,
    required this.voiceElapsedMs,
    required this.voiceElapsedFloorMs,
    required this.writingStarted,
    required this.writingCompleted,
    required this.voiceStarted,
    required this.voiceEnded,
    required this.voiceEndedNaturally,
    required this.voiceLoading,
    required this.voiceLoadElapsedMs,
    required this.gateTimedOut,
    required this.advanceArmed,
    required this.advanceElapsedMs,
    required this.advanceTargetMs,
    required this.hasWordBoundaries,
    required this.boundariesExhausted,
    required this.scheduledCues,
  });

  final EduPlayerCheckpoint snapshot;
  final int gateElapsedMs;
  final int writeElapsedMs;
  final int writeDurationMs;
  final int writeStartMs;
  final double writeStartProgress;
  final int writePreVoiceElapsedMs;
  final int? audioDurationMs;
  final int? lastAudioClockMs;
  final int voiceElapsedMs;
  final int voiceElapsedFloorMs;
  final bool writingStarted;
  final bool writingCompleted;
  final bool voiceStarted;
  final bool voiceEnded;
  final bool voiceEndedNaturally;
  final bool voiceLoading;
  final int voiceLoadElapsedMs;
  final bool gateTimedOut;
  final bool advanceArmed;
  final int advanceElapsedMs;
  final int advanceTargetMs;
  final bool hasWordBoundaries;
  final bool boundariesExhausted;
  final List<EduCueTiming> scheduledCues;
}

/// Voice-gated whiteboard timeline and LIFO breakpoint-stack state machine.
///
/// All durations (gate wait, handwriting progress, cue clock, post-step pause)
/// are accumulated as non-negative deltas from caller-provided `nowMs` values
/// so interruptions freeze timeline progress without needing real timers.
final class EduBoardPlayer {
  EduBoardPlayer({
    required this._doc,
    int gateMs = 1500,
    int gapMs = 450,
    int breathMs = 2500,
    int maxVoiceLoadWaitMs = 4500,
    int charsPerSecond = 14,
    int minWriteMs = 700,
    int maxWriteMs = 2600,
    this.pace,
    this._advanceMode = EduLectureAdvanceMode.continuous,
    this.fallbackCues,
    Set<String> committedPredictions = const {},
  }) : _committedPredictions = {...committedPredictions},
       gateMs = math.max(0, gateMs),
       gapMs = math.max(0, gapMs),
       breathMs = math.max(0, breathMs),
       maxVoiceLoadWaitMs = math.max(0, maxVoiceLoadWaitMs),
       charsPerSecond = math.max(1, charsPerSecond),
       minWriteMs = math.max(0, minWriteMs),
       maxWriteMs = math.max(math.max(0, minWriteMs), maxWriteMs);

  EduBoardDoc _doc;
  EduBoardDoc get doc => _doc;

  /// A growing stream may keep the timeline and checkpoints only for an unchanged prefix.
  bool followStream(EduBoardDoc next) {
    if (_disposed ||
        next.steps.length < _doc.steps.length ||
        next.effectiveLedgerKey != _doc.effectiveLedgerKey ||
        !sameEduBoardStepPrefix(_doc, next)) {
      return false;
    }
    _doc = next;
    return true;
  }

  final int gateMs;
  final int gapMs;
  final int breathMs;

  /// Bounded total wait budget from when TTS starts loading before silent
  /// auto-advance gives up (protects 0ms/fast writing from cancelling ~2s
  /// network TTS without adding dead delay after long writes).
  final int maxVoiceLoadWaitMs;
  final int charsPerSecond;
  final int minWriteMs;
  final int maxWriteMs;

  /// Optional user-selected handwriting pace preset. When set, overrides the
  /// legacy [charsPerSecond]/[minWriteMs]/[maxWriteMs] defaults.
  final EduBoardWritePace? pace;

  /// Optional teacher marks for steps without authored cues. They live in the
  /// same checkpointed schedule as explicit cues, including during silent replay.
  final List<EduBoardCue> Function(EduBoardStep step)? fallbackCues;

  final Set<String> _committedPredictions;
  EduStepNarrationSegment _segment = EduStepNarrationSegment.full;
  EduStepNarrationSegment get segment => _segment;
  bool get predictionLocked => _segment == EduStepNarrationSegment.prompt;
  bool _predictionChangedDuringInterrupt = false;

  EduLectureAdvanceMode _advanceMode;
  EduPlayerPhase _phase = EduPlayerPhase.idle;
  int _currentIndex = -1;
  bool _disposed = false;

  int _lastNowMs = 0;
  int _gateElapsedMs = 0;
  int _stepElapsedMs = 0;
  int _writeElapsedMs = 0;
  int _writeDurationMs = 0;
  int _writeStartMs = 0;
  double _writeStartProgress = 0.0;
  int _writePreVoiceElapsedMs = 0;
  int? _audioDurationMs;
  int? _lastAudioClockMs;
  int _voiceElapsedMs = 0;
  int _voiceElapsedFloorMs = 0;

  bool _writingStarted = false;
  bool _writingCompleted = false;
  bool _voiceStarted = false;
  bool _voiceEnded = false;
  bool _voiceEndedNaturally = false;
  bool _voiceLoading = false;
  int _voiceLoadElapsedMs = 0;
  bool _gateTimedOut = false;
  bool _hasWordBoundaries = false;
  bool _boundariesExhausted = false;

  bool _advanceArmed = false;
  int _advanceElapsedMs = 0;
  int _advanceTargetMs = 0;
  int _visualDelayMs = 0;

  final _visuals = <EduBoardVisualTarget, EduBoardVisualClock>{};
  final _contacts = <EduBoardInteractionContact, int>{};
  final _heldComponents = <String>{};

  bool get learnerInteractionHeld => _heldComponents.isNotEmpty;
  bool get interactionHeld => learnerInteractionHeld;
  bool get advancementInhibited => _contacts.isNotEmpty || interactionHeld;

  double get visualProgress => _visuals.values.firstOrNull?.progress ?? 0;
  int get visualElapsedMs => _visuals.values.firstOrNull?.elapsedMs ?? 0;
  List<EduBoardVisualFrame> get visualFrames =>
      _visuals.isEmpty ? const [] : [for (final clock in _visuals.values) clock.frame];

  /// Only the mounted, disclosed stage can acknowledge readiness. A delayed
  /// callback from a previous step must not credit the next step.
  void setVisualUsable(String stepId, EduBoardVisualTarget target, bool usable) {
    if (stepId != currentStepId || predictionLocked) return;
    _visuals[target]?.usable = usable;
  }

  void onInteractionContact(EduBoardInteractionContact contact, EduBoardContactPhase phase) {
    if (_disposed || contact.stepId != currentStepId) return;
    final count = _contacts[contact] ?? 0;
    if (phase == EduBoardContactPhase.down) {
      _contacts[contact] = count + 1;
    } else {
      if (count == 0) return;
      if (count == 1) {
        _contacts.remove(contact);
      } else {
        _contacts[contact] = count - 1;
      }
      if (phase == EduBoardContactPhase.edited && _allowsEdit(contact.componentId)) {
        _heldComponents.add(contact.componentId);
      }
    }
    _syncVisualOwnership();
  }

  /// A live form may commit a keyboard or picker edit without a contact.
  bool onLiveEdit(String stepId) {
    const target = EduBoardVisualTarget.embeddedUi;
    if (_disposed || stepId != currentStepId || _visuals[target]?.usable != true || !_allowsEdit(target.name)) {
      return false;
    }
    if (!_heldComponents.add(target.name)) return false;
    _syncVisualOwnership();
    return true;
  }

  bool _allowsEdit(String componentId) =>
      componentId == 'scratchpad' ||
      _visuals.values.any((visual) => visual.target.name == componentId && visual.manipulable && !predictionLocked);

  void _syncVisualOwnership() {
    for (final clock in _visuals.values) {
      final id = clock.target.name;
      clock.frozen = _heldComponents.contains(id) || _contacts.keys.any((contact) => contact.componentId == id);
    }
  }

  List<EduBoardPlayerEffect> continueFromInteractionHold({required int nowMs}) {
    if (!interactionHeld) return const [];
    // Account for the last interval while the demo is still frozen. Ink,
    // speech and due cues keep their normal timeline throughout the hold.
    final effects = tick(nowMs);
    _heldComponents.clear();
    _syncVisualOwnership();
    return effects;
  }

  void _prepareVisuals(EduBoardStep step) {
    for (final entry in step.visualManipulability.entries) {
      _visuals[entry.key] = EduBoardVisualClock(step.id, entry.key, manipulable: entry.value);
    }
  }

  void _advanceVisuals(int dt) {
    if (dt <= 0 || predictionLocked) return;
    for (final clock in _visuals.values) {
      clock.advance(dt);
    }
  }

  List<EduCueTiming> _scheduledCues = const [];
  final Set<String> _emittedCueIds = <String>{};
  final List<_InternalCheckpoint> _breakStack = <_InternalCheckpoint>[];

  EduLectureAdvanceMode get advanceMode => _advanceMode;

  /// Updates the step-advance mode dynamically without resetting the current
  /// step's timeline.
  void setAdvanceMode(EduLectureAdvanceMode mode) {
    if (_advanceMode == mode) return;
    _advanceMode = mode;
    if (_advanceArmed && currentStep != null) {
      _advanceTargetMs = math.max(_visualDelayMs, _pauseMsAfter(currentStep!));
    }
  }

  EduPlayerPhase get phase => _phase;

  /// Whether the player is actively advancing a step timeline (awaiting voice,
  /// writing, or speaking).
  bool get isActive =>
      !_disposed &&
      (_phase == EduPlayerPhase.awaitingVoice ||
          _phase == EduPlayerPhase.writing ||
          _phase == EduPlayerPhase.speaking);

  /// Next step index awaiting user confirmation when [phase] is
  /// [EduPlayerPhase.stepPaused], or `null` otherwise.
  int? get pausedNextIndex =>
      _phase == EduPlayerPhase.stepPaused && _currentIndex >= 0 && _currentIndex + 1 < doc.steps.length
          ? _currentIndex + 1
          : null;

  int get currentIndex => _currentIndex;

  EduBoardStep? get currentStep =>
      _currentIndex >= 0 && _currentIndex < doc.steps.length ? doc.steps[_currentIndex] : null;

  String? get currentStepId => currentStep?.id;

  /// Active handwriting reveal progress in `[0.0, 1.0]` for the current step.
  double get currentProgress {
    if (!_writingStarted) return 0.0;
    if (_writingCompleted || _writeDurationMs <= 0) return 1.0;
    final span = _writeDurationMs - _writeStartMs;
    if (span <= 0) return 1.0;
    final seg = ((_writeElapsedMs - _writeStartMs) / span).clamp(0.0, 1.0);
    return (_writeStartProgress + (1.0 - _writeStartProgress) * seg).clamp(0.0, 1.0);
  }

  /// Active target writing duration in milliseconds for the current step.
  int get currentWriteDurationMs => _writeDurationMs;

  /// Known audio duration in milliseconds for the current step, if reported.
  int? get currentAudioDurationMs => _audioDurationMs;

  /// Active playback milliseconds since writing/voice began on the current step,
  /// excluding awaiting-voice wait and interrupted spans.
  int get currentElapsedMs => _stepElapsedMs;

  List<EduPlayerCheckpoint> get breakStack =>
      List<EduPlayerCheckpoint>.unmodifiable(_breakStack.map((frame) => frame.snapshot));

  bool get hasCheckpoint => _breakStack.isNotEmpty;

  Set<String> get emittedCueIds => Set<String>.unmodifiable(_emittedCueIds);

  bool get isDisposed => _disposed;

  /// Computes handwriting reveal duration from written board content using
  /// [pace] when configured, else [charsPerSecond] clamped to `[minWriteMs, maxWriteMs]`.
  ///
  /// When real [audioDurationMs] is positive and [pace] is not [EduBoardWritePace.upstream],
  /// calibrates writing to ~88% of [audioDurationMs] (clamped by pace/bounds so
  /// short boards do not crawl and long boards finish just before speech ends).
  int computeWriteDurationMs(EduBoardStep step, {int? audioDurationMs}) {
    final visible = <String>[
      if (step.title.trim().isNotEmpty) step.title.trim(),
      if (step.body.trim().isNotEmpty) step.body.trim(),
      if (step.formula != null && step.formula!.trim().isNotEmpty) step.formula!.trim(),
      if (step.why != null && step.why!.trim().isNotEmpty) step.why!.trim(),
    ].join();
    final content = visible.isNotEmpty ? visible : step.spokenText.trim();
    final baseMs = pace != null
        ? pace!.durationMsForChars(content.runes.length)
        : (content.runes.length * 1000 / charsPerSecond).round().clamp(minWriteMs, maxWriteMs);
    if (baseMs <= 0 || audioDurationMs == null || audioDurationMs <= 0) {
      return baseMs;
    }
    final minFloorMs = pace?.minMs ?? minWriteMs;
    final maxCeilMs = pace?.maxMs ?? maxWriteMs;
    final upperMs = math.max(minFloorMs, math.min(maxCeilMs, baseMs * 2));
    final targetMs = (audioDurationMs * 0.88).round();
    return targetMs.clamp(minFloorMs, upperMs);
  }

  /// Starts playback from [fromIndex]. Pass [nowMs] when driving with wall-clock
  /// epoch milliseconds; negative [fromIndex] clamps to 0, while an empty doc or
  /// index past the end enters [EduPlayerPhase.done] immediately.
  void start({int fromIndex = 0, int nowMs = 0}) {
    if (_disposed) return;
    _breakStack.clear();
    final safeNow = math.max(0, nowMs);
    _lastNowMs = safeNow;

    if (doc.steps.isEmpty || fromIndex >= doc.steps.length) {
      _clearStepState();
      _currentIndex = -1;
      _phase = EduPlayerPhase.done;
      return;
    }

    final startIdx = fromIndex < 0 ? 0 : fromIndex;
    _enterStep(startIdx);
  }

  List<EduBoardPlayerEffect> onPredictionCommitted(String stepId, {required int nowMs}) =>
      _changePrediction(stepId, committed: true, nowMs: nowMs);

  List<EduBoardPlayerEffect> onPredictionReset(String stepId, {required int nowMs}) =>
      _changePrediction(stepId, committed: false, nowMs: nowMs);

  List<EduBoardPlayerEffect> _changePrediction(String stepId, {required bool committed, required int nowMs}) {
    if (_disposed || !doc.steps.any((step) => step.id == stepId && step.activePrediction != null)) return const [];
    final changed = committed ? _committedPredictions.add(stepId) : _committedPredictions.remove(stepId);
    if (!changed || currentStepId != stepId) return const [];

    _lastNowMs = _clampNow(nowMs);
    _clearStepState(changingPrediction: true);
    _segment = committed ? EduStepNarrationSegment.explanation : EduStepNarrationSegment.prompt;
    _prepareVisuals(currentStep!);
    if (hasCheckpoint) {
      // A selection made during a question supersedes the frozen utterance,
      // but must not take the microphone back from a nested interruption.
      _predictionChangedDuringInterrupt = true;
      return const [];
    }
    if (committed && _phase == EduPlayerPhase.paused) return const [];
    return _startPredictionSegment(stepId);
  }

  List<EduBoardPlayerEffect> _startPredictionSegment(String stepId) {
    if (predictionLocked) {
      _writingStarted = _writingCompleted = true;
      _phase = EduPlayerPhase.awaitingInteraction;
      return [EduPlayerAwaitInteractionEffect(stepId)];
    }
    _phase = EduPlayerPhase.awaitingVoice;
    return [EduPlayerStartExplanationEffect(stepId)];
  }

  /// Advances the timeline deterministically to [nowMs].
  List<EduBoardPlayerEffect> tick(int nowMs) {
    if (!isActive) return const [];

    final step = currentStep;
    if (step == null) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final effects = <EduBoardPlayerEffect>[];

    if (_phase == EduPlayerPhase.awaitingVoice) {
      _gateElapsedMs += dt;
      if (_voiceLoadHoldActive) {
        _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
      }
      if (_gateElapsedMs >= gateMs) {
        _gateTimedOut = true;
        effects.addAll(_openVoiceGate(step, fromGateFallback: true));
      }
      return effects;
    }

    final overflowDt = _accumulateActiveDelta(dt);
    effects.addAll(_emitDueCues(step));

    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt, advanceNow: true);
    } else if (_writingCompleted) {
      _settleSegment(step, effects, overflowDt: overflowDt);
    }

    return effects;
  }

  /// Tracks whether TTS audio for [stepId] is currently synthesizing/loading.
  /// While loading, post-write auto-advance waits up to [maxVoiceLoadWaitMs]
  /// so fast/0ms writing does not cancel in-flight TTS before playback begins.
  List<EduBoardPlayerEffect> onVoiceLoadingChanged(
    String stepId, {
    required bool loading,
    required int nowMs,
  }) {
    if (!isActive) return const [];
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceStarted || _voiceEnded) return const [];
    if (_voiceLoading == loading) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final effects = <EduBoardPlayerEffect>[];
    var overflowDt = 0;
    if (_phase != EduPlayerPhase.awaitingVoice) {
      overflowDt = _accumulateActiveDelta(dt);
      effects.addAll(_emitDueCues(step));
      if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
        _writingCompleted = true;
        if (!_hasWordBoundaries) {
          effects.addAll(_flushRemainingCues(step, skipDeferred: true));
        }
        _phase = EduPlayerPhase.speaking;
        if (_voiceLoadHoldActive && overflowDt > 0) {
          final remainingHold = math.max(0, maxVoiceLoadWaitMs - _voiceLoadElapsedMs);
          _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + overflowDt);
          overflowDt = overflowDt > remainingHold ? overflowDt - remainingHold : 0;
        }
      }
    } else {
      _gateElapsedMs += dt;
      if (_voiceLoadHoldActive) {
        _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
      }
    }

    _voiceLoading = loading;
    if (loading) {
      if (_voiceLoadHoldActive) {
        _disarmAdvance();
      }
    } else if (_writingCompleted && (predictionLocked || _phase != EduPlayerPhase.awaitingVoice)) {
      _settleSegment(step, effects, overflowDt: overflowDt);
    } else if (_phase != EduPlayerPhase.awaitingVoice && !_writingCompleted) {
      effects.addAll(_emitDueCues(step));
    }
    return effects;
  }

  /// Voice gate opening: begins handwriting immediately for the active [stepId].
  List<EduBoardPlayerEffect> onVoiceStarted(
    String stepId, {
    required int nowMs,
    int? audioDurationMs,
  }) {
    if (!isActive) return const [];
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceStarted) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    // A late first sample must not charge the preceding synthesis wait
    // to a visual, even if handwriting has already fallen back to silence.
    final overflowDt = _phase == EduPlayerPhase.awaitingVoice ? 0 : _accumulateActiveDelta(dt);
    _voiceLoading = false;
    _voiceStarted = true;
    _lastAudioClockMs = null;
    // Cancel silent-mode auto-advance if delayed TTS arrives before stepping.
    if (!_voiceEnded) {
      _disarmAdvance();
    }

    if (_phase == EduPlayerPhase.awaitingVoice) {
      // A manual resume starts a fresh utterance at media time zero.
      // Only the remaining handwriting advances from that new origin.
      _writePreVoiceElapsedMs = _writingCompleted ? _stepElapsedMs : _writeElapsedMs;
      if (audioDurationMs != null) _calibrateWriteDuration(step, audioDurationMs);
      _voiceElapsedMs = 0;
      _voiceElapsedFloorMs = 0;
      return _openVoiceGate(step, fromGateFallback: false);
    }

    // Word boundaries start at the first sample, after any silent writing.
    _writePreVoiceElapsedMs = _writeElapsedMs;
    _voiceElapsedMs = 0;
    _voiceElapsedFloorMs = 0;
    if (audioDurationMs != null && audioDurationMs > 0) _audioDurationMs = audioDurationMs;
    if (_audioDurationMs case final durationMs?) {
      _applyWriteCalibration(step, durationMs);
    }
    final effects = _emitDueCues(step);
    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt);
    }
    return effects;
  }

  /// Marks voice output finished for [stepId]. When [natural] is true and
  /// writing has also finished, arms the post-step pause before advancing.
  List<EduBoardPlayerEffect> onVoiceEnded(String stepId, {required int nowMs, bool natural = true}) {
    if (!isActive) return const [];
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceEnded) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final effects = <EduBoardPlayerEffect>[];
    if (_phase != EduPlayerPhase.awaitingVoice) {
      _accumulateActiveDelta(dt);
      effects.addAll(_emitDueCues(step));
      if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
        _writingCompleted = true;
        _phase = EduPlayerPhase.speaking;
      }
    } else {
      _gateElapsedMs += dt;
    }

    _voiceLoading = false;
    _voiceEnded = true;
    _voiceEndedNaturally = natural;

    if (!natural && !predictionLocked) {
      _disarmAdvance();
      if (_phase != EduPlayerPhase.awaitingVoice) {
        if (_writingCompleted) {
          effects.addAll(_flushRemainingCues(step));
        } else {
          effects.addAll(_emitDueCues(step));
        }
      }
      return effects;
    }

    if (_writingCompleted) {
      if (_phase == EduPlayerPhase.awaitingVoice) {
        _phase = EduPlayerPhase.speaking;
      }
      // Speaking after writing never counts toward the post-step pause.
      _settleSegment(step, effects);
    } else if (_phase != EduPlayerPhase.awaitingVoice) {
      effects.addAll(_emitDueCues(step));
    }

    return effects;
  }

  /// Drives handwriting calibration, writing progress, and due cues from the
  /// active audio playback clock ([elapsedMs]) for [stepId].
  ///
  /// After the first sample only media time advances this utterance. A stalled
  /// backend may suppress identical samples for the entire buffering interval.
  List<EduBoardPlayerEffect> tickAudioClock(
    String stepId, {
    required int elapsedMs,
    int? audioDurationMs,
    int? nowMs,
  }) {
    if (!isActive) return const [];
    final step = currentStep;
    if (step == null || step.id != stepId) return const [];

    if (!_voiceStarted || _voiceEnded) return const [];
    if (nowMs != null) _lastNowMs = _clampNow(nowMs);
    if (audioDurationMs != null && audioDurationMs > 0) {
      _calibrateWriteDuration(step, audioDurationMs);
    }

    final previousAudio = _lastAudioClockMs ?? _voiceElapsedMs;
    final monotonicAudio = math.max(_lastAudioClockMs ?? 0, elapsedMs);
    _advanceVisuals(monotonicAudio - previousAudio);
    _lastAudioClockMs = monotonicAudio;
    _voiceElapsedMs = monotonicAudio;
    _voiceElapsedFloorMs = monotonicAudio;
    if (!_writingStarted) return const [];

    final target = _writePreVoiceElapsedMs + monotonicAudio;
    _stepElapsedMs = math.max(_stepElapsedMs, target);
    if (!_writingCompleted) {
      _writeElapsedMs = math.max(_writeElapsedMs, math.min(target, _writeDurationMs));
    }
    final overflowDt = math.max(0, target - _writeDurationMs);
    final effects = _emitDueCues(step);
    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt);
    }
    return effects;
  }

  /// Immediately finishes the active step's handwriting reveal (e.g. tap-to-skip)
  /// without cancelling voice playback or word-aligned cues.
  List<EduBoardPlayerEffect> finishWritingNow({required int nowMs}) {
    if (_disposed || _phase != EduPlayerPhase.writing) return const [];
    final step = currentStep;
    if (step == null) return const [];

    final safeNow = _clampNow(nowMs);
    _lastNowMs = safeNow;
    _writeElapsedMs = _writeDurationMs;
    final effects = <EduBoardPlayerEffect>[];
    _completeWriting(step, effects, overflowDt: 0);
    return effects;
  }

  /// Aligns [stepId]'s cues against Edge TTS [boundaries] (or falls back to
  /// proportional staggered timing when [boundaries] is empty) and emits any
  /// cues already due at [elapsedMs] / [nowMs].
  List<EduBoardPlayerEffect> onWordBoundaries(
    String stepId,
    List<EdgeWordBoundary> boundaries, {
    int elapsedMs = 0,
    int nowMs = 0,
    bool? boundariesComplete,
    int? audioDurationMs,
    bool hasFinalBoundary = true,
  }) {
    if (!isActive) return const [];
    final step = currentStep;
    if (step == null || step.id != stepId) return const [];

    // All authored boundaries and generated marks belong to the explanation.
    if (predictionLocked) return const [];
    var resolvedDurationMs = audioDurationMs != null && audioDurationMs > 0 ? audioDurationMs : 0;
    if (resolvedDurationMs <= 0 && hasFinalBoundary && boundariesComplete == true && boundaries.isNotEmpty) {
      for (final b in boundaries) {
        if (b.endMs > resolvedDurationMs) resolvedDurationMs = b.endMs;
      }
    }
    if (resolvedDurationMs > 0) {
      _calibrateWriteDuration(step, resolvedDurationMs);
    }

    final writeDuration = _writeDurationMs > 0
        ? _writeDurationMs
        : computeWriteDurationMs(step, audioDurationMs: _audioDurationMs);
    final candidates = _cuesForSchedule(step, hasBoundaries: boundaries.isNotEmpty);

    if (boundaries.isEmpty || step.cues.isEmpty) {
      _hasWordBoundaries = false;
      _boundariesExhausted = boundariesComplete ?? boundaries.isEmpty;
      _scheduledCues = _buildFallbackTimings(step, candidates, writeDuration);
    } else {
      _hasWordBoundaries = true;
      _boundariesExhausted = boundariesComplete ?? false;
      final slotMs = math.max(1, writeDuration ~/ (candidates.length + 1));
      final resolved = resolveCueTimings(
        cues: candidates,
        spokenText: step.captionFor(_segment),
        boundaries: boundaries,
        cuePhrases: step.cuePhrases,
        fallbackStartMs: slotMs,
        fallbackStaggerMs: slotMs,
      );
      _scheduledCues = _stableSortByTriggerMs(resolved);
    }

    var overflowDt = 0;
    if (nowMs > _lastNowMs) {
      final dt = nowMs - _lastNowMs;
      _lastNowMs = nowMs;
      if (_phase != EduPlayerPhase.awaitingVoice) {
        overflowDt = _accumulateActiveDelta(dt);
      } else {
        _gateElapsedMs += dt;
      }
    }

    // Track caller-reported audio elapsedMs as a separate floor rather than
    // mutating _voiceElapsedMs so a subsequent tick(nowMs) never double-counts
    // wall-clock dt when nowMs was omitted (default 0) here.
    if (elapsedMs > _voiceElapsedFloorMs) {
      _voiceElapsedFloorMs = elapsedMs;
    }

    // Do not fire prefetched cues before the voice gate or fallback has opened.
    if (_phase == EduPlayerPhase.awaitingVoice) return const [];

    final effects = _emitDueCues(step);
    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt);
    }
    return effects;
  }

  /// Evaluates writing-progress and timed cues at [nowMs] without triggering
  /// gate timeouts or step advances.
  List<EduBoardPlayerEffect> onCueProgress(int nowMs) {
    if (_disposed || (_phase != EduPlayerPhase.writing && _phase != EduPlayerPhase.speaking)) {
      return const [];
    }
    final step = currentStep;
    if (step == null) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final overflowDt = _accumulateActiveDelta(dt);
    final effects = _emitDueCues(step);

    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt);
    }

    return effects;
  }

  /// Freezes active playback for a user-initiated manual pause without pushing
  /// onto [breakStack]. Preserves board writing progress and [emittedCueIds]
  /// so [resumeFromPause] can restart speech cleanly without rewinding writing
  /// or replaying already-emitted cues.
  void pause({required int nowMs}) {
    if (!isActive) return;
    final step = currentStep;
    if (step == null) return;

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    if (_phase != EduPlayerPhase.awaitingVoice) {
      _accumulateActiveDelta(dt);
      if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
        _writingCompleted = true;
      }
    } else {
      _gateElapsedMs += dt;
      if (_voiceLoadHoldActive) {
        _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
      }
    }

    _disarmAdvance();
    _phase = EduPlayerPhase.paused;
  }

  /// Resumes from a manual [pause] on the current step, keeping written
  /// progress and [emittedCueIds] intact while re-opening the voice gate so the
  /// host can speak the current step freshly.
  bool resumeFromPause({required int nowMs}) {
    if (_disposed || _phase != EduPlayerPhase.paused || currentStep == null) {
      return false;
    }
    _lastNowMs = _clampNow(nowMs);
    _gateElapsedMs = 0;
    _gateTimedOut = false;
    _lastAudioClockMs = null;
    _voiceStarted = false;
    _voiceEnded = false;
    _voiceEndedNaturally = false;
    _voiceLoading = false;
    _voiceLoadElapsedMs = 0;
    _voiceElapsedMs = 0;
    _voiceElapsedFloorMs = 0;
    _hasWordBoundaries = false;
    _boundariesExhausted = false;
    _disarmAdvance();
    _phase = EduPlayerPhase.awaitingVoice;
    return true;
  }

  /// Advances from [EduPlayerPhase.stepPaused] into the next step and emits the
  /// standard [EduPlayerAdvanceEffect] so the host reuses its authorization and
  /// voice-gate transition pipeline.
  EduBoardPlayerEffect? continueFromStepPause({required int nowMs}) {
    if (_disposed || _phase != EduPlayerPhase.stepPaused || advancementInhibited) return null;
    final finishedStep = currentStep;
    final nextIdx = pausedNextIndex;
    if (finishedStep == null || nextIdx == null) return null;
    _lastNowMs = _clampNow(nowMs);
    final nextStep = doc.steps[nextIdx];
    final pauseMs = _pauseMsAfter(finishedStep);
    _enterStep(nextIdx);
    return EduPlayerAdvanceEffect(
      fromStepId: finishedStep.id,
      toStepId: nextStep.id,
      toStepOrder: nextStep.order,
      toIndex: nextIdx,
      pauseMs: pauseMs,
    );
  }

  /// Pushes the active playback point onto the LIFO [breakStack] and freezes
  /// the timeline while a student question is handled. Supports nested calls.
  List<EduBoardPlayerEffect> onInterrupt({required int nowMs}) {
    if (_disposed ||
        (!isActive && _phase != EduPlayerPhase.interrupted && _phase != EduPlayerPhase.awaitingInteraction)) {
      return const [];
    }
    final step = currentStep;
    if (step == null) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    // Sync active clocks up to the interrupt instant; nested interrupts while
    // already paused must not advance the frozen step clocks. Do not silently
    // complete writing here so un-emitted cues still flush on the next tick.
    if (isActive) {
      if (_phase != EduPlayerPhase.awaitingVoice) {
        _accumulateActiveDelta(dt);
      } else {
        _gateElapsedMs += dt;
        if (_voiceLoadHoldActive) {
          _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
        }
      }
    }

    final snapshot = EduPlayerCheckpoint(
      stepId: step.id,
      stepOrder: step.order,
      stepIndex: _currentIndex,
      previousPhase: _phase,
      elapsedMs: _stepElapsedMs,
      writeProgress: currentProgress,
      emittedCueIds: Set<String>.unmodifiable(_emittedCueIds),
      interruptedAtMs: safeNow,
    );

    _breakStack.add(
      _InternalCheckpoint(
        snapshot: snapshot,
        gateElapsedMs: _gateElapsedMs,
        writeElapsedMs: _writeElapsedMs,
        writeDurationMs: _writeDurationMs,
        writeStartMs: _writeStartMs,
        writeStartProgress: _writeStartProgress,
        writePreVoiceElapsedMs: _writePreVoiceElapsedMs,
        audioDurationMs: _audioDurationMs,
        lastAudioClockMs: _lastAudioClockMs,
        voiceElapsedMs: _voiceElapsedMs,
        voiceElapsedFloorMs: _voiceElapsedFloorMs,
        writingStarted: _writingStarted,
        writingCompleted: _writingCompleted,
        voiceStarted: _voiceStarted,
        voiceEnded: _voiceEnded,
        voiceEndedNaturally: _voiceEndedNaturally,
        voiceLoading: _voiceLoading,
        voiceLoadElapsedMs: _voiceLoadElapsedMs,
        gateTimedOut: _gateTimedOut,
        advanceArmed: _advanceArmed,
        advanceElapsedMs: _advanceElapsedMs,
        advanceTargetMs: _advanceTargetMs,
        hasWordBoundaries: _hasWordBoundaries,
        boundariesExhausted: _boundariesExhausted,
        scheduledCues: List<EduCueTiming>.unmodifiable(_scheduledCues),
      ),
    );

    _phase = EduPlayerPhase.interrupted;
    return const [];
  }

  /// Pops the latest interrupt checkpoint (LIFO) and resumes from the exact
  /// saved progress without re-emitting already-fired cues.
  /// If the host stopped (rather than paused) the utterance, finish this
  /// step silently. A stopped output cannot send a second completion event.
  List<EduBoardPlayerEffect> onInterruptAnswered({required int nowMs, bool voiceStopped = false}) {
    if (_disposed || _breakStack.isEmpty) return const [];

    final safeNow = _clampNow(nowMs);
    // Advance clock anchor without charging interrupted wall time to step progress.
    _lastNowMs = safeNow;

    final frame = _breakStack.removeLast();
    final cp = frame.snapshot;
    if (_predictionChangedDuringInterrupt) {
      if (hasCheckpoint) return const [];
      _predictionChangedDuringInterrupt = false;
      return _startPredictionSegment(cp.stepId);
    }

    _currentIndex = cp.stepIndex;
    _phase = cp.previousPhase;
    _gateElapsedMs = frame.gateElapsedMs;
    _stepElapsedMs = cp.elapsedMs;
    _writeElapsedMs = frame.writeElapsedMs;
    _writeDurationMs = frame.writeDurationMs;
    _writeStartMs = frame.writeStartMs;
    _writeStartProgress = frame.writeStartProgress;
    _writePreVoiceElapsedMs = frame.writePreVoiceElapsedMs;
    _audioDurationMs = frame.audioDurationMs;
    _lastAudioClockMs = frame.lastAudioClockMs;
    _voiceElapsedMs = frame.voiceElapsedMs;
    _voiceElapsedFloorMs = frame.voiceElapsedFloorMs;
    _writingStarted = frame.writingStarted;
    _writingCompleted = frame.writingCompleted;
    _voiceStarted = frame.voiceStarted;
    _voiceEnded = frame.voiceEnded;
    _voiceEndedNaturally = frame.voiceEndedNaturally;
    _voiceLoading = frame.voiceLoading;
    _voiceLoadElapsedMs = frame.voiceLoadElapsedMs;
    _gateTimedOut = frame.gateTimedOut;
    _advanceArmed = frame.advanceArmed;
    _advanceElapsedMs = frame.advanceElapsedMs;
    _advanceTargetMs = frame.advanceTargetMs;
    _hasWordBoundaries = frame.hasWordBoundaries;
    _boundariesExhausted = frame.boundariesExhausted;
    _scheduledCues = frame.scheduledCues;
    _emittedCueIds
      ..clear()
      ..addAll(cp.emittedCueIds);

    if (_advanceArmed && currentStep != null) {
      _advanceTargetMs = math.max(_visualDelayMs, _pauseMsAfter(currentStep!));
    }

    if (voiceStopped && _phase != EduPlayerPhase.interrupted && (_voiceStarted || _voiceLoading) && !_voiceEnded) {
      _voiceStarted = false;
      _voiceLoading = false;
      _lastAudioClockMs = null;
    }

    final remainingWriteMs = _writingStarted && !_writingCompleted
        ? math.max(0, _writeDurationMs - _writeElapsedMs)
        : 0;

    final pending = <EduBoardPlayerEffect>[
      if (cp.previousPhase == EduPlayerPhase.writing && remainingWriteMs > 0)
        EduPlayerStartWritingEffect(
          stepId: cp.stepId,
          stepOrder: cp.stepOrder,
          durationMs: remainingWriteMs,
          fromGateFallback: _gateTimedOut,
          isResume: true,
        ),
    ];

    return [
      EduPlayerResumeEffect(
        stepId: cp.stepId,
        stepOrder: cp.stepOrder,
        stepIndex: cp.stepIndex,
        elapsedMs: cp.elapsedMs,
        writeProgress: cp.writeProgress,
        remainingWriteMs: remainingWriteMs,
        emittedCueIds: cp.emittedCueIds,
        restoredPhase: cp.previousPhase,
        pendingEffects: List<EduBoardPlayerEffect>.unmodifiable(pending),
      ),
    ];
  }

  /// Releases all mutable state and renders subsequent calls safe no-ops.
  void dispose() {
    _disposed = true;
    _breakStack.clear();
    _clearStepState();
    _currentIndex = -1;
    _phase = EduPlayerPhase.idle;
  }

  bool get _voiceLoadHoldActive =>
      _voiceLoading && !_voiceStarted && !_voiceEnded && _voiceLoadElapsedMs < maxVoiceLoadWaitMs;

  /// True while TTS is still loading (within [maxVoiceLoadWaitMs]) or actively
  /// speaking and has not signaled empty boundaries. Unmatched explicit word /
  /// phrase cues wait for subsequent streaming chunks instead of being consumed
  /// early by writing-progress estimates, degrading cleanly on end or failure.
  bool get _awaitingWordBoundaries =>
      !_boundariesExhausted && (_voiceLoadHoldActive || (_voiceStarted && !_voiceEnded));

  bool _shouldDeferTiming(EduBoardStep step, EduCueTiming timing) {
    // Completing the ink (including instant pace) must not spend audio time.
    // A natural voice end or a silent fallback can still flush the remaining marks.
    if (step.cues.isEmpty && _voiceStarted && !_voiceEnded) return _stepElapsedMs < timing.triggerMs;
    return _awaitingWordBoundaries && !timing.matchedPhrase && _isVoiceAlignedCue(step, timing.cue);
  }

  bool get _canAutoAdvance => _voiceEnded ? _voiceEndedNaturally : (!_voiceStarted && !_voiceLoadHoldActive);

  void _enterStep(int index) {
    _clearStepState();
    _currentIndex = index;
    final step = doc.steps[index];
    _segment = step.initialSegment(committed: _committedPredictions.contains(step.id));
    _prepareVisuals(step);
    _phase = EduPlayerPhase.awaitingVoice;
    if (predictionLocked) {
      // The question is interactive even during synthesis. The protected
      // handwriting timeline does not exist until the student commits.
      _writingStarted = _writingCompleted = true;
      if (step.speechFor(_segment).isEmpty) _phase = EduPlayerPhase.awaitingInteraction;
    }
  }

  void _clearStepState({bool changingPrediction = false}) {
    // A pick consumes its own contact. A second pointer writing on the
    // public scratchpad still belongs to this step across the disclosure.
    if (changingPrediction) {
      _contacts.removeWhere((contact, _) => contact.componentId != 'scratchpad');
      _heldComponents.removeWhere((id) => id != 'scratchpad');
    } else {
      _contacts.clear();
      _heldComponents.clear();
    }
    _visuals.clear();
    _predictionChangedDuringInterrupt = false;
    _segment = EduStepNarrationSegment.full;
    _gateElapsedMs = 0;
    _stepElapsedMs = 0;
    _writeElapsedMs = 0;
    _writeDurationMs = 0;
    _writeStartMs = 0;
    _writeStartProgress = 0.0;
    _writePreVoiceElapsedMs = 0;
    _audioDurationMs = null;
    _lastAudioClockMs = null;
    _voiceElapsedMs = 0;
    _voiceElapsedFloorMs = 0;
    _writingStarted = false;
    _writingCompleted = false;
    _voiceStarted = false;
    _voiceEnded = false;
    _voiceEndedNaturally = false;
    _voiceLoading = false;
    _voiceLoadElapsedMs = 0;
    _gateTimedOut = false;
    _hasWordBoundaries = false;
    _boundariesExhausted = false;
    _disarmAdvance();
    _scheduledCues = const [];
    _emittedCueIds.clear();
  }

  void _disarmAdvance() {
    _advanceArmed = false;
    _advanceElapsedMs = 0;
    _advanceTargetMs = 0;
    _visualDelayMs = 0;
  }

  int _clampNow(int nowMs) => nowMs < _lastNowMs ? _lastNowMs : nowMs;

  /// Word-aligned cues follow the voice clock (zeroed at voice start so late
  /// TTS after gate fallback never fires cues early); fallback cues follow
  /// handwriting progress.
  int get _activeCueClockMs {
    final effectiveVoiceMs = math.max(_voiceElapsedMs, _voiceElapsedFloorMs);
    if (!_hasWordBoundaries) return _writeElapsedMs;
    // A silent resume must not charge pre-voice fallback writing against
    // a cue whose timestamps start at the first audible sample.
    return _voiceStarted ? effectiveVoiceMs : math.max(effectiveVoiceMs, _writeElapsedMs - _writePreVoiceElapsedMs);
  }

  /// Accumulates active playback delta and returns any time past writing
  /// completion so a coarse tick carries leftover pause time accurately.
  int _accumulateActiveDelta(int dt) {
    if (dt <= 0) return 0;
    // A position stream can stop emitting entirely while buffering. Vsync,
    // pause and completion callbacks must not advance beyond the last sample.
    if (_voiceStarted && !_voiceEnded && _lastAudioClockMs != null) return 0;
    // A delayed tick can straddle the loading deadline. Only its silent
    // fallback portion advances the demo, even if writing already finished.
    final loadWait = _voiceLoadHoldActive ? maxVoiceLoadWaitMs - _voiceLoadElapsedMs : 0;
    // If the gap opened on the previous tick while a demo was still
    // staging, its first rendered frame is only available after this tick.
    if (_advanceArmed && !_visuals.values.any((clock) => !clock.frozen && !clock.usable && clock.progress < 1)) {
      _advanceElapsedMs += dt;
    }
    _advanceVisuals(dt - loadWait);
    _stepElapsedMs += dt;
    if (_voiceStarted && !_voiceEnded) _voiceElapsedMs += dt;
    if (_writingStarted && !_writingCompleted) {
      final remaining = math.max(0, _writeDurationMs - _writeElapsedMs);
      final writingDt = math.min(dt, remaining);
      if (_voiceLoadHoldActive && writingDt > 0) {
        _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + writingDt);
      }
      _writeElapsedMs = math.min(_writeDurationMs, _writeElapsedMs + dt);
      return dt > remaining ? dt - remaining : 0;
    }
    if (_writingCompleted && _voiceLoadHoldActive) {
      final remainingHold = math.max(0, maxVoiceLoadWaitMs - _voiceLoadElapsedMs);
      _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
      return dt > remainingHold ? dt - remainingHold : 0;
    }
    // After a stopped utterance resumes in silence the first tick also
    // counts toward the gap. Only the segment barrier can arm that gap.
    return _writingCompleted && !_advanceArmed && _canAutoAdvance ? dt : 0;
  }

  void _completeWriting(
    EduBoardStep step,
    List<EduBoardPlayerEffect> effects, {
    required int overflowDt,
    bool advanceNow = false,
  }) {
    _writingCompleted = true;
    // Flush progress-based fallback cues before leaving writing; word-timed
    // cues stay gated while TTS is still loading or delivering word boundaries,
    // falling back to silent flush only if voice fails, ends, or times out.
    if (!_hasWordBoundaries) {
      effects.addAll(_flushRemainingCues(step, skipDeferred: true));
    }
    _phase = EduPlayerPhase.speaking;
    var postHoldOverflow = overflowDt;
    if (_voiceLoadHoldActive && overflowDt > 0) {
      final remainingHold = math.max(0, maxVoiceLoadWaitMs - _voiceLoadElapsedMs);
      _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + overflowDt);
      postHoldOverflow = overflowDt > remainingHold ? overflowDt - remainingHold : 0;
    }
    _settleSegment(step, effects, overflowDt: postHoldOverflow, advanceNow: advanceNow);
  }

  // The only path from a finished segment to a gap, step pause or completion.
  void _settleSegment(
    EduBoardStep step,
    List<EduBoardPlayerEffect> effects, {
    int overflowDt = 0,
    bool advanceNow = true,
  }) {
    if (!_canAutoAdvance && !(predictionLocked && _voiceEnded)) return;
    if (predictionLocked) {
      _phase = EduPlayerPhase.awaitingInteraction;
      effects.add(EduPlayerAwaitInteractionEffect(step.id));
      return;
    }
    final startingGap = !_advanceArmed;
    if (startingGap) {
      _advanceArmed = true;
      // A coarse tick may have crossed the writing boundary. Its overflow
      // is already part of the gap, so it cannot also be pre-gap exposure.
      for (final clock in _visuals.values) {
        final delay = computeVisualHandoffDelayMs(
          baseGapOrBreathMs: 0,
          hasVisual: true,
          manipulable: clock.manipulable,
          creditedExposureMs: math.max(0, clock.creditedExposureMs - (clock.usable ? overflowDt : 0)),
        );
        _visualDelayMs = math.max(_visualDelayMs, delay);
      }
      _advanceTargetMs = math.max(_visualDelayMs, _pauseMsAfter(step));
      // A stage that only becomes visible on this tick has not yet had a
      // chance to render. Do not spend its whole viewing interval at once.
      _advanceElapsedMs = _visuals.values.any((clock) => !clock.usable) ? 0 : overflowDt;
    }
    final ready = advanceNow && !advancementInhibited && _advanceElapsedMs >= _advanceTargetMs;
    if (startingGap || ready) effects.addAll(_flushRemainingCues(step));
    if (ready) effects.add(_advanceOrComplete(step));
  }

  List<EduBoardPlayerEffect> _openVoiceGate(EduBoardStep step, {required bool fromGateFallback}) {
    if (!_writingStarted) {
      return _beginWriting(step, fromGateFallback: fromGateFallback);
    }
    if (_writingCompleted || _writeDurationMs <= 0 || _writeElapsedMs >= _writeDurationMs) {
      _writingCompleted = true;
      _phase = EduPlayerPhase.speaking;
      final effects = <EduBoardPlayerEffect>[];
      if (!_hasWordBoundaries && !predictionLocked) {
        final candidates = _cuesForSchedule(step, hasBoundaries: false);
        _scheduledCues = _buildFallbackTimings(step, candidates, _writeDurationMs);
        effects.addAll(_flushRemainingCues(step, skipDeferred: true));
      }
      _settleSegment(step, effects);
      return effects;
    }

    // Manual resume mid-write: preserve _writeElapsedMs & _emittedCueIds so
    // writing continues from the saved point without replaying emitted cues.
    _phase = EduPlayerPhase.writing;
    if (!_hasWordBoundaries) {
      final candidates = _cuesForSchedule(step, hasBoundaries: false);
      _scheduledCues = _buildFallbackTimings(step, candidates, _writeDurationMs);
    }
    final remainingMs = math.max(0, _writeDurationMs - _writeElapsedMs);
    final effects = <EduBoardPlayerEffect>[
      EduPlayerStartWritingEffect(
        stepId: step.id,
        stepOrder: step.order,
        durationMs: remainingMs,
        fromGateFallback: fromGateFallback,
        isResume: true,
      ),
    ];
    effects.addAll(_emitDueCues(step));
    return effects;
  }

  void _calibrateWriteDuration(EduBoardStep step, int audioDurationMs) {
    if (audioDurationMs <= 0 || _audioDurationMs == audioDurationMs) return;
    _audioDurationMs = audioDurationMs;
    _applyWriteCalibration(step, audioDurationMs);
  }

  void _applyWriteCalibration(EduBoardStep step, int audioDurationMs) {
    if (!_writingStarted || _writingCompleted || (pace?.isUpstreamSpeed ?? false)) return;
    final calibratedMs = computeWriteDurationMs(step, audioDurationMs: audioDurationMs);
    if (calibratedMs <= 0) return;
    // Preserve monotonic visual progress when audio duration resolves mid-write.
    final targetTotalMs = _writePreVoiceElapsedMs + calibratedMs;
    _writeStartProgress = currentProgress;
    _writeStartMs = _writeElapsedMs;
    _writeDurationMs = math.max(_writeElapsedMs, targetTotalMs);
    if (step.cues.isEmpty && fallbackCues != null) {
      _scheduledCues = _buildFallbackTimings(step, const [], _writeDurationMs);
    }
  }

  List<EduBoardPlayerEffect> _beginWriting(EduBoardStep step, {required bool fromGateFallback}) {
    _writingStarted = true;
    _writingCompleted = false;
    _stepElapsedMs = 0;
    _writeElapsedMs = 0;
    _writeStartMs = 0;
    _writeStartProgress = 0.0;
    _writeDurationMs = computeWriteDurationMs(step, audioDurationMs: _audioDurationMs);
    _phase = EduPlayerPhase.writing;

    if (!_hasWordBoundaries) {
      final candidates = _cuesForSchedule(step, hasBoundaries: false);
      _scheduledCues = _buildFallbackTimings(step, candidates, _writeDurationMs);
    }

    final effects = <EduBoardPlayerEffect>[
      EduPlayerStartWritingEffect(
        stepId: step.id,
        stepOrder: step.order,
        durationMs: _writeDurationMs,
        fromGateFallback: fromGateFallback,
      ),
    ];

    effects.addAll(_emitDueCues(step));
    return effects;
  }

  List<EduBoardCue> _cuesForSchedule(EduBoardStep step, {required bool hasBoundaries}) {
    return [
      for (final cue in step.cues)
        if (_isAutoCueEligible(step, cue, hasBoundaries: hasBoundaries)) cue,
    ];
  }

  bool _isVoiceAlignedCue(EduBoardStep step, EduBoardCue cue) {
    final hasWord = cue.word != null && cue.word!.trim().isNotEmpty;
    final hasPhrase = step.cuePhrases[cue.id]?.trim().isNotEmpty ?? false;
    return hasWord || hasPhrase;
  }

  bool _isAutoCueEligible(EduBoardStep step, EduBoardCue cue, {required bool hasBoundaries}) {
    if (cue.kind != EduCueKind.clear && cue.kind != EduCueKind.focus) return true;
    if (!hasBoundaries) return false;
    return _isVoiceAlignedCue(step, cue);
  }

  List<EduCueTiming> _buildFallbackTimings(EduBoardStep step, List<EduBoardCue> candidates, int writeDurationMs) {
    if (step.cues.isEmpty && fallbackCues != null) {
      final generated = fallbackCues!(step);
      return [
        for (var i = 0; i < generated.length; i++)
          EduCueTiming(
            cue: generated[i],
            triggerMs: (writeDurationMs * 0.45).round() + i * 450,
            matchedPhrase: false,
          ),
      ];
    }
    if (candidates.isEmpty) return const [];
    final slotMs = math.max(1, writeDurationMs ~/ (candidates.length + 1));
    final resolved = resolveCueTimings(
      cues: candidates,
      spokenText: step.captionFor(_segment),
      boundaries: const [],
      cuePhrases: step.cuePhrases,
      fallbackStartMs: slotMs,
      fallbackStaggerMs: slotMs,
    );
    return _stableSortByTriggerMs(resolved);
  }

  List<EduCueTiming> _stableSortByTriggerMs(List<EduCueTiming> timings) {
    if (timings.length <= 1) return List<EduCueTiming>.unmodifiable(timings);
    final indexed = [for (var i = 0; i < timings.length; i++) (index: i, timing: timings[i])];
    indexed.sort((a, b) {
      final cmp = a.timing.triggerMs.compareTo(b.timing.triggerMs);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });
    return List<EduCueTiming>.unmodifiable([for (final item in indexed) item.timing]);
  }

  List<EduBoardPlayerEffect> _emitDueCues(EduBoardStep step) {
    // _completeWriting appends to this list even for steps without cues.
    final effects = <EduBoardPlayerEffect>[];
    for (final timing in _scheduledCues) {
      if (_emittedCueIds.contains(timing.cue.id)) continue;
      if (_shouldDeferTiming(step, timing)) continue;
      final clock = step.cues.isEmpty ? _stepElapsedMs : _activeCueClockMs;
      if (clock >= timing.triggerMs) {
        _emittedCueIds.add(timing.cue.id);
        effects.add(
          EduPlayerCueEffect(
            stepId: step.id,
            cue: timing.cue,
            triggerMs: timing.triggerMs,
            matchedPhrase: timing.matchedPhrase,
          ),
        );
      }
    }
    return effects;
  }

  List<EduBoardPlayerEffect> _flushRemainingCues(EduBoardStep step, {bool skipDeferred = false}) {
    if (_scheduledCues.isEmpty) return const [];
    final effects = <EduBoardPlayerEffect>[];
    for (final timing in _scheduledCues) {
      if (skipDeferred && _shouldDeferTiming(step, timing)) continue;
      if (_emittedCueIds.add(timing.cue.id)) {
        effects.add(
          EduPlayerCueEffect(
            stepId: step.id,
            cue: timing.cue,
            triggerMs: timing.triggerMs,
            matchedPhrase: timing.matchedPhrase,
          ),
        );
      }
    }
    return effects;
  }

  int _pauseMsAfter(EduBoardStep step) {
    if (_advanceMode == EduLectureAdvanceMode.stepByStep) return gapMs;
    final nextIdx = _currentIndex + 1;
    if (nextIdx >= doc.steps.length) return gapMs;
    final nextStep = doc.steps[nextIdx];
    return nextStep.columnIndex != step.columnIndex ? breathMs : gapMs;
  }

  EduBoardPlayerEffect _advanceOrComplete(EduBoardStep finishedStep) {
    final nextIdx = _currentIndex + 1;
    final pauseMs = _advanceTargetMs;
    if (nextIdx < doc.steps.length) {
      if (_advanceMode == EduLectureAdvanceMode.stepByStep) {
        _disarmAdvance();
        _phase = EduPlayerPhase.stepPaused;
        return EduPlayerStepPausedEffect(
          stepId: finishedStep.id,
          stepOrder: finishedStep.order,
          nextIndex: nextIdx,
        );
      }
      final nextStep = doc.steps[nextIdx];
      _enterStep(nextIdx);
      return EduPlayerAdvanceEffect(
        fromStepId: finishedStep.id,
        toStepId: nextStep.id,
        toStepOrder: nextStep.order,
        toIndex: nextIdx,
        pauseMs: pauseMs,
      );
    }
    _clearStepState();
    _currentIndex = -1;
    _phase = EduPlayerPhase.done;
    return EduPlayerCompleteEffect(lastStepId: finishedStep.id);
  }
}
