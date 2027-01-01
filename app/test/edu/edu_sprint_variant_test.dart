import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const original = '数学/原题';
  final questions = [
    for (final key in [original, '数学/新题', '数学/薄弱题'])
      EduParsedQuestion(
        id: key,
        ledgerKey: key,
        numberLabel: '1',
        stem: '求解',
        sourceFile: '测验',
        pageLabel: 'P.1',
        topic: '数学',
        difficulty: 2,
        answerStatus: EduAnswerStatus.missingSource,
      ),
  ];

  List<String> order(StudyLedger ledger) {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ctrl = container.read(eduSprintControllerProvider.notifier);
    ctrl.start(subject: '数学', allQuestions: questions, minutes: 30, ledger: ledger);
    expect(ctrl.activeSprint!.passedIds, isEmpty);
    return ctrl.activeSprint!.queue.map((q) => q.id).toList();
  }

  test('a first successful variant survives restart, but later exposure of the original takes precedence', () async {
    final root = Directory.systemTemp.createTempSync('sprint-variant-');
    addTearDown(() => root.deleteSync(recursive: true));
    final fs = GuestFs(root);
    final writer = StudyLedgerLocalWriter.forFs(fs);
    final file = fs.file('${GuestFs.dshHome}/dsh-edu/ledger.json');
    StudyLedger read() => StudyLedger.parse(file.readAsStringSync());
    expect((await writer.recordIndependentPass(key: '数学/变式', variantOf: original)).ok, isTrue);
    expect(read().findByKey(original), isNull);
    expect(order(read()), ['数学/新题', '数学/薄弱题', original]);
    expect((await writer.recordView(key: original)).ok, isTrue);
    expect(order(read()), [original, '数学/新题', '数学/薄弱题']);
  });

  test('only a clean pass with the matching original can defer a fresh question', () {
    for (final changes in [
      {'assisted': true},
      {'seenAnswer': true},
      {'status': 'self_checked'},
      {'status': 'needs_review'},
      {'variantOf': '语文/原题'},
    ]) {
      final ledger = StudyLedger.parse(
        jsonEncode({
          'v': 1,
          'items': [
            {'key': '数学/变式', 'variantOf': original, 'status': 'independent_pass', ...changes},
            {'key': '数学/薄弱题', 'status': 'viewed'},
          ],
        }),
      );
      expect(order(ledger), ['数学/薄弱题', original, '数学/新题'], reason: changes.toString());
    }
  });
}
