import 'dart:convert';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('stream, step edits and archive reload retain equation tags and bound teacher cues', () {
    const link = {
      'cueId': 'ignored-on-wire',
      'kind': 'link',
      'target': 'card',
      'note': 'check',
      'color': 'green',
      'reveal': false,
      'until': 'sticky',
      'leadMs': -315,
      'word': 'trigger',
      'atPhrase': 'sign',
      'toStepId': 's2',
      'toTarget': 'lab',
    };
    final source = [
      '{"type":"header","id":"A","title":"Stream"}',
      jsonEncode({
        'type': 'step',
        'step': {
          'id': 's1',
          'formula': 'x=2',
          'tag': '(1)',
          'cues': [link],
        },
      }),
      '{"type":"step","step":{"id":"s2","body":"Check"}}',
      '{"type":"done"}',
    ].join('\n');
    final doc = parseStreamingEduBoard(source)!.doc;
    final cueId = doc.steps.first.cues.single.id;
    expect(cueId, isNot('ignored-on-wire'));

    void verify(EduBoardDoc board, String tag) {
      final first = board.steps.first;
      expect(first.tag, tag);
      final cue = first.cues.single;
      expect(cue.id, cueId);
      expect(cue.kind, EduCueKind.link);
      expect(cue.stepId, 's1');
      expect(cue.target, EduCueTarget.card);
      expect(cue.note, 'check');
      expect(cue.color, 'green');
      expect(cue.reveal, isFalse);
      expect(cue.until, EduCueLifetime.sticky);
      expect(cue.leadMs, -315);
      expect(cue.word, 'trigger');
      expect(cue.toStepId, 's2');
      expect(cue.toTarget, EduCueTarget.lab);
      expect(first.cuePhrases[cue.id], 'sign');
    }

    verify(doc, '(1)');
    final archive = EduBoardSnapshot.fromDoc(doc);
    verify(archive.copyWith(rawBoardJson: source).parseBoardDoc()!, '(1)');
    verify(archive.parseBoardDoc()!, '(1)');

    final edits = EduBoardPatchOp.parseList([
      {
        'op': 'update_step',
        'stepId': 's1',
        'patch': {'tag': '(2)'},
      },
      {
        'op': 'update_step',
        'stepId': 's1',
        'patch': {
          'cues': [link],
        },
      },
      {
        'op': 'append_step',
        'step': {
          'id': 's3',
          'formula': '2x=4',
          'tag': '(3)',
          'cues': [
            {'kind': 'circle', 'at_phrase': 'twice'},
          ],
        },
      },
    ]);
    expect(edits, hasLength(3));
    final patched = applyEduBoardPatches(doc, edits).doc;
    verify(patched, '(2)');
    final restored = EduBoardSnapshot.fromDoc(patched).parseBoardDoc()!;
    verify(restored, '(2)');
    final last = restored.steps.last;
    expect(last.tag, '(3)');
    expect(last.cues.single.word, isNull);
    expect(last.cuePhrases[last.cues.single.id], 'twice');
    expect(encodeEduBoard(restored), encodeEduBoard(patched));
  });

  testWidgets('changing only a cue lifetime, timing, word or link destination updates the canvas', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final doc = parseEduBoard('''
{"id":"A","title":"Board","reveal":"all","steps":[
  {"id":"s1","body":"Start"},{"id":"s2","body":"Check"},{"id":"s3","body":"Finish"}
]}
''')!;
    final fields = <String, Object?>{'kind': 'link', 'stepId': 's1', 'toStepId': 's2', 'toTarget': 'card'};
    final expected = <EduBoardCue>[];
    for (final change in <Map<String, Object?>>[
      {},
      {'until': 'sticky'},
      {'leadMs': -420},
      {'word': 'trigger'},
      {'toStepId': 's3'},
      {'toTarget': 'formula'},
      {'word': 'finish'},
    ]) {
      fields.addAll(change);
      final cue = EduBoardCue.tryParseOne(fields, fallbackId: 'teacher')!;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: doc, initialCues: [cue]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      // Timing and word edits replace the current link. A new sticky
      // destination keeps earlier links, even when the cue ID is reused.
      if (expected.isNotEmpty && !change.containsKey('toStepId') && !change.containsKey('toTarget')) {
        expected.removeLast();
      }
      expected.add(cue);
      final visible = canvas.teacherCuesGetter!();
      expect(visible, hasLength(expected.length), reason: 'change: $change');
      for (var i = 0; i < expected.length; i++) {
        expect(visible[i].cue, same(expected[i]), reason: 'change: $change, link: $i');
      }
    }
  });
}
