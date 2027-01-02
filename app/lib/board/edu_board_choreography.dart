// A prediction has one disclosure boundary, even when its lab also asks a
// question. Legacy narration and cue notes have no separate public prefix.
import '../diagnostics/secret_mask.dart' show maskSecrets;
import '../dsh_ui/dsh_ui_model.dart' show DshUiParsed, parseDshUiUncached;
import '../speech/speech_out.dart' show speakable;
import 'edu_board_cue.dart' show cleanSpokenMathForTts;
import 'edu_board_model.dart';
import 'edu_board_visual_frame.dart';
import 'edu_lab_humanities_spec.dart' show EduPredictChallenge;

enum EduStepNarrationSegment { prompt, explanation, full }

extension EduStepChoreography on EduBoardStep {
  /// Resolve once on entry. A card may contain both a lab and a static chart.
  Map<EduBoardVisualTarget, bool> get visualManipulability => {
    if (lab != null) EduBoardVisualTarget.lab: true,
    if (uiJson case final source?)
      if (parseDshUiUncached(source) case DshUiParsed(:final view))
        EduBoardVisualTarget.embeddedUi: view.live != null,
  };

  EduPredictChallenge? get activePrediction => predict ?? lab?.predict;

  bool predictionLocked(bool committed) => !committed && activePrediction != null;

  /// A body above gated media is the public prompt. An unrenderable UI
  /// payload cannot promote a text answer to a prompt.
  bool predictionWrapsMedia({required bool hasUi}) =>
      predict != null && ((formula?.trim().isNotEmpty ?? false) || lab != null || hasUi);

  bool protectsBody({required bool hasUi}) => predict != null && !predictionWrapsMedia(hasUi: hasUi);

  EduStepNarrationSegment initialSegment({required bool committed}) =>
      predictionLocked(committed) ? EduStepNarrationSegment.prompt : EduStepNarrationSegment.full;

  String captionFor(EduStepNarrationSegment segment) {
    if (segment == EduStepNarrationSegment.prompt) {
      return _sanitizeSpeech(activePrediction?.question ?? '');
    }
    if (segment == EduStepNarrationSegment.explanation && (say?.trim().isEmpty ?? true)) {
      final explanation = activePrediction?.revealExplanation.trim();
      if (explanation != null && explanation.isNotEmpty) return explanation;
    }
    return spokenText;
  }

  String speechFor(EduStepNarrationSegment segment) =>
      segment == EduStepNarrationSegment.prompt ? captionFor(segment) : _sanitizeSpeech(captionFor(segment));
}

// Mask before math/Markdown can break up a credential, then again in case
// stripping markup joined fragments. An empty prompt is deliberately silent.
String _sanitizeSpeech(String text) {
  final math = cleanSpokenMathForTts(maskSecrets(text, mark: ''));
  return maskSecrets(speakable(maskSecrets(math, mark: '')), mark: '').trim();
}
