import 'dart:math' as math;

import 'package:dsh_app/board/edu_lab_calculus_spec.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_calculus.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapLab(
  Widget child, {
  bool dark = false,
  double width = 360,
  ValueChanged<bool>? onLockChanged,
}) {
  Widget body = SizedBox(
    width: width,
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: child,
      ),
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
  group('EduMathExpr parser & evaluator', () {
    test('evaluates polynomials, unary precedence, right-assoc power, implicit mul, constants & functions', () {
      expect(EduMathExpr.tryParse('x^3 - 3*x')!.eval(2), closeTo(2.0, 1e-12));
      expect(EduMathExpr.tryParse('2x^2 - 3x + 1')!.eval(3), closeTo(10.0, 1e-12));
      expect(EduMathExpr.tryParse('-x^2')!.eval(2), closeTo(-4.0, 1e-12));
      expect(EduMathExpr.tryParse('(-x)^2')!.eval(2), closeTo(4.0, 1e-12));
      expect(EduMathExpr.tryParse('2^3^2')!.eval(0), closeTo(512.0, 1e-12));
      expect(EduMathExpr.tryParse('sin(pi*x)')!.eval(0.5), closeTo(1.0, 1e-12));
      expect(EduMathExpr.tryParse('cos(x)')!.eval(math.pi), closeTo(-1.0, 1e-12));
      expect(EduMathExpr.tryParse('tan(x)')!.eval(math.pi / 4), closeTo(1.0, 1e-12));
      expect(EduMathExpr.tryParse('exp(x)')!.eval(1), closeTo(math.e, 1e-12));
      expect(EduMathExpr.tryParse('e^(-x)')!.eval(1), closeTo(1 / math.e, 1e-12));
      expect(EduMathExpr.tryParse('ln(e^x)')!.eval(2.5), closeTo(2.5, 1e-12));
      expect(EduMathExpr.tryParse('sqrt(x^2 + 9)')!.eval(4), closeTo(5.0, 1e-12));
      expect(EduMathExpr.tryParse('abs(x - 3)')!.eval(1), closeTo(2.0, 1e-12));
      expect(EduMathExpr.tryParse('1/(1+x^2)')!.eval(1), closeTo(0.5, 1e-12));
    });

    test('handles invalid syntax and domain singularities cleanly without throwing', () {
      expect(EduMathExpr.tryParse(''), isNull);
      expect(EduMathExpr.tryParse('sin('), isNull);
      expect(EduMathExpr.tryParse('unknown_fn(x)'), isNull);
      expect(EduMathExpr.tryParse('1/x')!.eval(0).isNaN, isTrue);
      expect(EduMathExpr.tryParse('ln(x)')!.eval(-1).isNaN, isTrue);
      expect(EduMathExpr.tryParse('sqrt(x)')!.eval(-4).isNaN, isTrue);
    });
  });

  group('EduLabExprCalculusSpec math & parsing', () {
    test('parses expr_calculus, taylor, and calculus specs and rejects invalid input', () {
      final taylorSpec = EduLabExprCalculusSpec.tryParse({
        'type': 'taylor',
        'expr': 'sin(x)',
        'x0': 0,
        'order': 5,
      });
      expect(taylorSpec, isNotNull);
      expect(taylorSpec!.mode, EduCalculusMode.taylor);
      expect(taylorSpec.taylorOrder, 5);

      final calcSpec = EduLabExprCalculusSpec.tryParse({
        'type': 'expr_calculus',
        'expr': 'x^3 - 3*x',
        'mode': 'tangent',
        'at': 0,
        'goalPrompt': '拖动切点找到斜率为 0 的驻点',
        'goalTargetX': 1.0,
        'goalTolerance': 0.15,
      });
      expect(calcSpec, isNotNull);
      expect(calcSpec!.goalTargetX, 1.0);
      expect(calcSpec.isGoalSatisfied(1.05), isTrue);
      expect(calcSpec.isGoalSatisfied(0.5), isFalse);
      expect(calcSpec.resolvedGoalSuccessText, '找到驻点！');

      expect(EduLabExprCalculusSpec.tryParse({'type': 'calculus', 'expr': 'exp(x)'}), isNotNull);
      expect(EduLabExprCalculusSpec.tryParse({'type': 'other', 'expr': 'sin(x)'}), isNull);
      expect(EduLabExprCalculusSpec.tryParse({'type': 'expr_calculus', 'expr': '???'}), isNull);
    });

    test('computes exact Taylor coefficients & converging polynomials for sin(x), exp(x), and 1/(1+x^2)', () {
      final sinSpec = EduLabExprCalculusSpec(expr: 'sin(x)', mode: EduCalculusMode.taylor, at: 0, taylorOrder: 5);
      final sinCoeffs = sinSpec.taylorCoefficients(center: 0, order: 5);
      expect(sinCoeffs, hasLength(6));
      expect(sinCoeffs[0], closeTo(0.0, 1e-12));
      expect(sinCoeffs[1], closeTo(1.0, 1e-12));
      expect(sinCoeffs[2], closeTo(0.0, 1e-12));
      expect(sinCoeffs[3], closeTo(-1.0 / 6.0, 1e-12));
      expect(sinCoeffs[4], closeTo(0.0, 1e-12));
      expect(sinCoeffs[5], closeTo(1.0 / 120.0, 1e-12));

      final err1 = (sinSpec.evalTaylor(1.0, center: 0, order: 1) - math.sin(1.0)).abs();
      final err5 = (sinSpec.evalTaylor(1.0, center: 0, order: 5) - math.sin(1.0)).abs();
      expect(err5, lessThan(err1));
      expect(err5, lessThan(2e-4));

      final expSpec = EduLabExprCalculusSpec(expr: 'exp(x)', mode: EduCalculusMode.taylor, at: 0, taylorOrder: 6);
      final expCoeffs = expSpec.taylorCoefficients(center: 0, order: 6);
      expect(expCoeffs[0], closeTo(1.0, 1e-12));
      expect(expCoeffs[1], closeTo(1.0, 1e-12));
      expect(expCoeffs[2], closeTo(0.5, 1e-12));
      expect(expCoeffs[3], closeTo(1.0 / 6.0, 1e-12));
      expect(expCoeffs[4], closeTo(1.0 / 24.0, 1e-12));
      expect(expCoeffs[5], closeTo(1.0 / 120.0, 1e-12));
      expect(expCoeffs[6], closeTo(1.0 / 720.0, 1e-12));
      expect((expSpec.evalTaylor(1.0, center: 0, order: 6) - math.e).abs(), lessThan(3e-4));

      final rationalSpec = EduLabExprCalculusSpec(expr: '1/(1+x^2)', at: 0, taylorOrder: 6);
      final ratCoeffs = rationalSpec.taylorCoefficients(center: 0, order: 6);
      expect(ratCoeffs[0], closeTo(1.0, 1e-12));
      expect(ratCoeffs[1], closeTo(0.0, 1e-12));
      expect(ratCoeffs[2], closeTo(-1.0, 1e-12));
      expect(ratCoeffs[4], closeTo(1.0, 1e-12));
      expect(ratCoeffs[6], closeTo(-1.0, 1e-12));
    });

    test('computes derivatives and Riemann sums accurately', () {
      final cubic = EduLabExprCalculusSpec(expr: 'x^3 - 3*x');
      expect(cubic.evalSlope(1.0), closeTo(0.0, 1e-12));
      expect(cubic.evalSlope(-1.0), closeTo(0.0, 1e-12));
      expect(cubic.evalSlope(2.0), closeTo(9.0, 1e-12));
      expect(cubic.derivativeAt(2.0, order: 2), closeTo(12.0, 1e-12));

      final sinSpec = EduLabExprCalculusSpec(expr: 'sin(x)', lower: 0, upper: math.pi);
      expect(sinSpec.referenceIntegral(), closeTo(2.0, 1e-8));
      final r4 = sinSpec.riemannSum(divisions: 4, rule: EduRiemannRule.mid);
      final r32 = sinSpec.riemannSum(divisions: 32, rule: EduRiemannRule.mid);
      expect((r32 - 2.0).abs(), lessThan((r4 - 2.0).abs()));
      expect((r32 - 2.0).abs(), lessThan(1e-3));
    });
  });

  group('EduLabSignalWaveSpec math & parsing', () {
    test('parses signal_wave, fourier, sampling, and convolution types', () {
      final f = EduLabSignalWaveSpec.tryParse({'type': 'fourier', 'waveform': 'sawtooth', 'n': 9});
      expect(f, isNotNull);
      expect(f!.mode, EduSignalWaveMode.fourier);
      expect(f.waveform, EduFourierWaveform.sawtooth);
      expect(f.harmonics, 9);

      final s = EduLabSignalWaveSpec.tryParse({'type': 'sampling', 'fSignal': 3, 'fSample': 4});
      expect(s, isNotNull);
      expect(s!.mode, EduSignalWaveMode.sampling);
      expect(s.isAliased(), isTrue);

      final c = EduLabSignalWaveSpec.tryParse({'type': 'convolution', 'kernelA': 'rect', 'kernelB': 'triangle'});
      expect(c, isNotNull);
      expect(c!.mode, EduSignalWaveMode.convolution);
      expect(c.kernelB, EduPulseShape.triangle);

      expect(EduLabSignalWaveSpec.tryParse({'type': 'signal_wave', 'mode': 'sampling'}), isNotNull);
      expect(EduLabSignalWaveSpec.tryParse({'type': 'unknown'}), isNull);
    });

    test('Fourier partial sums converge across square, sawtooth, and triangle waves', () {
      const spec = EduLabSignalWaveSpec(mode: EduSignalWaveMode.fourier);
      for (final form in EduFourierWaveform.values) {
        final rms1 = spec.fourierRmsError(n: 1, form: form);
        final rms15 = spec.fourierRmsError(n: 15, form: form);
        expect(rms15, lessThan(rms1));
      }
      // Triangle wave converges monotonically toward 1.0 at t = pi/2 (exact 15-term sum ≈ 0.9865).
      final tri15 = spec.fourierSum(math.pi / 2, n: 15, form: EduFourierWaveform.triangle);
      expect(tri15, closeTo(1.0, 0.02));
      expect(tri15, greaterThan(spec.fourierSum(math.pi / 2, n: 1, form: EduFourierWaveform.triangle)));
      // Square wave at t = pi/2 exhibits classic ~9% overshoot/oscillation around 1.0.
      expect(spec.fourierSum(math.pi / 2, n: 15, form: EduFourierWaveform.square), closeTo(1.0, 0.05));
    });

    test('detects Nyquist aliasing and matches aliased wave identically at all sample points', () {
      const aliased = EduLabSignalWaveSpec(
        mode: EduSignalWaveMode.sampling,
        signalFreq: 3.0,
        sampleRate: 4.0,
      );
      expect(aliased.nyquistRate(), closeTo(6.0, 1e-12));
      expect(aliased.isAliased(), isTrue);
      expect(aliased.aliasedFrequency(), closeTo(1.0, 1e-12));

      // Every sample timestamp t_k = k / f_s must coincide on both original and aliased wave!
      for (final tk in aliased.sampleTimes(duration: 1.0)) {
        expect(aliased.evalAliasedSignal(tk), closeTo(aliased.evalSignal(tk), 1e-9));
      }

      expect(aliased.isAliased(fSignal: 3.0, fSample: 6.0), isFalse);
      expect(aliased.aliasedFrequency(fSignal: 3.0, fSample: 6.0), closeTo(3.0, 1e-12));
      expect(aliased.isAliased(fSignal: 3.0, fSample: 8.0), isFalse);
    });

    test('computes exact convolution overlap areas for rect, triangle, and expDecay pulses', () {
      const rectConv = EduLabSignalWaveSpec(
        mode: EduSignalWaveMode.convolution,
        kernelA: EduPulseShape.rect,
        kernelB: EduPulseShape.rect,
        pulseWidthA: 2.0,
        pulseWidthB: 2.0,
      );
      expect(rectConv.convolutionAt(0.0), closeTo(2.0, 1e-9));
      expect(rectConv.convolutionAt(1.0), closeTo(1.0, 1e-9));
      expect(rectConv.convolutionAt(-1.0), closeTo(1.0, 1e-9));
      expect(rectConv.convolutionAt(2.0), closeTo(0.0, 1e-9));
      expect(rectConv.convolutionAt(3.5), closeTo(0.0, 1e-9));

      // Triangle(width=2, area=1) * Rect(width=2) at tau=0 equals full area of triangle = 1.0.
      expect(rectConv.convolutionAt(0.0, shapeB: EduPulseShape.triangle), closeTo(1.0, 1e-6));
      // Exp decay convolution stays positive on overlap.
      expect(rectConv.convolutionAt(1.0, shapeB: EduPulseShape.expDecay), greaterThan(0.3));
    });
  });

  group('ExprCalculusLabWidget rendering & interactive discovery', () {
    testWidgets('renders cleanly on light & dark themes at narrow width with zero overflow', (tester) async {
      final spec = EduLabExprCalculusSpec(
        expr: 'sin(x)',
        mode: EduCalculusMode.taylor,
        at: 0.0,
        taylorOrder: 3,
      );

      for (final dark in [false, true]) {
        await tester.pumpWidget(_wrapLab(ExprCalculusLabWidget(spec: spec), dark: dark, width: 320));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('泰勒展开'), findsOneWidget);
        expect(find.text('阶数 n = 3'), findsOneWidget);
      }

      // Discontinuous asymptote function tan(x) renders cleanly without NaN/crash.
      final tanSpec = EduLabExprCalculusSpec(expr: 'tan(x)', mode: EduCalculusMode.tangent, xMin: -3, xMax: 3, at: 0.5);
      await tester.pumpWidget(_wrapLab(ExprCalculusLabWidget(spec: tanSpec), dark: true, width: 320));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('long Taylor polynomials wrap inside a narrow readout', (tester) async {
      final spec = EduLabExprCalculusSpec(expr: 'exp(x)', mode: EduCalculusMode.taylor, at: 1, taylorOrder: 6);
      await tester.pumpWidget(_wrapLab(ExprCalculusLabWidget(spec: spec), width: 320));
      await tester.pumpAndSettle();
      final chip = find.byKey(const ValueKey('lab-readout-P_6(x)'));
      final text = find.descendant(of: chip, matching: find.byType(RichText));
      expect(tester.getSize(text).height, greaterThan(24));
      expect(tester.takeException(), isNull);
    });

    testWidgets('switches modes, adjusts Taylor order slider, hits discovery goal & fires onInteractionReport',
        (tester) async {
      final reports = <String>[];
      final lockEvents = <bool>[];
      final spec = EduLabExprCalculusSpec(
        expr: 'x^3 - 3*x',
        mode: EduCalculusMode.tangent,
        xMin: -3.0,
        xMax: 3.0,
        at: 0.0,
        goalPrompt: '拖动切点找到斜率为 0 的驻点',
        goalTargetX: 1.0,
        goalTolerance: 0.2,
      );

      await tester.pumpWidget(
        _wrapLab(
          ExprCalculusLabWidget(
            spec: spec,
            onInteractionReport: reports.add,
          ),
          width: 360,
          onLockChanged: lockEvents.add,
        ),
      );
      await tester.pumpAndSettle();

      // Initially not achieved
      expect(find.textContaining('探索目标：拖动切点找到斜率为 0 的驻点'), findsOneWidget);
      expect(find.textContaining('✓ 找到驻点！'), findsNothing);

      // Tap graph at x = 1.0 (frac = (1 - (-3)) / 6 = 2/3 of plot width inside padding [32, width-16])
      final graphFinder = find.byKey(const ValueKey('calc-graph-area'));
      final graphRect = tester.getRect(graphFinder);
      final plotW = graphRect.width - 32.0 - 16.0;
      final targetTap = Offset(graphRect.left + 32.0 + plotW * (4.0 / 6.0), graphRect.center.dy);
      await tester.tapAt(targetTap);
      await tester.pumpAndSettle();

      // Discovery goal badge flips to achieved and fires onInteractionReport!
      expect(find.textContaining('✓ 找到驻点！'), findsOneWidget);
      expect(reports.any((r) => r.contains('找到驻点')), isTrue);
      // Gesture lock engaged and released cleanly via EduBoardInteractiveZone.
      expect(lockEvents, contains(true));
      expect(lockEvents.last, isFalse);

      // Toggle secant comparison
      await tester.tap(find.byKey(const ValueKey('calc-secant-toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('割线'), findsWidgets);

      // Switch to Taylor mode & drag order slider
      await tester.tap(find.byKey(const ValueKey('calc-mode-taylor')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-taylor-slider')), findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('calc-taylor-slider')), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('泰勒展开')), isTrue);

      // Switch to Integral mode & adjust divisions slider
      await tester.tap(find.byKey(const ValueKey('calc-mode-integral')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-divisions-slider')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('calc-riemann-left')));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('左黎曼和')), isTrue);

      expect(tester.takeException(), isNull);
    });
  });

  group('SignalWaveLabWidget rendering & interactive controls', () {
    testWidgets('renders cleanly across light & dark themes at narrow width with zero overflow', (tester) async {
      const spec = EduLabSignalWaveSpec(
        mode: EduSignalWaveMode.sampling,
        signalFreq: 3.0,
        sampleRate: 4.0,
      );

      for (final dark in [false, true]) {
        await tester.pumpWidget(_wrapLab(const SignalWaveLabWidget(spec: spec), dark: dark, width: 320));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('混叠预警'), findsOneWidget);
      }
    });

    testWidgets('drives Fourier harmonics, resolves Nyquist aliasing warning, and slides convolution', (tester) async {
      final reports = <String>[];
      const spec = EduLabSignalWaveSpec(
        mode: EduSignalWaveMode.sampling,
        signalFreq: 3.0,
        sampleRate: 4.0,
      );

      await tester.pumpWidget(
        _wrapLab(
          SignalWaveLabWidget(spec: spec, onInteractionReport: reports.add),
          width: 360,
        ),
      );
      await tester.pumpAndSettle();

      // Starts aliased (f_s=4 < 2*3=6)
      expect(find.textContaining('混叠预警'), findsOneWidget);

      // Drag sampling rate slider far right to exceed Nyquist rate (>= 6 Hz)
      await tester.drag(find.byKey(const ValueKey('wave-fsample-slider')), const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('✓ 满足奈奎斯特条件'), findsOneWidget);
      expect(reports.any((r) => r.contains('奈奎斯特')), isTrue);

      // Switch to Fourier mode, pick sawtooth, drag harmonics slider
      await tester.tap(find.byKey(const ValueKey('wave-mode-fourier')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wave-form-sawtooth')));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(const ValueKey('wave-harmonics-slider')), const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('傅里叶合成')), isTrue);

      // Switch to Convolution mode & drag both slider and viewport directly
      await tester.tap(find.byKey(const ValueKey('wave-mode-convolution')));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(const ValueKey('wave-tau-slider')), const Offset(60, 0));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(const ValueKey('wave-viewport')), const Offset(-45, 0));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('滑动卷积')), isTrue);

      // Reset button appears and resets cleanly
      final resetBtn = find.byKey(const ValueKey('lab-reset-btn'));
      expect(resetBtn, findsOneWidget);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('混叠预警'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('Fourier chips keep their row height with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const spec = EduLabSignalWaveSpec();
      await tester.pumpWidget(_wrapLab(const SignalWaveLabWidget(spec: spec), width: 348));
      await tester.pumpAndSettle();
      final lab = find.byType(SignalWaveLabWidget);
      final height = tester.getSize(lab).height;
      await tester.tap(find.byKey(const ValueKey('wave-form-triangle')));
      await tester.pumpAndSettle();
      final slider = find.byKey(const ValueKey('wave-harmonics-slider'));
      tester.widget<Slider>(slider).onChanged!(15);
      await tester.pumpAndSettle();
      expect(tester.getSize(lab).height, closeTo(height, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fourier synthesis keeps zero vertical jitter and single-row readouts across N=1..15', (tester) async {
      // Standard whiteboard card inner width (380dp column - 32dp card padding = 348dp).
      const spec = EduLabSignalWaveSpec(
        mode: EduSignalWaveMode.fourier,
        waveform: EduFourierWaveform.square,
        harmonics: 5,
      );

      await tester.pumpWidget(
        _wrapLab(const SignalWaveLabWidget(spec: spec), dark: true, width: 348),
      );
      await tester.pumpAndSettle();

      // Default state hides reset button semantically and by key, while reserving its height.
      expect(find.byKey(const ValueKey('lab-reset-btn')), findsNothing);
      final baseRect = tester.getRect(find.byType(SignalWaveLabWidget));
      final baseRmsRect = tester.getRect(find.byKey(const ValueKey('lab-readout-RMS误差')));
      final baseWaveRect = tester.getRect(find.byKey(const ValueKey('lab-readout-波形')));
      expect(baseRmsRect.top, closeTo(baseWaveRect.top, 0.5));
      // Fixed 3-decimal RMS formatting (never trimmed to 0.2).
      expect(find.textContaining('0.200'), findsOneWidget);

      final sliderFinder = find.byKey(const ValueKey('wave-harmonics-slider'));

      for (final formKey in ['wave-form-square', 'wave-form-sawtooth', 'wave-form-triangle']) {
        await tester.tap(find.byKey(ValueKey(formKey)));
        await tester.pumpAndSettle();
        for (var n = 1; n <= 15; n++) {
          tester.widget<Slider>(sliderFinder).onChanged!(n.toDouble());
          await tester.pumpAndSettle();
          expect(tester.widget<Slider>(sliderFinder).value, n);

          final curRect = tester.getRect(find.byType(SignalWaveLabWidget));
          final curWaveRect = tester.getRect(find.byKey(const ValueKey('lab-readout-波形')));
          final curRmsRect = tester.getRect(find.byKey(const ValueKey('lab-readout-RMS误差')));
          expect(
            curRect.height,
            closeTo(baseRect.height, 0.5),
            reason: 'Height jumped for $formKey at N=$n',
          );
          expect(
            curRmsRect.top,
            closeTo(curWaveRect.top, 0.5),
            reason: 'RMS readout wrapped to second line for $formKey at N=$n',
          );
        }
      }

      await tester.drag(sliderFinder, const Offset(-140, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(sliderFinder).value, lessThan(15));
      // Reset button is visible and returns cleanly to default without height shift.
      expect(find.byKey(const ValueKey('lab-reset-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lab-reset-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lab-reset-btn')), findsNothing);
      expect(tester.widget<Slider>(sliderFinder).value, 5);
      expect(tester.getRect(find.byType(SignalWaveLabWidget)).height, closeTo(baseRect.height, 0.5));
      expect(tester.takeException(), isNull);
    });
  });
}
