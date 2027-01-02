import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_feynman_session.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _rigorousMvt =
    '因为函数在闭区间 [a, b] 上连续且在开区间 (a, b) 内可导，本质上几何意义意味着端点割线斜率等于内部某点切线斜率，'
    '所以拉格朗日中值定理成立；如果出现间断或尖点不可导则结论失效。';
const _rateExplanation = '因为割线对应一段时间内的平均变化率，所以让两点距离趋近于零，就能得到这一点的瞬时变化率，也就是曲线在这里的切线斜率。';

EduFeynmanSession _derivativeSession() => EduFeynmanSession.standalone(
  title: '导数',
  referenceExplanation: '导数描述瞬时变化率。',
  keyConcepts: const ['导数'],
  boundaryTraps: const [],
);

const _planetExplanation = '因为木星在形成时吸积了大量的氢和氦，所以它比其他行星更庞大，因此它是太阳系中体积最大的行星。';

EduFeynmanSession _planetSession() => EduFeynmanSession.standalone(
  title: '太阳系最大的行星是哪颗？',
  referenceExplanation: '木星是太阳系中体积最大的行星。',
  keyConcepts: const ['木星'],
  boundaryTraps: const [],
);

EduBoardDoc _sampleCalculusBoard() {
  const step1 = EduBoardStep(
    id: 's1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.derivation,
    title: '拉格朗日中值定理的几何直觉',
    body: '设函数在闭区间 [a, b] 上连续，在开区间 (a, b) 内可导。连接两端点的割线斜率等于区间内某一点 ξ 的切线斜率。',
    formula: r"f(b) - f(a) = f'(\xi)(b - a)",
    why: '先用辅助函数把割线拉平，再用闭区间连续保证最值、开区间可导保证费马引理成立。',
  );
  const step2 = EduBoardStep(
    id: 's2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.concept,
    title: '自然对数求导与定义域边界',
    body: '对数函数 ln(x) 仅在 x > 0 时有定义，导数反映相对变化率，分母 x != 0 决定其在原点处发散。',
    formula: r'\frac{d}{dx}\ln(x) = \frac{1}{x}',
    why: '把增量写成相对比例 h/x，利用极限 (1 + t)^(1/t) -> e 得到导数 1/x。',
  );
  return const EduBoardDoc(
    id: 'board_calc_mvt',
    title: '微积分核心定理精讲',
    subject: '高等数学',
    columns: [
      EduBoardColumn(id: 'c1', title: '中值与对数', steps: [step1, step2]),
    ],
    steps: [step1, step2],
  );
}

Widget _wrapStudioApp(Widget home, {bool dark = false}) {
  final theme = applyEduStudioTheme(dark ? buildDarkTheme() : buildLightTheme());
  return MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: theme,
    home: home,
  );
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduFeynmanSession extraction & offline rubric', () {
    test('extracts checkpoints, key concepts, boundary traps, and hidden reference from EduBoardDoc', () {
      final doc = _sampleCalculusBoard();
      final session = EduFeynmanSession.fromBoardDoc(doc);

      expect(session.checkpoints, hasLength(2));
      expect(session.title, '微积分核心定理精讲');
      expect(session.subject, '高等数学');

      final cp1 = session.checkpoints[0];
      expect(cp1.stepId, 's1');
      expect(cp1.title, '拉格朗日中值定理的几何直觉');
      expect(cp1.boundaryTraps, containsAll(<String>['连续', '可导']));
      expect(cp1.keyConcepts, isNotEmpty);
      expect(cp1.hiddenReference, contains('辅助函数'));
      expect(cp1.hiddenReference, contains(r"f'(\xi)"));

      final cp2 = session.checkpoints[1];
      expect(cp2.stepId, 's2');
      expect(cp2.boundaryTraps, containsAll(<String>['x > 0', 'x ≠ 0']));
      expect(cp2.boundaryTraps, isNot(anyElement(contains(r'$1'))));
      expect(cp2.boundaryTraps, isNot(anyElement(contains('dx'))));
      expect(cp2.hiddenReference, contains(r'\ln(x)'));
    });

    test('supports standalone concepts and extracts linear-algebra / probability traps', () {
      final session = EduFeynmanSession.standalone(
        title: 'Cholesky 分解与随机变量方差可加性',
        subject: '线代与概率',
        referenceExplanation: '对称正定矩阵才能做 Cholesky 分解；两个随机变量相互独立时，方差才能直接相加。',
      );
      expect(session.checkpoints, hasLength(1));
      expect(session.checkpoints.single.boundaryTraps, containsAll(<String>['正定', '独立']));

      final partial = session.submitExplanation('concept_1', '因为对称矩阵满足正定性，本质上所有特征值大于0所以可以开方分解，从而把二次型化成平方和。');
      expect(partial.stateFor('concept_1').latestScore!.flags, contains(EduFeynmanDiagnosticFlag.missingBoundary));
      expect(partial.stateFor('concept_1').latestScore!.missedBoundaries, contains('独立'));
      expect(partial.stateFor('concept_1').passedIndependently, isFalse);

      final complete = session.submitExplanation(
        'concept_1',
        '前提条件是矩阵必须对称正定（特征值全正）才能开方分解，同时随机变量必须相互独立互不影响，'
            '因为独立保证了协方差交叉项为零，本质上方差叠加不会混入相关性干扰，否则如果矩阵不正定或变量不独立结论就会失效。',
      );
      expect(complete.stateFor('concept_1').passedIndependently, isTrue);
      expect(complete.stateFor('concept_1').latestScore!.weightedScore, greaterThanOrEqualTo(85));
    });

    test('detects Chinese & English hand-waving phrases and heavily penalizes noHandWaving', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());

      final zhResult = session.submitExplanation('s1', '显然套公式可得 f(b) - f(a) = f\'(ξ)(b - a)，同理可得结论。');
      final zhScore = zhResult.stateFor('s1').latestScore!;
      expect(zhScore.flags, contains(EduFeynmanDiagnosticFlag.handWaving));
      expect(zhScore.detectedHandWaves, containsAll(<String>['显然', '套公式', '同理可得']));
      expect(zhScore.noHandWaving, lessThanOrEqualTo(35));
      expect(zhScore.passedIndependently, isFalse);
      expect(zhScore.feedbackBullets.join('\n'), contains('显然'));

      final enResult = session.submitExplanation('s1', 'Obviously just plug in the formula and it trivially follows.');
      final enScore = enResult.stateFor('s1').latestScore!;
      expect(enScore.flags, contains(EduFeynmanDiagnosticFlag.handWaving));
      expect(enScore.passedIndependently, isFalse);
    });

    test('does not falsely flag negated meta-mentions of hand-waving', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());
      final next = session.submitExplanation(
        's1',
        '这里不能说显然成立，因为必须先确认函数在闭区间连续且在开区间可导。本质上几何意义是端点割线斜率等于内部某点切线斜率，否则出现尖点或断点就会失效。',
      );
      final score = next.stateFor('s1').latestScore!;
      expect(score.flags, isNot(contains(EduFeynmanDiagnosticFlag.handWaving)));
      expect(score.passedIndependently, isTrue);
    });

    test('flags missing boundary traps and strictly blocks independent pass even with fluent prose', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());

      // Fluent causal intuition on step 1, but omits both 连续 and 可导!
      final omittedMvt = session.submitExplanation(
        's1',
        '因为拉格朗日中值定理的几何意义就是把两个端点连成割线，本质上意味着曲线在中间一定有一个位置倾斜程度和割线完全一样，所以切线斜率等于平均变化率，从而公式成立。',
      );
      final s1Score = omittedMvt.stateFor('s1').latestScore!;
      expect(s1Score.flags, contains(EduFeynmanDiagnosticFlag.missingBoundary));
      expect(s1Score.missedBoundaries, containsAll(<String>['连续', '可导']));
      expect(s1Score.intuitionClarity, greaterThanOrEqualTo(70));
      expect(s1Score.boundaryRigor, lessThan(40));
      expect(s1Score.passedIndependently, isFalse);

      // Fluent intuition on ln(x) step, but omits x > 0 and x != 0.
      final omittedLog = session.submitExplanation('s2', '因为对数的导数衡量的是自变量按比例增长时的相对变化率，本质上增量比值会趋近于常数倒数，所以结果是导数变化率逐渐变慢。');
      final s2Score = omittedLog.stateFor('s2').latestScore!;
      expect(s2Score.flags, contains(EduFeynmanDiagnosticFlag.missingBoundary));
      expect(s2Score.missedBoundaries, isNotEmpty);
      expect(s2Score.passedIndependently, isFalse);
    });

    test('specific boundary hints disqualify same-step retries even after restore, without counting a peek', () {
      final base = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());
      expect(base.submitExplanation('s1', _rigorousMvt).currentState.passedIndependently, isTrue);

      final hinted = base.submitExplanation('s1', '显然套公式可得');
      expect(hinted.currentState.latestScore!.feedbackBullets.join(), contains('连续、可导'));
      final retry = hinted.submitExplanation('s1', _rigorousMvt);
      expect(retry.currentState.latestScore!.missedBoundaries, isEmpty);
      expect(retry.currentState.latestScore!.passedIndependently, isFalse);
      expect(retry.currentState.latestScore!.flags, contains(EduFeynmanDiagnosticFlag.boundaryHint));
      final restored = EduFeynmanSession.tryDecodeJson(retry.encodeJson())!.submitExplanation('s1', _rigorousMvt);
      expect(restored.currentState.passedIndependently, isFalse);
      expect(restored.overallReport.independentPassCount, 0);
      expect(restored.overallReport.peekedCount, 0);
    });

    test('named concept feedback makes later attempts assisted across restore without counting a peek', () {
      final base = _planetSession();
      expect(base.submitExplanation('concept_1', _planetExplanation).currentState.passedIndependently, isTrue);
      final hinted = base.submitExplanation('concept_1', '我不知道');
      expect(hinted.currentState.latestScore!.feedbackBullets.join(), contains('木星'));
      final retry = EduFeynmanSession.tryDecodeJson(hinted.encodeJson())!
          .submitExplanation('concept_1', _planetExplanation)
          .submitExplanation('concept_1', _planetExplanation);
      final state = retry.currentState;
      expect(state.latestScore!.matchedConcepts, ['木星']);
      expect(state.latestScore!.passedIndependently, isFalse);
      expect(state.passedIndependently, isFalse);
      expect(state.latestScore!.buildAiStudentChallengePrompt(), contains('尚未独立过关'));
      final report = EduFeynmanSession.tryDecodeJson(retry.encodeJson())!.overallReport;
      expect(report.peekedCount, 0);
      expect(report.independentPassCount, 0);
      expect(report.masteryTier, EduFeynmanMasteryTier.assistedOnly);
      expect(report.buildAiStudentChallengePrompt(), isNot(contains('独立通过')));
    });

    test('legacy retries saved as independent after a concept hint are corrected on restore', () {
      final base = _planetSession();
      final hint = base.submitExplanation('concept_1', '我不知道').currentState.latestScore!;
      final clean = base.submitExplanation('concept_1', _planetExplanation);
      final saved = clean.toJson();
      final state = (saved['states']! as List).single as Map<String, Object?>;
      state['history'] = [hint.toJson(), state['latestScore']];
      final restored = EduFeynmanSession.fromJson(saved);
      expect(restored.currentState.latestScore!.passedIndependently, isFalse);
      expect(restored.currentState.history.last, restored.currentState.latestScore);
      expect(restored.overallReport.independentPassCount, 0);
      expect(restored.overallReport.masteryTier, EduFeynmanMasteryTier.assistedOnly);
      expect(restored.overallReport.buildAiStudentChallengePrompt(), isNot(contains('独立通过')));
    });

    test('an undisclosed missing concept does not count as assistance or leak through a challenge prompt', () {
      final base = EduFeynmanSession.standalone(
        title: '速率',
        referenceExplanation: _rateExplanation,
        keyConcepts: const ['导数', '微分'],
        boundaryTraps: const [],
      );
      final partial = base.submitExplanation('concept_1', '直接套公式。$_rateExplanation');
      final score = partial.currentState.latestScore!;
      expect(score.passedIndependently, isFalse);
      expect(score.missedConcepts, ['微分']);
      expect(score.intuitionClarity, greaterThanOrEqualTo(80));
      expect(score.feedbackBullets.join(), isNot(contains('微分')));
      expect(score.buildAiStudentChallengePrompt(), isNot(contains('微分')));
      expect(partial.submitExplanation('concept_1', _rateExplanation).currentState.passedIndependently, isTrue);
    });

    test('generic writing advice alone preserves independent eligibility', () {
      final base = EduFeynmanSession.standalone(
        title: '中值定理',
        referenceExplanation: _rigorousMvt,
        keyConcepts: const ['中值定理'],
        boundaryTraps: const ['连续', '可导'],
      );
      final blank = base.submitExplanation('concept_1', '  ');
      expect(blank.currentState.latestScore!.buildAiStudentChallengePrompt(), isNot(contains('连续')));
      expect(blank.overallReport.buildAiStudentChallengePrompt(), isNot(contains('可导')));
      final brief = blank.submitExplanation('concept_1', '中值定理，连续且可导');
      expect(brief.currentState.latestScore!.flags, [EduFeynmanDiagnosticFlag.tooBrief]);
      expect(brief.submitExplanation('concept_1', _rigorousMvt).currentState.passedIndependently, isTrue);
    });

    test('fluent off-topic prose cannot pass a concept checkpoint, but a valid alias can', () {
      final base = _derivativeSession();
      final unrelated = base.submitExplanation(
        'concept_1',
        '因为今天天气晴朗，所以我把被子拿到阳台去晒，因此晚饭前就能收回来。如果明天下雨，就把晾衣架放到屋里，前提是窗户关好。',
      );
      expect(unrelated.currentState.latestScore!.matchedConcepts, isEmpty);
      expect(unrelated.currentState.latestScore!.flags, contains(EduFeynmanDiagnosticFlag.missingConcept));
      expect(unrelated.currentState.latestScore!.passedIndependently, isFalse);
      expect(unrelated.overallReport.allPassedIndependently, isFalse);

      final alias = base.submitExplanation('concept_1', _rateExplanation);
      expect(alias.currentState.latestScore!.matchedConcepts, ['导数']);
      expect(alias.currentState.passedIndependently, isTrue);
      const open = EduFeynmanCheckpoint(stepId: 'open', title: '自由讲解', promptQuestion: '请用自己的话讲解。');
      expect(evaluateFeynmanExplanation(checkpoint: open, explanation: _rateExplanation).passedIndependently, isTrue);
    });

    test('short concepts, roots and aliases cannot straddle adjacent words', () {
      const unrelated = '因为要帮孩子辅导数学作业，所以我决定提前下班回家。如果今晚还有时间，就去超市买菜，否则直接在楼下吃晚饭。';
      for (final (concept, phrase) in [
        ('导数', '辅导数学'),
        ('导数', '指导数据整理'),
        ('导数', '辅导数值分析'),
        ('切线斜率', '引导数字阅读'),
        ('导数定义', '辅导数学'),
        ('对数', '核对数量'),
        ('积分', '堆积分类材料'),
        ('log', 'catalogue'),
      ]) {
        final score = evaluateFeynmanExplanation(
          checkpoint: EduFeynmanCheckpoint(
            stepId: 'test',
            title: concept,
            promptQuestion: '请解释',
            keyConcepts: [concept],
          ),
          explanation: unrelated.replaceFirst('辅导数学', phrase),
        );
        expect(score.matchedConcepts, isEmpty, reason: phrase);
        expect(score.flags, contains(EduFeynmanDiagnosticFlag.missingConcept), reason: phrase);
        expect(score.passedIndependently, isFalse, reason: phrase);
      }
      for (final phrase in ['因为导数表示某点的局部变化速度', '辅导数学时，函数的导数表示局部变化速度', '因为二阶导数描述曲线弯曲程度']) {
        final attempt = _derivativeSession().submitExplanation(
          'concept_1',
          '$phrase，所以可以用它分析函数在很短时间内的变化趋势，如果时间间隔足够短，就可以用这个量作近似估计。',
        );
        expect(attempt.currentState.passedIndependently, isTrue, reason: phrase);
      }
    });

    test('a connector before a partial Han word cannot establish independent mastery', () {
      const checkpoint = EduFeynmanCheckpoint(
        stepId: 'log',
        title: '对数',
        promptQuestion: '请解释',
        keyConcepts: ['对数'],
      );
      for (final phrase in ['因为对数学不感兴趣', '对数学不感兴趣', '因为对数字不敏感', '因为对数据没有疑问']) {
        final score = evaluateFeynmanExplanation(
          checkpoint: checkpoint,
          explanation: '$phrase，所以我决定提前下班回家。如果今晚还有时间，就去超市买菜，否则直接在楼下吃晚饭。',
        );
        expect(score.matchedConcepts, isEmpty, reason: phrase);
        expect(score.passedIndependently, isFalse, reason: phrase);
      }
      final score = evaluateFeynmanExplanation(
        checkpoint: checkpoint,
        explanation: '我以前对数学不感兴趣，因为对数表示底数要取的指数，所以可以用乘方检验结果是否正确。',
      );
      expect(score.matchedConcepts, ['对数']);
    });

    test('distinctive compound roots and symbolic terms remain recognizable', () {
      const checkpoint = EduFeynmanCheckpoint(
        stepId: 'terms',
        title: '术语',
        promptQuestion: '请解释',
        keyConcepts: ['拉格朗日中值定理', 'C++'],
      );
      final score = evaluateFeynmanExplanation(checkpoint: checkpoint, explanation: '我们用 C++ 模拟中值定理。');
      expect(score.matchedConcepts, checkpoint.keyConcepts);
      expect(evaluateFeynmanExplanation(checkpoint: checkpoint, explanation: '这是一个定理。').matchedConcepts, isEmpty);
    });

    test('negating a necessary condition does not satisfy it, but positive synonyms still count', () {
      final base = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());
      for (final claim in ['不连续且不可导', '无需连续也不要求可微', '不必在闭区间连续，也不需要在开区间可导', 'not continuous and not differentiable']) {
        final attempt = base.submitExplanation('s1', '因为函数在区间内$claim，所以拉格朗日中值定理保证端点割线斜率等于内部某点切线斜率，因此结论成立。');
        expect(attempt.currentState.latestScore!.missedBoundaries, containsAll(['连续', '可导']), reason: claim);
        expect(attempt.currentState.passedIndependently, isFalse);
      }
      final valid = base.submitExplanation('s1', '因为函数在闭区间不断开，在开区间可微，所以拉格朗日中值定理保证端点割线斜率等于内部某点切线斜率，因此结论成立。');
      expect(valid.currentState.passedIndependently, isTrue);
    });

    test('domain paraphrases and comparisons must refer to the required variable', () {
      final base = EduFeynmanSession.standalone(
        title: '对数',
        referenceExplanation: '对数的真数为正，分母非零，根号内非负。',
        keyConcepts: const ['对数'],
        boundaryTraps: const ['x > 0', 'y ≠ 0', 'z ≥ 0'],
      );
      EduFeynmanRubricScore score(String claim) => base
          .submitExplanation('concept_1', '因为对数的真数是 x，分母是 y，根号内是 z，所以前提是$claim，否则表达式在实数范围内可能没有定义。')
          .currentState
          .latestScore!;
      for (final claim in ['y 大于零，z 不能为零，x 非负', 'ax > 0，by != 0，cz >= 0', '不要求 x > 0，没必要 y 非零，无需 z 非负']) {
        final mixed = score(claim);
        expect(mixed.missedBoundaries, base.currentCheckpoint.boundaryTraps, reason: claim);
        expect(mixed.passedIndependently, isFalse);
      }
      for (final claim in [
        'x 必须为正，y 不能为零，z 非负',
        '0 < x，0 != y，0 <= z',
        'x is positive, y is nonzero, z is non-negative',
      ]) {
        expect(score(claim).passedIndependently, isTrue, reason: claim);
      }
    });

    test('detects formula-only copying and too-brief explanations', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());

      final formulaOnly = session.submitExplanation('s1', "f(b) - f(a) = f'(ξ)(b - a)");
      final fScore = formulaOnly.stateFor('s1').latestScore!;
      expect(fScore.flags, contains(EduFeynmanDiagnosticFlag.copiedFormulaOnly));
      expect(fScore.flags, contains(EduFeynmanDiagnosticFlag.tooBrief));
      expect(fScore.intuitionClarity, lessThanOrEqualTo(30));
      expect(fScore.passedIndependently, isFalse);

      final briefOnly = session.submitExplanation('s2', '就是对数求导');
      final bScore = briefOnly.stateFor('s2').latestScore!;
      expect(bScore.flags, contains(EduFeynmanDiagnosticFlag.tooBrief));
      expect(bScore.passedIndependently, isFalse);
    });

    test('enforces anti-self-deception peek invariant both before and after submission', () {
      final base = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard());
      const rigorousMvt =
          '因为函数在闭区间 [a, b] 上连续保证能取到最值且不断开，在开区间 (a, b) 内可导保证曲线光滑无尖点，'
          '本质上拉格朗日中值定理的几何意义是端点割线斜率等于内部某点切线斜率，所以至少存在 ξ 满足公式；'
          '如果前提不连续或有尖点不可导，结论就会失效。';

      // Case 1: Peek BEFORE submitting a rigorous explanation.
      final peekedFirst = base.peekReference('s1').submitExplanation('s1', rigorousMvt);
      final scoreAfterPeek = peekedFirst.stateFor('s1').latestScore!;
      expect(peekedFirst.stateFor('s1').peeked, isTrue);
      expect(scoreAfterPeek.flags, contains(EduFeynmanDiagnosticFlag.peekedReference));
      expect(scoreAfterPeek.weightedScore, lessThan(75));
      expect(scoreAfterPeek.passedIndependently, isFalse);
      expect(peekedFirst.stateFor('s1').passedIndependently, isFalse);

      // Case 2: Pass independently first, THEN peek -> independent pass is revoked!
      final passedFirst = base.submitExplanation('s1', rigorousMvt);
      expect(passedFirst.stateFor('s1').passedIndependently, isTrue);
      expect(passedFirst.stateFor('s1').latestScore!.weightedScore, greaterThanOrEqualTo(85));

      final peekedLater = passedFirst.peekReference('s1');
      expect(peekedLater.stateFor('s1').peeked, isTrue);
      expect(peekedLater.stateFor('s1').passedIndependently, isFalse);
      expect(peekedLater.stateFor('s1').latestScore!.flags, contains(EduFeynmanDiagnosticFlag.peekedReference));
      expect(peekedLater.stateFor('s1').latestScore!.weightedScore, lessThan(75));
      expect(peekedLater.stateFor('s1').latestScore!.feedbackBullets, isNot(anyElement(startsWith('讲得很扎实'))));
      expect(peekedLater.stateFor('s1').latestScore!.feedbackBullets, anyElement(contains('看过原板书')));

      // Case 3: Restored legacy session whose persisted independent-pass bullet
      // still starts with '逻辑闭环扎实' must also drop that praise bullet on peek.
      final legacyJson = passedFirst.toJson();
      final legacyStates = legacyJson['states']! as List<Object?>;
      final legacyS1 = legacyStates.first! as Map<String, Object?>;
      final legacyLatest = Map<String, Object?>.from(legacyS1['latestScore']! as Map<Object?, Object?>);
      legacyLatest['feedbackBullets'] = <String>[
        '逻辑闭环扎实！核心直觉、边界前提与零套话推演全部达标，本步记为独立讲透。',
      ];
      legacyS1['latestScore'] = legacyLatest;
      legacyS1['history'] = <Object?>[legacyLatest];
      final restoredLegacy = EduFeynmanSession.fromJson(legacyJson);
      final peekedLegacy = restoredLegacy.peekReference('s1');
      final legacyBullets = peekedLegacy.stateFor('s1').latestScore!.feedbackBullets;
      expect(legacyBullets, anyElement(contains('看过原板书')));
      expect(legacyBullets, isNot(anyElement(startsWith('逻辑闭环扎实'))));
      expect(legacyBullets, isNot(anyElement(startsWith('讲得很扎实'))));
    });

    test('passes high-quality causal explanations with boundary rigor cleanly (>= 80) and builds AI prompts', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard())
          .submitExplanation(
            's1',
            '因为函数在闭区间 [a, b] 上连续保证不断开，且在开区间 (a, b) 内可导保证处处光滑没有尖点，'
                '本质上几何意义意味着连接两端点的割线斜率一定等于中间某点的切线斜率，因此通过构造辅助函数可以推出拉格朗日中值定理成立；'
                '否则如果端点断开或者存在尖点不可导，就会出现反例。',
          )
          .submitExplanation(
            's2',
            '前提条件是对数函数 ln(x) 必须满足定义域 x > 0 且分母 x != 0。'
                '因为求导衡量的是自变量按相对比例变化时的增量，本质上把增量写成 h/x 并取极限后得到变化率 1/x，'
                '所以当 x 越大时曲线越平缓；如果 x <= 0 则函数本身无定义，在 0 附近边界会发散。',
          );

      final s1 = session.stateFor('s1').latestScore!;
      final s2 = session.stateFor('s2').latestScore!;
      expect(s1.weightedScore, greaterThanOrEqualTo(85));
      expect(s1.passedIndependently, isTrue);
      expect(s1.flags, isEmpty);
      expect(s2.weightedScore, greaterThanOrEqualTo(85));
      expect(s2.passedIndependently, isTrue);
      expect(s2.flags, isEmpty);

      final report = session.overallReport;
      expect(report.masteryTier, EduFeynmanMasteryTier.independentMaster);
      expect(report.allPassedIndependently, isTrue);
      expect(report.independentPassCount, 2);
      expect(report.overallWeightedScore, greaterThanOrEqualTo(85));

      final stepPrompt = s1.buildAiStudentChallengePrompt(boardTitle: session.title);
      expect(stepPrompt, contains('费曼 AI 学生'));
      expect(stepPrompt, contains('拉格朗日中值定理的几何直觉'));

      final reportPrompt = report.buildAiStudentChallengePrompt();
      expect(reportPrompt, contains('微积分核心定理精讲'));
      expect(reportPrompt, contains('独立讲透 2/2 关'));
    });

    test('AI student challenge prompt probes exact hand-wave and missing-boundary gaps', () {
      final session = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard()).submitExplanation('s1', '显然直接套公式就行。');
      final prompt = session.stateFor('s1').latestScore!.buildAiStudentChallengePrompt();
      expect(prompt, contains('显然'));
      expect(prompt, contains('直接套公式'));
      expect(prompt, contains('连续'));
      expect(prompt, contains('可导'));
      expect(prompt, contains('反例'));
    });

    test('serializes and restores full session state via JSON round-trip', () {
      final original = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard())
          .submitExplanation('s1', '显然套公式可得')
          .peekReference('s2')
          .submitExplanation('s2', '因为定义域 x > 0 且 x != 0，本质上导数是相对变化率 1/x。')
          .selectCheckpoint(1);

      final encoded = original.encodeJson();
      final decoded = EduFeynmanSession.tryDecodeJson(encoded);

      expect(decoded, isNotNull);
      expect(decoded, equals(original));
      expect(decoded!.currentIndex, 1);
      expect(decoded.stateFor('s1').latestScore!.flags, contains(EduFeynmanDiagnosticFlag.handWaving));
      expect(decoded.stateFor('s2').peeked, isTrue);
      expect(decoded.stateFor('s2').passedIndependently, isFalse);

      final reportJson = decoded.overallReport.toJson();
      final restoredReport = EduFeynmanReport.fromJson(reportJson);
      expect(restoredReport.overallWeightedScore, decoded.overallReport.overallWeightedScore);
      expect(restoredReport.peekedCount, 1);
    });
  });

  group('EduFeynmanSheet widget flow & responsive layout', () {
    testWidgets('multi-step flow: specific hints affect only the assisted checkpoint', (tester) async {
      await _setViewport(tester, const Size(430, 860));
      String? sentPrompt;
      EduFeynmanReport? completedReport;

      await tester.pumpWidget(
        _wrapStudioApp(
          Scaffold(
            body: EduFeynmanSheet(
              boardDoc: _sampleCalculusBoard(),
              onSendToAiStudent: (p) => sentPrompt = p,
              onCompleted: (r) => completedReport = r,
            ),
          ),
        ),
      );

      // Editorial header & masked teacher board by default.
      expect(find.text('费曼讲题'), findsOneWidget);
      expect(find.text('第 1 / 2 关'), findsOneWidget);
      expect(find.textContaining('辅助函数'), findsNothing);
      expect(find.text('查看原板书（不算独立）'), findsOneWidget);

      // Step 1 weak hand-wave attempt.
      await tester.enterText(find.byKey(const Key('feynman_explanation_input')), '显然套公式可得');
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();

      // 3-pillar radar bars + amber diagnostic pills visible.
      expect(find.text('核心直觉'), findsOneWidget);
      expect(find.text('边界严谨'), findsOneWidget);
      expect(find.text('零套话'), findsOneWidget);
      expect(find.text(EduFeynmanDiagnosticFlag.handWaving.label), findsOneWidget);
      expect(find.text(EduFeynmanDiagnosticFlag.missingBoundary.label), findsOneWidget);

      // Tap a structural starter chip and verify text insertion.
      await tester.enterText(find.byKey(const Key('feynman_explanation_input')), '');
      await tester.tap(find.text('本质上是因为…'));
      await tester.pump();
      final textField = tester.widget<TextField>(find.byKey(const Key('feynman_explanation_input')));
      expect(textField.controller!.text, contains('本质上是因为'));

      // Step 1 is now assisted because the diagnostic disclosed both prerequisites.
      await tester.enterText(find.byKey(const Key('feynman_explanation_input')), _rigorousMvt);
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已用提示，不计独立分'), findsOneWidget);

      // Move to Step 2 and pass cleanly.
      final nextBtn = find.byKey(const Key('feynman_next_checkpoint_inline'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
      expect(find.text('第 2 / 2 关'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('feynman_explanation_input')),
        '前提条件是 ln(x) 的定义域必须满足 x > 0 且分母 x != 0。因为导数反映的是相对变化率，'
        '本质上把增量写成 h/x 后取极限得到 1/x，所以变化率随 x 增大而减小，若 x <= 0 则边界无定义。',
      );
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();

      // Open final report and send to AI student.
      final reportBtn = find.byKey(const Key('feynman_open_report_inline'));
      await tester.ensureVisible(reportBtn);
      await tester.tap(reportBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('feynman_final_report')), findsOneWidget);
      expect(find.text('独立讲透 1/2'), findsOneWidget);
      expect(find.text('看过板书 0 关'), findsOneWidget);

      final sendPromptBtn = find.byKey(const Key('feynman_send_report_prompt'));
      await tester.ensureVisible(sendPromptBtn);
      await tester.tap(sendPromptBtn);
      await tester.pumpAndSettle();

      expect(sentPrompt, isNotNull);
      expect(sentPrompt!, contains('微积分核心定理精讲'));
      expect(completedReport, isNull);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(completedReport, isNotNull);
      expect(completedReport!.independentPassCount, 1);
      expect(completedReport!.allPassedIndependently, isFalse);
    });

    testWidgets('concept feedback and the retry badge agree about independent credit', (tester) async {
      await _setViewport(tester, const Size(430, 860));
      final hinted = _planetSession().submitExplanation('concept_1', '我不知道');
      await tester.pumpWidget(_wrapStudioApp(Scaffold(body: EduFeynmanSheet(initialSession: hinted))));
      expect(find.textContaining('可进一步解释核心概念：木星'), findsOneWidget);
      expect(find.text('看过概念提示 · 不算独立'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('feynman_explanation_input')), _planetExplanation);
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已用提示，不计独立分'), findsOneWidget);
    });

    testWidgets('sending a report prompt before a peek leaves completion and the modal result in sync', (tester) async {
      await _setViewport(tester, const Size(430, 860));
      final passed = _derivativeSession().submitExplanation('concept_1', _rateExplanation);
      final completions = <EduFeynmanReport>[];
      final prompts = <String>[];
      EduFeynmanReport? returned;
      await tester.pumpWidget(
        _wrapStudioApp(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  returned = await showEduFeynmanSheet(
                    context,
                    initialSession: passed,
                    onSendToAiStudent: prompts.add,
                    onCompleted: completions.add,
                  );
                },
                child: const Text('开始'),
              ),
            ),
          ),
        ),
      );

      Future<void> tap(Finder button) async {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final report = find.byKey(const Key('feynman_footer_report_button'));
      await tap(find.text('开始'));
      await tap(report);
      await tap(find.byKey(const Key('feynman_send_report_prompt')));
      expect(prompts.single, contains('独立讲透 1/1'));
      expect(completions, isEmpty);
      await tap(find.text('返回关卡'));
      await tap(find.byKey(const Key('feynman_peek_toggle')));
      await tap(report);
      await tap(find.byKey(const Key('feynman_complete_button')));
      expect(returned!.independentPassCount, 0);
      expect(returned!.peekedCount, 1);
      expect(completions.single, same(returned));
    });

    testWidgets('peek toggle reveals hidden board and permanently caps step independence', (tester) async {
      await _setViewport(tester, const Size(430, 860));

      await tester.pumpWidget(_wrapStudioApp(Scaffold(body: EduFeynmanSheet(boardDoc: _sampleCalculusBoard()))));

      expect(find.text('先合书，用自己的话讲一遍'), findsOneWidget);
      expect(find.textContaining('辅助函数'), findsNothing);
      await tester.tap(find.byKey(const Key('feynman_peek_toggle')));
      await tester.pumpAndSettle();

      expect(find.text('原板书已展开，这一步不算独立讲透'), findsOneWidget);
      expect(find.textContaining('辅助函数'), findsOneWidget);
      expect(find.text('收起原板书（已看）'), findsOneWidget);

      // Hide again, then submit a rigorous explanation — still flagged as peeked!
      await tester.tap(find.byKey(const Key('feynman_peek_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('辅助函数'), findsNothing);
      expect(find.text('先合书，用自己的话讲一遍'), findsNothing);
      expect(find.text('原板书已收起（已看过，这一步不算独立讲透）'), findsOneWidget);
      expect(find.text('展开原板书（已看）'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('feynman_explanation_input')),
        '因为函数在闭区间连续且在开区间可导，本质上几何意义是割线斜率等于切线斜率，所以定理成立；否则出现尖点会失效。',
      );
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();

      expect(find.text(EduFeynmanDiagnosticFlag.peekedReference.label), findsOneWidget);
      expect(find.textContaining('已看板书 · 非独立'), findsOneWidget);
    });

    for (final entry in <({String label, Size size, bool dark})>[
      (label: '360x640 light', size: const Size(360, 640), dark: false),
      (label: '360x640 dark', size: const Size(360, 640), dark: true),
      (label: '768x1024 light', size: const Size(768, 1024), dark: false),
      (label: '768x1024 dark', size: const Size(768, 1024), dark: true),
      (label: '1280x800 light', size: const Size(1280, 800), dark: false),
      (label: '1280x800 dark', size: const Size(1280, 800), dark: true),
    ]) {
      testWidgets('showEduFeynmanSheet renders without overflow at ${entry.label}', (tester) async {
        await _setViewport(tester, entry.size);
        final evaluatedSession = EduFeynmanSession.fromBoardDoc(_sampleCalculusBoard())
            .submitExplanation('s1', '显然套公式可得');

        await tester.pumpWidget(
          _wrapStudioApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () =>
                        showEduFeynmanSheet(context, initialSession: evaluatedSession, onSendToAiStudent: (_) {}),
                    child: const Text('打开费曼讲题'),
                  ),
                ),
              ),
            ),
            dark: entry.dark,
          ),
        );

        await tester.tap(find.text('打开费曼讲题'));
        await tester.pumpAndSettle();

        expect(find.text('费曼讲题'), findsOneWidget);
        expect(find.byKey(const Key('feynman_diagnostic_card')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
