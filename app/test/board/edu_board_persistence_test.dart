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
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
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
  final liveWrites = <bool>[];
  EduBoardDoc? progressSource;

  @override
  Future<EduBoardSnapshot?> updateRevealedCount(String id, int count, {EduBoardDoc? source}) async {
    progressSource = source;
    return boards[id];
  }

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id) async {
    if (id == 'B') await loadB.future;
    return boards[id];
  }

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async {
    liveWrites.add(liveUpdate);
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

Widget _page(EduBoardDoc doc, EduBoardArchive archive, {bool streaming = false}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: EduBoardPage(doc: doc, rawBoardJson: _source(doc.id), archive: archive, isStreaming: streaming),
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

  test('stale progress after truncation cannot reveal a future append', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-truncate-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final base = _board('A');
    final old = _branch(base);
    final next = applyEduBoardPatches(base, [
      EduBoardAppendStepPatch(
        columnId: base.columns.first.id,
        steps: const [
          EduBoardStepDraft(
            id: 'x',
            body: 'New solution',
            sourceRef: EduStepSourceRef(file: 'hidden-answer.pdf', page: '1'),
          ),
        ],
      ),
    ]).doc;
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(old, revealedCount: 2));
    await archive.saveDocument(EduBoardSnapshot.fromDoc(base), liveUpdate: true);
    final stale = await archive.updateRevealedCount('A', 2, source: old);
    await archive.saveDocument(EduBoardSnapshot.fromDoc(next));
    expect((await archive.listSnapshots()).single.sourceFileName, isNull);
    expect(stale!.revealedCount, 1);
    expect((await archive.loadSnapshot('A'))!.revealedCount, 1);
    await archive.updateRevealedCount('A', 2, source: base);
    expect((await archive.listSnapshots()).single.sourceFileName, isNull);
    await archive.updateRevealedCount('A', 2, source: next);
    expect((await archive.listSnapshots()).single.sourceFileName, 'hidden-answer.pdf');
  });

  test('legacy excess progress is bounded by the actual saved steps on append', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-legacy-progress-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final base = _board('A');
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(base).copyWith(stepCount: 2, revealedCount: 2));
    await archive.saveDocument(EduBoardSnapshot.fromDoc(_branch(base)));
    final saved = (await archive.loadSnapshot('A'))!;
    expect(saved.parseBoardDoc()!.steps, hasLength(2));
    expect(saved.revealedCount, 1);
  });

  test('reopening a card preserves a later insertion in a non-final column', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-reopen-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final card = _branch(_board('A'));
    final expanded = applyEduBoardPatches(card, [
      EduBoardAppendStepPatch(
        columnId: card.columns.first.id,
        steps: const [
          EduBoardStepDraft(
            id: 'x',
            body: 'Inserted before the branch',
            sourceRef: EduStepSourceRef(file: 'hidden-answer.pdf', page: '1'),
          ),
        ],
      ),
    ]).doc;
    expect(card.steps.map((s) => s.id), ['s1', 's2']);
    expect(expanded.steps.map((s) => s.id), ['s1', 'x', 's2']);
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(card, inkJson: _stroke(10), revealedCount: 2));
    final inserted = (await archive.saveDocument(EduBoardSnapshot.fromDoc(expanded)))!;
    expect(inserted.revealedCount, 1); // The old reveal boundary must not unlock x.
    await archive.updateRevealedCount('A', 2, source: card); // The old card revealed s2, not x.
    expect((await archive.listSnapshots()).single.sourceFileName, isNull);
    await archive.updateRevealedCount('A', 3, source: expanded);
    expect((await archive.listSnapshots()).single.sourceFileName, 'hidden-answer.pdf');

    final reopened = EduBoardArchive(rootDir: () async => root);
    await reopened.saveDocument(EduBoardSnapshot.fromDoc(card));
    await reopened.updateRevealedCount('A', 2, source: card);
    final saved = (await reopened.loadSnapshot('A'))!;
    expect(saved.parseBoardDoc()!.steps.map((s) => s.id), ['s1', 'x', 's2']);
    expect(saved.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    expect(saved.revealedCount, 3);
    expect(saved.inkJson, _stroke(10));
    expect((await reopened.listSnapshots()).single.stepCount, 3);

    final replacement = parseEduBoard(encodeEduBoard(card).replaceFirst('Second step', 'Different solution'))!;
    await reopened.saveDocument(EduBoardSnapshot.fromDoc(replacement), liveUpdate: true);
    final replaced = (await reopened.loadSnapshot('A'))!;
    expect(replaced.parseBoardDoc()!.steps.last.body, 'Different solution');
    expect(replaced.stepCount, 2);
    expect(replaced.revealedCount, 1);
    expect(replaced.inkJson, _stroke(10));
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

    expect(archive.liveWrites, [false]); // Restoring a chat card is not a replacement.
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

  testWidgets('voice switch persists a shorter replacement without restoring the old solution', (tester) async {
    final archive = _DelayedArchive();
    final prior = _branch(_board('B'));
    final longer = applyEduBoardPatches(prior, [
      EduBoardAppendStepPatch(
        columnId: prior.columns.last.id,
        steps: const [EduBoardStepDraft(id: 's3', body: 'Third step')],
      ),
    ]).doc;
    archive.boards['B'] = EduBoardSnapshot.fromDoc(longer, inkJson: _stroke(200), revealedCount: 3);
    await tester.pumpWidget(_page(_board('A'), archive));
    await tester.pumpAndSettle();
    final replacement = encodeEduBoard(prior).replaceFirst('Second step', 'New solution');
    final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
    dock.onBoardUpdated!('```dsh-board\n$replacement\n```');
    await tester.pump();
    archive.loadB.complete();
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas.doc.id, 'B');
    expect(canvas.layout.steps, hasLength(1));
    expect(canvas.ink.strokes.single.points.first.dx, 200);
    expect(archive.liveWrites, [false, true]);
    expect(archive.boards['B']!.parseBoardDoc()!.steps.last.body, 'New solution');
    expect(archive.boards['B']!.revealedCount, 1);
  });

  testWidgets('restore bounds legacy excess progress by the saved content', (tester) async {
    final archive = _DelayedArchive();
    final base = _board('A');
    archive.boards['A'] = EduBoardSnapshot.fromDoc(base).copyWith(stepCount: 2, revealedCount: 2);
    await tester.pumpWidget(_page(_branch(base), archive));
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas.layout.steps, hasLength(1));
    expect(archive.boards['A']!.revealedCount, 1);
  });

  testWidgets('a pending restore cannot unlock a same-ID voice replacement or lose its ink', (tester) async {
    final archive = _DelayedArchive();
    final prior = _branch(_board('B'));
    archive.boards['B'] = EduBoardSnapshot.fromDoc(prior, inkJson: _stroke(200), revealedCount: 2);
    await tester.pumpWidget(_page(prior, archive));
    await tester.pumpAndSettle();
    final replacement = encodeEduBoard(prior).replaceFirst('Second step', 'Different solution');
    final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
    dock.onBoardUpdated!('```dsh-board\n$replacement\n```');
    await tester.pump();
    archive.loadB.complete();
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas.doc.steps.last.body, 'Different solution');
    expect(canvas.layout.steps, hasLength(1));
    expect(canvas.ink.strokes.single.points.first.dx, 200);
    expect(archive.boards['B']!.revealedCount, 1);
    expect(archive.liveWrites, [true]);
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(archive.progressSource, same(canvas.doc));
  });

  testWidgets('an embedded stream commits its final document without losing previous ink', (tester) async {
    final archive = _DelayedArchive();
    final expanded = _branch(_board('A'));
    await tester.pumpWidget(_page(expanded, archive, streaming: true));
    await tester.pumpAndSettle();
    expect(archive.boards['A']!.stepCount, 1);
    await tester.pumpWidget(_page(expanded, archive));
    await tester.pumpAndSettle();
    expect(archive.liveWrites, [true]);
    expect(archive.boards['A']!.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    expect(archive.boards['A']!.inkJson, _stroke(10));
  });
}
