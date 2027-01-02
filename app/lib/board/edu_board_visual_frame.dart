// Board visuals have their own media clock. Neither spoken words nor ink
// progress are instructions to change an experiment's parameters.
import 'dart:math' as math;

enum EduBoardVisualTarget { lab, embeddedUi, image }

final class EduBoardVisualFrame {
  EduBoardVisualFrame({
    required this.stepId,
    required this.target,
    required this.componentId,
    required this.revealProgress,
    Map<String, double>? parameters,
    this.frozenByLearner = false,
  }) : parameters = parameters == null ? null : Map.unmodifiable(parameters);

  final String stepId;
  final EduBoardVisualTarget target;
  final String componentId;
  final double revealProgress;
  final Map<String, double>? parameters;
  final bool frozenByLearner;
}

final class EduBoardInteractionContact {
  const EduBoardInteractionContact({required this.stepId, required this.componentId, required this.pointerId});

  final String stepId;
  final String componentId;
  final int pointerId;

  @override
  bool operator ==(Object other) =>
      other is EduBoardInteractionContact &&
      stepId == other.stepId &&
      componentId == other.componentId &&
      pointerId == other.pointerId;

  @override
  int get hashCode => Object.hash(stepId, componentId, pointerId);
}

/// An edited release is distinct from a plain lift, and from cancellation
/// after a control has already received moves.
enum EduBoardContactPhase { down, up, edited, cancel }

typedef EduBoardContactCallback = void Function(EduBoardInteractionContact contact, EduBoardContactPhase phase);

int computeVisualHandoffDelayMs({
  required int baseGapOrBreathMs,
  required int creditedExposureMs,
  required bool manipulable,
  required bool hasVisual,
}) {
  if (!hasVisual) return baseGapOrBreathMs;
  final minimum = manipulable ? 2500 : 1200;
  final floor = manipulable ? 1200 : 700;
  return math.max(baseGapOrBreathMs, math.max(minimum - creditedExposureMs, floor));
}

/// One clock per component of the current narration segment. It stays in
/// place across nested interrupts, just like the mounted learner controls.
final class EduBoardVisualClock {
  EduBoardVisualClock(this.stepId, this.target, {required this.manipulable});

  final String stepId;
  final EduBoardVisualTarget target;
  final bool manipulable;
  int elapsedMs = 0;
  int creditedExposureMs = 0;
  bool usable = false;
  bool frozen = false;

  // Finish staging early even when the narration and writing are very long.
  double get progress => (elapsedMs / 320).clamp(0.0, 1.0);

  void advance(int deltaMs) {
    if (!frozen) elapsedMs += deltaMs;
    if (usable) creditedExposureMs += deltaMs;
  }

  EduBoardVisualFrame? _lastFrame;
  EduBoardVisualFrame get frame {
    final previous = _lastFrame;
    if (previous != null && previous.revealProgress == progress && previous.frozenByLearner == frozen) {
      return previous;
    }
    return _lastFrame = EduBoardVisualFrame(
      stepId: stepId,
      target: target,
      componentId: target.name,
      revealProgress: progress,
      frozenByLearner: frozen,
    );
  }
}
