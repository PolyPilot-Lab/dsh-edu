import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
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
  final documentWrites = <bool>[];
  final loadB = Completer<void>();
  final saveA = Completer<void>();

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async {
    if (id == 'B') await loadB.future;
    return boards[id];
  }

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async {
    documentWrites.add(liveUpdate);
    final old = boards[doc.id];
    if (old?.rawBoardJson == doc.rawBoardJson) return null;
    return boards[doc.id] = doc.copyWith(inkJson: old?.inkJson, inkStrokeCount: old?.inkStrokeCount);
  }

  @override
  Future<EduBoardSnapshot> saveSnapshot(EduBoardSnapshot doc) async => boards[doc.id] = doc;

  @override
  Future<EduBoardSnapshot?> updateInk(String id, String inkJson, int strokeCount, {String? sessionId}) async {
    if (id == 'A') {
      await saveA.future;
      return null; // Exercise the deferred saveSnapshot fallback.
    }
    return boards[id] = boards[id]!.copyWith(inkJson: inkJson, inkStrokeCount: strokeCount);
  }
}

class _SessionArchive extends EduBoardArchive {
  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async =>
      EduBoardSnapshot.fromDoc(_board(id), sessionId: sessionId, inkJson: _stroke(sessionId == 'left' ? 10 : 20));

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async => null;
}

Widget _page(EduBoardDoc doc, EduBoardArchive archive, {bool streaming = false, EduBoardStudy? study}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: EduBoardPage(doc: doc, rawBoardJson: _source(doc.id), archive: archive, isStreaming: streaming, study: study),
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
      archive.updateInk('A', _stroke(20), 1, sessionId: 'session'),
      archive.saveDocument(EduBoardSnapshot.fromDoc(expanded, rawBoardJson: _source('A'), sessionId: 'session')),
      archive.updateRevealedCount('A', 2, sessionId: 'session'),
    ]);
    await archive.saveDocument(original); // Reopening the initial chat card must not truncate a later branch.
    final reopened = (await archive.loadSnapshot('A', sessionId: 'session'))!;
    expect(reopened.sessionId, 'session');
    expect(reopened.inkJson, _stroke(20));
    expect(reopened.revealedCount, 2);
    expect(reopened.stepCount, 2);
    expect(reopened.parseBoardDoc()!.steps.last.body, 'Second step');
    expect(reopened.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    expect((await archive.listSnapshots()).single.stepCount, 2);
  });

  test('raw chat replays preserve same-length updates and still allow subsequent replacements', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-revisions-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final original = _board('A');
    final updated = applyEduBoardPatches(original, const [
      EduBoardUpdateStepPatch(stepId: 's1', body: 'Updated A'),
    ]).doc;
    final replaced = applyEduBoardPatches(updated, const [
      EduBoardReplaceStepPatch(stepId: 's1', step: EduBoardStepDraft(body: 'Revised A')),
    ]).doc;
    EduBoardSnapshot snapshot(EduBoardDoc doc) =>
        EduBoardSnapshot.fromDoc(doc, sessionId: 'session', rawBoardJson: _source('A'));

    expect(await archive.saveDocument(snapshot(original)), isNotNull);
    expect(await archive.saveDocument(snapshot(updated)), isNotNull);
    await archive.updateInk('A', _stroke(20), 1, sessionId: 'session');
    // An explicit split request can carry only the decoded document, without a fence.
    final replay = EduBoardSnapshot.fromDoc(original, sessionId: 'session');
    expect(await archive.saveDocument(replay), isNull);
    expect((await archive.loadSnapshot('A', sessionId: 'session'))!.parseBoardDoc()!.steps.single.body, 'Updated A');

    expect(await archive.saveDocument(snapshot(replaced)), isNotNull);
    final reopened = EduBoardArchive(rootDir: () async => root);
    expect(await reopened.saveDocument(snapshot(original)), isNull);
    final saved = (await reopened.loadSnapshot('A', sessionId: 'session'))!;
    expect(saved.parseBoardDoc()!.steps.single.body, 'Revised A');
    expect(saved.inkJson, _stroke(20));
  });

  test('an older full-screen card cannot undo edits from a different fence with the same ID', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-multiple-sources-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    EduBoardSnapshot card(String body) {
      final raw = _source('shared').replaceFirst('Problem shared', body);
      return EduBoardSnapshot.fromDoc(parseEduBoard(raw)!, rawBoardJson: raw, sessionId: 'session');
    }

    final a = card('A');
    final b = card('B');
    final edited = applyEduBoardPatches(b.parseBoardDoc()!, const [
      EduBoardUpdateStepPatch(stepId: 's1', body: 'B revised'),
    ]).doc;
    final revised = EduBoardSnapshot.fromDoc(edited, rawBoardJson: b.rawBoardJson, sessionId: 'session');
    expect(a.sourceDigest, isNotNull);
    expect(b.sourceDigest, isNotNull);
    expect(b.sourceDigest, isNot(a.sourceDigest));
    expect(revised.sourceDigest, b.sourceDigest);
    expect(await archive.saveDocument(a), isNotNull);
    expect(await archive.saveDocument(b), isNotNull);
    expect(await archive.saveDocument(revised), isNotNull);
    await archive.updateInk('shared', _stroke(20), 1, sessionId: 'session');

    final reopened = EduBoardArchive(rootDir: () async => root);
    expect(await reopened.saveDocument(card('A')), isNull);
    final splitReplay = EduBoardSnapshot.fromDoc(a.parseBoardDoc()!, sessionId: 'session');
    expect(splitReplay.sourceDigest, isNull);
    expect(await reopened.saveDocument(splitReplay), isNull);
    final saved = (await reopened.loadSnapshot('shared', sessionId: 'session'))!;
    expect(saved.parseBoardDoc()!.steps.single.body, 'B revised');
    expect(saved.sourceDigest, b.sourceDigest);
    expect(saved.inkJson, _stroke(20));

    // A completed live stream may intentionally replace a revision with another one-step board.
    final c = card('C');
    final next = (await reopened.saveDocument(c, liveUpdate: true))!;
    expect(next.rawBoardJson, c.rawBoardJson);
    expect(next.sourceDigest, c.sourceDigest);
    expect(next.inkJson, _stroke(20));
  });

  test('an original fence cannot overwrite a same-size legacy edit without stored provenance', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-legacy-revision-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final original = _board('A');
    final updated = applyEduBoardPatches(original, const [
      EduBoardUpdateStepPatch(stepId: 's1', body: 'Updated A'),
    ]).doc;
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(updated));
    expect(await archive.saveDocument(EduBoardSnapshot.fromDoc(original, rawBoardJson: _source('A'))), isNull);
    expect((await archive.loadSnapshot('A'))!.parseBoardDoc()!.steps.single.body, 'Updated A');
  });

  test('identical board IDs retain separate payloads, owner-only legacy access and index entries', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-owner-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final doc = _board('shared');
    final original = EduBoardSnapshot.fromDoc(doc, sessionId: 'left', inkJson: _stroke(10), revealedCount: 1);
    final dir = await Directory('${root.path}/boards').create();
    final legacy = File('${dir.path}/${EduBoardArchive.sanitizeBoardId(doc.id)}.json');
    await legacy.writeAsString(jsonEncode({'version': 1, 'snapshot': original.toJson()}));

    expect(await archive.loadSnapshot(doc.id), isNull);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'right'), isNull);
    expect(await archive.updateInk(doc.id, '[]', 0, sessionId: 'right'), isNull);
    expect(await archive.deleteSnapshot(doc.id, sessionId: 'right'), isFalse);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'left'), original);

    final other = await archive.saveDocument(EduBoardSnapshot.fromDoc(_branch(doc), sessionId: 'right'));
    expect(other!.inkJson, '[]');
    expect(other.shelfKey, isNot(original.shelfKey));
    await Future.wait([
      archive.updateInk(doc.id, _stroke(20), 1, sessionId: 'right'),
      archive.updateRevealedCount(doc.id, 2, sessionId: 'right'),
      archive.updateInk(doc.id, _stroke(30), 1, sessionId: 'left'),
    ]);
    expect((await archive.listSnapshots()).map((s) => s.sessionId), unorderedEquals(['left', 'right']));
    await File('${root.path}/index.json').delete();
    final rebuilt = {for (final s in await archive.listSnapshots(includePayload: true)) s.sessionId: s};
    expect(rebuilt['left']!.inkJson, _stroke(30));
    expect(rebuilt['left']!.revealedCount, 1);
    expect(rebuilt['right']!.inkJson, _stroke(20));
    expect(rebuilt['right']!.revealedCount, 2);
    expect(await archive.deleteSnapshot(doc.id, sessionId: 'left'), isTrue);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'left'), isNull);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'right'), rebuilt['right']);
    expect((await archive.listSnapshots()).single.sessionId, 'right');
  });

  test('legacy and scoped preference fallbacks cannot overwrite another conversation', () async {
    await EduBoardStore.saveInk('shared', _stroke(10));
    await EduBoardStore.saveRevealedCount('shared', 1);
    expect(await EduBoardStore.loadInk('shared', sessionId: 'left'), isNull);
    expect(await EduBoardStore.loadRevealedCount('shared', sessionId: 'left'), isNull);
    await EduBoardStore.saveInk('shared', _stroke(20), sessionId: 'left');
    await EduBoardStore.saveRevealedCount('shared', 2, sessionId: 'left');
    await EduBoardStore.saveInk('shared', '[]', sessionId: 'right');
    expect(await EduBoardStore.loadInk('shared', sessionId: 'right'), isNull);
    expect(await EduBoardStore.loadInk('shared', sessionId: 'left'), _stroke(20));
    expect(await EduBoardStore.loadRevealedCount('shared', sessionId: 'left'), 2);
    expect(await EduBoardStore.loadInk('shared'), _stroke(10));
    expect(await EduBoardStore.loadRevealedCount('shared'), 1);
  });

  testWidgets('switching session with the same embedded document reloads only that session’s ink', (tester) async {
    final archive = _SessionArchive();
    final doc = _board('shared');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    await tester.pumpWidget(_page(doc, archive, study: EduBoardStudy(container, 'left')));
    await tester.pumpAndSettle();
    expect(canvas().ink.strokes.single.points.first.dx, 10);
    await tester.pumpWidget(_page(doc, archive, study: EduBoardStudy(container, 'right')));
    await tester.pumpAndSettle();
    expect(canvas().ink.strokes.single.points.first.dx, 20);
    expect(canvas().ink.canUndo, isFalse);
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

  testWidgets('only the completed stream is authoritative when opening and updating the same card', (tester) async {
    final archive = _DelayedArchive();
    final doc = _board('B');
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [false]);
    await tester.pumpWidget(_page(doc, archive, streaming: true));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [false]);
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [false, true]);
  });

  testWidgets('a stream completing during restore retains its live write', (tester) async {
    final archive = _DelayedArchive();
    final doc = _board('B');
    await tester.pumpWidget(_page(doc, archive, streaming: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, isEmpty);
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [true]);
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
    final original = EduBoardSnapshot.fromDoc(_board('A'), rawBoardJson: _source('A'));
    expect(archive.boards['A']!.sourceDigest, isNotNull);
    expect(archive.boards['A']!.sourceDigest, original.sourceDigest);
    expect(archive.boards['A']!.inkJson, _stroke(10));
  });
}
