import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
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

List<String> _sheets(EduBoardDoc doc) => [exportBoardToMarkdown(doc), exportBoardToHtml(doc)];

class _Pace extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;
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
      {
        'id': 'ui',
        'ui': {'title': 'AnswerUI'},
        'predict': _predict,
      },
      {'id': 'text', 'kind': 'note', 'body': 'AnswerBody', 'why': 'AnswerReason', 'predict': _predict},
    ],
  })!;

  test('a full reveal count still respects media and body gates in both formats', () {
    final locked = visibleBoardForExport(board, 3, unlockedPredictStepIds: const {});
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

    final partial = visibleBoardForExport(board, 3, unlockedPredictStepIds: const {'media'});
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

    final unlocked = visibleBoardForExport(board, 3, unlockedPredictStepIds: const {'media', 'ui', 'text'});
    for (final sheet in _sheets(unlocked)) {
      expect(sheet, contains('AnswerUI'));
      expect(sheet, contains('AnswerBody'));
      expect(sheet, contains('AnswerReason'));
    }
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
    final writing = visibleBoardForExport(plain, 1, stepWriteProgress: const {'media': 0.998});
    final prompt = visibleBoardForExport(
      board,
      2,
      stepWriteProgress: const {'media': 0.35, 'ui': 0.998},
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
      expect(sheet, isNot(contains('Public prompt')));
      expect(sheet, isNot(contains('AnswerWhy')));
      expect(sheet, isNot(contains('AnswerLab')));
    }
    for (final sheet in _sheets(prompt)) {
      expect(sheet, contains('Public prompt'));
      expect(sheet, isNot(contains('Answer')));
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

  Future<void> openBoard(WidgetTester tester, {bool lecture = false}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final doc = parseEduBoardMap({
      'title': 'Board',
      'steps': [
        {'id': 'one', 'body': 'AnswerBody', if (!lecture) 'predict': _predict},
      ],
    })!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eduBoardWritePaceProvider.overrideWith(_Pace.new),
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
            archive: EduBoardArchive(rootDir: () async => throw StateError('Use preferences')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('copying from the live export sheet follows unlock and re-guess', (tester) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await openBoard(tester);
    await tester.pumpAndSettle();

    Future<void> copy() async {
      await tester.tap(find.byKey(const ValueKey('edu-board-export')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-export-copy-md')));
      await tester.pumpAndSettle();
    }

    await copy();
    await tester.tap(find.byKey(const ValueKey('predict-option-1')));
    await tester.pumpAndSettle();
    await copy();
    await tester.tap(find.byKey(const ValueKey('predict-reset')));
    await tester.pumpAndSettle();
    await copy();
    expect(copied, [isNot(contains('Answer')), contains('AnswerBody'), isNot(contains('Answer'))]);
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
