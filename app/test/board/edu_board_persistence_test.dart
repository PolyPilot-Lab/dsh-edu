import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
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
  Future<EduBoardSnapshot?> updateInk(
    String id,
    String inkJson,
    int strokeCount, {
    Map<String, double> inkCardHeights = const {},
  }) async {
    if (id == 'A') {
      await saveA.future;
      return null; // Exercise the deferred saveSnapshot fallback.
    }
    return boards[id] = boards[id]!.copyWith(
      inkJson: inkJson,
      inkStrokeCount: strokeCount,
      inkCardHeights: inkCardHeights,
    );
  }
}

Widget _page(EduBoardDoc doc, EduBoardArchive archive, {bool streaming = false, bool withVision = false}) =>
    ProviderScope(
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
          onSubmitInkVision: withVision ? (_, _) {} : null,
        ),
      ),
    );

EduBoardDoc _fourColumns() => parseEduBoard(
  jsonEncode({
    'id': 'four-columns',
    'title': 'Four columns',
    'reveal': 'all',
    'columns': [
      for (var i = 1; i <= 4; i++)
        {
          'steps': [
            {'id': 's$i', 'title': 'Card $i', 'body': 'Content $i'},
          ],
        },
    ],
  }),
)!;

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
      archive.updateInk('A', _stroke(20), 1, inkCardHeights: const {'s1': 322.0}),
      archive.saveDocument(EduBoardSnapshot.fromDoc(expanded, rawBoardJson: _source('A'))),
      archive.updateRevealedCount('A', 2),
    ]);
    await archive.saveDocument(original); // Reopening the initial chat card must not truncate a later branch.
    final reopened = (await archive.loadSnapshot('A'))!;
    expect(reopened.sessionId, 'session');
    expect(reopened.inkJson, _stroke(20));
    expect(EduBoardLayout.compute(reopened.parseBoardDoc()!).steps['s1']!.rect.height, 322);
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

  test('a cancelled erase follows the moved card while ink in the margin stays put', () {
    const before = Rect.fromLTWH(32, 200, 380, 120);
    const after = Rect.fromLTWH(32, 396, 380, 120);
    const dot = Offset(72, 204);
    const margin = Offset(420, 204);
    final ink = EduInkController()
      ..placeCards({'s2': before})
      ..begin(dot, EduBoardTool.bluePen, 1)
      ..end()
      ..begin(margin, EduBoardTool.bluePen, 1)
      ..end()
      ..begin(dot, EduBoardTool.eraser, 1);
    expect(ink.strokes.single.points.single, margin);
    ink
      ..placeCards({'s2': after})
      ..cancel();
    expect(ink.strokes.first.points.single, const Offset(72, 400));
    expect(ink.strokes.last.points.single, margin);
    final restored = EduInkController()
      ..loadJson(ink.encodeJson())
      ..placeCards({'s2': before});
    expect(restored.strokes.first.points.single, dot);
    expect(restored.strokes.last.points.single, margin);
  });

  testWidgets('legacy 428-pitch ink at the right edge of column three stays on its card', (tester) async {
    final doc = _fourColumns();
    final archive = _DelayedArchive();
    final saved = archive.boards[doc.id] = EduBoardSnapshot.fromDoc(
      doc,
      inkJson: '[{"c":"red","w":3.2,"p":[1264,86]}]',
    );
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    final point = canvas.ink.strokes.single.points.single;
    expect(point, const Offset(1264, 86));
    expect(point - canvas.layout.steps['s3']!.rect.topLeft, const Offset(376, 28));
    final restored = saved.parseBoardDoc()!;
    final strokes = saved.decodeInkStrokes();
    expect(exportBoardToMarkdown(restored, strokes: strokes), contains('第 3 步「Card 3」：** 1 笔'));
    final html = exportBoardToHtml(restored, strokes: strokes);
    expect(html, contains('第 3 步「Card 3」：</strong>1 笔'));
    expect(html, contains('<circle cx="1264" cy="86"'));
  });

  testWidgets('scratchpad reflow keeps annotations on step two through history, export and reopen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(tester.view.reset);
    final doc = parseEduBoard('''
{"id":"reflow","reveal":"all","steps":[
  {"id":"s1","title":"First","body":"Problem","scratchpad":true},
  {"id":"s2","title":"Second","body":"Result"}
]}
''')!;
    final archive = _DelayedArchive();
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    Offset origin() => canvas().layout.steps['s2']!.rect.topLeft;
    Future<void> toggle() async {
      await tester.tap(find.byKey(const ValueKey('scratchpad-toggle-s1')));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(_page(doc, archive, withVision: true));
    await tester.pumpAndSettle();
    final collapsed = origin();
    const local = Offset(40, 4);
    final ink = canvas().ink
      ..begin(collapsed + local, EduBoardTool.bluePen, 1)
      ..end();
    canvas().onInkCommitted();
    await tester.pumpAndSettle();
    ink
      ..begin(collapsed + const Offset(60, 24), EduBoardTool.redPen, 1, shape: EduStrokeShape.arrow)
      ..move(collapsed + const Offset(140, 24))
      ..end();
    final arrow = ink.strokes.last;
    expect(ink.undo(), isTrue);
    await toggle();
    final expanded = origin();
    final delta = expanded - collapsed;
    expect(delta.dy, isPositive);
    expect(ink.strokes.single.points.single, expanded + local);
    expect(ink.redo(), isTrue);
    expect(ink.strokes.last.points, arrow.points.map((p) => p + delta));
    expect(ink.strokes.last.extras, [for (final wing in arrow.extras) wing.map((p) => p + delta)]);
    expect(ink.strokes.last.bounds, rectMoreOrLessEquals(arrow.bounds.shift(delta)));
    expect(ink.strokes.last.pressures, arrow.pressures);
    expect(ink.undo(), isTrue);
    expect(ink.strokes.single.points.single, expanded + local);
    canvas().onInkCommitted();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    final saved = EduBoardSnapshot.fromJson(jsonDecode(jsonEncode(archive.boards[doc.id]!.toJson())))!;
    final reopened = saved.parseBoardDoc()!;
    final strokes = saved.decodeInkStrokes();
    expect(EduBoardLayout.compute(reopened).steps['s2']!.rect.topLeft, expanded);
    expect(strokes.single.points.single, expanded + local);
    final collapsedDoc = reopened.copyWith(inkCardHeights: {'s1': reopened.inkCardHeights['s1']! - delta.dy});
    final collapsedHtml = exportBoardToHtml(collapsedDoc, strokes: strokes);
    expect(collapsedHtml, contains('<circle cx="72" cy="${(collapsed.dy + local.dy).toInt()}"'));
    expect(exportBoardToMarkdown(reopened, strokes: strokes), contains('第 2 步「Second」：** 1 笔'));
    final html = exportBoardToHtml(reopened, strokes: strokes);
    expect(html, contains('第 2 步「Second」：</strong>1 笔'));
    expect(html, contains('<circle cx="72" cy="${(expanded.dy + local.dy).toInt()}"'));

    archive.boards[doc.id] = saved;
    await tester.pumpWidget(_page(reopened, archive, withVision: true));
    await tester.pumpAndSettle();
    expect(origin(), collapsed);
    expect(canvas().ink.strokes.single.points.single, collapsed + local);
    await toggle();
    expect(canvas().ink.strokes.single.points.single, expanded + local);
  });

  testWidgets('fourth-column edge ink stays on step four across resize, reopen and export', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 800);
    addTearDown(tester.view.reset);
    final doc = _fourColumns();
    final archive = _DelayedArchive();
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    final origin = canvas().layout.steps['s4']!.rect.topLeft;
    expect(origin.dx, 1316);
    expect(canvas().cameraListenable!.value.zoom, 1);
    const offset = Offset(4, 28);
    canvas().ink
      ..begin(origin + offset, EduBoardTool.bluePen, 1)
      ..end();
    canvas().onInkCommitted();
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(390, 1000);
    await tester.pumpAndSettle();
    expect(canvas().layout.steps['s4']!.rect.topLeft, origin);
    expect(canvas().cameraListenable!.value.zoom, EduBoardCamera.baseZoomFor(tester.view.physicalSize));
    await tester.pumpWidget(const SizedBox.shrink());
    final saved = archive.boards[doc.id]!;
    final reopened = saved.parseBoardDoc()!;
    await tester.pumpWidget(_page(reopened, archive));
    await tester.pumpAndSettle();
    expect(canvas().ink.strokes.single.points.single - canvas().layout.steps['s4']!.rect.topLeft, offset);
    final strokes = saved.decodeInkStrokes();
    final md = exportBoardToMarkdown(reopened, strokes: strokes);
    final html = exportBoardToHtml(reopened, strokes: strokes);
    expect(md, contains('第 4 步「Card 4」：** 1 笔'));
    expect(html, contains('第 4 步「Card 4」：</strong>1 笔'));
    expect(html, contains('<rect x="1316" y="58"'));
    expect(html, contains('<circle cx="1320" cy="86"'));
  });

  for (final tallFirst in [true, false]) {
    testWidgets('resize and reopen retain continuation ink and following columns (tall first: $tallFirst)', (
      tester,
    ) async {
      const tall = Size(1600, 1600);
      const short = Size(760, 600);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = tallFirst ? tall : short;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(
        jsonEncode({
          'id': 'continuation',
          'title': 'Continuation',
          'reveal': 'all',
          'columns': [
            {
              'steps': [
                for (var i = 1; i <= 20; i++) {'id': 's$i', 'title': 'Card $i', 'body': 'Content $i'},
              ],
            },
            {
              'steps': [
                {'id': 'end', 'body': 'Conclusion'},
              ],
            },
          ],
        }),
      )!;
      final archive = _DelayedArchive();
      EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      await tester.pumpWidget(_page(doc, archive));
      await tester.pumpAndSettle();
      final layout = canvas().layout;
      expect(layout.columns[1].isContinuation, isTrue);
      final placed = layout.steps.values.where((s) => s.visualColumn == 1).elementAt(1);
      final id = placed.step.id;
      final point = placed.rect.topLeft + const Offset(4, 4);
      canvas().ink
        ..begin(point, EduBoardTool.bluePen, 1)
        ..end();
      canvas().onInkCommitted();
      await tester.pumpAndSettle();
      tester.view.physicalSize = tallFirst ? short : tall;
      await tester.pumpAndSettle();
      expect(canvas().layout.steps[id]!.rect.topLeft, placed.rect.topLeft);
      await tester.pumpWidget(const SizedBox.shrink());
      final saved = EduBoardSnapshot.fromJson(jsonDecode(jsonEncode(archive.boards[doc.id]!.toJson())))!;
      final reopened = saved.parseBoardDoc()!;
      archive.boards[doc.id] = saved;
      await tester.pumpWidget(_page(doc, archive));
      await tester.pumpAndSettle();
      expect(canvas().layout.steps[id]!.rect.topLeft, placed.rect.topLeft);
      expect(canvas().layout.steps['end']!.rect.topLeft, layout.steps['end']!.rect.topLeft);
      expect(canvas().ink.strokes.single.points.single, point);
      final exported = EduBoardLayout.compute(reopened);
      expect(exported.steps[id]!.rect.topLeft, placed.rect.topLeft);
      final md = exportBoardToMarkdown(reopened, strokes: saved.decodeInkStrokes());
      expect(md, contains('「${placed.step.title}」：** 1 笔'));
    });
  }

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
