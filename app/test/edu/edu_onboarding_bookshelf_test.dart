import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const profile = EduOnboardingProfile(subjects: ['A', 'B'], examDateIso: '2027-06-30');
  const material = EduMaterialRecord(
    id: 'paper',
    fileName: 'paper.txt',
    format: 'txt',
    importedAt: '2027-01-01T12:00:00Z',
    questionCount: 1,
  );

  late ProviderContainer container;
  late EduOnboardingController controller;
  late EduBookshelfNotifier shelf;
  late EduBookshelfRepository disk;
  late Future<bool> Function() writeProfile;
  void Function()? beforeIO;

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('edu_onboarding_queue_');
    addTearDown(() => dir.delete(recursive: true));
    // Read through an independent repository so assertions cannot trigger a pending retry.
    disk = EduBookshelfRepository(rootDir: () async => dir);
    beforeIO = null;
    writeProfile = () async => false;
    final repo = EduBookshelfRepository(
      rootDir: () async {
        beforeIO?.call();
        return dir;
      },
    );
    container = ProviderContainer(
      overrides: [
        eduBookshelfRepoProvider.overrideWithValue(repo),
        eduOnboardingPrefsReaderProvider.overrideWithValue((_) async => jsonEncode(profile.toJson())),
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) => writeProfile()),
      ],
    );
    addTearDown(container.dispose);
    controller = container.read(eduOnboardingProvider.notifier);
    shelf = container.read(eduBookshelfProvider.notifier);
    await Future.wait([controller.ready, shelf.ready]);
  });

  Future<void> expectFailure({bool skipped = false}) => expectLater(
    controller.completeOnboarding(skipped: skipped),
    throwsA(isA<EduOnboardingPersistenceException>()),
  );

  ProviderContainer peer({EduBookshelfRootDirProvider? rootDir, Future<bool> Function()? write}) {
    final other = ProviderContainer(
      overrides: [
        eduBookshelfRepoProvider.overrideWithValue(EduBookshelfRepository(rootDir: rootDir ?? disk.rootDir)),
        eduOnboardingPrefsReaderProvider.overrideWithValue((_) async => jsonEncode(profile.toJson())),
        eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async => write == null || await write()),
      ],
    );
    addTearDown(other.dispose);
    return other;
  }

  test('rollback clearing an empty shelf cannot erase a simultaneous import through another repository', () async {
    final deleting = Completer<void>();
    final release = Completer<void>();
    var io = 0;
    final other = peer(rootDir: () async {
      if (io > 0 && --io == 0) {
        deleting.complete();
        await release.future;
      }
      return disk.rootDir();
    });
    final undoer = other.read(eduBookshelfProvider.notifier);
    final provisional = await undoer.ensureSubject('A');
    await shelf.ready;
    io = 2; // Pause the clear after reading the provisional book.
    final rollback = undoer.updateAtomic((_) => EduBookshelfState.empty, rollback: true, clearIfEmpty: true);
    await deleting.future;
    final importFuture = shelf.ensureSubjectAndAddMaterial('A', (_) => material);
    await Future<void>.delayed(Duration.zero);
    release.complete();
    await rollback;
    final saved = await importFuture;
    expect(saved.book.id, isNot(provisional.id));
    expect((await disk.load()).books.single.materials, [material]);
    await undoer.ready;
    expect(other.read(eduBookshelfProvider), container.read(eduBookshelfProvider));
  });

  test('stale controllers refresh before persisting, deleting or undoing across repositories', () async {
    final a = await shelf.ensureSubject('A');
    await shelf.addMaterial(a.id, material);
    final other = peer();
    final writer = other.read(eduBookshelfProvider.notifier);
    await writer.ready;
    final removed = await shelf.removeMaterials(a.id, {material.id});
    await writer.persistCurrent();
    expect((await disk.load()).books.single.materials, isEmpty);
    final newPaper = material.copyWith(id: 'second');
    await writer.addMaterial(a.id, newPaper);
    expect(await shelf.restoreMaterials(a.id, removed), isTrue);
    expect((await disk.load()).books.single.materials, [material, newPaper]);
    expect(await writer.removeMaterial(a.id, 'second'), isTrue);
    expect((await disk.load()).books.single.materials, [material]);
  });

  test('an external write during an import rejects the stale edit and allows a safe retry', () async {
    final a = await shelf.ensureSubject('A');
    final before = await disk.load();
    final changed = before.copyWith(books: [a.copyWith(examDateIso: '2027-05-01')]);
    late Future<void> externalWrite;
    final importing = shelf.ensureSubjectAndAddMaterial('A', (_) {
      // Queue an independent disk write after lookup, before the notifier saves.
      externalWrite = disk.save(changed);
      return material;
    });
    await expectLater(importing, throwsStateError);
    await externalWrite;
    expect(await disk.load(), changed);
    await shelf.addMaterial(a.id, material);
    final latest = (await disk.load()).books.single;
    expect(latest.examDateIso, '2027-05-01');
    expect(latest.materials, [material]);
  });

  test('a failed compensation survives provider disposal and is recovered before Skip', () async {
    final original = await shelf.ensureSubject('A', examDateIso: '2027-02-01');
    writeProfile = () async {
      beforeIO = () => throw const FileSystemException('offline');
      return false;
    };
    await expectFailure();
    expect((await disk.load()).bookByName('B'), isNotNull);
    container.dispose();
    final restarted = peer();
    final next = restarted.read(eduOnboardingProvider.notifier);
    expect((await next.completeOnboarding(skipped: true)).skipped, isTrue);
    expect((await disk.load()).books, [original]);
    expect(restarted.read(eduBookshelfProvider).books, [original]);
  });

  test('a second controller completes only after the first controller rolls back', () async {
    final inPrefs = Completer<void>();
    final release = Completer<bool>();
    writeProfile = () {
      inPrefs.complete();
      return release.future;
    };
    final first = expectFailure();
    await inPrefs.future;
    final other = peer();
    final next = other.read(eduOnboardingProvider.notifier);
    await other.read(eduBookshelfProvider.notifier).ready;
    final second = next.completeOnboarding();
    await Future<void>.delayed(Duration.zero);
    release.complete(false);
    await first;
    expect((await second).completed, isTrue);
    final latest = await disk.load();
    expect(latest.books.map((book) => book.name), ['A', 'B']);
    expect(latest.books.every((book) => book.examDateIso == profile.examDateIso), isTrue);
    expect(other.read(eduBookshelfProvider), latest);
  });

  test('failed imports report the storage error and publish no provisional material', () async {
    final a = await shelf.ensureSubject('A');
    final initial = container.read(eduBookshelfProvider);
    beforeIO = () => throw const FileSystemException('write failed');
    await expectLater(shelf.addMaterial(a.id, material), throwsA(isA<FileSystemException>()));
    await expectLater(
      EduMaterialIntakePipeline.persistToBookshelf(
        bookshelf: shelf,
        subjectName: 'B',
        analyzed: EduMaterialIntakePipeline.analyze(fileName: 'new.txt', rawText: '1. 求 2+2 的值'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(container.read(eduBookshelfProvider), initial);
    expect(await disk.load(), initial);
  });

  test('rollback restores the exam of B created by a queued writer during the save of A', () async {
    late Future<EduBookshelfState> barrier;
    late Future<EduSubjectBook> createB;
    beforeIO = () {
      beforeIO = null;
      // The read is ordered behind the in-flight save of A. Both callers
      // request B before this read completes, with the user queued first.
      barrier = shelf.updateAtomic((current) => current);
      createB = shelf.ensureSubject('b', examDateIso: '2027-02-01');
    };
    late String? appliedExam;
    writeProfile = () async {
      appliedExam = container.read(eduBookshelfProvider).bookByName('B')?.examDateIso;
      return false;
    };

    await expectFailure();
    await barrier;
    final original = await createB;
    expect(appliedExam, profile.examDateIso);
    expect(original.examDateIso, '2027-02-01');
    for (final state in [container.read(eduBookshelfProvider), await disk.load()]) {
      expect(state.books, [original]);
    }
  });

  test('the final durability write includes an import queued during the last subject save', () async {
    writeProfile = () async => true;
    expect(await controller.setSubjects(['A']), isTrue);
    final existing = await shelf.ensureSubject('existing');
    late Future<EduBookshelfState> imported;
    beforeIO = () {
      beforeIO = null;
      imported = shelf.updateAtomic((current) {
        final a = current.bookByName('A')!;
        return current.copyWith(books: [existing, a.copyWith(materials: [material])]);
      });
    };

    await controller.completeOnboarding();
    final expected = await imported;
    expect(expected.bookByName('A')!.materials.single.id, material.id);
    expect(container.read(eduBookshelfProvider), expected);
    expect(await disk.load(), expected);
  });

  test('rollback keeps a newly created subject selected by the user during completion', () async {
    late String selected;
    writeProfile = () async {
      selected = container.read(eduBookshelfProvider).bookByName('B')!.id;
      await shelf.setActiveSubject(selected);
      return false;
    };

    await expectFailure();
    for (final state in [container.read(eduBookshelfProvider), await disk.load()]) {
      expect(state.books.single.id, selected);
      expect(state.books.single.examDateIso, isNull);
      expect(state.activeSubjectId, selected);
    }
  });

  test('one failed rollback read retries the undo without losing a concurrent import', () async {
    final a = await shelf.ensureSubject('A', examDateIso: '2027-02-01');
    writeProfile = () async {
      await shelf.addMaterial(a.id, material);
      beforeIO = () {
        beforeIO = null;
        throw const FileSystemException('temporary rollback read failure');
      };
      return false;
    };

    await expectFailure();
    for (final state in [container.read(eduBookshelfProvider), await disk.load()]) {
      expect(state.books.single.id, a.id);
      expect(state.books.single.examDateIso, '2027-02-01');
      expect(state.books.single.materials.single.id, material.id);
    }
  });

  for (final recoverOnSkip in [false, true]) {
    final operation = recoverOnSkip ? 'Skip' : 'the next shelf write';
    test('persistent rollback read failure defers undo until $operation and preserves newer disk edits', () async {
      final a = await shelf.ensureSubject('A', examDateIso: '2027-02-01');
      writeProfile = () async {
        beforeIO = () => throw const FileSystemException('offline');
        return false;
      };

      await expectFailure();
      writeProfile = () async => true;
      await expectFailure(skipped: true);
      expect(container.read(eduOnboardingProvider).profile.completed, isFalse);
      await expectLater(shelf.ensureSubject('blocked'), throwsA(isA<EduBookshelfReadException>()));
      final provisional = await disk.load();
      expect(provisional.bookByName('B'), isNotNull);
      expect(provisional.bookByName('blocked'), isNull);

      // A different writer changed the exam and added a paper while the
      // original repository could not read. An old snapshot would lose both.
      final edited = provisional.bookById(a.id)!.copyWith(examDateIso: '2027-08-10', materials: [material]);
      await disk.save(provisional.copyWith(books: [edited, provisional.bookByName('B')!]));
      beforeIO = null;
      if (recoverOnSkip) {
        final saved = await controller.completeOnboarding(skipped: true);
        expect(saved.skipped, isTrue);
      } else {
        await shelf.ensureSubject('C');
      }

      for (final state in [container.read(eduBookshelfProvider), await disk.load()]) {
        expect(state.bookById(a.id), edited);
        expect(state.bookByName('B'), isNull);
        expect(state.bookByName('C') != null, !recoverOnSkip);
        expect(state.activeSubjectId, a.id);
      }
    });
  }
}
