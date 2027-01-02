import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = '''
{"id":"board","title":"Test","columns":[
  {"title":"Start","steps":[
    {"id":"q","kind":"problem","body":"Question"},
    {"id":"h","kind":"hint","body":"Hidden hint"},
    {"id":"a","kind":"result","body":"Hidden result","why":"Hidden explanation"}
  ]},
  {"title":"Hidden chapter","steps":[{"id":"end","kind":"concept","body":"Last card"}]}
]}
''';

const _protected = '''
{"id":"protected","title":"Test","steps":[
  {"id":"a","kind":"result","title":"Hidden title","body":"Hidden answer","formula":"Hidden formula"}
]}
''';

class _Study extends EduBoardStudy {
  _Study({ProviderContainer? owner, String? sessionId}) : super(owner ?? ProviderContainer(), sessionId);

  final requests = <String>[];
  final writes = <Completer<bool>>[];
  final credited = <String>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

class _Speech extends ReadAloudController {
  final spoken = <String>[];

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    spoken.add(markdown);
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.playing);
  }
}

Widget _wrap(Widget home, {_Speech? speech}) => ProviderScope(
  overrides: [if (speech != null) readAloudProvider.overrideWith(() => speech)],
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: home,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Study study;
  final doc = parseEduBoard(_source)!;
  final archive = EduBoardArchive(rootDir: () async => throw StateError('Use the preferences fallback'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    study = _Study();
    addTearDown(study.container.dispose);
  });

  Future<void> open(
    WidgetTester tester,
    EduBoardDoc board, {
    List<EduBoardCue> cues = const [],
    bool streaming = false,
    ValueChanged<String>? onQuote,
    _Speech? speech,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: board,
          study: study,
          onQuote: onQuote,
          embedded: onQuote != null,
          archive: archive,
          isStreaming: streaming,
          initialCues: cues,
          onAssistReveal: (step) => study.credited.add(step.id),
        ),
        speech: speech,
      ),
    );
    await tester.pumpAndSettle();
  }

  EduBoardCanvas canvas(WidgetTester tester) => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));

  Widget lecturePage(EduBoardDoc board, {bool streaming = false}) => _wrap(
    EduBoardPage(
      doc: board,
      isStreaming: streaming,
      study: study,
      archive: archive,
      autoStartLecture: true,
      onAssistReveal: (step) => study.credited.add(step.id),
    ),
  );

  Future<void> startLectureUntilRequest(WidgetTester tester, EduBoardDoc board, {bool streaming = false}) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(lecturePage(board, streaming: streaming));
    for (var i = 0; i < 100 && study.requests.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final ink in [false, true]) {
    testWidgets('rapid next taps stop at a prediction awaiting hint approval (ink: $ink)', (tester) async {
      final board = parseEduBoard('''
        {"id":"prediction","steps":[
          {"id":"q","kind":"problem","body":"Question","say":"Start"},
          {"id":"h","kind":"hint","body":"Hidden hint","say":"Explanation",
           "predict":{"question":"Guess","options":["A","B"]}},
          {"id":"end","kind":"concept","body":"Last card","say":"End"}
        ]}
      ''')!;
      final speech = _Speech();
      await open(tester, board, speech: speech);
      await tester.tap(ink ? find.text('朗读') : find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      if (ink) {
        await tester.tap(find.byKey(const ValueKey('tool-blue')));
        await tester.pumpAndSettle();
      }
      final next = find.byKey(const ValueKey('edu-board-next'));
      await tester.tap(next);
      await tester.tap(next);
      await tester.pump();
      expect(study.requests, ['h']);
      expect(canvas(tester).layout.steps.keys, ['q']);
      expect(speech.spoken, ['Start']);

      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(speech.spoken, ['Start', 'Guess']);
      expect(canvas(tester).activeStepId, 'h');
      expect(canvas(tester).layout.steps.keys, ['q', 'h']);
      expect(study.credited, ['h']);
      await tester.tap(next);
      await tester.pump();
      expect(canvas(tester).activeStepId, 'h');
      expect(speech.spoken, ['Start', 'Guess']);

      if (ink) {
        await tester.tap(find.byKey(const ValueKey('tool-finish-ink')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('predict-skip')));
      await tester.pump();
      await tester.tap(next);
      await tester.pump();
      expect(canvas(tester).activeStepId, 'end');
      expect(speech.spoken.last, 'End');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  final prediction = parseEduBoard('''
    {"id":"reset","steps":[
      {"id":"p","kind":"problem","body":"Answer","say":"Explanation",
       "predict":{"question":"Guess","options":["A","B"]}},
      {"id":"h","kind":"hint","body":"Hidden hint","say":"Hint"},
      {"id":"end","kind":"concept","body":"Last card","say":"End"}
    ]}
  ''')!;

  final skipPrediction = find.byKey(const ValueKey('predict-skip'));
  final resetPrediction = find.byKey(const ValueKey('predict-reset'));
  final nextStep = find.byKey(const ValueKey('edu-board-next'));

  Future<void> openUnlockedPrediction(WidgetTester tester, {_Speech? speech}) async {
    await open(tester, prediction, speech: speech);
    await tester.tap(skipPrediction);
    await tester.pump();
  }

  for (final recommit in [false, true]) {
    testWidgets('prediction reset cancels a pending next (recommit before approval: $recommit)', (tester) async {
      final speech = _Speech();
      await openUnlockedPrediction(tester, speech: speech);
      await tester.tap(recommit ? find.text('朗读') : find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      await tester.tap(nextStep);
      await tester.pump();
      expect(study.requests, ['h']);
      expect(speech.spoken, ['Explanation']);

      await tester.tap(resetPrediction);
      if (!recommit) {
        // The toolbar can still have its old callback until the next frame.
        await tester.tap(nextStep);
        await tester.tap(nextStep);
      }
      await tester.pump();
      expect(canvas(tester).unlockedPredictStepIds, isEmpty);
      if (recommit) {
        await tester.tap(skipPrediction);
        await tester.pump();
      }
      study.writes.single.complete(true);
      await tester.pump();
      await tester.pump();
      expect(canvas(tester).layout.steps.keys, ['p']);
      expect(canvas(tester).activeStepId, 'p');
      expect(study.credited, isEmpty);
      expect(await EduBoardStore.loadRevealedCount(prediction.id), isNull);
      expect(speech.spoken, ['Explanation']);

      if (!recommit) {
        await tester.tap(skipPrediction);
        await tester.pump();
      }
      await tester.tap(nextStep);
      await tester.pump();
      expect(canvas(tester).activeStepId, 'h');
      expect(study.requests, ['h']);
      expect(study.credited, ['h']);
      expect(speech.spoken, ['Explanation']);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('fresh rapid taps after a prediction reset share approval and read only the new target', (tester) async {
    final speech = _Speech();
    await openUnlockedPrediction(tester, speech: speech);
    await tester.tap(nextStep);
    await tester.pump();
    expect(study.requests, ['h']);
    await tester.tap(resetPrediction);
    await tester.pump();
    await tester.tap(skipPrediction);
    await tester.pump();
    await tester.tap(find.text('朗读'));
    await tester.pump();
    await tester.tap(nextStep);
    await tester.tap(nextStep);
    study.writes.single.complete(true);
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 'end');
    expect(speech.spoken, ['Explanation', 'End']);
    expect(study.requests, ['h']);
    expect(study.credited, ['h']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('prediction reset cancels an automatic advance awaiting approval', (tester) async {
    await openUnlockedPrediction(tester);
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    for (var i = 0; i < 100 && study.requests.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(study.requests, ['h']);
    await tester.tap(resetPrediction);
    await tester.pump();
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['p']);
    expect(canvas(tester).activeStepId, 'p');
    expect(study.credited, isEmpty);
    expect(find.text('开始讲解'), findsOneWidget);
  });

  testWidgets('pausing a lecture cancels a pending link to a later result', (tester) async {
    final board = parseEduBoard(
      '{"id":"linked","steps":[{"id":"q","kind":"problem","body":"Question",'
      '"cues":[{"kind":"link","stepId":"q","toStepId":"a"}]},'
      '{"id":"middle","kind":"concept","body":"Intermediate step"},'
      '{"id":"a","kind":"result","body":"Result"}]}',
    )!;
    await startLectureUntilRequest(tester, board);
    expect(study.requests, ['a']);
    expect(canvas(tester).activeStepId, 'q');
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    expect(find.text('继续讲解'), findsOneWidget);
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(canvas(tester).teacherCuesGetter!(), isEmpty);
  });

  testWidgets('resuming a paused ledger advance goes directly to the approved hint', (tester) async {
    await startLectureUntilRequest(tester, doc);
    expect(study.requests, ['h']);
    final autoplay = find.byKey(const ValueKey('edu-board-autoplay'));
    await tester.tap(autoplay);
    await tester.pump();
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    await tester.tap(autoplay);
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 'h');
    expect(canvas(tester).layout.steps.keys, ['q', 'h']);
    expect(study.requests, ['h']);
    expect(study.credited, ['h']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('nested interrupt resume during a pending ledger advance keeps active step on the revealed card', (
    tester,
  ) async {
    await startLectureUntilRequest(tester, doc);
    expect(study.requests, ['h']);
    expect(canvas(tester).activeStepId, 'q');
    expect(canvas(tester).layout.steps.keys, ['q']);

    // Interrupt once via canvas movement to push an outer checkpoint while step 'h' is still unrevealed,
    // then push a nested interrupt checkpoint on top of it.
    canvas(tester).onUserMoved();
    await tester.pump();
    final resume = find.byKey(const ValueKey('edu-board-resume-checkpoint'));
    expect(resume, findsOneWidget);

    debugPushNestedLectureInterrupt(tester.state<State<EduBoardPage>>(find.byType(EduBoardPage)));
    await tester.pump();
    expect(find.textContaining('(2)'), findsOneWidget);

    // Popping the inner checkpoint must NOT execute the ungated resume effect targeting hidden 'h'.
    await tester.tap(resume);
    await tester.pump();
    expect(canvas(tester).activeStepId, 'q');
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(resume, findsOneWidget);
    expect(find.textContaining('(2)'), findsNothing);

    // Even if the ledger write resolves while the outer checkpoint is still paused, 'h' stays hidden.
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 'q');
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);

    // Popping the final checkpoint retries the gated advance through the shared write cleanly.
    await tester.tap(resume);
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 'h');
    expect(canvas(tester).layout.steps.keys, ['q', 'h']);
    expect(study.requests, ['h']);
    expect(study.credited, ['h']);
    expect(resume, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (approved, append) in [(false, false), (true, false), (true, true)]) {
    testWidgets(
      'autoplay waits beyond the voice timeout for a ledger decision (approved: $approved, append: $append)',
      (tester) async {
        await startLectureUntilRequest(tester, append ? visibleBoardForExport(doc, 2) : doc, streaming: append);
        expect(study.requests, ['h']);
        if (append) await tester.pumpWidget(lecturePage(doc, streaming: true));
        await tester.pump(const Duration(seconds: 6));
        expect(study.credited, isEmpty);
        expect(canvas(tester).activeStepId, 'q');
        expect(canvas(tester).layout.steps.containsKey('h'), isFalse);
        study.writes.single.complete(approved);
        await tester.pump();
        await tester.pump();
        expect(study.credited, approved ? ['h'] : isEmpty);
        expect(canvas(tester).activeStepId, approved ? 'h' : 'q');
        expect(canvas(tester).layout.steps.containsKey('h'), approved);
        expect(study.requests, ['h']);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('first result stays hidden on a failed write and can be retried', (tester) async {
    await open(tester, parseEduBoard(_protected)!);
    expect(find.byType(EduBoardCanvas), findsNothing);
    expect(study.requests, ['a']);
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(find.byType(EduBoardCanvas), findsNothing);
    expect(study.credited, isEmpty);
    await tester.tap(find.byKey(const ValueKey('edu-board-retry-reveal')));
    await tester.pumpAndSettle();
    expect(study.requests, ['a', 'a']);
    study.writes.last.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['a']);
    expect(study.credited, ['a']);
  });

  testWidgets('edu-board-reveal-all waits for every crossed hint and result and shares pending writes', (tester) async {
    await open(tester, doc);
    final button = find.byKey(const ValueKey('edu-board-reveal-all'));
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(study.requests, ['h']);
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(canvas(tester).activeStepId, 'q');
    study.writes.single.complete(true);
    await tester.pump();
    expect(study.requests, ['h', 'a']);
    expect(canvas(tester).layout.steps.keys, isNot(contains('a')));
    study.writes.last.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q', 'h', 'a', 'end']);
    expect(study.credited, ['h', 'a']);
  });

  testWidgets('a rejected jump cannot credit an invisible hint or write it twice on retry', (tester) async {
    await open(tester, doc);
    final reveal = find.byKey(const ValueKey('edu-board-reveal-all'));
    await tester.tap(reveal);
    await tester.pump();
    study.writes.single.complete(true);
    await tester.pump();
    expect(study.requests, ['h', 'a']);
    expect(study.credited, isEmpty);
    study.writes.last.complete(false);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(await EduBoardStore.loadRevealedCount(doc.id), isNull);
    await tester.tap(reveal);
    await tester.pump();
    expect(study.requests, ['h', 'a', 'a']);
    study.writes.last.complete(true);
    await tester.pumpAndSettle();
    expect(study.credited, ['h', 'a']);
    expect(canvas(tester).layout.steps.keys, ['q', 'h', 'a', 'end']);
  });

  testWidgets('clearing annotations cancels a due link still waiting on the ledger', (tester) async {
    await open(
      tester,
      doc,
      cues: const [
        EduBoardCue(id: 'mark', kind: EduCueKind.circle, stepId: 'q', until: EduCueLifetime.sticky),
        EduBoardCue(id: 'link', kind: EduCueKind.link, stepId: 'q', toStepId: 'h', note: 'Hidden hint'),
      ],
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(study.requests, ['h']);
    await tester.tap(find.byKey(const ValueKey('edu-board-clear-cues')));
    await tester.pump();
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).teacherCuesGetter!(), isEmpty);
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(await EduBoardStore.loadRevealedCount(doc.id), isNull);
  });

  testWidgets('restored progress cannot bypass the ledger', (tester) async {
    await EduBoardStore.saveRevealedCount(doc.id, 4);
    await open(tester, doc);
    expect(study.requests, ['h']);
    expect(canvas(tester).layout.steps.keys, ['q']);
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
  });

  testWidgets('a pending restore stops requesting future steps when a manual lecture takes over', (tester) async {
    await EduBoardStore.saveRevealedCount(doc.id, 4);
    await open(tester, doc);
    expect(study.requests, ['h']);
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
    await tester.pump();
    expect(find.text('第 1 步已暂停'), findsOneWidget);
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(study.requests, ['h']);
    expect(study.credited, isEmpty);
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(find.text('第 1 步已暂停'), findsOneWidget);
  });

  testWidgets('a teacher cue cannot focus a hidden later card after its write was rejected', (tester) async {
    await open(
      tester,
      doc,
      cues: const [EduBoardCue(id: 'jump', kind: EduCueKind.focus, stepId: 'end')],
    );
    expect(study.requests, ['h']);
    expect(canvas(tester).activeStepId, 'q');
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 'q');
    expect(canvas(tester).layout.steps.keys, ['q']);
  });

  for (final approved in [false, true]) {
    testWidgets('a link waits for its protected destination (approved: $approved)', (tester) async {
      final board = parseEduBoard(
        '{"id":"linked","steps":[{"id":"q","kind":"problem","body":"Question"},'
        '{"id":"a","kind":"result","body":"Result"}]}',
      )!;
      const link = EduBoardCue(id: 'link', kind: EduCueKind.link, stepId: 'q', toStepId: 'a', note: '答案是4');
      await open(tester, board, cues: const [link]);
      expect(study.requests, ['a']);
      expect(canvas(tester).teacherCuesGetter!(), isEmpty);
      study.writes.single.complete(approved);
      await tester.pumpAndSettle();
      expect(canvas(tester).layout.steps.keys, approved ? ['q', 'a'] : ['q']);
      final notes = canvas(tester).teacherCuesGetter!().map((state) => state.cue.note);
      expect(notes, approved ? ['答案是4'] : isEmpty);
    });
  }

  testWidgets('a non-revealing link and its standalone preview cannot disclose the destination', (tester) async {
    const source = '{"kind":"link","stepId":"q","toStepId":"a","note":"答案是4","reveal":false}';
    await tester.pumpWidget(_wrap(const Scaffold(body: EduBoardCueChip(source: source))));
    expect(find.textContaining('连线'), findsOneWidget);
    expect(find.textContaining('答案是4'), findsNothing);
    await open(tester, doc, cues: extractEduBoardCues('```dsh-board-cue\n$source\n```'));
    expect(study.requests, isEmpty);
    expect(canvas(tester).teacherCuesGetter!(), isEmpty);
  });

  testWidgets('a hidden exact ID never becomes an ordinal alias in either export format', (tester) async {
    final board = parseEduBoard(
      '{"id":"alias","steps":[{"id":"q","kind":"problem","body":"Question","cues":['
      '{"kind":"circle","stepId":"s1","note":"答案是4","atPhrase":"隐藏词"},'
      '{"kind":"link","stepId":"q","toStepId":"s1","note":"隐藏连线"},'
      '{"kind":"underline","stepId":"q","note":"已授权"}]},'
      '{"id":"s1","kind":"result","body":"Result"}]}',
    )!;
    await open(tester, board);
    expect(study.requests, ['s1']);
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    final visible = visibleBoardForExport(board, canvas(tester).layout.steps.length);
    expect(visible.steps.single.cuePhrases, isEmpty);
    expect(visible.columns.single.steps.single.cues.single.note, '已授权');
    for (final text in [exportBoardToMarkdown(visible), exportBoardToHtml(visible)]) {
      expect(text, contains('已授权'));
      expect(text, isNot(contains('答案是4')));
      expect(text, isNot(contains('隐藏连线')));
    }
    for (final text in [exportBoardToMarkdown(board), exportBoardToHtml(board)]) {
      expect(text, contains('答案是4'));
      expect(text, contains('隐藏连线'));
    }
  });

  testWidgets('a stale stream approval cannot reveal or credit steps on the next board', (tester) async {
    final streamAllDoc = doc.copyWith(revealStepByStep: false);
    await open(tester, visibleBoardForExport(streamAllDoc, 1), streaming: true);
    await open(tester, streamAllDoc, streaming: true);
    expect(study.requests, ['h']);
    expect(canvas(tester).layout.steps.keys, ['q']);
    await open(tester, doc.copyWith(id: 'elsewhere'));
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(study.requests, ['h']);
  });

  for (final approved in [false, true]) {
    testWidgets('a changed streaming hint needs its own approval (already approved: $approved)', (tester) async {
      final updated = parseEduBoard(_source.replaceFirst('Hidden hint', 'Different hint'))!;
      final next = find.byKey(const ValueKey('edu-board-next'));
      await open(tester, visibleBoardForExport(doc, 2), streaming: true);
      await tester.tap(next);
      await tester.pump();
      expect(study.requests, ['h']);
      if (approved) {
        study.writes.single.complete(true);
        await tester.pumpAndSettle();
        expect(canvas(tester).layout.steps.keys, ['q', 'h']);
      }

      await open(tester, visibleBoardForExport(updated, 2), streaming: true);
      expect(canvas(tester).layout.steps.keys, ['q']);
      await tester.tap(next);
      await tester.pump();
      expect(study.requests, ['h', 'h']);
      if (!approved) {
        study.writes.first.complete(true);
        await tester.pumpAndSettle();
      }
      expect(canvas(tester).layout.steps.keys, ['q']);
      expect(study.credited, approved ? ['h'] : isEmpty);
      study.writes.last.complete(true);
      await tester.pumpAndSettle();
      expect(canvas(tester).layout.steps.keys, ['q', 'h']);
      expect(study.credited, approved ? ['h', 'h'] : ['h']);
    });
  }

  for (final finalAlias in [false, true]) {
    testWidgets('appending a step preserves a pending manual hint once (final alias: $finalAlias)', (tester) async {
      final raw = _source.replaceFirst('"id":"board",', '');
      final draft = parseEduBoard(raw, fallbackId: 'row')!;
      final appended = finalAlias ? parseEduBoard(raw, fallbackId: 'row', legacyFallbackId: 'message')! : draft;
      await open(tester, visibleBoardForExport(draft, 2), streaming: true);
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      expect(study.requests, ['h']);
      await open(tester, visibleBoardForExport(appended, 3), streaming: !finalAlias);
      expect(canvas(tester).layout.steps.keys, ['q']);
      study.writes.single.complete(true);
      await tester.pumpAndSettle();
      expect(canvas(tester).layout.steps.keys, ['q', 'h']);
      expect(canvas(tester).activeStepId, 'h');
      expect(study.requests, ['h']);
      expect(study.credited, ['h']);
    });
  }

  testWidgets('ending a reveal-all stream during authorization follows the last appended card', (tester) async {
    final board = visibleBoardForExport(doc.copyWith(revealStepByStep: false), 2);
    await open(tester, visibleBoardForExport(board, 1), streaming: true);
    await open(tester, board, streaming: true);
    expect(study.requests, ['h']);
    await open(tester, board.copyWith());
    expect(canvas(tester).layout.steps.keys, ['q']);
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q', 'h']);
    expect(canvas(tester).activeStepId, 'h');
    expect(study.credited, ['h']);
  });

  testWidgets('a step-by-step streaming board never requests or exposes later steps during stream', (tester) async {
    await open(tester, visibleBoardForExport(doc, 1), streaming: true);
    await open(tester, doc, streaming: true);
    expect(study.requests, isEmpty);
    expect(canvas(tester).layout.steps.keys, ['q']);
    await open(tester, doc, streaming: false);
    expect(study.requests, isEmpty);
    expect(canvas(tester).layout.steps.keys, ['q']);
  });

  final sourceBoard = parseEduBoard(
    '{"id":"A","steps":[{"id":"q","kind":"problem","body":"Question",'
    '"sourceRef":{"file":"Exam","page":"1","maskedAnswer":"Answer A"}}]}',
  )!;

  Future<void> openSource(WidgetTester tester, {ValueChanged<String>? onQuote}) async {
    study = _Study(owner: study.container, sessionId: 'A');
    await open(tester, sourceBoard, onQuote: onQuote);
    await tester.tap(find.byKey(const ValueKey('edu-card-source-q')));
    await tester.pumpAndSettle();
  }

  final revealSource = find.text('看参考答案');
  final sendSource = find.text('白板讲解');

  testWidgets('a source quote cannot enter another session with the same document', (tester) async {
    final first = <String>[];
    final second = <String>[];
    await openSource(tester, onQuote: first.add);
    study = _Study(owner: study.container, sessionId: 'B');
    await open(tester, sourceBoard, onQuote: second.add);
    await tester.tap(sendSource);
    await tester.pumpAndSettle();
    expect(first, isEmpty);
    expect(second, isEmpty);
    expect(find.byType(EduBoardPage), findsOneWidget);
  });

  testWidgets('a selection change invalidates the open source even before the board is replaced', (tester) async {
    final quotes = <String>[];
    await openSource(tester, onQuote: quotes.add);
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
    container.read(currentSessionProvider.notifier).select('B');
    await tester.tap(sendSource);
    await tester.pumpAndSettle();
    expect(quotes, isEmpty);
  });

  testWidgets('a current source quote passes the page text once without the masked answer', (tester) async {
    final quotes = <String>[];
    await openSource(tester, onQuote: quotes.add);
    await tester.tap(sendSource);
    await tester.pumpAndSettle();
    expect(quotes.single, contains('Question'));
    expect(quotes.single, isNot(contains('Answer A')));
  });

  testWidgets('a source write finishing after the session changes cannot reveal or credit another board', (
    tester,
  ) async {
    await openSource(tester);
    final original = study;
    await tester.ensureVisible(revealSource);
    await tester.tap(revealSource);
    await tester.pump();
    study = _Study(owner: original.container, sessionId: 'B');
    await open(tester, sourceBoard);
    original.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Answer A'), findsNothing);
    expect(original.credited, isEmpty);
    expect(study.credited, isEmpty);
    expect(study.requests, isEmpty);
  });

  testWidgets('a previously logged source cannot reveal again after a round trip between sessions', (tester) async {
    await openSource(tester);
    final original = study;
    await tester.ensureVisible(revealSource);
    await tester.tap(revealSource);
    await tester.pump();
    original.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Answer A'), findsOneWidget);
    await tester.ensureVisible(find.text('重新遮挡'));
    await tester.tap(find.text('重新遮挡'));
    await tester.pumpAndSettle();
    expect(find.textContaining('受助'), findsNothing);
    for (final id in ['B', 'A']) {
      study = _Study(owner: original.container, sessionId: id);
      await open(tester, sourceBoard);
    }
    await tester.ensureVisible(revealSource);
    await tester.tap(revealSource);
    await tester.pumpAndSettle();
    expect(find.text('Answer A'), findsNothing);
    expect(original.credited, ['q']);
    expect(study.requests, isEmpty);
  });

  testWidgets('a source sheet left open across a board switch cannot charge the new board', (tester) async {
    await openSource(tester);
    await open(tester, doc);
    expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc, same(doc));
    await tester.ensureVisible(revealSource);
    await tester.tap(revealSource);
    await tester.pumpAndSettle();
    expect(study.requests, isEmpty);
    expect(study.credited, isEmpty);
    expect(find.text('记录没存上，答案先保持遮挡，请重试。'), findsOneWidget);
    expect(find.text('Answer A'), findsNothing);
  });

  testWidgets('the current source sheet reveals its answer only after the ledger write', (tester) async {
    await openSource(tester);
    await tester.ensureVisible(revealSource);
    expect(find.textContaining('受助').hitTestable(), findsOneWidget);
    expect(study.requests, isEmpty);
    await tester.tap(revealSource);
    await tester.pump();
    expect(study.requests, ['q']);
    expect(find.text('Answer A'), findsNothing);
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(study.credited, ['q']);
    expect(find.text('Answer A'), findsOneWidget);
  });

  testWidgets('chat preview suppresses the first protected title, formula and body', (tester) async {
    await tester.pumpWidget(_wrap(const Scaffold(body: EduBoardBlock(source: _protected))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hidden'), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-open')), findsOneWidget);
  });

  test('both study sheet formats contain only visible steps, columns and cue notes', () {
    final withCue = parseEduBoard(
      _source.replaceFirst(
        '"body":"Question"',
        '"body":"Question","cues":[{"kind":"circle","stepId":"a","note":"Hidden cue"}]',
      ),
    )!;
    final visible = visibleBoardForExport(withCue, 1);
    for (final text in [exportBoardToMarkdown(visible), exportBoardToHtml(visible)]) {
      expect(text, contains('Question'));
      expect(text, isNot(contains('Hidden')));
      expect(text, isNot(contains('Last card')));
    }
    expect(exportBoardToMarkdown(visibleBoardForExport(withCue, 4)), contains('Hidden cue'));
  });

  testWidgets('streaming pill hides pendingStepTitle when a study ledger is attached', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: doc,
          study: study,
          archive: archive,
          isStreaming: true,
          pendingStepTitle: '隐藏提示：换元法',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-board-streaming-pill')), findsOneWidget);
    expect(find.text('正在边写边讲…'), findsOneWidget);
    expect(find.textContaining('隐藏提示'), findsNothing);
  });

  testWidgets('non-study streaming pill bounds long pendingStepTitle with ellipsis on narrow viewports', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const longTitle = '这是一段很长的非学习模式步骤标题用于验证单行省略与最大宽度约束不会挤出芯片';
    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: doc,
          archive: archive,
          isStreaming: true,
          pendingStepTitle: longTitle,
          initialCues: const [EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 'q')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pillFinder = find.byKey(const ValueKey('edu-board-streaming-pill'));
    expect(pillFinder, findsOneWidget);
    expect(tester.getRect(pillFinder).width, lessThanOrEqualTo(320.0 - 24.0 + 0.01));
    final textWidget = tester.widget<Text>(
      find.descendant(of: pillFinder, matching: find.byType(Text)),
    );
    expect(textWidget.data, '正在边写边讲… $longTitle');
    expect(textWidget.maxLines, 1);
    expect(textWidget.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });
}
