// Unit tests for the pure-Dart Timed Closed-Book Mock Exam & Score-Gap
// Diagnostic engine (EduMockExamSession, EduMockExamReport,
// EduMockExamDraftRepository, and StudyLedgerLocalWriter bridge).

import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart' show EduMistakeCategory;
import 'package:dsh_app/edu/edu_mock_exam_session.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart' show eduLedgerKeyForQuestion;
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:flutter_test/flutter_test.dart';

final _fixedNow = DateTime.utc(2026, 6, 15, 9, 0);

List<EduParsedQuestion> _sampleExamQuestions() => const [
  EduParsedQuestion(
    id: 'q1',
    numberLabel: '1',
    stem: '设 f(x) = x^2，求导数 f\'(x) 在 x = 2 处的值。',
    options: ['2', '4', '6', '8'],
    maskedAnswer: 'B',
    maskedExplanation: 'f\'(x) = 2x，代入 x = 2 得 4。',
    sourceFile: '高数2025期末卷.pdf',
    pageLabel: '第 1 页',
    topic: '一元微积分',
    difficulty: 1,
    answerStatus: EduAnswerStatus.verified,
    correctOptionIndex: 1,
    points: 10,
  ),
  EduParsedQuestion(
    id: 'q2',
    numberLabel: '2',
    stem: '计算定积分 ∫_0^1 (3/4)x dx 的结果。',
    maskedAnswer: '3/8',
    maskedExplanation: '原函数为 (3/8)x^2，代入上下限得 3/8。',
    sourceFile: '高数2025期末卷.pdf',
    pageLabel: '第 1 页',
    topic: '一元微积分',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
    points: 20,
  ),
  EduParsedQuestion(
    id: 'q3',
    numberLabel: '3',
    stem: '化简代数表达式 x^2 - 1。',
    maskedAnswer: 'x^2 - 1',
    maskedExplanation: '平方差公式可写为 (x-1)(x+1)。',
    sourceFile: '高数2025期末卷.pdf',
    pageLabel: '第 2 页',
    topic: '线性代数',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
    points: 20,
  ),
  EduParsedQuestion(
    id: 'q4',
    numberLabel: '4',
    stem: '阐述拉格朗日中值定理的成立条件与几何意义。',
    maskedAnswer: '闭区间 [a,b] 连续、开区间 (a,b) 可导；存在 ξ 使切线斜率等于割线斜率。',
    maskedExplanation: '构造辅助函数并用罗尔定理证明。',
    sourceFile: '高数2025期末卷.pdf',
    pageLabel: '第 2 页',
    topic: '中值定理',
    difficulty: 3,
    answerStatus: EduAnswerStatus.verified,
    points: 30,
  ),
  EduParsedQuestion(
    id: 'q5',
    numberLabel: '5',
    stem: '证明对称正定矩阵的特征值全为正数（原卷无标准答案）。',
    sourceFile: '高数2025期末卷.pdf',
    pageLabel: '第 3 页',
    topic: '线性代数',
    difficulty: 3,
    answerStatus: EduAnswerStatus.missingSource,
    points: 20,
    diagnosticNote: '原卷未附证明过程，仅支持自评',
  ),
];

void main() {
  group('question classification & configuration', () {
    test('classifies choice, numeric/symbolic math, prose, and missing-source items accurately', () {
      final qs = _sampleExamQuestions();
      expect(classifyMockQuestion(qs[0]), EduMockQuestionKind.choice);
      expect(classifyMockQuestion(qs[1]), EduMockQuestionKind.calculation);
      expect(classifyMockQuestion(qs[2]), EduMockQuestionKind.calculation);
      expect(classifyMockQuestion(qs[3]), EduMockQuestionKind.openEnded);
      expect(classifyMockQuestion(qs[4]), EduMockQuestionKind.openEnded);

      // Plain English prose words (including 2-3 letter acronyms like DNA/ATP)
      // must not be misclassified as implicit products of single-letter variables.
      for (final word in const ['photosynthesis', 'DNA', 'ATP', 'cat']) {
        final proseQ = EduParsedQuestion(
          id: 'q_eng_$word',
          numberLabel: '6',
          stem: 'Short answer term?',
          maskedAnswer: word,
          sourceFile: 'bio.pdf',
          pageLabel: 'P.1',
          topic: 'Biology',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
        );
        expect(classifyMockQuestion(proseQ), EduMockQuestionKind.openEnded, reason: word);
      }
    });

    test('sanitizeMockOptionText strips balanced nested-paren math spoilers and no-space explanations while preserving stems', () {
      expect(sanitizeMockOptionText('1\n答案：A'), '1');
      expect(sanitizeMockOptionText('1【答案】A'), '1');
      expect(sanitizeMockOptionText('1答案：A'), '1');
      expect(sanitizeMockOptionText('连续且可导答案：B'), '连续且可导');
      expect(sanitizeMockOptionText('x正确答案：A'), 'x');
      expect(sanitizeMockOptionText('x答案：A'), 'x');
      expect(sanitizeMockOptionText('x答案=A'), 'x');
      expect(sanitizeMockOptionText('连续且可导解析：可导必连续'), '连续且可导');
      expect(sanitizeMockOptionText('x = a参考解析：代入即得'), 'x = a');
      expect(sanitizeMockOptionText('正确详解：由定理得'), '正确');
      // Balanced delimiter scanning for nested-parenthesis math spoilers:
      expect(sanitizeMockOptionText('f(x) (Answer: f(x) + 1)'), 'f(x)');
      expect(sanitizeMockOptionText('sin(x) （答案：cos(x)）'), 'sin(x)');
      expect(sanitizeMockOptionText('正确（参考答案：f(x) = x^2）'), '正确');
      expect(sanitizeMockOptionText('收敛（解析：由 lim(x->0) sin(x)/x = 1 可得选A）'), '收敛');
      expect(sanitizeMockOptionText('x > 0（答案：(0, 1) ∪ (2, 3)）'), 'x > 0');
      expect(sanitizeMockOptionText('区间（答案：[0, 1)）'), '区间');
      // Legitimate prose, chemistry "solution:", and multi-part lead-ins must stay intact:
      expect(sanitizeMockOptionText('求解：微分方程'), '求解：微分方程');
      expect(sanitizeMockOptionText('请作答：求解微分方程'), '请作答：求解微分方程');
      expect(
        sanitizeMockOptionText('In a chemical solution: 2 mol NaCl is dissolved in 1 L water. Find the molarity.'),
        'In a chemical solution: 2 mol NaCl is dissolved in 1 L water. Find the molarity.',
      );
      expect(
        sanitizeMockOptionText('结合材料，解答：\n(1) 求极限\n(2) 求积分'),
        '结合材料，解答：\n(1) 求极限\n(2) 求积分',
      );
      expect(sanitizeMockOptionText('x = 2\n解析：代入原方程即可验证'), 'x = 2');
      expect(sanitizeMockOptionText('正确 （参考答案：C）'), '正确');
      expect(sanitizeMockOptionText('连续且可导。答案：B'), '连续且可导。');
      expect(sanitizeMockOptionText('2x + 1 (Answer: A)'), '2x + 1');
      expect(sanitizeMockOptionText('求解微分方程的通解'), '求解微分方程的通解');
    });

    test('builds cleanly from EduMaterialRecord with auto-estimated duration', () {
      const record = EduMaterialRecord(
        id: 'mat-1',
        fileName: '微积分真题.txt',
        format: 'txt',
        importedAt: '2026-06-01T00:00:00Z',
        pages: [
          EduSourcePageRecord(
            pageNumber: 1,
            text: '1. 计算 1+1？（5分）\nA. 1\nB. 2\n答案：B\n2. 求 3/8 的小数形式？（10分）\n答案：0.375',
          ),
        ],
      );
      final session = EduMockExamSession.fromMaterialRecord(record, subject: '高等数学', now: _fixedNow);
      expect(session.questions, hasLength(2));
      expect(session.durationMinutes, greaterThanOrEqualTo(15));
      expect(session.maxScore, 15.0);
      expect(session.isConfiguring, isTrue);
    });
  });

  group('timer, pacing, and auto-submit', () {
    test('ticks countdown and per-question elapsed time, respects pause, and auto-submits on timeout', () {
      var session = EduMockExamSession.create(
        paperTitle: '计时测试卷',
        questions: _sampleExamQuestions().take(3).toList(),
        durationMinutes: 5, // 300s
        now: _fixedNow,
      ).start(now: _fixedNow);

      expect(session.remainingSeconds, 300);
      session = session.tickSeconds(20, now: _fixedNow);
      expect(session.remainingSeconds, 280);
      expect(session.totalElapsedSeconds, 20);
      expect(session.responseFor('q1').elapsedSeconds, 20);

      // Pause freezes countdown and question timer AND blocks answering/navigation/flags.
      session = session.togglePause(now: _fixedNow);
      expect(session.paused, isTrue);
      session = session.tickSeconds(50, now: _fixedNow);
      expect(session.remainingSeconds, 280);
      expect(session.responseFor('q1').elapsedSeconds, 20);

      final blockedSelect = session.selectOption('q1', 1, now: _fixedNow);
      final blockedText = session.updateAnswerText('q2', '3/8', now: _fixedNow);
      final blockedConf = session.setConfidence('q1', EduMockConfidence.high, now: _fixedNow);
      final blockedFlag = session.toggleFlag('q1', now: _fixedNow);
      final blockedNav = session.goToQuestion(1, now: _fixedNow);
      expect(blockedSelect.responseFor('q1').selectedOptionIndex, isNull);
      expect(blockedText.responseFor('q2').userAnswer, isEmpty);
      expect(blockedConf.responseFor('q1').confidence, isNull);
      expect(blockedFlag.responseFor('q1').flaggedForReview, isFalse);
      expect(blockedNav.currentIndex, 0);

      // Resume and switch to q2 -> spend 250s (overtime!), then q3 -> 30s -> timeout!
      session = session.togglePause(now: _fixedNow);
      session = session.goToQuestion(1, now: _fixedNow).tickSeconds(250, now: _fixedNow);
      session = session.goToQuestion(2, now: _fixedNow).tickSeconds(30, now: _fixedNow);

      expect(session.isSubmitted, isTrue);
      expect(session.autoSubmittedByTimeout, isTrue);
      expect(session.remainingSeconds, 0);
      expect(session.totalElapsedSeconds, 300);

      final report = session.buildReport();
      expect(report.overtimeQuestionIds, isNotEmpty);
      expect(report.overtimeQuestionIds.first, 'q2');
      expect(report.averageSecondsPerQuestion, closeTo(100.0, 1e-6));
    });
  });

  group('deterministic grading & anti-self-deception', () {
    test('grades choice, exact rational/symbolic EduMathVerifier calculations, and high-confidence traps', () {
      var session = EduMockExamSession.create(
        paperTitle: '高数2025期末卷',
        subject: '高等数学',
        questions: _sampleExamQuestions(),
        durationMinutes: 60,
        targetScorePercent: 85.0,
        now: _fixedNow,
      ).start(now: _fixedNow);

      // Q1 choice: wrong option A with HIGH confidence -> high-confidence trap!
      session = session
          .selectOption('q1', 0, now: _fixedNow)
          .setConfidence('q1', EduMockConfidence.high, now: _fixedNow)
          .toggleFlag('q1', now: _fixedNow);

      // Q2 numeric: equivalent percentage '37.5%' for '3/8' -> exact rational match!
      session = session
          .updateAnswerText('q2', '37.5%', now: _fixedNow)
          .setConfidence('q2', EduMockConfidence.medium, now: _fixedNow);

      // Q3 symbolic: algebraically equivalent '(x - 1)(x + 1)' for 'x^2 - 1'!
      session = session
          .updateAnswerText('q3', '(x - 1)(x + 1)', now: _fixedNow)
          .setConfidence('q3', EduMockConfidence.high, now: _fixedNow);

      // Q4 essay: non-empty key-points attempt.
      session = session.updateAnswerText('q4', '闭区间连续，开区间可导，存在一点切线平行割线', now: _fixedNow);

      // Q5 missing-source: non-empty attempt.
      session = session.updateAnswerText('q5', '取特征向量 x 非零，x^T A x = lambda ||x||^2 > 0', now: _fixedNow);

      session = session.submit(now: _fixedNow);
      var report = session.buildReport();

      final g1 = report.gradeById('q1')!;
      expect(g1.verdict, EduMockGradeVerdict.incorrect);
      expect(g1.earnedPoints, 0.0);
      expect(g1.independentPass, isFalse);
      expect(g1.isHighConfidenceMiss, isTrue);

      final g2 = report.gradeById('q2')!;
      expect(g2.verdict, EduMockGradeVerdict.correct);
      expect(g2.earnedPoints, 20.0);
      expect(g2.exactRational, isTrue);
      expect(g2.independentPass, isTrue);

      final g3 = report.gradeById('q3')!;
      expect(g3.verdict, EduMockGradeVerdict.correct);
      expect(g3.earnedPoints, 20.0);
      expect(g3.independentPass, isTrue);

      // Cannot overwrite deterministic wrong choice via recordSelfRating.
      final ignored = session.recordSelfRating('q1', 1.0, now: _fixedNow);
      expect(ignored.buildReport().gradeById('q1')!.earnedPoints, 0.0);

      // Q4 essay requires revealing solution before non-zero self-rating.
      final blockedRate = session.recordSelfRating('q4', 1.0, now: _fixedNow);
      expect(blockedRate.responseFor('q4').selfScoreRatio, isNull);

      // Reveal Q4 -> self-rate 50% (15/30 pts).
      session = session
          .revealSolutionForSelfCheck('q4', now: _fixedNow)
          .recordSelfRating('q4', 0.5, now: _fixedNow);

      // Reveal Q5 (missingSource) -> even at 100% self-rating, isSelfAssessed == true & independentPass == false!
      session = session
          .revealSolutionForSelfCheck('q5', now: _fixedNow)
          .recordSelfRating('q5', 1.0, now: _fixedNow);

      report = session.buildReport();
      final g4 = report.gradeById('q4')!;
      expect(g4.verdict, EduMockGradeVerdict.selfAssessedPartial);
      expect(g4.earnedPoints, 15.0);
      expect(g4.isSelfAssessed, isTrue);
      expect(g4.independentPass, isFalse);

      final g5 = report.gradeById('q5')!;
      expect(g5.verdict, EduMockGradeVerdict.selfAssessedFull);
      expect(g5.earnedPoints, 20.0);
      expect(g5.isSelfAssessed, isTrue);
      expect(g5.independentPass, isFalse);
      // Unverified items always stay in follow-up / missed handoff.
      expect(g5.needsFollowUp, isTrue);

      // Score vs target gap: earned = 0 + 20 + 20 + 15 + 20 = 75 / 100 vs target 85 -> gap 10 pts (10%).
      expect(report.earnedScore, closeTo(75.0, 1e-6));
      expect(report.maxScore, closeTo(100.0, 1e-6));
      expect(report.scorePercent, closeTo(75.0, 1e-6));
      expect(report.scoreGapPoints, closeTo(10.0, 1e-6));
      expect(report.scoreGapPercent, closeTo(10.0, 1e-6));
      expect(report.metTarget, isFalse);

      // High-confidence misses list contains Q1.
      expect(report.highConfidenceMissIds, ['q1']);

      // Topic loss ranking: 中值定理 lost 15 pts > 一元微积分 lost 10 pts > 线性代数 lost 0 pts.
      expect(report.topicLosses.map((t) => t.topic).toList(), ['中值定理', '一元微积分', '线性代数']);
      expect(report.topicLosses[0].lostPoints, closeTo(15.0, 1e-6));
      expect(report.topicLosses[1].lostPoints, closeTo(10.0, 1e-6));
      expect(report.topicLosses[2].lostPoints, closeTo(0.0, 1e-6));
    });

    test('strictly locks pre-submit peek in closed-book mode and permanently taints peek in practice mode', () {
      // Closed-book mode: peek is strictly locked.
      final closedBook = EduMockExamSession.create(
        paperTitle: '闭卷测试',
        questions: _sampleExamQuestions().take(2).toList(),
        practiceMode: false,
        now: _fixedNow,
      ).start(now: _fixedNow);
      final afterAttemptedPeek = closedBook.peekAnswerInPracticeMode('q1', now: _fixedNow);
      expect(afterAttemptedPeek.responseFor('q1').peekedAnswer, isFalse);
      expect(afterAttemptedPeek.isPreSubmitAnswerVisible('q1'), isFalse);

      // Practice mode: force-peek permanently taints item -> 0 points and 0 independent-pass credit.
      var practice = EduMockExamSession.create(
        paperTitle: '练习模式测试',
        questions: _sampleExamQuestions().take(2).toList(),
        practiceMode: true,
        now: _fixedNow,
      ).start(now: _fixedNow);
      practice = practice.peekAnswerInPracticeMode('q1', now: _fixedNow);
      expect(practice.responseFor('q1').peekedAnswer, isTrue);
      expect(practice.isPreSubmitAnswerVisible('q1'), isTrue);

      // Even after selecting the exact right option B, peeked item gets 0 credit.
      practice = practice.selectOption('q1', 1, now: _fixedNow).updateAnswerText('q2', '0.375', now: _fixedNow);
      practice = practice.submit(now: _fixedNow);

      final report = practice.buildReport();
      final g1 = report.gradeById('q1')!;
      expect(g1.verdict, EduMockGradeVerdict.peekedTainted);
      expect(g1.earnedPoints, 0.0);
      expect(g1.independentPass, isFalse);
      expect(g1.needsFollowUp, isTrue);

      final g2 = report.gradeById('q2')!;
      expect(g2.verdict, EduMockGradeVerdict.correct);
      expect(g2.independentPass, isTrue);
    });

    test('blocks post-submit essay solution reveal and non-zero self-rating when key-points attempt is blank', () {
      var session = EduMockExamSession.create(
        paperTitle: '简答防自欺',
        questions: [_sampleExamQuestions()[3]],
        now: _fixedNow,
      ).start(now: _fixedNow).submit(now: _fixedNow);

      expect(session.canRevealPostSubmitSolution('q4'), isFalse);
      final triedReveal = session.revealSolutionForSelfCheck('q4', now: _fixedNow);
      expect(triedReveal.responseFor('q4').solutionRevealed, isFalse);

      final triedFull = session.recordSelfRating('q4', 1.0, now: _fixedNow);
      expect(triedFull.responseFor('q4').selfScoreRatio, isNull);

      // Honest 0% concession is allowed and unlocks viewing the solution.
      session = session.recordSelfRating('q4', 0.0, now: _fixedNow);
      expect(session.responseFor('q4').selfScoreRatio, 0.0);
      expect(session.responseFor('q4').solutionRevealed, isTrue);
      expect(session.buildReport().gradeById('q4')!.earnedPoints, 0.0);
    });

    test('grades normalized choice letter without correctOptionIndex, equations, and truth values', () {
      const extraQuestions = [
        EduParsedQuestion(
          id: 'eq_choice',
          numberLabel: '1',
          stem: '选出第三个选项。',
          options: ['一', '二', '三'],
          maskedAnswer: '选 C',
          sourceFile: 'extra.txt',
          pageLabel: 'P.1',
          topic: '常识',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
          points: 10,
        ),
        EduParsedQuestion(
          id: 'eq_math',
          numberLabel: '2',
          stem: '写出与 2x - 4 = 0 等价的方程。',
          maskedAnswer: 'x = 2',
          sourceFile: 'extra.txt',
          pageLabel: 'P.1',
          topic: '方程',
          difficulty: 2,
          answerStatus: EduAnswerStatus.verified,
          points: 15,
        ),
        EduParsedQuestion(
          id: 'eq_bool',
          numberLabel: '3',
          stem: '判断：可导函数必连续。',
          maskedAnswer: '正确',
          sourceFile: 'extra.txt',
          pageLabel: 'P.1',
          topic: '微积分',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
          points: 5,
        ),
        EduParsedQuestion(
          id: 'eq_tf',
          numberLabel: '4',
          stem: 'True or False: Every differentiable function is continuous.',
          maskedAnswer: 'T',
          sourceFile: 'extra.txt',
          pageLabel: 'P.1',
          topic: '微积分',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
          points: 5,
        ),
      ];

      final report = EduMockExamSession.create(
        paperTitle: '客观扩展测试',
        questions: extraQuestions,
        now: _fixedNow,
      )
          .start(now: _fixedNow)
          .selectOption('eq_choice', 2, now: _fixedNow)
          .updateAnswerText('eq_math', '2x - 4 = 0', now: _fixedNow)
          .updateAnswerText('eq_bool', 'true', now: _fixedNow)
          .updateAnswerText('eq_tf', 'true', now: _fixedNow)
          .submit(now: _fixedNow)
          .buildReport();

      expect(report.earnedScore, closeTo(35.0, 1e-6));
      expect(report.independentPassCount, 4);
      expect(report.metTarget, isTrue);
      expect(report.scoreGapPoints, 0.0);
    });
  });

  group('ledger & retest bridge', () {
    test('syncs missed, peeked, and verified self-checked items to StudyLedgerLocalWriter without breaking guards', () async {
      final root = await Directory.systemTemp.createTemp('edu-mock-ledger-');
      addTearDown(() => root.delete(recursive: true));
      final fs = GuestFs(root);
      final writer = StudyLedgerLocalWriter.forFs(fs, clock: () => _fixedNow);

      var session = EduMockExamSession.create(
        paperTitle: '高数2025期末卷',
        subject: '高等数学',
        questions: _sampleExamQuestions(),
        practiceMode: true,
        now: _fixedNow,
      ).start(now: _fixedNow);

      // Q1: peeked -> recordAssist (blocks original independent_pass)
      session = session.peekAnswerInPracticeMode('q1', now: _fixedNow).selectOption('q1', 1, now: _fixedNow);
      // Q2: wrong calculation -> recordNeedsReview
      session = session.updateAnswerText('q2', '1/2', now: _fixedNow).setConfidence('q2', EduMockConfidence.high);
      // Q3: exact correct -> skipped by missed sync
      session = session.updateAnswerText('q3', '(x+1)(x-1)', now: _fixedNow);
      // Q4: verified essay, attempt + 100% self-check -> recordSelfCheck (self_checked, NEVER independent_pass)
      session = session.updateAnswerText('q4', '闭区间连续开区间可导，存在切线平行割线', now: _fixedNow);
      // Q5: missingSource -> always needs_review even if rated 100%
      session = session.updateAnswerText('q5', '特征值证明要点', now: _fixedNow);

      session = session
          .submit(now: _fixedNow)
          .setMistakeCategory('q2', EduMistakeCategory.domainOrBoundary, now: _fixedNow)
          .revealSolutionForSelfCheck('q4', now: _fixedNow)
          .recordSelfRating('q4', 1.0, now: _fixedNow)
          .revealSolutionForSelfCheck('q5', now: _fixedNow)
          .recordSelfRating('q5', 1.0, now: _fixedNow);

      final report = session.buildReport();
      final handoff = report.buildMissedHandoff();
      expect(handoff.mistakeCategoriesByQuestionId['q2'], EduMistakeCategory.domainOrBoundary);

      // Handoff puts high-confidence trap Q2 first, includes Q1/Q2/Q5, excludes Q3 & verified Q4.
      expect(handoff.missedQuestionIds, containsAll(['q1', 'q2', 'q5']));
      expect(handoff.missedQuestionIds.first, 'q2');
      expect(handoff.missedQuestionIds, isNot(contains('q3')));
      expect(handoff.summaryMarkdown(), isNot(contains('3/8')));
      expect(handoff.summaryMarkdown(), isNot(contains('辅助函数')));

      // Retest session builds a clean closed-book exam from missed items only
      // and never claims independentPass on identical previously seen questions.
      final retest = EduMockExamSession.retestMissed(handoff, now: _fixedNow)
          .start(now: _fixedNow)
          .updateAnswerText('q2', '3/8', now: _fixedNow)
          .selectOption('q1', 1, now: _fixedNow)
          .submit(now: _fixedNow);
      expect(retest.practiceMode, isFalse);
      expect(retest.isSamePaperRetest, isTrue);
      expect(retest.questions.map((q) => q.id), handoff.missedQuestionIds);
      final retestReport = retest.buildReport();
      expect(retestReport.isSamePaperRetest, isTrue);
      expect(retestReport.independentPassCount, 0);
      expect(retestReport.gradeById('q2')!.verdict, EduMockGradeVerdict.correct);

      // Sync to StudyLedgerLocalWriter with q2 marked as having revealed solution:
      // q2 must record seenAnswer=true before needs_review so original independent_pass is blocked.
      final sync = await report.syncMissedToStudyLedger(
        ledgerWriter: writer,
        sessionId: 'sess-mock-1',
        revealedSolutionIds: const {'q2'},
        now: _fixedNow,
      );
      expect(sync.ok, isTrue);
      expect(sync.writtenCount, 4); // q1 (assist), q2 (view + needs_review), q4 (self_checked), q5 (needs_review)

      final ledgerFile = fs.file('${GuestFs.dshHome}/dsh-edu/ledger.json');
      final ledger = StudyLedger.parse(ledgerFile.readAsStringSync());

      final key1 = eduLedgerKeyForQuestion(subject: '高等数学', question: _sampleExamQuestions()[0]);
      final key2 = eduLedgerKeyForQuestion(subject: '高等数学', question: _sampleExamQuestions()[1]);
      final key4 = eduLedgerKeyForQuestion(subject: '高等数学', question: _sampleExamQuestions()[3]);
      final key5 = eduLedgerKeyForQuestion(subject: '高等数学', question: _sampleExamQuestions()[4]);

      expect(ledger.findByKey(key1)?.assisted, isTrue);
      expect(ledger.findByKey(key1)?.status, StudyItemStatus.assistedOrGap);
      // Confirm anti-self-deception blocks direct independent_pass on peeked Q1 AND revealed Q2.
      expect((await writer.recordIndependentPass(key: key1)).blocked, 'assisted_attempt');
      expect(ledger.findByKey(key2)?.status, StudyItemStatus.needsReview);
      expect(ledger.findByKey(key2)?.seenAnswer, isTrue);
      expect((await writer.recordIndependentPass(key: key2)).blocked, 'assisted_attempt');
      expect(ledger.findByKey(key4)?.status, StudyItemStatus.selfChecked);
      expect(ledger.findByKey(key5)?.status, StudyItemStatus.needsReview);

      // summaryMarkdown() must also sanitize legacy inline stem spoilers.
      final leakyHandoff = EduMockExamSession.create(
        paperTitle: '旧卷',
        questions: const [
          EduParsedQuestion(
            id: 'leak_q',
            numberLabel: '1',
            stem: '求导数 f(x) (Answer: f(x) + 1)解析：秘密推导',
            maskedAnswer: '2x',
            sourceFile: 'old.pdf',
            pageLabel: 'P.1',
            topic: '导数',
            difficulty: 1,
            answerStatus: EduAnswerStatus.verified,
          ),
        ],
        now: _fixedNow,
      ).start(now: _fixedNow).submit(now: _fixedNow).buildReport().buildMissedHandoff();
      expect(leakyHandoff.summaryMarkdown(), isNot(contains('f(x) + 1')));
      expect(leakyHandoff.summaryMarkdown(), isNot(contains('秘密推导')));
    });
  });

  group('crash-safe persistence, epoch monotonicity & host scope isolation', () {
    test('persists atomically without leaking masked answers and restores mid-exam progress cleanly', () async {
      final dir = await Directory.systemTemp.createTemp('edu-mock-draft-');
      addTearDown(() => dir.delete(recursive: true));

      final repo = EduMockExamDraftRepository(hostScope: 'host-alpha', rootDir: () async => dir);
      var session = EduMockExamSession.create(
        paperTitle: '高数2025期末卷',
        subject: '高等数学',
        questions: _sampleExamQuestions(),
        durationMinutes: 90,
        practiceMode: true,
        hostScope: 'host-alpha',
        now: _fixedNow,
      ).start(now: _fixedNow);

      session = session
          .selectOption('q1', 1, now: _fixedNow)
          .setConfidence('q1', EduMockConfidence.high, now: _fixedNow)
          .toggleFlag('q1', now: _fixedNow)
          .tickSeconds(45, now: _fixedNow)
          .goToQuestion(1, now: _fixedNow)
          .updateAnswerText('q2', '3/8', now: _fixedNow)
          .peekAnswerInPracticeMode('q2', now: _fixedNow);

      expect(await repo.saveDraft(session.toDraftSnapshot()), isTrue);

      // Verify atomic rename left no temp files and never wrote masked answers to disk.
      final files = dir.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      final rawDisk = files.single.readAsStringSync();
      expect(rawDisk, isNot(contains('原函数为')));
      expect(rawDisk, isNot(contains('罗尔定理')));

      // Simulate cold restart with fresh session and restore from disk.
      final loaded = await repo.loadDraft(session.examId);
      expect(loaded, isNotNull);

      final fresh = EduMockExamSession.create(
        paperTitle: '高数2025期末卷',
        subject: '高等数学',
        questions: _sampleExamQuestions(),
        durationMinutes: 90,
        practiceMode: true,
        hostScope: 'host-alpha',
        now: _fixedNow,
      );
      final restored = fresh.restoreFromDraft(loaded!);

      expect(restored.isInProgress, isTrue);
      expect(restored.currentIndex, 1);
      expect(restored.remainingSeconds, 90 * 60 - 45);
      expect(restored.responseFor('q1').selectedOptionIndex, 1);
      expect(restored.responseFor('q1').flaggedForReview, isTrue);
      expect(restored.responseFor('q1').confidence, EduMockConfidence.high);
      expect(restored.responseFor('q1').elapsedSeconds, 45);
      expect(restored.responseFor('q2').userAnswer, '3/8');
      expect(restored.responseFor('q2').peekedAnswer, isTrue);
      expect(restored.epoch, session.epoch);
    });

    test('monotonic epoch guard rejects stale saves and isolates host scopes', () async {
      final rootA = await Directory.systemTemp.createTemp('edu-mock-host-a-');
      final rootB = await Directory.systemTemp.createTemp('edu-mock-host-b-');
      addTearDown(() async {
        await rootA.delete(recursive: true);
        await rootB.delete(recursive: true);
      });

      final repoA = EduMockExamDraftRepository(hostScope: 'scope-a', rootDir: () async => rootA);
      final repoB = EduMockExamDraftRepository(hostScope: 'scope-b', rootDir: () async => rootB);

      final s1 = EduMockExamSession.create(
        paperTitle: '试卷A',
        questions: _sampleExamQuestions().take(2).toList(),
        hostScope: 'scope-a',
        now: _fixedNow,
      ).start(now: _fixedNow); // epoch 2
      final s2 = s1.selectOption('q1', 0, now: _fixedNow); // epoch 3
      final s3 = s2.selectOption('q1', 1, now: _fixedNow).updateAnswerText('q2', '0.375', now: _fixedNow); // epoch 5

      // Newer epoch lands first.
      expect(await repoA.saveDraft(s3.toDraftSnapshot()), isTrue);
      // Stale older epoch must be rejected and cannot clobber disk.
      expect(await repoA.saveDraft(s2.toDraftSnapshot()), isFalse);
      expect(await repoA.saveDraft(s1.toDraftSnapshot()), isFalse);

      // Cross-scope write & cross-scope clearDraft are both rejected.
      expect(await repoB.saveDraft(s3.toDraftSnapshot()), isFalse);
      expect(await repoB.loadDraft(s3.examId), isNull);
      expect(await repoA.clearDraft(s3.examId, minEpoch: s3.epoch + 10, hostScope: 'scope-b'), isFalse);
      expect(await repoA.loadDraft(s3.examId), isNotNull);

      // Incompatible future schema version is rejected cleanly.
      expect(
        EduMockExamDraftSnapshot.tryFromJson({'v': eduMockExamSchemaVersion + 1, 'examId': 'x', 'hostScope': 'scope-a'}),
        isNull,
      );

      final onDisk = await repoA.loadDraft(s3.examId);
      expect(onDisk?.epoch, s3.epoch);
      expect(onDisk?.responses['q1']?.selectedOptionIndex, 1);
      expect(onDisk?.responses['q2']?.userAnswer, '0.375');

      // Stale clearDraft cannot delete a newer epoch.
      expect(await repoA.clearDraft(s3.examId, minEpoch: s2.epoch), isFalse);
      expect(await repoA.loadDraft(s3.examId), isNotNull);

      // Current clearDraft deletes cleanly, and a fresh attempt with withMinEpoch saves cleanly.
      expect(await repoA.clearDraft(s3.examId, minEpoch: s3.epoch), isTrue);
      expect(await repoA.loadDraft(s3.examId), isNull);

      final floor = await repoA.highestCommittedEpoch(s3.examId);
      final withFloor = await repoA.loadDraftWithFloor(s3.examId);
      expect(withFloor.draft, isNull);
      expect(withFloor.epochFloor, floor);

      final freshAttempt = EduMockExamSession.create(
        paperTitle: '试卷A',
        questions: _sampleExamQuestions().take(2).toList(),
        hostScope: 'scope-a',
        now: _fixedNow,
      ).withMinEpoch(floor, now: _fixedNow).start(now: _fixedNow);
      expect(await repoA.saveDraft(freshAttempt.toDraftSnapshot()), isTrue);
    });

    test('SHA-256 host-scope tokens prevent punctuation and CJK scope directory/file collisions', () async {
      final sharedDir = await Directory.systemTemp.createTemp('edu-mock-shared-scopes-');
      addTearDown(() => sharedDir.delete(recursive: true));

      const pairs = [
        ('host/a', 'host:a'),
        ('ssh://a@h:22', 'ssh://a:h@22'),
        ('实验室', '图书馆'),
      ];

      for (final (scopeA, scopeB) in pairs) {
        expect(eduMockExamHostScopeDirToken(scopeA), isNot(eduMockExamHostScopeDirToken(scopeB)));

        final repoA = EduMockExamDraftRepository(hostScope: scopeA, rootDir: () async => sharedDir);
        final repoB = EduMockExamDraftRepository(hostScope: scopeB, rootDir: () async => sharedDir);

        final sessionA = EduMockExamSession.create(
          paperTitle: '同卷隔离测试',
          questions: _sampleExamQuestions().take(2).toList(),
          hostScope: scopeA,
          now: _fixedNow,
        ).start(now: _fixedNow).selectOption('q1', 0, now: _fixedNow);

        final sessionB = EduMockExamSession.create(
          paperTitle: '同卷隔离测试',
          questions: _sampleExamQuestions().take(2).toList(),
          hostScope: scopeB,
          now: _fixedNow,
        ).start(now: _fixedNow).selectOption('q1', 1, now: _fixedNow);

        expect(sessionA.examId, sessionB.examId);
        expect((await repoA.draftFileFor(sessionA.examId)).path, isNot((await repoB.draftFileFor(sessionB.examId)).path));

        expect(await repoA.saveDraft(sessionA.toDraftSnapshot()), isTrue);
        expect(await repoB.saveDraft(sessionB.toDraftSnapshot()), isTrue);

        final loadedA = await repoA.loadDraft(sessionA.examId);
        final loadedB = await repoB.loadDraft(sessionB.examId);
        expect(loadedA?.responses['q1']?.selectedOptionIndex, 0);
        expect(loadedB?.responses['q1']?.selectedOptionIndex, 1);
      }
    });
  });
}
