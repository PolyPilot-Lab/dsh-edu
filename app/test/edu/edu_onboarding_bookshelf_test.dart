import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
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
