import 'dart:math' as math;

import 'package:dsh_app/board/edu_live_equation_model.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_live_equation_widget.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapLiveEquation(Widget child, {bool dark = false, double width = 360, ValueChanged<bool>? onLockChanged}) {
  Widget body = SizedBox(
    width: width,
    child: SingleChildScrollView(
      child: Padding(padding: const EdgeInsets.all(8), child: child),
    ),
  );
  if (onLockChanged != null) {
    body = EduBoardGestureLock(onLockChanged: onLockChanged, child: body);
  }
  return MaterialApp(
    theme: dark ? buildDarkTheme() : buildLightTheme(),
    home: Scaffold(body: Center(child: body)),
  );
}

void main() {
  group('EduScrubParam clamping, quantization & JSON', () {
    test('clamps to [min, max], quantizes to step grid without float drift, and resets cleanly', () {
      const p = EduScrubParam(name: 'a', value: 1.0, min: -5.0, max: 5.0, step: 0.1, defaultValue: 1.0, unit: 'rad/s');

      expect(p.withValue(0.3000000004).value, equals(0.3));
      expect(p.withValue(-0.0001).value, equals(0.0));
      expect(p.withValue(999.0).value, equals(5.0));
      expect(p.withValue(-999.0).value, equals(-5.0));
      expect(p.withValue(double.nan).value, equals(1.0));
      expect(p.stepBy(3).value, equals(1.3));
      expect(p.stepBy(-15).value, equals(-0.5));

      final modified = p.withValue(2.4);
      expect(modified.isModified, isTrue);
      expect(modified.reset().value, equals(1.0));
      expect(modified.reset().isModified, isFalse);
    });

    test('round-trips JSON cleanly and rejects missing names', () {
      const orig = EduScrubParam(
        name: 'w',
        label: 'ω',
        value: 2.5,
        min: 0.5,
        max: 6.0,
        step: 0.25,
        defaultValue: 1.5,
        unit: 'rad/s',
        description: '角频率',
      );
      final parsed = EduScrubParam.tryParse(orig.toJson());
      expect(parsed, equals(orig));
      expect(EduScrubParam.tryParse(<String, Object?>{'value': 1.0}), isNull);
    });
  });

  group('EduLiveEquationSpec parsing & fromFormula auto-extraction', () {
    test('auto-extracts symbolic free parameters from parametric formulas in order', () {
      final quad = EduLiveEquationSpec.fromFormula('y = a*x^2 + b*x + c');
      expect(quad, isNotNull);
      expect(quad!.lhs, 'y');
      expect(quad.independentVar, 'x');
      expect(quad.params.map((p) => p.name).toList(), ['a', 'b', 'c']);

      final wave = EduLiveEquationSpec.fromFormula('f(x) = A*sin(w*x + p)');
      expect(wave, isNotNull);
      expect(wave!.lhs, 'f(x)');
      expect(wave.independentVar, 'x');
      expect(wave.params.map((p) => p.name).toList(), ['A', 'w', 'p']);

      final damped = EduLiveEquationSpec.fromFormula('x(t) = A*exp(-g*t)*cos(omega*t + phi)');
      expect(damped, isNotNull);
      expect(damped!.independentVar, 't');
      expect(damped.params.map((p) => p.name).toList(), ['A', 'g', 'omega', 'phi']);
      expect(damped.paramByName('omega')!.label, 'ω');
      expect(damped.paramByName('phi')!.label, 'φ');
    });

    test('preserves decimal literals through scrubbing, reset and JSON', () {
      for (final literal in ['0.001', '0.00001', '0.123', '2.345', '12.34']) {
        final spec = EduLiveEquationSpec.fromFormula('y = $literal*x')!;
        final param = spec.params.single;
        final expected = double.parse(literal);
        expect(param.value, expected);
        expect(param.formatValue(), literal);
        expect(spec.parseExpression()!.evalAt(2, extraVars: spec.paramValues), closeTo(2 * expected, 1e-12));
        final scrubbed = spec.withParamValue(param.name, 1);
        expect(scrubbed.withParamReset(param.name).params.single.value, expected);
        expect(scrubbed.resetAll().params.single.value, expected);
        expect(EduLiveEquationSpec.tryParse(spec.toJson())!.params.single.value, expected);
      }
    });

    test('keeps literals finer than the scrub grid in the expression', () {
      final spec = EduLiveEquationSpec.fromFormula('y = 0.0000001*x + 2')!;
      expect(spec.parseExpression()!.evalAt(2, extraVars: spec.paramValues), closeTo(2.0000002, 1e-12));
    });

    test('auto-extracts numeric literals into scrubbable parameters preserving exact evaluation', () {
      final concrete = EduLiveEquationSpec.fromFormula('y = 2*x^2 - 3*x + 1');
      expect(concrete, isNotNull);
      expect(concrete!.params.length, 3);
      expect(concrete.params.map((p) => p.value).toList(), [2.0, 3.0, 1.0]);

      final parsed = concrete.parseExpression()!;
      for (final x in <double>[-2.0, 0.0, 0.5, 1.0, 3.0]) {
        final expected = 2.0 * x * x - 3.0 * x + 1.0;
        expect(parsed.evalAt(x, extraVars: concrete.paramValues), closeTo(expected, 1e-12));
      }

      // Implicit multiplication `2x^2 - 3x + 1` also rewrites safely with `*`.
      final implicit = EduLiveEquationSpec.fromFormula('y = 2x^2 - 3x + 1');
      expect(implicit, isNotNull);
      expect(implicit!.parseExpression()!.evalAt(2.0, extraVars: implicit.paramValues), closeTo(3.0, 1e-12));

      // Pure trig with no free params or numeric literals stays valid.
      final pureSin = EduLiveEquationSpec.fromFormula('sin(x)');
      expect(pureSin, isNotNull);
      expect(pureSin!.params, isEmpty);
      expect(pureSin.expression, 'sin(x)');

      // Malformed / prose inputs fail cleanly without throwing.
      expect(EduLiveEquationSpec.fromFormula(''), isNull);
      expect(EduLiveEquationSpec.fromFormula('hello world'), isNull);
      expect(EduLiveEquationSpec.fromFormula('a = b = c'), isNull);
      expect(EduLiveEquationSpec.fromFormula('y = 2 +'), isNull);
    });

    test('round-trips full EduLiveEquationSpec JSON including presets and integralRange', () {
      final orig = EduLiveEquationSpec.studioDefault();
      final json = orig.toJson();
      final restored = EduLiveEquationSpec.tryParse(json);

      expect(restored, isNotNull);
      expect(restored!.title, orig.title);
      expect(restored.expression, orig.expression);
      expect(restored.lhs, orig.lhs);
      expect(restored.independentVar, orig.independentVar);
      expect(restored.params, orig.params);
      expect(restored.integralRange, orig.integralRange);
      expect(restored.presets.length, EduLiveEquationSpec.curatedPresets.length);
      expect(EduLiveEquationSpec.tryParse(<String, Object?>{'title': 'missing expr'}), isNull);
    });
  });

  group('EduLiveEquationEvaluator numerical analysis', () {
    test('finds real roots to 1e-6 accuracy for x^2 - 4, sin(x), and touching root x^2', () {
      final quad = EduLiveEquationSpec.fromFormula('x^2 - 4', xMin: -5, xMax: 5, yMin: -6, yMax: 10)!;
      final quadAnalysis = EduLiveEquationEvaluator.analyze(quad);
      expect(quadAnalysis.isValid, isTrue);
      expect(quadAnalysis.roots.length, 2);
      expect(quadAnalysis.roots[0].x, closeTo(-2.0, 1e-6));
      expect(quadAnalysis.roots[1].x, closeTo(2.0, 1e-6));

      const sinSpec = EduLiveEquationSpec(
        title: 'sin',
        expression: 'sin(x)',
        xMin: -4.0,
        xMax: 4.0,
        yMin: -2.0,
        yMax: 2.0,
      );
      final sinAnalysis = EduLiveEquationEvaluator.analyze(sinSpec);
      expect(sinAnalysis.roots.length, 3);
      expect(sinAnalysis.roots[0].x, closeTo(-math.pi, 1e-6));
      expect(sinAnalysis.roots[1].x, closeTo(0.0, 1e-6));
      expect(sinAnalysis.roots[2].x, closeTo(math.pi, 1e-6));

      // Even-multiplicity touching root at x = 0.
      const touchSpec = EduLiveEquationSpec(
        title: 'touch',
        expression: 'x^2',
        xMin: -3.0,
        xMax: 3.0,
        yMin: -1.0,
        yMax: 9.0,
      );
      final touchAnalysis = EduLiveEquationEvaluator.analyze(touchSpec);
      expect(touchAnalysis.roots.length, 1);
      expect(touchAnalysis.roots.first.x, closeTo(0.0, 1e-5));
    });

    test('rejects small nonzero constants and minima while keeping off-grid roots', () {
      for (final formula in [
        'y = 0.000001',
        'y = -0.000000000001',
        'x² + 0.0000001',
        '(x - 0.125)^2 + 0.000000000001',
      ]) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        expect(EduLiveEquationEvaluator.analyze(spec).roots, isEmpty, reason: formula);
      }
      for (final formula in ['(x - 0.125)^2', '0.000000000001*(x - 0.125)']) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        expect(EduLiveEquationEvaluator.analyze(spec).roots.single.x, closeTo(0.125, 1e-6), reason: formula);
      }
    });

    test('requires an actual zero at a touching root, regardless of the size of the minimum', () {
      for (final formula in ['abs(x)+10^(-12)', 'x²+10^(-22)', '-(x-0.125)^2-10^(-22)']) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        for (final count in [320, 401]) {
          expect(EduLiveEquationEvaluator.analyze(spec, sampleCount: count).roots, isEmpty, reason: formula);
        }
      }
      for (final formula in ['abs(x-0.125)', '1000000000*(x-0.125)^2', '10^(-200)*(x-0.125)']) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        expect(EduLiveEquationEvaluator.analyze(spec).roots.single.x, 0.125, reason: formula);
      }
    });

    test('keeps both nearby crossings, including a pair between grid samples', () {
      for (final count in [320, 401]) {
        for (final (formula, center) in [('x²-0.000001', 0.0), ('(x-0.125)^2-0.000001', 0.125)]) {
          final spec = EduLiveEquationSpec.fromFormula(formula)!;
          final roots = EduLiveEquationEvaluator.analyze(spec, sampleCount: count).roots;
          expect(roots, hasLength(2), reason: '$formula at $count samples');
          expect(roots.first.x, closeTo(center - 0.001, 1e-12));
          expect(roots.last.x, closeTo(center + 0.001, 1e-12));
        }
      }
    });

    test('rejects a sloping jump even with an endpoint close to zero', () {
      for (final formula in ['x+0.001*floor(x)+0.00001', 'x+0.001*floor(x)-0.00001+0.001']) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        expect(EduLiveEquationEvaluator.analyze(spec).roots, isEmpty, reason: formula);
      }
    });

    test('keeps a crossing next to an exact grid root on either side', () {
      for (final offset in [-0.001, 0.001]) {
        final spec = EduLiveEquationSpec.fromFormula('x*(x-($offset))')!;
        final roots = EduLiveEquationEvaluator.analyze(spec).roots;
        expect(roots, hasLength(2));
        expect(roots.first.x, closeTo(math.min(offset, 0), 1e-12));
        expect(roots.last.x, closeTo(math.max(offset, 0), 1e-12));
      }
    });

    test('rejects tiny jumps and scaled poles despite a sign change', () {
      for (final formula in ['10^(-12)*(floor(x-0.125)+0.5)', '10^(-20)/(x-0.1234567)']) {
        final spec = EduLiveEquationSpec.fromFormula(formula)!;
        expect(EduLiveEquationEvaluator.analyze(spec).roots, isEmpty, reason: formula);
      }
    });

    test('preserves tiny nonzero coordinates and extremum values', () {
      final pair = EduLiveEquationSpec.fromFormula('x²-10^(-24)')!;
      final analysis = EduLiveEquationEvaluator.analyze(pair);
      expect(analysis.roots, hasLength(2));
      expect(analysis.roots.first.x, closeTo(-1e-12, 1e-23));
      expect(analysis.roots.last.x, closeTo(1e-12, 1e-23));
      expect(analysis.extrema.single.y, closeTo(-1e-24, 1e-35));
      expect(EduLiveEquationEvaluator.formatNumber(-1e-12), '-1e-12');
      expect(EduLiveEquationEvaluator.formatNumber(-0.0), '0');
    });

    test('splits discontinuities/asymptotes cleanly for 1/x without reporting spurious roots', () {
      for (final sampleCount in <int>[320, 321]) {
        final invSpec = EduLiveEquationSpec.fromFormula('1/x', xMin: -5, xMax: 5, yMin: -5, yMax: 5)!;
        final analysis = EduLiveEquationEvaluator.analyze(invSpec, sampleCount: sampleCount);
        expect(analysis.isValid, isTrue);
        expect(analysis.segments.length, 2, reason: 'sampleCount=$sampleCount should split 1/x into 2 branches');
        expect(analysis.segments.first.points.every((p) => p.x < 0), isTrue);
        expect(analysis.segments.last.points.every((p) => p.x > 0), isTrue);
        expect(analysis.roots, isEmpty, reason: 'pole at x=0 must never be reported as a root');
      }

      // Shifted irrational pole never coincides with grid or midpoint.
      const shiftedPole = EduLiveEquationSpec(
        title: 'shifted pole',
        expression: '1/(x - 0.1234567)',
        xMin: -4.0,
        xMax: 4.0,
        yMin: -5.0,
        yMax: 5.0,
        integralRange: (-1.0, 1.0),
      );
      final shiftedAnalysis = EduLiveEquationEvaluator.analyze(shiftedPole);
      expect(shiftedAnalysis.segments.length, 2);
      expect(shiftedAnalysis.roots, isEmpty);
      expect(shiftedAnalysis.integral, isNotNull);
      expect(shiftedAnalysis.integral!.value, isNull);
    });

    test('handles unparseable expressions gracefully without throwing', () {
      const invalid = EduLiveEquationSpec(title: 'bad', expression: '2 + *');
      final analysis = EduLiveEquationEvaluator.analyze(invalid);
      expect(analysis.isValid, isFalse);
      expect(analysis.errorMessage, isNotNull);
      expect(analysis.segments, isEmpty);
      expect(analysis.roots, isEmpty);
    });

    test('computes accurate derivative, tangent line, extrema, definite integral, and interpolated formula', () {
      // y = 2*x^2 - 3*x + 1
      final spec = EduLiveEquationSpec.quadraticPreset
          .withParamValue('a', 2.0)
          .withParamValue('b', -3.0)
          .withParamValue('c', 1.0)
          .withProbeX(2.0)
          .copyWith(integralRange: (0.0, 3.0));

      final analysis = EduLiveEquationEvaluator.analyze(spec);
      expect(analysis.isValid, isTrue);
      expect(analysis.interpolatedFormula, 'y = 2.0x² - 3.0x + 1.0');

      // f(2) = 8 - 6 + 1 = 3, f'(2) = 4*2 - 3 = 5, tangent at x=3 is 3 + 5*(1) = 8
      expect(analysis.probe.y, closeTo(3.0, 1e-12));
      expect(analysis.probe.derivative, closeTo(5.0, 1e-12));
      expect(analysis.probe.evalTangent(3.0), closeTo(8.0, 1e-12));

      // Local minimum at vertex x = 3/4 = 0.75, y = -1/8 = -0.125
      expect(analysis.extrema.length, 1);
      expect(analysis.extrema.first.kind, EduExtremumKind.localMin);
      expect(analysis.extrema.first.x, closeTo(0.75, 1e-5));
      expect(analysis.extrema.first.y, closeTo(-0.125, 1e-5));

      // Integral of (2x^2 - 3x + 1) from 0 to 3 = [2/3 x^3 - 3/2 x^2 + x]_0^3 = 18 - 13.5 + 3 = 7.5
      expect(analysis.integral, isNotNull);
      expect(analysis.integral!.value, closeTo(7.5, 1e-6));

      // Definite integral of sin(x) from 0 to pi = 2.0
      final sinAnalysis = EduLiveEquationEvaluator.analyze(
        const EduLiveEquationSpec(
          title: 'sin',
          expression: 'sin(x)',
          xMin: -4.0,
          xMax: 4.0,
          yMin: -2.0,
          yMax: 2.0,
          integralRange: (0.0, math.pi),
        ),
      );
      expect(sinAnalysis.integral!.value, closeTo(2.0, 1e-6));
    });

    test('curated presets all parse and evaluate cleanly', () {
      for (final preset in EduLiveEquationSpec.curatedPresets) {
        final analysis = EduLiveEquationEvaluator.analyze(preset);
        expect(analysis.isValid, isTrue, reason: preset.title);
        expect(analysis.segments, isNotEmpty, reason: preset.title);
        expect(analysis.probe.isDefined, isTrue, reason: preset.title);
      }
    });
  });

  group('EduLiveEquationWidget direct manipulation & responsive layout', () {
    testWidgets('repeated inline parameters scrub together from either occurrence', (tester) async {
      Map<String, double>? lastParams;
      await tester.pumpWidget(
        _wrapLiveEquation(
          EduLiveEquationWidget(
            spec: EduLiveEquationSpec.fromFormula('y = a*x+a')!,
            onParamsChanged: (params) => lastParams = params,
          ),
          width: 480,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('a=1.0'), findsNWidgets(2));

      await tester.drag(find.text('a=1.0').last, const Offset(48, 0));
      await tester.pumpAndSettle();
      final value = lastParams!['a']!;
      expect(value, greaterThan(1));
      expect(find.text('a=$value'), findsNWidgets(2));

      await tester.drag(find.text('a=$value').first, const Offset(-48, 0));
      await tester.pumpAndSettle();
      expect(lastParams!['a'], lessThan(value));
      expect(find.text('a=${lastParams!['a']}'), findsNWidgets(2));
    });

    testWidgets('renders live equation & graph, horizontal scrub-pill drag updates params and notifies callback', (
      tester,
    ) async {
      Map<String, double>? lastParams;
      final locks = <bool>[];

      await tester.pumpWidget(
        _wrapLiveEquation(
          EduLiveEquationWidget(
            spec: EduLiveEquationSpec.studioDefault(),
            onParamsChanged: (params) => lastParams = params,
          ),
          width: 480,
          onLockChanged: locks.add,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('live-eq-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-eq-graph')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-eq-pill-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-eq-invariants')), findsOneWidget);
      expect(find.textContaining('a=1.0'), findsOneWidget);

      // Drag parameter `a` horizontally to the right to increase its value.
      await tester.drag(find.byKey(const ValueKey('live-eq-pill-a')), const Offset(48, 0));
      await tester.pumpAndSettle();

      expect(lastParams, isNotNull);
      expect(lastParams!['a'], greaterThan(1.0));
      // EduBoardInteractiveZone should have locked and released canvas panning.
      expect(locks, contains(true));
      expect(locks.last, isFalse);
    });

    testWidgets('double-tap on scrub-pill resets parameter to default; tap opens fine-adjust bar', (tester) async {
      Map<String, double>? lastParams;

      await tester.pumpWidget(
        _wrapLiveEquation(
          EduLiveEquationWidget(
            spec: EduLiveEquationSpec.quadraticPreset,
            onParamsChanged: (params) => lastParams = params,
          ),
          width: 480,
        ),
      );
      await tester.pumpAndSettle();

      final pillFinder = find.byKey(const ValueKey('live-eq-pill-a'));
      // Drag `a` away from default (1.0).
      await tester.drag(pillFinder, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(lastParams!['a'], greaterThan(1.0));

      // Double-tap resets `a` directly back to default 1.0.
      final center = tester.getCenter(pillFinder);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      expect(lastParams!['a'], equals(1.0));

      // Single tap opens precision fine-adjust slider & nudge controls
      // (advance past kDoubleTapTimeout so TapGestureRecognizer wins the arena).
      await tester.tap(pillFinder);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-eq-fine-slider-a')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('live-eq-fine-inc-a')));
      await tester.pumpAndSettle();
      expect(lastParams!['a'], closeTo(1.1, 1e-9));

      // Reset button restores modified params cleanly.
      await tester.tap(find.byKey(const ValueKey('live-eq-reset')));
      await tester.pumpAndSettle();
      expect(lastParams!['a'], closeTo(1.0, 1e-9));
    });

    testWidgets('probe and slope display small nonzero values', (tester) async {
      final spec = EduLiveEquationSpec.fromFormula('y = 0.001*x', probeX: 1)!;
      await tester.pumpWidget(_wrapLiveEquation(EduLiveEquationWidget(spec: spec), width: 480));

      expect(find.text("斜率 f'(1) 0.001", findRichText: true), findsOneWidget);
      expect(find.text('探针 (1, 0.001)', findRichText: true), findsOneWidget);
    });

    testWidgets('readouts show 1e-12 for both value and slope and list both close roots', (tester) async {
      final line = EduLiveEquationSpec.fromFormula('0.000000000001*x', probeX: 1)!;
      await tester.pumpWidget(_wrapLiveEquation(EduLiveEquationWidget(spec: line), width: 480));
      expect(find.text("斜率 f'(1) 1e-12", findRichText: true), findsOneWidget);
      expect(find.text('探针 (1, 1e-12)', findRichText: true), findsOneWidget);

      final pair = EduLiveEquationSpec.fromFormula('x²-0.000001')!;
      await tester.pumpWidget(_wrapLiveEquation(EduLiveEquationWidget(spec: pair), width: 480));
      expect(find.text('零点 -0.001, 0.001', findRichText: true), findsOneWidget);
    });

    testWidgets('dragging on curve graph moves tangent probe and updates (x, f(x), f\'(x)) readout', (tester) async {
      double? latestProbeX;

      await tester.pumpWidget(
        _wrapLiveEquation(
          EduLiveEquationWidget(spec: EduLiveEquationSpec.quadraticPreset, onProbeChanged: (x) => latestProbeX = x),
          width: 480,
        ),
      );
      await tester.pumpAndSettle();

      final graphFinder = find.byKey(const ValueKey('live-eq-graph'));
      final rect = tester.getRect(graphFinder);
      // Drag near the right half of the plot to move probeX cleanly.
      await tester.dragFrom(Offset(rect.left + rect.width * 0.4, rect.center.dy), const Offset(90, 0));
      await tester.pumpAndSettle();

      expect(latestProbeX, isNotNull);
      expect(latestProbeX!, isNot(closeTo(EduLiveEquationSpec.quadraticPreset.probeX, 0.05)));

      // Readout strip updates to reflect the new probe x coordinate.
      final xStr = EduLiveEquationEvaluator.formatNumber(latestProbeX!);
      expect(find.textContaining("f'($xStr)", findRichText: true), findsOneWidget);
    });

    testWidgets('preset switcher switches live equation cleanly and preserves presets list', (tester) async {
      EduLiveEquationSpec? activeSpec;

      await tester.pumpWidget(
        _wrapLiveEquation(
          EduLiveEquationWidget(spec: EduLiveEquationSpec.studioDefault(), onSpecChanged: (s) => activeSpec = s),
          width: 520,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('live-eq-preset-1')));
      await tester.pumpAndSettle();

      expect(activeSpec, isNotNull);
      expect(activeSpec!.title, EduLiveEquationSpec.dampedOscillationPreset.title);
      expect(activeSpec!.presets.length, EduLiveEquationSpec.curatedPresets.length);
      expect(find.byKey(const ValueKey('live-eq-pill-w')), findsOneWidget);

      // Integral shading toggle responds without error.
      await tester.tap(find.byKey(const ValueKey('live-eq-integral-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders with zero overflow across 360px, 768px, and 1280px in light & dark themes', (tester) async {
      for (final dark in <bool>[false, true]) {
        for (final width in <double>[360, 768, 1280]) {
          tester.view.physicalSize = Size(math.max(width + 40, 600), 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            _wrapLiveEquation(
              EduLiveEquationWidget(spec: EduLiveEquationSpec.studioDefault()),
              dark: dark,
              width: width,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: 'dark=$dark width=$width');
        }
      }
    });
  });
}
