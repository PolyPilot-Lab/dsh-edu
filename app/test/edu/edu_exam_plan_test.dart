import 'dart:async';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_exam_plan.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/state/edu_exam_plan_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

EduMaterialRecord _paperMaterial({
  required String id,
  required String fileName,
  required String text,
}) => EduMaterialRecord(
  id: id,
  fileName: fileName,
  format: 'pdf',
  importedAt: '2026-12-30T08:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: '第 1 页', text: text),
  ],
);

EduParsedQuestion _question({
  required String id,
  required String number,
  required String sourceFile,
  required String topic,
  required String stem,
  double? points,
  String? maskedAnswer,
  String? maskedExplanation,
  String? hint,
}) => EduParsedQuestion(
  id: id,
  numberLabel: number,
  stem: stem,
  sourceFile: sourceFile,
  pageLabel: '第 1 页',
  topic: topic,
  difficulty: 2,
  points: points,
  maskedAnswer: maskedAnswer,
  maskedExplanation: maskedExplanation,
  hint: hint,
  answerStatus: maskedAnswer == null ? EduAnswerStatus.missingSource : EduAnswerStatus.verified,
);

/// Store subclass allowing tests to block a specific `loadAllWithEpoch` call
/// until a controlled [Completer] resolves so async races are 100% deterministic.
class _DelayedLoadExamPlanStore extends EduExamPlanStore {
  _DelayedLoadExamPlanStore({
    required super.rootDir,
    required this.gateByScope,
  });

  final Map<String, Completer<void>> gateByScope;
  final Map<String, Completer<void>> startedByScope = {};
  Completer<void>? updateGate;
  Completer<void>? updateStarted;

  @override
  Future<EduExamPlanDiskSnapshot> loadAllWithEpoch(String hostScope) async {
    final gate = gateByScope.remove(hostScope);
    if (gate != null) {
      startedByScope.putIfAbsent(hostScope, Completer<void>.new).complete();
      await gate.future;
    }
    return super.loadAllWithEpoch(hostScope);
  }

  @override
  Future<EduExamPlan?> updatePlan(
    String hostScope,
    String subjectId,
    EduExamPlan? Function(EduExamPlan? current) transform, {
    bool Function()? isCurrent,
  }) async {
    final gate = updateGate;
    if (gate != null) {
      updateGate = null;
      updateStarted?.complete();
      await gate.future;
    }
    return super.updatePlan(hostScope, subjectId, transform, isCurrent: isCurrent);
  }
}

void main() {
  group('computePrintedPageShift', () {
    test('returns zero shift on empty or invalid pairs', () {
      expect(computePrintedPageShift(const []), EduPrintedPageShift.zero);
      expect(
        computePrintedPageShift(const [
          (pdfPage: 0, printedPage: 1),
          (pdfPage: 2, printedPage: 0),
          (pdfPage: 3, printedPage: -4),
          (pdfPage: 4, printedPage: 2001),
        ]),
        EduPrintedPageShift.zero,
      );
    });

    test('votes by median offset, resists outliers, and never emits negative/zero printed pages', () {
      final res = computePrintedPageShift(const [
        (pdfPage: 3, printedPage: 1),
        (pdfPage: 4, printedPage: 2),
        (pdfPage: 5, printedPage: 3),
        (pdfPage: 6, printedPage: 99), // bogus OCR header outlier
      ]);
      expect(res.shift, 2);
      expect(res.votes, 4);
      expect(res.confidence, 0.75);
      expect(res.printedPageFor(1), isNull);
      expect(res.printedPageFor(2), isNull);
      expect(res.printedPageFor(3), 1);
      expect(res.printedPageFor(5), 3);
      expect(res.formatSourceRef(sheetStart: 1, sheetEnd: 1), 'front-matter (sheet 1)');
      expect(res.formatSourceRef(sheetStart: 1, sheetEnd: 2), 'front-matter (sheets 1-2)');
      expect(res.formatSourceRef(sheetStart: 3, sheetEnd: 3), 'p.1 (sheet 3)');
      expect(res.formatSourceRef(sheetStart: 3, sheetEnd: 5), 'p.1-3 (sheets 3-5)');
    });

    test('extracts Chinese, English, and dashed header/footer page numbers matching split-exam.mjs', () {
      final pages = [
        '封面\n2025 期末考试',
        '说明\n考生须知',
        '- 1 -\n1. 计算极限',
        '2. 计算导数\n第 2 页 共 6 页',
        'Page 3 of 6\n3. 证明中值定理',
      ];
      final shift = computePrintedPageShiftFromPages(pages);
      expect(shift.shift, 2);
      expect(shift.votes, 3);
      expect(shift.confidence, 1.0);
    });
  });

  group('countPastPaperTopicPiles & moveQuestionBetweenPiles', () {
    test('deterministically counts occurrences across past papers, respects honesty note, and hides spoilers', () {
      final paper2024 = _paperMaterial(
        id: 'paper-2024',
        fileName: '2024_finals.pdf',
        text: '''
# 函数极限
1. 求极限 lim(x->0) sin(x)/x（10 分）
答案：1
解析：重要极限。

# 微分中值定理
2. 证明存在一点使得 f'(c)=0（15 分）
答案：由罗尔定理
''',
      );
      final paper2025 = _paperMaterial(
        id: 'paper-2025',
        fileName: '2025_finals.pdf',
        text: '''
# 函数极限
1. 求极限 lim(x->0) (e^x - 1)/x（12 分）
答案：1

# 级数敛散
2. 判断正项级数收敛性（8 分）
''',
      );

      final summary = countPastPaperTopicPiles([paper2024, paper2025]);
      expect(summary.totalPapers, 2);
      expect(summary.totalQuestions, 4);
      expect(summary.honestyNote, contains('不押题'));
      expect(summary.honestyNote, isNot(contains('%')));
      expect(summary.piles.map((p) => p.topic).toList(), ['函数极限', '微分中值定理', '级数敛散']);

      final limitPile = summary.piles.first;
      expect(limitPile.questionCount, 2);
      expect(limitPile.paperCount, 2);
      expect(limitPile.totalPoints, 22.0);
      expect(limitPile.isHighFrequency, isTrue);

      for (final ref in limitPile.questionRefs) {
        expect(ref.stemPreview, isNot(contains('重要极限')));
        expect(ref.stemPreview, isNot(contains('答案：1')));
      }

      final highFreq = summary.onlyHighFrequency();
      expect(highFreq.piles, hasLength(1));
      expect(highFreq.piles.single.topic, '函数极限');
    });

    test('caps multi-topic assignments at 2 unique topics and tracks loose questions', () {
      final qs = [
        _question(id: 'q1', number: '1', sourceFile: 'a.pdf', topic: '未分类', stem: '题1', points: 10),
        _question(id: 'q2', number: '2', sourceFile: 'a.pdf', topic: '未分类', stem: '题2', points: 5),
      ];
      final summary = countTopicPilesFromQuestions(
        qs,
        topicAssignmentsByQuestionId: const {
          'q1': ['极限', '极限', '导数', '级数'], // dedup + capped at 2
        },
      );
      expect(summary.piles.map((p) => p.topic).toSet(), {'极限', '导数'});
      expect(summary.piles.any((p) => p.topic == '级数'), isFalse);
      expect(summary.looseQuestionIds, ['q2']);
    });

    test('moveQuestionBetweenPiles updates counts, drops empty pile, supports new topic, and ignores no-ops', () {
      final qs = [
        _question(id: 'q1', number: '1', sourceFile: '2024.pdf', topic: '极限', stem: '极限题1', points: 10),
        _question(id: 'q2', number: '2', sourceFile: '2025.pdf', topic: '极限', stem: '极限题2', points: 8),
        _question(id: 'q3', number: '3', sourceFile: '2025.pdf', topic: '导数', stem: '导数题1', points: 12),
      ];
      final initial = countTopicPilesFromQuestions(qs);
      expect(initial.piles.first.topic, '极限');
      expect(initial.piles.first.isHighFrequency, isTrue);

      // Move q1 from 极限 -> 导数: 导数 becomes 2 questions across 2 papers (22 pts) and takes #1 spot.
      final moved = moveQuestionBetweenPiles(initial, questionId: 'q1', fromTopic: '极限', targetTopic: '导数');
      expect(moved.piles.first.topic, '导数');
      expect(moved.piles.first.questionCount, 2);
      expect(moved.piles.first.paperCount, 2);
      expect(moved.piles.first.totalPoints, 22.0);
      expect(moved.piles.first.isHighFrequency, isTrue);

      expect(moved.piles[1].topic, '极限');
      expect(moved.piles[1].questionCount, 1);
      expect(moved.piles[1].isHighFrequency, isFalse);

      // Move last remaining question q2 out of 极限 into brand-new pile 泰勒展开 -> 极限 disappears.
      final movedToNew = moveQuestionBetweenPiles(moved, questionId: 'q2', targetTopic: '泰勒展开');
      expect(movedToNew.piles.any((p) => p.topic == '极限'), isFalse);
      expect(movedToNew.piles.any((p) => p.topic == '泰勒展开' && p.questionCount == 1), isTrue);

      // Safe no-ops for invalid questionId, blank target, or same topic.
      expect(moveQuestionBetweenPiles(movedToNew, questionId: 'missing', targetTopic: '导数'), movedToNew);
      expect(moveQuestionBetweenPiles(movedToNew, questionId: 'q1', targetTopic: '   '), movedToNew);
      expect(moveQuestionBetweenPiles(movedToNew, questionId: 'q1', fromTopic: '导数', targetTopic: '导数'), movedToNew);
    });
  });

  group('evaluateGaugeWithPrereqSkip & reclassifyBlock', () {
    final blocks = [
      // Deliberately reversed order so topological sorting is verified.
      const EduGaugeBlock(
        id: 'taylor',
        topic: '泰勒展开',
        points: 15,
        paperCount: 2,
        firstStepPrompt: '第一步？',
        firstStepHint: '写出展开阶数',
        prerequisites: ['deriv'],
        questionIds: ['q3'],
      ),
      const EduGaugeBlock(
        id: 'deriv',
        topic: '导数定义',
        points: 10,
        paperCount: 2,
        firstStepPrompt: '第一步？',
        firstStepHint: '列差商极限',
        prerequisites: ['limit'],
        questionIds: ['q2'],
      ),
      const EduGaugeBlock(
        id: 'limit',
        topic: '函数极限',
        points: 12,
        paperCount: 3,
        firstStepPrompt: '第一步？',
        firstStepHint: '判定未定型',
        questionIds: ['q1'],
      ),
    ];

    test('presents prerequisites first and transitively auto-skips dependents when prerequisite is lost', () {
      final initial = evaluateGaugeWithPrereqSkip(blocks: blocks);
      expect(initial.orderedBlocks.map((b) => b.id).toList(), ['limit', 'deriv', 'taylor']);
      expect(initial.nextPendingBlock?.id, 'limit');

      final afterLost = evaluateGaugeWithPrereqSkip(
        blocks: blocks,
        answers: const {'limit': EduGaugeStatus.lost},
      );
      expect(afterLost.isComplete, isTrue);
      expect(afterLost.autoSkippedIds, {'deriv', 'taylor'});
      final deriv = afterLost.blocks.firstWhere((b) => b.id == 'deriv');
      final taylor = afterLost.blocks.firstWhere((b) => b.id == 'taylor');
      expect(deriv.status, EduGaugeStatus.lost);
      expect(deriv.skippedByPrerequisiteId, 'limit');
      expect(taylor.status, EduGaugeStatus.lost);
      expect(taylor.skippedByPrerequisiteId, 'deriv');
    });

    test('manual reclassifyBlock overrides auto-skip and survives re-evaluation; fixing prereq restores un-overridden dependents', () {
      final afterLost = evaluateGaugeWithPrereqSkip(
        blocks: blocks,
        answers: const {'limit': EduGaugeStatus.lost},
      );

      // Manually override deriv -> kept: deriv stays kept even though limit is still lost,
      // and taylor (whose direct prereq is deriv, now kept) un-skips back to pending!
      final afterOverrideDeriv = reclassifyBlock(
        afterLost.blocks,
        blockId: 'deriv',
        status: EduGaugeStatus.kept,
      );
      final deriv = afterOverrideDeriv.blocks.firstWhere((b) => b.id == 'deriv');
      final taylor = afterOverrideDeriv.blocks.firstWhere((b) => b.id == 'taylor');
      expect(deriv.status, EduGaugeStatus.kept);
      expect(deriv.skippedByPrerequisiteId, isNull);
      expect(deriv.manuallyOverridden, isTrue);
      expect(taylor.status, isNull);
      expect(taylor.skippedByPrerequisiteId, isNull);
      expect(afterOverrideDeriv.nextPendingBlock?.id, 'taylor');

      // Re-running evaluateGaugeWithPrereqSkip preserves the manual override on deriv.
      final reEval = evaluateGaugeWithPrereqSkip(
        blocks: afterOverrideDeriv.blocks,
        answers: const {'taylor': EduGaugeStatus.rusty},
      );
      expect(reEval.blocks.firstWhere((b) => b.id == 'deriv').status, EduGaugeStatus.kept);
      expect(reEval.blocks.firstWhere((b) => b.id == 'taylor').status, EduGaugeStatus.rusty);
    });

    test('does not skip dependents when prerequisite is kept, rusty, or out, and handles cycles safely', () {
      final keptEval = evaluateGaugeWithPrereqSkip(
        blocks: blocks,
        answers: const {'limit': EduGaugeStatus.out},
      );
      expect(keptEval.autoSkippedIds, isEmpty);
      expect(keptEval.nextPendingBlock?.id, 'deriv');

      final cyclic = [
        const EduGaugeBlock(
          id: 'a',
          topic: 'A',
          points: 10,
          paperCount: 1,
          firstStepPrompt: 'p',
          firstStepHint: 'h',
          prerequisites: ['b'],
        ),
        const EduGaugeBlock(
          id: 'b',
          topic: 'B',
          points: 10,
          paperCount: 1,
          firstStepPrompt: 'p',
          firstStepHint: 'h',
          prerequisites: ['a'],
        ),
      ];
      final cycEval = evaluateGaugeWithPrereqSkip(
        blocks: cyclic,
        answers: const {'a': EduGaugeStatus.lost},
      );
      expect(cycEval.blocks.firstWhere((b) => b.id == 'b').status, EduGaugeStatus.lost);
      expect(cycEval.blocks.firstWhere((b) => b.id == 'b').skippedByPrerequisiteId, 'a');
    });
  });

  group('planDeadlineCramRoute', () {
    test('enforces strict 80/20 budget split, dependency closure, zeroBaseMode costs, and out exclusion', () {
      final blocks = [
        const EduGaugeBlock(
          id: 'prereq',
          topic: '前置基础',
          points: 10,
          paperCount: 2,
          firstStepPrompt: 'p',
          firstStepHint: '前置提示',
          status: EduGaugeStatus.lost, // 12m standard, 18m zeroBase
          questionIds: ['q1'],
        ),
        const EduGaugeBlock(
          id: 'advanced',
          topic: '高分压轴',
          points: 40,
          paperCount: 3,
          firstStepPrompt: 'p',
          firstStepHint: '压轴第一步救命提示',
          prerequisites: ['prereq'],
          status: EduGaugeStatus.lost, // 12m standard, 18m zeroBase
          questionIds: ['q2'],
        ),
        const EduGaugeBlock(
          id: 'quick',
          topic: '小分题',
          points: 8,
          paperCount: 1,
          firstStepPrompt: 'p',
          firstStepHint: '小分提示',
          status: EduGaugeStatus.rusty, // 6m
          questionIds: ['q3'],
        ),
        const EduGaugeBlock(
          id: 'excluded',
          topic: '不考章节',
          points: 50,
          paperCount: 4,
          firstStepPrompt: 'p',
          firstStepHint: '不考',
          status: EduGaugeStatus.out,
          questionIds: ['q4'],
        ),
      ];

      // Budget = 30m -> reviewBudget = 24m (80%), selfTestReserve = 6m (20%).
      // Cluster {prereq, advanced} costs 12+12 = 24m, value = 50 -> ROI 2.083 > quick (0.65*8/6 = 0.867).
      final standard = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 30,
        now: DateTime.utc(2027, 1, 2),
      );
      expect(standard.reviewBudgetMinutes, 24);
      expect(standard.selfTestReserveMinutes, 6);
      expect(standard.usedReviewMinutes, 24);
      expect(standard.includedBlocks.map((b) => b.id).toList(), ['prereq', 'advanced']);
      expect(standard.deferredBlocks.map((b) => b.id).toList(), ['quick']);
      expect(standard.excludedOutBlocks.map((b) => b.id).toList(), ['excluded']);

      // In zeroBaseMode (lost = 18m), {prereq, advanced} costs 36m > 24m!
      // Dependency closure MUST prevent including `advanced` without `prereq`.
      final zeroBase = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 30,
        zeroBaseMode: true,
        now: DateTime.utc(2027, 1, 2),
      );
      expect(zeroBase.usedReviewMinutes, lessThanOrEqualTo(24));
      expect(zeroBase.includedBlocks.any((b) => b.id == 'advanced'), isFalse);
      expect(zeroBase.deferredBlocks.firstWhere((b) => b.id == 'advanced').firstStepHint, '压轴第一步救命提示');
      expect(zeroBase.includedBlocks.map((b) => b.id).toSet(), {'prereq', 'quick'}); // 18 + 6 = 24m exact!
    });

    test('forgettingRiskByTopic and repeatSlipTopics prioritize at-risk & chronic-slip topics', () {
      const baseA = EduGaugeBlock(
        id: 'topicA',
        topic: '稳定考点',
        points: 10,
        paperCount: 2,
        firstStepPrompt: 'p',
        firstStepHint: 'hA',
        status: EduGaugeStatus.rusty, // 6m
        questionIds: ['qa'],
      );
      const baseB = EduGaugeBlock(
        id: 'topicB',
        topic: '高遗忘考点',
        points: 10,
        paperCount: 2,
        firstStepPrompt: 'p',
        firstStepHint: 'hB',
        status: EduGaugeStatus.rusty, // 6m
        questionIds: ['qb'],
      );
      const baseC = EduGaugeBlock(
        id: 'topicC',
        topic: '反复踩坑考点',
        points: 10,
        paperCount: 2,
        firstStepPrompt: 'p',
        firstStepHint: 'hC',
        status: EduGaugeStatus.rusty, // 6m
        questionIds: ['qc'],
      );

      // Budget = 15m -> reviewBudget = 12m -> fits only 2 of the 3 identical 6m blocks.
      final route = planDeadlineCramRoute(
        blocks: const [baseA, baseB, baseC],
        totalBudgetMinutes: 15,
        forgettingRiskByTopic: const {'高遗忘考点': 0.9},
        repeatSlipTopics: const {'反复踩坑考点'},
        now: DateTime.utc(2027, 1, 2),
      );
      expect(route.includedBlocks.map((b) => b.id).toSet(), {'topicB', 'topicC'});
      expect(route.deferredBlocks.map((b) => b.id).toList(), ['topicA']);
    });

    test('schedules calendar-anchored multi-day milestones with every-3rd-block askBackTopicIds and never exceeds examDateIso', () {
      final blocks = [
        for (var i = 1; i <= 6; i++)
          EduGaugeBlock(
            id: 'b$i',
            topic: '考点$i',
            points: 10,
            paperCount: 2,
            firstStepPrompt: 'p$i',
            firstStepHint: 'h$i',
            status: EduGaugeStatus.rusty, // 6m each -> 36m total
            questionIds: ['q$i'],
          ),
      ];

      // Exam is 3 days ahead (2027-01-05 from 2027-01-02); 1-week tier must clamp to 3 days before exam!
      final plan = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 60, // 48m review, 12m self-test
        examDateIso: '2027-01-05',
        durationTierMinutes: 10080, // 1 week -> clamped to 3 days before examDateIso
        now: DateTime.utc(2027, 1, 2),
      );
      expect(plan.includedBlocks, hasLength(6));
      expect(plan.milestones, hasLength(3));
      expect(plan.milestones.map((m) => m.dateIso).toList(), ['2027-01-02', '2027-01-03', '2027-01-04']);
      expect(plan.milestones.fold<int>(0, (s, m) => s + m.reviewMinutes), plan.usedReviewMinutes);
      expect(plan.milestones.fold<int>(0, (s, m) => s + m.selfTestMinutes), plan.selfTestReserveMinutes);

      // Every 3rd block globally (#3 and #6) triggers askBackTopicIds.
      final allAskBack = [for (final m in plan.milestones) ...m.askBackTopicIds];
      expect(allAskBack, [plan.includedBlocks[2].id, plan.includedBlocks[5].id]);

      // Today or past exam date collapses cleanly to single day.
      final sameDay = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 60,
        examDateIso: '2027-01-02',
        now: DateTime.utc(2027, 1, 2),
      );
      expect(sameDay.milestones, hasLength(1));
      expect(sameDay.milestones.single.label, '今日冲刺');
      expect(sameDay.milestones.single.askBackTopicIds, hasLength(2));
    });

    test('mixed-case topics merge into one pile with unique IDs and zero dropped questions', () {
      final questions = [
        _question(id: 'q1', number: '1', sourceFile: '2024.pdf', topic: 'Linear Algebra', stem: '求特征值', points: 10),
        _question(id: 'q2', number: '2', sourceFile: '2025.pdf', topic: 'linear algebra', stem: '求矩阵秩', points: 10),
        _question(id: 'q3', number: '3', sourceFile: '2025.pdf', topic: 'PCA', stem: '主成分分析', points: 8),
        _question(id: 'q4', number: '4', sourceFile: '2024.pdf', topic: 'pca', stem: '协方差矩阵', points: 8),
        _question(id: 'q5', number: '5', sourceFile: '2025.pdf', topic: 'DP', stem: '状态转移方程', points: 12),
      ];

      final summary = countTopicPilesFromQuestions(questions);
      expect(summary.piles, hasLength(3));
      final linPile = summary.piles.firstWhere((p) => p.topic.toLowerCase() == 'linear algebra');
      final pcaPile = summary.piles.firstWhere((p) => p.topic.toLowerCase() == 'pca');
      expect(linPile.questionCount, 2);
      expect(linPile.isHighFrequency, isTrue);
      expect(pcaPile.questionCount, 2);
      expect(pcaPile.isHighFrequency, isTrue);

      // Moving DP into differently-cased "LINEAR ALGEBRA" merges into the existing pile cleanly.
      final moved = moveQuestionBetweenPiles(
        summary,
        questionId: 'q5',
        fromTopic: 'dp',
        targetTopic: 'LINEAR ALGEBRA',
      );
      expect(moved.piles, hasLength(2));
      final mergedLin = moved.piles.firstWhere((p) => p.topic.toLowerCase() == 'linear algebra');
      expect(mergedLin.questionCount, 3);
      expect(mergedLin.questionIds, containsAll(['q1', 'q2', 'q5']));

      final blocks = buildGaugeBlocksFromPiles(moved);
      expect(blocks.map((b) => b.id).toSet(), hasLength(blocks.length));
      final eval = evaluateGaugeWithPrereqSkip(blocks: blocks);
      final route = planDeadlineCramRoute(
        blocks: eval.blocks,
        totalBudgetMinutes: 120,
        now: DateTime.utc(2027, 1, 2),
      );
      expect(route.prioritizedQuestionIds, containsAll(['q1', 'q2', 'q3', 'q4', 'q5']));
    });

    test('single-session duration tiers stay single-day milestones even when exam is days away', () {
      final blocks = [
        for (var i = 1; i <= 6; i++)
          EduGaugeBlock(
            id: 'b$i',
            topic: '考点$i',
            points: 10,
            paperCount: 2,
            firstStepPrompt: 'p$i',
            firstStepHint: 'h$i',
            status: EduGaugeStatus.kept,
            questionIds: ['q$i'],
          ),
      ];

      for (final singleTier in [30, 120, 360]) {
        final plan = planDeadlineCramRoute(
          blocks: blocks,
          totalBudgetMinutes: singleTier,
          durationTierMinutes: singleTier,
          examDateIso: '2027-01-07',
          now: DateTime.utc(2027, 1, 2),
        );
        expect(plan.milestones, hasLength(1), reason: 'tier=$singleTier must not split across days');
        expect(plan.milestones.single.label, '今日冲刺');
        expect(plan.milestones.single.dateIso, '2027-01-02');
      }

      final oneDay = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 240,
        durationTierMinutes: 1440,
        examDateIso: '2027-01-07',
        now: DateTime.utc(2027, 1, 2),
      );
      expect(oneDay.milestones, hasLength(1));

      final twoDays = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 480,
        durationTierMinutes: 2880,
        examDateIso: '2027-01-07',
        now: DateTime.utc(2027, 1, 2),
      );
      expect(twoDays.milestones, hasLength(2));

      final oneWeek = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 1050,
        durationTierMinutes: 10080,
        examDateIso: '2027-01-07',
        now: DateTime.utc(2027, 1, 2),
      );
      expect(oneWeek.milestones, hasLength(5));
    });

    test('local early-morning wall clock preserves local calendar milestone date without UTC shift', () {
      final blocks = [
        for (var i = 1; i <= 4; i++)
          EduGaugeBlock(
            id: 'b$i',
            topic: '考点$i',
            points: 10,
            paperCount: 1,
            firstStepPrompt: 'p$i',
            firstStepHint: 'h$i',
            status: EduGaugeStatus.kept,
            questionIds: ['q$i'],
          ),
      ];

      final localEarlyMorning = DateTime(2027, 1, 2, 1, 30);
      final tomorrowExam = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 60,
        examDateIso: '2027-01-03',
        now: localEarlyMorning,
      );
      expect(tomorrowExam.milestones, hasLength(1));
      expect(tomorrowExam.milestones.single.dateIso, '2027-01-02');
      expect(tomorrowExam.milestones.single.label, '今日冲刺');

      final twoDaysAhead = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 60,
        examDateIso: '2027-01-04',
        now: localEarlyMorning,
      );
      expect(twoDaysAhead.milestones.map((m) => m.dateIso).toList(), ['2027-01-02', '2027-01-03']);
    });

    test('EduCramRoutePlan equality and JSON round-trip cover roiByBlockId', () {
      final base = EduCramRoutePlan(
        totalBudgetMinutes: 60,
        reviewBudgetMinutes: 48,
        selfTestReserveMinutes: 12,
        usedReviewMinutes: 12,
        zeroBaseMode: false,
        includedBlocks: const [],
        deferredBlocks: const [],
        milestones: const [],
        roiByBlockId: const {'b1': 2.5},
      );
      final altered = EduCramRoutePlan(
        totalBudgetMinutes: 60,
        reviewBudgetMinutes: 48,
        selfTestReserveMinutes: 12,
        usedReviewMinutes: 12,
        zeroBaseMode: false,
        includedBlocks: const [],
        deferredBlocks: const [],
        milestones: const [],
        roiByBlockId: const {'b1': 9.0},
      );
      expect(base, isNot(altered));
      expect(EduCramRoutePlan.tryFromJson(base.toJson()), base);
    });
  });

  group('EduExamPlanStore & EduExamPlanController persistence & race guards', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('edu_exam_plan_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    EduExamPlan samplePlan({
      String subjectId = 'subj-math',
      String subjectName = '高等数学',
      int revision = 1,
      Set<String> completed = const {},
    }) {
      final piles = countTopicPilesFromQuestions([
        _question(id: 'q1', number: '1', sourceFile: '2025.pdf', topic: '极限', stem: '求极限', points: 10),
        _question(id: 'q2', number: '2', sourceFile: '2025.pdf', topic: '导数', stem: '求导数', points: 12),
      ]);
      final blocks = buildGaugeBlocksFromPiles(piles);
      final route = planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: 60,
        examDateIso: '2027-01-06',
        now: DateTime.utc(2027, 1, 2),
      );
      return EduExamPlan(
        subjectId: subjectId,
        subjectName: subjectName,
        examDateIso: '2027-01-06',
        topicPiles: piles,
        blocks: blocks,
        route: route,
        completedBlockIds: completed,
        planRevision: revision,
        updatedAt: '2027-01-02T00:00:00.000Z',
      );
    }

    test('persists atomically, isolates host scopes, rejects stale revisions, and tolerates corrupt JSON', () async {
      final store = EduExamPlanStore(rootDir: () async => tempDir);
      final planA = samplePlan(subjectId: 'math', revision: 2, completed: {'block-1'});
      final planB = samplePlan(subjectId: 'math', subjectName: '物理', revision: 1);

      await store.savePlan('host-scope-alpha', planA);
      await store.savePlan('host-scope-beta', planB);

      // No lingering temp files after atomic rename.
      final files = tempDir.listSync().map((e) => e.path).toList();
      expect(files.where((p) => p.contains('.tmp.')), isEmpty);
      expect(files, hasLength(2));

      // Strict host-scope isolation.
      final loadedA = await store.loadAll('host-scope-alpha');
      final loadedB = await store.loadAll('host-scope-beta');
      expect(loadedA['math'], planA);
      expect(loadedB['math']?.subjectName, '物理');
      expect(store.currentEpoch('host-scope-alpha'), greaterThan(0));

      // Stale revision write MUST NOT clobber newer revision on disk.
      final stale = planA.copyWith(subjectName: '旧版本', planRevision: 1);
      final kept = await store.savePlan('host-scope-alpha', stale);
      expect(kept.planRevision, 2);
      expect((await store.loadAll('host-scope-alpha'))['math']?.subjectName, '高等数学');

      // Corrupt JSON degrades gracefully to empty map.
      final targetFile = await store.storageFileFor('host-scope-corrupt');
      await targetFile.writeAsString('{broken-json');
      expect(await store.loadAll('host-scope-corrupt'), isEmpty);
    });

    test('a stale modal never overwrites or bumps a newer disk plan, even during a queued update', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final store = _DelayedLoadExamPlanStore(rootDir: () async => tempDir, gateByScope: {})
        ..updateGate = gate
        ..updateStarted = started;
      final disk = EduExamPlanStore(rootDir: () async => tempDir);
      await disk.savePlan('A', samplePlan(revision: 4));
      final container = ProviderContainer(overrides: [
        eduExamPlanStoreProvider.overrideWithValue(store),
        eduHostScopeProvider.overrideWithValue('A'),
      ]);
      addTearDown(container.dispose);
      final ctrl = container.read(eduExamPlanProvider.notifier);
      await ctrl.ready;
      EduExamPlan current() => container.read(eduExamPlanProvider).planFor('subj-math')!;
      final seed = current();
      var active = true;
      final pending = ctrl.confirmPlan(samplePlan(), seed: seed, isCurrent: () => active);
      await started.future;
      active = false;
      gate.complete();
      expect(await pending, isNull);
      expect(current(), same(seed));
      expect((await disk.loadAll('A')).values.single, seed);

      final epoch = disk.currentEpoch('A');
      await disk.updatePlan(
        'A',
        seed.subjectId,
        (_) => samplePlan(subjectName: 'expired'),
        isCurrent: () => !tempDir.listSync().any((f) => f.path.contains('.tmp.')),
      );
      expect(disk.currentEpoch('A'), epoch);
      expect(tempDir.listSync(), hasLength(1));
      expect((await disk.loadAll('A')).values.single, seed);

      final newer = samplePlan(revision: 5, completed: {'done'});
      await disk.savePlan('A', newer);
      expect(await ctrl.confirmPlan(samplePlan(), seed: seed, isCurrent: () => true), isNull);
      expect((await disk.loadAll('A')).values.single, newer);
      expect(current(), newer);
      final saved = await ctrl.confirmPlan(current(), seed: current(), isCurrent: () => true);
      expect(saved!.planRevision, 6);
      expect((await disk.loadAll('A')).values.single, saved);
    });

    test('serializes concurrent updatePlan calls without losing mutations', () async {
      final store = EduExamPlanStore(rootDir: () async => tempDir);
      await store.savePlan('host-concurrent', samplePlan(subjectId: 'math', revision: 1));

      await Future.wait([
        for (var i = 0; i < 8; i++)
          store.updatePlan('host-concurrent', 'math', (current) {
            final base = current!;
            return base.copyWith(
              completedBlockIds: {...base.completedBlockIds, 'b$i'},
            );
          }),
      ]);

      final finalPlan = (await store.loadAll('host-concurrent'))['math']!;
      expect(finalPlan.completedBlockIds, {for (var i = 0; i < 8; i++) 'b$i'});
      expect(finalPlan.planRevision, 9);
    });

    test('controller guards against late hydration clobbering newer mutation and host-switch races', () async {
      final seedStore = EduExamPlanStore(rootDir: () async => tempDir);
      await seedStore.savePlan('scope-A', samplePlan(subjectId: 'math', subjectName: '旧磁盘标题', revision: 1));
      await seedStore.savePlan('scope-B', samplePlan(subjectId: 'phys', subjectName: '大学物理', revision: 1));

      final gateA = Completer<void>();
      final delayedStore = _DelayedLoadExamPlanStore(
        rootDir: () async => tempDir,
        gateByScope: {'scope-A': gateA},
      );

      final scopeNotifier = ValueNotifier<String>('scope-A');
      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(delayedStore),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2, 10)),
          eduHostScopeProvider.overrideWith((ref) {
            void listener() => ref.invalidateSelf();
            scopeNotifier.addListener(listener);
            ref.onDispose(() => scopeNotifier.removeListener(listener));
            return scopeNotifier.value;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        scopeNotifier.dispose();
      });

      // Trigger initial build -> starts blocked hydration for scope-A.
      final notifier = container.read(eduExamPlanProvider.notifier);
      await delayedStore.startedByScope['scope-A']!.future;

      // Mutate `math` locally BEFORE delayed disk load finishes.
      await notifier.savePlan(samplePlan(subjectId: 'math', subjectName: '最新本地修改', revision: 2));
      expect(container.read(eduExamPlanProvider).planFor('math')?.subjectName, '最新本地修改');

      // Now release delayed hydration from disk (which holds old revision 1!).
      gateA.complete();
      await notifier.ready;
      expect(container.read(eduExamPlanProvider).planFor('math')?.subjectName, '最新本地修改');

      // Now test host-switch race: queue delayed load for scope-A, switch immediately to scope-B.
      final gateA2 = Completer<void>();
      delayedStore.gateByScope['scope-A'] = gateA2;
      scopeNotifier.value = 'scope-B';
      await container.read(eduExamPlanProvider.notifier).ready;
      expect(container.read(eduExamPlanProvider).hostScope, 'scope-B');
      expect(container.read(eduExamPlanProvider).planFor('phys')?.subjectName, '大学物理');
      expect(container.read(eduExamPlanProvider).planFor('math'), isNull);

      // Switch back to scope-A (blocked) and immediately back to scope-B before scope-A resolves.
      scopeNotifier.value = 'scope-A';
      container.read(eduExamPlanProvider); // kicks off blocked load for scope-A
      await delayedStore.startedByScope['scope-A']!.future;
      scopeNotifier.value = 'scope-B';
      await container.read(eduExamPlanProvider.notifier).ready;

      // Release stale scope-A load -> must NOT pollute scope-B!
      gateA2.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(eduExamPlanProvider).hostScope, 'scope-B');
      expect(container.read(eduExamPlanProvider).planFor('math'), isNull);
      expect(container.read(eduExamPlanProvider).planFor('phys')?.subjectName, '大学物理');
    });

    test('controller lifecycle persists move, gauge, reclassify, route, and milestone toggle across container restarts', () async {
      final store = EduExamPlanStore(rootDir: () async => tempDir);
      ProviderContainer makeContainer() => ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2, 12)),
          eduHostScopeProvider.overrideWithValue('host-lifecycle'),
        ],
      );

      final c1 = makeContainer();
      final ctrl = c1.read(eduExamPlanProvider.notifier);
      await ctrl.ready;

      final qs = [
        _question(id: 'q1', number: '1', sourceFile: '2024.pdf', topic: '极限', stem: '求极限', points: 10),
        _question(id: 'q2', number: '2', sourceFile: '2025.pdf', topic: '导数', stem: '求导数', points: 15),
      ];
      final init = await ctrl.initializeFromQuestions(
        subjectId: 'math',
        subjectName: '高等数学',
        questions: qs,
        examDateIso: '2027-01-05',
        prerequisitesByTopic: const {'导数': ['极限']},
      );
      expect(init.blocks, hasLength(2));

      final limitBlockId = init.blocks.firstWhere((b) => b.topic == '极限').id;
      final derivBlockId = init.blocks.firstWhere((b) => b.topic == '导数').id;

      // Answer prereq `极限` as lost -> `导数` auto-skips as lost.
      final gauged = await ctrl.answerGaugeBlock(
        subjectId: 'math',
        blockId: limitBlockId,
        status: EduGaugeStatus.lost,
      );
      expect(gauged!.blocks.firstWhere((b) => b.id == derivBlockId).skippedByPrerequisiteId, limitBlockId);

      // Reclassify `导数` -> rusty.
      final reclassified = await ctrl.reclassifyGaugeBlock(
        subjectId: 'math',
        blockId: derivBlockId,
        status: EduGaugeStatus.rusty,
      );
      expect(reclassified!.blocks.firstWhere((b) => b.id == derivBlockId).status, EduGaugeStatus.rusty);

      // Recompute route & toggle completion.
      final routed = await ctrl.recomputeRoute(subjectId: 'math', totalBudgetMinutes: 60);
      expect(routed!.route, isNotNull);
      expect(routed.route!.includedBlocks, hasLength(2));

      final toggled = await ctrl.toggleBlockCompleted(subjectId: 'math', blockId: limitBlockId);
      expect(toggled!.completedBlockIds, contains(limitBlockId));
      c1.dispose();

      // Fresh container loads persisted state cleanly.
      final c2 = makeContainer();
      addTearDown(c2.dispose);
      await c2.read(eduExamPlanProvider.notifier).ready;
      final restored = c2.read(eduExamPlanProvider).planFor('math');
      expect(restored, isNotNull);
      expect(restored!.completedBlockIds, contains(limitBlockId));
      expect(restored.route?.includedBlocks, hasLength(2));
      expect(restored.planRevision, toggled.planRevision);

      // Move question preserves prerequisites on existing blocks.
      final moved = await c2.read(eduExamPlanProvider.notifier).moveQuestion(
        subjectId: 'math',
        questionId: 'q1',
        fromTopic: '极限',
        targetTopic: '导数',
      );
      expect(moved, isNotNull);
      expect(moved!.blocks.single.topic, '导数');
      expect(moved.blocks.single.prerequisites, contains(limitBlockId));
    });

    test('in-flight savePlan resolving after clearSubjectPlan never resurrects cleared plan', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final store = _DelayedLoadExamPlanStore(rootDir: () async => tempDir, gateByScope: {})
        ..updateGate = gate
        ..updateStarted = started;

      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2)),
          eduHostScopeProvider.overrideWithValue('scope-clear-race'),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(eduExamPlanProvider.notifier);
      await ctrl.ready;

      final pendingSave = ctrl.savePlan(samplePlan(subjectId: 'math', subjectName: '高等数学', revision: 1));
      await started.future;

      // Clear while savePlan's disk write is still in flight.
      final clearFuture = ctrl.clearSubjectPlan('math');
      expect(container.read(eduExamPlanProvider).planFor('math'), isNull);

      gate.complete();
      await Future.wait([pendingSave, clearFuture]);

      expect(container.read(eduExamPlanProvider).planFor('math'), isNull);
      expect(await store.loadAll('scope-clear-race'), isEmpty);
    });

    test('confirmPlan with seed == null never leaks into a newly switched host scope (including A -> B -> A)', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final store = _DelayedLoadExamPlanStore(rootDir: () async => tempDir, gateByScope: {})
        ..updateGate = gate
        ..updateStarted = started;
      final scopeNotifier = ValueNotifier<String>('scope-A');
      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2)),
          eduHostScopeProvider.overrideWith((ref) {
            void listener() => ref.invalidateSelf();
            scopeNotifier.addListener(listener);
            ref.onDispose(() => scopeNotifier.removeListener(listener));
            return scopeNotifier.value;
          }),
        ],
      );
      addTearDown(() {
        container.dispose();
        scopeNotifier.dispose();
      });

      final ctrl = container.read(eduExamPlanProvider.notifier);
      await ctrl.ready;

      final pending = ctrl.confirmPlan(
        samplePlan(subjectId: 'subj-math', subjectName: '主机A计划'),
        seed: null,
        isCurrent: () => true,
      );
      await started.future;

      // Switch A -> B while confirmPlan write is in flight.
      scopeNotifier.value = 'scope-B';
      await container.read(eduExamPlanProvider.notifier).ready;
      gate.complete();

      expect(await pending, isNull);
      expect(container.read(eduExamPlanProvider).hostScope, 'scope-B');
      expect(container.read(eduExamPlanProvider).planFor('subj-math'), isNull);
      expect(await store.loadAll('scope-A'), isEmpty);
      expect(await store.loadAll('scope-B'), isEmpty);

      // Repeat with A -> B -> A bounce before the write settles.
      final gate2 = Completer<void>();
      final started2 = Completer<void>();
      store
        ..updateGate = gate2
        ..updateStarted = started2;
      scopeNotifier.value = 'scope-A';
      await container.read(eduExamPlanProvider.notifier).ready;

      final pendingBounce = container.read(eduExamPlanProvider.notifier).confirmPlan(
        samplePlan(subjectId: 'subj-math', subjectName: '过期回弹计划'),
        seed: null,
        isCurrent: () => true,
      );
      await started2.future;
      scopeNotifier.value = 'scope-B';
      await container.read(eduExamPlanProvider.notifier).ready;
      scopeNotifier.value = 'scope-A';
      await container.read(eduExamPlanProvider.notifier).ready;
      gate2.complete();

      expect(await pendingBounce, isNull);
      expect(container.read(eduExamPlanProvider).planFor('subj-math'), isNull);
      expect(await store.loadAll('scope-A'), isEmpty);
    });

    test('answerGaugeBlock and initializeFromQuestions recompute an existing route instead of leaving it stale', () async {
      final store = EduExamPlanStore(rootDir: () async => tempDir);
      final container = ProviderContainer(
        overrides: [
          eduExamPlanStoreProvider.overrideWithValue(store),
          eduExamPlanClockProvider.overrideWithValue(() => DateTime.utc(2027, 1, 2)),
          eduHostScopeProvider.overrideWithValue('scope-route-sync'),
        ],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(eduExamPlanProvider.notifier);
      await ctrl.ready;

      final qs = [
        _question(id: 'q1', number: '1', sourceFile: '2024.pdf', topic: '极限', stem: '求极限', points: 10),
        _question(id: 'q2', number: '2', sourceFile: '2025.pdf', topic: '导数', stem: '求导数', points: 12),
      ];
      final init = await ctrl.initializeFromQuestions(subjectId: 'math', subjectName: '高数', questions: qs);
      final routed = await ctrl.recomputeRoute(subjectId: 'math', totalBudgetMinutes: 60);
      expect(routed!.route!.includedBlocks, hasLength(2));

      final limitId = init.blocks.firstWhere((b) => b.topic == '极限').id;
      final afterOut = await ctrl.answerGaugeBlock(subjectId: 'math', blockId: limitId, status: EduGaugeStatus.out);
      expect(afterOut!.route!.includedBlocks.map((b) => b.topic).toList(), ['导数']);
      expect(afterOut.route!.excludedOutBlocks.map((b) => b.topic).toList(), ['极限']);

      // Re-initializing with only a new topic removes stale topics from the persisted route too.
      final refreshed = await ctrl.initializeFromQuestions(
        subjectId: 'math',
        subjectName: '高数',
        questions: [_question(id: 'q3', number: '3', sourceFile: '2026.pdf', topic: '积分', stem: '求积分', points: 15)],
      );
      expect(refreshed.route!.includedBlocks.map((b) => b.topic).toList(), ['积分']);
    });
  });
}
