import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _source(String id) => '{"id":"$id","title":"Board $id","steps":[{"id":"s1","body":"Problem $id"}]}';

EduBoardDoc _board(String id) => parseEduBoard(_source(id))!;

EduBoardDoc _branch(EduBoardDoc doc) => applyEduBoardPatches(doc, const [
  EduBoardBranchFromPatch(
    fromStepId: 's1',
    branchTitle: 'Alternative',
    branchColumnId: 'alternative',
    steps: [EduBoardStepDraft(id: 's2', body: 'Second step')],
  ),
]).doc;

String _stroke(double dx) =>
    (EduInkController()
          ..begin(Offset(dx, 0), EduBoardTool.bluePen, 1)
          ..end())
        .encodeJson();

class _DelayedArchive extends EduBoardArchive {
  final boards = {
    'A': EduBoardSnapshot.fromDoc(_board('A'), inkJson: _stroke(10)),
    'B': EduBoardSnapshot.fromDoc(_board('B'), inkJson: _stroke(200)),
  };
  final loadB = Completer<void>();
  final saveA = Completer<void>();

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id) async {
    if (id == 'B') await loadB.future;
    return boards[id];
  }

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc) async {
    final old = boards[doc.id];
    if (old?.rawBoardJson == doc.rawBoardJson) return null;
    return boards[doc.id] = doc.copyWith(inkJson: old?.inkJson, inkStrokeCount: old?.inkStrokeCount);
  }

  @override
  Future<EduBoardSnapshot> saveSnapshot(EduBoardSnapshot doc) async => boards[doc.id] = doc;

  @override
  Future<EduBoardSnapshot?> updateInk(String id, String inkJson, int strokeCount) async {
    if (id == 'A') {
      await saveA.future;
      return null; // Exercise the deferred saveSnapshot fallback.
    }
    return boards[id] = boards[id]!.copyWith(inkJson: inkJson, inkStrokeCount: strokeCount);
  }
}

Widget _page(EduBoardDoc doc, EduBoardArchive archive, {bool streaming = false, String? sessionId}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: EduBoardPage(
      doc: doc,
      rawBoardJson: _source(doc.id),
      archive: archive,
      isStreaming: streaming,
      sessionId: sessionId,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('highlighter width round-trips at minimum zoom for every nib', () {
    for (final zoom in [0.1, 0.15, 0.20, 0.25, 1.0]) {
      for (final weight in EduInkWeight.values) {
        final ink = EduInkController()
          ..begin(Offset.zero, EduBoardTool.highlighter, zoom, weight: weight)
          ..move(const Offset(100, 0))
          ..end();
        final restored = EduInkController()..loadJson(ink.encodeJson());
        expect(restored.encodeJson(), ink.encodeJson(), reason: 'zoom=$zoom, weight=$weight');
      }
    }
    expect(
      EduInkStroke.fromJson({
        'c': 'highlighter',
        'w': 9999,
        'p': [0, 0],
      }, maxPointsAllowed: 1),
      isNull,
    );
  });

  test('short arrows retain two scaled wings without an inverted clamp', () {
    final ink = EduInkController()
      ..begin(Offset.zero, EduBoardTool.bluePen, 1, shape: EduStrokeShape.arrow)
      ..move(const Offset(20, 0))
      ..end();
    final arrow = ink.strokes.single;
    expect(arrow.extras, hasLength(2));
    for (final wing in arrow.extras) {
      expect(wing.first.dx, closeTo(12.4, 0.1));
      expect(wing.last, const Offset(20, 0));
    }
  });

  test('merging a patched board with concurrent ink writes preserves content, links and metadata on disk', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-test-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final base = _board('A');
    final expanded = _branch(base);
    final original = EduBoardSnapshot.fromDoc(base, sessionId: 'session', inkJson: _stroke(10));
    await archive.saveSnapshot(original);
    await Future.wait([
      archive.updateInk('A', _stroke(20), 1),
      archive.saveDocument(EduBoardSnapshot.fromDoc(expanded, rawBoardJson: _source('A'))),
      archive.updateRevealedCount('A', 2),
    ]);
    await archive.saveDocument(original); // Reopening the initial chat card must not truncate a later branch.
    final reopened = (await archive.loadSnapshot('A'))!;
    expect(reopened.sessionId, 'session');
    expect(reopened.inkJson, _stroke(20));
    expect(reopened.revealedCount, 2);
    expect(reopened.stepCount, 2);
    expect(reopened.parseBoardDoc()!.steps.last.body, 'Second step');
    expect(reopened.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    expect((await archive.listSnapshots()).single.stepCount, 2);
  });

  test('accumulated patches are not clipped to a single chat fence on reload', () {
    final expanded = applyEduBoardPatches(_board('A'), [
      for (var i = 0; i < 25; i++) EduBoardAppendStepPatch(steps: [EduBoardStepDraft(body: 'a' * 2700)]),
    ]).doc;
    final snap = EduBoardSnapshot.fromDoc(expanded);
    expect(parseEduBoard(snap.rawBoardJson), isNull);
    expect(snap.parseBoardDoc()!.steps, hasLength(26));
  });

  test('legacy NDJSON and canonical archives retain step provenance, labs, cues and retests', () {
    const source = '''
{"type":"header","id":"A","title":"Stream","subject":"math","ledgerKey":"math/1"}
{"type":"step","step":{"body":"test","lab":{"type":"tangent","at":2},"scratchpad":true,"sourceRef":{"file":"a.txt","page":"1"},"cues":[{"kind":"arrow","atPhrase":"sign","note":"negative"}]}}
{"type":"step","step":{"closedBook":{"variantKey":"v1","stem":"x?","expectedAnswer":"4"}}}
{"type":"done"}
''';
    final doc = parseStreamingEduBoard(source)!.doc;
    final snap = EduBoardSnapshot.fromDoc(doc, rawBoardJson: source);
    expect(jsonDecode(snap.rawBoardJson), isA<Map>());
    for (final archived in [snap, snap.copyWith(rawBoardJson: source)]) {
      final reopened = archived.parseBoardDoc()!;
      expect(reopened.steps, hasLength(2));
      expect(reopened.ledgerKey, 'math/1');
      final first = reopened.steps.first;
      expect(first.allowScratchpad, isTrue);
      expect(first.sourceRef?.file, 'a.txt');
      expect((first.lab! as EduLabTangent).at, 2);
      expect(first.cuePhrases[first.cues.single.id], 'sign');
      expect(reopened.steps.last.closedBook?.variantKey, 'v1');
    }
  });

  test('all supported lab families survive a canonical archive round trip', () {
    final labs = [
      {'type': 'tangent', 'at': 2},
      {'type': 'integral', 'lower': -4},
      {
        'type': 'vector_plane',
        'matrix': [1, 2, 3, 4],
      },
      {'type': 'expr_calculus', 'expr': 'sin(x)', 'mode': 'integral'},
      {'type': 'signal_wave', 'mode': 'sampling'},
      {'type': 'bayes', 'pA': 0.44},
      {
        'type': 'matrix',
        'matrix': [
          [1, 2],
          [0, 3],
        ],
      },
      {
        'type': 'timeline',
        'nodes': [
          {'label': 'A'},
          {'label': 'B'},
        ],
      },
      {'type': 'cloze', 'text': 'fill {{item|hint}} here'},
    ];
    final doc = parseEduBoard(
      jsonEncode({
        'steps': [
          for (final lab in labs) {'lab': lab},
        ],
      }),
    )!;
    expect(doc.labCount, labs.length);
    final snap = EduBoardSnapshot.fromDoc(doc);
    expect(encodeEduBoard(snap.parseBoardDoc()!), snap.rawBoardJson);
  });

  for (final available in [true, false]) {
    testWidgets('a replay waits for the ledger before replacing the old board (available: $available)', (tester) async {
      final root = Directory.systemTemp.createTempSync('board-replay-');
      addTearDown(() => root.deleteSync(recursive: true));
      final fs = GuestFs(root);
      final writer = StudyLedgerLocalWriter.forFs(fs);
      const session = 'math-session';
      const original = 'math/1';
      EduBoardDoc board({String? key}) => parseEduBoardMap({
        'id': 'B',
        'ledgerKey': original,
        'steps': [
          {
            'id': 's1',
            'closedBook': {'variantKey': ?key, 'stem': '1+1=?', 'expectedAnswer': '2'},
          },
        ],
      })!;
      final old = EduBoardSnapshot.fromDoc(board(key: 's1_retest'), sessionId: session);
      final archive = _DelayedArchive()..boards['B'] = old;
      final replay = board();
      await writer.recordAssist(key: original, boardId: old.id, sessionId: session);
      await writer.recordView(key: 's1_retest', boardId: old.id, sessionId: session);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [guestFsProvider.overrideWith((ref) async => available ? fs : null)],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: replay, archive: archive, sessionId: session),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-closed-book')));
      await tester.pumpAndSettle();
      expect(find.byType(EduClosedBookGatePanel), findsNothing);
      archive.loadB.complete();
      await tester.pumpAndSettle();
      if (available) {
        final key = replay.steps.single.closedBook!.variantKey;
        expect(archive.boards['B']!.parseBoardDoc()!.steps.single.closedBook!.variantKey, key);
        expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);
        expect((await writer.recordIndependentPass(key: key)).blocked, 'assisted_attempt');
      } else {
        expect(archive.boards['B'], old);
        expect(find.byType(EduClosedBookGatePanel), findsNothing);
      }
    });
  }

  testWidgets('a colliding session cannot replace a sessionless v2.1.0 fence before its owner replays it', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('board-owner-');
    addTearDown(() => root.deleteSync(recursive: true));
    final fs = GuestFs(root);
    final writer = StudyLedgerLocalWriter.forFs(fs);
    const raw = '{"id":"B","ledgerKey":"math/1","steps":[{"id":"s1","closedBook":{"stem":"1+1=?"}}]}';
    final old = EduBoardSnapshot.fromJson({
      'id': 'B',
      'ledgerKey': 'math/1',
      'rawBoardJson': raw,
      'stepCount': 1,
      'updatedAt': '2026-01-02T03:04:05Z',
    })!;
    final archive = _DelayedArchive()
      ..boards['B'] = old
      ..loadB.complete();
    await writer.recordAssist(key: 'math/1', boardId: old.id, sessionId: 'A');
    await writer.recordView(key: 's1_retest', boardId: old.id, sessionId: 'A');
    final replay = parseEduBoard(raw)!;
    Future<void> open(String session, EduBoardDoc doc) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [guestFsProvider.overrideWith((ref) async => fs)],
          child: _page(doc, archive, sessionId: session),
        ),
      );
      await tester.pumpAndSettle();
    }

    final unrelated = parseEduBoard(raw.replaceFirst('math/1', 'math/2'))!;
    await open('B', unrelated);
    expect(archive.boards['B'], old);
    final otherKey = unrelated.steps.single.closedBook!.variantKey;
    expect((await writer.recordIndependentPass(key: otherKey, variantOf: 'math/2', sessionId: 'B')).ok, isTrue);
    await open('C', replay);
    expect(archive.boards['B'], old);
    await open('A', replay);
    expect(archive.boards['B']!.sessionId, 'A');
    expect(archive.boards['B']!.rawBoardJson, encodeEduBoard(replay));
    final key = replay.steps.single.closedBook!.variantKey;
    final result = await writer.recordIndependentPass(key: key, variantOf: 'math/1');
    expect(result.blocked, 'assisted_attempt');
    expect(result.item?.sessionId, 'A');
  });

  for (final legacy in [true, false]) {
    testWidgets('a late anonymous append uses variant_1 only with a legacy source (legacy: $legacy)', (tester) async {
      final root = Directory.systemTemp.createTempSync('board-append-');
      addTearDown(() => root.deleteSync(recursive: true));
      final fs = GuestFs(root);
      final writer = StudyLedgerLocalWriter.forFs(fs);
      const raw = '{"id":"board","ledgerKey":"math/1","steps":[{"id":"base","body":"Problem"}]}';
      final old = EduBoardSnapshot.fromJson({
        'id': 'board',
        'ledgerKey': 'math/1',
        'rawBoardJson': raw,
        'stepCount': 2,
        'updatedAt': '2026-01-02T03:04:05Z',
      })!;
      final archive = _DelayedArchive();
      if (legacy) archive.boards[old.id] = old;
      await writer.recordAssist(key: 'math/1', boardId: old.id, sessionId: 'A');
      await writer.recordAssist(key: 'variant_1', boardId: old.id, sessionId: 'A');
      final base = parseEduBoard(raw)!;
      final replay = applyEduBoardPatches(
        base,
        EduBoardPatchOp.parseList({
          'op': 'append_step',
          'step': {
            'closedBook': {'stem': '1+1=?', 'expectedAnswer': '2'},
          },
        }),
      ).doc;
      Future<void> show(EduBoardDoc doc) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [guestFsProvider.overrideWith((ref) async => fs)],
            child: _page(doc, archive, sessionId: 'A'),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(base);
      final state = tester.state(find.byType(EduBoardPage));
      if (legacy) expect(archive.boards[old.id], old);
      await show(replay);
      expect(tester.state(find.byType(EduBoardPage)), same(state));
      expect(archive.boards[old.id]!.rawBoardJson, encodeEduBoard(replay));
      final key = archive.boards[old.id]!.parseBoardDoc()!.steps.last.closedBook!.variantKey;
      final result = await StudyLedgerLocalWriter.forFs(fs).recordIndependentPass(key: key, variantOf: 'math/1');
      if (legacy) {
        expect(result.blocked, 'assisted_attempt');
        expect(result.item?.sessionId, 'A');
      } else {
        expect(result.ok, isTrue);
      }
    });
  }

  testWidgets('a delayed restore cannot overwrite a different session with the same board ID', (tester) async {
    final first = _DelayedArchive();
    final second = _DelayedArchive();
    final original = first.boards['B'];
    final doc = _board('B');
    await tester.pumpWidget(_page(doc, first, sessionId: 'one'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(doc.copyWith(title: 'Session two'), second, sessionId: 'two'));
    await tester.pumpAndSettle();
    second.loadB.complete();
    await tester.pumpAndSettle();
    expect(second.boards['B']!.sessionId, 'two');
    expect(second.boards['B']!.title, 'Session two');
    first.loadB.complete();
    await tester.pumpAndSettle();
    expect(first.boards['B'], original);
    expect(second.boards['B']!.title, 'Session two');
  });

  testWidgets('a late archive restore cannot undo a newer surface choice in settings', (tester) async {
    SharedPreferences.setMockInitialValues({'edu_board.surface.v1': 'gridPaper'});
    final archive = _DelayedArchive();
    await tester.pumpWidget(_page(_board('B'), archive));
    await tester.pump();
    final canvas = find.byType(EduBoardCanvas);
    final container = ProviderScope.containerOf(tester.element(canvas));
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.gridPaper);
    expect(tester.widget<EduBoardCanvas>(canvas).ink.inputEnabled, isFalse);

    container.read(eduBoardActiveSurfaceProvider.notifier).select(EduBoardSurface.chalkboard);
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<EduBoardCanvas>(canvas).ink.inputEnabled, isTrue);
    expect(tester.widget<EduBoardCanvas>(canvas).surface, EduBoardSurface.chalkboard);
    expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.chalkboard);
  });

  testWidgets('voice board switch isolates delayed writes and restores ink before accepting edits', (tester) async {
    final archive = _DelayedArchive();
    await tester.pumpWidget(_page(_board('A'), archive));
    await tester.pumpAndSettle();
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    void commit(double x) {
      canvas().ink
        ..begin(Offset(x, 0), EduBoardTool.bluePen, 1)
        ..end();
      canvas().onInkCommitted();
    }

    expect(canvas().ink.strokes.single.points.first.dx, 10);
    commit(30);
    final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
    dock.onBoardUpdated!('```dsh-board\n${_source('B')}\n```');
    await tester.pumpAndSettle();
    expect(canvas().doc.id, 'B');
    expect(canvas().ink.strokes, isEmpty);
    expect(canvas().ink.canUndo, isFalse);
    expect(canvas().ink.begin(Offset.zero, EduBoardTool.bluePen, 1), isFalse);
    canvas().onInkCommitted(); // A stale pointer-up cannot clear B while the disk read is pending.
    archive.saveA.complete();
    await tester.pumpAndSettle();
    expect(archive.boards['A']!.decodeInkStrokes().map((s) => s.points.first.dx), [10, 30]);
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(canvas().ink.strokes.single.points.first.dx, 200);
    commit(400);
    await tester.pumpAndSettle();
    expect(archive.boards['B']!.decodeInkStrokes().map((s) => s.points.first.dx), [200, 400]);
    expect(archive.boards['B']!.parseBoardDoc()!.title, 'Board B');
  });

  testWidgets('an embedded stream commits its final document without losing previous ink', (tester) async {
    final archive = _DelayedArchive();
    final expanded = _branch(_board('A'));
    await tester.pumpWidget(_page(expanded, archive, streaming: true));
    await tester.pumpAndSettle();
    expect(archive.boards['A']!.stepCount, 1);
    await tester.pumpWidget(_page(expanded, archive));
    await tester.pumpAndSettle();
    expect(archive.boards['A']!.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    expect(archive.boards['A']!.inkJson, _stroke(10));
  });
}
