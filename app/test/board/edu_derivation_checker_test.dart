import 'dart:math' as math;

import 'package:dsh_app/board/edu_derivation_checker.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_derivation_pad.dart';
import 'package:dsh_app/ui/board/edu_math_keyboard_bar.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(
  Widget child, {
  Size size = const Size(520, 760),
  bool darkTheme = false,
  bool wrapInScrollView = false,
}) {
  return MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: darkTheme ? buildDarkTheme() : buildLightTheme(),
    home: MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: true),
      child: Scaffold(
        body: SizedBox(
          width: size.width,
          height: size.height,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: wrapInScrollView ? SingleChildScrollView(child: child) : child,
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // =========================================================================
  // 1. Offline Derivation Checker: Pure-Dart Math & Diagnostics (20+ tests)
  // =========================================================================
  group('EduDerivationChecker — expression & equation verification', () {
    test('validates multi-step algebraic expression expansion and target reached', () {
      final report = EduDerivationChecker.check(const [
        '(x+1)^2 - 1',
        'x^2 + 2x + 1 - 1',
        'x^2 + 2x',
      ], targetAnswer: 'x^2 + 2x');

      expect(report.allValid, isTrue);
      expect(report.reachedTarget, isTrue);
      expect(report.firstErrorIndex, isNull);
      expect(report.steps, hasLength(3));
      expect(report.steps[0].status, EduDerivationStatus.equivalent);
      expect(report.steps[0].isBaseline, isTrue);
      expect(report.steps[1].status, EduDerivationStatus.equivalent);
      expect(report.steps[2].status, EduDerivationStatus.equivalent);
    });

    test('validates multi-step equation solving chain with external initialExpression', () {
      final report = EduDerivationChecker.check(
        const ['2x = 6', 'x = 3'],
        initialExpression: '2x + 4 = 10',
        targetAnswer: 'x = 3',
      );

      expect(report.allValid, isTrue);
      expect(report.reachedTarget, isTrue);
      expect(report.firstErrorIndex, isNull);
      expect(report.steps[0].comparedToIndex, -1);
      expect(report.steps[1].comparedToIndex, 0);
    });

    test('an unsupported problem cannot be replaced by an answer that matches the target', () {
      final report = EduDerivationChecker.check(const ['x=2'], initialExpression: 'x≥3', targetAnswer: 'x=2');

      expect(report.allValid, isFalse);
      expect(report.reachedTarget, isFalse);
      expect(report.lastStepMatchesTarget, isTrue);
      expect(report.firstErrorIndex, isNull);
      expect(report.steps.single.status, EduDerivationStatus.undecided);
      expect(report.steps.single.isBaseline, isFalse);
      expect(report.steps.single.comparedToIndex, -1);
      expect(report.buildCoachSummaryPrompt(), contains('待确认'));
    });

    test('unverifiable problems keep later transitions checkable without granting completion', () {
      for (final problem in ['x +', 'x=2=2', 'x≥3']) {
        final report = EduDerivationChecker.check(
          const ['  ', '2x=4', 'x=2'],
          initialExpression: problem,
          targetAnswer: 'x=2',
        );
        expect(report.steps.first.status, EduDerivationStatus.empty);
        expect(report.steps[1].status, EduDerivationStatus.undecided);
        expect(report.steps[2].status, EduDerivationStatus.equivalent);
        expect(report.steps[2].comparedToIndex, 1);
        expect(report.allValid, isFalse);
        expect(report.reachedTarget, isFalse);
      }

      final blank = EduDerivationChecker.check(const ['x=2'], initialExpression: '  ', targetAnswer: 'x=2');
      expect(blank.steps.single.isBaseline, isTrue);
      expect(blank.reachedTarget, isTrue);
    });

    test('supports scalar targetAnswer matched by isolated equation final step', () {
      final report = EduDerivationChecker.check(const ['2x + 4 = 10', '2x = 6', 'x = 3'], targetAnswer: '3');

      expect(report.allValid, isTrue);
      expect(report.reachedTarget, isTrue);
    });

    test('supports leading derivation connectives (=, =>, →, ⟺, ∴)', () {
      final exprReport = EduDerivationChecker.check(const ['(x + 2)^2', '= x^2 + 4x + 4', '→ x(x + 4) + 4']);
      expect(exprReport.allValid, isTrue);

      final eqReport = EduDerivationChecker.check(const ['2x + 4 = 10', '⟺ 2x = 6', '=> x = 3'], targetAnswer: 'x = 3');
      expect(eqReport.allValid, isTrue);
      expect(eqReport.reachedTarget, isTrue);
    });

    test('detects sign flip on expression transition with counterexample', () {
      final report = EduDerivationChecker.check(const ['(x+1)^2 - 1', 'x^2 + 2x + 1 - 1', '-(x^2 + 2x)']);

      expect(report.allValid, isFalse);
      expect(report.firstErrorIndex, 2);
      final err = report.firstError!;
      expect(err.status, EduDerivationStatus.signFlipSuspected);
      expect(err.message, contains('第 3 步与第 2 步相差负号'));
      expect(err.counterexampleX, isNotNull);
      expect(err.counterexamplePrevValue, isNotNull);
      expect(err.counterexampleCurrValue, isNotNull);
      expect(err.counterexamplePrevValue, closeTo(-err.counterexampleCurrValue!, 1e-6));
    });

    test('detects sign flip on subtraction reversal (a - b -> b - a)', () {
      final step = EduDerivationChecker.checkTransition('2x - 5', '5 - 2x');
      expect(step.status, EduDerivationStatus.signFlipSuspected);
      expect(step.counterexampleX, isNotNull);
    });

    test('detects single-side sign flip on equation while allowing negating both sides', () {
      final validNeg = EduDerivationChecker.checkTransition('2x - 6 = 0', '-2x + 6 = 0');
      expect(validNeg.status, EduDerivationStatus.equivalent);

      final flipped = EduDerivationChecker.checkTransition('2x = 6', '2x = -6');
      expect(flipped.status, EduDerivationStatus.signFlipSuspected);
      expect(flipped.counterexampleX, closeTo(3.0, 1e-6));

      final flippedLeft = EduDerivationChecker.checkTransition('x = 3', '-x = 3');
      expect(flippedLeft.status, EduDerivationStatus.signFlipSuspected);
    });

    test('detects constant offset error on expressions and reports exact delta', () {
      final report = EduDerivationChecker.check(const ['(x+1)^2 - 1', 'x^2 + 2x + 1']);

      expect(report.allValid, isFalse);
      expect(report.firstErrorIndex, 1);
      final err = report.firstError!;
      expect(err.status, EduDerivationStatus.constantOffsetError);
      expect(err.constantOffset, closeTo(1.0, 1e-6));
      expect(err.counterexampleX, isNotNull);
      expect(err.message, contains('常数项'));
    });

    test('detects constant offset error on equation transposition slip', () {
      final report = EduDerivationChecker.check(const ['2x + 4 = 10', '2x = 14', 'x = 7'], targetAnswer: 'x = 3');

      expect(report.allValid, isFalse);
      expect(report.reachedTarget, isFalse);
      expect(report.firstErrorIndex, 1);
      expect(report.steps[1].status, EduDerivationStatus.constantOffsetError);
      expect(report.steps[1].counterexampleX, closeTo(3.0, 1e-6));
      // Follow-through transition (`2x = 14` -> `x = 7`) is independently valid!
      expect(report.steps[2].status, EduDerivationStatus.equivalent);
    });

    test('detects lost root when dividing equation by x (x^2 = x -> x = 1)', () {
      final report = EduDerivationChecker.check(const ['x^2 = x', 'x = 1']);

      expect(report.allValid, isFalse);
      expect(report.firstErrorIndex, 1);
      final err = report.firstError!;
      expect(err.status, EduDerivationStatus.rootSetChanged);
      expect(err.counterexampleX, closeTo(0.0, 1e-6));
      expect(err.message, contains('解集发生变化'));
      expect(err.message, contains('0'));
    });

    test('detects lost root on factored quadratic chain (x^2 - 4 = 0 -> (x-2)(x+2) = 0 -> x = 2)', () {
      final report = EduDerivationChecker.check(const ['x^2 - 4 = 0', '(x-2)(x+2) = 0', 'x = 2']);

      expect(report.steps[0].status, EduDerivationStatus.equivalent);
      expect(report.steps[1].status, EduDerivationStatus.equivalent);
      expect(report.steps[2].status, EduDerivationStatus.rootSetChanged);
      expect(report.steps[2].counterexampleX, closeTo(-2.0, 1e-6));
      expect(report.firstErrorIndex, 2);
    });

    test('detects spurious root introduced by squaring both sides (x = 2 -> x^2 = 4)', () {
      final step = EduDerivationChecker.checkTransition('x = 2', 'x^2 = 4');

      expect(step.status, EduDerivationStatus.rootSetChanged);
      expect(step.counterexampleX, closeTo(-2.0, 1e-6));
      expect(step.message, contains('增根'));
    });

    test('detects spurious branch on multivariate equation squaring (y = x^2 <-> y^2 = x^4)', () {
      final squared = EduDerivationChecker.checkTransition('y = x^2', 'y^2 = x^4');
      expect(squared.status, EduDerivationStatus.rootSetChanged);

      final rooted = EduDerivationChecker.checkTransition('y^2 = x^4', 'y = x^2');
      expect(rooted.status, EduDerivationStatus.rootSetChanged);
    });

    test('detects domain restriction when cancelling rational pole ((x^2-1)/(x-1) <-> x+1)', () {
      final cancelPole = EduDerivationChecker.checkTransition('(x^2 - 1)/(x - 1)', 'x + 1');
      expect(cancelPole.status, EduDerivationStatus.domainMismatch);
      expect(cancelPole.counterexampleX, closeTo(1.0, 1e-6));
      expect(cancelPole.counterexamplePrevValue, isNull);
      expect(cancelPole.counterexampleCurrValue, closeTo(2.0, 1e-6));
      expect(cancelPole.message, contains('定义域'));

      final addPole = EduDerivationChecker.checkTransition('x + 1', '(x^2 - 1)/(x - 1)');
      expect(addPole.status, EduDerivationStatus.domainMismatch);
      expect(addPole.counterexampleX, closeTo(1.0, 1e-6));
      expect(addPole.counterexamplePrevValue, closeTo(2.0, 1e-6));
      expect(addPole.counterexampleCurrValue, isNull);
    });

    test('detects trig domain mismatch on equation (sin(x) = 1 <-> tan(x)*cos(x) = 1)', () {
      final shrink = EduDerivationChecker.checkTransition('sin(x) = 1', 'tan(x)*cos(x) = 1');
      expect(shrink.status, EduDerivationStatus.domainMismatch);
      expect(shrink.counterexampleX, closeTo(math.pi / 2, 1e-6));
      expect(shrink.message, contains('定义域'));

      final expand = EduDerivationChecker.checkTransition('tan(x)*cos(x) = 1', 'sin(x) = 1');
      expect(expand.status, EduDerivationStatus.domainMismatch);
      expect(expand.counterexampleX, closeTo(math.pi / 2, 1e-6));
    });

    test('detects logarithm domain shrinkage (ln(x^2) -> 2*ln(x))', () {
      final step = EduDerivationChecker.checkTransition('ln(x^2)', '2*ln(x)');
      expect(step.status, EduDerivationStatus.domainMismatch);
      expect(step.counterexampleX, isNotNull);
      expect(step.counterexampleX!, lessThan(0));
    });

    test('detects general non-equivalence with concrete counterexample', () {
      final step = EduDerivationChecker.checkTransition('(x + 1)^2', 'x^2 + 1');
      expect(step.status, EduDerivationStatus.notEquivalent);
      expect(step.counterexampleX, isNotNull);
      expect(step.counterexampleX, closeTo(1.0, 1e-6));
      expect(step.counterexamplePrevValue, closeTo(4.0, 1e-6));
      expect(step.counterexampleCurrValue, closeTo(2.0, 1e-6));
    });

    test('detects equation vs expression format mismatch cleanly', () {
      final step = EduDerivationChecker.checkTransition('2x + 4 = 10', '2x - 6');
      expect(step.status, EduDerivationStatus.notEquivalent);
      expect(step.message, contains('等号'));
    });

    test('detects syntax errors without throwing and keeps subsequent lines resilient', () {
      final report = EduDerivationChecker.check(const ['2x + 4 = 10', '2x + = 10', '2x = 6']);

      expect(report.allValid, isFalse);
      expect(report.firstErrorIndex, 1);
      expect(report.steps[1].status, EduDerivationStatus.syntaxError);
      expect(report.steps[2].status, EduDerivationStatus.equivalent);
      expect(report.steps[2].comparedToIndex, 0);
    });

    test('single transitions leave chained equalities undecided and flag missing operands', () {
      final step = EduDerivationChecker.checkTransition('x=2', 'x=2=2');
      expect(step.status, EduDerivationStatus.undecided);
      expect(step.message, contains('多个等号'));
      expect(EduDerivationChecker.checkTransition('x=2', 'x==2').status, EduDerivationStatus.syntaxError);
    });

    test('classifies higher-math calculus/inequality symbols as undecided rather than syntaxError', () {
      final report = EduDerivationChecker.check(const ['x^2 >= 0', 'lim(x → 0)', '∫(x^2)']);
      // Note `>=` isn't higher-math symbol `≥`, so let's verify unicode STEM keys directly.
      final unicodeReport = EduDerivationChecker.check(const ['x ≥ 0', 'lim(x → 0)', '∫(x^2)']);
      expect(report.steps[1].status, EduDerivationStatus.undecided);
      expect(report.steps[2].status, EduDerivationStatus.undecided);
      for (final step in unicodeReport.steps) {
        expect(step.status, EduDerivationStatus.undecided);
      }
    });

    test('handles blank lines gracefully without invalidating completed derivations', () {
      final report = EduDerivationChecker.check(const [
        '2x + 4 = 10',
        '',
        '2x = 6',
        'x = 3',
        '   ',
      ], targetAnswer: 'x = 3');

      expect(report.allValid, isTrue);
      expect(report.reachedTarget, isTrue);
      expect(report.steps[1].status, EduDerivationStatus.empty);
      expect(report.steps[4].status, EduDerivationStatus.empty);
    });

    test('does not mark reachedTarget true if an intermediate step failed', () {
      final report = EduDerivationChecker.check(const ['(x+1)^2 - 1', 'x^2 + 1', 'x^2 + 2x'], targetAnswer: 'x^2 + 2x');

      expect(report.allValid, isFalse);
      expect(report.lastStepMatchesTarget, isTrue);
      expect(report.reachedTarget, isFalse);
      expect(report.firstErrorIndex, 1);
    });

    test('buildCoachSummaryPrompt sends ONLY the broken transition + diagnosis + counterexample', () {
      final report = EduDerivationChecker.check(
        const ['2x + 4 = 10', '2x = 6', '2x = -6', 'x = -3'],
        initialExpression: '2x + 4 = 10',
        targetAnswer: 'x = 3',
      );

      expect(report.firstErrorIndex, 2);
      final prompt = report.buildCoachSummaryPrompt();
      expect(prompt, contains('题目：2x + 4 = 10'));
      expect(prompt, contains('第 2 步：2x = 6'));
      expect(prompt, contains('第 3 步：2x = -6'));
      expect(prompt, contains('符号有误'));
      expect(prompt, contains('反例'));
      // Should NOT leak unrelated downstream steps into the focused prompt.
      expect(prompt, isNot(contains('x = -3')));
    });

    test('executes full multi-step derivation check well under 5ms budget', () {
      // Warm up JIT once before measuring.
      EduDerivationChecker.check(const ['(x+1)^2 - 1', 'x^2 + 2x + 1 - 1', 'x^2 + 2x'], targetAnswer: 'x^2 + 2x');

      const iterations = 20;
      var totalMicros = 0;
      for (var i = 0; i < iterations; i++) {
        final r = EduDerivationChecker.check(const [
          '(x+1)^2 - 1',
          'x^2 + 2x + 1 - 1',
          'x^2 + 2x',
        ], targetAnswer: 'x^2 + 2x');
        expect(r.allValid, isTrue);
        totalMicros += r.elapsedMicros;
      }
      final avgMs = totalMicros / iterations / 1000.0;
      expect(avgMs, lessThan(5.0), reason: 'Average derivation check took ${avgMs.toStringAsFixed(2)}ms');
    });
  });

  // =========================================================================
  // 2. EduMathKeySpec & EduMathKeyboardBar Unit + Widget Tests
  // =========================================================================
  group('EduMathKeyboardBar & EduMathKeySpec', () {
    test('smart template insertion places cursor inside templates and wraps selections', () {
      final frac = EduMathKeySpec.defaultKeys.firstWhere((k) => k.id == 'frac');
      final latexFrac = EduMathKeySpec.defaultKeys.firstWhere((k) => k.id == 'latex_frac');
      final sqrtKey = EduMathKeySpec.defaultKeys.firstWhere((k) => k.id == 'sqrt');
      final powKey = EduMathKeySpec.defaultKeys.firstWhere((k) => k.id == 'pow');

      // 1. Collapsed cursor inside `()/()` -> `(|)/()`
      final c1 = TextEditingController(text: '1 + ');
      c1.selection = const TextSelection.collapsed(offset: 4);
      frac.insertInto(c1);
      expect(c1.text, '1 + ()/()');
      expect(c1.selection, const TextSelection.collapsed(offset: 5));

      // 2. Wrapping selected numerator in `()/()` -> `(x+1)/(|)`
      final c2 = TextEditingController(text: 'x+1');
      c2.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
      frac.insertInto(c2);
      expect(c2.text, '(x+1)/()');
      expect(c2.selection, const TextSelection.collapsed(offset: 7));

      // 3. Collapsed cursor inside `\frac{}{}` -> `\frac{|}{}`
      final c3 = TextEditingController(text: '');
      c3.selection = const TextSelection.collapsed(offset: 0);
      latexFrac.insertInto(c3);
      expect(c3.text, r'\frac{}{}');
      expect(c3.selection, const TextSelection.collapsed(offset: 6));

      // 4. Wrapping selection in `\frac{}{}` -> `\frac{x+1}{|}`
      final c4 = TextEditingController(text: 'x+1');
      c4.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
      latexFrac.insertInto(c4);
      expect(c4.text, r'\frac{x+1}{}');
      expect(c4.selection, const TextSelection.collapsed(offset: 11));

      // 5. `sqrt(|)` and `^(|)`
      final c5 = TextEditingController(text: '2');
      c5.selection = const TextSelection.collapsed(offset: 1);
      sqrtKey.insertInto(c5);
      expect(c5.text, '2sqrt()');
      expect(c5.selection, const TextSelection.collapsed(offset: 6));

      powKey.insertInto(c5);
      expect(c5.text, '2sqrt(^())');
      expect(c5.selection, const TextSelection.collapsed(offset: 8));

      // 6. Backspace & clear helpers
      EduMathKeySpec.backspaceIn(c5);
      expect(c5.text, '2sqrt(^))');
      expect(c5.selection, const TextSelection.collapsed(offset: 7));

      EduMathKeySpec.clearIn(c5);
      expect(c5.text, isEmpty);
      expect(c5.selection, const TextSelection.collapsed(offset: 0));

      c1.dispose();
      c2.dispose();
      c3.dispose();
      c4.dispose();
      c5.dispose();
    });

    test('default catalog includes every required STEM symbol across categories', () {
      final allLabelsAndTemplates = EduMathKeySpec.defaultKeys.map((k) => '${k.label}|${k.template}').join(' ');
      for (final requiredToken in const [
        '()/()',
        r'\frac{}{}',
        'sqrt()',
        '^()',
        '_{}',
        'π',
        'θ',
        '∞',
        '∫',
        '∑',
        'lim',
        '≤',
        '≥',
        '≠',
        '±',
        '→',
        '⟺',
      ]) {
        expect(allLabelsAndTemplates, contains(requiredToken), reason: 'Missing STEM key $requiredToken');
      }
    });

    testWidgets('widget inserts templates, switches categories, updates preview, and supports backspace/clear', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'x');
      controller.selection = const TextSelection.collapsed(offset: 1);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _harness(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: controller),
              const SizedBox(height: 12),
              EduMathKeyboardBar(controller: controller),
            ],
          ),
        ),
      );

      // Tap `xⁿ` (`^()`) in default `常用` category.
      await tester.tap(find.byKey(EduMathKeyboardBar.keyButtonKey('pow')));
      await tester.pumpAndSettle();
      expect(controller.text, 'x^()');
      expect(controller.selection, const TextSelection.collapsed(offset: 3));
      expect(find.byKey(EduMathKeyboardBar.previewKey), findsOneWidget);
      expect(find.text('^(|)'), findsOneWidget);

      // Switch to `微积分` tab and insert `∞`.
      await tester.tap(find.byKey(EduMathKeyboardBar.categoryTabKey(EduMathKeyCategory.calculus)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(EduMathKeyboardBar.keyButtonKey('infty')));
      await tester.pumpAndSettle();
      expect(controller.text, 'x^(∞)');
      expect(controller.selection, const TextSelection.collapsed(offset: 4));

      // Backspace deletes `∞`.
      await tester.tap(find.byKey(EduMathKeyboardBar.backspaceKey));
      await tester.pumpAndSettle();
      expect(controller.text, 'x^()');

      // Clear empties controller.
      await tester.tap(find.byKey(EduMathKeyboardBar.clearKey));
      await tester.pumpAndSettle();
      expect(controller.text, isEmpty);
    });
  });

  // =========================================================================
  // 3. EduDerivationPad Interactive & Responsive Layout Tests
  // =========================================================================
  group('EduDerivationPad widget', () {
    testWidgets('adds steps, validates live, surfaces error diagnostic, and invokes onAskTutor', (tester) async {
      EduDerivationReport? latestReport;
      String? tutorPrompt;

      await tester.pumpWidget(
        _harness(
          EduDerivationPad(
            problemExpression: 'x^2 = x',
            initialSteps: const ['x^2 - x = 0'],
            onReportChanged: (r) => latestReport = r,
            onAskTutor: (prompt) => tutorPrompt = prompt,
          ),
          size: const Size(768, 1024),
        ),
      );

      // Step 1 is valid right away.
      expect(find.text('Step 1'), findsOneWidget);
      expect(find.text('前 1 步均等价'), findsOneWidget);

      // Add Step 2 and enter a lost-root step `x = 1`.
      await tester.tap(find.byKey(EduDerivationPad.addStepKey));
      await tester.pumpAndSettle();
      expect(find.byKey(EduDerivationPad.stepFieldKey(1)), findsOneWidget);

      await tester.enterText(find.byKey(EduDerivationPad.stepFieldKey(1)), 'x = 1');
      await tester.pumpAndSettle();

      expect(latestReport, isNotNull);
      expect(latestReport!.allValid, isFalse);
      expect(latestReport!.firstErrorIndex, 1);
      expect(latestReport!.steps[1].status, EduDerivationStatus.rootSetChanged);

      // Diagnostic badge, inline hint with counterexample, and CTA appear.
      expect(find.text('第 2 步需检查'), findsOneWidget);
      expect(find.byKey(EduDerivationPad.stepHintKey(1)), findsOneWidget);
      expect(find.textContaining('反例 x = 0'), findsOneWidget);
      expect(find.byKey(EduDerivationPad.askTutorKey(1)), findsOneWidget);

      // Tapping 「问老师这一步」 fires onAskTutor with focused diagnostic prompt.
      await tester.tap(find.byKey(EduDerivationPad.askTutorKey(1)));
      await tester.pumpAndSettle();
      expect(tutorPrompt, isNotNull);
      expect(tutorPrompt, contains('x^2 = x'));
      expect(tutorPrompt, contains('x = 1'));
      expect(tutorPrompt, contains('解集变化'));

      // Fix Step 2 to `x(x - 1) = 0` -> both steps valid!
      await tester.enterText(find.byKey(EduDerivationPad.stepFieldKey(1)), 'x(x - 1) = 0');
      await tester.pumpAndSettle();

      expect(latestReport!.allValid, isTrue);
      expect(find.text('前 2 步均等价'), findsOneWidget);
    });

    testWidgets('shows target reached badge when targetAnswer is validly derived', (tester) async {
      await tester.pumpWidget(
        _harness(
          const EduDerivationPad(
            problemExpression: '(x + 1)^2 - 1',
            targetAnswer: 'x^2 + 2x',
            initialSteps: ['x^2 + 2x + 1 - 1', 'x^2 + 2x'],
          ),
          size: const Size(768, 1024),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('推导完成 · 已达目标'), findsOneWidget);
    });

    testWidgets('docked STEM keyboard bar inserts directly into active step row', (tester) async {
      await tester.pumpWidget(
        _harness(
          const EduDerivationPad(problemExpression: 'x^2', initialSteps: ['']),
          size: const Size(640, 800),
        ),
      );

      await tester.enterText(find.byKey(EduDerivationPad.stepFieldKey(0)), 'x');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EduMathKeyboardBar.keyButtonKey('sq')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(find.byKey(EduDerivationPad.stepFieldKey(0)));
      expect(field.controller!.text, 'x^2');
      expect(find.text('前 1 步均等价'), findsOneWidget);
    });

    for (final spec in const [
      (name: 'phone 360x640 light', size: Size(360, 640), dark: false),
      (name: 'phone 360x640 dark', size: Size(360, 640), dark: true),
      (name: 'tablet 768x1024 light', size: Size(768, 1024), dark: false),
      (name: 'tablet 768x1024 dark', size: Size(768, 1024), dark: true),
      (name: 'desktop 1280x800 light', size: Size(1280, 800), dark: false),
      (name: 'desktop 1280x800 dark', size: Size(1280, 800), dark: true),
    ]) {
      testWidgets('zero overflow across ${spec.name}', (tester) async {
        tester.view.physicalSize = spec.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _harness(
            EduDerivationPad(
              problemExpression: '(x + 1)^2 - 1',
              targetAnswer: 'x^2 + 2x',
              initialSteps: const ['x^2 + 2x + 1 - 1', '-(x^2 + 2x)'],
              onAskTutor: (_) {},
            ),
            size: spec.size,
            darkTheme: spec.dark,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(EduDerivationPad.stepFieldKey(0)), findsOneWidget);
        expect(find.byKey(EduDerivationPad.stepFieldKey(1)), findsOneWidget);
      });
    }

    testWidgets('renders cleanly inside an unbounded SingleChildScrollView', (tester) async {
      await tester.pumpWidget(
        _harness(
          EduDerivationPad(
            problemExpression: '2x + 4 = 10',
            initialSteps: const ['2x = 6', 'x = 3'],
            targetAnswer: 'x = 3',
            onAskTutor: (_) {},
          ),
          size: const Size(360, 640),
          wrapInScrollView: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('推导完成 · 已达目标'), findsOneWidget);
    });
  });
}
