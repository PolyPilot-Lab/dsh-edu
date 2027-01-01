import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingBookshelfRepository extends EduBookshelfRepository {
  _FailingBookshelfRepository({required super.rootDir, required this.shouldFail});

  bool Function() shouldFail;

  @override
  Future<void> save(EduBookshelfState state) async {
    if (shouldFail()) {
      throw const FileSystemException('Simulated read-only disk');
    }
    return super.save(state);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduOnboardingProfile pure model', () {
    test('normalizes, deduplicates, and caps subject selection', () {
      final list = sanitizeEduOnboardingSubjects([
        '  高等数学 ',
        '高等数学',
        '',
        '线性代数',
        '概率统计',
        '大学物理',
        '数据结构与算法',
        '离散数学',
        '操作系统',
        '化学',
        '英语',
        '溢出学科',
      ]);
      expect(list.length, eduOnboardingMaxSubjects);
      expect(list.first, '高等数学');
      expect(list, isNot(contains('溢出学科')));
    });

    test('computes exam countdown days accurately and rejects invalid dates', () {
      final now = DateTime(2027, 1, 1, 22, 0);
      final iso = eduSuggestedExamDateIso(now, 45);
      expect(iso, '2027-02-15');

      final profile = EduOnboardingProfile(
        stage: EduStudyStage.postgrad,
        examLabel: '考研初试',
        examDateIso: iso,
      );
      expect(profile.daysUntilExam(now), 45);
      expect(profile.buildTutorProfileSummary(now: now), contains('考研初试：2027-02-15（还有 45 天）'));

      final invalid = profile.copyWith(examDateIso: '2027-02-30');
      expect(invalid.examDateIso, isNull);
      expect(invalid.daysUntilExam(now), isNull);
    });

    test('JSON round-trips faithfully for every paperStyle including plain and tolerates malformed payloads', () {
      for (final paper in EduPaperPreference.values) {
        final original = EduOnboardingProfile(
          completed: true,
          skipped: false,
          stage: EduStudyStage.competition,
          subjects: const ['高等数学', '离散数学'],
          examLabel: '竞赛初赛',
          examDateIso: '2027-04-01',
          tutorStyle: EduTutorStyle.strictClosedBook,
          paperStyle: paper,
          writingPace: EduWritingPace.slow,
          voiceLecturingEnabled: false,
          ambientAudioEnabled: true,
          sandboxInteractions: const {'equation', 'ink'},
          completedMilestones: const {EduFirstDayMilestone.tryInteractiveBoard},
          checklistDismissed: false,
          updatedAtIso: '2027-01-01T14:00:00.000Z',
        );
        final encoded = original.toJson();
        final decoded = EduOnboardingProfile.tryFromJson(encoded);
        expect(decoded, original, reason: 'Round-trip failed for paperStyle=$paper');
        expect(decoded!.paperStyle, paper);
      }

      expect(EduPaperPreference.parse('plain'), EduPaperPreference.plain);
      expect(EduOnboardingProfile.tryFromJson('not-json'), isNull);
      expect(EduOnboardingProfile.tryFromJson(42), isNull);
    });

    test('every curated starter lesson parses strictly with real labs and expectedAnswer', () {
      // 1. Calculus branch -> expr_calculus lab + expectedAnswer='2'
      for (final style in EduTutorStyle.values) {
        final calc = eduStarterLessonFor(subject: '高等数学', style: style);
        expect(calc.promptToTutor, contains(style.directiveZh));
        final doc = parseEduBoard(calc.boardJson);
        expect(doc, isNotNull);
        expect(doc!.revealStepByStep, isTrue);
        expect(doc.columns.length, 2);
        expect(doc.steps.length, 3);
        final lab = doc.steps.first.lab;
        expect(lab, isA<EduLabExprCalculus>());
        final spec = (lab! as EduLabExprCalculus).spec;
        expect(spec.isValidExpr, isTrue);
        expect(spec.expr, 'x^2 - 2*x - 3');
        expect(spec.evalY(1.0), closeTo(-4.0, 1e-6));
        expect(spec.evalSlope(1.0), closeTo(0.0, 1e-6));
        expect(spec.isGoalSatisfied(1.0), isTrue);
        final check = doc.steps.last.closedBook;
        expect(check, isNotNull);
        expect(check!.expectedAnswer, '2');
        expect(check.variantKey, isNotEmpty);
      }

      // 2. Linear algebra branch -> vector_plane lab + expectedAnswer='10'
      final linalg = eduStarterLessonFor(subject: '线性代数');
      final linalgDoc = parseEduBoard(linalg.boardJson);
      expect(linalgDoc, isNotNull);
      final vecLab = linalgDoc!.steps.first.lab;
      expect(vecLab, isA<EduLabVectorPlane>());
      final plane = vecLab! as EduLabVectorPlane;
      expect(plane.vectors.length, 2);
      expect(plane.matrix, [2.0, 1.0, 0.0, 1.5]);
      expect(plane.determinant, closeTo(3.0, 1e-6));
      expect(linalgDoc.steps.last.closedBook?.expectedAnswer, '10');

      // 3. Algorithms / CS branch -> closedBook expectedAnswer='10'
      final algo = eduStarterLessonFor(subject: '数据结构与算法');
      final algoDoc = parseEduBoard(algo.boardJson);
      expect(algoDoc, isNotNull);
      expect(algoDoc!.steps.length, 3);
      expect(algoDoc.steps.last.closedBook?.expectedAnswer, '10');

      // 4. General fallback branch (e.g. physics/chemistry/empty)
      for (final subj in ['大学物理', '化学', '']) {
        final general = eduStarterLessonFor(subject: subj);
        final generalDoc = parseEduBoard(general.boardJson);
        expect(generalDoc, isNotNull, reason: 'Fallback parse failed for "$subj"');
        expect(generalDoc!.columns.length, 2);
        expect(generalDoc.steps.length, 3);
      }
    });
  });

  group('EduOnboardingController persistence & bookshelf sync', () {
    test('persists edits across container rebuilds and populates EduBookshelfNotifier', () async {
      final tmpDir = Directory.systemTemp.createTempSync('edu_onboarding_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final fixedNow = DateTime.utc(2027, 1, 1, 14, 15);
      final repo = EduBookshelfRepository(rootDir: () async => tmpDir);

      final container1 = ProviderContainer(
        overrides: [
          eduOnboardingClockProvider.overrideWithValue(() => fixedNow),
          eduBookshelfRepoProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container1.dispose);

      final controller = container1.read(eduOnboardingProvider.notifier);
      await controller.ready;

      await controller.setStage(EduStudyStage.postgrad);
      await controller.toggleSubject('英语');
      await controller.addCustomSubject('自动控制原理');
      await controller.setExamGoal(label: '考研初试', examDateIso: '2027-06-15');
      await controller.setTutorStyle(EduTutorStyle.strictClosedBook);
      await controller.setPaperStyle(EduPaperPreference.plain);
      await controller.setWritingPace(EduWritingPace.slow);
      await controller.setAmbientAudio(true);
      await controller.recordSandboxInteraction('equation');
      await controller.completeOnboarding();

      // Bookshelf should now contain the real personalized subject notebooks + exam date.
      final shelf = container1.read(eduBookshelfProvider);
      expect(shelf.books.map((b) => b.name), containsAll(['高等数学', '线性代数', '概率统计', '自动控制原理']));
      expect(shelf.books.map((b) => b.name), isNot(contains('英语')));
      expect(shelf.books.every((b) => b.examDateIso == '2027-06-15'), isTrue);
      expect(shelf.activeSubject?.name, '高等数学');

      // Trying the sandbox automatically checked off the first day-one milestone.
      expect(
        container1.read(eduOnboardingProvider).profile.completedMilestones,
        contains(EduFirstDayMilestone.tryInteractiveBoard),
      );

      // Rehydrating in a fresh ProviderContainer restores every saved preference including plain paper.
      final container2 = ProviderContainer(
        overrides: [
          eduOnboardingClockProvider.overrideWithValue(() => fixedNow),
          eduBookshelfRepoProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container2.dispose);
      await container2.read(eduOnboardingProvider.notifier).ready;
      final restored = container2.read(eduOnboardingProvider).profile;
      expect(restored.completed, isTrue);
      expect(restored.stage, EduStudyStage.postgrad);
      expect(restored.subjects, ['高等数学', '线性代数', '概率统计', '自动控制原理']);
      expect(restored.examDateIso, '2027-06-15');
      expect(restored.tutorStyle, EduTutorStyle.strictClosedBook);
      expect(restored.paperStyle, EduPaperPreference.plain);
      expect(restored.writingPace, EduWritingPace.slow);
      expect(restored.ambientAudioEnabled, isTrue);
      expect(restored.sandboxInteractions, contains('equation'));
    });

    test('recordSandboxInteraction waits for async hydration and never overwrites an existing profile', () async {
      final existing = const EduOnboardingProfile(
        completed: true,
        stage: EduStudyStage.postgrad,
        subjects: ['自动控制原理', '高等数学'],
        examLabel: '考研初试',
        examDateIso: '2027-12-20',
        tutorStyle: EduTutorStyle.strictClosedBook,
        paperStyle: EduPaperPreference.plain,
      );
      final encodedExisting = jsonEncode(existing.toJson());
      final readGate = Completer<String?>();
      String? lastWritten;

      final container = ProviderContainer(
        overrides: [
          eduOnboardingPrefsReaderProvider.overrideWithValue((_) => readGate.future),
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
            lastWritten = value;
            return true;
          }),
        ],
      );
      addTearDown(container.dispose);

      // Call recordSandboxInteraction immediately BEFORE hydration completes!
      final ctrl = container.read(eduOnboardingProvider.notifier);
      final recordFuture = ctrl.recordSandboxInteraction('equation');

      // Nothing should have been written before hydration returned.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(lastWritten, isNull);

      // Now finish slow hydration with the old profile.
      readGate.complete(encodedExisting);
      final ok = await recordFuture;
      expect(ok, isTrue);

      final merged = container.read(eduOnboardingProvider).profile;
      expect(merged.completed, isTrue);
      expect(merged.stage, EduStudyStage.postgrad);
      expect(merged.subjects, ['自动控制原理', '高等数学']);
      expect(merged.examDateIso, '2027-12-20');
      expect(merged.paperStyle, EduPaperPreference.plain);
      expect(merged.sandboxInteractions, contains('equation'));
      expect(merged.completedMilestones, contains(EduFirstDayMilestone.tryInteractiveBoard));

      final persisted = EduOnboardingProfile.tryFromJson(lastWritten);
      expect(persisted, isNotNull);
      expect(persisted!.subjects, ['自动控制原理', '高等数学']);
      expect(persisted.examDateIso, '2027-12-20');
    });

    test('skipping onboarding preserves existing bookshelf subjects and exam dates untouched', () async {
      final tmpDir = Directory.systemTemp.createTempSync('edu_onboarding_skip_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final repo = EduBookshelfRepository(rootDir: () async => tmpDir);

      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      // Pre-populate user's real bookshelf with custom subject and exam date.
      final shelfNotifier = container.read(eduBookshelfProvider.notifier);
      await shelfNotifier.ready;
      final existingBook = await shelfNotifier.ensureSubject('高等数学', examDateIso: '2027-06-07');
      await shelfNotifier.setActiveSubject(existingBook.id);

      // Start onboarding, pick a different exam date & subjects, then tap Skip.
      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;
      await ctrl.setStage(EduStudyStage.postgrad);
      await ctrl.setExamGoal(label: '临时修改', examDateIso: '2027-09-09');
      await ctrl.completeOnboarding(skipped: true);

      // Existing bookshelf must be 100% untouched: no new books, examDateIso preserved!
      final shelf = container.read(eduBookshelfProvider);
      expect(shelf.books.length, 1);
      expect(shelf.books.single.id, existingBook.id);
      expect(shelf.books.single.name, '高等数学');
      expect(shelf.books.single.examDateIso, '2027-06-07');
      expect(shelf.activeSubjectId, existingBook.id);
      expect(container.read(eduOnboardingProvider).profile.skipped, isTrue);
      expect(container.read(eduOnboardingProvider).profile.completed, isTrue);

      // Calling applyProfileToBookshelf directly with a skipped profile is also a no-op.
      await applyProfileToBookshelf(shelfNotifier, container.read(eduOnboardingProvider).profile);
      expect(container.read(eduBookshelfProvider).books.length, 1);
      expect(container.read(eduBookshelfProvider).books.single.examDateIso, '2027-06-07');
    });

    test('completeOnboarding fails honestly when prefs.setString returns false or throws', () async {
      // Case 1: setString returns false.
      var allowSave = false;
      final containerFalse = ProviderContainer(
        overrides: [
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async => allowSave),
        ],
      );
      addTearDown(containerFalse.dispose);
      final ctrl1 = containerFalse.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;

      await expectLater(
        ctrl1.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(containerFalse.read(eduOnboardingProvider).profile.completed, isFalse);

      // Retrying once storage recovers succeeds cleanly.
      allowSave = true;
      await ctrl1.completeOnboarding(syncBookshelf: false);
      expect(containerFalse.read(eduOnboardingProvider).profile.completed, isTrue);

      // Case 2: setString throws an exception.
      final containerThrow = ProviderContainer(
        overrides: [
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, _) async {
            throw StateError('Disk full');
          }),
        ],
      );
      addTearDown(containerThrow.dispose);
      final ctrl2 = containerThrow.read(eduOnboardingProvider.notifier);
      await ctrl2.ready;

      await expectLater(
        ctrl2.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(containerThrow.read(eduOnboardingProvider).profile.completed, isFalse);
    });

    test('completeOnboarding fails honestly and rolls back bookshelf when bookshelf sync fails', () async {
      final tmpDir = Directory.systemTemp.createTempSync('edu_onboarding_sync_fail_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      var failDisk = true;
      final repo = _FailingBookshelfRepository(
        rootDir: () async => tmpDir,
        shouldFail: () => failDisk,
      );
      var prefsWrites = 0;

      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            prefsWrites++;
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;

      await expectLater(
        ctrl.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      // Must NOT mark completed or write completed=true to prefs, and bookshelf reloads to empty disk truth.
      expect(container.read(eduOnboardingProvider).profile.completed, isFalse);
      expect(prefsWrites, 0);
      expect(container.read(eduBookshelfProvider).books, isEmpty);

      // Once storage recovers, retrying succeeds and creates the bookshelf cleanly.
      failDisk = false;
      await ctrl.completeOnboarding(syncBookshelf: true);
      expect(container.read(eduOnboardingProvider).profile.completed, isTrue);
      expect(container.read(eduBookshelfProvider).books, isNotEmpty);
    });

    test('checklist dismissal and replayOnboarding behave cleanly without erasing subjects', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;

      await ctrl.setSubjects(['量子力学']);
      await ctrl.completeOnboarding(syncBookshelf: false);
      expect(container.read(eduOnboardingProvider).profile.shouldShowFirstDayChecklist, isTrue);

      await ctrl.dismissChecklist();
      expect(container.read(eduOnboardingProvider).profile.shouldShowFirstDayChecklist, isFalse);

      await ctrl.replayOnboarding();
      final replayed = container.read(eduOnboardingProvider).profile;
      expect(replayed.completed, isFalse);
      expect(replayed.shouldShowFirstDayChecklist, isTrue);
      expect(replayed.subjects, ['量子力学']);
    });
  });
}
