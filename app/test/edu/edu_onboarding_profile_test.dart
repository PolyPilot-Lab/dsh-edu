import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_onboarding_profile.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/edu_onboarding_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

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

/// Real platform-layer [SharedPreferencesStorePlatform] test double that lets
/// us inject `getAll` errors, `setValue == false`, and `setValue` throws while
/// exercising `SharedPreferences` 2.5.6's real singleton legacy cache.
class _FaultyPlatformPrefsStore extends SharedPreferencesStorePlatform {
  _FaultyPlatformPrefsStore([Map<String, Object> initial = const {}])
    : _backing = {
        for (final entry in initial.entries)
          entry.key.startsWith('flutter.') ? entry.key : 'flutter.${entry.key}': entry.value,
      };

  final Map<String, Object> _backing;
  bool failGetAll = false;
  bool returnFalseOnSetValue = false;
  bool throwOnSetValue = false;
  bool throwOnRemove = false;
  int setValueCalls = 0;
  Future<bool> Function()? beforeSetValue;

  Object? rawValue(String unprefixedKey) => _backing['flutter.$unprefixedKey'];

  @override
  Future<bool> clear() async {
    _backing.clear();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async {
    if (failGetAll) {
      throw StateError('Simulated platform getAll failure');
    }
    return Map<String, Object>.from(_backing);
  }

  @override
  Future<bool> remove(String key) async {
    if (throwOnRemove) {
      throw StateError('Simulated platform remove failure');
    }
    _backing.remove(key);
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    setValueCalls++;
    final gate = beforeSetValue;
    if (gate != null && !await gate()) return false;
    if (throwOnSetValue) {
      throw StateError('Simulated platform setValue exception');
    }
    if (returnFalseOnSetValue) {
      return false;
    }
    _backing[key] = value;
    return true;
  }
}

void _installPlatformStore(_FaultyPlatformPrefsStore store) {
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = store;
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

    test('starter ink is per subject while identical retests keep one exposure history', () {
      EduBoardDoc lesson(String subject) => parseEduBoard(eduStarterLessonFor(subject: subject).boardJson)!;
      for (final (a, b) in [('高等数学', '数学'), ('线性代数', '矩阵'), ('算法', '数据结构'), ('英语', '历史')]) {
        final left = lesson(a);
        final right = lesson(b);
        expect(left.id, isNot(right.id));
        expect(left.effectiveLedgerKey, right.effectiveLedgerKey);
        expect(left.steps.firstWhere((s) => s.closedBook != null).closedBook!.variantKey,
            right.steps.firstWhere((s) => s.closedBook != null).closedBook!.variantKey);
      }
      expect(lesson('  Math   I ').id, lesson('math i').id);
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
      expect(plane.showUnitSquare, isTrue);
      expect(linalg.tagline, contains('滑杆'));
      expect(plane.label, contains('滑杆'));
      final instructions = linalgDoc.steps.first.body;
      expect(instructions, contains('矩阵变换'));
      expect(instructions, contains('拉到 0%'));
      expect(instructions, contains('面积为 1'));
      expect(instructions, contains('100%'));
      expect(instructions, contains('增至 3'));
      expect(instructions, isNot(contains('拖动向量')));
      expect(linalgDoc.steps.last.closedBook?.expectedAnswer, '10');

      // 3. Algorithms / CS branch -> closedBook expectedAnswer='10'
      final algo = eduStarterLessonFor(subject: '数据结构与算法');
      final algoDoc = parseEduBoard(algo.boardJson);
      expect(algoDoc, isNotNull);
      expect(algoDoc!.steps.length, 3);
      expect(algoDoc.steps.last.closedBook?.expectedAnswer, '10');

      // 4. General fallback branch (e.g. physics/chemistry/empty): zero assisted steps, note footer, valid closedBook!
      for (final subj in ['大学物理', '化学', '']) {
        for (final style in EduTutorStyle.values) {
          final general = eduStarterLessonFor(subject: subj, style: style);
          final generalDoc = parseEduBoard(general.boardJson);
          expect(generalDoc, isNotNull, reason: 'Fallback parse failed for "$subj"');
          expect(generalDoc!.columns.length, 2);
          expect(generalDoc.steps.length, 4);
          // Never mark any starter step as assisted reveal (e.g. summary -> result)!
          expect(
            generalDoc.steps.any((s) => s.kind.isAssistedReveal),
            isFalse,
            reason: 'Starter lesson "$subj" must not contain assisted-reveal steps',
          );
          expect(generalDoc.steps.last.kind, EduStepKind.note);
          expect(generalDoc.steps.first.why, contains(style.directiveZh));
          expect(generalDoc.steps.first.why, contains('闭卷自检环节严格禁提示优先'));
          final checkStep = generalDoc.steps.firstWhere((s) => s.closedBook != null);
          expect(checkStep.closedBook!.kind, 'choice');
          expect(checkStep.closedBook!.options.length, 3);
          expect(checkStep.closedBook!.correctOptionIndex, 2);
        }
      }
      // Also verify calculus/linalg/algo starter lessons have zero assisted-reveal steps and embed tutor directive.
      for (final subj in ['高等数学', '线性代数', '数据结构与算法']) {
        final lesson = eduStarterLessonFor(subject: subj, style: EduTutorStyle.strictClosedBook);
        final doc = parseEduBoard(lesson.boardJson)!;
        expect(doc.steps.any((s) => s.kind.isAssistedReveal), isFalse);
        expect(doc.steps.first.why, contains(EduTutorStyle.strictClosedBook.directiveZh));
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
      const existing = EduOnboardingProfile(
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

    test('R1: initial reader error blocks queued writes to protect old profile, then allows retry & edit', () async {
      const existing = EduOnboardingProfile(
        completed: true,
        stage: EduStudyStage.postgrad,
        subjects: ['自动控制原理', '线性代数'],
        examLabel: '考研初试',
        examDateIso: '2027-12-20',
        tutorStyle: EduTutorStyle.strictClosedBook,
        paperStyle: EduPaperPreference.plain,
      );
      final encodedExisting = jsonEncode(existing.toJson());

      var failRead = true;
      var writeCount = 0;
      String? lastWritten;

      final container = ProviderContainer(
        overrides: [
          eduOnboardingPrefsReaderProvider.overrideWithValue((_) async {
            if (failRead) throw StateError('Transient storage read failure');
            return encodedExisting;
          }),
          eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
            writeCount++;
            lastWritten = value;
            return true;
          }),
        ],
      );
      addTearDown(container.dispose);

      // Queue recordSandboxInteraction immediately while initial _hydrate() is throwing.
      final ctrl = container.read(eduOnboardingProvider.notifier);
      final queuedOk = await ctrl.recordSandboxInteraction('equation');
      expect(queuedOk, isFalse);
      expect(writeCount, 0);
      expect(lastWritten, isNull);
      expect(container.read(eduOnboardingProvider).hydrateFailed, isTrue);

      // Subsequent writes while reader STILL fails must stay blocked too.
      expect(await ctrl.recordSandboxInteraction('ink'), isFalse);
      await expectLater(
        ctrl.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(writeCount, 0);

      // Once storage read recovers, retryHydrate loads the old profile and edits merge cleanly.
      failRead = false;
      expect(await ctrl.retryHydrate(), isTrue);
      final hydrated = container.read(eduOnboardingProvider);
      expect(hydrated.hydrateFailed, isFalse);
      expect(hydrated.hasPersistedProfile, isTrue);
      expect(hydrated.profile.subjects, ['自动控制原理', '线性代数']);
      expect(hydrated.profile.examDateIso, '2027-12-20');
      expect(hydrated.profile.paperStyle, EduPaperPreference.plain);

      expect(await ctrl.recordSandboxInteraction('equation'), isTrue);
      expect(writeCount, 1);
      final saved = EduOnboardingProfile.tryFromJson(lastWritten);
      expect(saved, isNotNull);
      expect(saved!.completed, isTrue);
      expect(saved.subjects, ['自动控制原理', '线性代数']);
      expect(saved.examDateIso, '2027-12-20');
      expect(saved.paperStyle, EduPaperPreference.plain);
      expect(saved.sandboxInteractions, contains('equation'));
    });

    test('R1 (platform layer): getAll failure blocks writes without clobbering disk, then auto-recovers on retry', () async {
      const existing = EduOnboardingProfile(
        completed: true,
        stage: EduStudyStage.competition,
        subjects: ['量子力学'],
        examDateIso: '2027-11-11',
        paperStyle: EduPaperPreference.plain,
      );
      final encodedExisting = jsonEncode(existing.toJson());
      final store = _FaultyPlatformPrefsStore({EduOnboardingController.prefsKey: encodedExisting})..failGetAll = true;
      _installPlatformStore(store);

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      // Queued write while platform getAll() throws must NOT overwrite backing store.
      expect(await ctrl.recordSandboxInteraction('equation'), isFalse);
      expect(store.setValueCalls, 0);
      expect(store.rawValue(EduOnboardingController.prefsKey), encodedExisting);
      expect(container.read(eduOnboardingProvider).hydrateFailed, isTrue);

      // Platform read recovers -> direct subsequent write retries hydration first and merges cleanly!
      store.failGetAll = false;
      expect(await ctrl.recordSandboxInteraction('equation'), isTrue);
      expect(store.setValueCalls, 1);
      expect(container.read(eduOnboardingProvider).hydrateFailed, isFalse);

      final saved = EduOnboardingProfile.tryFromJson(store.rawValue(EduOnboardingController.prefsKey));
      expect(saved, isNotNull);
      expect(saved!.subjects, ['量子力学']);
      expect(saved.examDateIso, '2027-11-11');
      expect(saved.paperStyle, EduPaperPreference.plain);
      expect(saved.sandboxInteractions, contains('equation'));
    });

    // Each testWidgets call uses a different FakeAsync zone. An idle queue
    // retaining the previous zone's completed future stalls the next pass.
    for (final pass in [1, 2]) {
      testWidgets('onboarding resumes from an idle queue in a fresh widget test zone (pass $pass)', (tester) async {
        String? stored;
        final container = ProviderContainer(
          overrides: [
            eduOnboardingPrefsReaderProvider.overrideWithValue((_) async => stored),
            eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
              stored = value;
              return true;
            }),
          ],
        );
        addTearDown(container.dispose);
        final controller = container.read(eduOnboardingProvider.notifier);
        final edit = controller.dismissChecklist();
        await tester.pump();
        expect(container.read(eduOnboardingProvider).loaded, isTrue);
        expect(EduOnboardingProfile.tryFromJson(stored)?.checklistDismissed, isTrue);
        expect(await edit, isTrue);
      });
    }

    test('a container opened during a failed platform write never publishes or saves provisional completion', () async {
      const key = EduOnboardingController.prefsKey;
      const old = EduOnboardingProfile(subjects: ['数学']);
      final store = _FaultyPlatformPrefsStore({key: jsonEncode(old.toJson())});
      _installPlatformStore(store);
      final started = Completer<void>();
      final release = Completer<bool>();
      store.beforeSetValue = () {
        started.complete();
        return release.future;
      };

      final first = ProviderContainer();
      addTearDown(first.dispose);
      final a = first.read(eduOnboardingProvider.notifier);
      await a.ready;
      final failure = expectLater(
        a.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      await started.future;
      final prefs = await SharedPreferences.getInstance();
      final cached = EduOnboardingProfile.tryFromJson(prefs.getString(key));
      final durable = EduOnboardingProfile.tryFromJson(store.rawValue(key));

      final second = ProviderContainer();
      addTearDown(second.dispose);
      final b = second.read(eduOnboardingProvider.notifier);
      const milestone = EduFirstDayMilestone.tryInteractiveBoard;
      final edit = b.completeMilestone(milestone);
      // Let an unguarded reader observe the actual optimistic singleton cache.
      // Do not wait for b.ready while the platform is deliberately suspended.
      await Future<void>.delayed(Duration.zero);
      final during = second.read(eduOnboardingProvider).profile;
      store.beforeSetValue = null;
      release.complete(false);

      await failure;
      expect(await edit, isTrue);
      expect(cached?.completed, isTrue);
      expect(durable, old);
      expect(during.completed, isFalse);
      final saved = EduOnboardingProfile.tryFromJson(store.rawValue(key))!;
      expect(saved.completed, isFalse);
      expect(saved.subjects, old.subjects);
      expect(saved.completedMilestones, contains(milestone));
      expect(second.read(eduOnboardingProvider).profile, saved);
    });

    test('a previously loaded controller merges a milestone into the completion committed by a peer', () async {
      const key = EduOnboardingController.prefsKey;
      final store = _FaultyPlatformPrefsStore();
      _installPlatformStore(store);
      final first = ProviderContainer();
      final second = ProviderContainer();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final a = first.read(eduOnboardingProvider.notifier);
      final b = second.read(eduOnboardingProvider.notifier);
      await Future.wait([a.ready, b.ready]);
      expect(second.read(eduOnboardingProvider).profile.completed, isFalse);
      final committed = await a.completeOnboarding(syncBookshelf: false);
      expect(committed.completed, isTrue);

      const milestone = EduFirstDayMilestone.importOrAskQuestion;
      expect(await b.completeMilestone(milestone), isTrue);
      final saved = EduOnboardingProfile.tryFromJson(store.rawValue(key))!;
      expect(saved.completed, isTrue);
      expect(saved.subjects, committed.subjects);
      expect(saved.completedMilestones, contains(milestone));
      expect(second.read(eduOnboardingProvider).profile, saved);
      expect(await a.retryHydrate(), isTrue);
      expect(first.read(eduOnboardingProvider).profile, saved);
    });

    test('a failed refresh of a stale profile blocks edits until storage recovers', () async {
      String? stored;
      var offline = false;
      ProviderContainer open() {
        final container = ProviderContainer(
          overrides: [
            eduOnboardingPrefsReaderProvider.overrideWithValue((_) async {
              if (offline) throw StateError('read failed');
              return stored;
            }),
            eduOnboardingPrefsWriterProvider.overrideWithValue((_, value) async {
              stored = value;
              return true;
            }),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      final a = open().read(eduOnboardingProvider.notifier);
      final second = open();
      final b = second.read(eduOnboardingProvider.notifier);
      await Future.wait([a.ready, b.ready]);
      final committed = await a.completeOnboarding(syncBookshelf: false);
      offline = true;
      expect(await b.dismissChecklist(), isFalse);
      expect(second.read(eduOnboardingProvider).hydrateFailed, isTrue);
      expect(EduOnboardingProfile.tryFromJson(stored), committed);
      offline = false;
      expect(await b.dismissChecklist(), isTrue);
      final saved = EduOnboardingProfile.tryFromJson(stored)!;
      expect(saved.completed, isTrue);
      expect(saved.checklistDismissed, isTrue);
    });

    test('R5 (platform layer): setValue=false on absent key rolls back SharedPreferences 2.5.6 legacy cache', () async {
      final store = _FaultyPlatformPrefsStore()..returnFalseOnSetValue = true;
      _installPlatformStore(store);

      final container1 = ProviderContainer();
      addTearDown(container1.dispose);
      final ctrl1 = container1.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;

      await expectLater(
        ctrl1.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(container1.read(eduOnboardingProvider).profile.completed, isFalse);

      // SharedPreferences legacy singleton cache MUST NOT retain poisoned completed=true!
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(EduOnboardingController.prefsKey), isFalse);
      expect(prefs.getString(EduOnboardingController.prefsKey), isNull);

      // Rebuilding a fresh ProviderContainer without resetting SharedPreferences must read completed=false!
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      await container2.read(eduOnboardingProvider.notifier).ready;
      expect(container2.read(eduOnboardingProvider).profile.completed, isFalse);
      expect(container2.read(eduOnboardingProvider).hasPersistedProfile, isFalse);

      // Once platform store recovers, retrying completes and persists genuinely.
      store.returnFalseOnSetValue = false;
      await container2.read(eduOnboardingProvider.notifier).completeOnboarding(syncBookshelf: false);

      final container3 = ProviderContainer();
      addTearDown(container3.dispose);
      await container3.read(eduOnboardingProvider.notifier).ready;
      expect(container3.read(eduOnboardingProvider).profile.completed, isTrue);
    });

    test('R5 (platform layer): setValue throw restores previous profile even when reload fails too', () async {
      const oldProfile = EduOnboardingProfile(
        completed: false,
        stage: EduStudyStage.highSchool,
        subjects: ['物理', '数学'],
        examDateIso: '2027-06-07',
        paperStyle: EduPaperPreference.plain,
      );
      final oldJson = jsonEncode(oldProfile.toJson());
      final store = _FaultyPlatformPrefsStore({EduOnboardingController.prefsKey: oldJson});
      _installPlatformStore(store);

      final container1 = ProviderContainer();
      addTearDown(container1.dispose);
      final ctrl1 = container1.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;
      expect(container1.read(eduOnboardingProvider).profile, oldProfile);

      // Case A: setValue throws while getAll succeeds -> reload restores old profile in legacy cache.
      store.throwOnSetValue = true;
      await expectLater(
        ctrl1.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(container1.read(eduOnboardingProvider).profile.completed, isFalse);

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      await container2.read(eduOnboardingProvider.notifier).ready;
      expect(container2.read(eduOnboardingProvider).profile, oldProfile);

      // Case B: setValue returns false AND getAll also throws during rollback -> direct cache restore repairs it.
      store
        ..throwOnSetValue = false
        ..returnFalseOnSetValue = true
        ..failGetAll = true;
      await expectLater(
        container2.read(eduOnboardingProvider.notifier).completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      // Direct SharedPreferences cache check immediately after failed write: oldJson restored, never completed=true!
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(EduOnboardingController.prefsKey), oldJson);

      store.failGetAll = false;
      final container3 = ProviderContainer();
      addTearDown(container3.dispose);
      await container3.read(eduOnboardingProvider.notifier).ready;
      expect(container3.read(eduOnboardingProvider).profile, oldProfile);
    });

    test('R5 (platform layer): setValue throw on absent key with reload+remove failing still cleans legacy cache', () async {
      final store = _FaultyPlatformPrefsStore();
      _installPlatformStore(store);

      final container1 = ProviderContainer();
      addTearDown(container1.dispose);
      final ctrl1 = container1.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;

      store
        ..throwOnSetValue = true
        ..failGetAll = true
        ..throwOnRemove = true;

      await expectLater(
        ctrl1.completeOnboarding(syncBookshelf: false),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(EduOnboardingController.prefsKey), isFalse);
      expect(prefs.getString(EduOnboardingController.prefsKey), isNull);

      store
        ..throwOnSetValue = false
        ..failGetAll = false
        ..throwOnRemove = false;

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      await container2.read(eduOnboardingProvider.notifier).ready;
      expect(container2.read(eduOnboardingProvider).profile.completed, isFalse);
      expect(container2.read(eduOnboardingProvider).hasPersistedProfile, isFalse);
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

    test('prefs save failure rolls back just-written bookshelf so a subsequent Skip leaves zero side effects', () async {
      final tmpDir = Directory.systemTemp.createTempSync('edu_onboarding_bookshelf_rollback_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final repo = EduBookshelfRepository(rootDir: () async => tmpDir);

      // Subcase A: Bookshelf started empty -> prefs save fails -> bookshelf rolled back to empty -> Skip stays empty!
      var allowPrefsWrite = false;
      final containerEmpty = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (!allowPrefsWrite) return false;
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(containerEmpty.dispose);

      final ctrlEmpty = containerEmpty.read(eduOnboardingProvider.notifier);
      await ctrlEmpty.ready;
      await expectLater(
        ctrlEmpty.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(containerEmpty.read(eduBookshelfProvider).books, isEmpty);
      expect((await repo.load()).books, isEmpty);

      // User then decides to Skip -> zero side-effect books left behind!
      allowPrefsWrite = true;
      await ctrlEmpty.completeOnboarding(skipped: true, syncBookshelf: true);
      expect(containerEmpty.read(eduBookshelfProvider).books, isEmpty);
      expect((await repo.load()).books, isEmpty);

      // Subcase B: Bookshelf had existing book + examDateIso -> prefs save fails -> original book & examDateIso restored!
      SharedPreferences.setMockInitialValues({});
      final shelf2Dir = Directory.systemTemp.createTempSync('edu_onboarding_bookshelf_rollback_existing_');
      addTearDown(() => shelf2Dir.deleteSync(recursive: true));
      final repo2 = EduBookshelfRepository(rootDir: () async => shelf2Dir);

      var allowPrefs2 = true;
      final containerExisting = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo2),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (!allowPrefs2) return false;
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(containerExisting.dispose);

      final shelf2 = containerExisting.read(eduBookshelfProvider.notifier);
      await shelf2.ready;
      final origBook = await shelf2.ensureSubject('高等数学', examDateIso: '2027-06-07');
      await shelf2.setActiveSubject(origBook.id);

      final ctrl2 = containerExisting.read(eduOnboardingProvider.notifier);
      await ctrl2.ready;
      await ctrl2.setStage(EduStudyStage.postgrad);
      await ctrl2.setExamGoal(label: '新考期', examDateIso: '2027-09-09');

      // Now fail prefs write during completeOnboarding!
      allowPrefs2 = false;
      await expectLater(
        ctrl2.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );

      // Bookshelf must be restored to ONLY original book with examDateIso='2027-06-07' on both memory & disk!
      final restoredMem = containerExisting.read(eduBookshelfProvider);
      expect(restoredMem.books.length, 1);
      expect(restoredMem.books.single.id, origBook.id);
      expect(restoredMem.books.single.examDateIso, '2027-06-07');
      expect(restoredMem.activeSubjectId, origBook.id);
      final restoredDisk = await repo2.load();
      expect(restoredDisk.books.length, 1);
      expect(restoredDisk.books.single.examDateIso, '2027-06-07');

      // Subsequent Skip preserves original bookshelf cleanly.
      allowPrefs2 = true;
      await ctrl2.completeOnboarding(skipped: true, syncBookshelf: true);
      expect(containerExisting.read(eduBookshelfProvider).books.length, 1);
      expect(containerExisting.read(eduBookshelfProvider).books.single.examDateIso, '2027-06-07');
    });

    test('bookshelf rollback preserves concurrent addMaterial and other updates when prefs write fails', () async {
      SharedPreferences.setMockInitialValues({});
      final shelfDir = Directory.systemTemp.createTempSync('edu_onboarding_bookshelf_concurrent_');
      addTearDown(() => shelfDir.deleteSync(recursive: true));
      final repo = EduBookshelfRepository(rootDir: () async => shelfDir);

      final prefsWriteStarted = Completer<void>();
      final prefsWriteGate = Completer<bool>();
      var pauseNextWrite = false;

      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (pauseNextWrite) {
              pauseNextWrite = false;
              prefsWriteStarted.complete();
              final ok = await prefsWriteGate.future;
              if (!ok) return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container.dispose);

      // Existing Subject A on disk with no exam date and no materials.
      final shelf = container.read(eduBookshelfProvider.notifier);
      await shelf.ready;
      final bookA = await shelf.ensureSubject('高等数学');
      await shelf.setActiveSubject(bookA.id);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;
      await ctrl.setSubjects(['高等数学', '数据结构与算法']);
      await ctrl.setExamGoal(label: '期末', examDateIso: '2027-06-30');

      // Pause prefs write during completeOnboarding so bookshelf sync has committed to disk.
      pauseNextWrite = true;
      final completeFuture = ctrl.completeOnboarding(syncBookshelf: true);
      await prefsWriteStarted.future;

      // While prefs write is still pending, concurrently add a material to A AND create another subject C!
      const concurrentMaterial = EduMaterialRecord(
        id: 'mat-concurrent-1',
        fileName: '高数期中真题.pdf',
        format: 'pdf',
        importedAt: '2027-01-01T12:00:00Z',
        questionCount: 5,
      );
      await shelf.addMaterial(bookA.id, concurrentMaterial);
      final bookC = await shelf.ensureSubject('大学物理');

      // Now fail the onboarding prefs write!
      prefsWriteGate.complete(false);
      await expectLater(completeFuture, throwsA(isA<EduOnboardingPersistenceException>()));

      // Verify BOTH memory and disk kept A's concurrent material & concurrent book C,
      // while surgically undoing A's onboarding examDate and removing onboarding-created B!
      for (final state in [container.read(eduBookshelfProvider), await repo.load()]) {
        final a = state.bookById(bookA.id);
        expect(a, isNotNull);
        expect(a!.materials.map((m) => m.id), ['mat-concurrent-1']);
        expect(a.examDateIso, isNull);
        expect(state.bookByName('数据结构与算法'), isNull);
        expect(state.bookById(bookC.id), isNotNull);
        expect(state.activeSubjectId, bookA.id);
      }
    });

    test('bookshelf disk rollback still runs after ProviderContainer.dispose() before prefs write fails', () async {
      SharedPreferences.setMockInitialValues({});
      final shelfDir = Directory.systemTemp.createTempSync('edu_onboarding_bookshelf_dispose_');
      addTearDown(() => shelfDir.deleteSync(recursive: true));
      final repo = EduBookshelfRepository(rootDir: () async => shelfDir);

      final prefsWriteStarted = Completer<void>();
      final prefsWriteGate = Completer<bool>();
      var pauseNextWrite = false;

      final container = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (pauseNextWrite) {
              pauseNextWrite = false;
              prefsWriteStarted.complete();
              final ok = await prefsWriteGate.future;
              if (!ok) return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );

      final shelf = container.read(eduBookshelfProvider.notifier);
      await shelf.ready;
      final bookA = await shelf.ensureSubject('高等数学', examDateIso: '2027-05-01');
      await shelf.setActiveSubject(bookA.id);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;
      await ctrl.setSubjects(['高等数学', '线性代数']);
      await ctrl.setExamGoal(label: '新考期', examDateIso: '2027-09-09');

      // Pause prefs write AFTER onboarding bookshelf sync wrote to disk.
      pauseNextWrite = true;
      final completeFuture = ctrl.completeOnboarding(syncBookshelf: true);
      await prefsWriteStarted.future;

      // Confirm onboarding mutations landed on disk before dispose.
      final midDisk = await repo.load();
      expect(midDisk.bookByName('线性代数'), isNotNull);
      expect(midDisk.bookById(bookA.id)?.examDateIso, '2027-09-09');

      // Dispose the ProviderContainer BEFORE prefs write returns false!
      container.dispose();
      prefsWriteGate.complete(false);
      await expectLater(completeFuture, throwsA(isA<EduOnboardingPersistenceException>()));

      // Disk rollback MUST still have executed using the captured repo!
      final afterDisk = await repo.load();
      expect(afterDisk.books.length, 1);
      expect(afterDisk.books.single.id, bookA.id);
      expect(afterDisk.books.single.examDateIso, '2027-05-01');
      expect(afterDisk.activeSubjectId, bookA.id);
    });

    test('bookshelf rollback runs atomically inside repo queue with zero TOCTOU overwrite window', () async {
      // Subcase 1: concurrent addMaterial is already queued in repo._writeQueue when prefs write fails ->
      // rollback update queues strictly AFTER addMaterial's save, preserving the material while undoing onboarding.
      SharedPreferences.setMockInitialValues({});
      final shelfDir1 = Directory.systemTemp.createTempSync('edu_onboarding_interleave_1_');
      addTearDown(() => shelfDir1.deleteSync(recursive: true));

      Completer<void>? pauseNextRootDir1;
      Completer<void>? rootDirPaused1;
      final repo1 = EduBookshelfRepository(
        rootDir: () async {
          final gate = pauseNextRootDir1;
          if (gate != null) {
            pauseNextRootDir1 = null;
            rootDirPaused1?.complete();
            await gate.future;
          }
          return shelfDir1;
        },
      );

      final prefsStarted1 = Completer<void>();
      final prefsGate1 = Completer<bool>();
      var pausePrefs1 = false;
      final container1 = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo1),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (pausePrefs1) {
              pausePrefs1 = false;
              prefsStarted1.complete();
              if (!await prefsGate1.future) return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container1.dispose);

      final shelf1 = container1.read(eduBookshelfProvider.notifier);
      await shelf1.ready;
      final bookA1 = await shelf1.ensureSubject('高等数学');
      await shelf1.setActiveSubject(bookA1.id);

      final ctrl1 = container1.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;
      await ctrl1.setSubjects(['高等数学', '数据结构与算法']);
      await ctrl1.setExamGoal(label: '期末', examDateIso: '2027-06-30');

      pausePrefs1 = true;
      final completeFuture1 = ctrl1.completeOnboarding(syncBookshelf: true);
      await prefsStarted1.future;

      // Hold addMaterial's disk write inside repo1._writeQueue, then fail prefs write so rollback queues behind it!
      final rootDirGate1 = Completer<void>();
      pauseNextRootDir1 = rootDirGate1;
      rootDirPaused1 = Completer<void>();
      const mat1 = EduMaterialRecord(
        id: 'mat-interleave-1',
        fileName: '高数习题集.pdf',
        format: 'pdf',
        importedAt: '2027-01-01T12:00:00Z',
        questionCount: 3,
      );
      final addFuture1 = shelf1.addMaterial(bookA1.id, mat1);
      await rootDirPaused1.future;

      // Fail prefs while addMaterial's save is STILL paused in repo1._writeQueue.
      prefsGate1.complete(false);
      await Future<void>.delayed(Duration.zero);

      // Release addMaterial's disk write; rollback update runs strictly next in the queue.
      rootDirGate1.complete();
      await addFuture1;
      await expectLater(completeFuture1, throwsA(isA<EduOnboardingPersistenceException>()));

      for (final state in [container1.read(eduBookshelfProvider), await repo1.load()]) {
        final a = state.bookById(bookA1.id);
        expect(a, isNotNull);
        expect(a!.materials.map((m) => m.id), ['mat-interleave-1']);
        expect(a.examDateIso, isNull);
        expect(state.bookByName('数据结构与算法'), isNull);
      }

      // Subcase 2 (real notifier overlap): rollback enters repo.update and pauses mid-read
      // on rootDir while a REAL shelf.addMaterial(bookA2.id, mat2) is submitted concurrently
      // (with a slower write) -> BOTH memory AND freshly loaded disk MUST preserve old + new
      // materials, restore A's original examDateIso ('2027-02-01'), and remove temporary book B!
      SharedPreferences.setMockInitialValues({});
      final shelfDir2 = Directory.systemTemp.createTempSync('edu_onboarding_interleave_2_');
      addTearDown(() => shelfDir2.deleteSync(recursive: true));

      final rollbackReadStarted = Completer<void>();
      final allowRollbackRead = Completer<void>();
      var simulateFailure = false;
      var ioCount = 0;
      final repo2 = EduBookshelfRepository(
        rootDir: () async {
          if (simulateFailure) {
            ioCount++;
            if (ioCount == 1) {
              rollbackReadStarted.complete();
              await allowRollbackRead.future;
            } else if (ioCount == 2) {
              await Future<void>.delayed(const Duration(milliseconds: 80));
            }
          }
          return shelfDir2;
        },
      );

      var failNextPrefs = false;
      final container2 = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repo2),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (failNextPrefs) {
              simulateFailure = true;
              return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container2.dispose);

      final shelf2 = container2.read(eduBookshelfProvider.notifier);
      await shelf2.ready;
      final bookA2 = await shelf2.ensureSubject('线性代数', examDateIso: '2027-02-01');
      const oldMat2 = EduMaterialRecord(
        id: 'old-mat-2',
        fileName: '线代讲义.txt',
        format: 'txt',
        importedAt: '2027-01-01T01:00:00Z',
        questionCount: 1,
      );
      await shelf2.addMaterial(bookA2.id, oldMat2);

      final ctrl2 = container2.read(eduOnboardingProvider.notifier);
      await ctrl2.ready;
      await ctrl2.setSubjects(['线性代数', '概率论']);
      await ctrl2.setExamGoal(label: '期中', examDateIso: '2027-07-01');

      failNextPrefs = true;
      final failedFuture2 = expectLater(
        ctrl2.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      await rollbackReadStarted.future;

      // While rollback's updateAtomic is paused inside rootDir, submit real shelf.addMaterial!
      const newMat2 = EduMaterialRecord(
        id: 'mat-interleave-2',
        fileName: '线代真题.pdf',
        format: 'pdf',
        importedAt: '2027-01-01T12:05:00Z',
        questionCount: 4,
      );
      final importFuture2 = shelf2.addMaterial(bookA2.id, newMat2);
      await Future<void>.delayed(Duration.zero);

      allowRollbackRead.complete();
      await Future.wait([importFuture2, failedFuture2]);

      final freshDisk2 = await EduBookshelfRepository(rootDir: () async => shelfDir2).load();
      for (final state in [container2.read(eduBookshelfProvider), freshDisk2]) {
        final a = state.bookById(bookA2.id);
        expect(a, isNotNull);
        expect(a!.materials.map((m) => m.id), ['old-mat-2', 'mat-interleave-2']);
        expect(a.examDateIso, '2027-02-01');
        expect(state.bookByName('概率论'), isNull);
      }
    });

    test('onboarding preserves #99 bookshelf read safety across transient retry, persistent failure, and failed rollback read', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('edu_onboarding_read_safety_');
      addTearDown(() => dir.deleteSync(recursive: true));

      // Seed existing bookshelf A (old.txt, exam 2027-02-01) on disk.
      final stable = EduBookshelfRepository(rootDir: () async => dir);
      final setup = ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(stable)]);
      final initial = setup.read(eduBookshelfProvider.notifier);
      await initial.ready;
      final a = await initial.ensureSubject('A', examDateIso: '2027-02-01');
      const oldMat = EduMaterialRecord(
        id: 'old',
        fileName: 'old.txt',
        format: 'txt',
        importedAt: '2027-01-01T01:00:00Z',
        questionCount: 1,
      );
      await initial.addMaterial(a.id, oldMat);
      setup.dispose();

      // Case 1: Single transient rootDir lookup failure on startup -> completeOnboarding(['B'])
      // retries via #99's shared ready recovery and merges B alongside A without wiping old.txt!
      var lookups1 = 0;
      final transientRepo = EduBookshelfRepository(
        rootDir: () async {
          if (++lookups1 == 1) throw const FileSystemException('simulated temporary lookup failure');
          return dir;
        },
      );
      final c1 = ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(transientRepo)]);
      addTearDown(c1.dispose);
      final ctrl1 = c1.read(eduOnboardingProvider.notifier);
      await ctrl1.ready;
      await ctrl1.setSubjects(['B']);
      final committed1 = await ctrl1.completeOnboarding(syncBookshelf: true);
      expect(committed1.completed, isTrue);

      final afterTransient = await stable.load();
      expect(afterTransient.bookById(a.id)?.materials.map((m) => m.id), ['old']);
      expect(afterTransient.bookById(a.id)?.examDateIso, '2027-02-01');
      expect(afterTransient.bookByName('B'), isNotNull);

      // Case 2: Persistent read failure -> completeOnboarding refuses with retryable error,
      // leaves disk untouched and completed=false, then succeeds cleanly once storage recovers.
      SharedPreferences.setMockInitialValues({});
      var unavailable = true;
      final persistentRepo = EduBookshelfRepository(
        rootDir: () async {
          if (unavailable) throw const FileSystemException('storage offline');
          return dir;
        },
      );
      final c2 = ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(persistentRepo)]);
      addTearDown(c2.dispose);
      final ctrl2 = c2.read(eduOnboardingProvider.notifier);
      await ctrl2.ready;
      await ctrl2.setSubjects(['C']);
      await expectLater(
        ctrl2.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      expect(c2.read(eduOnboardingProvider).profile.completed, isFalse);
      final afterRefused = await stable.load();
      expect(afterRefused.bookByName('C'), isNull);
      expect(afterRefused.bookById(a.id)?.materials.map((m) => m.id), ['old']);

      unavailable = false;
      final committed2 = await ctrl2.completeOnboarding(syncBookshelf: true);
      expect(committed2.completed, isTrue);
      final afterRecovered = await stable.load();
      expect(afterRecovered.bookById(a.id)?.materials.map((m) => m.id), ['old']);
      expect(afterRecovered.bookByName('C'), isNotNull);

      // Case 3: I/O error during repo.update(clearIfEmpty: true) / notifier.updateAtomic
      // MUST propagate (never swallow into empty shelf or delete the shelf file with newly
      // imported materials!) and leave _loading failed until recovery succeeds.
      var failUpdateRead = true;
      final failingUpdateRepo = EduBookshelfRepository(
        rootDir: () async {
          if (failUpdateRead) throw const FileSystemException('disk temporarily unreadable');
          return dir;
        },
      );
      await expectLater(
        failingUpdateRepo.update((s) => EduBookshelfState.empty, clearIfEmpty: true),
        throwsA(isA<FileSystemException>()),
      );
      final c3 = ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(failingUpdateRepo)]);
      addTearDown(c3.dispose);
      final shelf3 = c3.read(eduBookshelfProvider.notifier);
      await expectLater(
        shelf3.updateAtomic((s) => EduBookshelfState.empty, clearIfEmpty: true),
        throwsA(isA<EduBookshelfReadException>()),
      );
      // Subsequent write while still unreadable MUST also fail with EduBookshelfReadException!
      await expectLater(
        shelf3.ensureSubject('D'),
        throwsA(isA<EduBookshelfReadException>()),
      );
      failUpdateRead = false;
      await shelf3.ready;
      expect(c3.read(eduBookshelfProvider).bookById(a.id)?.materials.map((m) => m.id), ['old']);
      final stillIntact = await stable.load();
      expect(stillIntact.bookById(a.id)?.materials.map((m) => m.id), ['old']);
      expect(stillIntact.bookByName('C'), isNotNull);
      expect(stillIntact.bookByName('D'), isNull);
    });

    test('atomic import into onboarding-created same-name subject survives rollback and direct addMaterial refuses deleted id', () async {
      // Part A: Real EduMaterialIntakePipeline.persistToBookshelf into newly created subject '线性代数'
      // submitted right while rollback's updateAtomic is paused mid-read -> rollback deletes empty '线性代数',
      // then atomic import wakes up, recreates '线性代数' WITH the material (zero silent loss, zero fake success)!
      SharedPreferences.setMockInitialValues({});
      final dirA = Directory.systemTemp.createTempSync('edu_onboarding_same_subject_atomic_');
      addTearDown(() => dirA.deleteSync(recursive: true));

      final rollbackReadStarted = Completer<void>();
      final allowRollbackRead = Completer<void>();
      var trapNextRead = false;
      final repoA = EduBookshelfRepository(
        rootDir: () async {
          if (trapNextRead) {
            trapNextRead = false;
            rollbackReadStarted.complete();
            await allowRollbackRead.future;
          }
          return dirA;
        },
      );
      var failNextPrefs = false;
      final cA = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repoA),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (failNextPrefs) {
              trapNextRead = true;
              return false;
            }
            return (await SharedPreferences.getInstance()).setString(key, value);
          }),
        ],
      );
      addTearDown(cA.dispose);

      final shelfA = cA.read(eduBookshelfProvider.notifier);
      await shelfA.ready;
      final ctrlA = cA.read(eduOnboardingProvider.notifier);
      await ctrlA.ready;
      await ctrlA.setSubjects(['线性代数']);
      await ctrlA.setExamGoal(examDateIso: '2027-06-30');

      failNextPrefs = true;
      final failedOnboarding = expectLater(
        ctrlA.completeOnboarding(syncBookshelf: true),
        throwsA(isA<EduOnboardingPersistenceException>()),
      );
      await rollbackReadStarted.future;

      // Import a real paper into the exact same subject name '线性代数' while rollback is mid-read!
      final analyzed = EduMaterialIntakePipeline.analyze(
        fileName: '线代第一章.txt',
        rawText: '1. 计算二阶行列式 det([[3,1],[2,4]])。',
      );
      final importFuture = EduMaterialIntakePipeline.persistToBookshelf(
        bookshelf: shelfA,
        subjectName: '线性代数',
        analyzed: analyzed,
      );
      await Future<void>.delayed(Duration.zero);

      allowRollbackRead.complete();
      final savedRecord = await importFuture;
      await failedOnboarding;

      final diskA = await EduBookshelfRepository(rootDir: () async => dirA).load();
      for (final state in [cA.read(eduBookshelfProvider), diskA]) {
        final book = state.bookByName('线性代数');
        expect(book, isNotNull);
        expect(book!.materials.map((m) => m.id), [savedRecord.id]);
        expect(book.examDateIso, isNull);
      }

      // Part B: If a non-atomic caller holds a subject id from ensureSubject('概率论') that rollback
      // then deletes before addMaterial(id, mat) runs, addMaterial MUST throw StateError (never silently return!).
      SharedPreferences.setMockInitialValues({});
      final dirB = Directory.systemTemp.createTempSync('edu_onboarding_deleted_id_guard_');
      addTearDown(() => dirB.deleteSync(recursive: true));
      final repoB = EduBookshelfRepository(rootDir: () async => dirB);
      final prefsStartedB = Completer<void>();
      final prefsGateB = Completer<bool>();
      var pausePrefsB = false;
      final cB = ProviderContainer(
        overrides: [
          eduBookshelfRepoProvider.overrideWithValue(repoB),
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            if (pausePrefsB) {
              pausePrefsB = false;
              prefsStartedB.complete();
              if (!await prefsGateB.future) return false;
            }
            return (await SharedPreferences.getInstance()).setString(key, value);
          }),
        ],
      );
      addTearDown(cB.dispose);

      final shelfB = cB.read(eduBookshelfProvider.notifier);
      await shelfB.ready;
      final ctrlB = cB.read(eduOnboardingProvider.notifier);
      await ctrlB.ready;
      await ctrlB.setSubjects(['概率论']);

      pausePrefsB = true;
      final completeB = ctrlB.completeOnboarding(syncBookshelf: true);
      await prefsStartedB.future;

      // Caller grabs temporary onboarding book id via ensureSubject, then rollback deletes it before addMaterial!
      final tempBook = await shelfB.ensureSubject('概率论');
      prefsGateB.complete(false);
      await expectLater(completeB, throwsA(isA<EduOnboardingPersistenceException>()));
      expect(cB.read(eduBookshelfProvider).bookById(tempBook.id), isNull);

      const strayMat = EduMaterialRecord(
        id: 'stray-mat',
        fileName: '概率论真题.txt',
        format: 'txt',
        importedAt: '2027-01-01T12:00:00Z',
        questionCount: 1,
      );
      await expectLater(
        shelfB.addMaterial(tempBook.id, strayMat),
        throwsStateError,
      );
    });

    test('restoreProfile waits behind a queued slow edit inside _opQueue and restores exact prior snapshot', () async {
      const prior = EduOnboardingProfile(
        completed: true,
        skipped: false,
        subjects: ['线性代数'],
        tutorStyle: EduTutorStyle.strictClosedBook,
        updatedAtIso: '2027-01-01T00:00:00.000Z',
      );
      SharedPreferences.setMockInitialValues({
        EduOnboardingController.prefsKey: jsonEncode(prior.toJson()),
      });

      final firstWriteGate = Completer<bool>();
      var writeCalls = 0;
      final container = ProviderContainer(
        overrides: [
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            writeCalls++;
            if (writeCalls == 1) {
              if (!await firstWriteGate.future) return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;

      // Queue slow edit and immediately queue restoreProfile(prior) while state.profile still equals prior!
      final editFuture = ctrl.setSubjects(['高等数学']);
      expect(container.read(eduOnboardingProvider).profile, prior);
      final restoreFuture = ctrl.restoreProfile(prior);

      firstWriteGate.complete(true);
      expect(await editFuture, isTrue);
      expect(await restoreFuture, isTrue);

      expect(container.read(eduOnboardingProvider).profile, prior);
      final prefs = await SharedPreferences.getInstance();
      expect(EduOnboardingProfile.tryFromJson(prefs.getString(EduOnboardingController.prefsKey)), prior);
    });

    test('completeOnboarding queued behind a slow subject edit returns the exact post-edit committed profile', () async {
      final firstWriteGate = Completer<bool>();
      var writeCalls = 0;

      final container = ProviderContainer(
        overrides: [
          eduOnboardingPrefsWriterProvider.overrideWithValue((key, value) async {
            writeCalls++;
            if (writeCalls == 1) {
              final ok = await firstWriteGate.future;
              if (!ok) return false;
            }
            final prefs = await SharedPreferences.getInstance();
            return prefs.setString(key, value);
          }),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(eduOnboardingProvider.notifier);
      await ctrl.ready;

      // Queue a slow subject change and immediately queue completeOnboarding behind it.
      final editFuture = ctrl.setSubjects(['线性代数']);
      final completeFuture = ctrl.completeOnboarding(syncBookshelf: false);

      firstWriteGate.complete(true);
      expect(await editFuture, isTrue);
      final committed = await completeFuture;

      expect(committed.completed, isTrue);
      expect(committed.subjects, ['线性代数']);
      expect(committed.recommendedStarterLesson.id, 'starter-linalg-vectors');
      expect(container.read(eduOnboardingProvider).profile, committed);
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
