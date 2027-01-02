// Widget and responsive layout tests for EduMockExamSheet,
// showEduMockExamSheet, EduPaperMockExamBanner, and crash-recovery flows.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_mock_exam_session.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_mock_exam_sheet.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

final _fixedNow = DateTime.utc(2026, 6, 15, 10, 0);

List<EduParsedQuestion> _uiQuestions() => const [
  EduParsedQuestion(
    id: 'uq1',
    numberLabel: '1',
    stem: '下列哪个极限等于 1？',
    options: ['lim(x->0) sin(x)/x', 'lim(x->0) (1-cos x)/x', 'lim(x->∞) x'],
    maskedAnswer: 'A',
    maskedExplanation: '重要极限 sin(x)/x -> 1（秘密参考解析）。',
    sourceFile: '高数期末A卷.pdf',
    pageLabel: '第 1 页',
    topic: '极限与连续',
    difficulty: 1,
    answerStatus: EduAnswerStatus.verified,
    correctOptionIndex: 0,
    points: 20,
  ),
  EduParsedQuestion(
    id: 'uq2',
    numberLabel: '2',
    stem: '计算 12/32 的最简数值。',
    maskedAnswer: '3/8',
    maskedExplanation: '分子分母同除以 4 得 3/8（秘密计算解析）。',
    sourceFile: '高数期末A卷.pdf',
    pageLabel: '第 1 页',
    topic: '基础运算',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
    points: 30,
  ),
  EduParsedQuestion(
    id: 'uq3',
    numberLabel: '3',
    stem: '简述罗尔定理的三个前提条件。',
    maskedAnswer: '闭区间连续、开区间可导、两端点函数值相等（秘密简答答案）。',
    maskedExplanation: '由闭区间连续最值定理与费马引理推得。',
    sourceFile: '高数期末A卷.pdf',
    pageLabel: '第 2 页',
    topic: '中值定理',
    difficulty: 3,
    answerStatus: EduAnswerStatus.verified,
    points: 50,
  ),
];

Widget _wrapStudio(Widget child, {Brightness brightness = Brightness.light, double textScale = 1.0}) {
  final theme = applyEduStudioTheme(testTheme(brightness));
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: theme,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

class _TrackingDraftRepo extends EduMockExamDraftRepository {
  _TrackingDraftRepo({required super.hostScope, required super.rootDir, this.gate});

  final Completer<void>? gate;
  final Completer<EduMockExamDraftSnapshot?> loaded = Completer<EduMockExamDraftSnapshot?>();

  @override
  Future<({EduMockExamDraftSnapshot? draft, int epochFloor})> loadDraftWithFloor(String examId) async {
    if (gate != null) await gate!.future;
    final res = await super.loadDraftWithFloor(examId);
    if (!loaded.isCompleted) loaded.complete(res.draft);
    return res;
  }
}

Future<void> _drainUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 40 && !done(); i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
  });

  group('EduMockExamSheet end-to-end flow', () {
    testWidgets('start -> answer -> flag -> submit -> diagnostic report -> self-rate -> ledger & retest bridge', (
      tester,
    ) async {
      _setViewport(tester, const Size(900, 820));
      final ledgerDir = Directory.systemTemp.createTempSync('edu-mock-ui-ledger-');
      addTearDown(() => ledgerDir.deleteSync(recursive: true));
      final fs = GuestFs(ledgerDir);
      final ledgerWriter = StudyLedgerLocalWriter.forFs(fs, clock: () => _fixedNow);

      EduMockExamReport? submittedReport;
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            paperTitle: '高数期末A卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            ledgerWriter: ledgerWriter,
            enableCountdownTimer: false,
            clock: () => _fixedNow,
            onSubmitted: (report) => submittedReport = report,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Pre-start bar displays honest closed-book copy and never leaks reference answers.
      expect(find.textContaining('提交前隐藏答案，交卷后自动算分与定位丢分章节'), findsOneWidget);
      expect(find.textContaining('秘密参考解析'), findsNothing);
      expect(find.textContaining('秘密简答答案'), findsNothing);

      // Select 60 min & 90 target preset, then start.
      await tester.tap(find.byKey(EduMockExamSheet.durationChipKey(60)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.targetChipKey(90)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();

      // 2. Live exam Q1 (choice): pick WRONG option B + HIGH confidence + flag for review.
      expect(find.byKey(EduMockExamSheet.timerPillKey), findsOneWidget);
      expect(find.textContaining('秘密参考解析'), findsNothing);
      await tester.tap(find.byKey(EduMockExamSheet.optionCardKey(1)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.confidenceChipKey(EduMockConfidence.high)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.flagButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('已标待检查'), findsOneWidget);

      // Navigate to Q2 (calculation): enter equivalent decimal '0.375'.
      await tester.tap(find.byKey(EduMockExamSheet.nextButtonKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(EduMockExamSheet.answerInputKey), '0.375');
      await tester.pumpAndSettle();

      // Navigate to Q3 (essay): enter key-points attempt.
      await tester.tap(find.byKey(EduMockExamSheet.nextButtonKey));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(EduMockExamSheet.answerInputKey), '闭区间连续，开区间可导，端点相等');
      await tester.pumpAndSettle();

      // All 3 questions answered -> tapping submit goes straight to diagnostic report.
      await tester.tap(find.byKey(EduMockExamSheet.submitButtonKey));
      await tester.pumpAndSettle();

      expect(submittedReport, isNotNull);
      expect(find.byKey(EduMockExamSheet.scoreCardKey), findsOneWidget);
      expect(find.byKey(EduMockExamSheet.highConfidenceCardKey), findsOneWidget);
      expect(find.byKey(EduMockExamSheet.topicLossesCardKey), findsOneWidget);
      expect(find.byKey(EduMockExamSheet.pacingCardKey), findsOneWidget);

      // Q3 is auto-expanded for self-assessment: reveal solution then rate 50% (25/50 pts).
      final revealBtn = find.byKey(EduMockExamSheet.revealSelfCheckKey('uq3'));
      await tester.ensureVisible(revealBtn);
      await tester.tap(revealBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('秘密简答答案'), findsOneWidget);

      final rate50 = find.byKey(EduMockExamSheet.selfRateButtonKey('uq3', 50));
      await tester.ensureVisible(rate50);
      await tester.tap(rate50);
      await tester.pumpAndSettle();

      // Updated score should now reflect Q2 (30) + Q3 (25) = 55 / 100 vs target 90 (gap 35).
      expect(find.textContaining('距目标还差 35 分'), findsOneWidget);

      // 3. 1-tap sync missed items to StudyLedgerLocalWriter.
      await tester.tap(find.byKey(EduMockExamSheet.syncLedgerButtonKey));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('已将 2 题写入待独立过账本'), findsOneWidget);

      final ledger = StudyLedger.parse(fs.file('${GuestFs.dshHome}/dsh-edu/ledger.json').readAsStringSync());
      expect(ledger.items, hasLength(2));
      expect(ledger.items.every((e) => e.status == StudyItemStatus.needsReview), isTrue);

      // 4. 1-tap "只重刷丢分题" transitions into a focused closed-book retest of only Q1 & Q3 (2 items).
      await tester.tap(find.byKey(EduMockExamSheet.retestMissedButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EduMockExamSheet.timerPillKey), findsOneWidget);
      expect(find.text('已答 0/2'), findsOneWidget);
    });

    testWidgets('restores persisted mid-exam draft on reopen and ignores stale load after user starts', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 760));
      final dir = Directory.systemTemp.createTempSync('edu-mock-ui-draft-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final repo = _TrackingDraftRepo(hostScope: 'ui-host', rootDir: () async => dir);

      // Pre-save a mid-exam draft using real async I/O.
      final seed = EduMockExamSession.create(
        paperTitle: '高数期末A卷',
        subject: '高等数学',
        questions: _uiQuestions(),
        durationMinutes: 60,
        hostScope: 'ui-host',
        now: _fixedNow,
      ).start(now: _fixedNow).selectOption('uq1', 0, now: _fixedNow).toggleFlag('uq1', now: _fixedNow);
      await tester.runAsync(() => repo.saveDraft(seed.toDraftSnapshot()));

      // Case A: Reopen and click Restore Draft.
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('draft-case-a'),
            paperTitle: '高数期末A卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: repo,
            hostScope: 'ui-host',
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await _drainUntil(tester, () => repo.loaded.isCompleted);

      expect(find.byKey(EduMockExamSheet.restoreDraftButtonKey), findsOneWidget);
      await tester.tap(find.byKey(EduMockExamSheet.restoreDraftButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('已答 1/3'), findsOneWidget);
      expect(find.text('已标待检查'), findsOneWidget);

      final draftFile = (await tester.runAsync(() => repo.draftFileFor(seed.examId)))!;
      EduMockExamDraftSnapshot? readDraftSync() {
        if (!draftFile.existsSync()) return null;
        return EduMockExamDraftSnapshot.tryFromJsonString(draftFile.readAsStringSync());
      }

      // Case B (R1 Trigger B): Slow async load finishing after user already started
      // must NOT clobber live exam AND must advance epoch past disk floor so the live
      // session durably overwrites the stale draft on disk.
      final gate = Completer<void>();
      final delayedRepo = _TrackingDraftRepo(hostScope: 'ui-host', rootDir: () async => dir, gate: gate);
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('draft-case-b'),
            paperTitle: '高数期末A卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: delayedRepo,
            hostScope: 'ui-host',
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      // Select option B (index 1) while old draft on disk still had option A (index 0) + flagged.
      await tester.tap(find.byKey(EduMockExamSheet.optionCardKey(1)));
      await tester.pumpAndSettle();
      expect(find.text('已答 1/3'), findsOneWidget);

      gate.complete();
      await _drainUntil(tester, () {
        if (!delayedRepo.loaded.isCompleted) return false;
        final snap = readDraftSync();
        return snap != null && snap.epoch > seed.epoch && snap.responses['uq1']?.selectedOptionIndex == 1;
      });
      final onDiskAfterCatchUp = readDraftSync();
      // Live UI stayed intact without stale banner, and stale disk draft was overwritten.
      expect(find.byKey(EduMockExamSheet.restoreDraftButtonKey), findsNothing);
      expect(onDiskAfterCatchUp, isNotNull);
      expect(onDiskAfterCatchUp!.epoch, greaterThan(seed.epoch));
      expect(onDiskAfterCatchUp.responses['uq1']?.selectedOptionIndex, 1);
      expect(onDiskAfterCatchUp.responses['uq1']?.flaggedForReview, isFalse);

      // Case C (R1 Trigger A): Same-paper retake after submit + clearDraft must still
      // advance past the retained epoch watermark and durably persist + restore exam #2.
      await tester.tap(find.byKey(EduMockExamSheet.submitButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.confirmSubmitButtonKey));
      await tester.pumpAndSettle();
      await _drainUntil(tester, () => !draftFile.existsSync());
      expect(draftFile.existsSync(), isFalse);

      final retakeRepo = _TrackingDraftRepo(hostScope: 'ui-host', rootDir: () async => dir);
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('draft-case-c-retake'),
            paperTitle: '高数期末A卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: retakeRepo,
            hostScope: 'ui-host',
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await _drainUntil(tester, () => retakeRepo.loaded.isCompleted);
      expect(find.byKey(EduMockExamSheet.restoreDraftButtonKey), findsNothing);

      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.optionCardKey(2)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.flagButtonKey));
      await tester.pumpAndSettle();

      await _drainUntil(tester, () {
        final snap = readDraftSync();
        return snap != null &&
            snap.responses['uq1']?.selectedOptionIndex == 2 &&
            snap.responses['uq1']?.flaggedForReview == true;
      });
      final retakeOnDisk = readDraftSync();
      expect(retakeOnDisk, isNotNull);
      expect(retakeOnDisk!.responses['uq1']?.selectedOptionIndex, 2);
      expect(retakeOnDisk.responses['uq1']?.flaggedForReview, isTrue);

      // Reopen exam #2 and confirm crash recovery banner restores option C & flag cleanly.
      final reopenRepo = _TrackingDraftRepo(hostScope: 'ui-host', rootDir: () async => dir);
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('draft-case-c-reopen'),
            paperTitle: '高数期末A卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: reopenRepo,
            hostScope: 'ui-host',
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await _drainUntil(tester, () => reopenRepo.loaded.isCompleted);
      expect(find.byKey(EduMockExamSheet.restoreDraftButtonKey), findsOneWidget);
      await tester.tap(find.byKey(EduMockExamSheet.restoreDraftButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('已答 1/3'), findsOneWidget);
      expect(find.text('已标待检查'), findsOneWidget);
    });

    testWidgets('live countdown ticks, pauses/resumes cleanly, and disposes without pending timers', (tester) async {
      _setViewport(tester, const Size(820, 760));
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            paperTitle: '计时测试卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            initialDurationMinutes: 30,
            enableCountdownTimer: true,
            clock: () => _fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pump();
      expect(find.text('30:00'), findsOneWidget);

      // Advance 3 seconds -> countdown shows 29:57.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('29:57'), findsOneWidget);

      // Pause -> advancing 5 seconds keeps countdown frozen at 29:57.
      await tester.tap(find.byKey(EduMockExamSheet.pauseToggleKey));
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('29:57'), findsOneWidget);

      // Resume -> advance 2 seconds -> 29:55.
      await tester.tap(find.byKey(EduMockExamSheet.pauseToggleKey));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('29:55'), findsOneWidget);
    });

    testWidgets('sanitizes legacy newline/inline option spoilers and obscures question behind pause shield', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 760));
      const legacyQuestions = [
        EduParsedQuestion(
          id: 'leg1',
          numberLabel: '1',
          stem: '旧记录题干：求 x + 1 = 2 的解？',
          options: [
            '1\n答案：A',
            'x = 2\n解析：这是秘密解析不能泄露',
            '正确 （参考答案：C）',
            '3【答案】A',
            '4答案：A',
          ],
          maskedAnswer: 'A',
          sourceFile: 'legacy.pdf',
          pageLabel: 'P.1',
          topic: '方程',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
          correctOptionIndex: 0,
        ),
      ];

      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            paperTitle: '旧记录防剧透卷',
            questions: legacyQuestions,
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();

      // 1. Rendered option labels contain clean text and ZERO spoiler leaks.
      expect(
        find.descendant(of: find.byKey(EduMockExamSheet.optionCardKey(0)), matching: find.text('1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(EduMockExamSheet.optionCardKey(1)), matching: find.text('x = 2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(EduMockExamSheet.optionCardKey(2)), matching: find.text('正确')),
        findsOneWidget,
      );
      expect(find.textContaining('答案：A'), findsNothing);
      expect(find.textContaining('【答案】'), findsNothing);
      expect(find.textContaining('秘密解析'), findsNothing);
      expect(find.textContaining('参考答案：C'), findsNothing);

      // 2. Pausing obscures stem & options behind pause shield and locks answering.
      await tester.tap(find.byKey(EduMockExamSheet.pauseToggleKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EduMockExamSheet.pauseShieldKey), findsOneWidget);
      expect(find.textContaining('旧记录题干'), findsNothing);
      expect(find.byKey(EduMockExamSheet.optionCardKey(0)), findsNothing);
      expect(find.byKey(EduMockExamSheet.navTileKey(0)), findsNothing);

      // 3. Resuming from pause shield restores question & unlocks answering.
      await tester.tap(find.byKey(EduMockExamSheet.resumeFromShieldButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EduMockExamSheet.pauseShieldKey), findsNothing);
      expect(find.textContaining('旧记录题干'), findsOneWidget);
      await tester.tap(find.byKey(EduMockExamSheet.optionCardKey(0)));
      await tester.pumpAndSettle();
      expect(find.text('已答 1/1'), findsOneWidget);
    });

    testWidgets('deducts true wall-clock elapsed time across app backgrounding and auto-submits on timeout', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 760));
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      var currentNow = DateTime.utc(2026, 6, 15, 10, 0, 0);
      EduMockExamReport? submittedReport;

      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            paperTitle: '后台扣时卷',
            questions: _uiQuestions(),
            initialDurationMinutes: 5, // 300s (05:00)
            enableCountdownTimer: false,
            clock: () => currentNow,
            onSubmitted: (r) => submittedReport = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('05:00'), findsOneWidget);

      void suspendApp() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }

      void resumeApp() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      // Transition to inactive at t=+10s (frames still active) -> 04:50 remaining,
      // then OS-suspend (hidden -> paused) for 110s -> resume at t=+120s -> 03:00!
      currentNow = currentNow.add(const Duration(seconds: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('04:50'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      currentNow = currentNow.add(const Duration(seconds: 110));
      resumeApp();
      await tester.pumpAndSettle();
      expect(find.text('03:00'), findsOneWidget);

      // Explicitly user-paused BEFORE backgrounding -> ZERO time deducted while paused!
      await tester.tap(find.byKey(EduMockExamSheet.pauseToggleKey));
      await tester.pumpAndSettle();
      suspendApp();
      currentNow = currentNow.add(const Duration(seconds: 600));
      resumeApp();
      await tester.pumpAndSettle();
      expect(find.text('03:00'), findsOneWidget);
      expect(submittedReport, isNull);

      // Resume exam, background past remaining 180s -> auto-submits on resume!
      await tester.tap(find.byKey(EduMockExamSheet.resumeFromShieldButtonKey));
      await tester.pumpAndSettle();
      suspendApp();
      currentNow = currentNow.add(const Duration(seconds: 200));
      resumeApp();
      await tester.pumpAndSettle();

      expect(submittedReport, isNotNull);
      expect(submittedReport!.autoSubmittedByTimeout, isTrue);
      expect(submittedReport!.totalElapsedSeconds, 300);
      expect(find.byKey(EduMockExamSheet.scoreCardKey), findsOneWidget);
    });

    testWidgets('persists new live mutations even if sheet closes/disposes while delayed draft probe is in flight', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 760));
      final dir = Directory.systemTemp.createTempSync('edu-mock-exit-mid-probe-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final baseRepo = EduMockExamDraftRepository(hostScope: 'exit-host', rootDir: () async => dir);

      // Pre-seed stale draft at epoch=4 with option A (0).
      final staleSeed = EduMockExamSession.create(
        paperTitle: '中途退出测试卷',
        subject: '高等数学',
        questions: _uiQuestions(),
        durationMinutes: 60,
        hostScope: 'exit-host',
        now: _fixedNow,
      ).start(now: _fixedNow).selectOption('uq1', 0, now: _fixedNow).toggleFlag('uq1', now: _fixedNow);
      await tester.runAsync(() => baseRepo.saveDraft(staleSeed.toDraftSnapshot()));
      final draftFile = (await tester.runAsync(() => baseRepo.draftFileFor(staleSeed.examId)))!;

      final gate = Completer<void>();
      final delayedRepo = _TrackingDraftRepo(hostScope: 'exit-host', rootDir: () async => dir, gate: gate);
      var clockReads = 0;

      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('exit-mid-probe'),
            paperTitle: '中途退出测试卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: delayedRepo,
            hostScope: 'exit-host',
            enableCountdownTimer: false,
            clock: () {
              clockReads++;
              return _fixedNow;
            },
          ),
        ),
      );
      await tester.pump();

      // User starts exam and picks option C (index 2) BEFORE delayed probe finishes.
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.optionCardKey(2)));
      await tester.pumpAndSettle();

      // User immediately leaves/disposes the sheet while probe is STILL blocked on `gate`!
      await tester.pumpWidget(_wrapStudio(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      // Now the delayed probe resolves -> pending exit mutation must still commit above stale epoch!
      final readsAtExit = clockReads;
      gate.complete();
      await _drainUntil(tester, () {
        if (!delayedRepo.loaded.isCompleted || !draftFile.existsSync()) return false;
        final snap = EduMockExamDraftSnapshot.tryFromJsonString(draftFile.readAsStringSync());
        return snap != null && snap.epoch > staleSeed.epoch && snap.responses['uq1']?.selectedOptionIndex == 2;
      });

      final finalOnDisk = EduMockExamDraftSnapshot.tryFromJsonString(draftFile.readAsStringSync());
      expect(finalOnDisk, isNotNull);
      expect(finalOnDisk!.epoch, greaterThan(staleSeed.epoch));
      expect(finalOnDisk.responses['uq1']?.selectedOptionIndex, 2);
      expect(finalOnDisk.responses['uq1']?.flaggedForReview, isFalse);
      expect(clockReads, readsAtExit, reason: 'A completed probe must not call the disposed sheet clock');

      // Second scenario: start -> submit -> close while a NEW delayed probe is in flight -> clears draft!
      final gate2 = Completer<void>();
      final delayedRepo2 = _TrackingDraftRepo(hostScope: 'exit-host', rootDir: () async => dir, gate: gate2);
      await tester.pumpWidget(
        _wrapStudio(
          EduMockExamSheet(
            key: const ValueKey('exit-mid-probe-submit'),
            paperTitle: '中途退出测试卷',
            subject: '高等数学',
            questions: _uiQuestions(),
            draftRepository: delayedRepo2,
            hostScope: 'exit-host',
            enableCountdownTimer: false,
            clock: () => _fixedNow,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.submitButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.confirmSubmitButtonKey));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_wrapStudio(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      gate2.complete();
      await _drainUntil(tester, () => delayedRepo2.loaded.isCompleted && !draftFile.existsSync());
      expect(draftFile.existsSync(), isFalse);
    });
  });

  group('entry hooks & responsive layout', () {
    testWidgets('source banner binds drafts and ledger to the original host across a mid-sync switch', (tester) async {
      _setViewport(tester, const Size(900, 820));
      final dir = Directory.systemTemp.createTempSync('edu-mock-banner-');
      addTearDown(() => dir.deleteSync(recursive: true));
      var host = 'host-a';
      final repo = _TrackingDraftRepo(hostScope: host, rootDir: () async => dir);
      final ledgerA = File('${dir.path}/a.json');
      final ledgerB = File('${dir.path}/b.json');
      final pendingFile = Completer<File?>();
      var resolutions = 0;
      final writer = StudyLedgerLocalWriter.forFile(
        resolveFile: () async {
          resolutions++;
          if (resolutions == 2) return pendingFile.future;
          return host == 'host-a' ? ledgerA : ledgerB;
        },
      );
      final container = ProviderContainer(
        overrides: [
          eduHostScopeProvider.overrideWith((ref) => host),
          eduMockExamDraftRepoProvider.overrideWithValue(repo),
          studyLedgerWriterProvider.overrideWithValue(writer),
        ],
      );
      addTearDown(container.dispose);
      const sourceKey = ValueKey('mock-source');
      await tester.pumpWidget(
        _wrapStudio(UncontrolledProviderScope(container: container, child: const SizedBox(key: sourceKey))),
      );
      final questions = _uiQuestions();
      unawaited(showEduSourceViewerSheet(
        tester.element(find.byKey(sourceKey)),
        snippet: const EduSourceSnippet(
          fileName: '高数期末A卷.pdf',
          pageLabel: '第 1 页',
          pageText: '第 1 题 下列哪个极限等于 1？',
          subject: '高等数学',
        ),
        material: (questions: questions, recordView: (_) async => true),
      ));
      await tester.pumpAndSettle();
      final banner = find.byKey(EduPaperMockExamBanner.startButtonKey);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      final sheet = tester.widget<EduMockExamSheet>(find.byType(EduMockExamSheet));
      expect(sheet.hostScope, host);
      expect(sheet.draftRepository, same(repo));
      await _drainUntil(tester, () => repo.loaded.isCompleted);
      await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
      await tester.pumpAndSettle();
      final examId = computeMockExamId(paperTitle: sheet.paperTitle, subject: sheet.subject, questions: questions);
      final draftFile = await repo.draftFileFor(examId);
      await _drainUntil(tester, draftFile.existsSync);
      final draft = EduMockExamDraftSnapshot.tryFromJsonString(draftFile.readAsStringSync());
      expect(draft?.hostScope, host);
      await tester.tap(find.byKey(EduMockExamSheet.submitButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.confirmSubmitButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMockExamSheet.syncLedgerButtonKey));
      await tester.pumpAndSettle();
      expect(resolutions, 2);
      expect(StudyLedger.parse(ledgerA.readAsStringSync()).items, hasLength(1));
      // A round trip must not validate B's late file or resume the rest of the batch.
      host = 'host-b';
      expect(container.refresh(eduHostScopeProvider), host);
      host = 'host-a';
      expect(container.refresh(eduHostScopeProvider), host);
      pendingFile.complete(ledgerB);
      await tester.pumpAndSettle();
      expect(ledgerB.existsSync(), isFalse);
      expect(resolutions, 2);
      host = 'host-b';
      container.invalidate(eduHostScopeProvider);
      Navigator.of(tester.element(find.byType(EduMockExamSheet))).pop();
      await tester.pumpAndSettle();
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.byType(EduMockExamSheet), findsNothing);
      await _drainUntil(tester, () => !draftFile.existsSync());
      expect(draftFile.existsSync(), isFalse);
    });

    testWidgets('EduSourceViewerSheet renders EduPaperMockExamBanner and launches EduMockExamSheet in 1 tap', (
      tester,
    ) async {
      _setViewport(tester, const Size(840, 780));
      final EduSourceMaterial sourceMaterial = (
        questions: _uiQuestions(),
        recordView: (_) async => true,
      );
      const snippet = EduSourceSnippet(
        fileName: '高数期末A卷.pdf',
        pageLabel: '第 1 页',
        pageText: '第 1 题 下列哪个极限等于 1？',
        subject: '高等数学',
      );

      await tester.pumpWidget(
        _wrapStudio(
          EduSourceViewerSheet(
            snippet: snippet,
            material: sourceMaterial,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(EduPaperMockExamBanner), findsOneWidget);
      await tester.tap(find.byKey(EduPaperMockExamBanner.startButtonKey));
      await tester.pumpAndSettle();

      expect(find.byType(EduMockExamSheet), findsOneWidget);
      expect(find.byKey(EduMockExamSheet.startButtonKey), findsOneWidget);
    });
    testWidgets('EduMockExamLaunchBanner and EduPaperMockExamActionChip open showEduMockExamSheet cleanly', (
      tester,
    ) async {
      _setViewport(tester, const Size(840, 780));
      final EduSourceMaterial sourceMaterial = (
        questions: _uiQuestions(),
        recordView: (_) async => true,
      );

      await tester.pumpWidget(
        _wrapStudio(
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                EduMockExamLaunchBanner(
                  paperTitle: '高数期末A卷',
                  sourceMaterial: sourceMaterial,
                  subject: '高等数学',
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: EduPaperMockExamActionChip(
                    questionCount: _uiQuestions().length,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(EduPaperMockExamBanner.startButtonKey), findsOneWidget);
      expect(find.byKey(EduPaperMockExamActionChip.chipKey), findsOneWidget);

      await tester.tap(find.byKey(EduPaperMockExamBanner.startButtonKey));
      await tester.pumpAndSettle();
      expect(find.byType(EduMockExamSheet), findsOneWidget);
      expect(find.byKey(EduMockExamSheet.startButtonKey), findsOneWidget);
    });

    testWidgets('zero RenderFlex overflow at 360x640, 768x1024, and 1280x800 in light and dark themes', (tester) async {
      for (final size in const [Size(360, 640), Size(768, 1024), Size(1280, 800)]) {
        for (final brightness in Brightness.values) {
          _setViewport(tester, size);
          await tester.pumpWidget(
            _wrapStudio(
              EduMockExamSheet(
                key: ValueKey('responsive-$size-$brightness'),
                paperTitle: '2025 年高等数学上学期期末闭卷模拟真题卷（含微积分与中值定理）',
                subject: '高等数学',
                questions: _uiQuestions(),
                enableCountdownTimer: false,
                clock: () => _fixedNow,
              ),
              brightness: brightness,
              textScale: size.width <= 360 ? 1.15 : 1.0,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Pre-start overflow at $size ($brightness)');

          await tester.tap(find.byKey(EduMockExamSheet.startButtonKey));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Live exam overflow at $size ($brightness)');

          await tester.tap(find.byKey(EduMockExamSheet.submitButtonKey));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(EduMockExamSheet.confirmSubmitButtonKey));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Report view overflow at $size ($brightness)');
        }
      }
    });
  });
}
