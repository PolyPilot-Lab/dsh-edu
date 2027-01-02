import 'package:dsh_app/board/edu_board_choreography.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_vision_payload.dart';
import 'package:flutter_test/flutter_test.dart';

const _secret = 'AnswerSentinel713';
const _gate = {
  'question': '先算 x^2',
  'options': ['甲', '乙'],
  'revealExplanation': '解析$_secret',
};
final _lab = {
  'type': 'concept_map',
  'nodes': [
    {'label': _secret},
  ],
  'predict': {..._gate, 'question': '实验问题'},
};

EduBoardDoc _board(Map<String, Object?> fields) => parseEduBoardMap({
  'steps': [
    {
      'id': 'p',
      'title': '公共标题',
      'body': '公共提示',
      'say': '不可拆分的讲解$_secret',
      'blockPhrases': {'body': _secret},
      'cues': [
        {'kind': 'circle', 'note': _secret, 'atPhrase': _secret},
      ],
      ...fields,
    },
    {
      'id': 'other',
      'body': '另一张卡片',
      'cues': [
        {'kind': 'circle', 'stepId': 'p', 'note': _secret},
      ],
    },
  ],
})!;

void main() {
  test('ordinary reads and replay after a commitment keep the full utterance', () {
    for (final step in [
      _board({}).steps.first,
      _board({'predict': _gate}).steps.first,
    ]) {
      expect(step.initialSegment(committed: true), EduStepNarrationSegment.full);
      expect(step.speechFor(EduStepNarrationSegment.full), step.say);
    }
    expect(_board({}).steps.first.initialSegment(committed: false), EduStepNarrationSegment.full);
  });

  test('one outer challenge owns narration and takes precedence over the lab', () {
    final step = _board({'predict': _gate, 'lab': _lab}).steps.first;
    expect(step.activePrediction, same(step.predict));
    final segment = step.initialSegment(committed: false);
    expect(segment, EduStepNarrationSegment.prompt);
    expect(step.captionFor(segment), '先算 x的平方');
    expect(step.speechFor(segment), '先算 x的平方');
    expect(step.speechFor(EduStepNarrationSegment.explanation), step.say);
    final fallback = _board({'predict': _gate, 'lab': _lab, 'say': null}).steps.first;
    expect(fallback.speechFor(EduStepNarrationSegment.explanation), '解析$_secret');
  });

  test('a stripped prompt stays silent even with a complete legacy answer', () {
    final step = _board({
      'predict': {..._gate, 'question': r'$$$$'},
      'body': _secret,
      'why': _secret,
    }).steps.first;
    expect(step.speechFor(EduStepNarrationSegment.prompt), isEmpty);
    expect(step.captionFor(EduStepNarrationSegment.prompt), isEmpty);
    expect(step.protectsBody(hasUi: false), isTrue);
    expect(step.protectsBody(hasUi: true), isFalse);
  });

  for (final labOnly in [true, false]) {
    test('live vision and both sheet formats exclude narration and cue notes, lab only = $labOnly', () {
      final doc = _board({
        'lab': _lab,
        if (!labOnly) 'predict': _gate,
        'formula': labOnly ? 'x=2' : _secret,
        'why': labOnly ? '公开理由' : _secret,
      });
      final step = doc.steps.first;
      expect(step.speechFor(step.initialSegment(committed: false)), labOnly ? '实验问题' : '先算 x的平方');
      for (final visible in [
        visibleBoardForVision(doc, revealedCount: 2),
        visibleBoardForExport(doc, 2, unlockedPredictStepIds: const {}),
      ]) {
        expect(visible.steps.first.body, '公共提示');
        expect(visible.steps.first.why, labOnly ? '公开理由' : null);
        expect(visible.steps.first.formula, labOnly ? 'x=2' : null);
        expect(visible.steps.first.say, isNull);
        expect(visible.steps.first.lab, isNull);
        expect(visible.steps.first.blockPhrases, isEmpty);
        for (final output in [encodeEduBoard(visible), exportBoardToHtml(visible), exportBoardToMarkdown(visible)]) {
          expect(output, isNot(contains(_secret)));
        }
      }
      final unlocked = visibleBoardForVision(doc, revealedCount: 2, unlockedPredictStepIds: const {'p'});
      expect(unlocked.steps.first.say, step.say);
      expect(unlocked.steps.first.cues.single.note, _secret);
    });
  }
}
