import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:dsh_app/edu/edu_source_redaction.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('different answer labels stay out of both the page and the tutor prompt', () {
    const source = '1. 计算 1+1\n答案：2\n2. 计算 2+2\n正确答案是4';
    final questions = splitExamQuestions(
      EduExtractedMaterial(
        fileName: '练习.txt',
        format: 'txt',
        pages: [EduMaterialPage(pageNumber: 1, label: 'P.1', text: source)],
        truncated: false,
      ),
    );
    expect(questions, hasLength(2));
    final view = redactMaterialPages(const [EduSourcePageRecord(pageNumber: 1, text: source)], questions);
    expect(view.safePageText, contains('2+2'));
    expect(view.safePageText, isNot(contains('正确答案是4')));
    expect(questions.last.buildStudentPrompt(), isNot(contains('正确答案是4')));
    expect(questions.last.maskedAnswer, '4');
    expect(questions.first.maskedAnswer, '2');
  });

  test('an interrogative stem beginning with an answer label stays visible', () {
    const source = '1. 正确答案是什么？\nA. 1\nB. 2\n答案：B';
    final question = splitExamQuestions(
      EduExtractedMaterial(
        fileName: '练习.txt',
        format: 'txt',
        pages: [EduMaterialPage(pageNumber: 1, label: 'P.1', text: source)],
        truncated: false,
      ),
    ).single;
    expect(question.buildStudentPrompt(), contains('正确答案是什么'));
    expect(question.checkAnswer('B'), isTrue);
  });

  test('a numbered stem starting with an answer statement remains a question', () {
    const source = '1. 答案为 4 的算式是（ ）\nA. 1+1\nB. 2+2\n答案：B';
    final question = splitExamQuestions(
      EduExtractedMaterial(
        fileName: '选择题.txt',
        format: 'txt',
        pages: [EduMaterialPage(pageNumber: 1, label: 'P.1', text: source)],
        truncated: false,
      ),
    ).single;
    expect(question.buildStudentPrompt(), contains('答案为 4 的算式'));
    expect(question.checkAnswer('B'), isTrue);
  });

  test('standalone keys stay hidden after another question has already been parsed', () {
    for (final row in [
      '正确答案 4',
      '标准答案 4',
      '参考答案 4',
      '答案 4',
      '【答案】4',
      'Answer 4',
      'Answer2: 4',
      'Solution #2: 4',
      'The correct answer is 4',
      'Final Answer = 4',
      'Ans. 4',
      '**Solution** 4',
    ]) {
      final source = '1. 计算 1+1\n答案：2\n2. 计算 2+2\n$row';
      final analyzed = EduMaterialIntakePipeline.analyze(fileName: '练习.txt', rawText: source);
      expect(analyzed.questions, hasLength(2), reason: row);
      final q = analyzed.questions.last;
      expect(q.stem, '计算 2+2', reason: row);
      expect(q.buildStudentPrompt(), q.stem);
      expect(q.maskedAnswer, '4', reason: row);
      final view = redactMaterialPages([EduSourcePageRecord(pageNumber: 1, text: source)], analyzed.questions);
      expect(view.safePageText, contains(q.stem));
      expect(view.safePageText, isNot(contains('4')), reason: row);
      // The source viewer reveals each parsed key on its own question.
      expect(view.maskedAnswer, isNull);
      expect(q.hasMaskedSolution, isTrue);
      final prompt = EduMaterialIntakePipeline.buildQuestionPrompt(subject: '数学', question: q);
      expect(prompt, isNot(contains('4')), reason: row);
    }
  });

  test('a numbered answer label stays hidden on a raw page without structured questions', () {
    const pages = [EduSourcePageRecord(pageNumber: 1, text: '1. 计算 2+2？\nAnswer1: 4')];
    final view = redactMaterialPages(pages, const []);
    expect(view.safePageText, contains('2+2'));
    expect(view.safePageText, isNot(contains('4')));
    expect(view.maskedAnswer, contains('4'));
  });

  test('the last choice cannot absorb an unpunctuated answer or explanation', () {
    const source = '1. 计算 2+2\nA. 3\nB. 4\nCorrect answer B\nExplanation secret-step\nsecret-tail';
    final q = splitExamText(source).single;
    expect(q.options, ['3', '4']);
    expect(q.checkAnswer('B'), isTrue);
    expect(q.maskedExplanation, contains('secret-step'));
    expect(q.buildStudentPrompt(), '计算 2+2\nA. 3\nB. 4');
  });

  test('unrevealed excerpts, import previews and old structured records suppress answer continuations', () {
    const source = '练习材料\nAnswer SECRET_KEY\nExplanation SECRET_DETAIL';
    final analyzed = EduMaterialIntakePipeline.analyze(fileName: '材料.txt', rawText: source);
    expect(analyzed.questions, isEmpty);
    for (final mode in ['practiceMasked', 'whiteboardLecture', 'quickReference']) {
      final prompt = EduMaterialIntakePipeline.buildIntakePrompt(subject: '数学', analyzed: analyzed, modeName: mode);
      expect(prompt, contains('练习材料'));
      expect(prompt, isNot(contains('SECRET')), reason: mode);
    }
    expect(EduMaterialIntakeSheet.localFallbackPreviewForText(source).firstQuestionStem, '练习材料');
    final view = redactMaterialPages(const [EduSourcePageRecord(pageNumber: 1, text: source)], const []);
    expect(view.safePageText, '练习材料');
    expect(view.maskedAnswer, contains('SECRET_KEY'));

    const stale = EduParsedQuestion(
      id: 'q2',
      numberLabel: '2',
      stem: '答案为 4 的算式是（ ）\n正确答案 SECRET_KEY',
      options: ['1+1', '2+2\n解析 SECRET_DETAIL'],
      sourceFile: '练习.txt',
      pageLabel: 'P.1',
      topic: '数学',
      difficulty: 1,
      answerStatus: EduAnswerStatus.missingSource,
    );
    expect(stale.studentStem, '答案为 4 的算式是（ ）');
    expect(stale.buildStudentPrompt(), '答案为 4 的算式是（ ）\nA. 1+1\nB. 2+2');
  });
}
