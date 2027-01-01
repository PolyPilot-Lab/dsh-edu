import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:dsh_app/edu/edu_source_redaction.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

EduParsedQuestion _question(int i) => EduParsedQuestion(
  id: 'q$i',
  numberLabel: '$i',
  stem: '练习题 $i',
  options: const ['甲', '乙'],
  sourceFile: '练习.txt',
  pageLabel: 'P.1',
  topic: '练习',
  difficulty: 2,
  answerStatus: EduAnswerStatus.missingSource,
);

void main() {
  test('masked CSV and TSV rows map to the exact questions revealed', () {
    for (final delim in [',', '\t']) {
      final text = '题目,答案,解析\n太阳系中最大的行星是什么？,木星,体积最大\n地球的卫星是什么？,月球,天然卫星'.replaceAll(',', delim);
      final questions = splitExamQuestions(
        EduExtractedMaterial(
          fileName: '练习.txt',
          format: delim == ',' ? 'csv' : 'tsv',
          pages: [EduMaterialPage(pageNumber: 1, label: 'P.1', text: text)],
          truncated: false,
        ),
      );
      final view = redactMaterialPages([EduSourcePageRecord(pageNumber: 1, text: text)], questions);
      expect(view.safePageText, contains('太阳系'));
      expect(view.safePageText, isNot(contains('木星')));
      expect(view.safePageText, isNot(contains('天然卫星')));
      expect(view.maskedAnswer, contains('木星'));
      final keys = revealedQuestionKeys('数学', questions).toList();
      expect(keys, ['数学/练习.txt·第1题', '数学/练习.txt·第2题']);
    }
  });

  test('unparsed quoted answer tables stay hidden, including their raw rows', () {
    const source = '"题目","答案","解析"\n"最大行星？","木星","气态巨行星"';
    final result = redactMaterialPages(const [EduSourcePageRecord(pageNumber: 1, text: source)], const []);
    expect(result.safePageText, isNot(contains('木星')));
    expect(result.maskedAnswer, contains('木星'));
  });

  test('sprint triage uses canonical ledger keys and requests the same key from the tutor', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ledger = StudyLedger.parse(
      '{"v":1,"items":[{"key":"数学/练习.txt·第1题","status":"independent_pass"},'
      '{"key":"数学/练习.txt·第6题","assisted":true,"status":"assisted_or_gap"}]}',
    );
    final ctrl = container.read(eduSprintControllerProvider.notifier);
    ctrl.start(
      subject: '数学',
      allQuestions: [for (var i = 1; i <= 6; i++) _question(i)],
      minutes: 15,
      ledger: ledger,
    );
    expect(ctrl.activeSprint!.queue.map((q) => q.id), ['q6', 'q2', 'q3', 'q4', 'q5']);
    final prompt = EduMaterialIntakePipeline.buildQuestionPrompt(
      subject: '数学',
      question: ctrl.activeSprint!.currentQuestion!,
      sprintMinutes: 15,
    );
    expect(prompt, contains('数学/练习.txt·第6题'));
  });
}
