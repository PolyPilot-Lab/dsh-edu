import 'dart:convert';

import 'edu_board_model.dart';
import 'edu_lab_humanities_spec.dart';

/// Encode the resolved board. The original chat fence may only be an early
/// stream fragment, or predate later edits and newly attached branches.
String encodeEduBoard(EduBoardDoc doc) => jsonEncode({
  'id': doc.id,
  'title': doc.title,
  'subject': ?doc.subject,
  'ledgerKey': ?doc.ledgerKey,
  'reveal': doc.revealStepByStep ? 'step' : 'all',
  'columns': [
    for (final column in doc.columns)
      {'id': column.id, 'title': column.title, 'steps': column.steps.map(_step).toList()},
  ],
  if (doc.branchLinks.isNotEmpty)
    'branchLinks': [
      for (final link in doc.branchLinks)
        {'fromStepId': link.fromStepId, 'toColumnId': link.toColumnId, 'label': ?link.label},
    ],
});

/// Appending steps, or reopening a shorter version, preserves the shared
/// teaching sequence. Matching step IDs alone says nothing about its contents.
bool sameEduBoardStepPrefix(EduBoardDoc a, EduBoardDoc b) {
  if (a.id != b.id) return false;
  for (var i = 0; i < a.steps.length && i < b.steps.length; i++) {
    final left = a.steps[i];
    final right = b.steps[i];
    if (!sameEduBoardStepContent(left, right)) return false;
  }
  return true;
}

/// Compare the teaching content independently of its position on the page.
bool sameEduBoardStepContent(EduBoardStep left, EduBoardStep right) =>
    identical(left, right) || jsonEncode(_step(left)) == jsonEncode(_step(right));

/// A streamed step may reparse an unchanged lab or replace it under the same ID.
bool sameEduLabContent(EduLabSpec? left, EduLabSpec? right) =>
    identical(left, right) || (left != null && right != null && jsonEncode(_lab(left)) == jsonEncode(_lab(right)));

Map<String, Object?> _step(EduBoardStep step) => {
  'id': step.id,
  'kind': step.kind.name,
  'title': step.title,
  if (step.body.isNotEmpty) 'body': step.body,
  'formula': ?step.formula,
  'why': ?step.why,
  'tag': ?step.tag,
  'say': ?step.say,
  if (step.lab case final lab?) 'lab': _lab(lab),
  if (step.uiJson case final ui?) 'ui': jsonDecode(ui),
  if (step.cues.isNotEmpty)
    'cues': [
      for (final cue in step.cues)
        {
          'cueId': cue.id,
          'kind': cue.kind.name,
          'stepId': ?cue.stepId,
          'stepOrder': ?cue.stepOrder,
          'target': cue.target.name,
          'note': ?cue.note,
          'color': cue.color,
          'reveal': cue.reveal,
          'until': cue.until.name,
          'leadMs': cue.leadMs,
          'word': ?cue.word,
          'toStepId': ?cue.toStepId,
          'toTarget': cue.toTarget.name,
          'atPhrase': ?step.cuePhrases[cue.id],
        },
    ],
  if (step.blockPhrases.isNotEmpty) 'blockPhrases': step.blockPhrases,
  if (step.predict case final predict?) 'predict': _predict(predict),
  if (step.sourceRef case final ref?)
    'sourceRef': {'file': ref.file, 'page': ref.page, 'quote': ?ref.quote, 'maskedAnswer': ?ref.maskedAnswer},
  if (step.closedBook case final check?)
    'closedBook': {
      'variantKey': check.variantKey,
      'stem': check.stem,
      'kind': check.kind,
      'options': check.options,
      'correctOptionIndex': ?check.correctOptionIndex,
      'expectedAnswer': ?check.expectedAnswer,
      'referencePoints': ?check.referencePoints,
      'structureNote': ?check.structureNote,
      'hint': ?check.hint,
    },
  if (step.allowScratchpad) 'scratchpad': true,
};

Map<String, Object?> _predict(EduPredictChallenge p) => {
  'question': p.question,
  'options': p.options,
  'correctIndex': ?p.correctIndex,
  'revealExplanation': p.revealExplanation,
};

Map<String, Object?> _lab(EduLabSpec lab) => switch (lab) {
  EduLabStemV3(:final spec) => spec.toJson(),
  EduLabTangent() => {
    'type': 'tangent',
    'coefficient': lab.coefficient,
    'power': lab.power,
    'at': lab.at,
    'label': ?lab.label,
  },
  EduLabIntegral() => {
    'type': 'integral',
    'coefficient': lab.coefficient,
    'power': lab.power,
    'lower': lab.lower,
    'upper': lab.upper,
    'divisions': lab.initialDivisions,
    'label': ?lab.label,
  },
  EduLabVectorPlane() => {
    'type': 'vector_plane',
    'vectors': [
      for (final v in lab.vectors) {'name': v.name, 'x': v.x, 'y': v.y, 'draggable': v.draggable, 'label': ?v.label},
    ],
    'combo': [
      for (final t in lab.combo) {'of': t.of, 'by': t.by},
    ],
    'comboLabel': ?lab.comboLabel,
    'matrix': ?lab.matrix,
    'showUnitSquare': lab.showUnitSquare,
    'label': ?lab.label,
  },
  EduLabExprCalculus(:final spec) => {
    'type': 'expr_calculus',
    'expr': spec.expr,
    'mode': spec.mode.name,
    'xMin': spec.xMin,
    'xMax': spec.xMax,
    'at': spec.at,
    'lower': spec.lower,
    'upper': spec.upper,
    'taylorOrder': spec.taylorOrder,
    'divisions': spec.divisions,
    'goalPrompt': ?spec.goalPrompt,
    'goalTargetX': ?spec.goalTargetX,
    'goalTolerance': spec.goalTolerance,
    'goalSuccessText': ?spec.goalSuccessText,
    'label': ?spec.label,
  },
  EduLabSignalWave(:final spec) => {
    'type': 'signal_wave',
    'mode': spec.mode.name,
    'waveform': spec.waveform.name,
    'harmonics': spec.harmonics,
    'signalFreq': spec.signalFreq,
    'sampleRate': spec.sampleRate,
    'kernelA': spec.kernelA.name,
    'kernelB': spec.kernelB.name,
    'pulseWidthA': spec.pulseWidthA,
    'pulseWidthB': spec.pulseWidthB,
    'initialShift': spec.initialShift,
    'goalPrompt': ?spec.goalPrompt,
    'label': ?spec.label,
  },
  EduLabProbability(:final spec) => {
    'type': 'probability_area',
    'mode': spec.mode.name,
    'pA': spec.pA,
    'pBGivenA': spec.pBGivenA,
    'pBGivenNotA': spec.pBGivenNotA,
    'eventALabel': spec.eventALabel,
    'eventBLabel': spec.eventBLabel,
    'distribution': spec.distribution.name,
    'mean': spec.mean,
    'stdDev': spec.stdDev,
    'n': spec.n,
    'p': spec.p,
    'lambda': spec.lambda,
    'intervalLow': spec.intervalLow,
    'intervalHigh': spec.intervalHigh,
    'label': ?spec.label,
  },
  EduLabMatrixSteps(:final spec) => {
    'type': 'matrix_steps',
    'matrix': spec.entries,
    'augmented': spec.augmented,
    'label': ?spec.label,
  },
  EduLabConceptMap(:final spec) => {
    'type': spec.kind,
    'nodes': [
      for (final n in spec.nodes) {'id': n.id, 'label': n.label, 'detail': n.detail, 'role': n.role.name},
    ],
    'edges': [
      for (final e in spec.edges) {'from': e.from, 'to': e.to, 'label': e.label},
    ],
    'label': ?spec.label,
    if (spec.predict case final predict?) 'predict': _predict(predict),
  },
  EduLabClozeRecall(:final spec) => {
    'type': 'cloze_recall',
    'prompt': spec.prompt,
    'sourceRef': ?spec.sourceRef,
    'segments': [
      for (final s in spec.segments)
        if (s.isBlank) {'blank': s.text, 'hint': ?s.hint} else s.text,
    ],
    'label': ?spec.label,
    if (spec.predict case final predict?) 'predict': _predict(predict),
  },
};
