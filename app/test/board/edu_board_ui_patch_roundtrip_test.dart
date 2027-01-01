import 'dart:convert';

import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final board = parseEduBoard('{"steps":[{"id":"s","ui":{"v":2,"type":"plot","fn":"x"}}]}')!;

  EduBoardPatchedResult update(Map<String, Object?> fields) {
    final ops = EduBoardPatchOp.parseList({'op': 'update_step', 'stepId': 's', 'patch': fields});
    final result = applyEduBoardPatches(board, ops);
    final encoded = encodeEduBoard(result.doc);
    final restored = parseEduBoard(encoded);
    expect(restored, isNotNull, reason: encoded);
    expect(encodeEduBoard(restored!), encoded);
    return result;
  }

  test('clearing the only content rejects the whole update without moving focus', () {
    for (final fields in [
      {'ui': null},
      {'ui': {'type': 'unknown'}, 'title': '改名'},
      {'uiJson': '{bad', 'body': '  ', 'why': '解释'},
    ]) {
      final result = update(fields);
      expect(result.focusStepId, isNull);
      expect(encodeEduBoard(result.doc), encodeEduBoard(board));
    }
  });

  test('new content allows explicit UI removal, including invalid replacements', () {
    for (final fields in [
      {'ui': null, 'body': '新正文'},
      {'uiJson': '{bad', 'body': '新正文'},
      {'ui': null, 'formula': 'y=x'},
      {'ui': null, 'lab': {'type': 'tangent'}},
      {'ui': null, 'closedBook': {'stem': '求斜率'}},
    ]) {
      final result = update(fields);
      expect(result.focusStepId, 's');
      final step = result.doc.steps.single;
      expect(step.uiJson, isNull);
      if (fields.containsKey('body')) expect(step.body, '新正文');
    }
  });

  test('valid UI replaces the only content and omitted UI survives a title edit', () {
    const replacement = {'v': 2, 'type': 'plot', 'fn': 'x*x'};
    final replaced = update({'ui': replacement}).doc.steps.single;
    expect(jsonDecode(replaced.uiJson!), replacement);
    final renamed = update({'title': '改名'}).doc.steps.single;
    expect(renamed.title, '改名');
    expect(renamed.uiJson, board.steps.single.uiJson);
  });
}
