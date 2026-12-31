import 'dart:math' as math;

import 'package:dsh_app/board/edu_lab_prob_matrix_spec.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_prob_matrix.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapLab(
  Widget child, {
  ThemeData? theme,
  double width = 320,
  ValueChanged<bool>? onLockChanged,
}) {
  Widget body = SizedBox(
    width: width,
    child: SingleChildScrollView(child: child),
  );
  if (onLockChanged != null) {
    body = EduBoardGestureLock(onLockChanged: onLockChanged, child: body);
  }
  return MaterialApp(
    theme: theme ?? buildLightTheme(),
    home: Scaffold(body: Center(child: body)),
  );
}

void main() {
  group('EduLabProbabilitySpec math & parsing', () {
    test('computes exact Bayes joint, marginal, and posterior probabilities', () {
      // Classic medical screening example: 1% prevalence, 99% sensitivity, 5% false positive.
      const spec = EduLabProbabilitySpec(
        mode: EduProbabilityMode.bayes,
        pA: 0.01,
        pBGivenA: 0.99,
        pBGivenNotA: 0.05,
      );
      final b = spec.bayes;
      expect(b.pAAndB, closeTo(0.0099, 1e-12));
      expect(b.pNotAAndB, closeTo(0.0495, 1e-12));
      expect(b.pB, closeTo(0.0594, 1e-12));
      expect(b.pAGivenB, closeTo(1.0 / 6.0, 1e-9));
      expect(b.pAGivenB + b.pNotAGivenB, closeTo(1.0, 1e-12));
      expect(b.pAAndB + b.pAAndNotB + b.pNotAAndB + b.pNotAAndNotB, closeTo(1.0, 1e-12));

      // Zero-event-B boundary never produces NaN.
      final zero = EduLabProbabilitySpec.computeBayes(pA: 0.4, pBGivenA: 0.0, pBGivenNotA: 0.0);
      expect(zero.pB, 0.0);
      expect(zero.pAGivenB, 0.0);
      expect(zero.pNotAGivenB, 0.0);
    });

    test('computes accurate Normal PDF, erf, and CDF (68-95-99.7 rule)', () {
      expect(EduLabProbabilitySpec.erf(0.0), 0.0);
      expect(EduLabProbabilitySpec.normalCdf(0.0), closeTo(0.5, 1e-12));
      expect(
        EduLabProbabilitySpec.normalPdf(0.0),
        closeTo(1.0 / math.sqrt(2.0 * math.pi), 1e-9),
      );

      final oneSigma = EduLabProbabilitySpec.normalCdf(1.0) - EduLabProbabilitySpec.normalCdf(-1.0);
      final twoSigma = EduLabProbabilitySpec.normalCdf(2.0) - EduLabProbabilitySpec.normalCdf(-2.0);
      final threeSigma = EduLabProbabilitySpec.normalCdf(3.0) - EduLabProbabilitySpec.normalCdf(-3.0);

      expect(oneSigma, closeTo(0.6827, 1e-4));
      expect(twoSigma, closeTo(0.9545, 1e-4));
      expect(threeSigma, closeTo(0.9973, 1e-4));

      // Shifted and scaled normal N(10, 2^2)
      const shifted = EduLabProbabilitySpec(
        mode: EduProbabilityMode.distribution,
        distribution: EduDistributionKind.normal,
        mean: 10.0,
        stdDev: 2.0,
        intervalLow: 8.0,
        intervalHigh: 12.0,
      );
      expect(shifted.intervalProbability(), closeTo(0.682689, 1e-5));
      expect(shifted.expectedValue, 10.0);
      expect(shifted.standardDeviation, 2.0);
    });

    test('computes exact Binomial PMF and sums to 1.0', () {
      for (final (n, p) in const [(10, 0.5), (25, 0.3), (40, 0.7)]) {
        var total = 0.0;
        for (var k = 0; k <= n; k++) {
          total += EduLabProbabilitySpec.binomialPmf(k, n: n, p: p);
        }
        expect(total, closeTo(1.0, 1e-9));
      }
      expect(EduLabProbabilitySpec.binomialPmf(5, n: 10, p: 0.5), closeTo(252.0 / 1024.0, 1e-12));
      expect(EduLabProbabilitySpec.binomialPmf(0, n: 8, p: 0.0), 1.0);
      expect(EduLabProbabilitySpec.binomialPmf(8, n: 8, p: 1.0), 1.0);
      expect(EduLabProbabilitySpec.binomialPmf(-1, n: 8, p: 0.5), 0.0);

      const spec = EduLabProbabilitySpec(
        mode: EduProbabilityMode.distribution,
        distribution: EduDistributionKind.binomial,
        n: 10,
        p: 0.5,
        intervalLow: 4,
        intervalHigh: 6,
      );
      final expected = (210 + 252 + 210) / 1024.0;
      expect(spec.intervalProbability(), closeTo(expected, 1e-10));
    });

    test('computes exact Poisson PMF and sums close to 1.0', () {
      for (final lam in const [0.5, 4.0, 12.0]) {
        var total = 0.0;
        for (var k = 0; k <= 60; k++) {
          total += EduLabProbabilitySpec.poissonPmf(k, lambda: lam);
        }
        expect(total, closeTo(1.0, 1e-8));
      }
      expect(EduLabProbabilitySpec.poissonPmf(0, lambda: 3.0), closeTo(math.exp(-3.0), 1e-12));
      expect(EduLabProbabilitySpec.poissonPmf(3, lambda: 3.0), closeTo(4.5 * math.exp(-3.0), 1e-12));
    });

    test('tryParse handles probability_area, bayes, and distribution payloads', () {
      final bayes = EduLabProbabilitySpec.tryParse({
        'type': 'probability_area',
        'p_a': 0.2,
        'p_b_given_a': 0.85,
        'p_b_given_not_a': 0.1,
        'eventA': '患病',
        'eventB': '阳性',
      });
      expect(bayes, isNotNull);
      expect(bayes!.mode, EduProbabilityMode.bayes);
      expect(bayes.pA, closeTo(0.2, 1e-9));
      expect(bayes.eventALabel, '患病');
      expect(bayes.eventBLabel, '阳性');

      final bayesAlias = EduLabProbabilitySpec.tryParse({'type': 'bayes', 'prior': 0.4});
      expect(bayesAlias?.mode, EduProbabilityMode.bayes);
      expect(bayesAlias?.pA, closeTo(0.4, 1e-9));

      final dist = EduLabProbabilitySpec.tryParse({
        'type': 'distribution',
        'distribution': 'poisson',
        'lambda': 5.5,
        'a': 3,
        'b': 7,
      });
      expect(dist, isNotNull);
      expect(dist!.mode, EduProbabilityMode.distribution);
      expect(dist.distribution, EduDistributionKind.poisson);
      expect(dist.lambda, closeTo(5.5, 1e-9));
      expect(dist.intervalLow, 3.0);
      expect(dist.intervalHigh, 7.0);

      expect(EduLabProbabilitySpec.tryParse({'type': 'tangent'}), isNull);
    });
  });

  group('EduLabMatrixStepsSpec Gaussian elimination engine', () {
    test('elementary row operations are immutable and preserve invariants accurately', () {
      final m = EduLabMatrixStepsSpec(
        entries: const [
          [2, 1],
          [4, 5],
        ],
      );
      expect(m.determinant, closeTo(6.0, 1e-9));
      expect(m.rank, 2);
      expect(m.isRef, isFalse);
      expect(m.isRref, isFalse);

      final swapped = m.swapRows(0, 1);
      expect(m.at(0, 0), 2.0); // original untouched
      expect(swapped.at(0, 0), 4.0);
      expect(swapped.determinant, closeTo(-6.0, 1e-9));
      expect(swapped.rank, 2);

      final scaled = m.scaleRow(0, 0.5);
      expect(scaled.determinant, closeTo(3.0, 1e-9));
      expect(scaled.rank, 2);

      final added = m.addMultiple(1, 0, -2.0);
      expect(added.determinant, closeTo(6.0, 1e-9));
      expect(added.at(1, 0), 0.0);
      expect(added.at(1, 1), 3.0);
      expect(added.isRef, isTrue);
      expect(added.isRref, isFalse);
    });

    test('stepTowardRref produces Chinese explanations and reaches identity RREF', () {
      final m = EduLabMatrixStepsSpec(
        entries: const [
          [2, 1],
          [4, 5],
        ],
      );
      final step1 = m.stepTowardRref();
      expect(step1, isNotNull);
      expect(step1!.operation.description, 'R2 ← R2 − 2·R1，消去第1列下方元素');
      expect(step1.next.isRef, isTrue);

      final rref = m.toRref();
      expect(rref.isRref, isTrue);
      expect(rref.at(0, 0), closeTo(1.0, 1e-9));
      expect(rref.at(0, 1), closeTo(0.0, 1e-9));
      expect(rref.at(1, 0), closeTo(0.0, 1e-9));
      expect(rref.at(1, 1), closeTo(1.0, 1e-9));
      expect(rref.determinant, closeTo(1.0, 1e-9));
      expect(rref.stepTowardRref(), isNull);
    });

    test('solves 3x4 augmented linear system to exact RREF solution', () {
      final m = EduLabMatrixStepsSpec(
        entries: const [
          [1, 1, 1, 6],
          [2, 3, 1, 11],
          [1, -1, 2, 5],
        ],
        augmented: true,
      );
      expect(m.determinant, isNull);
      expect(m.coefficientDeterminant, closeTo(-1.0, 1e-9));
      expect(m.rank, 3);
      expect(m.coefficientRank, 3);
      expect(m.linearSystemStatus, EduLinearSystemStatus.unique);

      final rref = m.toRref();
      expect(rref.isRref, isTrue);
      expect(rref.at(0, 3), closeTo(1.0, 1e-9));
      expect(rref.at(1, 3), closeTo(2.0, 1e-9));
      expect(rref.at(2, 3), closeTo(3.0, 1e-9));
    });

    test('handles row swaps, singular 3x3 rank-2 matrix, and inconsistent augmented system', () {
      // Zero top-left requires row swap first.
      final swapNeeded = EduLabMatrixStepsSpec(
        entries: const [
          [0, 2],
          [1, 3],
        ],
      );
      expect(swapNeeded.determinant, closeTo(-2.0, 1e-9));
      final s1 = swapNeeded.stepTowardRref()!;
      expect(s1.operation.kind, EduRowOpKind.swap);
      expect(s1.operation.description, contains('R1 ↔ R2'));
      expect(swapNeeded.toRref().isRref, isTrue);

      // Singular 3x3 rank-2 matrix.
      final singular = EduLabMatrixStepsSpec(
        entries: const [
          [1, 2, 3],
          [2, 4, 6],
          [1, 1, 1],
        ],
      );
      expect(singular.determinant, 0.0);
      expect(singular.rank, 2);
      final rrefSing = singular.toRref();
      expect(rrefSing.isRref, isTrue);
      expect(rrefSing.rank, 2);
      expect(rrefSing.at(2, 0), 0.0);
      expect(rrefSing.at(2, 1), 0.0);
      expect(rrefSing.at(2, 2), 0.0);

      // Inconsistent 2x3 augmented system.
      final inconsistent = EduLabMatrixStepsSpec(
        entries: const [
          [1, 2, 3],
          [2, 4, 7],
        ],
        augmented: true,
      );
      expect(inconsistent.coefficientRank, 1);
      expect(inconsistent.rank, 2);
      expect(inconsistent.linearSystemStatus, EduLinearSystemStatus.inconsistent);
      expect(inconsistent.toRref().isRref, isTrue);
    });

    test('tryParse accepts matrix_steps, gaussian, matrix, and rhs vector', () {
      final parsed = EduLabMatrixStepsSpec.tryParse({
        'type': 'matrix_steps',
        'matrix': [
          [1, 2],
          [3, 4],
        ],
        'rhs': [5, 11],
      });
      expect(parsed, isNotNull);
      expect(parsed!.augmented, isTrue);
      expect(parsed.rowCount, 2);
      expect(parsed.colCount, 3);
      expect(parsed.at(0, 2), 5.0);

      final gauss = EduLabMatrixStepsSpec.tryParse({
        'type': 'gaussian',
        'rows': [
          [1, 0, 2],
          [0, 1, 3],
        ],
      });
      expect(gauss, isNotNull);
      expect(gauss!.augmented, isFalse);

      expect(EduLabMatrixStepsSpec.tryParse({'type': 'bayes', 'matrix': [[1, 2], [3, 4]]}), isNull);
      expect(EduLabMatrixStepsSpec.tryParse({'type': 'matrix', 'matrix': [[1, 2], [3]]}), isNull);
    });
  });

  group('ProbabilityLabWidget UI & interaction', () {
    testWidgets('Bayes toggle "缩放分母" and sliders update readout and report without overflow', (tester) async {
      final reports = <String>[];
      final lockEvents = <bool>[];
      const spec = EduLabProbabilitySpec(
        mode: EduProbabilityMode.bayes,
        pA: 0.3,
        pBGivenA: 0.9,
        pBGivenNotA: 0.15,
      );

      await tester.pumpWidget(
        _wrapLab(
          ProbabilityLabWidget(spec: spec, onInteractionReport: reports.add),
          width: 300,
          onLockChanged: lockEvents.add,
        ),
      );

      expect(find.byType(EduBoardInteractiveZone), findsOneWidget);
      expect(find.text('只看事件 B 发生（缩放分母）'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap "只看事件 B 发生（缩放分母）" toggle
      await tester.tap(find.byKey(const ValueKey('lab-prob-isolate-b')));
      await tester.pumpAndSettle();

      expect(reports, isNotEmpty);
      expect(reports.last, contains('缩放分母'));
      expect(reports.last, contains('开启'));
      expect(lockEvents, contains(true));
      expect(lockEvents.last, isFalse);

      // Drag P(A) slider
      final reportCountBeforeDrag = reports.length;
      await tester.drag(find.byKey(const ValueKey('lab-prob-slider-pa')), const Offset(40, 0));
      await tester.pumpAndSettle();

      expect(reports.length, greaterThan(reportCountBeforeDrag));
      expect(reports.last, contains('后验 P(A|B)'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bayes base-rate (1% prior) renders cleanly on dark chalkboard at narrow 260px width', (tester) async {
      const spec = EduLabProbabilitySpec(
        mode: EduProbabilityMode.bayes,
        pA: 0.01,
        pBGivenA: 0.99,
        pBGivenNotA: 0.05,
        eventALabel: '患病',
        eventBLabel: '阳性',
      );
      await tester.pumpWidget(
        _wrapLab(
          const ProbabilityLabWidget(spec: spec),
          theme: buildDarkTheme(),
          width: 260,
        ),
      );
      expect(find.textContaining('16.7%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lab-prob-isolate-b')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Distribution mode sliders & family switcher work in narrow light and dark themes', (tester) async {
      final reports = <String>[];
      const spec = EduLabProbabilitySpec(
        mode: EduProbabilityMode.distribution,
        distribution: EduDistributionKind.normal,
        mean: 0,
        stdDev: 1,
        intervalLow: -1,
        intervalHigh: 1,
      );

      await tester.pumpWidget(
        _wrapLab(
          ProbabilityLabWidget(spec: spec, onInteractionReport: reports.add),
          theme: buildDarkTheme(),
          width: 300,
        ),
      );

      expect(find.textContaining('68.3%'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Drag Normal mean slider
      await tester.drag(find.byKey(const ValueKey('lab-prob-slider-mean')), const Offset(35, 0));
      await tester.pumpAndSettle();
      expect(reports, isNotEmpty);
      expect(reports.last, contains('正态分布'));

      // Switch to Binomial and drag p slider
      await tester.tap(find.byKey(const ValueKey('lab-prob-dist-binomial')));
      await tester.pumpAndSettle();
      expect(reports.last, contains('二项分布'));

      await tester.drag(find.byKey(const ValueKey('lab-prob-slider-p')), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(reports.last, contains('二项分布'));

      // Switch to Poisson and drag lambda slider
      await tester.tap(find.byKey(const ValueKey('lab-prob-dist-poisson')));
      await tester.pumpAndSettle();
      expect(reports.last, contains('泊松分布'));

      await tester.drag(find.byKey(const ValueKey('lab-prob-slider-lambda')), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(reports.last, contains('泊松分布'));
      expect(tester.takeException(), isNull);
    });
  });

  group('MatrixStepsLabWidget UI & interaction', () {
    testWidgets('steps through Gaussian elimination to RREF, supports swap/undo/reset & zero overflow', (tester) async {
      final reports = <String>[];
      final spec = EduLabMatrixStepsSpec(
        entries: const [
          [2, 1],
          [4, 5],
        ],
      );

      await tester.pumpWidget(
        _wrapLab(
          MatrixStepsLabWidget(spec: spec, onInteractionReport: reports.add),
          width: 300,
        ),
      );

      expect(find.byType(EduBoardInteractiveZone), findsOneWidget);
      expect(find.text('下一步消元'), findsOneWidget);
      expect(find.textContaining('未化简'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Step 1: R2 <- R2 - 2*R1
      await tester.tap(find.byKey(const ValueKey('lab-matrix-next-step')));
      await tester.pumpAndSettle();
      expect(reports, hasLength(1));
      expect(reports.last, contains('R2 ← R2 − 2·R1'));
      expect(find.byKey(const ValueKey('lab-matrix-history-ribbon')), findsOneWidget);
      expect(find.textContaining('行阶梯形 (REF)'), findsOneWidget);

      // Continue stepping until RREF is reached
      for (var i = 0; i < 6; i++) {
        if (find.text('已达最简').evaluate().isNotEmpty) break;
        await tester.tap(find.byKey(const ValueKey('lab-matrix-next-step')));
        await tester.pumpAndSettle();
      }
      expect(find.text('已达最简'), findsOneWidget);
      expect(find.textContaining('最简行阶梯 (RREF)'), findsOneWidget);

      // Undo one step
      await tester.tap(find.byKey(const ValueKey('lab-matrix-undo')));
      await tester.pumpAndSettle();
      expect(reports.last, contains('撤销'));
      expect(find.text('下一步消元'), findsOneWidget);

      // Manual row swap
      await tester.tap(find.byKey(const ValueKey('lab-matrix-swap')));
      await tester.pumpAndSettle();
      expect(reports.last, contains('手动换行'));

      // Reset to initial matrix
      await tester.tap(find.byKey(const ValueKey('lab-matrix-reset')));
      await tester.pumpAndSettle();
      expect(reports.last, contains('重置'));
      expect(find.byKey(const ValueKey('lab-matrix-history-ribbon')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders 3x4 augmented matrix on dark chalkboard surface without overflow', (tester) async {
      final reports = <String>[];
      final spec = EduLabMatrixStepsSpec(
        entries: const [
          [1, 1, 1, 6],
          [2, 3, 1, 11],
          [1, -1, 2, 5],
        ],
        augmented: true,
        label: '三元一次方程组消元',
      );

      await tester.pumpWidget(
        _wrapLab(
          MatrixStepsLabWidget(spec: spec, onInteractionReport: reports.add),
          theme: buildDarkTheme(),
          width: 300,
        ),
      );

      expect(find.text('三元一次方程组消元'), findsOneWidget);
      expect(tester.takeException(), isNull);

      for (var i = 0; i < 12; i++) {
        if (find.text('已达最简').evaluate().isNotEmpty) break;
        await tester.tap(find.byKey(const ValueKey('lab-matrix-next-step')));
        await tester.pumpAndSettle();
      }

      expect(find.text('已达最简'), findsOneWidget);
      expect(find.textContaining('唯一解'), findsOneWidget);
      expect(reports, isNotEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
