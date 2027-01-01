import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyBookshelfRepository extends EduBookshelfRepository {
  _SpyBookshelfRepository({required super.rootDir});

  bool failNextSave = false;
  int saveCount = 0;

  @override
  Future<void> save(EduBookshelfState state) async {
    saveCount++;
    if (failNextSave) {
      throw const FileSystemException('simulated disk write failure');
    }
    await super.save(state);
  }
}

void main() {
  group('EduBookshelfModel', () {
    test('JSON roundtrip preserves versioned v:1 state and all fields', () {
      const page1 = EduSourcePageRecord(
        pageNumber: 1,
        label: '封面',
        text: '高等数学期末复习讲义',
      );
      const page14 = EduSourcePageRecord(
        pageNumber: 14,
        label: 'P.14',
        text: '拉格朗日中值定理及其几何意义',
      );
      const material = EduMaterialRecord(
        id: 'mat_calc_1',
        fileName: '高数第3章_中值定理.pdf',
        format: 'pdf',
        importedAt: '2026-05-01T10:00:00.000Z',
        pages: [page1, page14],
        questionCount: 12,
        warning: '第14页为扫描图，已执行本地OCR',
      );
      const book = EduSubjectBook(
        id: 'subj_calc',
        name: '高等数学',
        accentIndex: 2,
        examDateIso: '2026-06-20',
        materials: [material],
        boardIds: ['board_01', 'board_02'],
        updatedAt: '2026-05-02T08:30:00.000Z',
        archived: false,
      );
      const state = EduBookshelfState(
        books: [book],
        activeSubjectId: 'subj_calc',
      );

      final json = state.toJson();
      expect(json['v'], 1);
      expect(json['activeSubjectId'], 'subj_calc');

      final restoredFromMap = EduBookshelfState.fromJson(json);
      expect(restoredFromMap, state);

      final restoredFromString = EduBookshelfState.parse(state.toJsonString());
      expect(restoredFromString, state);
      expect(page14.provenanceTag, '[P.14 原页]');
      expect(page14.displayLabel, 'P.14');
      expect(const EduSourcePageRecord(pageNumber: 7, text: '内容').displayLabel, 'P.7');
    });

    test('corrupt or mismatched-version JSON degrades cleanly to empty', () {
      expect(EduBookshelfState.parse(null), EduBookshelfState.empty);
      expect(EduBookshelfState.parse(''), EduBookshelfState.empty);
      expect(EduBookshelfState.parse('{not valid json'), EduBookshelfState.empty);
      expect(EduBookshelfState.parse('[]'), EduBookshelfState.empty);
      expect(EduBookshelfState.fromJson({'v': 2, 'books': []}), EduBookshelfState.empty);
      expect(EduBookshelfState.fromJson({'v': 1, 'books': 'oops'}), EduBookshelfState.empty);
      expect(EduBookshelfState.fromJson('plain string'), EduBookshelfState.empty);

      // Valid v:1 envelope with corrupt entries drops bad items and clears dangling activeSubjectId.
      final partial = EduBookshelfState.fromJson({
        'v': 1,
        'activeSubjectId': 'missing_id',
        'books': [
          {'bad': true},
          {
            'id': 'subj_ok',
            'name': '线性代数',
            'accentIndex': 1,
            'materials': [
              {'id': '', 'fileName': 'invalid.pdf'},
              {
                'id': 'mat_1',
                'fileName': '矩阵.pdf',
                'format': 'pdf',
                'importedAt': '2026-05-01T00:00:00Z',
                'pages': [
                  {'pageNumber': 0, 'text': 'invalid zero page'},
                  {'pageNumber': 3, 'label': 'P.3', 'text': '特征值与特征向量'},
                ],
                'questionCount': 5,
              },
            ],
            'boardIds': ['b1', '', 'b1', 'b2'],
            'updatedAt': '2026-05-01T00:00:00Z',
            'archived': false,
          },
        ],
      });
      expect(partial.books.length, 1);
      expect(partial.activeSubjectId, isNull);
      expect(partial.books.first.totalMaterials, 1);
      expect(partial.books.first.totalPages, 1);
      expect(partial.books.first.boardIds, ['b1', 'b2']);
    });

    test('exam countdown and page/material computed getters work accurately', () {
      const book = EduSubjectBook(
        id: 'subj_1',
        name: '概率论',
        examDateIso: '2026-06-20',
        materials: [
          EduMaterialRecord(
            id: 'm1',
            fileName: 'ch1.pdf',
            format: 'pdf',
            importedAt: '2026-05-01T00:00:00Z',
            pages: [
              EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: 'A'),
              EduSourcePageRecord(pageNumber: 2, label: 'P.2', text: 'B'),
            ],
            questionCount: 4,
          ),
          EduMaterialRecord(
            id: 'm2',
            fileName: 'ch2.pdf',
            format: 'pdf',
            importedAt: '2026-05-02T00:00:00Z',
            pages: [
              EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: 'C'),
            ],
            questionCount: 6,
          ),
        ],
        updatedAt: '2026-05-02T00:00:00Z',
      );

      expect(book.totalMaterials, 2);
      expect(book.totalPages, 3);
      expect(book.totalQuestions, 10);

      // Calendar-day countdown ignores late-night time-of-day truncation.
      expect(book.daysUntilExam(DateTime(2026, 6, 15, 23, 55)), 5);
      expect(book.daysUntilExam(DateTime(2026, 6, 20, 18, 0)), 0);
      expect(book.daysUntilExam(DateTime(2026, 6, 23, 9, 0)), -3);

      // Full ISO timestamp with timezone offset & UTC.
      final withTimestamp = book.copyWith(examDateIso: '2026-06-20T09:00:00+08:00');
      expect(withTimestamp.daysUntilExam(DateTime.utc(2026, 6, 15, 22, 0)), 5);

      // Missing, malformed, or impossible dates return null.
      expect(book.copyWith(clearExamDate: true).daysUntilExam(DateTime(2026, 6, 15)), isNull);
      expect(book.copyWith(examDateIso: 'not-a-date').daysUntilExam(DateTime(2026, 6, 15)), isNull);
      expect(book.copyWith(examDateIso: '2026-02-30').daysUntilExam(DateTime(2026, 2, 1)), isNull);
    });
  });

  group('EduBookshelfRepository & EduBookshelfNotifier', () {
    late Directory tempDir;
    late DateTime fakeNow;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edu_bookshelf_test_');
      fakeNow = DateTime.utc(2026, 5, 10, 12, 0, 0);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    ProviderContainer createContainer({EduBookshelfRootDirProvider? rootDir}) {
      final repo = EduBookshelfRepository(rootDir: rootDir ?? () async => tempDir);
      return ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
          eduBookshelfClockProvider.overrideWithValue(() => fakeNow),
        ],
      );
    }

    test('atomic save and reload roundtrip leaves no temporary files behind', () async {
      final container1 = createContainer();
      addTearDown(container1.dispose);
      final notifier1 = container1.read(eduBookshelfProvider.notifier);

      final calc = await notifier1.ensureSubject('高等数学', examDateIso: '2026-06-20');
      await notifier1.addMaterial(
        calc.id,
        const EduMaterialRecord(
          id: 'mat_1',
          fileName: '同济高数上_第3章.pdf',
          format: 'pdf',
          importedAt: '2026-05-10T12:00:00.000Z',
          pages: [
            EduSourcePageRecord(pageNumber: 14, label: 'P.14', text: '罗尔定理证明'),
            EduSourcePageRecord(pageNumber: 15, label: 'P.15', text: '拉格朗日中值定理'),
          ],
          questionCount: 8,
        ),
      );
      await notifier1.linkBoard(calc.id, 'board_calc_14');

      // Verify only the canonical file exists (no stray .tmp artifacts).
      final entries = await tempDir.list().toList();
      expect(entries.length, 1);
      expect(entries.single.path.endsWith(EduBookshelfRepository.defaultFileName), isTrue);

      final savedOnDisk = jsonDecode(await File(entries.single.path).readAsString()) as Map<String, dynamic>;
      expect(savedOnDisk['v'], 1);

      // Fresh container loads persisted data cleanly.
      final container2 = createContainer();
      addTearDown(container2.dispose);
      final notifier2 = container2.read(eduBookshelfProvider.notifier);
      await notifier2.ready;

      final reloaded = container2.read(eduBookshelfProvider);
      expect(reloaded.books.length, 1);
      expect(reloaded.activeSubjectId, calc.id);
      expect(reloaded.books.first.name, '高等数学');
      expect(reloaded.books.first.examDateIso, '2026-06-20');
      expect(reloaded.books.first.totalMaterials, 1);
      expect(reloaded.books.first.totalPages, 2);
      expect(reloaded.books.first.boardIds, ['board_calc_14']);
    });

    const oldMaterial = EduMaterialRecord(
      id: 'old',
      fileName: 'midterm.pdf',
      format: 'pdf',
      importedAt: '2026-05-10T12:00:00Z',
      questionCount: 2,
    );

    Future<EduSubjectBook> seedShelf() async {
      final container = createContainer();
      addTearDown(container.dispose);
      final shelf = container.read(eduBookshelfProvider.notifier);
      final book = await shelf.ensureSubject('数学', examDateIso: '2027-02-01');
      await shelf.addMaterial(book.id, oldMaterial);
      return container.read(eduBookshelfProvider).bookById(book.id)!;
    }

    test('concurrent imports share recovery after a failed initial read and preserve existing data', () async {
      final original = await seedShelf();
      var reads = 0;
      final container = createContainer(rootDir: () async {
        // A missing support directory lookup is not proof the shelf file is absent.
        if (++reads == 1) throw const PathNotFoundException('support', OSError('missing', 2));
        return tempDir;
      });
      addTearDown(container.dispose);
      final shelf = container.read(eduBookshelfProvider.notifier);
      final results = await Future.wait([shelf.ensureSubject('物理'), shelf.ensureSubject('化学')]);
      await shelf.addMaterial(results.first.id, oldMaterial.copyWith(id: 'new'));

      final persisted = await EduBookshelfRepository(rootDir: () async => tempDir).load();
      expect(persisted, container.read(eduBookshelfProvider));
      expect(persisted.bookById(original.id), original);
      expect(persisted.activeSubjectId, original.id);
      expect(persisted.bookByName('物理')!.materials.single.id, 'new');
      expect(persisted.bookByName('化学'), isNotNull);
    });

    test('persistent read failure blocks writes until recovery, including after reload', () async {
      final original = await seedShelf();
      final file = await EduBookshelfRepository(rootDir: () async => tempDir).storageFile();
      final before = await file.readAsBytes();
      var unavailable = true;
      final container = createContainer(rootDir: () async {
        if (unavailable) throw const FileSystemException('storage unavailable');
        return tempDir;
      });
      addTearDown(container.dispose);
      final shelf = container.read(eduBookshelfProvider.notifier);
      await expectLater(shelf.ensureSubject('物理'), throwsA(isA<EduBookshelfReadException>()));
      expect(container.read(eduBookshelfProvider).books, isEmpty);
      unavailable = false;
      await shelf.ready;
      expect(container.read(eduBookshelfProvider).books, [original]);

      unavailable = true;
      await expectLater(shelf.reload(), throwsA(isA<EduBookshelfReadException>()));
      await expectLater(shelf.removeMaterial(original.id, 'old'), throwsA(isA<EduBookshelfReadException>()));
      expect(container.read(eduBookshelfProvider).books, [original]);
      expect(await file.readAsBytes(), before);

      unavailable = false;
      await shelf.ensureSubject('物理');
      final reopened = await EduBookshelfRepository(rootDir: () async => tempDir).load();
      expect(reopened.books.first, original);
      expect(reopened.books.last.name, '物理');
    });

    test('batch deletion and undo retry failed reads without overwriting unseen imports', () async {
      final original = await seedShelf();
      final repo = EduBookshelfRepository(rootDir: () async => tempDir);
      var unavailable = true;
      final container = createContainer(rootDir: () async {
        if (unavailable) throw const FileSystemException('storage unavailable');
        return tempDir;
      });
      addTearDown(container.dispose);
      final shelf = container.read(eduBookshelfProvider.notifier);
      final selection = {original.id: {'old'}};
      await expectLater(shelf.removeMaterialsBySubject(selection), throwsA(isA<EduBookshelfReadException>()));
      expect((await repo.load()).books, [original]);

      unavailable = false;
      final deleting = shelf.removeMaterialsBySubject(selection);
      final reload = shelf.reload();
      final removed = await deleting;
      expect(removed[original.id], [oldMaterial]);
      final deleted = await reload;
      expect(deleted.bookById(original.id)!.materials, isEmpty);

      unavailable = true;
      await expectLater(shelf.reload(), throwsA(isA<EduBookshelfReadException>()));
      final added = oldMaterial.copyWith(id: 'other');
      final updated = deleted.copyWith(books: [original.copyWith(materials: [added])]);
      await repo.save(updated);
      await expectLater(shelf.restoreMaterialsBySubject(removed), throwsA(isA<EduBookshelfReadException>()));
      expect(container.read(eduBookshelfProvider), deleted);
      expect(await repo.load(), updated);

      unavailable = false;
      final restoring = shelf.restoreMaterialsBySubject(removed);
      await shelf.ready;
      expect(container.read(eduBookshelfProvider).bookById(original.id)!.materials, [oldMaterial, added]);
      expect(await restoring, isTrue);
      expect(await repo.load(), container.read(eduBookshelfProvider));
    });

    test('corrupt on-disk files recover cleanly to empty and allow fresh atomic saves', () async {
      final repo = EduBookshelfRepository(rootDir: () async => tempDir);
      final storageFile = await repo.storageFile();
      await storageFile.parent.create(recursive: true);

      // Case 1: truncated JSON.
      await storageFile.writeAsString('{"v":1,"books":[{"id":"broken"');
      expect(await repo.load(), EduBookshelfState.empty);

      // Case 2: invalid binary / UTF-8 bytes.
      await storageFile.writeAsBytes([0xFF, 0xFE, 0x00, 0x80]);
      expect(await repo.load(), EduBookshelfState.empty);

      // Case 3: unsupported schema version.
      await storageFile.writeAsString('{"v":99,"books":[]}');
      expect(await repo.load(), EduBookshelfState.empty);

      // Notifier recovers cleanly and writes valid v:1 JSON on next mutation.
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);
      await notifier.ready;
      expect(container.read(eduBookshelfProvider), EduBookshelfState.empty);

      final created = await notifier.ensureSubject('数据结构');
      expect(container.read(eduBookshelfProvider).books, [created]);

      final reloaded = await repo.load();
      expect(reloaded.books.length, 1);
      expect(reloaded.books.first.name, '数据结构');
    });

    test('ensureSubject deduplicates with case and whitespace normalization', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final first = await notifier.ensureSubject('  Linear   Algebra ');
      expect(first.name, 'Linear Algebra');

      final second = await notifier.ensureSubject('linear\u3000algebra');
      expect(second.id, first.id);
      expect(container.read(eduBookshelfProvider).books.length, 1);

      // Passing examDateIso on subsequent ensureSubject updates the existing book.
      final withExam = await notifier.ensureSubject('LINEAR ALGEBRA', examDateIso: '2026-06-25');
      expect(withExam.id, first.id);
      expect(withExam.examDateIso, '2026-06-25');

      // Calling again without examDateIso preserves the existing exam date.
      final preserved = await notifier.ensureSubject('linear algebra');
      expect(preserved.examDateIso, '2026-06-25');

      // Blank names throw ArgumentError.
      await expectLater(notifier.ensureSubject('  \u3000 '), throwsArgumentError);
    });

    test('setExamDate, renameSubject, archiveSubject, add/remove material, and linkBoard', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final math = await notifier.ensureSubject('高数');
      final phys = await notifier.ensureSubject('大学物理');
      expect(container.read(eduBookshelfProvider).activeSubjectId, math.id);

      // Set and clear exam date.
      await notifier.setExamDate(math.id, '2026-06-18');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.daysUntilExam(DateTime(2026, 6, 10)), 8);
      await notifier.setExamDate(math.id, '   ');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.examDateIso, isNull);

      // Add, upsert, and remove materials.
      const matA = EduMaterialRecord(
        id: 'm_a',
        fileName: '微积分.pdf',
        format: 'pdf',
        importedAt: '2026-05-10T12:00:00Z',
        pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: 'v1')],
        questionCount: 2,
      );
      await notifier.addMaterial(math.id, matA);
      await notifier.addMaterial(
        math.id,
        matA.copyWith(
          pages: const [
            EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: 'v2'),
            EduSourcePageRecord(pageNumber: 2, label: 'P.2', text: '新增页'),
          ],
          questionCount: 5,
        ),
      );
      var updatedMath = container.read(eduBookshelfProvider).bookById(math.id)!;
      expect(updatedMath.totalMaterials, 1);
      expect(updatedMath.totalPages, 2);
      expect(updatedMath.totalQuestions, 5);
      expect(updatedMath.materials.single.pages.first.text, 'v2');

      await notifier.removeMaterial(math.id, 'm_a');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.totalMaterials, 0);

      // Link & deduplicate whiteboard snapshots, then unlink.
      await notifier.linkBoard(math.id, 'board_1');
      await notifier.linkBoard(math.id, '  board_1 ');
      await notifier.linkBoard(math.id, '');
      await notifier.linkBoard(math.id, 'board_2');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.boardIds, ['board_1', 'board_2']);
      await notifier.unlinkBoard(math.id, 'board_1');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.boardIds, ['board_2']);

      // Rename subject (collision with another subject is ignored; valid rename succeeds).
      await notifier.renameSubject(math.id, '大学物理');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.name, '高数');
      await notifier.renameSubject(math.id, '  高等数学（上） ');
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.name, '高等数学（上）');

      // Archiving the active subject shifts activeSubjectId to remaining active subject.
      await notifier.archiveSubject(math.id, true);
      var state = container.read(eduBookshelfProvider);
      expect(state.bookById(math.id)!.archived, isTrue);
      expect(state.activeSubjectId, phys.id);
      expect(state.activeBooks.map((b) => b.id), [phys.id]);
      expect(state.archivedBooks.map((b) => b.id), [math.id]);

      // Unarchiving restores it cleanly.
      await notifier.archiveSubject(math.id, false);
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.archived, isFalse);
    });

    test('findSourcePage locates exact provenance pages across flexible queries', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final calc = await notifier.ensureSubject('高等数学');
      final linalg = await notifier.ensureSubject('Linear Algebra');

      await notifier.addMaterial(
        calc.id,
        const EduMaterialRecord(
          id: 'mat_calc',
          fileName: 'slides/微积分讲义.pdf',
          format: 'pdf',
          importedAt: '2026-05-10T12:00:00Z',
          pages: [
            EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '极限与连续'),
            EduSourcePageRecord(pageNumber: 14, label: 'P.14', text: '洛必达法则适用条件'),
          ],
        ),
      );
      await notifier.addMaterial(
        linalg.id,
        const EduMaterialRecord(
          id: 'mat_la',
          fileName: 'Lecture03_Eigenvalues.pdf',
          format: 'pdf',
          importedAt: '2026-05-10T12:00:00Z',
          pages: [
            EduSourcePageRecord(pageNumber: 14, label: 'P.14', text: 'Characteristic polynomial det(A - λI) = 0'),
          ],
        ),
      );

      // 1. Exact subject + filename + pageNumber.
      final exact = notifier.findSourcePage(
        subjectName: '高等数学',
        fileName: 'slides/微积分讲义.pdf',
        pageNumber: 14,
      );
      expect(exact?.text, '洛必达法则适用条件');

      // 2. Normalized subject + basename / stem matching.
      final byBasename = notifier.findSourcePage(
        subjectName: ' 高等数学 ',
        fileName: '微积分讲义.pdf',
        pageNumber: 14,
      );
      expect(byBasename?.text, '洛必达法则适用条件');

      final byStem = notifier.findSourcePage(
        subjectName: 'linear  algebra',
        fileName: 'lecture03_eigenvalues',
        pageNumber: 14,
      );
      expect(byStem?.text, 'Characteristic polynomial det(A - λI) = 0');

      // 3. Active subject takes precedence when subjectName & fileName are omitted.
      await notifier.setActiveSubject(linalg.id);
      final fromActive = notifier.findSourcePage(pageNumber: 14);
      expect(fromActive?.text, 'Characteristic polynomial det(A - λI) = 0');

      // 4. Full match includes owning book and material context.
      final richMatch = notifier.findSourcePageMatch(
        fileName: '微积分讲义.pdf',
        pageNumber: 1,
      );
      expect(richMatch?.book.id, calc.id);
      expect(richMatch?.material.id, 'mat_calc');
      expect(richMatch?.page.text, '极限与连续');

      // 5. Missing subject, file, page, or empty query returns null.
      expect(notifier.findSourcePage(subjectName: '不存在的科目', pageNumber: 14), isNull);
      expect(notifier.findSourcePage(subjectName: '高等数学', fileName: 'other.pdf', pageNumber: 14), isNull);
      expect(notifier.findSourcePage(subjectName: '高等数学', fileName: '微积分讲义.pdf', pageNumber: 99), isNull);
      expect(notifier.findSourcePage(), isNull);
    });

    test('cold-start mutation awaits hydration so pre-existing disk data is never clobbered', () async {
      final container1 = createContainer();
      addTearDown(container1.dispose);
      await container1.read(eduBookshelfProvider.notifier).ensureSubject('离散数学');

      // New container immediately calls ensureSubject without calling ready first.
      final container2 = createContainer();
      addTearDown(container2.dispose);
      await container2.read(eduBookshelfProvider.notifier).ensureSubject('操作系统');

      final books = container2.read(eduBookshelfProvider).books;
      expect(books.map((b) => b.name), ['离散数学', '操作系统']);
    });

    test('concurrent writes serialize cleanly and duplicate names in JSON drop dangling activeSubjectId', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      // Concurrent ensureSubject for same normalized name + distinct subjects.
      final results = await Future.wait([
        notifier.ensureSubject('linear algebra'),
        notifier.ensureSubject('  Linear  Algebra '),
        notifier.ensureSubject('计算机网络'),
      ]);
      expect(results[0].id, results[1].id);
      expect(container.read(eduBookshelfProvider).books.length, 2);

      // Casing-only rename of the same subject succeeds.
      await notifier.renameSubject(results[0].id, 'Linear Algebra');
      expect(container.read(eduBookshelfProvider).bookById(results[0].id)!.name, 'Linear Algebra');

      // Hand-edited JSON with duplicate subject names rejects the duplicate and clears its activeSubjectId.
      final parsed = EduBookshelfState.fromJson({
        'v': 1,
        'activeSubjectId': 'dup_id',
        'books': [
          {'id': 'orig_id', 'name': 'Math', 'updatedAt': '2026-05-10T00:00:00Z'},
          {'id': 'dup_id', 'name': ' math ', 'updatedAt': '2026-05-10T00:00:00Z'},
        ],
      });
      expect(parsed.books.map((b) => b.id), ['orig_id']);
      expect(parsed.activeSubjectId, isNull);
    });

    test('single and batch delete persist atomically and never resurrect after reload', () async {
      final spyRepo = _SpyBookshelfRepository(rootDir: () async => tempDir);
      final container1 = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(spyRepo),
          eduBookshelfClockProvider.overrideWithValue(() => fakeNow),
        ],
      );
      addTearDown(container1.dispose);
      final notifier1 = container1.read(eduBookshelfProvider.notifier);

      final math = await notifier1.ensureSubject('高等数学');
      const m1 = EduMaterialRecord(id: 'm1', fileName: '卷1.pdf', format: 'pdf', importedAt: '2026-05-10T01:00:00Z');
      const m2 = EduMaterialRecord(id: 'm2', fileName: '卷2.pdf', format: 'pdf', importedAt: '2026-05-10T02:00:00Z');
      const m3 = EduMaterialRecord(id: 'm3', fileName: '卷3.pdf', format: 'pdf', importedAt: '2026-05-10T03:00:00Z');
      const m4 = EduMaterialRecord(id: 'm4', fileName: '卷4.pdf', format: 'pdf', importedAt: '2026-05-10T04:00:00Z');
      await notifier1.addMaterial(math.id, m1);
      await notifier1.addMaterial(math.id, m2);
      await notifier1.addMaterial(math.id, m3);
      await notifier1.addMaterial(math.id, m4);

      // Single delete persists and returns true; deleting missing ID returns false without saving.
      final savesBeforeSingle = spyRepo.saveCount;
      expect(await notifier1.removeMaterial(math.id, 'm1'), isTrue);
      expect(spyRepo.saveCount - savesBeforeSingle, 1);
      expect(await notifier1.removeMaterial(math.id, 'missing'), isFalse);
      expect(spyRepo.saveCount - savesBeforeSingle, 1);

      // Batch delete persists in a single repository write and returns removed records in order.
      final savesBeforeBatch = spyRepo.saveCount;
      final removed = await notifier1.removeMaterials(math.id, {'m2', 'm4', 'nonexistent'});
      expect(spyRepo.saveCount - savesBeforeBatch, 1);
      expect(removed, [m2, m4]);
      expect(container1.read(eduBookshelfProvider).bookById(math.id)!.materials, [m3]);

      // Cold-restart container loads persisted state: deleted items do NOT resurrect.
      final container2 = createContainer();
      addTearDown(container2.dispose);
      await container2.read(eduBookshelfProvider.notifier).ready;
      expect(container2.read(eduBookshelfProvider).bookById(math.id)!.materials, [m3]);
    });

    test('save failure on removeMaterial / removeMaterials / restoreMaterials leaves state untouched and throws', () async {
      final spyRepo = _SpyBookshelfRepository(rootDir: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(spyRepo),
          eduBookshelfClockProvider.overrideWithValue(() => fakeNow),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final math = await notifier.ensureSubject('高等数学');
      const m1 = EduMaterialRecord(id: 'm1', fileName: '卷1.pdf', format: 'pdf', importedAt: '2026-05-10T01:00:00Z');
      const m2 = EduMaterialRecord(id: 'm2', fileName: '卷2.pdf', format: 'pdf', importedAt: '2026-05-10T02:00:00Z');
      await notifier.addMaterial(math.id, m1);
      await notifier.addMaterial(math.id, m2);
      final stateBeforeFailure = container.read(eduBookshelfProvider);

      // Simulate disk write failure on removeMaterial & removeMaterials.
      spyRepo.failNextSave = true;
      await expectLater(notifier.removeMaterial(math.id, 'm1'), throwsA(isA<FileSystemException>()));
      expect(container.read(eduBookshelfProvider), stateBeforeFailure);
      expect((await spyRepo.load()).bookById(math.id)!.materials, [m1, m2]);

      await expectLater(notifier.removeMaterials(math.id, {'m1', 'm2'}), throwsA(isA<FileSystemException>()));
      expect(container.read(eduBookshelfProvider), stateBeforeFailure);
      expect((await spyRepo.load()).bookById(math.id)!.materials, [m1, m2]);

      // Queue remains healthy after failures: once disk recovers, deletion persists cleanly.
      spyRepo.failNextSave = false;
      final removed = await notifier.removeMaterials(math.id, {'m1'});
      expect(removed, [m1]);
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.materials, [m2]);

      // Simulate disk write failure during restoreMaterials: memory remains unchanged and error propagates.
      spyRepo.failNextSave = true;
      await expectLater(notifier.restoreMaterials(math.id, removed), throwsA(isA<FileSystemException>()));
      expect(container.read(eduBookshelfProvider).bookById(math.id)!.materials, [m2]);
      expect((await spyRepo.load()).bookById(math.id)!.materials, [m2]);
    });

    test('undo restores original shelf order and leaves the latest import last', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);
      final math = await notifier.ensureSubject('数学');
      EduMaterialRecord material(String id) =>
          EduMaterialRecord(id: id, fileName: '$id.pdf', format: 'pdf', importedAt: fakeNow.toIso8601String());
      final a = material('A');
      final b = material('B');
      final c = material('C');
      List<EduMaterialRecord> materials() => container.read(eduBookshelfProvider).bookById(math.id)!.materials;

      await notifier.addMaterial(math.id, a);
      await notifier.addMaterial(math.id, b);
      expect(materials(), [a, b]);
      final removed = await notifier.removeMaterials(math.id, {'A'});
      expect(materials(), [b]);
      await notifier.addMaterial(math.id, c);
      expect(materials(), [b, c]);
      expect(await notifier.restoreMaterials(math.id, removed), isTrue);
      expect(materials(), [a, b, c]);
      expect((await notifier.reload()).bookById(math.id)!.materials, [a, b, c]);
    });

    test('batch undo preserves each subject order and skips other deletions', () async {
      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);
      final math = await notifier.ensureSubject('数学');
      final physics = await notifier.ensureSubject('物理');
      for (final id in ['A', 'B', 'C', 'D']) {
        final material = EduMaterialRecord(id: id, fileName: '$id.pdf', format: 'pdf', importedAt: '');
        await notifier.addMaterial(math.id, material);
        await notifier.addMaterial(physics.id, material);
      }
      final removed = await notifier.removeMaterialsBySubject({
        math.id: {'D', 'B'},
        physics.id: {'C', 'A'},
      });
      await notifier.removeMaterial(math.id, 'A');
      await notifier.addMaterial(
        math.id,
        const EduMaterialRecord(id: 'E', fileName: 'E.pdf', format: 'pdf', importedAt: ''),
      );
      expect(await notifier.restoreMaterialsBySubject(removed), isTrue);
      final restored = await notifier.reload();
      expect(restored.bookById(math.id)!.materials.map((m) => m.id), ['B', 'C', 'D', 'E']);
      expect(restored.bookById(physics.id)!.materials.map((m) => m.id), ['A', 'B', 'C', 'D']);
    });

    test('restoreMaterials surgically re-inserts missing IDs without clobbering materials added during undo window', () async {
      final spyRepo = _SpyBookshelfRepository(rootDir: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(spyRepo),
          eduBookshelfClockProvider.overrideWithValue(() => fakeNow),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final math = await notifier.ensureSubject('高等数学');
      const m1 = EduMaterialRecord(id: 'm1', fileName: '旧卷1.pdf', format: 'pdf', importedAt: '2026-05-10T01:00:00Z');
      const m2 = EduMaterialRecord(id: 'm2', fileName: '旧卷2.pdf', format: 'pdf', importedAt: '2026-05-10T02:00:00Z');
      const m3 = EduMaterialRecord(id: 'm3', fileName: '保留卷3.pdf', format: 'pdf', importedAt: '2026-05-10T03:00:00Z');
      await notifier.addMaterial(math.id, m1);
      await notifier.addMaterial(math.id, m2);
      await notifier.addMaterial(math.id, m3);

      // Delete m1 and m2.
      final removed = await notifier.removeMaterials(math.id, {'m1', 'm2'});
      expect(removed, [m1, m2]);

      // Before undo, user imports m4 and a fresh replacement with id 'm2'.
      const m4 = EduMaterialRecord(id: 'm4', fileName: '期间新增卷4.pdf', format: 'pdf', importedAt: '2026-05-10T05:00:00Z');
      const m2New = EduMaterialRecord(id: 'm2', fileName: '新版卷2.pdf', format: 'pdf', importedAt: '2026-05-10T06:00:00Z');
      await notifier.addMaterial(math.id, m4);
      await notifier.addMaterial(math.id, m2New);

      // Surgical undo inserts m1 (missing), preserves m4, and does NOT overwrite m2New with stale m2.
      final savesBeforeRestore = spyRepo.saveCount;
      expect(await notifier.restoreMaterials(math.id, removed), isTrue);
      expect(spyRepo.saveCount - savesBeforeRestore, 1);

      final afterUndo = container.read(eduBookshelfProvider).bookById(math.id)!.materials;
      expect(afterUndo, [m1, m3, m4, m2New]);
      expect((await spyRepo.load()).bookById(math.id)!.materials, [m1, m3, m4, m2New]);

      // Calling restoreMaterials again when all IDs already exist is a no-op with zero writes.
      final savesBeforeNoop = spyRepo.saveCount;
      expect(await notifier.restoreMaterials(math.id, removed), isFalse);
      expect(spyRepo.saveCount, savesBeforeNoop);
    });

    test('deleting bookshelf records never deletes external files or subject boards', () async {
      final externalUserFile = File('${tempDir.path}${Platform.pathSeparator}user_original_exam.pdf');
      await externalUserFile.writeAsString('original pdf bytes');

      final container = createContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final math = await notifier.ensureSubject('高等数学');
      await notifier.linkBoard(math.id, 'board_keep');
      await notifier.addMaterial(
        math.id,
        EduMaterialRecord(
          id: 'mat_ref',
          fileName: externalUserFile.path,
          format: 'pdf',
          importedAt: '2026-05-10T01:00:00Z',
        ),
      );

      expect(await notifier.removeMaterial(math.id, 'mat_ref'), isTrue);
      expect(await externalUserFile.exists(), isTrue);
      expect(await externalUserFile.readAsString(), 'original pdf bytes');
      final book = container.read(eduBookshelfProvider).bookById(math.id)!;
      expect(book.materials, isEmpty);
      expect(book.boardIds, ['board_keep']);
    });
  });
}
