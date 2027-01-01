import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

String _key(EduParsedQuestion question) => eduLedgerKeyForQuestion(subject: '数学', question: question);

void main() {
  test('different papers with the same name and first question stay separate', () {
    List<EduParsedQuestion> paper(String option) =>
        splitExamText('1. 计算 2+2 的结果是多少？\nA. 4\nB. $option\n答案：A\n2. 3+3 的结果是多少？\n答案：6', sourceName: '练习.txt');
    final a = paper('5');
    final b = paper('8');
    expect(a, hasLength(2));
    expect(a.first.stem, b.first.stem);
    expect(a.map(_key).toSet().intersection(b.map(_key).toSet()), isEmpty);
    expect(a.map((q) => q.id).toSet().intersection(b.map((q) => q.id).toSet()), isEmpty);
    expect(paper('5').map(_key), a.map(_key));
  });

  test('repeated question numbers on the same page have distinct ledger keys', () {
    final q = splitExamText('1. 求 3+4 的结果是多少？\n答案：7\n1. 求 3+4 的结果是多少？\n答案：7');
    expect(q.map((q) => q.numberLabel), ['1', '1']);
    expect(q.map(_key).toSet(), hasLength(2));
  });

  test('practice, lecture and sprint request the same key without exposing answers', () {
    final paper = EduMaterialIntakePipeline.analyze(fileName: '练习.csv', rawText: '题目,答案,解析\n地球的卫星是什么？,月球,秘密解析');
    final q = paper.questions.single;
    for (final prompt in [
      for (final mode in ['practiceMasked', 'whiteboardLecture'])
        EduMaterialIntakePipeline.buildIntakePrompt(subject: '数学', analyzed: paper, modeName: mode),
      EduMaterialIntakePipeline.buildQuestionPrompt(subject: '数学', question: q, sprintMinutes: 15),
    ]) {
      expect(prompt, contains(_key(q)));
      expect(prompt, isNot(contains('月球')));
      expect(prompt, isNot(contains('秘密解析')));
    }
  });
  group('persisted bookshelf and ledger', () {
    late Directory root;
    late EduBookshelfRepository repo;
    late StudyLedgerLocalWriter writer;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('edu-same-name-');
      addTearDown(() => root.delete(recursive: true));
      repo = EduBookshelfRepository(rootDir: () async => root);
      writer = StudyLedgerLocalWriter.forFs(GuestFs(root));
    });

    Future<EduBookshelfNotifier> openShelf() async {
      final container = ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)]);
      addTearDown(container.dispose);
      final shelf = container.read(eduBookshelfProvider.notifier);
      await shelf.ready;
      return shelf;
    }

    EduAnalyzedIntake paper(String problem) =>
        EduMaterialIntakePipeline.analyze(fileName: '试卷.csv', rawText: '题目,答案,解析\n$problem,4,秘密解析');

    Future<EduMaterialRecord> save(EduBookshelfNotifier shelf, EduAnalyzedIntake intake) =>
        EduMaterialIntakePipeline.persistToBookshelf(bookshelf: shelf, subjectName: '数学', analyzed: intake);

    EduMaterialRecord legacy(String id, String text) => EduMaterialRecord(
      id: id,
      fileName: '试卷.csv',
      format: 'csv',
      importedAt: '2026-01-01T00:00:00Z',
      pages: [EduSourcePageRecord(pageNumber: 1, text: text)],
    );

    Future<void> seed(List<EduMaterialRecord> records) => repo.save(
      EduBookshelfState(
        books: [EduSubjectBook(id: 'math', name: '数学', updatedAt: '2026-01-01T00:00:00Z', materials: records)],
      ),
    );
    const oldKey = '数学/试卷.csv·第1题';

    test('view, reimport and reopen isolate namesakes and use only one slot per paper', () async {
      final first = paper('求 2+2 的值');
      final second = paper('求 1+3 的值');
      final shelf = await openShelf();
      final a = await save(shelf, first);
      final b = await save(shelf, second);
      final key = _key(first.questions.single);
      expect((await writer.recordView(key: key)).ok, isTrue);
      final reopened = await openShelf();
      final repeated = await save(reopened, first);
      expect(repeated.id, isNot(a.id));
      final book = (await repo.load()).bookByName('数学')!;
      expect(book.materials, [a, b, repeated]);
      final candidates = eduSprintQuestionsForBook(book);
      expect(candidates.map(_key), [key, _key(second.questions.single)]);
      expect((await writer.recordIndependentPass(key: _key(candidates.last))).ok, isTrue);
      final reopenedKey = _key(eduQuestionsFromRecord(book.materials.last).single);
      expect(reopenedKey, key);
      expect((await writer.recordIndependentPass(key: reopenedKey)).blocked, 'assisted_attempt');
    });

    test('a unique legacy import keeps its key, including after a new namesake and reimport', () async {
      final first = paper('求 2+2 的值');
      await seed([legacy('a', first.extracted.pages.single.text)]);
      final shelf = await openShelf();
      await save(shelf, paper('求 1+3 的值'));
      final repeated = await save(shelf, first);
      final book = (await repo.load()).bookByName('数学')!;
      final keys = eduSprintQuestionsForBook(book).map(_key).toList();
      expect(keys, hasLength(2));
      expect(keys.first, oldKey);
      expect(keys.last, isNot(oldKey));
      final prompt = EduMaterialIntakePipeline.buildIntakePrompt(
        subject: '数学',
        analyzed: first,
        modeName: 'practiceMasked',
        savedMaterial: repeated,
      );
      expect(prompt, contains('「$oldKey」'));
      final payload = buildEduIntakeUploadPayload(
        result: EduIntakeResult(
          subject: '数学',
          sourceName: first.extracted.fileName,
          rawText: first.extracted.pages.single.text,
          mode: EduIntakeMode.practiceMasked,
        ),
        analyzed: first,
        savedMaterial: repeated,
      );
      expect(utf8.decode(payload!.bytes), prompt);
    });

    test('deleting the last legacy copy keeps its assisted key across restart and reimport', () async {
      final first = paper('求 2+2 的值');
      final original = legacy('old-paper', first.extracted.pages.single.text);
      await seed([original]);
      final shelf = await openShelf();
      final viewedKey = _key(eduQuestionsFromRecord((await shelf.ensureSubject('数学')).materials.single).single);
      expect(viewedKey, oldKey);
      expect((await writer.recordView(key: viewedKey)).ok, isTrue);
      expect(await shelf.removeMaterial('math', original.id), isTrue);

      final raw = await (await repo.storageFile()).readAsString();
      final deleted = EduBookshelfState.parse(raw).bookById('math')!;
      expect(deleted.materials, isEmpty);
      expect(deleted.removedLegacyNumbers, {
        original.paperTag: ['1'],
      });
      for (final privateText in [original.id, original.fileName, '求 2+2 的值', '秘密解析']) {
        expect(raw, isNot(contains(privateText)));
      }

      final reopened = await openShelf();
      final namesake = await save(reopened, paper('求 1+3 的值'));
      final namesakeKey = _key(eduQuestionsFromRecord(namesake).single);
      expect(namesakeKey, isNot(oldKey));
      final restartedWriter = StudyLedgerLocalWriter.forFs(GuestFs(root));
      expect((await restartedWriter.recordIndependentPass(key: namesakeKey)).ok, isTrue);

      final repeated = await save(reopened, first);
      final key = _key(eduQuestionsFromRecord(repeated).single);
      expect(key, oldKey);
      expect((await restartedWriter.recordIndependentPass(key: key)).blocked, 'assisted_attempt');
      final book = (await repo.load()).bookById('math')!;
      expect(book.removedLegacyNumbers, isEmpty);
      expect(eduSprintQuestionsForBook(book).map(_key), [namesakeKey, oldKey]);
    });

    test('repeated labels with their own tagged keys never reserve a file-level key', () async {
      final original = legacy('old', '1. 求 3+4 的结果是多少？\n1. 求 4+5 的结果是多少？');
      await seed([original]);
      final shelf = await openShelf();
      expect(eduQuestionsFromRecord(original), hasLength(2));
      expect(await shelf.removeMaterial('math', original.id), isTrue);
      expect((await repo.load()).bookById('math')!.removedLegacyNumbers, isEmpty);
    });

    test('a remaining copy or undo keeps legacy numbers on the material alone', () async {
      final original = legacy('a', '1. 求 3+4 的结果是多少？\n1. 求 4+5 的结果是多少？\n2. 求 5+6 的结果是多少？');
      await seed([original, original.copyWith(id: 'copy')]);
      final shelf = await openShelf();
      await shelf.removeMaterial('math', 'copy');
      expect((await repo.load()).bookById('math')!.removedLegacyNumbers, isEmpty);
      final removed = await shelf.removeMaterials('math', {'a'});
      expect((await repo.load()).bookById('math')!.removedLegacyNumbers, {
        original.paperTag: ['2'],
      });
      expect(await shelf.restoreMaterials('math', removed), isTrue);
      final restored = (await repo.load()).bookById('math')!;
      expect(restored.materials, [original]);
      expect(restored.removedLegacyNumbers, isEmpty);
    });

    test('deleting all legacy namesakes preserves only unambiguous numbers on reimport', () async {
      const text = '2. 求 4+5 的结果是多少？\n1. 求 3+4 的结果是多少？';
      await seed([legacy('a', '1. 求 1+2 的结果是多少？'), legacy('b', text)]);
      final before = (await repo.load()).bookById('math')!;
      final keys = eduQuestionsFromRecord(before.materials.last).map(_key).toList();
      expect(keys.first, '数学/试卷.csv·第2题');
      expect(keys.last, isNot(oldKey));
      final shelf = await openShelf();
      await shelf.removeMaterials('math', {'a', 'b'});
      final intake = EduMaterialIntakePipeline.analyze(fileName: '试卷.csv', rawText: text);
      final repeated = await save(await openShelf(), intake);
      expect(eduQuestionsFromRecord(repeated).map(_key), keys);
    });

    test('repeated numbers in another paper never owned a unique legacy key', () async {
      await seed([
        legacy('a', '1. 求 3+4 的结果是多少？\n1. 求 4+5 的结果是多少？\n2. 求 5+6 的结果是多少？'),
        legacy('b', '1. 求 6+7 的结果是多少？'),
      ]);
      expect((await writer.recordView(key: oldKey)).ok, isTrue);
      final book = (await repo.load()).bookByName('数学')!;
      final repeated = eduQuestionsFromRecord(book.materials.first);
      expect(repeated.map(_key).toSet(), hasLength(3));
      expect(repeated.map(_key), isNot(contains(oldKey)));
      final key = _key(eduQuestionsFromRecord(book.materials.last).single);
      expect(key, oldKey);
      expect((await writer.recordIndependentPass(key: key)).blocked, 'assisted_attempt');
    });

    test('different numbers on legacy namesakes retain their original view history', () async {
      await seed([legacy('a', '1. 计算 1+2 的结果是多少？\n答案：3'), legacy('b', '2. 计算 4+5 的结果是多少？\n答案：9')]);
      const secondKey = '数学/试卷.csv·第2题';
      expect((await writer.recordView(key: secondKey)).ok, isTrue);
      final book = (await repo.load()).bookByName('数学')!;
      final keys = eduSprintQuestionsForBook(book).map(_key).toList();
      expect(keys, [oldKey, secondKey]);
      expect((await writer.recordIndependentPass(key: keys.last)).blocked, 'assisted_attempt');
      expect((await writer.recordIndependentPass(key: keys.first)).ok, isTrue);
    });

    test('only colliding numbers are scoped across legacy papers, copies and reimports', () async {
      const text = '2. 求 4+5 的结果是多少？\n1. 求 3+4 的结果是多少？';
      await seed([legacy('a', '1. 求 1+2 的结果是多少？'), legacy('b', text), legacy('copy', text)]);
      const secondKey = '数学/试卷.csv·第2题';
      final book = (await repo.load()).bookByName('数学')!;
      final keys = eduSprintQuestionsForBook(book).map(_key).toList();
      expect(keys.toSet(), hasLength(3));
      expect(keys, isNot(contains(oldKey)));
      expect(keys[1], secondKey);
      final shelf = await openShelf();
      await shelf.removeMaterial('math', 'a');
      final intake = EduMaterialIntakePipeline.analyze(fileName: '试卷.csv', rawText: text);
      final repeated = await save(await openShelf(), intake);
      expect(eduQuestionsFromRecord(repeated).map(_key), keys.skip(1));
      final prompt = EduMaterialIntakePipeline.buildIntakePrompt(
        subject: '数学',
        analyzed: intake,
        modeName: 'practiceMasked',
        savedMaterial: repeated,
      );
      expect(prompt, contains('「$secondKey」'));
    });

    test('a collision in a legacy shelf stays disambiguated after deleting either sibling', () async {
      await seed([
        legacy('a', paper('求 2+2 的值').extracted.pages.single.text),
        legacy('b', paper('求 1+3 的值').extracted.pages.single.text),
      ]);
      expect((await writer.recordIndependentPass(key: oldKey)).ok, isTrue);
      final before = (await repo.load()).bookByName('数学')!;
      final keys = eduSprintQuestionsForBook(before).map(_key).toList();
      expect(keys.toSet(), hasLength(2));
      expect(keys, isNot(contains(oldKey)));
      final shelf = await openShelf();
      await shelf.removeMaterial('math', 'a');
      final after = (await repo.load()).bookByName('数学')!;
      expect(_key(eduSprintQuestionsForBook(after).single), keys.last);
    });

    test('duplicate printed numbers leave unique legacy questions untouched', () {
      final qs = eduQuestionsFromRecord(legacy('a', '1. 求 3+4 的结果是多少？\n1. 求 4+5 的结果是多少？\n2. 求 5+6 的结果是多少？'));
      expect(qs.map(_key).toSet(), hasLength(3));
      expect(qs.map(_key), isNot(contains(oldKey)));
      expect(_key(qs.last), '数学/试卷.csv·第2题');
    });
  });
}
