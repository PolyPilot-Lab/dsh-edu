// Pure-Dart voice-synchronized timeline and LIFO interrupt-checkpoint state
// machine for the infinite whiteboard. Time is supplied deterministically by
// callers so the engine stays independent of Timer/Widget and lib/ui/.

import 'dart:math' as math;

import '../speech/edge_tts.dart' show EdgeWordBoundary;
import 'edu_board_cue.dart';
import 'edu_board_encoding.dart' show sameEduBoardStepPrefix;
import 'edu_board_model.dart';
import 'edu_board_store.dart' show EduBoardWritePace;
import 'edu_board_timeref.dart';

/// Lifecycle phase of [EduBoardPlayer].
enum EduPlayerPhase { idle, awaitingVoice, writing, speaking, interrupted, done }

/// Deterministic side-effect emitted by [EduBoardPlayer] for the UI/audio host.
sealed class EduBoardPlayerEffect {
  const EduBoardPlayerEffect();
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
    required this.lastAudioClockNowMs,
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
  final int? lastAudioClockNowMs;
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
  }) : gateMs = math.max(0, gateMs),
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
  int? _lastAudioClockNowMs;
  bool _audioClockStalled = false;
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

  List<EduCueTiming> _scheduledCues = const [];
  final Set<String> _emittedCueIds = <String>{};
  final List<_InternalCheckpoint> _breakStack = <_InternalCheckpoint>[];

  EduPlayerPhase get phase => _phase;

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

  /// Advances the timeline deterministically to [nowMs].
  List<EduBoardPlayerEffect> tick(int nowMs) {
    if (_disposed) return const [];
    if (_phase == EduPlayerPhase.idle || _phase == EduPlayerPhase.done || _phase == EduPlayerPhase.interrupted) {
      return const [];
    }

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
        effects.addAll(_beginWriting(step, fromGateFallback: true));
      }
      return effects;
    }

    final overflowDt = _accumulateActiveDelta(dt);
    effects.addAll(_emitDueCues(step));

    if (_phase == EduPlayerPhase.writing && _writeElapsedMs >= _writeDurationMs) {
      _completeWriting(step, effects, overflowDt: overflowDt);
    } else if (_writingCompleted && !_advanceArmed && _canAutoAdvance) {
      effects.addAll(_flushRemainingCues(step));
      _armAdvanceIfNeeded(initialElapsedMs: overflowDt);
    }

    if (_advanceArmed && _advanceElapsedMs >= _advanceTargetMs) {
      effects.addAll(_flushRemainingCues(step));
      effects.add(_advanceOrComplete(step));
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
    if (_disposed ||
        _phase == EduPlayerPhase.idle ||
        _phase == EduPlayerPhase.done ||
        _phase == EduPlayerPhase.interrupted) {
      return const [];
    }
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceStarted || _voiceEnded) return const [];
    if (_voiceLoading == loading) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final effects = <EduBoardPlayerEffect>[];
    var overflowDt = 0;
    if (_writingStarted) {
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
    } else if (_writingCompleted && _canAutoAdvance) {
      effects.addAll(_flushRemainingCues(step));
      _armAdvanceIfNeeded(initialElapsedMs: overflowDt);
      if (_advanceArmed && _advanceElapsedMs >= _advanceTargetMs) {
        effects.add(_advanceOrComplete(step));
      }
    } else if (_writingStarted && !_writingCompleted) {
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
    if (_disposed ||
        _phase == EduPlayerPhase.idle ||
        _phase == EduPlayerPhase.done ||
        _phase == EduPlayerPhase.interrupted) {
      return const [];
    }
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceStarted) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    _voiceLoading = false;
    _voiceStarted = true;
    _lastAudioClockMs = null;
    _lastAudioClockNowMs = null;
    _audioClockStalled = false;
    if (audioDurationMs != null && audioDurationMs > 0) {
      _audioDurationMs = audioDurationMs;
    }
    // Cancel silent-mode auto-advance if delayed TTS arrives before stepping.
    if (!_voiceEnded) {
      _disarmAdvance();
    }

    if (!_writingStarted) {
      _writePreVoiceElapsedMs = 0;
      return _beginWriting(step, fromGateFallback: false);
    }

    // Gate fallback already started writing; sync active delta first, then
    // anchor voice clock to 0 so delayed Edge WordBoundaries stay aligned with
    // actual audio start rather than pre-voice silent writing time.
    final overflowDt = _accumulateActiveDelta(dt);
    _writePreVoiceElapsedMs = _writeElapsedMs;
    _voiceElapsedMs = 0;
    _voiceElapsedFloorMs = 0;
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
    if (_disposed ||
        _phase == EduPlayerPhase.idle ||
        _phase == EduPlayerPhase.done ||
        _phase == EduPlayerPhase.interrupted) {
      return const [];
    }
    final step = currentStep;
    if (step == null || step.id != stepId || _voiceEnded) return const [];

    final safeNow = _clampNow(nowMs);
    final dt = safeNow - _lastNowMs;
    _lastNowMs = safeNow;

    final effects = <EduBoardPlayerEffect>[];
    if (_writingStarted) {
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
    _audioClockStalled = false;

    if (!natural) {
      _disarmAdvance();
      if (_writingCompleted) {
        effects.addAll(_flushRemainingCues(step));
      } else if (_writingStarted) {
        effects.addAll(_emitDueCues(step));
      }
      return effects;
    }

    if (_writingCompleted) {
      effects.addAll(_flushRemainingCues(step));
      // Post-step pause starts from voice end (the later completion instant),
      // never crediting speaking-after-writing time toward gapMs/breathMs.
      _armAdvanceIfNeeded(initialElapsedMs: 0);
      if (_advanceArmed && _advanceElapsedMs >= _advanceTargetMs) {
        effects.add(_advanceOrComplete(step));
      }
    } else if (_writingStarted) {
      effects.addAll(_emitDueCues(step));
    }

    return effects;
  }

  /// Drives handwriting calibration, writing progress, and due cues from the
  /// active audio playback clock ([elapsedMs]) for [stepId].
  ///
  /// Passing [nowMs] keeps the player's wall-clock anchor aligned so inter-frame
  /// [tick] calls interpolate smoothly without double-counting elapsed audio time.
  List<EduBoardPlayerEffect> tickAudioClock(
    String stepId, {
    required int elapsedMs,
    int? audioDurationMs,
    int? nowMs,
  }) {
    if (_disposed ||
        _phase == EduPlayerPhase.idle ||
        _phase == EduPlayerPhase.done ||
        _phase == EduPlayerPhase.interrupted) {
      return const [];
    }
    final step = currentStep;
    if (step == null || step.id != stepId) return const [];

    int? safeNow;
    if (nowMs != null) {
      safeNow = _clampNow(nowMs);
      _lastNowMs = safeNow;
    }

    if (audioDurationMs != null && audioDurationMs > 0) {
      _calibrateWriteDuration(step, audioDurationMs);
    }

    final safeElapsed = math.max(0, elapsedMs);
    final prevAudio = _lastAudioClockMs;
    final timeAdvanced = safeNow == null || _lastAudioClockNowMs == null || safeNow > _lastAudioClockNowMs!;
    _audioClockStalled = prevAudio != null && safeElapsed <= prevAudio && timeAdvanced;
    final monotonicAudio = prevAudio != null && safeElapsed < prevAudio ? prevAudio : safeElapsed;
    _lastAudioClockMs = monotonicAudio;
    if (safeNow != null) {
      _lastAudioClockNowMs = safeNow;
    }

    if (_voiceStarted && !_voiceEnded) {
      _voiceElapsedMs = monotonicAudio;
      _voiceElapsedFloorMs = monotonicAudio;
    } else if (monotonicAudio > _voiceElapsedFloorMs) {
      _voiceElapsedFloorMs = monotonicAudio;
    }

    if (!_writingStarted) return const [];

    var overflowDt = 0;
    if (_voiceStarted && !_voiceEnded) {
      final targetStepElapsed = _writePreVoiceElapsedMs + monotonicAudio;
      if (targetStepElapsed > _stepElapsedMs) {
        _stepElapsedMs = targetStepElapsed;
      }
      if (!_writingCompleted) {
        final targetWrite = _writePreVoiceElapsedMs + monotonicAudio;
        if (targetWrite > _writeElapsedMs) {
          if (targetWrite >= _writeDurationMs) {
            overflowDt = targetWrite - _writeDurationMs;
            _writeElapsedMs = _writeDurationMs;
          } else {
            _writeElapsedMs = targetWrite;
          }
        }
      }
    }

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
    bool boundariesComplete = false,
    int? audioDurationMs,
  }) {
    if (_disposed ||
        _phase == EduPlayerPhase.idle ||
        _phase == EduPlayerPhase.done ||
        _phase == EduPlayerPhase.interrupted) {
      return const [];
    }
    final step = currentStep;
    if (step == null || step.id != stepId) return const [];

    var resolvedDurationMs = audioDurationMs != null && audioDurationMs > 0 ? audioDurationMs : 0;
    if (resolvedDurationMs <= 0 && boundariesComplete && boundaries.isNotEmpty) {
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

    if (boundaries.isEmpty) {
      _hasWordBoundaries = false;
      _boundariesExhausted = true;
      _scheduledCues = _buildFallbackTimings(step, candidates, writeDuration);
    } else {
      _hasWordBoundaries = true;
      _boundariesExhausted = boundariesComplete;
      final slotMs = math.max(1, writeDuration ~/ (candidates.length + 1));
      final resolved = resolveCueTimings(
        cues: candidates,
        spokenText: step.spokenText,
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
      if (_writingStarted) {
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
    if (!_writingStarted) return const [];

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

  /// Pushes the active playback point onto the LIFO [breakStack] and freezes
  /// the timeline while a student question is handled. Supports nested calls.
  List<EduBoardPlayerEffect> onInterrupt({required int nowMs}) {
    if (_disposed || _phase == EduPlayerPhase.idle || _phase == EduPlayerPhase.done) {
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
    if (_phase != EduPlayerPhase.interrupted) {
      if (_writingStarted) {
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
        lastAudioClockNowMs: _lastAudioClockNowMs,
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
    _lastAudioClockNowMs = frame.lastAudioClockNowMs;
    _audioClockStalled = false;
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

    if (voiceStopped && _phase != EduPlayerPhase.interrupted && (_voiceStarted || _voiceLoading) && !_voiceEnded) {
      _voiceStarted = false;
      _voiceLoading = false;
      _lastAudioClockMs = null;
      _lastAudioClockNowMs = null;
      _audioClockStalled = false;
      if (_writingCompleted && _canAutoAdvance) _armAdvanceIfNeeded();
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

  bool _shouldDeferTiming(EduBoardStep step, EduCueTiming timing) =>
      _awaitingWordBoundaries && !timing.matchedPhrase && _isVoiceAlignedCue(step, timing.cue);

  bool get _canAutoAdvance => _voiceEnded ? _voiceEndedNaturally : (!_voiceStarted && !_voiceLoadHoldActive);

  void _enterStep(int index) {
    _clearStepState();
    _currentIndex = index;
    _phase = EduPlayerPhase.awaitingVoice;
  }

  void _clearStepState() {
    _gateElapsedMs = 0;
    _stepElapsedMs = 0;
    _writeElapsedMs = 0;
    _writeDurationMs = 0;
    _writeStartMs = 0;
    _writeStartProgress = 0.0;
    _writePreVoiceElapsedMs = 0;
    _audioDurationMs = null;
    _lastAudioClockMs = null;
    _lastAudioClockNowMs = null;
    _audioClockStalled = false;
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
  }

  int _clampNow(int nowMs) => nowMs < _lastNowMs ? _lastNowMs : nowMs;

  /// Word-aligned cues follow the voice clock (zeroed at voice start so late
  /// TTS after gate fallback never fires cues early); fallback cues follow
  /// handwriting progress.
  int get _activeCueClockMs {
    final effectiveVoiceMs = math.max(_voiceElapsedMs, _voiceElapsedFloorMs);
    if (!_hasWordBoundaries) return _writeElapsedMs;
    return _voiceStarted ? effectiveVoiceMs : math.max(effectiveVoiceMs, _writeElapsedMs);
  }

  /// Accumulates active playback delta and returns any time past writing
  /// completion so a coarse tick carries leftover pause time accurately.
  int _accumulateActiveDelta(int dt) {
    if (dt <= 0) return 0;
    // Freeze wall-clock interpolation whenever the live audio clock reports no
    // forward progress so writing and cues stay locked to actual playback.
    if (_audioClockStalled && _voiceStarted && !_voiceEnded) {
      return 0;
    }
    final audioSynced = _voiceStarted && !_voiceEnded && _lastAudioClockMs != null;
    if (_voiceStarted && !_voiceEnded) {
      _voiceElapsedMs += dt;
    }
    if (audioSynced) {
      final syncedElapsed = _writePreVoiceElapsedMs + _voiceElapsedMs;
      if (syncedElapsed > _stepElapsedMs) {
        _stepElapsedMs = syncedElapsed;
      }
    } else {
      _stepElapsedMs += dt;
    }
    if (_advanceArmed) {
      _advanceElapsedMs += dt;
    }
    if (_writingStarted && !_writingCompleted) {
      final remaining = math.max(0, _writeDurationMs - _writeElapsedMs);
      final writingDt = math.min(dt, remaining);
      if (_voiceLoadHoldActive && writingDt > 0) {
        _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + writingDt);
      }
      if (audioSynced) {
        final rawTarget = _writePreVoiceElapsedMs + _voiceElapsedMs;
        final clampedTarget = math.min(_writeDurationMs, rawTarget);
        if (clampedTarget > _writeElapsedMs) {
          _writeElapsedMs = clampedTarget;
        }
        return rawTarget > _writeDurationMs ? rawTarget - _writeDurationMs : 0;
      }
      _writeElapsedMs = math.min(_writeDurationMs, _writeElapsedMs + dt);
      return dt > remaining ? dt - remaining : 0;
    }
    if (_writingCompleted && _voiceLoadHoldActive) {
      final remainingHold = math.max(0, maxVoiceLoadWaitMs - _voiceLoadElapsedMs);
      _voiceLoadElapsedMs = math.min(maxVoiceLoadWaitMs, _voiceLoadElapsedMs + dt);
      return dt > remainingHold ? dt - remainingHold : 0;
    }
    return 0;
  }

  void _completeWriting(EduBoardStep step, List<EduBoardPlayerEffect> effects, {required int overflowDt}) {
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
    if (_canAutoAdvance) {
      effects.addAll(_flushRemainingCues(step));
      _armAdvanceIfNeeded(initialElapsedMs: postHoldOverflow);
    }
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
    if (candidates.isEmpty) return const [];
    final slotMs = math.max(1, writeDurationMs ~/ (candidates.length + 1));
    final resolved = resolveCueTimings(
      cues: candidates,
      spokenText: step.spokenText,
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
      if (_activeCueClockMs >= timing.triggerMs) {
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
    final nextIdx = _currentIndex + 1;
    if (nextIdx >= doc.steps.length) return gapMs;
    final nextStep = doc.steps[nextIdx];
    return nextStep.columnIndex != step.columnIndex ? breathMs : gapMs;
  }

  void _armAdvanceIfNeeded({int initialElapsedMs = 0}) {
    if (_advanceArmed) return;
    final step = currentStep;
    if (step == null) return;
    _advanceArmed = true;
    _advanceTargetMs = _pauseMsAfter(step);
    _advanceElapsedMs = math.max(0, initialElapsedMs);
  }

  EduBoardPlayerEffect _advanceOrComplete(EduBoardStep finishedStep) {
    final nextIdx = _currentIndex + 1;
    final pauseMs = _pauseMsAfter(finishedStep);
    if (nextIdx < doc.steps.length) {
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
