import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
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
  final documentWrites = <bool>[];
  final loadB = Completer<void>();
  final saveA = Completer<void>();
  EduBoardDoc? progressSource;

  @override
  Future<EduBoardSnapshot?> updateRevealedCount(
    String id,
    int count, {
    String? sessionId,
    EduBoardDoc? source,
  }) async {
    progressSource = source;
    return boards[id];
  }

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
    return boards[doc.id] = doc.copyWith(
      inkJson: old?.inkJson,
      inkStrokeCount: old?.inkStrokeCount,
      inkCardHeights: old?.inkCardHeights,
    );
  }

  @override
  Future<EduBoardSnapshot> saveSnapshot(EduBoardSnapshot doc) async => boards[doc.id] = doc;

  @override
  Future<EduBoardSnapshot?> updateInk(
    String id,
    String inkJson,
    int strokeCount, {
    String? sessionId,
    Map<String, double> inkCardHeights = const {},
    EduBoardSnapshot Function()? createIfMissing,
  }) async {
    if (id == 'A') await saveA.future;
    final previous = boards[id] ?? createIfMissing?.call();
    if (previous == null) return null;
    return boards[id] = previous.copyWith(
      inkJson: inkJson,
      inkStrokeCount: strokeCount,
      inkCardHeights: inkCardHeights,
    );
  }
}

class _SessionArchive extends EduBoardArchive {
  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async =>
      EduBoardSnapshot.fromDoc(_board(id), sessionId: sessionId, inkJson: _stroke(sessionId == 'left' ? 10 : 20));

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async => null;
}

Widget _page(
  EduBoardDoc doc,
  EduBoardArchive archive, {
  bool streaming = false,
  bool embedded = false,
  bool withVision = false,
  EduBoardStudy? study,
}) => ProviderScope(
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
      embedded: embedded,
      onSubmitInkVision: withVision ? (_, _) {} : null,
      study: study,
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

(EduBoardSnapshot, EduBoardDoc, EduBoardDoc) _legacyAppend({String? rowId}) {
  const raw = '{"id":"board","ledgerKey":"math/1","steps":[{"id":"base","body":"Problem"}]}';
  final old = EduBoardSnapshot.fromJson({
    'id': 'board',
    'ledgerKey': 'math/1',
    'rawBoardJson': raw,
    'stepCount': 2,
    'updatedAt': '2026-01-02T03:04:05Z',
  })!;
  final base = rowId == null
      ? parseEduBoard(raw)!
      : parseEduBoard(raw.replaceFirst('"id":"board",', ''), fallbackId: rowId, legacyFallbackId: old.id)!;
  final replay = applyEduBoardPatches(
    base,
    EduBoardPatchOp.parseList({
      'op': 'append_step',
      'step': {
        'closedBook': {'stem': '1+1=?', 'expectedAnswer': '2'},
      },
    }),
  ).doc;
  return (old, base, replay);
}

class _RetestArchive extends EduBoardArchive {
  final rows = <(String, String?), EduBoardSnapshot>{};

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async => rows[(id, sessionId)];

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async =>
      rows[(doc.id, doc.sessionId)] = doc;
}

Widget _studyPage(EduBoardDoc doc, EduBoardArchive archive, String sessionId, GuestFs? fs) => ProviderScope(
  overrides: [guestFsProvider.overrideWith((ref) async => fs)],
  child: Builder(
    builder: (context) => _page(
      doc,
      archive,
      study: EduBoardStudy(ProviderScope.containerOf(context, listen: false), sessionId),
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
      archive.updateInk('A', _stroke(20), 1, sessionId: 'session', inkCardHeights: const {'s1': 322.0}),
      archive.saveDocument(EduBoardSnapshot.fromDoc(expanded, rawBoardJson: _source('A'), sessionId: 'session')),
      archive.updateRevealedCount('A', 2, sessionId: 'session', source: expanded),
    ]);
    await archive.saveDocument(original); // Reopening the initial chat card must not truncate a later branch.
    final reopened = (await archive.loadSnapshot('A', sessionId: 'session'))!;
    expect(reopened.sessionId, 'session');
    expect(reopened.sourceDigest, EduBoardSnapshot.fromDoc(base, rawBoardJson: _source('A')).sourceDigest);
    expect(await archive.loadSnapshot('A'), isNull);
    expect(reopened.inkJson, _stroke(20));
    expect(EduBoardLayout.compute(reopened.parseBoardDoc()!).steps['s1']!.rect.height, 322);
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

  test('repairing a legacy count cannot invent patch history for a new anonymous retest', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-count-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final (old, _, replay) = _legacyAppend();
    final original = old.copyWith(stepCount: 0, sessionId: 'A', inkJson: _stroke(10), inkStrokeCount: 1);
    await archive.saveSnapshot(original);
    final migrated = await archive.migrateLegacyInk(
      original.id,
      sessionId: 'A',
      legacyReveal: 1,
      stepCount: replay.steps.length,
      rawBoardJson: EduBoardSnapshot.fromDoc(replay).rawBoardJson,
    );
    expect(migrated!.retestHistoryFor(replay, sessionId: 'A'), isNull);
    expect(migrated.stepCount, 1);
    expect(migrated.inkJson, original.inkJson);
    expect(migrated.revealedCount, 1);
    expect((await archive.listSnapshots()).single.stepCount, 1);
  });

  test('reopening the same board repairs the shelf after legacy preferences have been cleared', () async {
    final root = await Directory.systemTemp.createTemp('board-reopen-count-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final board = _branch(_board('A'));
    final original = EduBoardSnapshot.fromDoc(board, inkJson: _stroke(10), revealedCount: 2);
    await archive.saveSnapshot(original.copyWith(stepCount: 0));
    final reopened = EduBoardSnapshot.fromDoc(board);
    await archive.saveDocument(reopened);
    expect(await archive.loadSnapshot('A'), original);
    expect((await archive.listSnapshots()).single.stepCount, 2);
    expect(await archive.saveDocument(reopened), isNull);
  });

  test('a shorter legacy card cannot reduce the stored board count during migration', () async {
    final root = await Directory.systemTemp.createTemp('board-migrate-count-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final board = _branch(_board('A'));
    final original = EduBoardSnapshot.fromDoc(board, inkJson: _stroke(10), revealedCount: 2);
    await archive.saveSnapshot(original.copyWith(stepCount: 0));
    await archive.migrateLegacyInk('A', legacyReveal: 1, stepCount: 1);
    final saved = (await archive.loadSnapshot('A'))!;
    expect(saved.stepCount, 2);
    expect(saved.revealedCount, 2);
    expect(saved.inkJson, original.inkJson);
    expect((await archive.listSnapshots()).single.stepCount, 2);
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

  for (final patched in [false, true]) {
    test('a longer chat replay (patched: $patched) cannot roll back a shorter voice edit, but new steps still append', () async {
      final root = await Directory.systemTemp.createTemp('dsh-board-voice-replay-');
      addTearDown(() => root.delete(recursive: true));
      final archive = EduBoardArchive(rootDir: () async => root);
      final original = _branch(_board('A'));
      final raw = patched ? _source('A') : encodeEduBoard(original);
      final card = EduBoardSnapshot.fromDoc(original, rawBoardJson: raw, inkJson: _stroke(20));
      final voice = parseEduBoard(_source('A').replaceFirst('Problem A', 'New solution'))!;
      await archive.saveDocument(card);
      await archive.saveDocument(EduBoardSnapshot.fromDoc(voice), liveUpdate: true);
      final reopened = EduBoardArchive(rootDir: () async => root);
      await reopened.updateRevealedCount('A', 1);
      expect(await reopened.saveDocument(card), isNull);
      expect(await reopened.saveDocument(EduBoardSnapshot.fromDoc(original)), isNull);
      final saved = (await reopened.loadSnapshot('A'))!;
      expect(saved.parseBoardDoc()!.steps.single.body, 'New solution');
      expect(saved.inkJson, _stroke(20));
      final appended = await reopened.saveDocument(EduBoardSnapshot.fromDoc(_branch(voice)));
      expect(appended!.stepCount, 2);
      expect(appended.parseBoardDoc()!.steps.first.body, 'New solution');
    });
  }

  for (final withFence in [false, true]) {
    test('consecutive voice corrections reject every prior resolved replay (fence: $withFence)', () async {
      final root = await Directory.systemTemp.createTemp('dsh-board-repeat-');
      addTearDown(() => root.delete(recursive: true));
      final archive = EduBoardArchive(rootDir: () async => root);
      final two = _branch(_board('A'));
      final three = applyEduBoardPatches(two, const [
        EduBoardAppendStepPatch(columnId: 'alternative', steps: [EduBoardStepDraft(id: 's3', body: 'Third')]),
      ]).doc;
      expect(three.steps, hasLength(3));
      final before = EduBoardSnapshot.fromDoc(three, rawBoardJson: withFence ? _source('A') : null);
      final intermediate = EduBoardSnapshot.fromDoc(two);
      final latest = parseEduBoard(_source('A').replaceFirst('Problem A', 'Corrected'))!;
      await archive.saveDocument(before);
      await archive.saveDocument(intermediate, liveUpdate: true);
      await archive.saveDocument(EduBoardSnapshot.fromDoc(latest), liveUpdate: true);
      final reopened = EduBoardArchive(rootDir: () async => root);
      expect(await reopened.saveDocument(before), isNull);
      expect(await reopened.saveDocument(intermediate), isNull);
      expect((await reopened.loadSnapshot('A'))!.parseBoardDoc()!.steps.single.body, 'Corrected');
      expect(await reopened.saveDocument(EduBoardSnapshot.fromDoc(_branch(latest))), isNotNull);
    });
  }

  test('a passive title correction keeps zero progress and an empty preview', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-title-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final raw = _source('A');
    final corrected = raw.replaceFirst('Board A', 'Corrected title');
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(_board('A'), rawBoardJson: raw, revealedCount: 0));
    final result = await archive.saveDocument(EduBoardSnapshot.fromDoc(parseEduBoard(corrected)!, rawBoardJson: corrected));
    expect(result!.title, 'Corrected title');
    expect(result.revealedCount, 0);
    expect((await archive.listSnapshots()).single.summary, isNull);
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
    final stale = await archive.updateRevealedCount(doc.id, 2, sessionId: 'right', source: doc);
    expect(stale!.sessionId, 'right');
    expect(stale.revealedCount, 1); // The shorter source cannot authorize this session's extra step.
    await Future.wait([
      archive.updateInk(doc.id, _stroke(20), 1, sessionId: 'right', inkCardHeights: const {'s1': 230}),
      archive.updateRevealedCount(doc.id, 2, sessionId: 'right'),
      archive.updateInk(doc.id, _stroke(30), 1, sessionId: 'left'),
    ]);
    expect((await archive.listSnapshots()).map((s) => s.sessionId), unorderedEquals(['left', 'right']));
    await File('${root.path}/index.json').delete();
    final rebuilt = {for (final s in await archive.listSnapshots(includePayload: true)) s.sessionId: s};
    expect(rebuilt['left']!.inkCardHeights, isEmpty);
    expect(rebuilt['right']!.inkCardHeights, {'s1': 230});
    expect(rebuilt['left']!.inkJson, _stroke(30));
    expect(rebuilt['left']!.revealedCount, 1);
    expect(rebuilt['right']!.inkJson, _stroke(20));
    expect(rebuilt['right']!.revealedCount, 2);
    expect(await archive.deleteSnapshot(doc.id, sessionId: 'left'), isTrue);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'left'), isNull);
    expect(await archive.loadSnapshot(doc.id, sessionId: 'right'), rebuilt['right']);
    expect((await archive.listSnapshots()).single.sessionId, 'right');
  });

  test('same board and session on different hosts never claim each other or the unowned archive', () async {
    final support = await Directory.systemTemp.createTemp('edu-host-board-');
    addTearDown(() => support.delete(recursive: true));
    final container = ProviderContainer(
      overrides: [eduBoardSupportDirectoryProvider.overrideWithValue(() async => support)],
    );
    addTearDown(container.dispose);
    final host = container.read(activeHostProvider.notifier);
    await host.ready;
    final doc = _branch(_board('same'));
    final first = EduBoardSnapshot.fromDoc(doc, sessionId: 'chat', inkJson: _stroke(10), revealedCount: 1);
    final legacy = EduBoardArchive(rootDir: () async => Directory('${support.path}/edu_boards'));
    await legacy.saveSnapshot(first);
    await EduBoardStore.saveInk(doc.id, _stroke(5), sessionId: 'chat');
    await EduBoardStore.saveRevealedCount(doc.id, 5, sessionId: 'chat');
    EduBoardArchive archive() => container.read(eduBoardArchiveProvider);
    expect(await archive().listSnapshots(), isEmpty);
    expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat', hostScope: archive().hostScope), isNull);
    const address = 'private.example/teacher';
    host.select(const HostRef.ssh(address));
    final ssh = archive();
    final sessionless = EduBoardSnapshot.fromDoc(doc, inkJson: _stroke(50), revealedCount: 2);
    await ssh.saveSnapshot(sessionless);
    await ssh.saveSnapshot(first);
    await EduBoardStore.saveInk(doc.id, _stroke(10), sessionId: 'chat', hostScope: ssh.hostScope);
    await EduBoardStore.saveRevealedCount(doc.id, 1, sessionId: 'chat', hostScope: ssh.hostScope);
    container.read(eduBoardSplitOpenProvider.notifier).openWith(doc: doc, archivedSnapshot: first, sessionId: 'chat');
    host.select(const HostRef.relay(address));
    expect(container.read(eduBoardSplitOpenProvider), isFalse);
    expect(container.read(eduBoardSplitRequestProvider), isNull);
    final relay = archive();
    expect(await relay.loadSnapshot(doc.id, sessionId: 'chat'), isNull);
    expect(await relay.loadSnapshot(doc.id), isNull);
    expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat', hostScope: relay.hostScope), isNull);
    expect(await EduBoardStore.loadRevealedCount(doc.id, sessionId: 'chat', hostScope: relay.hostScope), isNull);
    final second = first.copyWith(inkJson: _stroke(20), revealedCount: 2);
    await relay.saveSnapshot(second);
    await EduBoardStore.saveInk(doc.id, '[]', sessionId: 'chat', hostScope: relay.hostScope);
    await EduBoardStore.saveRevealedCount(doc.id, 2, sessionId: 'chat', hostScope: relay.hostScope);
    host.select(const HostRef.ssh(address));
    expect(await archive().loadSnapshot(doc.id, sessionId: 'chat'), first);
    expect(await archive().loadSnapshot(doc.id), sessionless);
    expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat', hostScope: archive().hostScope), _stroke(10));
    expect(await EduBoardStore.loadRevealedCount(doc.id, sessionId: 'chat', hostScope: archive().hostScope), 1);
    expect(await relay.loadSnapshot(doc.id, sessionId: 'chat'), second);
    expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat'), _stroke(5));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('edu_board.')).join(), isNot(contains('private.example')));
    await for (final entry in support.list(recursive: true)) {
      expect(entry.path, isNot(contains('private.example')));
      if (entry is File) expect(await entry.readAsString(), isNot(contains('private.example')));
    }
  });

  test('editing a saved SSH destination retires pinned boards, archive data and fallback ink together', () async {
    final support = await Directory.systemTemp.createTemp('edu-ssh-');
    addTearDown(() => support.delete(recursive: true));
    final container = ProviderContainer(
      overrides: [eduBoardSupportDirectoryProvider.overrideWithValue(() async => support)],
    );
    addTearDown(container.dispose);
    const ssh = SshHostConfig(id: 'school', name: 'Lab', host: 'private.example', user: 'teacher');
    final hosts = container.read(hostsProvider.notifier);
    await hosts.saveSsh(ssh);
    container.read(activeHostProvider.notifier).select(const HostRef.ssh('school'));
    EduBoardArchive archive() => container.read(eduBoardArchiveProvider);
    final original = archive();
    final doc = _board('same');
    final snapshot = EduBoardSnapshot.fromDoc(doc, sessionId: 'chat', inkJson: _stroke(10));
    await original.saveSnapshot(snapshot);
    await EduBoardStore.saveInk(doc.id, _stroke(10), sessionId: 'chat', hostScope: original.hostScope);
    await EduBoardStore.saveRevealedCount(doc.id, 1, sessionId: 'chat', hostScope: original.hostScope);
    container.read(eduBoardSplitOpenProvider.notifier).openWith(doc: doc, archivedSnapshot: snapshot, sessionId: 'chat');
    await hosts.saveSsh(ssh.copyWith(name: 'Renamed'));
    expect(archive(), same(original));
    expect(container.read(eduBoardSplitOpenProvider), isTrue);
    for (final other in [ssh.copyWith(host: 'second.example'), ssh.copyWith(port: 2222), ssh.copyWith(user: 'pupil')]) {
      await hosts.saveSsh(other);
      expect(container.read(eduBoardSplitRequestProvider), isNull);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      final current = archive();
      expect(await current.listSnapshots(), isEmpty);
      expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat', hostScope: current.hostScope), isNull);
      expect(await EduBoardStore.loadRevealedCount(doc.id, sessionId: 'chat', hostScope: current.hostScope), isNull);
      await current.saveSnapshot(snapshot.copyWith(inkJson: _stroke(20)));
      await EduBoardStore.saveInk(doc.id, _stroke(20), sessionId: 'chat', hostScope: current.hostScope);
    }
    await hosts.saveSsh(ssh);
    expect(await archive().loadSnapshot(doc.id, sessionId: 'chat'), snapshot);
    expect(await EduBoardStore.loadInk(doc.id, sessionId: 'chat', hostScope: archive().hostScope), _stroke(10));
    expect(await EduBoardStore.loadRevealedCount(doc.id, sessionId: 'chat', hostScope: archive().hostScope), 1);
    expect(archive().hostScope, matches(RegExp(r'^[0-9a-f]{64}$')));
    await for (final entry in support.list(recursive: true)) {
      expect(entry.path, isNot(contains(ssh.host)));
      if (entry is File) expect(await entry.readAsString(), isNot(contains(ssh.host)));
    }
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

  testWidgets('host change reloads fallback ink and reveal even with identical session and document', (tester) async {
    final doc = _branch(_board('shared')).copyWith(revealStepByStep: true);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final study = EduBoardStudy(container, 'chat');
    Element? previousCanvas;
    for (final (scope, dx, count) in [('one', 10.0, 2), ('two', 20.0, 1)]) {
      final archive = EduBoardArchive(hostScope: scope, rootDir: () async => throw const FileSystemException());
      await EduBoardStore.saveInk(doc.id, _stroke(dx), sessionId: 'chat', hostScope: scope);
      await EduBoardStore.saveRevealedCount(doc.id, count, sessionId: 'chat', hostScope: scope);
      await tester.pumpWidget(_page(doc, archive, embedded: true, study: study));
      await tester.pumpAndSettle();
      if (previousCanvas != null) expect(previousCanvas.mounted, isFalse);
      previousCanvas = tester.element(find.byType(EduBoardCanvas));
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvas.ink.strokes.single.points.first.dx, dx);
      expect(canvas.layout.steps, hasLength(count));
    }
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
    final originalCanvas = tester.state(find.byType(EduBoardCanvas));
    await tester.pumpWidget(_page(doc, archive, study: EduBoardStudy(container, 'left')));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(EduBoardCanvas)), same(originalCanvas));
    await tester.pumpWidget(_page(doc, archive, study: EduBoardStudy(container, 'right')));
    await tester.pumpAndSettle();
    expect(originalCanvas.mounted, isFalse);
    expect(canvas().ink.strokes.single.points.first.dx, 20);
    expect(canvas().ink.canUndo, isFalse);
  });

  testWidgets('embedded voice callbacks expire on session switch even when the board ID is reused', (tester) async {
    final archive = _SessionArchive();
    final doc = _branch(_board('shared')).copyWith(revealStepByStep: false);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Future<void> showSession(String owner) async {
      await tester.pumpWidget(_page(doc, archive, embedded: true, study: EduBoardStudy(container, owner)));
      await tester.pumpAndSettle();
    }

    final dockFinder = find.byType(EduBoardVoiceDock);
    EduBoardVoiceDock dock() => tester.widget<EduBoardVoiceDock>(dockFinder);
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    const focus = [EduBoardCue(id: 'voice-focus', kind: EduCueKind.focus, stepId: 's2')];
    final lateReply = '```dsh-board\n${_source('shared').replaceFirst('Board shared', 'Stale reply')}\n```';

    await showSession('left');
    final oldDock = dock();
    final oldState = tester.state(dockFinder);
    oldDock.onActiveChanged!(true);
    await showSession('left');
    expect(tester.state(dockFinder), same(oldState));
    await showSession('right');
    expect(oldState.mounted, isFalse);
    expect(dock().key, isNot(oldDock.key));
    expect(oldDock.contextBuilder(), isEmpty);
    oldDock.onCues(focus);
    await tester.pumpAndSettle();
    expect(canvas().activeStepId, 's1');
    oldDock.onBoardUpdated!(lateReply);
    await tester.pumpAndSettle();
    expect(canvas().doc, same(doc));
    expect(canvas().ink.strokes.single.points.first.dx, 20);

    dock().onCues(focus);
    await tester.pumpAndSettle();
    expect(canvas().activeStepId, 's2');
    await showSession('left');
    oldDock.onBoardUpdated!(lateReply);
    await tester.pumpAndSettle();
    expect(canvas().doc, same(doc));
    expect(canvas().ink.strokes.single.points.first.dx, 10);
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

  testWidgets('export keeps only ink anchored to visible cards and unassigned notes', (tester) async {
    final doc = _branch(_board('A'));
    final ink = EduInkController()
      ..placeCards({'s1': const Rect.fromLTWH(0, 0, 100, 100), 's2': const Rect.fromLTWH(200, 0, 100, 100)});
    for (final x in [30.0, 230.0, 430.0]) {
      ink
        ..begin(Offset(x, 30), EduBoardTool.bluePen, 1)
        ..end();
    }
    expect(ink.strokes.map((s) => s.cardId), ['s1', 's2', null]);
    final archive = _DelayedArchive();
    archive.boards['A'] = EduBoardSnapshot.fromDoc(doc, inkJson: ink.encodeJson(), revealedCount: 1);
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-export')));
    await tester.pumpAndSettle();
    expect(find.text('Board A · 1 步 · 2 笔手写批注'), findsOneWidget);
    expect(find.textContaining('3 笔手写批注'), findsNothing);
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

      await tester.pumpWidget(_studyPage(replay, archive, session, available ? fs : null));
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
    const raw =
        '{"id":"B","ledgerKey":"math/1","steps":['
        '{"id":"s1","closedBook":{"stem":"1+1=?"}},{"id":"s2","body":"Next"}]}';
    final old = EduBoardSnapshot.fromJson({
      'id': 'B',
      'ledgerKey': 'math/1',
      'rawBoardJson': raw,
      'stepCount': 2,
      'revealedCount': 2,
      'inkJson': _stroke(77),
      'inkStrokeCount': 1,
      'updatedAt': '2026-01-02T03:04:05Z',
    })!;
    final archive = _RetestArchive()..rows[(old.id, null)] = old;
    await writer.recordAssist(key: 'math/1', boardId: old.id, sessionId: 'A');
    await writer.recordView(key: 's1_retest', boardId: old.id, sessionId: 'A');
    final replay = parseEduBoard(raw)!;
    Future<void> open(String session, EduBoardDoc doc) async {
      await tester.pumpWidget(_studyPage(doc, archive, session, fs));
      await tester.pumpAndSettle();
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvas.ink.strokes, isEmpty);
      expect(canvas.layout.steps, hasLength(1));
      expect(archive.rows[(old.id, null)], old);
    }

    final unrelated = parseEduBoard(raw.replaceFirst('math/1', 'math/2'))!;
    await open('B', unrelated);
    expect(archive.rows[(old.id, 'B')]!.sessionId, 'B');
    final otherKey = unrelated.steps.first.closedBook!.variantKey;
    expect((await writer.recordIndependentPass(key: otherKey, variantOf: 'math/2', sessionId: 'B')).ok, isTrue);
    await open('C', replay);
    expect(archive.rows[(old.id, null)], old);
    await open('A', replay);
    final scoped = archive.rows[(old.id, 'A')]!;
    expect(scoped.sessionId, 'A');
    expect(scoped.rawBoardJson, encodeEduBoard(replay));
    expect(scoped.inkStrokeCount, 0);
    expect(scoped.revealedCount, 1);
    final key = replay.steps.first.closedBook!.variantKey;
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
      final (old, base, replay) = _legacyAppend();
      final archive = _RetestArchive();
      if (legacy) archive.rows[(old.id, null)] = old;
      await writer.recordAssist(key: 'math/1', boardId: old.id, sessionId: 'A');
      await writer.recordAssist(key: 'variant_1', boardId: old.id, sessionId: 'A');
      Future<void> show(EduBoardDoc doc) async {
        await tester.pumpWidget(_studyPage(doc, archive, 'A', fs));
        await tester.pumpAndSettle();
      }

      await show(base);
      final state = tester.state(find.byType(EduBoardPage));
      if (legacy) expect(archive.rows[(old.id, null)], old);
      await show(replay);
      expect(tester.state(find.byType(EduBoardPage)), same(state));
      if (legacy) expect(archive.rows[(old.id, null)], old);
      final scoped = archive.rows[(old.id, 'A')]!;
      expect(scoped.rawBoardJson, encodeEduBoard(replay));
      final key = scoped.parseBoardDoc()!.steps.last.closedBook!.variantKey;
      final result = await StudyLedgerLocalWriter.forFs(fs).recordIndependentPass(key: key, variantOf: 'math/1');
      if (legacy) {
        expect(result.blocked, 'assisted_attempt');
        expect(result.item?.sessionId, 'A');
      } else {
        expect(result.ok, isTrue);
      }
    });
  }

  testWidgets('a two-step replay in B cannot erase A’s sessionless variant_1 evidence for the same original', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('board-retest-owner-');
    addTearDown(() => root.deleteSync(recursive: true));
    final fs = GuestFs(root);
    final writer = StudyLedgerLocalWriter.forFs(fs);
    final (old, base, replay) = _legacyAppend();
    final archive = _RetestArchive()..rows[(old.id, null)] = old;
    await writer.recordAssist(key: base.effectiveLedgerKey, boardId: old.id, sessionId: 'A');
    await writer.recordView(key: 'variant_1', boardId: old.id, sessionId: 'A');

    final ordinary = applyEduBoardPatches(base, const [
      EduBoardAppendStepPatch(steps: [EduBoardStepDraft(id: 'plain', body: 'A different second step')]),
    ]).doc;
    expect(ordinary.steps, hasLength(old.stepCount));
    expect(ordinary.effectiveLedgerKey, replay.effectiveLedgerKey);
    await tester.pumpWidget(_studyPage(ordinary, archive, 'B', fs));
    await tester.pumpAndSettle();
    expect(archive.rows[(old.id, 'B')]!.rawBoardJson, encodeEduBoard(ordinary));
    expect(archive.rows[(old.id, null)], old);

    await tester.pumpWidget(_studyPage(replay, archive, 'A', fs));
    await tester.pumpAndSettle();
    expect(archive.rows[(old.id, null)], old);
    expect(archive.rows[(old.id, 'B')]!.rawBoardJson, encodeEduBoard(ordinary));
    final restored = archive.rows[(old.id, 'A')]!.parseBoardDoc()!;
    final result = await StudyLedgerLocalWriter.forFs(fs).recordIndependentPass(
      key: restored.steps.last.closedBook!.variantKey,
      variantOf: restored.effectiveLedgerKey,
      sessionId: 'A',
      boardId: old.id,
    );
    expect(result.blocked, 'assisted_attempt');
    expect(result.item?.seenAnswer, isTrue);
    expect(result.item?.sessionId, 'A');
  });

  testWidgets('message-keyed progress validates and updates under the old ID while the canvas uses the row ID', (
    tester,
  ) async {
    const raw = '{"title":"Replay","steps":[{"body":"One"},{"body":"Two"},{"body":"Three"}]}';
    final doc = parseEduBoard(raw, fallbackId: 'row', legacyFallbackId: 'B')!;
    final archive = _DelayedArchive();
    archive.boards['B'] = EduBoardSnapshot.fromDoc(doc.copyWith(id: 'B'), revealedCount: 2);
    archive.loadB.complete();
    await tester.pumpWidget(_page(doc, archive));
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas.doc.id, 'row');
    expect(canvas.layout.steps, hasLength(2));
    await tester.tap(find.byKey(const ValueKey('edu-board-reveal-all')));
    await tester.pumpAndSettle();
    expect(archive.progressSource?.id, 'B');
    expect(sharedEduBoardStepCount(archive.boards['B']!.parseBoardDoc(), archive.progressSource), 3);
    expect(archive.boards.containsKey('row'), isFalse);
  });

  const anonymous = '{"title":"Replay","steps":[{"body":"One"},{"body":"Two"},{"body":"Three"}]}';
  final draft = parseEduBoard(anonymous, fallbackId: 'row')!;
  final delivered = parseEduBoard(anonymous, fallbackId: 'row', legacyFallbackId: 'B')!;

  testWidgets('a row opened during streaming resolves its late message ID before writing', (tester) async {
    final archive = _DelayedArchive();
    archive.boards['B'] = EduBoardSnapshot.fromDoc(draft.copyWith(id: 'B'), inkJson: _stroke(76), revealedCount: 2);
    await tester.pumpWidget(_page(draft, archive, streaming: true));
    await tester.pumpAndSettle();
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas().ink.strokes, isEmpty);
    await tester.pumpWidget(_page(delivered, archive));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, isEmpty);
    expect(canvas().ink.inputEnabled, isFalse);
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(canvas().doc.id, 'row');
    expect(canvas().layout.steps, hasLength(2));
    expect(canvas().ink.strokes.single.points.first.dx, 76);
    expect(archive.documentWrites, [false]);
    expect(archive.boards.containsKey('row'), isFalse);
    await tester.tap(find.byKey(const ValueKey('edu-board-reveal-all')));
    await tester.pumpAndSettle();
    expect(archive.progressSource?.id, 'B');
  });

  testWidgets('a late message ID does not reload over a new stroke or its undo history', (tester) async {
    final archive = _DelayedArchive();
    archive.boards['row'] = EduBoardSnapshot.fromDoc(draft);
    await tester.pumpWidget(_page(draft, archive, streaming: true));
    await tester.pumpAndSettle();
    EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    canvas().ink
      ..begin(const Offset(35, 0), EduBoardTool.bluePen, 1)
      ..end();
    canvas().onInkCommitted();
    await tester.pumpWidget(_page(delivered, archive));
    await tester.pumpAndSettle();
    expect(canvas().ink.strokes.single.points.first.dx, 35);
    expect(canvas().ink.canUndo, isTrue);
    expect(archive.boards['row']!.decodeInkStrokes().single.points.first.dx, 35);
  });

  testWidgets('a voice replacement during a delayed alias read retains its authority and own reveal limit', (
    tester,
  ) async {
    final archive = _DelayedArchive();
    archive.boards['B'] = EduBoardSnapshot.fromDoc(draft.copyWith(id: 'B'), inkJson: _stroke(76), revealedCount: 3);
    await tester.pumpWidget(_page(draft, archive, streaming: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(delivered, archive));
    await tester.pumpAndSettle();
    final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
    final revision = encodeEduBoard(delivered).replaceFirst('Three', 'Changed');
    dock.onBoardUpdated!('```dsh-board\n$revision\n```');
    await tester.pump();
    archive.loadB.complete();
    await tester.pumpAndSettle();
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    expect(canvas.doc.steps.last.body, 'Changed');
    expect(canvas.layout.steps, hasLength(1));
    expect(canvas.ink.strokes.single.points.first.dx, 76);
    expect(archive.documentWrites, [true]);
    expect(archive.boards['B']!.parseBoardDoc()!.steps.last.body, 'Changed');
    expect(archive.boards.containsKey('row'), isFalse);
  });

  testWidgets('a sessionless message ID supplies only retest evidence for a late append on a new row', (tester) async {
    final root = Directory.systemTemp.createTempSync('board-retest-row-');
    addTearDown(() => root.deleteSync(recursive: true));
    final fs = GuestFs(root);
    final writer = StudyLedgerLocalWriter.forFs(fs);
    final (snapshot, base, replay) = _legacyAppend(rowId: 'A_m1.0');
    final old = snapshot.copyWith(inkJson: _stroke(77), inkStrokeCount: 1, revealedCount: 2);
    final archive = _RetestArchive()..rows[(old.id, null)] = old;
    await writer.recordAssist(key: base.effectiveLedgerKey, boardId: old.id, sessionId: 'A');
    await writer.recordView(key: 'variant_1', boardId: old.id, sessionId: 'A');
    for (final doc in [base, replay]) {
      await tester.pumpWidget(_studyPage(doc, archive, 'A', fs));
      await tester.pumpAndSettle();
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvas.doc.id, 'A_m1.0');
      expect(canvas.layout.steps, hasLength(1));
      expect(canvas.ink.strokes, isEmpty);
      expect(archive.rows[(old.id, null)], old);
    }
    expect(archive.rows[('A_m1.0', 'A')]!.stepCount, 2);
    final key = replay.steps.last.closedBook!.variantKey;
    final attempt = await writer.recordIndependentPass(key: key, variantOf: base.effectiveLedgerKey);
    expect(attempt.blocked, 'assisted_attempt');
    expect(attempt.item?.sessionId, 'A');
  });

  testWidgets('a delayed restore cannot overwrite a different session with the same board ID', (tester) async {
    final first = _DelayedArchive();
    final second = _DelayedArchive();
    final original = first.boards['B'];
    final doc = _board('B');
    await tester.pumpWidget(_studyPage(doc, first, 'one', null));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_studyPage(doc.copyWith(title: 'Session two'), second, 'two', null));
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

    expect(archive.documentWrites, [false]); // Restoring a chat card is not a replacement.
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
    expect(archive.documentWrites, [false, true]);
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
    expect(archive.documentWrites, [true]);
    await tester.tap(find.byKey(const ValueKey('edu-board-next')));
    await tester.pumpAndSettle();
    expect(archive.progressSource, same(canvas.doc));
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

  testWidgets('a stream receiving its final ID on completion can supersede a longer board', (tester) async {
    final archive = _DelayedArchive();
    archive.boards['B'] = EduBoardSnapshot.fromDoc(_branch(_board('B')), inkJson: _stroke(200), revealedCount: 2);
    await tester.pumpWidget(_page(_board('A'), archive, streaming: true));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, isEmpty);
    await tester.pumpWidget(_page(_board('B'), archive));
    await tester.pump();
    archive.loadB.complete();
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [true]);
    expect(archive.boards['B']!.stepCount, 1);
    expect(archive.boards['B']!.revealedCount, 1);
    expect(archive.boards['B']!.decodeInkStrokes().single.points.first.dx, 200);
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

  // Drive the widget clock between real filesystem completions.
  Future<void> pumpUntil(WidgetTester tester, bool Function() ready) async {
    final elapsed = Stopwatch()..start();
    while (!ready()) {
      if (elapsed.elapsed > const Duration(seconds: 5)) fail('Timed out waiting for the board archive');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
      await tester.pump();
    }
  }

  Future<T> disk<T>(WidgetTester tester, Future<T> operation) async {
    final done = Completer<T>();
    unawaited(operation.then(done.complete));
    await pumpUntil(tester, () => done.isCompleted);
    return done.future;
  }

  testWidgets('a first stroke racing stream completion keeps the delivered board and its branch', (tester) async {
    final root = Directory.systemTemp.createTempSync('dsh-board-first-stroke-');
    addTearDown(() => root.deleteSync(recursive: true));
    final gate = Completer<Directory>();
    var held = false;
    final archive = EduBoardArchive(rootDir: () async => held ? gate.future : root);
    final draft = _board('A');
    await tester.pumpWidget(_page(draft, archive, streaming: true));
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    await pumpUntil(tester, () => canvas.ink.inputEnabled);
    await tester.pumpAndSettle();
    held = true;
    canvas.ink
      ..begin(const Offset(35, 0), EduBoardTool.bluePen, 1)
      ..end();
    canvas.onInkCommitted();
    final delivered = _branch(draft);
    await tester.pumpWidget(_page(delivered, archive));
    await tester.pumpAndSettle();
    // Both the first stroke and the completed stream are waiting for disk.
    gate.complete(root);
    await tester.pump();
    await disk(tester, archive.listSnapshots());
    final saved = await disk(tester, archive.loadSnapshot('A'));
    expect(saved!.stepCount, 2);
    expect(saved.parseBoardDoc()!.branchLinks, delivered.branchLinks);
    expect(saved.decodeInkStrokes().single.points.first.dx, 35);
    expect((await disk(tester, archive.listSnapshots())).single.stepCount, 2);
  });

  test('deletion waits for older ink failures and leaves other sessions alone', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-ink-delete-order-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final doc = _board('A');
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(doc, sessionId: 'left'));
    final gate = Completer<Directory>();
    final slow = EduBoardArchive(rootDir: () => gate.future);
    final write = slow.persistInk(doc, _stroke(35), 1, archived: false, sessionId: 'left');
    final other = slow.persistInk(doc, _stroke(75), 1, archived: false, sessionId: 'right');
    final deletion = archive.deleteSnapshot('A', sessionId: 'left');
    await Future<void>.delayed(Duration.zero);
    gate.completeError(const FileSystemException());
    await Future.wait([write, other]);
    expect(await deletion, isTrue);
    expect(await EduBoardStore.loadInk('A', sessionId: 'left'), isNull);
    expect(await EduBoardStore.loadInk('A', sessionId: 'right'), _stroke(75));
  });

  testWidgets('deleting a first-stroke archive also retires its later failed edit', (tester) async {
    final root = Directory.systemTemp.createTempSync('dsh-board-first-ink-delete-');
    addTearDown(() => root.deleteSync(recursive: true));
    var unavailable = false;
    final archive = EduBoardArchive(
      hostScope: 'school',
      rootDir: () async {
        if (unavailable) throw const FileSystemException('unavailable');
        return root;
      },
    );
    final doc = _board('A');
    await tester.pumpWidget(_page(doc, archive, streaming: true));
    final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
    await pumpUntil(tester, () => canvas.ink.inputEnabled);
    void draw(double x) {
      canvas.ink
        ..begin(Offset(x, 0), EduBoardTool.bluePen, 1)
        ..end();
      canvas.onInkCommitted();
    }

    draw(10);
    expect((await disk(tester, archive.loadDocumentState(doc))).snapshot!.inkStrokeCount, 1);
    unavailable = true;
    draw(35);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(await EduBoardStore.loadInk('A', hostScope: 'school'), isNotNull);
    unavailable = false;
    expect(await disk(tester, archive.deleteSnapshot('A')), isTrue);
    final deleted = await disk(tester, archive.loadDocumentState(doc));
    expect(deleted.snapshot, isNull);
    expect(deleted.ink, isNull);
  });

  for (final clear in [false, true]) {
    testWidgets('a failed ink update wins over older archived strokes after reopening, clear=$clear', (tester) async {
      final root = Directory.systemTemp.createTempSync('dsh-board-ink-retry-');
      addTearDown(() => root.deleteSync(recursive: true));
      var unavailable = false;
      EduBoardArchive archive() => EduBoardArchive(
        hostScope: 'school',
        rootDir: () async {
          if (unavailable) throw const FileSystemException('unavailable');
          return root;
        },
      );
      final doc = _board('A');
      final original = EduBoardSnapshot.fromDoc(doc, inkJson: _stroke(10));
      await tester.runAsync(() => archive().saveSnapshot(original));
      EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      Future<void> open() async {
        await tester.pumpWidget(_page(doc, archive(), streaming: true));
        await pumpUntil(tester, () => canvas().ink.inputEnabled);
        await tester.pumpAndSettle();
      }

      await open();
      expect(canvas().ink.strokes, hasLength(1));
      if (clear) {
        canvas().ink.clearAll();
      } else {
        canvas().ink
          ..begin(const Offset(35, 0), EduBoardTool.bluePen, 1)
          ..end();
      }
      final expected = canvas().ink.encodeJson();
      unavailable = true;
      canvas().onInkCommitted();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      unavailable = false;
      expect((await disk(tester, archive().loadSnapshot('A')))!.inkJson, original.inkJson);
      await open();
      expect(canvas().ink.encodeJson(), expected);
      final restored = await disk(tester, archive().loadSnapshot('A'));
      expect(restored!.inkJson, expected);
      expect(restored.inkStrokeCount, clear ? 0 : 2);
      expect(await EduBoardStore.loadInk('A', hostScope: 'school'), isNull);
    });
  }

  test('pending edits respect the owner, board revision and intentional deletion', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-pending-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(hostScope: 'school', rootDir: () async => root);
    final failed = EduBoardArchive(hostScope: 'school', rootDir: () async => throw const FileSystemException());
    final doc = _board('A');
    final original = EduBoardSnapshot.fromDoc(doc, sessionId: 'chat', inkJson: _stroke(10));
    await archive.saveSnapshot(original);
    await failed.persistInk(doc, _stroke(35), 1, archived: true, sessionId: 'chat');
    expect(await EduBoardStore.loadInk('A', hostScope: 'school', sessionId: 'chat'), _stroke(35));
    expect(await EduBoardStore.loadInk('A', hostScope: 'other', sessionId: 'chat'), isNull);
    expect(await EduBoardStore.loadInk('A', hostScope: 'school', sessionId: 'other'), isNull);

    final alias = parseEduBoard('{"steps":[{"body":"Other lesson"}]}', fallbackId: 'new', legacyFallbackId: 'A')!;
    expect((await archive.loadDocumentState(alias, sessionId: 'chat')).id, 'new');
    expect(await archive.loadSnapshot('A', sessionId: 'chat'), original);
    final replacement = EduBoardSnapshot.fromDoc(
      alias.copyWith(id: 'A'),
      inkJson: _stroke(75),
      sessionId: 'chat',
      updatedAt: original.updatedAt,
    );
    await archive.saveSnapshot(replacement);
    expect((await archive.loadDocumentState(doc, sessionId: 'chat')).snapshot, replacement);
    await archive.deleteSnapshot('A', sessionId: 'chat');
    final deleted = await archive.loadDocumentState(doc, sessionId: 'chat');
    expect(deleted.snapshot, isNull);
    expect(deleted.ink, isNull);
  });

  test('an older preference or delayed disk failure cannot undo a newer successful edit', () async {
    final root = await Directory.systemTemp.createTemp('dsh-board-ink-order-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final doc = _board('A');
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(doc, inkJson: _stroke(10)));
    await EduBoardStore.saveInk('A', _stroke(5));
    expect((await archive.loadDocumentState(doc)).snapshot!.inkJson, _stroke(10));
    final blocked = Completer<Directory>();
    final slow = EduBoardArchive(rootDir: () => blocked.future);
    final older = slow.persistInk(doc, _stroke(35), 1, archived: true);
    final newer = archive.persistInk(doc, _stroke(80), 1, archived: true);
    await Future<void>.delayed(Duration.zero);
    blocked.completeError(const FileSystemException());
    await Future.wait([older, newer]);
    expect(await EduBoardStore.loadInk('A'), isNull);
    expect((await archive.loadDocumentState(doc)).snapshot!.inkJson, _stroke(80));
  });

  testWidgets('an embedded stream commits its final document without losing previous ink', (tester) async {
    final archive = _DelayedArchive();
    final expanded = _branch(_board('A'));
    await tester.pumpWidget(_page(expanded, archive, streaming: true));
    await tester.pumpAndSettle();
    expect(archive.boards['A']!.stepCount, 1);
    await tester.pumpWidget(_page(expanded, archive));
    await tester.pumpAndSettle();
    expect(archive.documentWrites, [true]);
    expect(archive.boards['A']!.parseBoardDoc()!.branchLinks, expanded.branchLinks);
    final original = EduBoardSnapshot.fromDoc(_board('A'), rawBoardJson: _source('A'));
    expect(archive.boards['A']!.sourceDigest, isNotNull);
    expect(archive.boards['A']!.sourceDigest, original.sourceDigest);
    expect(archive.boards['A']!.inkJson, _stroke(10));
  });
}
