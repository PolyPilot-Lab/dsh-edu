import 'dart:convert';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_beats.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Pace extends EduBoardWritePaceController {
  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;
}

class _Speech extends ReadAloudController {
  final spoken = <String>[];
  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    spoken.add(markdown);
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {}

  void position(int ms, List<EdgeWordBoundary> words, {bool complete = true}) {
    state = ReadAloudState(
      id: state.id!,
      phase: ReadAloudPhase.playing,
      elapsedMs: ms,
      // Deliberately use different offsets on the native-start clock.
      activeBoundaries: [
        for (final word in words)
          EdgeWordBoundary(offsetMs: word.offsetMs + 1600, durationMs: word.durationMs, text: word.text),
      ],
      playbackBoundaries: words,
      boundariesComplete: complete,
    );
  }

  void finish() {
    state = ReadAloudState(completedId: state.id!);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Speech speech;
  late List<EduBoardStep> submitted;

  Future<void> open(
    WidgetTester tester, {
    bool predict = false,
    bool prose = false,
    bool stepByStep = false,
    bool explicitBeats = true,
  }) async {
    SharedPreferences.setMockInitialValues({if (stepByStep) 'edu_board.advance_mode.v1': 'stepByStep'});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    speech = _Speech();
    submitted = [];
    final doc = parseEduBoard(jsonEncode({
      'id': 'beat-page',
      'title': '讲解测试',
      'steps': [
        {
          'id': 's1',
          'kind': 'derivation',
          'title': '求解',
          'formula': 'x=2',
          'say': '我们先观察，再代入，解释原因，最后总结。',
          if (prose || predict) 'body': '先观察',
          if (prose || predict) 'why': '解释原因',
          if (predict)
            'predict': {
              'question': '先判断符号',
              'options': ['正数', '负数'],
            },
          if (explicitBeats) 'blockPhrases': {
            'formula': '代入',
            if (prose || predict) 'why': '解释原因',
            if (prose || predict) 'body': predict ? '先观察' : '最后总结',
          },
        },
        if (stepByStep) {'id': 's2', 'title': '下一步', 'body': '稍后揭晓'},
      ],
    }))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eduBoardWritePaceProvider.overrideWith(_Pace.new),
          readAloudProvider.overrideWith(() => speech),
        ],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: EduBoardPage(
            doc: doc,
            archive: EduBoardArchive(rootDir: () async => throw StateError('memory')),
            embedded: true,
            autoStartLecture: true,
            onFollowUp: (request) async {
              submitted = request.steps;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).readingPhase, ReadAloudPhase.loading);
  }

  EduBoardCard card(WidgetTester tester) => tester.widget<EduBoardCard>(find.byType(EduBoardCard));
  double ink(WidgetTester tester) => tester.widget<EduStrokeFormulaView>(find.byType(EduStrokeFormulaView)).progress;

  const lateFormula = [
    EdgeWordBoundary(offsetMs: 0, durationMs: 400, text: '开头'),
    EdgeWordBoundary(offsetMs: 9800, durationMs: 200, text: '代入'),
  ];
  const chapters = [
    EdgeWordBoundary(offsetMs: 1000, durationMs: 500, text: '先观察'),
    EdgeWordBoundary(offsetMs: 3000, durationMs: 500, text: '代入'),
    EdgeWordBoundary(offsetMs: 5000, durationMs: 500, text: '解释原因'),
    EdgeWordBoundary(offsetMs: 7000, durationMs: 3000, text: '最后总结'),
  ];

  testWidgets('a late formula follows media time through a stall and stays handwritten at completion', (tester) async {
    await open(tester);
    // Loading can outlast the player's silent-writing gate.
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 900));
    expect(card(tester).writeProgress, 0.0);
    speech.position(200, [lateFormula.first], complete: false);
    await tester.pump();
    expect(card(tester).writeProgress, 0.0);
    speech.position(9700, lateFormula);
    await tester.pump();
    expect(card(tester).beatTimeline?.windows[EduBoardBeatSlot.formula]?.anchorMs, 9800);
    expect(card(tester).writeProgress, closeTo(0.97, 1e-6));
    expect(ink(tester), 0.0);
    await tester.pump(const Duration(seconds: 2));
    expect(ink(tester), 0.0);
    speech.position(9900, lateFormula);
    await tester.pump();
    expect(ink(tester), closeTo(0.5, 1e-6));
    speech.finish();
    await tester.pump();
    expect(ink(tester), 1.0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('partial boundaries reveal spoken beats without disclosing future slots at the chunk end', (tester) async {
    await open(tester, prose: true);
    final prefix = chapters.take(2).toList();
    speech.position(3250, prefix, complete: false);
    await tester.pump();
    expect(ink(tester), greaterThan(0.0));
    speech.position(3500, prefix, complete: false);
    await tester.pump();
    final sections = tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();
    expect(sections[2].progress, 0.0);
    expect(sections[3].progress, 0.0);
    final written = ink(tester);
    speech.position(3500, chapters);
    await tester.pump();
    expect(ink(tester), greaterThanOrEqualTo(written));
    speech.position(6000, chapters);
    await tester.pump();
    expect(tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).elementAt(2).progress,
        closeTo(0.5, 1e-6));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a late heuristic match cannot erase prose already shown by the default clock', (tester) async {
    await open(tester, prose: true, explicitBeats: false);
    const words = [
      EdgeWordBoundary(offsetMs: 0, durationMs: 3000, text: '开头'),
      EdgeWordBoundary(offsetMs: 8500, durationMs: 1500, text: '先观察'),
    ];
    speech.position(3000, [words.first], complete: false);
    await tester.pump();
    expect(card(tester).writeProgress, 1.0);
    speech.position(3100, words);
    await tester.pump();
    expect(card(tester).writeProgress, 1.0);
    expect(tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).last.progress, 1.0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('manual restart preserves ink without applying the old ratio to a new schedule', (tester) async {
    await open(tester);
    speech.position(6000, lateFormula);
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester).writeProgress, closeTo(0.6, 1e-6));
    final autoplay = find.byKey(const ValueKey('edu-board-autoplay'));
    await tester.tap(autoplay);
    await tester.pump();
    await tester.tap(autoplay);
    await tester.pump();
    expect(card(tester).readingPhase, ReadAloudPhase.loading);
    speech.position(0, lateFormula);
    await tester.pump();
    expect(card(tester).writeProgress, closeTo(0.6, 1e-6));
    expect(ink(tester), 0.0);
    // In the resynthesized audio 60% would be past the answer.
    speech.position(100, chapters);
    await tester.pump();
    expect(ink(tester), 0.0);
    speech.position(4000, chapters);
    await tester.pump();
    expect(ink(tester), greaterThan(0.0));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('step pause releases finished ink after an anchored speech load times out', (tester) async {
    await open(tester, stepByStep: true);
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('继续下一段'), findsOneWidget);
    expect(card(tester).readingPhase, ReadAloudPhase.idle);
    expect(card(tester).writeProgress, 1.0);
    expect(ink(tester), 1.0);
    expect(find.text('稍后揭晓'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a question during the last silent gap cannot quote the unrevealed formula', (tester) async {
    await open(tester);
    speech.position(9700, lateFormula);
    await tester.pump(const Duration(milliseconds: 400));
    card(tester).onAskStep!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(card(tester).lecturePaused, isTrue);
    expect(ink(tester), 0.0);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await tester.pump();
    expect(submitted.single.formula, isNull);
    expect(submitted.single.say, isNull);
    expect(submitted.single.blockPhrases, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a formula reason is written before body and tap-to-skip remains final', (tester) async {
    await open(tester, prose: true);
    speech.position(6000, chapters);
    await tester.pump();
    expect(card(tester).beatTimeline?.orderedSlots, [
      EduBoardBeatSlot.title,
      EduBoardBeatSlot.formula,
      EduBoardBeatSlot.why,
      EduBoardBeatSlot.body,
    ]);
    final sections = tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();
    expect(sections[2].progress, closeTo(0.5, 1e-6));
    expect(sections[3].progress, 0.0);
    card(tester).onSelect();
    await tester.pump();
    speech.position(6200, chapters);
    await tester.pump();
    expect(card(tester).writeProgress, 1.0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the prompt owns no answer beats and skip starts an independent explanation clock', (tester) async {
    await open(tester, predict: true);
    expect(speech.spoken, ['先判断符号']);
    speech.position(2000, chapters);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(card(tester).beatTimeline, isNull);
    expect(find.byType(EduStrokeFormulaView), findsNothing);
    speech.finish();
    await tester.pump(const Duration(seconds: 60));
    expect(find.byType(EduStrokeFormulaView), findsNothing);
    await tester.tap(find.byKey(const ValueKey('predict-skip')));
    await tester.pump();
    expect(speech.spoken, ['先判断符号', '我们先观察，再代入，解释原因，最后总结。']);
    expect(card(tester).writeProgress, 0);
    speech.position(2000, chapters);
    await tester.pump();
    expect(card(tester).beatTimeline?.orderedSlots, [
      EduBoardBeatSlot.title,
      EduBoardBeatSlot.body,
      EduBoardBeatSlot.formula,
      EduBoardBeatSlot.why,
    ]);
    expect(card(tester).writeProgress, closeTo(0.2, 1e-6));
    expect(ink(tester), 0.0);
    speech.position(4000, chapters);
    await tester.pump();
    expect(ink(tester), closeTo(0.5, 1e-6));
    await tester.tap(find.byKey(const ValueKey('predict-reset')));
    await tester.pump();
    expect(card(tester).beatTimeline, isNull);
    expect(card(tester).readingPhase, ReadAloudPhase.idle);
    expect(find.byType(EduStrokeFormulaView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
