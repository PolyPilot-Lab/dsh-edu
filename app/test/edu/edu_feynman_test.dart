import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_feynman_session.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
    testWidgets('multi-step flow: hand-wave flagged -> starter chip -> rigorous pass -> report & callbacks', (
      tester,
    ) async {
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
      expect(find.text('费曼讲题 · 换你当老师'), findsOneWidget);
      expect(find.text('第 1 / 2 关'), findsOneWidget);
      expect(find.textContaining('辅助函数'), findsNothing);
      expect(find.text('偷看原板书（将取消本步独立分）'), findsOneWidget);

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

      // Revise Step 1 with rigorous explanation -> independent pass.
      await tester.enterText(
        find.byKey(const Key('feynman_explanation_input')),
        '因为函数在闭区间 [a, b] 上连续且在开区间 (a, b) 内可导，本质上几何意义意味着端点割线斜率等于内部某点切线斜率，'
        '所以拉格朗日中值定理成立；如果出现间断或尖点不可导则结论失效。',
      );
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('独立讲透'), findsAtLeastNWidgets(1));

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
      expect(find.text('独立讲透 2/2'), findsOneWidget);

      final sendPromptBtn = find.byKey(const Key('feynman_send_report_prompt'));
      await tester.ensureVisible(sendPromptBtn);
      await tester.tap(sendPromptBtn);
      await tester.pumpAndSettle();

      expect(sentPrompt, isNotNull);
      expect(sentPrompt!, contains('微积分核心定理精讲'));
      expect(completedReport, isNotNull);
      expect(completedReport!.independentPassCount, 2);
      expect(completedReport!.allPassedIndependently, isTrue);
    });

    testWidgets('peek toggle reveals hidden board and permanently caps step independence', (tester) async {
      await _setViewport(tester, const Size(430, 860));

      await tester.pumpWidget(_wrapStudioApp(Scaffold(body: EduFeynmanSheet(boardDoc: _sampleCalculusBoard()))));

      expect(find.textContaining('辅助函数'), findsNothing);
      await tester.tap(find.byKey(const Key('feynman_peek_toggle')));
      await tester.pumpAndSettle();

      expect(find.textContaining('辅助函数'), findsOneWidget);
      expect(find.text('收起原板书（本步已记为偷看）'), findsOneWidget);

      // Hide again, then submit a rigorous explanation — still flagged as peeked!
      await tester.tap(find.byKey(const Key('feynman_peek_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('辅助函数'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('feynman_explanation_input')),
        '因为函数在闭区间连续且在开区间可导，本质上几何意义是割线斜率等于切线斜率，所以定理成立；否则出现尖点会失效。',
      );
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await tester.pumpAndSettle();

      expect(find.text(EduFeynmanDiagnosticFlag.peekedReference.label), findsOneWidget);
      expect(find.textContaining('已偷看 · 非独立'), findsOneWidget);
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

        expect(find.text('费曼讲题 · 换你当老师'), findsOneWidget);
        expect(find.byKey(const Key('feynman_diagnostic_card')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
