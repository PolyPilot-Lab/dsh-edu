import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:dsh_app/edu/edu_source_redaction.dart';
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
}
