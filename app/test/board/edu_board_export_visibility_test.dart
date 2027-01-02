import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_vision_payload.dart';
import 'package:dsh_app/board/edu_board_visual_frame.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_interaction.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_model.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _predict = {
  'question': 'Which option?',
  'options': ['First', 'AnswerOption'],
  'correctIndex': 1,
  'revealExplanation': 'AnswerExplanation',
};

const _ui = {'type': 'text', 'title': 'AnswerUI', 'text': 'Hidden panel'};

const _labs = {
  'concept_map': {
    'type': 'concept_map',
    'nodes': [
      {'label': 'SecretLab'},
    ],
    'predict': _predict,
  },
  'cloze_recall': {'type': 'cloze_recall', 'prompt': 'SecretLab', 'text': 'Fill {{this}}', 'predict': _predict},
};

const _media = {
  'id': 'media',
  'title': 'Question',
  'body': 'Public prompt',
  'formula': 'AnswerFormula',
  'tag': '(3)',
  'why': 'AnswerWhy',
  'say': 'AnswerSpeech',
  'lab': {'type': 'tangent', 'label': 'AnswerLab'},
  'blockPhrases': {'formula': 'AnswerBeat'},
};

bool _canRenderUi(String source) => parseDshUi(source) is DshUiParsed;

List<String> _sheets(EduBoardDoc doc) => [exportBoardToMarkdown(doc), exportBoardToHtml(doc)];

class _Pace extends EduBoardWritePaceController {
  _Pace(this.pace);
  final EduBoardWritePace pace;

  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => pace;
}

class _LoadingSpeech extends ReadAloudController {
  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }
}

void main() {
  final board = parseEduBoardMap({
    'steps': [
      {..._media, 'predict': _predict},
      {'id': 'ui', 'ui': _ui, 'predict': _predict},
      {'id': 'text', 'kind': 'note', 'body': 'AnswerBody', 'why': 'AnswerReason', 'predict': _predict},
    ],
  })!;

  test('a full reveal count still respects media and body gates in both formats', () {
    final locked = visibleBoardForExport(board, 3, canRenderUi: _canRenderUi, unlockedPredictStepIds: const {});
    expect(locked.steps.first.tag, isNull);
    expect(locked.steps.first.say, isNull);
    expect(locked.steps.first.blockPhrases, isEmpty);
    expect(locked.steps.last.body, isEmpty);
    expect(locked.steps.map((s) => s.predict), everyElement(isNull));
    expect(locked.labCount, 0);
    for (final sheet in _sheets(locked)) {
      expect(sheet, contains('Public prompt'));
      expect(sheet, isNot(contains('Answer')));
      expect(sheet, isNot(contains('correctIndex')));
    }

    final partial = visibleBoardForExport(board, 3, canRenderUi: _canRenderUi, unlockedPredictStepIds: const {'media'});
    expect(partial.steps.first.predict!.correctIndex, 1);
    expect(partial.steps.first.say, 'AnswerSpeech');
    expect(partial.steps.first.tag, '(3)');
    expect(partial.steps.first.blockPhrases, {'formula': 'AnswerBeat'});
    expect(partial.steps.first, same(partial.columns.single.steps.first));
    for (final sheet in _sheets(partial)) {
      for (final text in ['AnswerFormula', 'AnswerWhy', 'AnswerLab', 'B. AnswerOption', 'AnswerExplanation']) {
        expect(sheet, contains(text));
      }
      expect(sheet, isNot(contains('AnswerUI')));
      expect(sheet, isNot(contains('AnswerBody')));
      expect(sheet, isNot(contains('AnswerReason')));
    }

    final unlocked = visibleBoardForExport(
      board,
      3,
      canRenderUi: _canRenderUi,
      unlockedPredictStepIds: const {'media', 'ui', 'text'},
    );
    for (final sheet in _sheets(unlocked)) {
      expect(sheet, contains('AnswerUI'));
      expect(sheet, contains('AnswerBody'));
      expect(sheet, contains('AnswerReason'));
    }
  });

  test('a mixed plot exposes only its prompt when the renderer confirms it', () {
    final doc = parseEduBoardMap({
      'steps': [
        {
          'id': 'mixed',
          'body': '看图回答',
          'predict': _predict,
          'ui': {
            'v': 2,
            'type': 'stack',
            'children': [
              {'type': 'plot', 'x': [-10, -1], 'fn': 'sqrt(x)'},
              {'type': 'plot', 'fn': 'x'},
            ],
          },
        },
      ],
    })!;
    final vision = visibleBoardForVision(doc, revealedCount: 1, canRenderUi: _canRenderUi);
    final sheet = visibleBoardForExport(doc, 1, canRenderUi: _canRenderUi, unlockedPredictStepIds: const {});
    for (final visible in [vision, sheet]) {
      expect(visible.steps.single.body, '看图回答');
      expect(visible.steps.single.uiJson, isNull);
    }
    expect(buildInkVisionPrompt(doc: vision, steps: doc.steps, strokeCount: 0), contains('看图回答'));
    for (final output in _sheets(sheet)) {
      expect(output, contains('看图回答'));
      expect(output, isNot(contains('AnswerOption')));
    }
    expect(visibleBoardForVision(doc, revealedCount: 1).steps.single.body, isEmpty);
    expect(visibleBoardForVision(doc, revealedCount: 1, canRenderUi: (_) => false).steps.single.body, isEmpty);
  });

  for (final ui in [
    {},
    {'title': 'SecretPanel'},
    {'type': 'text', 'title': 'SecretPanel'},
  ]) {
    test('unrenderable UI $ui cannot turn a gated answer into a public prompt', () {
      final doc = parseEduBoardMap({
        'steps': [
          {'id': 'one', 'body': 'SecretBody', 'predict': _predict, 'ui': ui},
        ],
      })!;
      final vision = visibleBoardForVision(doc, revealedCount: 1, canRenderUi: _canRenderUi);
      final sheet = visibleBoardForExport(doc, 1, canRenderUi: _canRenderUi, unlockedPredictStepIds: const {});
      expect(visibleBoardForVision(doc, revealedCount: 1).steps.single.body, isEmpty);
      expect(buildInkVisionPrompt(doc: vision, steps: doc.steps, strokeCount: 0), isNot(contains('SecretBody')));
      for (final output in _sheets(sheet)) {
        expect(output, isNot(contains('Secret')));
      }
    });
  }

  for (final entry in _labs.entries) {
    test('${entry.key} gates only the lab, and an outer challenge takes precedence', () {
      final doc = parseEduBoardMap({
        'steps': [
          {..._media, 'lab': entry.value},
        ],
      })!;
      final locked = visibleBoardForExport(doc, 1, unlockedPredictStepIds: const {});
      expect(visibleBoardForVision(doc, revealedCount: 1).steps.single.lab, isNull);
      for (final sheet in _sheets(locked)) {
        expect(sheet, contains('Public prompt'));
        expect(sheet, contains('AnswerFormula'));
        expect(sheet, contains('AnswerWhy'));
        expect(sheet, isNot(contains('SecretLab')));
        expect(sheet, isNot(contains('AnswerExplanation')));
      }
      final unlocked = visibleBoardForExport(doc, 1, unlockedPredictStepIds: const {'media'});
      for (final sheet in _sheets(unlocked)) {
        expect(sheet, contains('SecretLab'));
        expect(sheet, contains('AnswerExplanation'));
      }
      final outer = parseEduBoardMap({
        'steps': [
          {
            ..._media,
            'lab': entry.value,
            'predict': {..._predict, 'revealExplanation': 'OuterOnly'},
          },
        ],
      })!;
      for (final sheet in _sheets(visibleBoardForExport(outer, 1, unlockedPredictStepIds: const {}))) {
        expect(sheet, isNot(contains('AnswerFormula')));
        expect(sheet, isNot(contains('SecretLab')));
      }
      for (final sheet in _sheets(visibleBoardForExport(outer, 1, unlockedPredictStepIds: const {'media'}))) {
        expect(sheet, contains('SecretLab'));
        expect(sheet, contains('OuterOnly'));
        expect(sheet, isNot(contains('AnswerExplanation')));
      }
      for (final sheet in _sheets(visibleBoardForExport(doc, 1))) {
        expect(sheet, contains('SecretLab'));
        expect(sheet, isNot(contains('AnswerExplanation')));
      }
    });
  }

  test('a zero-progress gap preserves the next visible step number, cue and attached ink', () {
    final doc = parseEduBoard('''
      {"steps":[
        {"id":"first","body":"Hidden"},
        {"id":"second","title":"Proof","body":"Visible","cues":[
          {"kind":"circle","note":"Keep this"},
          {"kind":"circle","stepId":"s2","note":"Visible alias","atPhrase":"here"},
          {"kind":"circle","stepId":"s1","note":"Hidden alias"},
          {"kind":"link","toStepId":"s2","note":"Hidden nonexistent destination"},
          {"kind":"link","toStepId":"first","note":"Hidden link"}]}
      ]}
    ''')!;
    final visible = visibleBoardForExport(doc, 2, stepWriteProgress: const {'first': 0});
    final ink = EduInkController()
      ..placeCards(const {'second': Rect.fromLTWH(10, 120, 380, 180)})
      ..begin(const Offset(60, 150), EduBoardTool.bluePen, 1)
      ..move(const Offset(110, 180))
      ..end();
    expect(ink.strokes.single.cardId, 'second');
    for (final sheet in [
      exportBoardToMarkdown(visible, strokes: ink.strokes),
      exportBoardToHtml(visible, strokes: ink.strokes),
    ]) {
      expect(sheet, contains('第 2 步「Proof」'));
      expect(sheet, contains('Keep this'));
      expect(sheet, contains('Visible alias'));
      expect(sheet, isNot(contains('Hidden')));
      expect(sheet, isNot(contains('空白草稿区')));
    }
  });

  test('rebinding an ordinal alone survives the unchanged-step fast path', () {
    final doc = parseEduBoard('''
      {"steps":[{"id":"first","body":"Hidden"},
        {"id":"second","body":"Visible","cues":[
          {"kind":"circle","stepId":"s2","note":"Keep this","atPhrase":"here"}]}]}
    ''')!;
    final visible = visibleBoardForExport(doc, 2, stepWriteProgress: const {'first': 0});
    final step = visible.steps.single;
    expect(step.cues.single.stepId, 'second');
    expect(step.cuePhrases[step.cues.single.id], 'here');
    expect(doc.steps.last.cues.single.stepId, 's2');
    for (final sheet in _sheets(visible)) {
      expect(sheet, contains('Keep this'));
    }
  });

  test('control cues never become printed notes when a hidden exact ID aliases step one', () {
    final doc = parseEduBoard('''
      {"steps":[
        {"id":"start","body":"Visible","cues":[
          {"kind":"clear","stepId":"s1","note":"SecretClear","atPhrase":"SecretBeat"},
          {"kind":"clear","note":"LocalClear"},
          {"kind":"circle","note":"Keep this"}]},
        {"id":"s1","body":"SecretBody"}
      ]}
    ''')!;
    final visible = visibleBoardForExport(doc, 1, unlockedPredictStepIds: const {});
    for (final sheet in _sheets(visible)) {
      expect(sheet, contains('Keep this'));
      expect(sheet, isNot(contains('Secret')));
      expect(sheet, isNot(contains('LocalClear')));
    }
    expect(visible.steps.single.cues, hasLength(1));
    expect(visible.steps.single.cuePhrases, isEmpty);
  });

  test('archive callers keep completed predictions up to the saved reveal count', () {
    final archived = visibleBoardForExport(board, 2);
    expect(archived.steps.first, same(board.steps.first));
    for (final sheet in _sheets(archived)) {
      expect(sheet, contains('AnswerFormula'));
      expect(sheet, contains('AnswerUI'));
      expect(sheet, isNot(contains('AnswerBody')));
    }
  });

  test('writing only exposes started slices, even after a prediction is unlocked', () {
    final plain = parseEduBoardMap({
      'steps': [_media],
    })!;
    final early = visibleBoardForExport(plain, 1, stepWriteProgress: const {'media': 0.01});
    final writing = visibleBoardForExport(
      plain,
      1,
      stepWriteProgress: const {'media': 0.9},
      unlockedPredictStepIds: const {},
    );
    final vision = visibleBoardForVision(plain, revealedCount: 1, stepWriteProgress: const {'media': 0.9});
    expect(vision.steps.single.body, isEmpty);
    expect(vision.steps.single.why, isNull);
    final prompt = visibleBoardForExport(
      board,
      2,
      stepWriteProgress: const {'media': 0.35, 'ui': 0.998},
      canRenderUi: _canRenderUi,
      unlockedPredictStepIds: const {'media', 'ui'},
    );
    expect(prompt.steps.last.uiJson, isNull);
    expect(writing.steps.single.say, isNull);
    expect(writing.steps.single.blockPhrases, isEmpty);
    for (final sheet in _sheets(early)) {
      expect(sheet, contains('Question'));
      expect(sheet, isNot(contains('Answer')));
      expect(sheet, isNot(contains('Public prompt')));
    }
    for (final sheet in _sheets(writing)) {
      expect(sheet, contains('AnswerFormula'));
      expect(sheet, contains('Public prompt'));
      expect(sheet, contains('AnswerWhy'));
      expect(sheet, isNot(contains('AnswerLab')));
    }
    for (final sheet in _sheets(prompt)) {
      expect(sheet, contains('Public prompt'));
      expect(sheet, isNot(contains('Answer')));
    }
  });

  test('sheets wait for the end of each prose slice and keep gated feedback until completion', () {
    final plain = parseEduBoardMap({
      'steps': [_media],
    })!;
    EduBoardDoc at(double progress, {bool gated = false, bool unlocked = false}) => visibleBoardForExport(
      gated ? board : plain,
      1,
      stepWriteProgress: {'media': progress},
      unlockedPredictStepIds: unlocked ? const {'media'} : const {},
    );
    for (final sheet in _sheets(at(0.4))) {
      expect(sheet, isNot(contains('AnswerWhy')));
      expect(sheet, isNot(contains('Public prompt')));
    }
    for (final sheet in _sheets(at(0.6))) {
      expect(sheet, contains('AnswerWhy'));
      expect(sheet, isNot(contains('Public prompt')));
    }
    final trailingWhy = parseEduBoardMap({
      'steps': [
        {'id': 'media', 'body': 'Short', 'why': 'AnswerWhy', 'lab': _media['lab']},
      ],
    })!;
    for (final sheet in _sheets(
      visibleBoardForExport(trailingWhy, 1, stepWriteProgress: const {'media': 0.6}, unlockedPredictStepIds: const {}),
    )) {
      expect(sheet, contains('Short'));
      expect(sheet, isNot(contains('AnswerWhy')));
    }
    for (final sheet in _sheets(at(0.9, gated: true))) {
      expect(sheet, contains('Public prompt'));
      expect(sheet, isNot(contains('Answer')));
    }
    for (final sheet in _sheets(at(0.9, gated: true, unlocked: true))) {
      expect(sheet, contains('AnswerWhy'));
      expect(sheet, isNot(contains('AnswerExplanation')));
      expect(sheet, isNot(contains('AnswerLab')));
    }
  });

  test('a lab-local explanation retains public writing and gates each visual by its own frame', () {
    final doc = parseEduBoardMap({
      'steps': [
        {..._media, 'lab': _labs['concept_map'], 'ui': _ui},
      ],
    })!;
    const live = EduBoardLiveReveal(
      stepId: 'media',
      writeProgress: 0,
      explainingPrediction: true,
      visualProgress: {EduBoardVisualTarget.lab: 0.5, EduBoardVisualTarget.embeddedUi: 1},
    );
    const unlocked = {'media'};
    for (final visible in [
      visibleBoardForVision(
        doc,
        revealedCount: 1,
        liveReveal: live,
        unlockedPredictStepIds: unlocked,
        canRenderUi: _canRenderUi,
      ),
      visibleBoardForExport(doc, 1, liveReveal: live, unlockedPredictStepIds: unlocked, canRenderUi: _canRenderUi),
    ]) {
      final step = visible.steps.single;
      expect(step.body, contains('Public prompt'));
      expect(step.formula, 'AnswerFormula');
      expect(step.why, 'AnswerWhy');
      expect(step.lab, isNull);
      expect(step.uiJson, contains('AnswerUI'));
      expect(step.say, isNull);
      for (final sheet in _sheets(visible)) {
        expect(sheet, contains('AnswerUI'));
        expect(sheet, isNot(contains('SecretLab')));
        expect(sheet, isNot(contains('AnswerExplanation')));
      }
    }
  });

  test('pruning hidden cue targets keeps valid links, cue timing, formula tags and beats', () {
    final doc = parseEduBoard('''
      {"columns":[
        {"id":"root","steps":[{"id":"start","formula":"x","tag":"(1)","blockPhrases":{"formula":"beat"},
          "cues":[{"kind":"circle","note":"Visible cue","atPhrase":"here"},
                  {"kind":"link","toStepId":"held","note":"Hidden link","atPhrase":"later"},
                  {"kind":"circle","stepId":"s1","note":"Hidden alias"}]}]},
        {"id":"branch","steps":[{"id":"shown","body":"Visible branch"}]},
        {"id":"waiting","title":"Hidden column","steps":[{"id":"held","body":"Hidden voice"}]},
        {"id":"future","steps":[{"id":"s1","body":"Hidden future"}]}
      ],"branchLinks":[{"from":"start","to":"branch"},{"from":"start","to":"waiting"},{"from":"held","to":"root"}]}
    ''')!;
    final visible = visibleBoardForExport(doc, 3, stepWriteProgress: const {'held': 0});
    expect(visible.steps.map((s) => s.id), ['start', 'shown']);
    expect(visible.branchLinks.single.toColumnId, 'branch');
    final step = visible.steps.first;
    expect(visible.columns.first.steps.single, same(step));
    expect(step.cuePhrases, {step.cues.single.id: 'here'});
    expect(step.tag, '(1)');
    expect(step.blockPhrases, {'formula': 'beat'});
    for (final sheet in _sheets(visible)) {
      expect(sheet, contains('Visible cue'));
      expect(sheet, contains('Visible branch'));
      expect(sheet, isNot(contains('Hidden')));
    }
  });

  Future<void> openBoard(
    WidgetTester tester, {
    bool lecture = false,
    EduBoardWritePace pace = EduBoardWritePace.normal,
    List<Map<String, Object>>? steps,
    EduBoardArchive? archive,
    ValueChanged<String>? onQuote,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final doc = parseEduBoardMap({
      'id': 'test-board',
      'title': 'Board',
      'reveal': 'all',
      'steps':
          steps ??
          [
            {'id': 'one', 'body': 'AnswerBody', if (!lecture) 'predict': _predict},
          ],
    })!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eduBoardWritePaceProvider.overrideWith(() => _Pace(pace)),
          readAloudProvider.overrideWith(_LoadingSpeech.new),
        ],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: EduBoardPage(
            doc: doc,
            autoStartLecture: lecture,
            embedded: onQuote != null,
            onQuote: onQuote,
            archive: archive ?? EduBoardArchive(rootDir: () async => throw StateError('Use preferences')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    if (!lecture) await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Future<String> copy(WidgetTester tester, {bool html = false, bool playing = false}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    try {
      for (final key in ['edu-board-export', html ? 'edu-export-copy-html' : 'edu-export-copy-md']) {
        if (playing) {
          // Settle the sheet animation without advancing the whole lecture.
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        } else {
          await tap(tester, key);
        }
      }
      return copied!;
    } finally {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    }
  }

  for (final lab in [true, false]) {
    testWidgets('instant writing waits for the independent ${lab ? "lab" : "UI"} frame before export', (tester) async {
      await openBoard(
        tester,
        lecture: true,
        pace: EduBoardWritePace.upstream,
        steps: [
          {
            'id': 'one',
            'title': 'Visible title',
            'body': 'Visible prose',
            if (lab) 'lab': {'type': 'tangent', 'at': 1} else 'ui': _ui,
          },
        ],
      );
      await tester.pump(const Duration(milliseconds: 1600));
      final card = tester.widget<EduBoardCard>(find.byType(EduBoardCard));
      expect(card.readingPhase, ReadAloudPhase.loading);
      expect(card.writeProgress, 1);
      double stage() => tester.widget<EduBoardVisualStage>(find.byType(EduBoardVisualStage)).progress;
      expect(stage(), 0);
      final secret = lab ? '切线斜率' : 'AnswerUI';
      final before = await copy(tester, html: !lab, playing: true);
      expect(before, contains('Visible prose'));
      expect(before, isNot(contains(secret)));
      await tester.pump(const Duration(seconds: 3));
      expect(stage(), 1);
      expect(await copy(tester, html: !lab, playing: true), contains(secret));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final media in [false, true]) {
    testWidgets('asking about a visible prediction during explanation loading, media=$media', (tester) async {
      final quotes = <String>[];
      await openBoard(
        tester,
        lecture: true,
        onQuote: quotes.add,
        steps: [
          {
            'id': 'one',
            'title': 'Question',
            'body': media ? 'Public prompt' : 'AnswerBody',
            if (media) 'formula': 'AnswerFormula',
            'predict': _predict,
            'cues': [
              {'kind': 'circle', 'note': 'AnswerCue'},
            ],
          },
        ],
      );
      await tester.pump(const Duration(milliseconds: 400));
      final prompt = await copy(tester, playing: true);
      await tester.tap(find.byKey(const ValueKey('predict-option-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final card = tester.widget<EduBoardCard>(find.byType(EduBoardCard));
      expect(card.explainingPrediction, isTrue);
      expect(card.readingPhase, ReadAloudPhase.loading);
      expect(card.writeProgress, 0);
      expect(find.text('Which option?'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('edu-card-ask-one')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('edu-board-followup-submit')), findsOneWidget);
      await tap(tester, 'edu-board-followup-submit');
      for (final output in [prompt, quotes.single, await copy(tester)]) {
        expect(output, contains('Which option?'));
        if (media) expect(output, contains('Public prompt'));
        expect(output, isNot(contains('Answer')));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final valid in [false, true]) {
    testWidgets('live UI (valid=$valid) gates the same content in quotes and both sheets', (tester) async {
      final quotes = <String>[];
      await openBoard(
        tester,
        onQuote: quotes.add,
        steps: [
          {
            'id': 'one',
            'body': 'AnswerBody',
            'predict': _predict,
            'ui': valid ? _ui : {'title': 'AnswerUI'},
          },
        ],
      );
      Future<void> check(bool unlocked) async {
        final body = valid || unlocked ? contains('AnswerBody') : isNot(contains('AnswerBody'));
        await tap(tester, 'edu-card-ask-one');
        await tap(tester, 'edu-board-followup-submit');
        expect(quotes.last, body);
        for (final html in [false, true]) {
          final sheet = await copy(tester, html: html);
          expect(sheet, body);
          expect(sheet, valid && unlocked ? contains('AnswerUI') : isNot(contains('AnswerUI')));
          expect(sheet, unlocked ? contains('AnswerExplanation') : isNot(contains('AnswerExplanation')));
        }
      }

      await check(false);
      await tap(tester, 'predict-option-1');
      await check(true);
      await tap(tester, 'predict-reset');
      await check(false);
    });
  }

  for (final entry in _labs.entries) {
    testWidgets('live ${entry.key} reports pick, skip and re-guess', (tester) async {
      await openBoard(
        tester,
        steps: [
          {'id': 'one', 'body': 'Public prompt', 'formula': 'x+1', 'lab': entry.value},
        ],
      );
      for (final action in ['predict-option-1', 'predict-skip']) {
        final locked = await copy(tester);
        expect(locked, contains('Public prompt'));
        expect(locked, contains('x+1'));
        expect(locked, isNot(contains('SecretLab')));
        await tap(tester, action);
        expect(await copy(tester, html: true), contains('SecretLab'));
        await tap(tester, 'predict-reset');
      }
      expect(await copy(tester, html: true), isNot(contains('SecretLab')));
    });
  }

  testWidgets('a culled card restores its pick, but a same-ID revision revokes it', (tester) async {
    final archive = EduBoardArchive(rootDir: () async => throw StateError('Use preferences'));
    Future<void> show(String body) => openBoard(
      tester,
      archive: archive,
      steps: [
        {'id': 'start', 'body': 'First'},
        {'id': 'one', 'body': body, 'predict': _predict},
      ],
    );
    await show('OriginalBody');
    await tap(tester, 'predict-option-1');
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    final camera = canvas.cameraListenable!.value;
    canvas.onCameraChanged(camera.translateBy(const Offset(0, -5000)));
    await tester.pump();
    expect(find.byKey(const ValueKey('board-card-one')), findsNothing);
    expect(await copy(tester), contains('OriginalBody'));
    canvas.onCameraChanged(camera);
    await tester.pumpAndSettle();
    expect(find.textContaining('直觉命中'), findsOneWidget);
    final picked = tester.widget<EduBoardCard>(find.byType(EduBoardCard).last).onPredictUnlockedChanged!;
    await tap(tester, 'predict-reset');
    picked(true);
    expect(await copy(tester), isNot(contains('OriginalBody')));
    await tap(tester, 'predict-skip');
    final stale = tester.widget<EduBoardCard>(find.byType(EduBoardCard).last).onPredictUnlockedChanged!;
    await show('RevisedBody');
    stale(true);
    expect(find.byKey(const ValueKey('predict-masked-placeholder')), findsOneWidget);
    expect(await copy(tester), isNot(contains('RevisedBody')));
    await tap(tester, 'predict-skip');
    expect(await copy(tester), contains('RevisedBody'));
  });

  testWidgets('hiding ink removes both anchored and free strokes without erasing them', (tester) async {
    await openBoard(tester);
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    canvas.ink
      ..begin(canvas.layout.steps['one']!.rect.center, EduBoardTool.redPen, 1)
      ..end()
      ..begin(const Offset(5, 5), EduBoardTool.bluePen, 1)
      ..end();
    canvas.onInkChanged();
    await tester.pump();
    await tap(tester, 'tool-lasso');
    await tap(tester, 'tool-toggle-ink');
    for (final html in [false, true]) {
      final hidden = await copy(tester, html: html);
      expect(hidden, isNot(contains('笔手写批注')));
      expect(hidden, isNot(contains('<svg')));
    }
    await tap(tester, 'tool-toggle-ink');
    expect(await copy(tester), contains('2 笔手写批注'));
    expect(await copy(tester, html: true), contains('<svg'));
  });

  testWidgets('a voice-held card and its anchored ink stay out of the sheet while free ink remains', (tester) async {
    await openBoard(tester, lecture: true);
    final card = tester.widget<EduBoardCard>(find.byType(EduBoardCard));
    expect(card.readingPhase, ReadAloudPhase.loading);
    expect(card.writeProgress, 0);
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    final ink = canvas.ink
      ..begin(canvas.layout.steps['one']!.rect.center, EduBoardTool.redPen, 1)
      ..end()
      ..begin(const Offset(5, 5), EduBoardTool.bluePen, 1)
      ..end();
    expect(ink.strokes.map((s) => s.cardId), ['one', null]);
    await tester.tap(find.byKey(const ValueKey('edu-board-export')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Board · 0 步 · 1 笔手写批注'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
