import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

    test('JSON round-trips faithfully and tolerates malformed payloads', () {
      const original = EduOnboardingProfile(
        completed: true,
        skipped: false,
        stage: EduStudyStage.competition,
        subjects: ['高等数学', '离散数学'],
        examLabel: '竞赛初赛',
        examDateIso: '2027-04-01',
        tutorStyle: EduTutorStyle.strictClosedBook,
        paperStyle: EduPaperPreference.cornell,
        writingPace: EduWritingPace.slow,
        voiceLecturingEnabled: false,
        ambientAudioEnabled: true,
        sandboxInteractions: {'equation', 'ink'},
        completedMilestones: {EduFirstDayMilestone.tryInteractiveBoard},
        checklistDismissed: false,
        updatedAtIso: '2027-01-01T14:00:00.000Z',
      );
      final encoded = original.toJson();
      final decoded = EduOnboardingProfile.tryFromJson(encoded);
      expect(decoded, original);

      expect(EduOnboardingProfile.tryFromJson('not-json'), isNull);
      expect(EduOnboardingProfile.tryFromJson(42), isNull);
    });

    test('every curated starter lesson produces a valid parseEduBoard document', () {
      final subjects = ['高等数学', '线性代数', '数据结构与算法', '大学物理', '数学', '化学'];
      for (final subject in subjects) {
        for (final style in EduTutorStyle.values) {
          final lesson = eduStarterLessonFor(subject: subject, style: style);
          expect(lesson.title, isNotEmpty);
          expect(lesson.promptToTutor, contains(style.directiveZh));
          final doc = parseEduBoard(lesson.boardJson);
          expect(doc, isNotNull, reason: 'Failed to parse starter board for $subject ($style)');
          expect(doc!.columns, isNotEmpty);
          expect(doc.steps, isNotEmpty);
        }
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
      await controller.setPaperStyle(EduPaperPreference.chalkboard);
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

      // Rehydrating in a fresh ProviderContainer restores every saved preference.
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
      expect(restored.paperStyle, EduPaperPreference.chalkboard);
      expect(restored.writingPace, EduWritingPace.slow);
      expect(restored.ambientAudioEnabled, isTrue);
      expect(restored.sandboxInteractions, contains('equation'));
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
