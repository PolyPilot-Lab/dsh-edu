import 'dart:convert';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _secret = 'AnswerSentinel713';
const _question = '先猜走势';
const _gate = {
  'question': _question,
  'options': ['上升', '下降'],
  'revealExplanation': '解析$_secret',
};
const _prediction = {
  'id': 'p',
  'title': '观察图形',
  'predict': _gate,
  'body': '正文$_secret',
  'why': '理由$_secret',
  'say': '讲解$_secret',
  'sourceRef': {'file': 'notes', 'page': 'P1'},
  'cues': [
    {'kind': 'circle', 'note': '批注$_secret'},
  ],
};
const _next = {'id': 'next', 'title': '下一张卡片', 'body': '稍后可见', 'say': '下一段讲解'};

class _Instant extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => EduBoardWritePace.upstream;
}

class _Speech extends ReadAloudController {
  final ids = <String>[];
  final spoken = <String>[];
  final prefetches = <String, String>{};
  final cancelled = <String>[];
  final stopped = <String>[];

  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    ids.add(messageId);
    spoken.add(markdown);
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {
    prefetches[messageId] = markdown;
  }

  @override
  void cancelPrefetch(String messageId) => cancelled.add(messageId);

  @override
  void stop() {
    if (state.id case final id?) stopped.add(id);
    super.stop();
  }

  void play(String id) => state = ReadAloudState(id: id, phase: ReadAloudPhase.playing, boundariesComplete: true);
  void finish(String id) => state = ReadAloudState(completedId: id);
}

void main() {
  late _Speech speech;
  late EduBoardArchive archive;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    speech = _Speech();
    archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
  });

  Future<void> mount(WidgetTester tester, Widget child, {bool reduced = false}) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [readAloudProvider.overrideWith(() => speech), eduBoardWritePaceProvider.overrideWith(_Instant.new)],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced, size: const Size(1280, 900)),
            child: child,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  EduBoardPage page(List<Map<String, Object?>> steps, {
    bool autoStart = true,
    bool streaming = false,
    String? ledgerKey,
  }) => EduBoardPage(
    doc: parseEduBoardMap({'id': 'disclosure', 'title': '预测', 'reveal': 'all', 'ledgerKey': ?ledgerKey, 'steps': steps})!,
    archive: archive,
    embedded: true,
    isStreaming: streaming,
    autoStartLecture: autoStart,
    onFollowUp: (_) async => true,
  );

  EduBoardCanvas canvas(WidgetTester tester) => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
  final pick = find.byKey(const ValueKey('predict-option-0'));
  final skip = find.byKey(const ValueKey('predict-skip'));
  final reset = find.byKey(const ValueKey('predict-reset'));
  final leaked = find.textContaining(_secret, findRichText: true, skipOffstage: false);

  EduBoardCard card(WidgetTester tester, String id) =>
      tester.widgetList<EduBoardCard>(find.byType(EduBoardCard)).singleWhere((c) => c.step.id == id);

  testWidgets('a generated recap uses the solution only between unlocking and retrying', (tester) async {
    await mount(tester, page([_prediction], autoStart: false, ledgerKey: '数学/极限'));
    final gate = find.byKey(const ValueKey('edu-board-closed-book'));
    expect(skip, findsOneWidget);
    expect(gate, findsNothing);
    expect(card(tester, 'p').onOpenClosedBook, isNull);
    await tester.tap(skip);
    await tester.pump();
    expect(gate, findsOneWidget);
    final staleOpen = card(tester, 'p').onOpenClosedBook!;
    await tester.tap(gate);
    await tester.pumpAndSettle();
    final panel = find.byType(EduClosedBookGatePanel);
    final task = tester.widget<EduClosedBookGatePanel>(panel).task;
    expect(task.hint, contains(_secret));
    expect(task.referencePoints, contains(_secret));
    Navigator.of(tester.element(panel)).pop();
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pump();
    expect(gate, findsNothing);
    staleOpen();
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
  });

  for (final hint in [null, '变式题自己的提示']) {
    testWidgets('a separate variant never borrows a locked explanation (hint=$hint)', (tester) async {
      final step = {
        ..._prediction,
        'closedBook': {'variantKey': 'v', 'stem': '请独立推导', 'expectedAnswer': '2', 'hint': ?hint},
      };
      await mount(tester, page([step], autoStart: false, ledgerKey: '数学/极限'));
      final gate = find.byKey(const ValueKey('edu-board-closed-book'));
      final panel = find.byType(EduClosedBookGatePanel);
      Future<void> checkHint(String? expected) async {
        await tester.tap(gate);
        await tester.pumpAndSettle();
        expect(tester.widget<EduClosedBookGatePanel>(panel).task.hint, expected);
        Navigator.of(tester.element(panel)).pop();
        await tester.pumpAndSettle();
      }

      expect(card(tester, 'p').onOpenClosedBook, isNotNull);
      await checkHint(hint);
      await tester.tap(skip);
      await tester.pump();
      await checkHint(hint ?? _prediction['why'] as String);
      await tester.tap(reset);
      await tester.pump();
      await checkHint(hint);
    });
  }

  testWidgets('replacing the same step ID invalidates its previous closed-book callback', (tester) async {
    final source = ValueNotifier(page([_prediction], autoStart: false, ledgerKey: '数学/极限'));
    addTearDown(source.dispose);
    await mount(tester, ValueListenableBuilder(valueListenable: source, builder: (_, child, _) => child));
    await tester.tap(skip);
    await tester.pump();
    final oldOpen = card(tester, 'p').onOpenClosedBook!;
    source.value = page([
      {'id': 'p', 'body': '新的练习'},
    ], autoStart: false, ledgerKey: '数学/极限');
    await tester.pumpAndSettle();
    expect(card(tester, 'p').onOpenClosedBook, isNotNull);
    oldOpen();
    await tester.pumpAndSettle();
    expect(find.byType(EduClosedBookGatePanel), findsNothing);
  });

  for (final playing in [false, true]) {
    testWidgets('switch to silent prompt retires an answer while playing=$playing', (tester) async {
      await mount(tester, page([
        {'id': 'silent', 'title': '静默', 'body': '暂不揭示', 'predict': {..._gate, 'question': r'$$$$'}},
        _prediction,
        _next,
      ], autoStart: false));
      card(tester, 'p').onSelect();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(speech.spoken, [_question]);
      await tester.tap(skip.last);
      await tester.pump();
      final answer = speech.ids.last;
      expect(answer, contains(':explanation:'));
      if (playing) speech.play(answer);
      await tester.pump();
      final prefetch = speech.prefetches.keys.single;
      card(tester, 'silent').onReadStep();
      await tester.pump();
      await tester.tap(reset);
      await tester.pump();
      expect(speech.stopped, contains(answer));
      expect(speech.cancelled, contains(prefetch));
      speech.finish(answer);
      await tester.pump(const Duration(seconds: 10));
      expect(canvas(tester).unlockedPredictStepIds, isEmpty);
      expect(speech.spoken, [_question, '讲解$_secret']);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('toolbar restart at a silent first prompt stops the last standalone answer', (tester) async {
    await mount(tester, page([
      {'id': 'silent', 'title': '静默', 'body': '暂不揭示', 'predict': {..._gate, 'question': r'$$$$'}},
      _prediction,
    ], autoStart: false));
    card(tester, 'p').onReadStep();
    await tester.pump();
    await tester.tap(skip.last);
    await tester.pump();
    final answer = speech.ids.last;
    speech.play(answer);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    expect(canvas(tester).activeStepId, 'silent');
    expect(speech.stopped, contains(answer));
    expect(speech.spoken, [_question, '讲解$_secret']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selecting a silent prompt does not cancel another page’s audio', (tester) async {
    await mount(tester, page([
      {'id': 'silent', 'title': '静默', 'body': '暂不揭示', 'predict': {..._gate, 'question': r'$$$$'}},
    ], autoStart: false));
    speech.play('other-page');
    await tester.pump();
    card(tester, 'silent').onReadStep();
    await tester.pump();
    expect(speech.stopped, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final choose in [false, true]) {
    testWidgets('standalone read speaks explanation on commit, then full text on replay (choose=$choose)', (tester) async {
      final step = {..._prediction}..remove('say');
      await mount(tester, page([step], autoStart: false));
      card(tester, 'p').onReadStep();
      await tester.pump();
      expect(speech.spoken, [_question]);
      await tester.tap(choose ? pick : skip);
      await tester.pump();
      expect(speech.spoken.last, '解析$_secret');
      expect(speech.ids.last, contains(':explanation:'));
      speech.play(speech.ids.last);
      await tester.pump();
      expect(find.text('观察图形。正文$_secret。理由$_secret'), findsNothing);
      expect(find.text('解析$_secret'), findsWidgets);
      speech.finish(speech.ids.last);
      await tester.pump();
      card(tester, 'p').onReadStep();
      await tester.pump();
      expect(speech.spoken.last, contains('正文$_secret'));
      expect(speech.ids.last, contains(':full:'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final media in [false, true]) {
    testWidgets('chat preview cannot disclose protected ${media ? "formula" : "body"}', (tester) async {
      final source = jsonEncode({
        'title': '预测',
        'steps': [
          {..._prediction, if (media) 'formula': _secret},
        ],
      });
      await mount(tester, Scaffold(body: EduBoardBlock(source: source)));
      expect(find.textContaining(_question), findsOneWidget);
      expect(leaked, findsNothing);
    });
  }

  testWidgets('a locked text card protects why, wide caption and source fallback, even at instant pace', (
    tester,
  ) async {
    await mount(tester, page([_prediction, _next]), reduced: true);
    expect(find.text(_question), findsNWidgets(2));
    expect(leaked, findsNothing);
    expect(tester.widget<EduSourceBadgeChip>(find.byType(EduSourceBadgeChip)).snippet!.pageText, '观察图形');
    expect(speech.spoken, [_question]);
    expect(speech.prefetches, isEmpty);
    speech.play(speech.ids.single);
    await tester.pump();
    speech.finish(speech.ids.single);
    await tester.pump(const Duration(seconds: 60));
    expect(canvas(tester).activeStepId, 'p');
    expect(canvas(tester).layout.steps.keys, ['p']);
    expect(leaked, findsNothing);
    await tester.tap(skip);
    await tester.pump();
    expect(speech.spoken, [_question, '讲解$_secret']);
    expect(find.text('理由$_secret'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pick during loading retires the prompt and reset revokes the answer and its prefetch', (tester) async {
    await mount(tester, page([_prediction, _next]));
    final prompt = speech.ids.single;
    expect(speech.spoken, [_question]);
    await tester.tap(pick);
    await tester.pump();
    final answer = speech.ids.last;
    expect(answer, isNot(prompt));
    expect(speech.stopped, [prompt]);
    expect(speech.spoken, [_question, '讲解$_secret']);
    speech.finish(prompt);
    speech.play(answer);
    await tester.pump(const Duration(seconds: 60));
    expect(canvas(tester).activeStepId, 'p');
    expect(speech.prefetches.values, ['下一段讲解']);
    expect(speech.spoken, hasLength(2));
    await tester.tap(reset);
    await tester.pump();
    expect(speech.stopped, [prompt, answer]);
    expect(speech.cancelled, contains(speech.prefetches.keys.single));
    speech.play(answer);
    speech.finish(answer);
    await tester.pump(const Duration(seconds: 60));
    expect(leaked, findsNothing);
    expect(canvas(tester).activeStepId, 'p');
    expect(canvas(tester).unlockedPredictStepIds, isEmpty);
    await tester.tap(skip);
    await tester.pump();
    expect(speech.ids.last, isNot(answer));
    expect(speech.spoken, [_question, '讲解$_secret', '讲解$_secret']);
    speech.play(speech.ids.last);
    await tester.pump();
    speech.finish(speech.ids.last);
    await tester.pump(const Duration(seconds: 2));
    expect(canvas(tester).activeStepId, 'next');
    expect(speech.spoken.last, '下一段讲解');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a same-ID revision rejects the old gate callback and answer attempt', (tester) async {
    final source = ValueNotifier(page([_prediction]));
    addTearDown(source.dispose);
    await mount(tester, ValueListenableBuilder(valueListenable: source, builder: (_, child, _) => child));
    await tester.tap(skip);
    await tester.pump();
    final answer = speech.ids.last;
    final oldCard = tester.widget<EduBoardCard>(find.byType(EduBoardCard));
    source.value = page([
      {..._prediction, 'say': '新版讲解$_secret'},
    ]);
    await tester.pump();
    await tester.pump();
    expect(speech.stopped, contains(answer));
    oldCard.onPredictUnlockedChanged!(true);
    speech.play(answer);
    speech.finish(answer);
    await tester.pump(const Duration(seconds: 60));
    expect(canvas(tester).unlockedPredictStepIds, isEmpty);
    expect(leaked, findsNothing);
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    expect(speech.spoken.last, _question);
    expect(speech.ids.first, isNot(speech.ids.last));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a silent standalone gate on a closed-book step waits without a TTS request', (tester) async {
    await mount(
      tester,
      page([
        {
          'id': 'p',
          'title': '自测',
          'predict': {..._gate, 'question': r'$$$$'},
          'closedBook': {'stem': '变式练习', 'expectedAnswer': '2'},
          'say': _secret,
        },
      ]),
    );
    await tester.pump(const Duration(seconds: 60));
    expect(leaked, findsNothing);
    expect(speech.spoken, isEmpty);
    expect(skip, findsOneWidget);
    await tester.tap(skip);
    await tester.pump();
    expect(speech.spoken, [_secret]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a lab-only prediction keeps public prose while prefetch and playback use just its prompt', (
    tester,
  ) async {
    await mount(
      tester,
      page([
        {'id': 'intro', 'body': '准备', 'say': '先看图'},
        {
          'id': 'p',
          'kind': 'check',
          'body': '公开提示',
          'why': '公开理由',
          'say': _secret,
          'lab': {
            'type': 'concept_map',
            'nodes': [
              {'label': _secret},
            ],
            'predict': _gate,
          },
        },
      ]),
    );
    expect(speech.prefetches.values, [_question]);
    speech.play(speech.ids.single);
    await tester.pump();
    speech.finish(speech.ids.single);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 60));
    expect(speech.spoken, ['先看图', _question]);
    expect(skip, findsOneWidget);
    expect(find.text('公开理由'), findsOneWidget);
    expect(leaked, findsNothing);
    await tester.tap(skip);
    await tester.pump();
    expect(speech.spoken.last, _secret);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a manual lecture keeps its waiting card across streaming and follow-up appends', (tester) async {
    final source = ValueNotifier(page([_prediction], autoStart: false, streaming: true));
    addTearDown(source.dispose);
    await mount(tester, ValueListenableBuilder(valueListenable: source, builder: (_, child, _) => child));
    await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 60));
    source.value = page([_prediction, _next], autoStart: false, streaming: true);
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).layout.steps.keys, ['p']);
    tester.widget<EduBoardCard>(find.byType(EduBoardCard)).onAskStep!();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await tester.pump();
    source.value = page([
      _prediction,
      _next,
      {'id': 'follow', 'body': '追问回复'},
    ], autoStart: false);
    await tester.pump();
    await tester.pump();
    expect(canvas(tester).activeStepId, 'p');
    expect(canvas(tester).layout.steps.keys, ['p']);
    expect(speech.spoken, [_question]);
    await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 60));
    expect(canvas(tester).activeStepId, 'p');
    await tester.tap(pick);
    await tester.pump();
    expect(speech.spoken, [_question, '讲解$_secret']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
