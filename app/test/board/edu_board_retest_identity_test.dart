import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_test/flutter_test.dart';

const _task = {
  'stem': 'Which number is even?',
  'options': ['2', '3'],
  'answer': 'hidden',
};

EduBoardDoc _board(String key, {String id = 'board', String? stepId = 's1', Map<String, Object?> task = _task}) =>
    parseEduBoardMap({
      'id': id,
      'ledgerKey': key,
      'steps': [
        {'id': ?stepId, 'closedBook': task},
      ],
    })!;

String _variant(EduBoardDoc board) => board.steps.last.closedBook!.variantKey;

void main() {
  test('v2.1.0 stored the anonymous source, not the step-local ledger key', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final writer = StudyLedgerLocalWriter.forFs(GuestFs(root));
    const raw = '{"id":"board","ledgerKey":"math/1","steps":[{"id":"s1","closedBook":{"stem":"1+1=?"}}]}';
    final old = EduBoardSnapshot.fromJson({
      'id': 'board',
      'ledgerKey': 'math/1',
      'rawBoardJson': raw,
      'stepCount': 1,
      'updatedAt': '2026-01-02T03:04:05Z',
    })!;
    await archive.saveSnapshot(old);
    await writer.recordAssist(key: 'math/1', boardId: 'board', sessionId: 'A');
    await writer.recordView(key: 's1_retest', boardId: 'board', sessionId: 'A');
    final replay = _board('math/1', stepId: 'moved', task: {'stem': '1+1=?'});
    final previous = (await archive.loadSnapshot('board'))!;
    final denied = await writer.preserveRetestHistory(previous.retestHistoryFor(replay, sessionId: 'B')!);
    expect(denied.ok, isFalse);
    expect(denied.blocked, 'retest_owner_mismatch');
    final history = previous.retestHistoryFor(replay, sessionId: 'A')!;
    expect(history.aliases, {'s1_retest': _variant(replay)});
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect((await writer.recordIndependentPass(key: _variant(replay))).blocked, 'assisted_attempt');
    expect((await writer.recordIndependentPass(key: _variant(_board('math/1')))).ok, isTrue);
    expect(EduBoardSnapshot.fromDoc(replay).retestHistoryFor(replay, sessionId: 'A'), isNull);
  });

  test('an unnamed fence step gets its own generated ID and never borrows the patch default', () {
    const raw = '{"id":"board","ledgerKey":"math/1","steps":[{"retest":{"question":"1+1=?"}}]}';
    final old = EduBoardSnapshot.fromJson({'id': 'board', 'rawBoardJson': raw})!;
    final replay = parseEduBoard(raw)!;
    expect(old.retestHistoryFor(replay, sessionId: 'A')!.aliases, {'c1_s1_retest': _variant(replay)});
    const ambiguous =
        '{"id":"board","ledgerKey":"math/1","steps":['
        '{"retest":{"question":"1+1=?"}},{"retest":{"question":"2+2=?","key":"c1_s1_retest"}}]}';
    expect(old.copyWith(rawBoardJson: ambiguous).retestHistoryFor(replay, sessionId: 'A'), isNull);
  });

  test('the v2.1.0 variant_1 default requires a unique anonymous draft on the archived base', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => root.delete(recursive: true));
    final writer = StudyLedgerLocalWriter.forFs(GuestFs(root));
    // The chat fence was saved before folding later append_step events.
    const raw = '{"id":"board","ledgerKey":"math/1","steps":[{"id":"base","body":"Problem"}]}';
    final old = EduBoardSnapshot.fromJson({
      'id': 'board',
      'ledgerKey': 'math/1',
      'rawBoardJson': raw,
      'stepCount': 2,
      'updatedAt': '2026-01-02T03:04:05Z',
    })!;
    final base = parseEduBoard(raw)!;
    EduBoardDoc append(EduBoardDoc doc, {String? key, String? stepId}) => applyEduBoardPatches(
      doc,
      EduBoardPatchOp.parseList({
        'op': 'append_step',
        'step': {
          'id': ?stepId,
          'closedBook': {..._task, 'variantKey': ?key},
        },
      }),
    ).doc;
    final replay = append(base);
    final history = old.retestHistoryFor(replay, sessionId: 'A')!;
    expect(history.aliases, {'variant_1': _variant(replay)});
    expect(old.copyWith(stepCount: 1).retestHistoryFor(replay, sessionId: 'A'), isNull);
    expect(old.copyWith(stepCount: 3).retestHistoryFor(replay, sessionId: 'A'), isNull);
    await writer.recordAssist(key: 'math/1', boardId: 'board', sessionId: 'A');
    await writer.recordAssist(key: 'variant_1', boardId: 'board', sessionId: 'A');
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect((await writer.recordIndependentPass(key: _variant(replay))).blocked, 'assisted_attempt');
    for (final invalid in [
      append(base, key: 'variant_1'),
      append(base, stepId: 'named'),
      append(replay),
      append(replay, key: 'variant_1'),
      append(parseEduBoard(raw.replaceFirst('Problem', 'Different'))!),
      EduBoardSnapshot.fromDoc(replay).parseBoardDoc()!,
    ]) {
      expect(old.retestHistoryFor(invalid, sessionId: 'A')?.aliases['variant_1'], isNull);
    }
  });

  test('peeking affects only the same retest, even after changing board and step IDs', () async {
    final temp = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => temp.delete(recursive: true));
    final writer = StudyLedgerLocalWriter.forFs(GuestFs(temp));
    final first = _board('math/1');
    final second = _board('math/2');
    final rebuilt = _board('math/1', id: 'reopened', stepId: 'reordered');

    expect((await writer.recordAssist(key: _variant(first))).ok, isTrue);
    Future<StudyLedgerWriteResult> submit(EduBoardDoc doc) =>
        writer.recordIndependentPass(key: _variant(doc), variantOf: doc.effectiveLedgerKey);
    expect((await submit(second)).ok, isTrue);
    expect((await submit(rebuilt)).blocked, 'assisted_attempt');
  });

  test('a replay preserves a confirmed exposure after the archive is replaced and the ledger reopened', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => root.delete(recursive: true));
    final archive = EduBoardArchive(rootDir: () async => root);
    final fs = GuestFs(root);
    var writes = 0;
    final writer = StudyLedgerLocalWriter.forFs(fs, onChanged: () => writes++);
    const task = {'stem': '1+1=?', 'kind': 'calculation', 'expectedAnswer': '2'};
    const session = 'session-a';
    final old = _board('math/1', task: {...task, 'variantKey': 's1_retest'});
    // Older board pages omitted sessionId, but both ledger rows identify the owner.
    await archive.saveSnapshot(EduBoardSnapshot.fromDoc(old));
    await writer.recordAssist(key: old.effectiveLedgerKey, boardId: old.id, sessionId: session);
    await writer.recordView(key: _variant(old), boardId: old.id, sessionId: session);

    final replay = _board(
      'math/1',
      stepId: 'new',
      task: {
        ...task,
        'options': ['hidden', 'ignored'],
      },
    );
    final previous = (await archive.loadSnapshot(old.id))!;
    final history = previous.retestHistoryFor(replay, sessionId: session)!;
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect(writes, 3);
    await archive.saveDocument(EduBoardSnapshot.fromDoc(replay, sessionId: session));
    expect(await archive.loadSnapshot(old.id), previous);
    final reopened = (await archive.loadSnapshot(old.id, sessionId: session))!.parseBoardDoc()!;
    expect(_variant(reopened), _variant(replay));
    final freshWriter = StudyLedgerLocalWriter.forFs(fs);
    Future<StudyLedgerWriteResult> submit(EduBoardDoc board) => freshWriter.recordIndependentPass(
      key: _variant(board),
      variantOf: board.effectiveLedgerKey,
      boardId: board.id,
      sessionId: session,
    );
    final result = await submit(reopened);
    expect(result.blocked, 'assisted_attempt');
    expect(result.item?.seenAnswer, isTrue);
    expect(result.item?.sessionId, session);
    expect((await submit(old)).blocked, 'assisted_attempt');
    expect((await submit(_board('math/1', task: {...task, 'stem': '1+3=?'}))).ok, isTrue);
    expect((await submit(_board('math/2', task: task))).ok, isTrue);
  });

  test('reading a colliding board cannot supply evidence to another writer or another session', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => root.delete(recursive: true));
    final a = StudyLedgerLocalWriter.forFs(GuestFs(Directory('${root.path}/a')));
    final b = StudyLedgerLocalWriter.forFs(GuestFs(Directory('${root.path}/b')));
    final replay = _board('math/1');
    final other = _board('math/1', task: {'stem': 'Other prompt?'});
    EduBoardSnapshot snapshot(EduBoardDoc board, String session) => EduBoardSnapshot.fromDoc(
      _board(
        'math/1',
        task: {
          'variantKey': 's1_retest',
          'stem': board.steps.single.closedBook!.stem,
          'options': board.steps.single.closedBook!.options,
        },
      ),
      sessionId: session,
    );
    final first = snapshot(replay, 'one');
    final second = snapshot(other, 'two');
    for (final (writer, session) in [(a, 'one'), (b, 'two')]) {
      await writer.recordAssist(key: 'math/1', boardId: replay.id, sessionId: session);
      await writer.recordAssist(key: 's1_retest', boardId: replay.id, sessionId: session);
    }
    final archive = EduBoardArchive(rootDir: () async => root);
    await archive.saveSnapshot(first);
    final otherSession = EduBoardSnapshot.fromDoc(other, sessionId: 'two');
    expect(await archive.saveDocument(otherSession), otherSession);
    expect(await archive.loadSnapshot(first.id, sessionId: 'one'), first);
    expect(await archive.loadSnapshot(first.id, sessionId: 'two'), otherSession);
    expect(await archive.loadSnapshot(first.id), isNull);
    final firstHistory = first.retestHistoryFor(replay, sessionId: 'one')!;
    final secondHistory = second.retestHistoryFor(other, sessionId: 'two')!;
    expect(first.retestHistoryFor(replay, sessionId: 'two'), isNull);
    expect(first.retestHistoryFor(_board('math/2'), sessionId: 'one'), isNull);
    expect(first.retestHistoryFor(_board('math/1', id: 'other'), sessionId: 'one'), isNull);
    expect((await b.preserveRetestHistory(firstHistory)).blocked, 'retest_owner_mismatch');
    expect((await a.preserveRetestHistory(firstHistory)).ok, isTrue);
    expect((await b.preserveRetestHistory(secondHistory)).ok, isTrue);
    for (final (writer, session, seen, unseen) in [(a, 'one', replay, other), (b, 'two', other, replay)]) {
      Future<StudyLedgerWriteResult> submit(EduBoardDoc doc) => writer.recordIndependentPass(
        key: _variant(doc),
        variantOf: doc.effectiveLedgerKey,
        boardId: doc.id,
        sessionId: session,
      );
      expect((await submit(seen)).blocked, 'assisted_attempt');
      expect((await submit(unseen)).ok, isTrue);
    }
  });

  test('unrelated, missing or ambiguous history never creates an exposure', () async {
    final root = await Directory.systemTemp.createTemp('board-retest-');
    addTearDown(() => root.delete(recursive: true));
    var writes = 0;
    final writer = StudyLedgerLocalWriter.forFs(GuestFs(root), onChanged: () => writes++);
    final replay = _board('math/1');
    final task = {..._task, 'variantKey': 's1_retest'};
    final old = _board('math/1', task: task);
    final history = EduBoardSnapshot.fromDoc(old).retestHistoryFor(replay, sessionId: null)!;
    final ambiguous = parseEduBoardMap({
      'id': old.id,
      'ledgerKey': old.effectiveLedgerKey,
      'steps': [
        {'id': 's1', 'closedBook': task},
        {'id': 's2', 'closedBook': task},
      ],
    })!;
    expect(EduBoardSnapshot.fromDoc(ambiguous).retestHistoryFor(replay, sessionId: null), isNull);
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect(writes, 0);
    await writer.recordView(key: _variant(old), boardId: 'other');
    await writer.recordAssist(key: old.effectiveLedgerKey, boardId: old.id);
    expect((await writer.preserveRetestHistory(history)).ok, isTrue);
    expect(writes, 2);
    await writer.recordView(key: _variant(old), boardId: old.id, sessionId: 'other');
    expect((await writer.preserveRetestHistory(history)).blocked, 'retest_owner_mismatch');
    expect(writes, 3);
    expect(
      (await writer.recordIndependentPass(
        key: _variant(replay),
        boardId: old.id,
        variantOf: old.effectiveLedgerKey,
      )).ok,
      isTrue,
    );
  });

  test('invisible options never distinguish non-choice retests', () {
    for (final kind in ['calculation', 'essay']) {
      final task = {'kind': kind, 'stem': '1+1=?'};
      final plain = _board('math/1', task: task);
      final extra = _board(
        'math/1',
        task: {
          ...task,
          'options': ['a', 'b'],
        },
      );
      expect(_variant(extra), _variant(plain));
    }
  });

  test('changing hints, answers, layout, or choice order does not mint a fresh retest', () {
    final first = _variant(_board('math/1'));
    final changed = _board(
      'math/1',
      stepId: null,
      task: {
        'stem': 'Which  number is even?',
        'options': ['3', '2'],
        'hint': 'new hint',
        'answer': 'corrected',
      },
    );
    expect(_variant(changed), first);
    expect(first, isNot(contains('hidden')));
    expect(
      _variant(
        _board(
          'math/1',
          task: {
            ..._task,
            'options': ['3', '4'],
          },
        ),
      ),
      isNot(first),
    );
    expect(_variant(_board('math/1', task: {..._task, 'stem': 'Which number is odd?'})), isNot(first));
  });

  test('a board without a ledgerKey follows the same subject/title fallback as its gate', () {
    final doc = parseEduBoardMap({
      'subject': 'math',
      'title': 'fractions',
      'steps': [
        {'closedBook': _task},
      ],
    })!;
    expect(_variant(doc), _variant(_board(doc.effectiveLedgerKey)));
    expect(_variant(doc), isNot(_variant(_board('math/geometry', stepId: null))));
  });

  test('anonymous stream and patch checks bind to their original before archive round-trip', () {
    const stream = '''
{"type":"header","title":"Stream","ledgerKey":"math/1"}
{"type":"step","step":{"closedBook":{"stem":"Which number is even?","options":["2","3"]}}}
{"type":"done"}
''';
    final doc = parseStreamingEduBoard(stream)!.doc;
    final first = _variant(_board('math/1'));
    expect(_variant(doc), first);

    final patches = EduBoardPatchOp.parseList([
      {
        'op': 'append_step',
        'step': {
          'closedBook': {'stem': 'Second?'},
        },
      },
      {
        'op': 'update_step',
        'stepId': 2,
        'patch': {'closedBook': _task},
      },
      {
        'op': 'branch_from',
        'fromStepId': 1,
        'steps': [
          {
            'closedBook': {'stem': 'Third?'},
          },
        ],
      },
      {
        'op': 'replace_step',
        'stepId': 1,
        'step': {'id': 'new', 'closedBook': _task},
      },
    ]);
    final appended = applyEduBoardPatches(doc, [patches.first]).doc;
    expect(_variant(appended), _variant(_board('math/1', task: {'stem': 'Second?'})));
    final patched = applyEduBoardPatches(doc, patches).doc;
    final reopened = EduBoardSnapshot.fromDoc(patched).parseBoardDoc()!;
    for (final board in [patched, reopened]) {
      expect(board.steps.map((s) => s.closedBook!.variantKey), [
        first,
        first,
        _variant(_board('math/1', task: {'stem': 'Third?'})),
      ]);
    }
    expect(_variant(applyEduBoardPatches(_board('math/2'), patches).doc), isNot(_variant(patched)));
  });

  test('explicit keys and legacy aliases stay opaque, including keys resembling an old default', () {
    for (final alias in ['variantKey', 'variant_key', 'key', 'id']) {
      final task = {..._task, alias: 's1_retest'};
      final doc = _board('math/1', task: task);
      final patches = EduBoardPatchOp.parseList({
        'op': 'append_step',
        'step': {'closedBook': task},
      });
      final patched = applyEduBoardPatches(doc, patches).doc;
      final reopened = EduBoardSnapshot.fromDoc(patched).parseBoardDoc()!;
      expect(reopened.steps.map((s) => s.closedBook!.variantKey), ['s1_retest', 's1_retest']);
    }
  });
}
