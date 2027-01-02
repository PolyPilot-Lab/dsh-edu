import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fourStepJson = r'''
{
  "id": "progressive-board",
  "title": "导数分步精讲",
  "subject": "高等数学",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "一、引入",
      "steps": [
        {
          "id": "s1",
          "kind": "derivation",
          "title": "写出目标函数",
          "body": "先观察二次函数在切点附近的局部变化趋势。",
          "formula": "f(x) = x^2",
          "say": "第一步先看二次函数。"
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "求导函数",
          "body": "套用幂函数求导法则把指数搬到前面并减一。",
          "formula": "f'(x) = 2x",
          "say": "第二步求出导函数。"
        }
      ]
    },
    {
      "id": "c2",
      "title": "二、求切线",
      "steps": [
        {
          "id": "s3",
          "kind": "derivation",
          "title": "代入切点斜率",
          "body": "把切点横坐标代入导函数得到切线斜率。",
          "formula": "f'(1) = 2",
          "say": "第三步代入切点算出斜率。"
        },
        {
          "id": "s4",
          "kind": "result",
          "title": "写出切线方程",
          "body": "由点斜式整理得到最终切线方程。",
          "formula": "y = 2x - 1",
          "say": "第四步写出最终切线方程。"
        }
      ]
    }
  ]
}
''';

class _MemoryArchive extends EduBoardArchive {
  _MemoryArchive({super.hostScope}) : super(rootDir: () async => throw StateError('in-memory test archive'));

  final Map<String, EduBoardSnapshot> boards = {};
  Completer<void>? loadGate;

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async => boards[id];

  @override
  Future<({String id, EduBoardSnapshot? snapshot, String? ink, int? reveal})> loadDocumentState(
    EduBoardDoc doc, {
    String? sessionId,
  }) async {
    if (loadGate != null) await loadGate!.future;
    return (id: doc.id, snapshot: boards[doc.id], ink: null, reveal: null);
  }

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot document, {bool liveUpdate = false}) async {
    final prev = boards[document.id];
    final next = prev == null
        ? document
        : document.copyWith(
            inkJson: prev.inkJson,
            inkStrokeCount: prev.inkStrokeCount,
            revealedCount: liveUpdate ? document.revealedCount : prev.revealedCount,
          );
    boards[document.id] = next;
    return next;
  }

  @override
  Future<EduBoardSnapshot?> updateRevealedCount(
    String id,
    int revealedCount, {
    String? sessionId,
    EduBoardDoc? source,
  }) async {
    final prev = boards[id];
    if (prev == null) return null;
    final updated = prev.copyWith(revealedCount: revealedCount);
    boards[id] = updated;
    return updated;
  }
}

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: child,
  ),
);

EduBoardCanvas _canvas(WidgetTester tester) => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));

Finder _card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('live edits belong to the bound archive and session across rebuilds and remounts', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    resetDshUiLiveMemory();
    addTearDown(resetDshUiLiveMemory);
    final owner = ProviderContainer();
    addTearDown(owner.dispose);
    final first = _MemoryArchive(hostScope: 'remote:a');
    final second = _MemoryArchive(hostScope: 'remote');
    const raw =
        '{"id":"same","steps":[{"id":"s1","title":"演示","ui":'
        '{"v":2,"type":"stepper","label":"系数","bind":"k","min":0,"max":10,"data":{"k":2}}}]}';

    Future<void> open(_MemoryArchive archive, String session, int expected) async {
      await tester.pumpWidget(
        _wrap(EduBoardPage(doc: parseEduBoard(raw)!, archive: archive, study: EduBoardStudy(owner, session))),
      );
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(DshUiLiveHost), matching: find.text('$expected')), findsOneWidget);
    }

    await open(first, 'b', 2);
    await tester.tap(find.byKey(const ValueKey('stepper-up:view')));
    await tester.pumpAndSettle();
    await open(first, 'b', 3);
    await open(second, 'b', 2);
    await open(first, 'c', 2);
    await open(second, 'a:b', 2); // Same colon-joined scope as remote:a + b.
    await open(first, 'b', 3);
    await tester.pumpWidget(const SizedBox.shrink());
    await open(_MemoryArchive(hostScope: 'remote:a'), 'b', 3);
  });

  group('EduBoardPage strict progressive step-by-step reveal', () {
    EduInkController scratchInk(WidgetTester tester) =>
        tester.widget<EduBoardScratchpad>(find.byType(EduBoardScratchpad)).controller!;

    testWidgets('replaying a lecture preserves scratch work when a later check remounts', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(
        '{"id":"quiz","steps":[{"id":"first","kind":"concept","body":"Observe"},'
        '{"id":"check","kind":"check","body":"Show your work"}]}',
      )!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: _MemoryArchive(), onSubmitInkVision: (_, _) {})));
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('edu-board-next'));
      final toggle = find.byKey(EduBoardScratchpad.toggleKey('check'));
      expect(toggle, findsNothing);
      await tester.tap(next);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(EduBoardScratchpad.canvasKey('check')), const Offset(60, 20));
      await tester.pumpAndSettle();
      expect(find.text('1 笔'), findsOneWidget);
      expect(_canvas(tester).ink.strokes, isEmpty);
      final ink = scratchInk(tester);

      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_card('check'), findsNothing);
      expect(toggle, findsNothing);
      await tester.tap(next);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(scratchInk(tester), same(ink));
      expect(find.text('1 笔'), findsOneWidget);
      await tester.tap(find.byKey(EduBoardScratchpad.undoKey('check')));
      await tester.pumpAndSettle();
      expect(find.text('1 笔'), findsNothing);
      await tester.tap(find.byKey(EduBoardScratchpad.redoKey('check')));
      await tester.pumpAndSettle();
      expect(find.text('1 笔'), findsOneWidget);
    });

    testWidgets('editing a hidden hint preserves ink and undo on the unchanged problem', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final archive = _MemoryArchive();
      Future<void> open(String hint) async {
        final doc = parseEduBoard(
          '{"id":"quiz","steps":[{"id":"q","kind":"problem","body":"Solve"},'
          '{"id":"h","kind":"hint","body":"$hint"}]}',
        )!;
        await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, onSubmitInkVision: (_, _) {})));
        await tester.pumpAndSettle();
      }

      await open('original');
      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('q')));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(EduBoardScratchpad.canvasKey('q')), const Offset(60, 20));
      await tester.pumpAndSettle();
      final original = scratchInk(tester);
      expect(original.strokes, hasLength(1));
      await open('corrected');
      expect(_card('h'), findsNothing);
      expect(scratchInk(tester), same(original));
      expect(scratchInk(tester).strokes, hasLength(1));
      await tester.tap(find.byKey(EduBoardScratchpad.undoKey('q')));
      await tester.pumpAndSettle();
      expect(scratchInk(tester).strokes, isEmpty);
    });

    for (final change in ['document', 'content', 'session']) {
      testWidgets('scratch work never follows a reused step ID across a $change change', (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final archive = _MemoryArchive();
        final owner = ProviderContainer();
        addTearDown(owner.dispose);
        const raw = '{"id":"quiz","title":"Quiz","steps":[{"id":"check","kind":"check","body":"First task"}]}';
        final doc = parseEduBoard(raw)!;
        Future<void> open(EduBoardDoc board, String session) async {
          await tester.pumpWidget(
            _wrap(
              EduBoardPage(
                doc: board,
                archive: archive,
                study: EduBoardStudy(owner, session),
                onSubmitInkVision: (_, _) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('check')));
          await tester.pumpAndSettle();
          expect(find.byKey(EduBoardScratchpad.canvasKey('check')), findsOneWidget);
        }

        await open(doc, 'A');
        await tester.drag(find.byKey(EduBoardScratchpad.canvasKey('check')), const Offset(60, 20));
        await tester.pumpAndSettle();
        expect(find.text('1 笔'), findsOneWidget);
        final original = scratchInk(tester);
        final replacement = switch (change) {
          'document' => doc.copyWith(id: 'other'),
          'content' => parseEduBoard(raw.replaceFirst('First task', 'Second task'))!,
          _ => doc,
        };
        await open(replacement, change == 'session' ? 'B' : 'A');
        expect(scratchInk(tester), isNot(same(original)));
        expect(scratchInk(tester).strokes, isEmpty);
        expect(scratchInk(tester).canUndo, isFalse);
        expect(find.text('1 笔'), findsNothing);
      });
    }

    testWidgets('streaming a step-by-step board keeps future steps hidden during and after stream', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final full = parseEduBoard(_fourStepJson)!;
      final archive = _MemoryArchive();

      final step1Only = EduBoardDoc(
        id: full.id,
        title: full.title,
        subject: full.subject,
        revealStepByStep: true,
        columns: [
          EduBoardColumn(id: 'c1', title: '一、引入', steps: [full.steps[0]]),
        ],
        steps: [full.steps[0]],
      );
      await tester.pumpWidget(_wrap(EduBoardPage(doc: step1Only, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_canvas(tester).layout.columns, hasLength(1));

      // Steps 2, 3, 4 arrive while still streaming -> must NOT dump onto the canvas.
      await tester.pumpWidget(_wrap(EduBoardPage(doc: full, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_canvas(tester).activeStepId, 's1');
      expect(find.text('1/4'), findsOneWidget);
      expect(_card('s2'), findsNothing);
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);

      // Stream finishes -> still stays on step 1, and saved archive progress stays at 1.
      await tester.pumpWidget(_wrap(EduBoardPage(doc: full, archive: archive, isStreaming: false)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(archive.boards[full.id]?.revealedCount, 1);

      // Advancing manually reveals strictly one card at a time.
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_canvas(tester).activeStepId, 's2');
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);
      expect(tester.widget<EduBoardCard>(_card('s2')).writeProgress, lessThan(1.0));

      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3']);
      expect(_canvas(tester).layout.columns, hasLength(2));
      expect(_canvas(tester).activeStepId, 's3');
      expect(_card('s4'), findsNothing);
    });

    testWidgets('streaming appends keep a paused lecture at its checkpoint and continue onto the next card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final full = parseEduBoard(_fourStepJson)!;
      final first = full.copyWith(
        columns: [
          EduBoardColumn(id: 'c1', title: '一、引入', steps: [full.steps.first]),
        ],
        steps: [full.steps.first],
      );
      final archive = _MemoryArchive();
      Widget page(EduBoardDoc doc, {bool streaming = true}) =>
          _wrap(EduBoardPage(doc: doc, archive: archive, isStreaming: streaming));
      await tester.pumpWidget(page(first));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
      await tester.pump();
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      await tester.pumpWidget(page(full));
      await tester.pumpWidget(page(parseEduBoard(_fourStepJson)!, streaming: false));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
      for (var i = 0; i < 120 && _card('s2').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(_canvas(tester).activeStepId, 's2');
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2']);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    Future<void> checkStreamAppend(WidgetTester tester, {required bool streaming}) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final full = parseEduBoard(_fourStepJson)!.copyWith(revealStepByStep: false);
      final archive = _MemoryArchive();
      final step1Only = EduBoardDoc(
        id: full.id,
        title: full.title,
        subject: full.subject,
        revealStepByStep: false,
        columns: [
          EduBoardColumn(id: 'c1', title: '一、引入', steps: [full.steps[0]]),
        ],
        steps: [full.steps[0]],
      );

      await tester.pumpWidget(_wrap(EduBoardPage(doc: step1Only, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).activeStepId, 's1');
      final camAtStep1 = _canvas(tester).cameraListenable!.value;

      await tester.pumpWidget(_wrap(EduBoardPage(doc: full, archive: archive, isStreaming: streaming)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);
      expect(_canvas(tester).activeStepId, 's4');
      expect(find.text('4/4'), findsOneWidget);
      expect(find.text('已是末步'), findsOneWidget);
      final camAtStep4 = _canvas(tester).cameraListenable!.value;
      expect((camAtStep4.x - camAtStep1.x).abs() + (camAtStep4.y - camAtStep1.y).abs(), greaterThan(20.0));
    }

    testWidgets('reveal=all streaming append syncs active step, bottom bar, and camera together', (tester) {
      return checkStreamAppend(tester, streaming: true);
    });

    testWidgets('reveal=all follows a batch appended in the final stream frame', (tester) {
      return checkStreamAppend(tester, streaming: false);
    });

    testWidgets('manual drag during streaming preserves user viewport and active step across appends', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final full = parseEduBoard(_fourStepJson)!.copyWith(revealStepByStep: false);
      final archive = _MemoryArchive();
      final step1Only = EduBoardDoc(
        id: full.id,
        title: full.title,
        subject: full.subject,
        revealStepByStep: false,
        columns: [
          EduBoardColumn(id: 'c1', title: '一、引入', steps: [full.steps[0]]),
        ],
        steps: [full.steps[0]],
      );

      await tester.pumpWidget(_wrap(EduBoardPage(doc: step1Only, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();

      // User manually drags the canvas to inspect their chosen region.
      await tester.dragFrom(const Offset(640, 420), const Offset(-180, -90));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-return-live')), findsOneWidget);
      final draggedCam = _canvas(tester).cameraListenable!.value;

      // New steps stream in -> manual pan viewport and active step must stay preserved!
      await tester.pumpWidget(_wrap(EduBoardPage(doc: full, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      final afterCam = _canvas(tester).cameraListenable!.value;
      expect(afterCam.x, closeTo(draggedCam.x, 1.0));
      expect(afterCam.y, closeTo(draggedCam.y, 1.0));
      expect(_canvas(tester).activeStepId, 's1');
      expect(find.text('1/4'), findsOneWidget);
    });

    testWidgets('autoStartLecture hides unreached cards even on reveal=all boards and reveals each on its own turn', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final revealAllDoc = parseEduBoard(_fourStepJson)!.copyWith(revealStepByStep: false);
      final archive = _MemoryArchive();

      await tester.pumpWidget(_wrap(EduBoardPage(doc: revealAllDoc, archive: archive, autoStartLecture: true)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Frame 1 of lecture: ONLY step 1 is placed; steps 2..4 and column 2 are hidden.
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_card('s2'), findsNothing);
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);

      // Advance until player enters step 2 -> step 2 appears (held for voice), while steps 3..4 remain hidden.
      for (var i = 0; i < 120 && !_canvas(tester).layout.steps.containsKey('s2'); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);
      expect(tester.widget<EduBoardCard>(_card('s2')).writeProgress, 0.0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('autoStartLecture ignores higher archived revealedCount so future cards do not pop out mid-lecture', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_fourStepJson)!;
      final archive = _MemoryArchive();
      final ink =
          (EduInkController()
                ..begin(const Offset(50, 50), EduBoardTool.bluePen, 1)
                ..end())
              .encodeJson();
      archive.boards[doc.id] = EduBoardSnapshot.fromDoc(doc, revealedCount: 4, inkJson: ink, inkStrokeCount: 1);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, autoStartLecture: true)));
      await tester.pump(const Duration(milliseconds: 200));

      // Student ink is restored, yet future steps 2..4 remain strictly hidden.
      expect(_canvas(tester).ink.strokes, hasLength(1));
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_card('s2'), findsNothing);
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('replaying an earlier step does not roll back an archived board', () async {
      final root = await Directory.systemTemp.createTemp('edu-board-replay-');
      addTearDown(() => root.delete(recursive: true));
      final doc = parseEduBoard(_fourStepJson)!;
      final archive = EduBoardArchive(rootDir: () async => root);
      await archive.saveSnapshot(EduBoardSnapshot.fromDoc(doc, revealedCount: 4));
      await archive.updateRevealedCount(doc.id, 2, source: doc);
      final reopened = EduBoardArchive(rootDir: () async => root);
      expect((await reopened.loadSnapshot(doc.id))!.revealedCount, 4);
      await reopened.updateRevealedCount(doc.id, 1);
      expect((await reopened.loadSnapshot(doc.id))!.revealedCount, 1);
    });

    Future<void> checkDelayedRestore(WidgetTester tester, {required bool toolbarPause}) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(_fourStepJson)!;
      final archive = _MemoryArchive()..loadGate = Completer<void>();
      archive.boards[doc.id] = EduBoardSnapshot.fromDoc(doc, revealedCount: 4);
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      if (toolbarPause) {
        await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      } else {
        await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
      }
      await tester.pump();
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      archive.loadGate!.complete();
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      expect(archive.boards[doc.id]!.revealedCount, 4);
      await tester.pumpWidget(const SizedBox.shrink());
    }

    testWidgets('a delayed restore cannot expand future steps during a paused manual lecture', (tester) {
      return checkDelayedRestore(tester, toolbarPause: false);
    });

    testWidgets('toolbar pause keeps the checkpoint and hides future steps after delayed restore', (tester) {
      return checkDelayedRestore(tester, toolbarPause: true);
    });

    testWidgets('replaying to step two preserves preferences-only progress at step four', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(_fourStepJson)!;
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No disk'));
      await EduBoardStore.saveRevealedCount(doc.id, 4);
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);

      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      for (var i = 0; i < 120 && !_canvas(tester).layout.steps.containsKey('s2'); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2']);
      expect(await EduBoardStore.loadRevealedCount(doc.id), 4);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    Future<void> pauseFirstStep(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
      await tester.pump();
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      expect(_canvas(tester).layout.steps.keys, ['s1']);
    }

    testWidgets('the first archive after a streaming replay preserves all previously revealed steps', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(_fourStepJson)!;
      final archive = _MemoryArchive();
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-reveal-all')));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);
      expect(await EduBoardStore.loadRevealedCount(doc.id), 4);
      expect(archive.boards, isEmpty);

      await pauseFirstStep(tester);
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(archive.boards[doc.id]!.revealedCount, 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);
    });

    testWidgets('equivalent refreshes after streaming preserve a paused reveal=all lecture', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(_fourStepJson)!.copyWith(revealStepByStep: false);
      final archive = _MemoryArchive();
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, isStreaming: true)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);
      await pauseFirstStep(tester);
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.pumpWidget(_wrap(EduBoardPage(doc: doc.copyWith(), archive: archive)));
        await tester.pumpAndSettle();
      }
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(find.text('第 1 步已暂停'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsOneWidget);
    });

    testWidgets('a lasso selection cannot quote a hidden replacement hint with the same ID', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final archive = _MemoryArchive();
      String? quote;
      Widget page(String hint) {
        final doc = parseEduBoard('''
          {"id":"lasso","title":"Example","reveal":"step","steps":[
            {"id":"s1","kind":"problem","body":"Question"},
            {"id":"s2","kind":"hint","body":"$hint"}
          ]}
        ''')!;
        return _wrap(EduBoardPage(doc: doc, archive: archive, embedded: true, onQuote: (text) => quote = text));
      }

      await tester.pumpWidget(page('Original hint'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      final center = tester.getRect(find.byKey(const ValueKey('board-card-s2'))).center;
      final gesture = await tester.startGesture(center + const Offset(60, 0));
      for (var i = 1; i <= 14; i++) {
        final angle = i * math.pi / 7;
        await gesture.moveTo(center + Offset(60 * math.cos(angle), 24 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('已圈选：第2步'), findsOneWidget);
      final ask = find.byKey(const ValueKey('edu-board-lasso-followup'));
      expect(ask, findsOneWidget);

      await tester.pumpWidget(page('Unrevealed replacement hint'));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      if (ask.evaluate().isNotEmpty) await tester.tap(ask);
      expect(quote, isNull);
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsNothing);
      expect(_canvas(tester).circledStepIds, isEmpty);
    });

    testWidgets('starting lecture after reveal-all collapses unreached cards back out of view', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_fourStepJson)!;
      final archive = _MemoryArchive();

      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive)));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1']);

      // User reveals all 4 steps manually.
      await tester.tap(find.byKey(const ValueKey('edu-board-reveal-all')));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1', 's2', 's3', 's4']);

      expect(find.text('第一步先看二次函数。'), findsNothing);
      // User taps 开始讲解 while focused on step 1 -> unreached steps 2..4 hide immediately.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第一步先看二次函数。'), findsOneWidget);
      expect(_canvas(tester).layout.steps.keys, ['s1']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_card('s2'), findsNothing);
      expect(_card('s3'), findsNothing);
      expect(_card('s4'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('reopening the default tutorial never evicts a real board from a full archive', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = Directory.systemTemp.createTempSync('edu-tutorial-archive-');
      addTearDown(() => root.deleteSync(recursive: true));
      final archive = EduBoardArchive(rootDir: () async => root, maxSnapshots: 1);
      final real = EduBoardSnapshot.fromDoc(parseEduBoard(_fourStepJson)!, revealedCount: 3);
      await tester.runAsync(() => archive.saveSnapshot(real));

      // Real archive I/O completes outside the widget's fake clock.
      Future<void> pumpUntil(bool Function() ready) async {
        final elapsed = Stopwatch()..start();
        while (!ready()) {
          if (elapsed.elapsed > const Duration(seconds: 5)) fail('Timed out waiting for the tutorial archive');
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
          await tester.pump();
        }
      }

      Future<List<EduBoardSnapshot>> snapshots() async {
        // The archive queues this read behind pending writes to the same root.
        List<EduBoardSnapshot>? result;
        unawaited(archive.listSnapshots(includePayload: true).then((rows) => result = rows));
        await pumpUntil(() => result != null);
        return result!;
      }

      Future<void> openTutorial() async {
        await tester.pumpWidget(_wrap(EduBoardPage(doc: eduSampleBoard(), archive: archive)));
        await pumpUntil(() => _canvas(tester).ink.inputEnabled);
        await tester.pumpAndSettle();
      }

      await openTutorial();
      expect(_canvas(tester).layout.steps.keys, ['s1_tangent']);
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1_tangent', 's2_integral']);
      expect((await snapshots()).single.id, real.id);
      await tester.pumpWidget(const SizedBox.shrink());

      await openTutorial();
      expect(_canvas(tester).layout.steps.keys, ['s1_tangent', 's2_integral']);
      final saved = await snapshots();
      expect(saved.map((row) => row.id), [real.id]);
      expect(saved.single.rawBoardJson, real.rawBoardJson);
      expect(saved.single.revealedCount, 3);
    });

    testWidgets('eduSampleBoard opens progressively on step 1 and hides columns 2..4 until reached', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final sample = eduSampleBoard();
      expect(sample.revealStepByStep, isTrue);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: sample, archive: _MemoryArchive())));
      await tester.pumpAndSettle();
      expect(_canvas(tester).layout.steps.keys, ['s1_tangent']);
      expect(_canvas(tester).layout.columns, hasLength(1));
      expect(_card('s2_integral'), findsNothing);
      expect(_card('s3_vector'), findsNothing);
      expect(_card('s4_curve'), findsNothing);
    });
  });
}
