// Comprehensive unit, widget, and responsive layout tests for the DSH-EDU
// 3-Minute Micro-Retest Flash Queue & 5-Class Cognitive Mistake Taxonomy Engine.

import 'dart:convert';

import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

final _fixedNow = DateTime.utc(2026, 5, 10, 9, 0);
final _aliasOnly = EduMicroRetestItem(id: 'alias', subject: '数学', prompt: '计算 6 × 7', acceptedAliases: const ['42']);

EduMicroRetestItem _makeItem({
  required String id,
  required String subject,
  required String prompt,
  String topic = '核心微复测',
  String? formulaPreview,
  String? expectedAnswer,
  List<String> acceptedAliases = const [],
  String solutionSteps = '按步骤核验并检查边界条件。',
  String? sourceRef,
  int estimatedSeconds = 30,
  DateTime? dueAt,
  int pastAttempts = 2,
  int pastMistakes = 1,
  Map<EduMistakeCategory, int> pastMistakeCounts = const {},
  double masteryScore = 0.35,
}) => EduMicroRetestItem(
  id: id,
  subject: subject,
  topic: topic,
  prompt: prompt,
  formulaPreview: formulaPreview,
  expectedAnswer: expectedAnswer,
  acceptedAliases: acceptedAliases,
  solutionSteps: solutionSteps,
  sourceRef: sourceRef,
  estimatedSeconds: estimatedSeconds,
  dueAt: dueAt,
  pastAttempts: pastAttempts,
  pastMistakes: pastMistakes,
  pastMistakeCounts: pastMistakeCounts,
  masteryScore: masteryScore,
);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

Widget _wrapStudio(Widget child, {Brightness brightness = Brightness.light, double textScale = 1.0}) {
  final theme = applyEduStudioTheme(testTheme(brightness));
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
  });

  group('EduMicroRetestQueue.buildQueue', () {
    test('prioritizes overdue urgency and mistake density while interleaving subjects', () {
      final pool = <EduMicroRetestItem>[
        _makeItem(
          id: 'math-1',
          subject: '高等数学',
          prompt: '求 x^2 - 1 的因式分解',
          dueAt: _fixedNow.subtract(const Duration(hours: 36)),
          pastAttempts: 3,
          pastMistakes: 3,
          masteryScore: 0.15,
        ),
        _makeItem(
          id: 'math-2',
          subject: '高等数学',
          prompt: '求 sin(x)/x 在 x->0 的极限',
          dueAt: _fixedNow.subtract(const Duration(hours: 24)),
          pastAttempts: 4,
          pastMistakes: 3,
          masteryScore: 0.25,
        ),
        _makeItem(
          id: 'math-3',
          subject: '高等数学',
          prompt: '求 ln(x) 的导数',
          dueAt: _fixedNow.subtract(const Duration(hours: 12)),
          pastAttempts: 3,
          pastMistakes: 2,
          masteryScore: 0.40,
        ),
        _makeItem(
          id: 'la-1',
          subject: '线性代数',
          prompt: '求二阶对角阵的特征值之和',
          dueAt: _fixedNow.subtract(const Duration(hours: 30)),
          pastAttempts: 2,
          pastMistakes: 2,
          masteryScore: 0.20,
        ),
        _makeItem(
          id: 'la-2',
          subject: '线性代数',
          prompt: '判断奇异矩阵的行列式值',
          dueAt: _fixedNow.subtract(const Duration(hours: 10)),
          pastAttempts: 3,
          pastMistakes: 2,
          masteryScore: 0.35,
        ),
        _makeItem(
          id: 'prob-1',
          subject: '概率统计',
          prompt: '写出标准正态分布的均值与方差',
          dueAt: _fixedNow.add(const Duration(hours: 48)),
          pastAttempts: 4,
          pastMistakes: 0,
          masteryScore: 0.85,
        ),
      ];

      final queue = EduMicroRetestQueue.buildQueue(pool, maxItems: 6, now: _fixedNow);

      expect(queue, hasLength(6));
      // Most urgent overdue high-mistake item leads.
      expect(queue.first.id, 'math-1');
      // Interleaving guarantees no two consecutive items share the same subject here.
      for (var i = 1; i < queue.length; i++) {
        expect(
          queue[i].normalizedSubject,
          isNot(queue[i - 1].normalizedSubject),
          reason: 'Expected interleaved subjects at index $i: ${queue.map((e) => e.subject).toList()}',
        );
      }
      // Future mastered item with zero mistakes is ranked last.
      expect(queue.last.id, 'prob-1');
    });

    test('deduplicates repeated stems keeping the highest-urgency variant', () {
      final pool = <EduMicroRetestItem>[
        _makeItem(
          id: 'dup-low',
          subject: '高等数学',
          prompt: '求函数 f(x) = ln(x - 1) 的定义域。',
          dueAt: _fixedNow.add(const Duration(days: 2)),
          pastAttempts: 2,
          pastMistakes: 0,
          masteryScore: 0.8,
        ),
        _makeItem(
          id: 'dup-high',
          subject: '高等数学',
          prompt: '  求函数 f(x) ＝ ln(x − 1) 的定义域  ',
          dueAt: _fixedNow.subtract(const Duration(days: 3)),
          pastAttempts: 3,
          pastMistakes: 3,
          masteryScore: 0.1,
        ),
        _makeItem(
          id: 'other-1',
          subject: '线性代数',
          prompt: '单位矩阵 I_3 的秩是多少？',
          dueAt: _fixedNow.subtract(const Duration(hours: 4)),
        ),
      ];

      final queue = buildQueue(pool, now: _fixedNow);
      expect(queue.map((e) => e.id).toList(), ['dup-high', 'other-1']);
    });

    test('keeps factorials and decimal points distinct while folding equivalent typography', () {
      const prompts = ['求 5! 的值', '求 5 的值', '计算 1.2+3', '计算 12+3', '求５！的值。', '计算１．２＋３？'];
      final queue = buildQueue([
        for (final (i, prompt) in prompts.indexed) _makeItem(id: '$i', subject: '数学', prompt: prompt),
      ], now: _fixedNow);
      expect(queue.map((item) => item.prompt), prompts.take(4));
    });

    test('caps queue strictly by timeBudget and maxItems while fitting smaller items', () {
      final pool = <EduMicroRetestItem>[
        _makeItem(
          id: 'too-long',
          subject: '高等数学',
          prompt: '超长综合大题',
          estimatedSeconds: 120,
          dueAt: _fixedNow.subtract(const Duration(days: 5)),
          pastMistakes: 5,
        ),
        _makeItem(
          id: 'fit-1',
          subject: '线性代数',
          prompt: '快速闪测 A',
          estimatedSeconds: 40,
          dueAt: _fixedNow.subtract(const Duration(days: 2)),
        ),
        _makeItem(
          id: 'fit-2',
          subject: '概率统计',
          prompt: '快速闪测 B',
          estimatedSeconds: 45,
          dueAt: _fixedNow.subtract(const Duration(days: 1)),
        ),
        _makeItem(
          id: 'fit-3',
          subject: '离散数学',
          prompt: '快速闪测 C',
          estimatedSeconds: 30,
          dueAt: _fixedNow.subtract(const Duration(hours: 6)),
        ),
      ];

      final queue = EduMicroRetestQueue.buildQueue(
        pool,
        maxItems: 5,
        timeBudget: const Duration(seconds: 90),
        now: _fixedNow,
      );

      final totalSeconds = queue.fold<int>(0, (sum, e) => sum + e.estimatedSeconds);
      expect(totalSeconds, lessThanOrEqualTo(90));
      expect(queue.map((e) => e.id), isNot(contains('too-long')));
      expect(queue.map((e) => e.id).toList(), ['fit-1', 'fit-2']);

      final maxCapped = EduMicroRetestQueue.buildQueue(
        pool,
        maxItems: 1,
        timeBudget: const Duration(minutes: 10),
        now: _fixedNow,
      );
      expect(maxCapped, hasLength(1));
    });

    test('boosts focusSubject to lead the sprint queue', () {
      final pool = <EduMicroRetestItem>[
        _makeItem(id: 'math-due', subject: '高等数学', prompt: '高数题目', dueAt: _fixedNow.subtract(const Duration(hours: 8))),
        _makeItem(id: 'la-focus', subject: '线性代数', prompt: '线代题目', dueAt: _fixedNow.subtract(const Duration(hours: 2))),
      ];

      final queue = EduMicroRetestQueue.buildQueue(pool, focusSubject: '线性代数', now: _fixedNow);
      expect(queue.first.id, 'la-focus');
    });
  });

  group('verifyMicroRetestAnswer', () {
    test('verifies algebraic equivalence and exact rationals via EduMathVerifier', () {
      final polyMatch = verifyMicroRetestAnswer('x^2 - 1', '(x-1)(x+1)');
      expect(polyMatch.isCorrect, isTrue);
      expect(polyMatch.method, EduAnswerMatchMethod.mathEquivalence);

      final rationalMatch = verifyMicroRetestAnswer('3/8', '37.5%');
      expect(rationalMatch.isCorrect, isTrue);
      expect(rationalMatch.exactRational, isTrue);

      final eqMatch = verifyMicroRetestAnswer('2x = 6', 'x - 3 = 0');
      expect(eqMatch.isCorrect, isTrue);

      final assignmentMatch = verifyMicroRetestAnswer('2', 'x = 2');
      expect(assignmentMatch.isCorrect, isTrue);

      final mismatch = verifyMicroRetestAnswer('x^2 - 1', '(x-1)(x-1)');
      expect(mismatch.isCorrect, isFalse);
      expect(mismatch.method, EduAnswerMatchMethod.mathEquivalence);
    });

    test('text fallback preserves factorials while allowing a trailing Chinese full stop', () {
      expect(verifyMicroRetestAnswer('5!', '5').isCorrect, isFalse);
      expect(verifyMicroRetestAnswer('5', '5!').isCorrect, isFalse);
      expect(verifyMicroRetestAnswer('5', '５！。').isCorrect, isFalse);
      expect(verifyMicroRetestAnswer('5!', '５！。').isCorrect, isTrue);
      expect(verifyMicroRetestAnswer('5', '5。').isCorrect, isTrue);
    });

    test('falls back to normalized text match for conceptual non-math answers', () {
      final textMatch = verifyMicroRetestAnswer('拉格朗日中值定理', '  拉格朗日中值定理。 ');
      expect(textMatch.isCorrect, isTrue);
      expect(textMatch.method, EduAnswerMatchMethod.normalizedText);

      final aliasMatch = verifyMicroRetestAnswer('必要不充分条件', '必要条件非充分', acceptedAliases: const ['必要条件非充分']);
      expect(aliasMatch.isCorrect, isTrue);

      final wrongText = verifyMicroRetestAnswer('必要不充分条件', '充分不必要条件');
      expect(wrongText.isCorrect, isFalse);
    });
  });

  group('Anti-self-deception invariant & session state machine', () {
    test('revealed item can never record independentPass even after entering the exact right answer', () {
      final item = _makeItem(id: 'guard-1', subject: '高等数学', prompt: '因式分解 x^2 - 1', expectedAnswer: 'x^2 - 1');
      final session = EduMicroRetestSession(queue: [item], startedAt: _fixedNow);

      session.revealAnswer();
      expect(session.currentAnswerRevealed, isTrue);
      expect(session.isCurrentIndependentPass, isFalse);
      expect(session.requiresMistakeTag, isTrue);

      // Even submitting the exact right answer after reveal stays blocked.
      final check = session.submitAnswer('(x-1)(x+1)');
      expect(check.verification.isCorrect, isTrue);
      expect(check.independentPass, isFalse);
      expect(check.blockedByReveal, isTrue);
      expect(check.outcome, EduRetestOutcome.revealedMiss);

      // Cannot commit without selecting a cognitive mistake tag.
      expect(session.canCommitCurrent, isFalse);
      expect(() => session.commitCurrentItem(now: _fixedNow), throwsStateError);

      session.selectMistakeCategory(EduMistakeCategory.entryStuck);
      session.selectRecallRating(EduRecallRating.hard);
      expect(session.canCommitCurrent, isTrue);

      final attempt = session.commitCurrentItem(elapsedSeconds: 25, now: _fixedNow);
      expect(attempt.independentPass, isFalse);
      expect(attempt.revealedAnswer, isTrue);
      expect(attempt.outcome, EduRetestOutcome.revealedMiss);
      expect(attempt.mistakeCategory, EduMistakeCategory.entryStuck);
      expect(attempt.masteryDelta, lessThan(0));
    });

    test('feedback on a wrong submission blocks copied answers only for that card', () {
      final queue = [
        _makeItem(id: 'first', subject: '高数', prompt: '计算 1/2 + 1/2', expectedAnswer: '1'),
        _makeItem(id: 'second', subject: '高数', prompt: '计算 2+2', expectedAnswer: '4'),
      ];
      final session = EduMicroRetestSession(queue: queue, startedAt: _fixedNow);
      expect(session.submitAnswer('2').outcome, EduRetestOutcome.incorrectAttempt);
      expect(session.currentAnswerRevealed, isTrue);
      final retry = session.submitAnswer('100%');
      expect(retry.verification.isCorrect, isTrue);
      expect(retry.blockedByReveal, isTrue);
      expect(session.canCommitCurrent, isFalse);
      session.selectMistakeCategory(EduMistakeCategory.signOrArithmetic);
      final attempt = session.commitCurrentItem(now: _fixedNow);
      expect(attempt.independentPass, isFalse);
      expect(attempt.revealedAnswer, isTrue);
      expect(attempt.masteryDelta, lessThanOrEqualTo(0));
      expect(session.currentAnswerRevealed, isFalse);
      expect(session.submitAnswer('4').independentPass, isTrue);
    });

    test('alias-only feedback hides the key and blocks independent credit on retry', () {
      final session = EduMicroRetestSession(queue: [_aliasOnly]);
      final miss = session.submitAnswer('41');
      expect(miss.outcome, EduRetestOutcome.incorrectAttempt);
      expect(miss.verification.detail, isNot(contains('42')));
      expect(session.currentAnswerRevealed, isTrue);
      final retry = session.submitAnswer('42');
      expect(retry.verification.isCorrect, isTrue);
      expect(retry.blockedByReveal, isTrue);
      expect(retry.independentPass, isFalse);
      expect(session.canCommitCurrent, isFalse);

      final firstTry = EduMicroRetestSession(queue: [_aliasOnly]).submitAnswer('6*7');
      expect(firstTry.independentPass, isTrue);
      expect(firstTry.verification.detail, isNot(contains('42')));
    });

    test('coordinate separators distinguish questions while full-width variants match', () {
      final first = _makeItem(id: 'A', subject: '数学', prompt: '求点(1,23)的横坐标？', expectedAnswer: '1');
      final previous = EduMicroRetestSession(queue: [first])..revealAnswer();
      final second = first.copyWith(id: 'B', prompt: '求点(12,3)的横坐标？', expectedAnswer: '12');
      final next = EduMicroRetestSession(queue: [second], previousRun: previous);
      expect(next.currentAnswerRevealed, isFalse);
      expect(next.submitAnswer('12').independentPass, isTrue);
      final alias = first.copyWith(id: 'C', prompt: '求点（1，23）的横坐标');
      expect(EduMicroRetestSession(queue: [alias], previousRun: previous).currentAnswerRevealed, isTrue);
    });

    test('punctuation before a separate formula cannot restore independent credit', () {
      final first = _makeItem(id: 'A', subject: '数学', prompt: '计算？', formulaPreview: '2+2', expectedAnswer: '4');
      final previous = EduMicroRetestSession(queue: [first])..revealAnswer();
      final duplicate = first.copyWith(id: 'B', prompt: '计算');
      final next = EduMicroRetestSession(queue: [duplicate], previousRun: previous);
      expect(next.submitAnswer('4').blockedByReveal, isTrue);
      expect(first.copyWith(formulaPreview: '2+3').normalizedStemKey, isNot(first.normalizedStemKey));
    });

    test('feedback follows a duplicate stem and keeps the replacement id protected', () {
      final first = _makeItem(id: 'A', subject: '数学', prompt: '计算 2+2？', expectedAnswer: '4');
      final duplicate = first.copyWith(id: 'B', prompt: '计算2+2');
      final previous = EduMicroRetestSession(queue: [first]);
      previous.submitAnswer('5');
      final next = EduMicroRetestSession(queue: [duplicate], previousRun: previous);
      expect(next.currentAnswerRevealed, isTrue);
      expect(next.currentSubmittedAnswer, isEmpty);
      expect(next.submitAnswer('4').blockedByReveal, isTrue);
      final refreshed = EduMicroRetestSession(queue: [duplicate.copyWith(prompt: '求和 2+2')], previousRun: next);
      expect(refreshed.submitAnswer('4').independentPass, isFalse);
    });

    test('blank ids and empty stem fingerprints never expose unrelated cards', () {
      final empty = _makeItem(id: ' ', subject: '数学', prompt: '？', expectedAnswer: '4');
      final first = EduMicroRetestSession(queue: [empty])..revealAnswer();
      expect(first.submitAnswer('4').blockedByReveal, isTrue);
      final other = EduMicroRetestSession(queue: [empty.copyWith(prompt: '求和 2+2')], previousRun: first);
      expect(other.submitAnswer('4').independentPass, isTrue);

      final a = EduMicroRetestSession(queue: [empty.copyWith(id: 'A')])..revealAnswer();
      final b = EduMicroRetestSession(queue: [empty.copyWith(id: 'B')], previousRun: a);
      expect(b.submitAnswer('4').independentPass, isTrue);
      final same = EduMicroRetestSession(queue: [empty.copyWith(id: ' A ', prompt: '改写后')], previousRun: a);
      expect(same.submitAnswer('4').blockedByReveal, isTrue);
    });

    test('returning to a skipped card keeps the reveal but resets the draft and tag', () {
      final other = _makeItem(id: 'other', subject: '数学', prompt: '计算 2+2', expectedAnswer: '4');
      final session = EduMicroRetestSession(queue: [_aliasOnly, other, _aliasOnly.copyWith(pastAttempts: 1)]);
      session.submitAnswer('41');
      session.selectMistakeCategory(EduMistakeCategory.entryStuck);
      session.skipCurrentItem();
      expect(session.submitAnswer('4').independentPass, isTrue);
      session.commitCurrentItem();

      expect(session.currentAnswerRevealed, isTrue);
      expect(session.currentSubmittedAnswer, isEmpty);
      expect(session.selectedMistakeCategory, isNull);
      expect(session.submitAnswer('42').blockedByReveal, isTrue);
      expect(session.canCommitCurrent, isFalse);
      session.selectMistakeCategory(EduMistakeCategory.signOrArithmetic);
      final attempt = session.commitCurrentItem();
      expect(attempt.outcome, EduRetestOutcome.revealedMiss);
      expect(attempt.revealedAnswer, isTrue);
      expect(session.buildSummary().independentPassCount, 1);
    });

    test('EduMicroRetestAttempt constructor and JSON parser enforce anti-self-deception invariant', () {
      expect(
        () => EduMicroRetestAttempt(
          itemId: 'bad',
          subject: '高数',
          prompt: 'test',
          outcome: EduRetestOutcome.independentPass,
          revealedAnswer: true,
          recallRating: EduRecallRating.instant,
          attemptedAt: _fixedNow,
        ),
        throwsArgumentError,
      );

      final tampered = EduMicroRetestAttempt.tryFromJson({
        'itemId': 'tampered-1',
        'subject': '高数',
        'prompt': 'test',
        'outcome': 'independent_pass',
        'revealedAnswer': true,
        'recallRating': 'instant',
        'attemptedAt': _fixedNow.toIso8601String(),
      });
      expect(tampered, isNotNull);
      expect(tampered!.independentPass, isFalse);
      expect(tampered.outcome, EduRetestOutcome.revealedMiss);
    });
  });

  group('Mistake taxonomy, summary aggregation, tutor prompt & JSON round-trip', () {
    test('exposes all 5 cognitive mistake categories with labels, hints, and tutor fragments', () {
      expect(EduMistakeCategory.values, hasLength(5));
      expect(EduMistakeCategory.values.map((c) => c.label).toList(), [
        '概念混淆',
        '符号与计算失误',
        '定义域与边界遗漏',
        '解题切入点卡壳',
        '审题漏条件',
      ]);
      for (final category in EduMistakeCategory.values) {
        expect(category.shortLabel, isNotEmpty);
        expect(category.diagnosticHint, isNotEmpty);
        expect(category.tutorWarningFragment, isNotEmpty);
        expect(EduMistakeCategory.tryParse(category.wireValue), category);
        expect(EduMistakeCategory.tryParse(category.label), category);
        expect(EduMistakeCategory.tryParse(category.shortLabel), category);
      }
    });

    test('aggregates summary stats, weak-point heatmap, and targeted tutor prompt', () {
      final attempts = <EduMicroRetestAttempt>[
        EduMicroRetestAttempt(
          itemId: 'q1',
          subject: '高等数学',
          topic: '因式分解',
          prompt: '化简 (x^2 - 1)',
          studentAnswer: '(x-1)(x+1)',
          expectedAnswer: 'x^2 - 1',
          outcome: EduRetestOutcome.independentPass,
          revealedAnswer: false,
          recallRating: EduRecallRating.instant,
          elapsedSeconds: 18,
          masteryBefore: 0.40,
          masteryAfter: 0.62,
          attemptedAt: _fixedNow,
        ),
        EduMicroRetestAttempt(
          itemId: 'q2',
          subject: '高等数学',
          topic: '对数定义域',
          prompt: '求 ln(x^2 - 4) 的定义域',
          studentAnswer: 'x > 2',
          expectedAnswer: '|x| > 2',
          outcome: EduRetestOutcome.incorrectAttempt,
          revealedAnswer: false,
          mistakeCategory: EduMistakeCategory.domainOrBoundary,
          recallRating: EduRecallRating.again,
          elapsedSeconds: 32,
          masteryBefore: 0.50,
          masteryAfter: 0.40,
          attemptedAt: _fixedNow,
        ),
        EduMicroRetestAttempt(
          itemId: 'q3',
          subject: '线性代数',
          topic: '矩阵可逆条件',
          prompt: '参数 a 为何值时矩阵可逆',
          studentAnswer: '',
          expectedAnswer: 'a != 0',
          outcome: EduRetestOutcome.revealedMiss,
          revealedAnswer: true,
          mistakeCategory: EduMistakeCategory.domainOrBoundary,
          recallRating: EduRecallRating.hard,
          elapsedSeconds: 28,
          masteryBefore: 0.35,
          masteryAfter: 0.30,
          attemptedAt: _fixedNow,
        ),
      ];

      final summary = EduMicroRetestSummary(attempts: attempts, totalQueuedItems: 3, totalElapsedSeconds: 78);

      expect(summary.completedCount, 3);
      expect(summary.independentPassCount, 1);
      expect(summary.revealedCount, 1);
      expect(summary.missedCount, 2);
      expect(summary.independentPassRate, closeTo(1 / 3, 1e-6));
      expect(summary.dominantMistakeCategory, EduMistakeCategory.domainOrBoundary);
      expect(summary.weakPointHeatmap['高等数学 · 对数定义域'], 1);
      expect(summary.weakPointHeatmap['线性代数 · 矩阵可逆条件'], 1);
      expect(summary.masteryDelta, closeTo((0.22 - 0.10 - 0.05) / 3, 1e-6));

      final tutorPrompt = summary.buildTargetedTutorPrompt(studentGoal: '考前扫清定义域失分');
      expect(tutorPrompt, contains('独立过关 1 / 3 题'));
      expect(tutorPrompt, contains('定义域与边界遗漏×2'));
      expect(tutorPrompt, contains(EduMistakeCategory.domainOrBoundary.tutorWarningFragment));
      expect(tutorPrompt, contains('高等数学·对数定义域'));
      expect(tutorPrompt, contains('考前扫清定义域失分'));

      // Merging two profiles accumulates category and per-subject counts accurately.
      final secondProfile = EduMistakeProfile(
        countsByCategory: const {EduMistakeCategory.signOrArithmetic: 3, EduMistakeCategory.domainOrBoundary: 1},
        countsBySubject: const {
          '高等数学': {EduMistakeCategory.signOrArithmetic: 3},
        },
      );
      final merged = summary.mistakeProfile.merge(secondProfile);
      expect(merged.totalMistakes, 6);
      expect(merged.countFor(EduMistakeCategory.domainOrBoundary), 3);
      expect(merged.countFor(EduMistakeCategory.signOrArithmetic), 3);
      expect(merged.countsBySubject['高等数学']?[EduMistakeCategory.signOrArithmetic], 3);
      expect(merged.countsBySubject['高等数学']?[EduMistakeCategory.domainOrBoundary], 1);

      // Zero-mistake 100% pass summary produces an advanced-challenge tutor prompt.
      final perfectSummary = EduMicroRetestSummary(
        attempts: [attempts.first],
        totalQueuedItems: 1,
        totalElapsedSeconds: 18,
      );
      expect(perfectSummary.independentPassRate, 1.0);
      expect(perfectSummary.dominantMistakeCategory, isNull);
      final perfectPrompt = perfectSummary.buildTargetedTutorPrompt();
      expect(perfectPrompt, contains('本轮零错因全部独立过关'));
      expect(perfectPrompt, contains('换结构进阶变式'));
    });

    test('round-trips items, attempts, mistake profiles, summaries, and logs through JSON', () {
      final item = _makeItem(
        id: 'json-1',
        subject: '概率统计',
        topic: '条件概率',
        prompt: '已知 P(A)=0.5, P(AB)=0.25，求 P(B|A)',
        formulaPreview: 'P(B|A) = P(AB) / P(A)',
        expectedAnswer: '1/2',
        acceptedAliases: const ['0.5', '50%'],
        solutionSteps: '直接套用条件概率定义：0.25 / 0.5 = 0.5。',
        sourceRef: '概率论 P.18',
        dueAt: _fixedNow,
        pastAttempts: 4,
        pastMistakes: 2,
        pastMistakeCounts: const {EduMistakeCategory.misreadCondition: 2},
        masteryScore: 0.45,
      );
      final decodedItem = EduMicroRetestItem.fromJson(jsonDecode(jsonEncode(item.toJson())) as Map<String, Object?>);
      expect(decodedItem, item);

      final attempt = EduMicroRetestAttempt(
        itemId: 'json-1',
        subject: '概率统计',
        topic: '条件概率',
        prompt: item.prompt,
        studentAnswer: '0.25',
        expectedAnswer: '1/2',
        outcome: EduRetestOutcome.incorrectAttempt,
        revealedAnswer: false,
        mistakeCategory: EduMistakeCategory.misreadCondition,
        recallRating: EduRecallRating.again,
        elapsedSeconds: 22,
        masteryBefore: 0.45,
        masteryAfter: 0.35,
        attemptedAt: _fixedNow,
        note: '看反了条件事件',
      );
      final summary = EduMicroRetestSummary(attempts: [attempt], totalQueuedItems: 1, totalElapsedSeconds: 22);
      final decodedSummary = EduMicroRetestSummary.fromJson(
        jsonDecode(jsonEncode(summary.toJson())) as Map<String, Object?>,
      );
      expect(decodedSummary, summary);

      final log = EduMicroRetestLog(attempts: [attempt], updatedAt: _fixedNow);
      final decodedLog = EduMicroRetestLog.tryFromJsonString(log.toJsonString());
      expect(decodedLog, log);
      expect(decodedLog!.profile.dominantCategory, EduMistakeCategory.misreadCondition);
    });
  });

  group('EduMicroRetestSheet widget flows', () {
    Future<void> submit(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), text);
      await tester.pump();
      await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
      await tester.pumpAndSettle();
    }

    final flowItems = <EduMicroRetestItem>[
      _makeItem(
        id: 'w-1',
        subject: '高等数学',
        topic: '平方差分解',
        prompt: '请写出与 x^2 - 1 等价的因式分解形式',
        formulaPreview: 'x^2 - 1',
        expectedAnswer: 'x^2 - 1',
        solutionSteps: '利用平方差公式 a^2 - b^2 = (a - b)(a + b)，得 (x - 1)(x + 1)。',
        sourceRef: '高数讲义 P.12',
      ),
      _makeItem(
        id: 'w-2',
        subject: '线性代数',
        topic: '对数与定义域边界',
        prompt: '若 1/(x - 2) 有意义，x 不能取哪个值？',
        formulaPreview: 'f(x) = 1 / (x - 2)',
        expectedAnswer: '2',
        solutionSteps: '分母不能为零，即 x - 2 != 0，因此 x 不能取 2。',
        sourceRef: '微积分基础 P.7',
      ),
    ];

    testWidgets(
      'completes multi-item flow (1 independent pass + 1 revealed miss with mistake tag -> summary & tutor CTA)',
      (tester) async {
        _setViewport(tester, const Size(768, 1024));
        EduMicroRetestSummary? completedSummary;
        String? sentTutorPrompt;

        await tester.pumpWidget(
          _wrapStudio(
            EduMicroRetestSheet(
              items: flowItems,
              autoBuildQueue: false,
              enableCountdownTimer: false,
              now: _fixedNow,
              onCompleted: (summary) => completedSummary = summary,
              onSendWeaknessToTutor: (prompt) => sentTutorPrompt = prompt,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Card 1: header progress, countdown pill, subject pill.
        expect(find.text('第 1 / 2 题'), findsOneWidget);
        expect(find.text('03:00'), findsOneWidget);
        expect(find.text('高等数学'), findsOneWidget);

        // Submit equivalent algebraic answer "(x-1)(x+1)" -> green independent pass.
        await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), '(x-1)(x+1)');
        await tester.pump();
        await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
        await tester.pumpAndSettle();

        expect(find.text('独立答对'), findsOneWidget);
        await tester.tap(find.byKey(EduMicroRetestSheet.ratingButtonKey(EduRecallRating.instant)));
        await tester.pump();
        await tester.tap(find.byKey(EduMicroRetestSheet.nextButtonKey));
        await tester.pumpAndSettle();

        // Card 2: reveal solution -> anti-self-deception banner & mandatory mistake tag.
        expect(find.text('第 2 / 2 题'), findsOneWidget);
        expect(find.text('线性代数'), findsOneWidget);

        await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
        await tester.pumpAndSettle();

        expect(find.text('已看解析（不算独立过）'), findsOneWidget);
        expect(find.text('选择错因（必选）'), findsOneWidget);

        // Next button must be disabled until one of the 5 mistake chips is selected.
        final nextBtnBefore = tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey));
        expect(nextBtnBefore.onPressed, isNull);

        // Select '边界遗漏' + '再练' -> button becomes active.
        await tester.ensureVisible(find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.domainOrBoundary)));
        await tester.tap(find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.domainOrBoundary)));
        await tester.pumpAndSettle();
        expect(find.text(EduMistakeCategory.domainOrBoundary.diagnosticHint), findsOneWidget);

        await tester.ensureVisible(find.byKey(EduMicroRetestSheet.ratingButtonKey(EduRecallRating.again)));
        await tester.tap(find.byKey(EduMicroRetestSheet.ratingButtonKey(EduRecallRating.again)));
        await tester.pump();

        await tester.ensureVisible(find.byKey(EduMicroRetestSheet.nextButtonKey));
        await tester.tap(find.byKey(EduMicroRetestSheet.nextButtonKey));
        await tester.pumpAndSettle();

        // Summary report card rendered with accurate stats & mistake breakdown.
        expect(find.byKey(EduMicroRetestSheet.summaryCardKey), findsOneWidget);
        expect(find.text('微复测 · 复盘小结'), findsOneWidget);
        expect(find.text('50%'), findsOneWidget);
        expect(find.text('1 / 2 题'), findsOneWidget);
        expect(find.text('定义域与边界遗漏'), findsWidgets);

        expect(completedSummary, isNotNull);
        expect(completedSummary!.independentPassCount, 1);
        expect(completedSummary!.revealedCount, 1);
        expect(completedSummary!.independentPassRate, closeTo(0.5, 1e-6));
        expect(completedSummary!.dominantMistakeCategory, EduMistakeCategory.domainOrBoundary);

        // Tap AI tutor CTA -> passes targeted prompt.
        await tester.ensureVisible(find.byKey(EduMicroRetestSheet.sendToTutorButtonKey));
        await tester.tap(find.byKey(EduMicroRetestSheet.sendToTutorButtonKey));
        await tester.pump();

        expect(sentTutorPrompt, isNotNull);
        expect(sentTutorPrompt, contains('定义域与边界遗漏'));
        expect(sentTutorPrompt, contains('线性代数·对数与定义域边界'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('empty queue renders calm empty studio state cleanly', (tester) async {
      _setViewport(tester, const Size(360, 640));
      var closed = false;

      await tester.pumpWidget(
        _wrapStudio(EduMicroRetestSheet(items: const [], enableCountdownTimer: false, onClose: () => closed = true)),
      );
      await tester.pumpAndSettle();

      expect(find.text('今天没有待复测的题目'), findsOneWidget);
      await tester.tap(find.text('返回书桌'));
      await tester.pump();
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('anti-self-deception UI blocks independentPass when right answer is submitted after reveal', (
      tester,
    ) async {
      _setViewport(tester, const Size(768, 1024));

      await tester.pumpWidget(
        _wrapStudio(
          EduMicroRetestSheet(
            items: [flowItems.first],
            autoBuildQueue: false,
            enableCountdownTimer: false,
            now: _fixedNow,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Reveal answer first.
      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await tester.pumpAndSettle();

      // Now enter the exact mathematically equivalent answer and submit.
      await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), '(x-1)(x+1)');
      await tester.pump();
      await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
      await tester.pumpAndSettle();

      expect(find.text('已看解析 · 本题不算独立过'), findsOneWidget);
      expect(find.text('独立答对'), findsNothing);
      final nextBtn = tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey));
      expect(nextBtn.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('alias-only feedback never prints the hidden answer or awards a pass on retry', (tester) async {
      _setViewport(tester, const Size(768, 1024));
      await tester.pumpWidget(_wrapStudio(EduMicroRetestSheet(items: [_aliasOnly], enableCountdownTimer: false)));
      await submit(tester, '41');
      expect(find.text('数学表达式不等价'), findsOneWidget);
      expect(find.textContaining('42'), findsNothing);
      await submit(tester, '42');
      expect(find.text('独立答对'), findsNothing);
      expect(find.textContaining('看过解析'), findsNothing);
      expect(find.textContaining('已看解析'), findsNothing);
      expect(find.textContaining('参考答案'), findsNothing);
      expect(find.text('非首次独立作答 · 本题不算独立过'), findsOneWidget);
      expect(find.text('本题已非首次独立作答，答对仅作跟练，请标出错因，下次独立再测一次。'), findsOneWidget);
      expect(find.text('选择错因（必选）'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
    });

    testWidgets('answer-only card without explanation uses reference-answer copy instead of explanation copy', (
      tester,
    ) async {
      _setViewport(tester, const Size(768, 1024));
      final answerOnly = EduMicroRetestItem(
        id: 'answer-only',
        subject: '数学',
        prompt: '计算 6 × 7',
        expectedAnswer: '42',
      );
      await tester.pumpWidget(_wrapStudio(EduMicroRetestSheet(items: [answerOnly], enableCountdownTimer: false)));

      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await tester.pumpAndSettle();
      expect(find.text('参考答案：42'), findsOneWidget);
      expect(find.text('已看参考答案（不算独立过）'), findsOneWidget);
      expect(find.textContaining('已看解析'), findsNothing);

      await submit(tester, '42');
      expect(find.text('独立答对'), findsNothing);
      expect(find.textContaining('看过解析'), findsNothing);
      expect(find.textContaining('已看解析'), findsNothing);
      expect(find.text('已看参考答案 · 本题不算独立过'), findsOneWidget);
      expect(find.text('看过参考答案后答对仅作跟练，请标出错因，下次独立再测一次。'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
    });

    testWidgets('a reveal survives changes to queue options that leave the same cards in the same session', (
      tester,
    ) async {
      _setViewport(tester, const Size(768, 1024));
      Future<void> show({int maxItems = 6, String? focusSubject, bool auto = false, int minutes = 3}) async {
        await tester.pumpWidget(
          _wrapStudio(
            EduMicroRetestSheet(
              sessionId: 'same',
              items: [flowItems.last],
              autoBuildQueue: auto,
              maxItems: maxItems,
              focusSubject: focusSubject,
              timeBudget: Duration(minutes: minutes),
              enableCountdownTimer: false,
              now: _fixedNow,
            ),
          ),
        );
      }

      await show();
      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await tester.pumpAndSettle();
      await show(maxItems: 1);
      expect(find.text('参考答案：2'), findsOneWidget);
      await show(maxItems: 1, focusSubject: '线性代数');
      expect(find.text('参考答案：2'), findsOneWidget);
      await show(auto: true);
      await show(auto: true, maxItems: 1, minutes: 2);
      expect(find.text('02:00'), findsOneWidget);
      await submit(tester, '2');
      expect(find.text('已看解析 · 本题不算独立过'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
      await show(auto: true, maxItems: 0);
      expect(find.text('今天没有待复测的题目'), findsOneWidget);
    });

    group('same-session reveal history', () {
      final a = flowItems.first.copyWith(dueAt: _fixedNow);
      final b = flowItems.last;
      Future<void> showPool(
        WidgetTester tester,
        List<EduMicroRetestItem> pool, {
        int maxItems = 1,
        String owner = 'A',
      }) {
        return tester.pumpWidget(
          _wrapStudio(
            EduMicroRetestSheet(
              sessionId: owner,
              items: pool,
              maxItems: maxItems,
              enableCountdownTimer: false,
              now: _fixedNow,
            ),
          ),
        );
      }

      for (final (change, pool, limit) in [
        ('increasing maxItems', [a, b], 2),
        ('refreshing pastAttempts', [a.copyWith(pastAttempts: a.pastAttempts + 1), b], 1),
      ]) {
        testWidgets('$change keeps the revealed card in guided practice', (tester) async {
          _setViewport(tester, const Size(768, 1024));
          await showPool(tester, [a, b]);
          await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
          await tester.pumpAndSettle();
          await showPool(tester, pool, maxItems: limit);
          expect(find.text('第 1 / $limit 题'), findsOneWidget);
          expect(find.text(a.prompt), findsOneWidget);
          await submit(tester, a.expectedAnswer!);
          expect(find.text('已看解析 · 本题不算独立过'), findsOneWidget);
          expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
        });
      }

      testWidgets('changing which duplicate stem wins cannot restore independent credit', (tester) async {
        _setViewport(tester, const Size(768, 1024));
        final first = _makeItem(id: 'A', subject: '数学', topic: '甲卷', prompt: '计算2+2', expectedAnswer: '4');
        final duplicate = first.copyWith(id: 'B', topic: '乙卷', pastMistakes: 0);
        await showPool(tester, [first, duplicate]);
        expect(find.text('甲卷'), findsOneWidget);
        await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
        await tester.pumpAndSettle();
        expect(find.text('参考答案：4'), findsOneWidget);

        final refreshed = [first, duplicate.copyWith(pastMistakes: 2)];
        await showPool(tester, refreshed);
        expect(find.text('乙卷'), findsOneWidget);
        await submit(tester, '4');
        expect(find.text('已看解析 · 本题不算独立过'), findsOneWidget);
        expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);

        await showPool(tester, refreshed, owner: 'B');
        expect(find.text('参考答案：4'), findsNothing);
        await submit(tester, '4');
        expect(find.text('独立答对'), findsOneWidget);
      });

      testWidgets('wrong-answer feedback follows the card when it leaves and rejoins the queue', (tester) async {
        _setViewport(tester, const Size(768, 1024));
        await showPool(tester, [b]);
        await submit(tester, '9');
        expect(find.text('参考答案：2'), findsOneWidget);

        await showPool(tester, [a]);
        await showPool(tester, [a, b], maxItems: 2);
        await submit(tester, a.expectedAnswer!);
        expect(find.text('独立答对'), findsOneWidget);
        await tester.tap(find.byKey(EduMicroRetestSheet.nextButtonKey));
        await tester.pumpAndSettle();
        expect(find.text(b.prompt), findsOneWidget);
        await submit(tester, '2');
        expect(find.text('已看解析 · 本题不算独立过'), findsOneWidget);

        await showPool(tester, [b], owner: 'B');
        expect(find.text('参考答案：2'), findsNothing);
        await submit(tester, '2');
        expect(find.text('独立答对'), findsOneWidget);
      });
    });

    testWidgets('omitting the factorial cannot earn an independent pass', (tester) async {
      _setViewport(tester, const Size(768, 1024));
      final item = _makeItem(id: 'factorial', subject: '数学', prompt: '用阶乘表示 120', expectedAnswer: '5!');
      await tester.pumpWidget(_wrapStudio(EduMicroRetestSheet(items: [item], enableCountdownTimer: false)));
      await submit(tester, '5');
      expect(find.text('独立答对'), findsNothing);
      expect(find.text('参考答案：5!'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
    });

    testWidgets('a correct retry after wrong-answer feedback still requires a mistake tag', (tester) async {
      _setViewport(tester, const Size(768, 1024));
      EduMicroRetestSummary? summary;
      await tester.pumpWidget(
        _wrapStudio(
          EduMicroRetestSheet(
            items: [flowItems.first],
            enableCountdownTimer: false,
            onCompleted: (value) => summary = value,
          ),
        ),
      );
      for (final answer in ['9', '(x-1)(x+1)']) {
        await submit(tester, answer);
        expect(find.text('参考答案：x^2 - 1'), findsOneWidget);
        expect(find.text('独立答对'), findsNothing);
        expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.nextButtonKey)).onPressed, isNull);
      }
      final tag = find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.entryStuck));
      await tester.ensureVisible(tag);
      await tester.tap(tag);
      await tester.pumpAndSettle();
      final next = find.byKey(EduMicroRetestSheet.nextButtonKey);
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(summary!.revealedCount, 1);
      expect(summary!.independentPassCount, 0);
      expect(summary!.attempts.single.mistakeCategory, EduMistakeCategory.entryStuck);
    });

    testWidgets('replacing a queue discards old attempts, timer and callbacks while equal rebuilds keep progress', (
      tester,
    ) async {
      _setViewport(tester, const Size(768, 1024));
      final reports = <String>[];
      Future<void> show(List<EduMicroRetestItem> items, String owner) async {
        await tester.pumpWidget(
          _wrapStudio(
            EduMicroRetestSheet(
              items: items,
              autoBuildQueue: false,
              onCompleted: (summary) => reports.add('$owner/${summary.attempts.single.itemId}'),
            ),
          ),
        );
        await tester.pump();
      }

      final next = find.byKey(EduMicroRetestSheet.nextButtonKey);
      await show([flowItems.first], 'A');
      await submit(tester, 'x^2 - 1');
      await tester.pump(const Duration(seconds: 2));
      await show([flowItems.first], 'A');
      expect(find.text('02:58'), findsOneWidget);
      final oldNext = tester.widget<FilledButton>(next).onPressed!;

      await show([flowItems.last], 'B');
      expect(find.text('03:00'), findsOneWidget);
      expect(find.text(flowItems.last.prompt), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(EduMicroRetestSheet.answerFieldKey)).controller!.text, isEmpty);
      expect(next, findsNothing);
      await submit(tester, '2');
      oldNext();
      expect(reports, isEmpty);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(reports, ['B/w-2']);

      await show([flowItems.first], 'C');
      expect(find.byKey(EduMicroRetestSheet.summaryCardKey), findsNothing);
      expect(find.text(flowItems.first.prompt), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('changing conversations resets the same queue and invalidates the old tutor action', (tester) async {
      _setViewport(tester, const Size(768, 1024));
      final sent = <String>[];
      Future<void> show(String sessionId) async {
        await tester.pumpWidget(
          _wrapStudio(
            EduMicroRetestSheet(
              sessionId: sessionId,
              items: [flowItems.last],
              enableCountdownTimer: false,
              onSendWeaknessToTutor: (_) => sent.add(sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show('A');
      await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), '2');
      await tester.pump();
      await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMicroRetestSheet.nextButtonKey));
      await tester.pumpAndSettle();
      final oldSend = tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.sendToTutorButtonKey)).onPressed!;
      await show('B');
      oldSend();
      expect(sent, isEmpty);
      expect(find.byKey(EduMicroRetestSheet.summaryCardKey), findsNothing);
      expect(find.byKey(EduMicroRetestSheet.answerFieldKey), findsOneWidget);
    });

    testWidgets('countdown timer ticks cleanly and disposes without pending timers', (tester) async {
      _setViewport(tester, const Size(768, 1024));

      await tester.pumpWidget(
        _wrapStudio(
          EduMicroRetestSheet(
            items: [flowItems.first],
            autoBuildQueue: false,
            timeBudget: const Duration(minutes: 3),
            enableCountdownTimer: true,
            now: _fixedNow,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('03:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('02:58'), findsOneWidget);

      // Disposing unmounts the sheet and cancels its periodic timer cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('showEduMicroRetestSheet launches cleanly on narrow (bottom sheet) and wide (dialog) viewports', (
      tester,
    ) async {
      for (final size in const [Size(360, 640), Size(1280, 800)]) {
        _setViewport(tester, size);
        await tester.pumpWidget(
          _wrapStudio(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () {
                    showEduMicroRetestSheet(
                      context,
                      items: [flowItems.first],
                      autoBuildQueue: false,
                      enableCountdownTimer: false,
                      now: _fixedNow,
                    );
                  },
                  child: const Text('启动闪测'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('启动闪测'));
        await tester.pumpAndSettle();

        expect(find.text('第 1 / 1 题'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('关闭微复测'));
        await tester.pumpAndSettle();
        expect(find.text('第 1 / 1 题'), findsNothing);
      }
    });
  });

  group('EduMicroRetestSheet responsive layout smoke (zero overflow)', () {
    final viewports = <({String name, Size size})>[
      (name: '360x640 narrow phone', size: const Size(360, 640)),
      (name: '768x1024 tablet', size: const Size(768, 1024)),
      (name: '1280x800 desktop', size: const Size(1280, 800)),
    ];

    final stressItems = <EduMicroRetestItem>[
      _makeItem(
        id: 'layout-1',
        subject: '高等数学（多元微积分冲刺）',
        topic: '极坐标与定义域边界讨论',
        prompt: '计算函数 f(x) = ln(x^2 - 1) 的定义域，并说明为何不能忽略负半轴区间。',
        formulaPreview: 'f(x) = ln(x^2 - 1),  x^2 - 1 > 0',
        expectedAnswer: '2',
        solutionSteps: '先列真数严格大于零条件 x^2 - 1 > 0，解得 x < -1 或 x > 1，不可漏掉左侧开区间。',
        sourceRef: '期末模拟卷A P.14',
      ),
    ];

    for (final vp in viewports) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final modeLabel = brightness == Brightness.dark ? 'dark' : 'light';
        testWidgets('${vp.name} in $modeLabel renders active, feedback, and summary states with zero overflow', (
          tester,
        ) async {
          _setViewport(tester, vp.size);
          await tester.pumpWidget(
            _wrapStudio(
              EduMicroRetestSheet(
                items: stressItems,
                autoBuildQueue: false,
                enableCountdownTimer: false,
                now: _fixedNow,
                onSendWeaknessToTutor: (_) {},
              ),
              brightness: brightness,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Trigger miss feedback state with all 5 mistake chips + 4 recall pills.
          await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), '5');
          await tester.pump();
          await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Tag a mistake and advance to summary card.
          await tester.ensureVisible(
            find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.signOrArithmetic)),
          );
          await tester.tap(find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.signOrArithmetic)));
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.byKey(EduMicroRetestSheet.nextButtonKey));
          await tester.tap(find.byKey(EduMicroRetestSheet.nextButtonKey));
          await tester.pumpAndSettle();

          expect(find.byKey(EduMicroRetestSheet.summaryCardKey), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('360x640 narrow phone at 1.3x textScale renders with zero overflow', (tester) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _wrapStudio(
          EduMicroRetestSheet(
            items: stressItems,
            autoBuildQueue: false,
            enableCountdownTimer: false,
            now: _fixedNow,
            onSendWeaknessToTutor: (_) {},
          ),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
