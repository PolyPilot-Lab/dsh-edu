import 'dart:async';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_sprint_bar.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../support/test_fonts.dart';

Widget _wrap(
  Widget child, {
  ThemeData? theme,
  double? textScale,
  EdgeInsetsGeometry padding = const EdgeInsets.all(12),
}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: withTestFonts(theme ?? buildLightTheme()),
  builder: textScale == null
      ? null
      : (context, appChild) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: appChild!,
        ),
  home: Scaffold(
    body: SafeArea(
      child: SingleChildScrollView(
        padding: padding,
        child: child,
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('eduVerifyClosedBookAnswer', () {
    test('verifies exact rationals, unicode math symbols, and rejects approximations', () {
      expect(eduVerifyClosedBookAnswer('3/8', '12/32'), isTrue);
      expect(eduVerifyClosedBookAnswer('3/8', '0.375'), isTrue);
      expect(eduVerifyClosedBookAnswer('-1/2', '−0.5'), isTrue);
      expect(eduVerifyClosedBookAnswer('75%', '3/4'), isTrue);
      expect(eduVerifyClosedBookAnswer('2√3', '2*sqrt(3)'), isTrue);
      expect(eduVerifyClosedBookAnswer('π/2', '0.5π'), isTrue);
      expect(eduVerifyClosedBookAnswer(r'\frac{3}{8}', '3/8'), isTrue);
      expect(eduVerifyClosedBookAnswer('y = 2x - 1', 'y=2x−1'), isTrue);
      expect(eduVerifyClosedBookAnswer('x^2 + 1', 'x²+1'), isTrue);
      expect(eduVerifyClosedBookAnswer('2', 'k = 2'), isTrue);

      expect(eduVerifyClosedBookAnswer('1/3', '0.33'), isFalse);
      expect(eduVerifyClosedBookAnswer('-2', '2'), isFalse);
      expect(eduVerifyClosedBookAnswer('3/8', '3/4'), isFalse);
      expect(eduVerifyClosedBookAnswer('2√3', '3√2'), isFalse);
      expect(eduVerifyClosedBookAnswer('3/8', '   '), isFalse);
    });

    test('QA-C P0-6: rejects denominator inversions (π/2 != 1/(2π), √3/2 != 1/(2√3)) and caps length at 512', () {
      expect(eduVerifyClosedBookAnswer('π/2', '1/(2π)'), isFalse);
      expect(eduVerifyClosedBookAnswer('π/2', '1/(2*π)'), isFalse);
      expect(eduVerifyClosedBookAnswer('π/2', '1/2π'), isFalse);
      expect(eduVerifyClosedBookAnswer('√3/2', '1/(2√3)'), isFalse);
      expect(eduVerifyClosedBookAnswer('√3/2', '1/(2*√3)'), isFalse);
      expect(eduVerifyClosedBookAnswer('√3/2', '1/2√3'), isFalse);
      expect(eduVerifyClosedBookAnswer(r'\frac{\pi}{2}', r'\frac{1}{2\pi}'), isFalse);
      expect(eduVerifyClosedBookAnswer(r'\frac{\sqrt{3}}{2}', r'\frac{1}{2\sqrt{3}}'), isFalse);

      // Legitimate explicit multiplication / parenthesized fraction forms still match.
      expect(eduVerifyClosedBookAnswer('π/2', '1/2*π'), isTrue);
      expect(eduVerifyClosedBookAnswer('π/2', '(1/2)π'), isTrue);
      expect(eduVerifyClosedBookAnswer('√3/2', '1/2*√3'), isTrue);
      expect(eduVerifyClosedBookAnswer('1/(2π)', '1/(2*π)'), isTrue);

      // Input length strictly capped at 512 chars.
      final tooLong = '1' * 513;
      expect(eduVerifyClosedBookAnswer('1', tooLong), isFalse);
      expect(eduVerifyClosedBookAnswer(tooLong, tooLong), isFalse);
    });
  });

  group('EduClosedBookGatePanel', () {
    const calcTask = EduClosedBookTask(
      variantKey: 'prob-cond-v2',
      originalKey: 'prob-cond-orig',
      stem: '袋中有 32 张红卡，其中 12 张印有星星。已知抽到红卡，求它印有星星的概率。',
      kind: EduVariantKind.calculation,
      expectedAnswer: '3/8',
      structureNote: '由人数表换成红卡与星星情境，保持条件概率分母不变',
      hint: '分母取「已知条件：红卡」的总数 32，分子取红卡且有星星的 12。',
    );

    testWidgets('calculation unassisted pass emits independentPass and supports math chips', (tester) async {
      final results = <EduClosedBookResult>[];
      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            surface: EduBoardSurface.whiteboard,
            onCompleted: results.add,
          ),
        ),
      );

      expect(find.text('闭卷复测 · 讲解已收起'), findsOneWidget);
      expect(find.text('不看提示独立做对这道新题，原题就算过关'), findsOneWidget);
      expect(find.textContaining('换结构说明：'), findsOneWidget);

      // Tap quick math symbol chips and verify clean insertion.
      final inputFinder = find.byKey(const ValueKey('edu-closed-book-calc-input'));
      await tester.enterText(inputFinder, '12');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-sym-/')));
      await tester.pump();
      final field = tester.widget<TextField>(inputFinder);
      expect(field.controller!.text, '12/');

      await tester.enterText(inputFinder, '12/32');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(find.text('✓ 独立过 · 已加入明日复测'), findsOneWidget);
      expect(results, hasLength(1));
      expect(results.single.variantKey, 'prob-cond-v2');
      expect(results.single.originalKey, 'prob-cond-orig');
      expect(results.single.outcome, EduGateOutcome.independentPass);
      expect(results.single.studentAnswer, '12/32');
    });

    testWidgets('calculation wrong answer offers mistake tags, retry, and review lecture', (tester) async {
      final results = <EduClosedBookResult>[];
      var reviewTapped = 0;

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            onCompleted: results.add,
            onReviewLecture: () => reviewTapped++,
          ),
        ),
      );

      // Initial action row must warn upfront that peeking a hint forfeits independent pass.
      expect(find.text('看一步提示（不算独立过）'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '30/40');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
      expect(find.text('看一步提示（不算独立过）'), findsOneWidget);
      expect(find.text('公式记混'), findsOneWidget);
      expect(find.text('符号算错'), findsOneWidget);
      expect(find.text('题意看偏'), findsOneWidget);
      expect(find.text('卡在变形'), findsOneWidget);
      expect(results, isEmpty);

      // Retry clears error card so student can try again.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsNothing);

      // Miss again, pick mistake tag, then tap 回看刚才讲解.
      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '1/2');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('题意看偏'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-review-lecture')));
      await tester.pumpAndSettle();

      expect(reviewTapped, 1);
      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.needsReview);
      expect(results.single.mistakeReason, '题意看偏');
    });

    testWidgets('peeking a hint irreversibly blocks independentPass even after retry', (tester) async {
      final results = <EduClosedBookResult>[];
      var peekCalls = 0;

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            surface: EduBoardSurface.chalkboard,
            onPeekHint: () => peekCalls++,
            onCompleted: results.add,
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('edu-closed-book-peek-hint')));
      await tester.pumpAndSettle();
      expect(peekCalls, 1);
      expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);
      expect(find.textContaining('分母取「已知条件：红卡」'), findsOneWidget);

      // Submit wrong, retry, then submit the exact right answer: independentPass stays locked out.
      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '1/4');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      final retryFinder = find.byKey(const ValueKey('edu-closed-book-retry'));
      await tester.ensureVisible(retryFinder);
      await tester.tap(retryFinder);
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      final submitFinder = find.byKey(const ValueKey('edu-closed-book-submit'));
      await tester.ensureVisible(submitFinder);
      await tester.tap(submitFinder);
      await tester.pumpAndSettle();

      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
      expect(find.text('看过提示 · 不算独立过'), findsOneWidget);
      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.peekedHint);
    });

    testWidgets('choice captures high-confidence miss ("有把握却答错") cleanly', (tester) async {
      const choiceTask = EduClosedBookTask(
        variantKey: 'calc-tangent-v2',
        originalKey: 'calc-tangent-orig',
        stem: '曲线 y = x² 在点 (2, 4) 处的切线方程是？',
        kind: EduVariantKind.choice,
        options: ['y = 4x', 'y = 4x − 4', 'y = 2x', 'y = 4x + 4'],
        correctOptionIndex: 1,
      );

      final evaluated = <EduClosedBookResult>[];
      final completed = <EduClosedBookResult>[];

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: choiceTask,
            surface: EduBoardSurface.gridPaper,
            onAttemptEvaluated: evaluated.add,
            onCompleted: completed.add,
          ),
        ),
      );

      // Pick wrong option A and tag 有把握.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-option-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-conf-sure')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(find.text('有把握却答错 · 优先复盘这一步'), findsOneWidget);
      expect(evaluated, hasLength(1));
      expect(evaluated.single.outcome, EduGateOutcome.needsReview);
      expect(evaluated.single.confident, isTrue);
      expect(evaluated.single.mistakeReason, '有把握却答错');

      // Select mistake tag and exit to review lecture.
      await tester.tap(find.text('公式记混'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-review-lecture')));
      await tester.pumpAndSettle();

      expect(completed, hasLength(1));
      expect(completed.single.outcome, EduGateOutcome.needsReview);
      expect(completed.single.confident, isTrue);
      expect(completed.single.mistakeReason, '有把握却答错 · 公式记混');
    });

    testWidgets('essay enforces writing key points before unlocking strict 2-button self-check', (tester) async {
      const essayTask = EduClosedBookTask(
        variantKey: 'essay-mvt-v2',
        originalKey: 'essay-mvt-orig',
        stem: '写出应用拉格朗日中值定理所需的两个前提条件，并说明几何意义。',
        kind: EduVariantKind.essay,
        referencePoints: '1. 函数在闭区间 [a, b] 上连续；2. 在开区间 (a, b) 内可导；3. 几何意义：存在切线平行于端点连线（割线）。',
      );

      final results = <EduClosedBookResult>[];
      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: essayTask,
            onCompleted: results.add,
          ),
        ),
      );

      // Before typing key points, unlock button is disabled and reference points stay hidden.
      final unlockFinder = find.byKey(const ValueKey('edu-closed-book-unlock-points'));
      expect(tester.widget<FilledButton>(unlockFinder).onPressed, isNull);
      expect(find.byKey(const ValueKey('edu-closed-book-reference-points')), findsNothing);

      // Type key points and unlock reference points.
      await tester.enterText(
        find.byKey(const ValueKey('edu-closed-book-essay-input')),
        '闭区间连续，开区间可导，存在切线与割线平行',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(unlockFinder).onPressed, isNotNull);

      await tester.tap(unlockFinder);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-closed-book-reference-points')), findsOneWidget);
      expect(find.text('写全了（自评）'), findsOneWidget);
      expect(find.text('有漏点'), findsOneWidget);
      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
      expect(find.byKey(const ValueKey('edu-closed-book-banner-independentPass')), findsNothing);
      // Strictly only the 2 self-check buttons are shown after unlock (no submit/pass button).
      expect(find.byType(OutlinedButton), findsNWidgets(2));
      expect(find.byType(FilledButton), findsNothing);

      // Tapping 写全了（自评） records selfChecked, NEVER independentPass.
      final completeBtn = find.byKey(const ValueKey('edu-closed-book-self-complete'));
      await tester.ensureVisible(completeBtn);
      await tester.tap(completeBtn);
      await tester.pumpAndSettle();

      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.selfChecked);
      expect(results.single.outcome, isNot(EduGateOutcome.independentPass));
      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
      expect(find.text('已自评写全'), findsOneWidget);
      expect(find.text('已核对完成（自评不算独立过），后续可继续复习。'), findsOneWidget);
      expect(find.textContaining('客观题'), findsNothing);
    });

    testWidgets('unverifiable objective self-check banner never mislabels task as subjective or implies independentPass', (
      tester,
    ) async {
      const unverifiableCalc = EduClosedBookTask(
        variantKey: 'calc-unverifiable-v1',
        originalKey: 'calc-unverifiable-orig',
        stem: '写出方程组 Ax = 0 的基础解系。',
        kind: EduVariantKind.calculation,
      );

      final results = <EduClosedBookResult>[];
      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: unverifiableCalc,
            onCompleted: results.add,
          ),
        ),
      );

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '(1, -1, 0)^T');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      final completeBtn = find.byKey(const ValueKey('edu-closed-book-self-complete'));
      await tester.ensureVisible(completeBtn);
      await tester.tap(completeBtn);
      await tester.pumpAndSettle();

      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.selfChecked);
      expect(find.text('已自评写全'), findsOneWidget);
      expect(find.text('已核对完成（自评不算独立过），后续可继续复习。'), findsOneWidget);
      expect(find.textContaining('主观题'), findsNothing);
      expect(find.textContaining('客观题'), findsNothing);
    });

    testWidgets('custom verifier callback overrides or falls back to built-in verifier on null', (tester) async {
      final results = <EduClosedBookResult>[];
      var verifierCalls = 0;

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            verifier: (expected, actual) {
              verifierCalls++;
              if (actual == 'force-pass') return true;
              return null; // delegate to built-in rational matcher
            },
            onCompleted: results.add,
          ),
        ),
      );

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), 'force-pass');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(verifierCalls, 1);
      expect(results.single.outcome, EduGateOutcome.independentPass);
    });

    testWidgets('choice preserves 不太确定 confidence on correct pass and resets state on new task', (tester) async {
      const choiceTask1 = EduClosedBookTask(
        variantKey: 'choice-1',
        originalKey: 'orig-1',
        stem: '下列哪个值等于 sin(π/6)？',
        kind: EduVariantKind.choice,
        options: ['1/2', '√3/2', '1'],
        correctOptionIndex: 0,
      );
      const choiceTask2 = EduClosedBookTask(
        variantKey: 'choice-2',
        originalKey: 'orig-2',
        stem: '下列哪个值等于 cos(0)？',
        kind: EduVariantKind.choice,
        options: ['0', '1'],
        correctOptionIndex: 1,
      );

      final results = <EduClosedBookResult>[];
      var activeTask = choiceTask1;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _wrap(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EduClosedBookGatePanel(
                  task: activeTask,
                  onCompleted: results.add,
                ),
                TextButton(
                  key: const ValueKey('switch-task'),
                  onPressed: () => setState(() => activeTask = choiceTask2),
                  child: const Text('换下一变式'),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('edu-closed-book-option-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-conf-unsure')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.independentPass);
      expect(results.single.confident, isFalse);

      // Switching task cleanly resets panel state for the new variant.
      await tester.tap(find.byKey(const ValueKey('switch-task')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-closed-book-submit')), findsOneWidget);
      expect(find.text('下列哪个值等于 cos(0)？'), findsOneWidget);
    });

    testWidgets('essay self-check 有漏点 records needsReview', (tester) async {
      const essayTask = EduClosedBookTask(
        variantKey: 'essay-mvt-v3',
        originalKey: 'essay-mvt-orig',
        stem: '简述零点存在定理的两个前提条件。',
        kind: EduVariantKind.essay,
        referencePoints: '闭区间连续且两端点函数值异号。',
      );

      final results = <EduClosedBookResult>[];
      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: essayTask,
            onCompleted: results.add,
          ),
        ),
      );

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-essay-input')), '函数连续');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-unlock-points')));
      await tester.pumpAndSettle();

      final missingBtn = find.byKey(const ValueKey('edu-closed-book-self-missing'));
      await tester.ensureVisible(missingBtn);
      await tester.tap(missingBtn);
      await tester.pumpAndSettle();

      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.needsReview);
    });

    testWidgets('renders across all 3 EduBoardSurface presets on 390px phone with zero overflow', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final surface in EduBoardSurface.values) {
        await tester.pumpWidget(
          _wrap(
            EduClosedBookGatePanel(
              task: calcTask,
              surface: surface,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow or error on $surface at 390px');
      }
    });

    testWidgets('QA-C P0-1: choice retry after wrong attempt cannot brute-force independentPass', (tester) async {
      const choiceTask = EduClosedBookTask(
        variantKey: 'choice-anti-brute',
        originalKey: 'orig-anti-brute',
        stem: '下列哪个值等于 cos(π/3)？',
        kind: EduVariantKind.choice,
        options: ['√3/2', '1/2', '0', '1'],
        correctOptionIndex: 1,
      );

      final completed = <EduClosedBookResult>[];
      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: choiceTask,
            onCompleted: completed.add,
          ),
        ),
      );

      // Wrong attempt A -> miss.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-option-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();
      expect(completed, isEmpty);

      // Retry and select correct option B -> MUST NOT emit independentPass!
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-retry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-option-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(completed, hasLength(1));
      expect(completed.single.outcome, isNot(EduGateOutcome.independentPass));
      expect(completed.single.outcome, EduGateOutcome.needsReview);
      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
      expect(find.text('试错多次或看过提示，本题不算独立过，请换一道新变式再测'), findsOneWidget);
    });

    testWidgets('QA-C P0-1 & QA-A P2-1: initiallyPeeked locks independentPass and onClose wires header × and 完成 · 回到白板', (
      tester,
    ) async {
      final results = <EduClosedBookResult>[];
      var closeCalls = 0;

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            initiallyPeeked: true,
            onCompleted: results.add,
            onClose: () => closeCalls++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header close × button is present and fires onClose.
      expect(find.byKey(const ValueKey('edu-closed-book-close')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-close')));
      await tester.pump();
      expect(closeCalls, 1);

      // Peek notice is already active from initiallyPeeked; correct answer cannot earn independentPass.
      expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(results, hasLength(1));
      expect(results.single.outcome, EduGateOutcome.peekedHint);
      expect(find.text('试错多次或看过提示，本题不算独立过，请换一道新变式再测'), findsOneWidget);

      // Completed banner exposes primary 完成 · 回到白板 button wired to onClose.
      final doneCloseFinder = find.byKey(const ValueKey('edu-closed-book-done-close'));
      expect(doneCloseFinder, findsOneWidget);
      expect(find.text('完成 · 回到白板'), findsOneWidget);
      await tester.tap(doneCloseFinder);
      await tester.pump();
      expect(closeCalls, 2);
    });

    testWidgets('QA-C P0-1 & P0-2: EduBoardPage reports initially visible assisted steps and blocks peek-close-reopen bypass', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(900, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final doc = parseEduBoard(r'''{
        "id": "guardrail_board",
        "title": "闭卷反绕过测试",
        "subject": "高等数学",
        "reveal": "all",
        "columns": [
          {
            "id": "c1",
            "title": "推导",
            "steps": [
              {
                "id": "s_hint_initial",
                "kind": "hint",
                "title": "初始可见提示",
                "body": "reveal=all 时初始即展示提示，必须立即上报受助。",
                "closedBook": {
                  "variantKey": "guardrail_v1",
                  "stem": "计算 3/8 的小数形式",
                  "kind": "calculation",
                  "expectedAnswer": "3/8",
                  "hint": "分子分母同乘 125"
                }
              }
            ]
          }
        ]
      }''')!;

      final assistedSteps = <String>[];
      final closedBookResults = <EduClosedBookResult>[];

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(
              doc: doc,
              onAssistReveal: (step) => assistedSteps.add(step.id),
              onClosedBookResult: closedBookResults.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially visible hint step MUST fire onAssistReveal immediately (once).
      expect(assistedSteps, ['s_hint_initial']);

      // Open closed-book gate -> peek hint -> fires peekedHint IMMEDIATELY -> close modal.
      await tester.tap(find.byKey(const ValueKey('edu-board-closed-book')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-peek-hint')));
      await tester.pumpAndSettle();

      expect(closedBookResults, hasLength(1));
      expect(closedBookResults.first.outcome, EduGateOutcome.peekedHint);
      expect(closedBookResults.first.originalKey, '高等数学/闭卷反绕过测试');
      expect(closedBookResults.first.variantKey, 'guardrail_v1');

      await tester.tap(find.byKey(const ValueKey('edu-closed-book-close')));
      await tester.pumpAndSettle();
      expect(find.byType(EduClosedBookGatePanel), findsNothing);

      // Reopen modal: peek notice is ALREADY active, so solving cannot bypass into independentPass!
      await tester.tap(find.byKey(const ValueKey('edu-board-closed-book')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '0.375');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(closedBookResults, hasLength(2));
      expect(closedBookResults.last.outcome, EduGateOutcome.peekedHint);
      expect(closedBookResults.last.outcome, isNot(EduGateOutcome.independentPass));

      // Tap 完成 · 回到白板 closes sheet cleanly.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-done-close')));
      await tester.pumpAndSettle();
      expect(find.byType(EduClosedBookGatePanel), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QA-C P2-3: EduBoardWritingNotifier.clear disposes and resets cached per-step notifiers cleanly', (
      tester,
    ) async {
      final writing = EduBoardWritingNotifier();
      addTearDown(writing.dispose);

      final p1 = writing.progressFor('step_a');
      final p2 = writing.progressFor('step_b');
      expect(p1.value, 1.0);
      expect(p2.value, 1.0);

      writing.clear();

      // Calling progressFor after clear allocates a fresh ValueNotifier instead of reusing stale disposed entries.
      final p1Fresh = writing.progressFor('step_a');
      expect(identical(p1, p1Fresh), isFalse);
      expect(p1Fresh.value, 1.0);
    });
  });

  group('EduSprintBar', () {
    const sampleState = EduSprintSessionState(
      subject: '高等数学（上）',
      totalMinutes: 30,
      remainingSeconds: 24 * 60,
      currentIndex: 2,
      totalQuestions: 8,
      independentPassed: 2,
      assistedCount: 1,
      nextQuestionPreview: '已知切线斜率，反求切点坐标与常数项',
    );

    testWidgets('fires pause/resume, defer, and one-tap next callbacks with zero confirmation dialog', (tester) async {
      var pauseTaps = 0;
      var deferTaps = 0;
      var nextTaps = 0;
      var currentState = sampleState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _wrap(
            EduSprintBar(
              state: currentState,
              surface: EduBoardSurface.whiteboard,
              onTogglePause: () {
                pauseTaps++;
                setState(() => currentState = currentState.copyWith(paused: !currentState.paused));
              },
              onDefer: () => deferTaps++,
              onNext: () => nextTaps++,
            ),
          ),
        ),
      );

      expect(find.text('第 3 / 8 题'), findsOneWidget);
      expect(find.text('24:00'), findsOneWidget);
      expect(find.text('· 剩余 24 分钟'), findsOneWidget);
      expect(find.text('暂停'), findsOneWidget);
      expect(find.text('稍后再看'), findsOneWidget);
      expect(find.text('下一题 →'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-pause')));
      await tester.pumpAndSettle();
      expect(pauseTaps, 1);
      expect(find.text('继续'), findsOneWidget);
      expect(find.text('· 已暂停'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-defer')));
      await tester.pump();
      expect(deferTaps, 1);
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-next')));
      await tester.pump();
      expect(nextTaps, 1);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('shows 看复习单 on final question and fires one-tap callback', (tester) async {
      var nextTaps = 0;
      final finalState = sampleState.copyWith(currentIndex: 7, clearNextQuestionPreview: true);

      await tester.pumpWidget(
        _wrap(
          EduSprintBar(
            state: finalState,
            onNext: () => nextTaps++,
          ),
        ),
      );

      expect(find.text('第 8 / 8 题'), findsOneWidget);
      expect(find.text('看复习单'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-next')));
      await tester.pump();
      expect(nextTaps, 1);
    });

    testWidgets('renders with zero RenderFlex overflow across phone, compact, and wide tablet layouts at 1.0x and 1.3x', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final denseState = sampleState.copyWith(
        subject: '高等数学（上）期末总复习冲刺专练',
        totalMinutes: 60,
        remainingSeconds: 3600,
        currentIndex: 9,
        totalQuestions: 20,
        independentPassed: 3,
        assistedCount: 2,
      );
      // With 24dp scaffold padding + 2.1dp border, 3-button + cancel wide threshold is 644dp @ 1.0x (837.2dp @ 1.3x).
      final cases = <(double scale, Size size, bool expectWide)>[
        (1.0, const Size(320, 720), false),
        (1.0, const Size(384, 720), false),
        (1.0, const Size(390, 844), false),
        (1.0, const Size(666, 760), false),
        (1.0, const Size(672, 700), true),
        (1.0, const Size(748, 700), true),
        (1.0, const Size(900, 700), true),
        (1.3, const Size(320, 720), false),
        (1.3, const Size(390, 844), false),
        (1.3, const Size(492, 720), false),
        (1.3, const Size(666, 760), false),
        (1.3, const Size(860, 700), false),
        (1.3, const Size(866, 700), true),
        (1.3, const Size(964, 700), true),
        (1.3, const Size(1100, 700), true),
      ];
      var wideIterations = 0;

      for (final (scale, size, expectWide) in cases) {
        await tester.binding.setSurfaceSize(size);
        for (final surface in EduBoardSurface.values) {
          await tester.pumpWidget(
            _wrap(
              EduSprintBar(
                state: denseState,
                surface: surface,
                onTogglePause: () {},
                onDefer: () {},
                onNext: () {},
                onCancel: () {},
              ),
              textScale: scale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow on $size @ ${scale}x / $surface');
          final cancel = find.byKey(const ValueKey('edu-sprint-bar-cancel'));
          final next = find.byKey(const ValueKey('edu-sprint-bar-next'));
          final timer = find.byKey(const ValueKey('edu-sprint-bar-timer'));
          expect(cancel, findsOneWidget);
          final cancelCenterY = tester.getCenter(cancel).dy;
          final nextCenterY = tester.getCenter(next).dy;
          final timerCenterY = tester.getCenter(timer).dy;
          if (expectWide) {
            wideIterations++;
            expect(
              (cancelCenterY - nextCenterY).abs(),
              lessThan(8.0),
              reason: 'Expected single-row wide layout on $size @ ${scale}x / $surface',
            );
            expect(
              (timerCenterY - nextCenterY).abs(),
              lessThan(8.0),
              reason: 'Expected timer aligned with action row in wide layout on $size @ ${scale}x / $surface',
            );
          } else {
            expect(
              nextCenterY,
              greaterThan(cancelCenterY + 12.0),
              reason: 'Expected stacked compact layout on $size @ ${scale}x / $surface',
            );
          }
        }
      }
      expect(wideIterations, equals(6 * EduBoardSurface.values.length));
    });

    testWidgets('fires one-tap cancel callback without dialog, preserves focus semantics, and hides when onCancel is null', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        var cancels = 0;
        await tester.pumpWidget(
          _wrap(
            EduSprintBar(
              state: sampleState,
              onTogglePause: () {},
              onNext: () {},
            ),
          ),
        );
        expect(find.byKey(const ValueKey('edu-sprint-bar-cancel')), findsNothing);

        await tester.binding.setSurfaceSize(const Size(390, 720));
        await tester.pumpWidget(
          _wrap(
            EduSprintBar(
              state: sampleState,
              onTogglePause: () {},
              onNext: () {},
              onCancel: () => cancels++,
            ),
          ),
        );
        final cancelFinder = find.byKey(const ValueKey('edu-sprint-bar-cancel'));
        expect(cancelFinder, findsOneWidget);
        final compactSize = tester.getSize(cancelFinder);
        expect(compactSize.width, greaterThanOrEqualTo(36.0));
        expect(compactSize.height, greaterThanOrEqualTo(36.0));
        expect(
          tester.getSemantics(cancelFinder),
          matchesSemantics(
            label: '取消倒计时',
            isButton: true,
            isFocusable: true,
            hasEnabledState: true,
            isEnabled: true,
            hasFocusAction: true,
            hasTapAction: true,
          ),
        );

        await tester.tap(cancelFinder);
        await tester.pump();
        expect(cancels, 1);
        expect(find.byType(AlertDialog), findsNothing);

        tester.semantics.tap(find.semantics.byLabel('取消倒计时'));
        await tester.pump();
        expect(cancels, 2);

        // timerOnly mode separates the cancel button cleanly from the timer readout.
        await tester.pumpWidget(
          _wrap(
            EduSprintBar(
              state: sampleState,
              timerOnly: true,
              onCancel: () => cancels++,
            ),
          ),
        );
        await tester.pump();
        final timerRect = tester.getRect(find.byKey(const ValueKey('edu-sprint-bar-timer')));
        final cancelRect = tester.getRect(cancelFinder);
        expect(cancelRect.left, greaterThanOrEqualTo(timerRect.right + 6.0));

        // Wide layout exposes an enlarged cancel touch target as well.
        await tester.binding.setSurfaceSize(const Size(900, 700));
        await tester.pumpWidget(
          _wrap(
            EduSprintBar(
              state: sampleState,
              onTogglePause: () {},
              onDefer: () {},
              onNext: () {},
              onCancel: () => cancels++,
            ),
          ),
        );
        await tester.pump();
        final wideSize = tester.getSize(cancelFinder);
        expect(wideSize.width, greaterThanOrEqualTo(38.0));
        expect(wideSize.height, greaterThanOrEqualTo(38.0));
      } finally {
        await tester.binding.setSurfaceSize(null);
        semantics.dispose();
      }
    });

    Future<ProviderContainer> pumpDeskChat(
      WidgetTester tester, {
      Future<StudyLedger> Function(Ref ref)? ledgerBuilder,
      Future<StudyLedger>? ledger,
      Size size = const Size(1280, 818),
      bool startSprint = true,
      List<Override> extraOverrides = const [],
    }) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      mockClipboard(tester);

      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_MemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith(
              (ref) => ledgerBuilder != null ? ledgerBuilder(ref) : (ledger ?? Future.value(StudyLedger.empty)),
            ),
            ...extraOverrides,
          ],
        ),
      );
      await pumpFrames(tester, 6);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      if (startSprint) {
        container.read(eduSprintControllerProvider.notifier).start(
          subject: '高等数学期末冲刺',
          allQuestions: [
            for (var i = 1; i <= 3; i++)
              EduParsedQuestion(
                id: 'q$i',
                numberLabel: '$i',
                stem: '求 f(x)=x^$i 的导数',
                sourceFile: '高数卷.pdf',
                pageLabel: 'P.1',
                topic: '高等数学',
                difficulty: 2,
                answerStatus: EduAnswerStatus.missingSource,
              ),
          ],
          minutes: 25,
          sessionId: 'sess-old',
        );
        await pumpFrames(tester, 4);
      }
      return container;
    }

    Future<ProviderContainer> pumpActiveSprint(
      WidgetTester tester, {
      Future<StudyLedger>? ledger,
      Size size = const Size(1280, 818),
    }) => pumpDeskChat(tester, ledger: ledger, size: size, startSprint: true);

    testWidgets('cancel discards a pending ledger read but allows a fresh sprint request', (tester) async {
      final ledger = Completer<StudyLedger>();
      final container = await pumpActiveSprint(tester, ledger: ledger.future);
      void requestSprint() => tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
      final duration = find.byKey(const ValueKey('edu-sprint-duration-30'));

      requestSprint();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-cancel')));
      await tester.pump();
      ledger.complete(StudyLedger.parse('{"v":1,"items":[{"key":"数学/导数","status":"assisted_or_gap"}]}'));
      await pumpFrames(tester);
      expect(duration, findsNothing);
      expect(container.read(eduSprintControllerProvider), isNull);
      expect(find.byType(EduSprintBar), findsNothing);

      requestSprint();
      await pumpFrames(tester);
      expect(duration, findsOneWidget);
      await tester.tap(duration);
      await pumpFrames(tester);
      expect(container.read(eduSprintControllerProvider)?.totalMinutes, 30);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('double-tap sprint request while ledger loads or picker is open does not stack sheets', (tester) async {
      final ledger = Completer<StudyLedger>();
      final container = await pumpDeskChat(tester, ledger: ledger.future, startSprint: false);
      void requestSprint() => tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
      final duration = find.byKey(const ValueKey('edu-sprint-duration-30'));

      // Two rapid taps while the ledger is still loading must coalesce into one picker.
      requestSprint();
      requestSprint();
      await tester.pump();
      ledger.complete(StudyLedger.parse('{"v":1,"items":[{"key":"数学/导数","status":"assisted_or_gap"}]}'));
      await pumpFrames(tester);
      expect(duration, findsOneWidget);

      // Triggering another request while the duration picker is already open must not stack a second sheet.
      requestSprint();
      await pumpFrames(tester);
      expect(duration, findsOneWidget);

      await tester.tap(duration);
      await pumpFrames(tester);
      expect(duration, findsNothing);
      expect(container.read(eduSprintControllerProvider)?.totalMinutes, 30);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('A -> B -> A host switch invalidates pending ledger read and open duration picker', (tester) async {
      final hostController = _TestActiveHostController();
      final ledger = Completer<StudyLedger>();
      final container = await pumpDeskChat(
        tester,
        ledger: ledger.future,
        startSprint: false,
        extraOverrides: [activeHostProvider.overrideWith(() => hostController)],
      );
      void requestSprint() => tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
      final duration = find.byKey(const ValueKey('edu-sprint-duration-30'));

      // Window 1: synchronous A -> B -> A host switch while awaiting studyLedgerProvider.future.
      requestSprint();
      await tester.pump();
      hostController.setHost(HostRef.ssh('host-b'));
      hostController.setHost(HostRef.local);
      ledger.complete(StudyLedger.parse('{"v":1,"items":[{"key":"数学/导数","status":"assisted_or_gap"}]}'));
      await pumpFrames(tester);
      expect(duration, findsNothing);
      expect(container.read(eduSprintControllerProvider), isNull);

      // Window 2: fresh request opens the picker, then A -> B -> A invalidates the open sheet.
      requestSprint();
      await pumpFrames(tester);
      expect(duration, findsOneWidget);
      hostController.setHost(HostRef.ssh('host-b'));
      hostController.setHost(HostRef.local);
      await tester.tap(duration);
      await pumpFrames(tester);
      expect(duration, findsNothing);
      expect(container.read(eduSprintControllerProvider), isNull);

      // A subsequent fresh request on Host A must still succeed cleanly (in-flight guard not wedged).
      requestSprint();
      await pumpFrames(tester);
      expect(duration, findsOneWidget);
      await tester.tap(duration);
      await pumpFrames(tester);
      expect(container.read(eduSprintControllerProvider)?.totalMinutes, 30);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('ledger error cleans up in-flight guard and shows retryable toast without uncaught exception', (
      tester,
    ) async {
      final hostController = _TestActiveHostController();
      var shouldFail = true;
      var failCompleter = Completer<StudyLedger>();
      final container = await pumpDeskChat(
        tester,
        startSprint: false,
        ledgerBuilder: (_) => shouldFail
            ? failCompleter.future
            : Future.value(StudyLedger.parse('{"v":1,"items":[{"key":"数学/导数","status":"assisted_or_gap"}]}')),
        extraOverrides: [activeHostProvider.overrideWith(() => hostController)],
      );
      void requestSprint() => tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
      final duration = find.byKey(const ValueKey('edu-sprint-duration-30'));

      // Error with running == null must be caught, show toast, and never wedge future retries.
      requestSprint();
      await tester.pump();
      failCompleter.completeError(StateError('ledger read failed'));
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);
      expect(duration, findsNothing);
      expect(container.read(eduSprintControllerProvider), isNull);
      expect(find.text('学习账本暂时无法读取，请稍后重试'), findsOneWidget);

      // Stale error after A -> B -> A host switch must be dropped silently (no stale toast).
      failCompleter = Completer<StudyLedger>();
      container.invalidate(studyLedgerProvider);
      await tester.pump();
      requestSprint();
      await tester.pump();
      hostController.setHost(HostRef.ssh('host-b'));
      hostController.setHost(HostRef.local);
      failCompleter.completeError(StateError('stale host ledger failure'));
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);
      expect(duration, findsNothing);

      // Recover ledger and verify the next sprint request succeeds (in-flight guard cleaned up).
      shouldFail = false;
      container.invalidate(studyLedgerProvider);
      await tester.pump();
      requestSprint();
      await pumpFrames(tester);
      expect(duration, findsOneWidget);
      await tester.tap(duration);
      await pumpFrames(tester);
      expect(container.read(eduSprintControllerProvider)?.totalMinutes, 30);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('320px at 1.3 text scale keeps the desk below the sprint preview and tally', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await pumpActiveSprint(tester, size: const Size(320, 720));
      container.read(eduSprintControllerProvider.notifier)
        ..markPassed('q1')
        ..nextQuestion()
        ..markAssisted('q2');
      await pumpFrames(tester);
      expect(find.textContaining('下一题预告：'), findsOneWidget);
      expect(find.text('✓ 1 独立 · 1 辅助'), findsOneWidget);
      final bar = tester.getRect(find.byType(EduSprintBar));
      final desk = tester.getRect(find.byType(EduStudyDesk));
      expect(desk.top, closeTo(bar.bottom + AppSpace.sm, 0.01), reason: 'bar=$bar, desk=$desk');

      tester.semantics.tap(find.semantics.byLabel('取消倒计时'));
      await pumpFrames(tester);
      expect(find.byType(EduSprintBar), findsNothing);
      expect(tester.getTopLeft(find.byType(EduStudyDesk)).dy, lessThan(bar.top + AppSpace.sm));
    });

    testWidgets('tall keyboard leaves room for the desk and a reachable sprint cancel action', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = await pumpActiveSprint(tester, size: const Size(320, 568));
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await pumpFrames(tester, 20);
      final cancel = find.byKey(const ValueKey('edu-sprint-bar-cancel'));
      final desk = find.byType(EduStudyDesk);
      expect(tester.getSize(desk).height, greaterThan(0));
      expect(cancel.hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-sprint-bar-timer')), findsOneWidget);
      expect(find.textContaining('下一题预告：'), findsNothing);

      tester.view.physicalSize = const Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 142);
      await pumpFrames(tester, 20);
      expect(tester.getSize(desk).height, greaterThan(0));
      expect(cancel.hitTestable(), findsNothing);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.viewInsets = FakeViewPadding.zero;
      await pumpFrames(tester, 20);
      expect(find.textContaining('下一题预告：'), findsOneWidget);
      await tester.tap(cancel);
      await pumpFrames(tester);
      expect(container.read(eduSprintControllerProvider), isNull);
    });

    testWidgets('desktop touch keyboard accounts for ChatHeader height when folding sprint bar', (tester) async {
      final prevDesktop = debugDesktop;
      debugDesktop = true;
      addTearDown(() => debugDesktop = prevDesktop);

      await pumpActiveSprint(tester, size: const Size(800, 620));
      expect(find.textContaining('下一题预告：'), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await pumpFrames(tester, 12);
      expect(find.textContaining('下一题预告：'), findsNothing);
      expect(find.byKey(const ValueKey('edu-sprint-bar-cancel')).hitTestable(), findsOneWidget);
      expect(tester.getSize(find.byType(EduStudyDesk)).height, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('ChatScreen cancels active sprint countdown immediately and stops timer cleanly', (tester) async {
      final container = await pumpActiveSprint(tester);
      expect(find.byType(EduSprintBar), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-sprint-bar-cancel')), findsOneWidget);

      final running = container.read(eduSprintControllerProvider)!;
      final preCancelBinder = container.read(eduSprintControllerProvider.notifier).bindQuestion(
        eduLedgerKeyForQuestion(subject: running.subject, question: running.currentQuestion!),
        'sess-old',
      );
      expect(preCancelBinder, isNotNull);

      await tester.pump(const Duration(seconds: 2));
      expect(container.read(eduSprintControllerProvider)!.remainingSeconds, lessThan(25 * 60));

      await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-cancel')));
      await pumpFrames(tester, 4);

      expect(container.read(eduSprintControllerProvider), isNull);
      expect(find.byType(EduSprintBar), findsNothing);
      expect(find.text('已取消倒计时'), findsOneWidget);

      // Timer must stay stopped after cancel with no stray ticks or exceptions.
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      expect(container.read(eduSprintControllerProvider), isNull);

      // A gate callback captured before cancel stays a no-op even after a new sprint starts.
      preCancelBinder!(true);
      expect(container.read(eduSprintControllerProvider), isNull);

      const q2 = EduParsedQuestion(
        id: 'q2',
        numberLabel: '1',
        stem: '求特征值',
        maskedAnswer: '1, 2',
        sourceFile: '线代卷.pdf',
        pageLabel: 'P.1',
        topic: '线性代数',
        difficulty: 2,
        answerStatus: EduAnswerStatus.verified,
      );
      container.read(eduSprintControllerProvider.notifier).start(
        subject: '线性代数',
        allQuestions: const [q2],
        minutes: 15,
      );
      container.read(eduSprintControllerProvider.notifier).bindNewSession('sess-new');
      preCancelBinder(true);
      expect(container.read(eduSprintControllerProvider)!.passedIds, isEmpty);

      final freshBinder = container.read(eduSprintControllerProvider.notifier).bindQuestion(
        eduLedgerKeyForQuestion(subject: '线性代数', question: q2),
        'sess-new',
      );
      expect(freshBinder, isNotNull);
      freshBinder!(true);
      expect(container.read(eduSprintControllerProvider)!.passedIds, contains('q2'));
      container.read(eduSprintControllerProvider.notifier).end();
      await pumpFrames(tester, 2);
    });

    testWidgets('displays calm completion readout when remainingSeconds reaches zero', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EduSprintBar(
            state: sampleState.copyWith(remainingSeconds: 0),
            onNext: () {},
          ),
        ),
      );
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('· 到点可收尾'), findsOneWidget);
    });

    testWidgets('uses single-row layout at 696px tablet column width and exposes early 结束并总结 action', (tester) async {
      var summaryTaps = 0;
      await tester.binding.setSurfaceSize(const Size(AppSpace.floatingWidth, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrap(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
            child: EduSprintBar(
              state: sampleState.copyWith(clearNextQuestionPreview: true),
              onTogglePause: () {},
              onDefer: () {},
              onNext: () {},
              onViewSummary: () => summaryTaps++,
            ),
          ),
          padding: EdgeInsets.zero,
        ),
      );
      await tester.pumpAndSettle();

      // Single-row layout keeps question label and action buttons aligned vertically and trims redundant minute suffix.
      final qRect = tester.getRect(find.text('第 3 / 8 题'));
      final nextRect = tester.getRect(find.byKey(const ValueKey('edu-sprint-bar-next')));
      expect((qRect.center.dy - nextRect.center.dy).abs(), lessThan(8.0));
      expect(find.text('24:00'), findsOneWidget);
      expect(find.text('· 剩余 24 分钟'), findsNothing);

      // The action ends the sprint immediately, so make that explicit before the tap.
      final summaryBtn = find.byKey(const ValueKey('edu-sprint-bar-summary'));
      expect(summaryBtn, findsOneWidget);
      expect(find.descendant(of: summaryBtn, matching: find.text('结束并总结')), findsOneWidget);
      await tester.tap(summaryBtn);
      await tester.pump();
      expect(summaryTaps, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);

      // 6h clock, paused state, and time-up state with 2-digit questions and mastery tally
      // stay single-row at 696dp without overflowing or collapsing the subject chip.
      final twoDigit = sampleState.copyWith(
        currentIndex: 9,
        totalQuestions: 12,
        independentPassed: 4,
        assistedCount: 2,
        clearNextQuestionPreview: true,
      );
      for (final variant in [
        twoDigit.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59),
        twoDigit.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59, paused: true),
        twoDigit.copyWith(remainingSeconds: 0),
      ]) {
        await tester.pumpWidget(
          _wrap(
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
              child: EduSprintBar(
                state: variant,
                onTogglePause: () {},
                onDefer: () {},
                onNext: () {},
                onViewSummary: () {},
              ),
            ),
            padding: EdgeInsets.zero,
          ),
        );
        await tester.pump();
        final vqRect = tester.getRect(find.text('第 10 / 12 题'));
        final vNextRect = tester.getRect(find.byKey(const ValueKey('edu-sprint-bar-next')));
        final vSubjRect = tester.getRect(find.text(variant.subject));
        expect((vqRect.center.dy - vNextRect.center.dy).abs(), lessThan(8.0));
        expect(vSubjRect.width, greaterThanOrEqualTo(24.0));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
      'does not duplicate 结束并总结 button on final question and stays overflow-free across exact boundary widths & text scales',
      (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final finalState = sampleState.copyWith(currentIndex: 7, clearNextQuestionPreview: true);
        await tester.pumpWidget(
          _wrap(
            EduSprintBar(
              state: finalState,
              onTogglePause: () {},
              onDefer: () {},
              onNext: () {},
              onViewSummary: () {},
            ),
            padding: EdgeInsets.zero,
          ),
        );
        expect(find.byKey(const ValueKey('edu-sprint-bar-summary')), findsNothing);
        expect(find.text('看复习单'), findsOneWidget);

        final twoDigitLong = sampleState.copyWith(
          subject: '高等数学（上）期末总复习',
          currentIndex: 9,
          totalQuestions: 12,
          independentPassed: 4,
          assistedCount: 2,
        );
        final cases = <(String, EduSprintSessionState, bool, bool)>[
          ('30m-running-4btn', twoDigitLong, true, false),
          ('6h-running-4btn', twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59), true, false),
          (
            '6h-paused-4btn',
            twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59, paused: true),
            true,
            false,
          ),
          ('30m-timeup-4btn', twoDigitLong.copyWith(remainingSeconds: 0), true, false),
          ('6h-running-3btn', twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59), false, false),
          ('30m-timeup-3btn', twoDigitLong.copyWith(remainingSeconds: 0), false, false),
          ('30m-running-4btn-cancel', twoDigitLong, true, true),
          (
            '6h-running-4btn-cancel',
            twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59),
            true,
            true,
          ),
          (
            '6h-paused-4btn-cancel',
            twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59, paused: true),
            true,
            true,
          ),
          ('30m-timeup-4btn-cancel', twoDigitLong.copyWith(remainingSeconds: 0), true, true),
          (
            '6h-running-3btn-cancel',
            twoDigitLong.copyWith(totalMinutes: 360, remainingSeconds: 359 * 60 + 59),
            false,
            true,
          ),
          ('30m-timeup-3btn-cancel', twoDigitLong.copyWith(remainingSeconds: 0), false, true),
        ];

        const widths = [
          320.0,
          360.0,
          390.0,
          440.0,
          462.0,
          520.0,
          600.0,
          603.0,
          622.0,
          638.0,
          646.0,
          662.0,
          666.0,
          678.0,
          682.0,
          AppSpace.floatingWidth,
          722.0,
          740.0,
          760.0,
          782.0,
          800.0,
          820.0,
          840.0,
          900.0,
          938.0,
        ];

        for (final width in widths) {
          await tester.binding.setSurfaceSize(Size(width, 720));
          for (final scale in [0.85, 1.0, 1.25, 1.3]) {
            for (final (label, state, withSummary, withCancel) in cases) {
              await tester.pumpWidget(
                _wrap(
                  SizedBox(
                    width: width,
                    child: EduSprintBar(
                      state: state,
                      onTogglePause: () {},
                      onDefer: () {},
                      onNext: () {},
                      onViewSummary: withSummary ? () {} : null,
                      onCancel: withCancel ? () {} : null,
                    ),
                  ),
                  textScale: scale,
                  padding: EdgeInsets.zero,
                ),
              );
              await tester.pump();
              expect(
                tester.takeException(),
                isNull,
                reason: 'Overflow at width=$width scale=$scale case=$label',
              );
            }
          }
        }
      },
    );

    testWidgets('paused review cycles keep the timer and all four actions readable', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final width in [320.0, 390.0, 640.0, AppSpace.floatingWidth, 800.0]) {
        await tester.binding.setSurfaceSize(Size(width, 720));
        for (final scale in [0.85, 1.0, 1.3]) {
          for (final withCancel in [false, true]) {
            await tester.pumpWidget(
              _wrap(
                SizedBox(
                  width: width,
                  child: EduSprintBar(
                    state: sampleState.copyWith(totalMinutes: 2880, remainingSeconds: 2879 * 60, paused: true),
                    onTogglePause: () {},
                    onDefer: () {},
                    onNext: () {},
                    onViewSummary: () {},
                    onCancel: withCancel ? () {} : null,
                  ),
                ),
                textScale: scale,
                padding: EdgeInsets.zero,
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull, reason: 'width=$width scale=$scale cancel=$withCancel');
            expect(find.text('剩余 1 天 23 小时 59 分钟'), findsOneWidget);
            expect(find.text('· 已暂停'), findsOneWidget);
            expect(find.text('结束并总结'), findsOneWidget);
            expect(find.text('第 3 / 8 题'), findsOneWidget);
            if (withCancel) {
              expect(find.byKey(const ValueKey('edu-sprint-bar-cancel')), findsOneWidget);
            }
          }
        }
      }
    });

    testWidgets('formats multi-hour, day, and week review cycles naturally within AppSpace.floatingWidth (696dp)', (
      tester,
    ) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(AppSpace.floatingWidth, 720));

      // 2 hours (3-button / final question bar) shows natural hour suffix even inside the 696dp ChatScreen cap.
      await tester.pumpWidget(
        _wrap(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
            child: EduSprintBar(
              state: sampleState.copyWith(totalMinutes: 120, remainingSeconds: 120 * 60),
              onNext: () {},
            ),
          ),
          padding: EdgeInsets.zero,
        ),
      );
      expect(find.text('2:00:00'), findsOneWidget);
      expect(find.text('· 剩余 2 小时'), findsOneWidget);
      expect(find.textContaining('120 分钟'), findsNothing);
      expect(tester.takeException(), isNull);

      // 1 day / 2 days / 1 week inside 696dp cap at both 1.0x and 1.3x: calm review-cycle readout + 分阶段复习.
      for (final scale in [1.0, 1.3]) {
        for (final (minutes, expectedLabel) in const [
          (1440, '剩余 1 天'),
          (1499, '剩余 1 天 59 分钟'),
          (1501, '剩余 1 天 1 小时 1 分钟'),
          (2880, '剩余 2 天'),
          (10080, '剩余 1 周'),
        ]) {
          await tester.pumpWidget(
            _wrap(
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
                child: EduSprintBar(
                  state: sampleState.copyWith(totalMinutes: minutes, remainingSeconds: minutes * 60),
                  onTogglePause: () {},
                  onDefer: () {},
                  onNext: () {},
                  onViewSummary: () {},
                ),
              ),
              textScale: scale,
              padding: EdgeInsets.zero,
            ),
          );
          await tester.pump();
          expect(find.text(expectedLabel), findsOneWidget);
          expect(find.text('· 分阶段复习'), findsOneWidget);
          expect(find.textContaining('168:00:00'), findsNothing);
          expect(find.textContaining('10080'), findsNothing);
          expect(tester.takeException(), isNull, reason: 'minutes=$minutes scale=$scale');
        }
      }

      // Multi-day cycle reaching zero displays calm cycle-completion copy.
      await tester.pumpWidget(
        _wrap(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
            child: EduSprintBar(
              state: sampleState.copyWith(totalMinutes: 2880, remainingSeconds: 0),
              onTogglePause: () {},
              onDefer: () {},
              onNext: () {},
              onViewSummary: () {},
            ),
          ),
          padding: EdgeInsets.zero,
        ),
      );
      await tester.pump();
      expect(find.text('已到周期'), findsOneWidget);
      expect(find.text('· 可查看复习单'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile and tablet ChatScreen sprintTopInset clears multi-day cycle and 4-button bars', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prevDesktop = debugDesktop;
      debugDesktop = false;
      addTearDown(() {
        debugDesktop = prevDesktop;
        tester.view.reset();
      });

      const firstMessageText = '第一条复习题干：请证明函数在闭区间上的中值定理';
      const sessionId = 'sprint-clearance-session';
      final questions = [
        for (var i = 1; i <= 4; i++)
          EduParsedQuestion(
            id: 'q$i',
            numberLabel: '$i',
            stem: '第 $i 题：请计算定积分并写出关键变形步骤',
            maskedAnswer: '$i',
            maskedExplanation: '解析 $i',
            sourceFile: '高数期末卷.pdf',
            pageLabel: '第 $i 页',
            topic: '微积分',
            difficulty: 2,
            answerStatus: EduAnswerStatus.verified,
          ),
      ];

      final scenarios = <({String name, Size size, double textScale, int minutes, bool paused, bool finalWithTally})>[
        (
          name: 'phone-390-30m-4btn',
          size: const Size(390, 844),
          textScale: 1.0,
          minutes: 30,
          paused: false,
          finalWithTally: false,
        ),
        (
          name: 'phone-390-2d-paused-cycle',
          size: const Size(390, 844),
          textScale: 1.0,
          minutes: 2880,
          paused: true,
          finalWithTally: false,
        ),
        (
          name: 'phone-390-1.3x-2d-paused-cycle',
          size: const Size(390, 844),
          textScale: 1.3,
          minutes: 2880,
          paused: true,
          finalWithTally: false,
        ),
        (
          name: 'phone-320-1.3x-2d-paused-cycle',
          size: const Size(320, 720),
          textScale: 1.3,
          minutes: 2880,
          paused: true,
          finalWithTally: false,
        ),
        (
          name: 'tablet-768-2d-cycle',
          size: const Size(768, 1024),
          textScale: 1.0,
          minutes: 2880,
          paused: false,
          finalWithTally: false,
        ),
        (
          name: 'tablet-768-tally-no-preview',
          size: const Size(768, 1024),
          textScale: 1.0,
          minutes: 30,
          paused: false,
          finalWithTally: true,
        ),
        (
          name: 'tablet-768-1.3x-compact',
          size: const Size(768, 1024),
          textScale: 1.3,
          minutes: 30,
          paused: false,
          finalWithTally: false,
        ),
      ];

      for (final s in scenarios) {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = s.size;
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 16);

        final harness = ChatHarness(
          session: sessionId,
          states: {
            sessionId: ChatState(
              loading: false,
              items: [
                UserChatItem(
                  seq: 1,
                  text: firstMessageText,
                  time: DateTime(2027, 1, 2),
                  images: const [],
                  files: const [],
                ),
              ],
            ),
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: testTheme(Brightness.light),
              locale: const Locale('zh', 'CN'),
              supportedLocales: L10n.supportedLocales,
              localizationsDelegates: L10n.localizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(s.textScale)),
                child: child!,
              ),
              home: const ChatScreen(),
            ),
          ),
        );
        await pumpFrames(tester, 4);

        final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
        final ctrl = container.read(eduSprintControllerProvider.notifier);
        ctrl.start(
          subject: '高等数学（上）期末冲刺',
          allQuestions: questions,
          minutes: s.minutes,
          sessionId: sessionId,
        );
        if (s.paused) {
          ctrl.tickSecond();
          ctrl.togglePause();
        }
        if (s.finalWithTally) {
          ctrl.markPassed(questions.first.id);
          ctrl.nextQuestion();
          ctrl.nextQuestion();
          ctrl.nextQuestion();
        }
        await pumpFrames(tester, 4);

        final barRect = tester.getRect(find.byType(EduSprintBar));
        final msgRect = tester.getRect(find.text(firstMessageText));
        final active = container.read(eduSprintControllerProvider)!;
        final inset = EduSprintBar.estimatedTopInset(
          state: EduSprintSessionState(
            subject: active.subject,
            totalMinutes: active.totalMinutes,
            remainingSeconds: active.remainingSeconds,
            currentIndex: active.currentIndex,
            totalQuestions: active.totalQuestions,
            independentPassed: active.passedIds.length,
            assistedCount: active.assistedIds.length,
            paused: active.paused,
            nextQuestionPreview: active.nextQuestionPreview,
          ),
          barOuterWidth: (s.size.width - 24.0).clamp(0.0, AppSpace.floatingWidth),
          textScale: s.textScale,
          showEarlySummary: !active.isLastQuestion,
          showCancel: true,
        );
        expect(
          inset,
          greaterThanOrEqualTo(barRect.height + 4.0),
          reason: '${s.name}: estimatedTopInset ($inset) shorter than bar+gap (${barRect.height + 4.0})',
        );
        expect(
          msgRect.top,
          greaterThanOrEqualTo(barRect.bottom),
          reason: '${s.name}: first message top (${msgRect.top}) occluded by EduSprintBar bottom (${barRect.bottom})',
        );
        expect(tester.takeException(), isNull, reason: '${s.name}: unexpected exception');

        // Unmount before next scenario so sprint periodic timer disposes cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });
  });
}

class _TestActiveHostController extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;

  void setHost(HostRef next) => state = next;
}

class _MemoryBookshelfRepo extends EduBookshelfRepository {
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async => _state = state;

  @override
  Future<void> clear() async => _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> update(
    EduBookshelfState Function(EduBookshelfState current) transform, {
    bool clearIfEmpty = false,
  }) async {
    _state = transform(_state);
    return _state;
  }
}
