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
