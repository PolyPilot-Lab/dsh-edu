import 'dart:math' as math;

import 'package:dsh_app/board/edu_math_expr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EduMathExpr parsing, LaTeX, Unicode, and evaluation', () {
    test('parses LaTeX fractions, trig, and implicit multiplication', () {
      final expr = EduMathExpr.parse(r'\frac{1}{2}x^2 + 3\sin(2x)');
      expect(expr, isNotNull);
      expect(expr!.variables, equals({'x'}));

      for (final x in <double>[-2.5, 0.0, 0.75, 1.8]) {
        final expected = 0.5 * x * x + 3.0 * math.sin(2.0 * x);
        expect(expr.eval({'x': x}), closeTo(expected, 1e-12));
      }
    });

    test('handles full-width Unicode cleanup and math symbols', () {
      final e1 = EduMathExpr.parse('２ｘ＋３（ｘ－１）');
      expect(e1, isNotNull);
      expect(e1!.eval({'x': 4}), closeTo(17.0, 1e-12));

      final e2 = EduMathExpr.parse('１２÷３２');
      expect(e2, isNotNull);
      expect(e2!.eval(), closeTo(0.375, 1e-12));

      final e3 = EduMathExpr.parse('２πｘ');
      expect(e3, isNotNull);
      expect(e3!.variables, equals({'x'}));
      expect(e3.eval({'x': 1.5}), closeTo(3.0 * math.pi, 1e-12));

      final e4 = EduMathExpr.parse('x² + 2x³ - 4x⁻¹');
      expect(e4, isNotNull);
      expect(e4!.eval({'x': 2}), closeTo(4.0 + 16.0 - 2.0, 1e-12));

      final e5 = EduMathExpr.parse('2√(x+1) + √9');
      expect(e5, isNotNull);
      expect(e5!.eval({'x': 3}), closeTo(7.0, 1e-12));
    });

    test('handles implicit multiplication forms and operator precedence', () {
      expect(EduMathExpr.parse('2x')!.eval({'x': 3}), closeTo(6.0, 1e-12));
      expect(EduMathExpr.parse('3(x+1)')!.eval({'x': 4}), closeTo(15.0, 1e-12));
      expect(EduMathExpr.parse('2sin(x)')!.eval({'x': math.pi / 6}), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse('(x+1)(x-1)')!.eval({'x': 5}), closeTo(24.0, 1e-12));
      expect(EduMathExpr.parse('(x+1)2')!.eval({'x': 3}), closeTo(8.0, 1e-12));
      expect(EduMathExpr.parse('x(x+1)')!.eval({'x': 4}), closeTo(20.0, 1e-12));
      expect(EduMathExpr.parse('xsin(x)')!.eval({'x': math.pi / 2}), closeTo(math.pi / 2, 1e-12));
      expect(EduMathExpr.parse('2e^x')!.eval({'x': 1}), closeTo(2.0 * math.e, 1e-12));
      expect(EduMathExpr.parse('2e-1')!.eval(), closeTo(2.0 * math.e - 1.0, 1e-12));

      // Unary minus has lower precedence than power: -x^2 == -(x^2).
      expect(EduMathExpr.parse('-x^2')!.eval({'x': 3}), closeTo(-9.0, 1e-12));
      expect(EduMathExpr.parse('(-x)^2')!.eval({'x': 3}), closeTo(9.0, 1e-12));
      expect(EduMathExpr.parse('+2x - -3')!.eval({'x': 2}), closeTo(7.0, 1e-12));

      // Right-associative power and negative exponent.
      expect(EduMathExpr.parse('2^3^2')!.eval(), closeTo(512.0, 1e-12));
      expect(EduMathExpr.parse('2^-3')!.eval(), closeTo(0.125, 1e-12));
    });

    test('handles LaTeX shorthands, nested fractions, roots, trig powers, and bare args', () {
      expect(EduMathExpr.parse(r'$$\frac{\frac{1}{2} + \frac{1}{4}}{\sqrt{9}}$$')!.eval(), closeTo(0.25, 1e-12));
      expect(EduMathExpr.parse(r'\sqrt[3]{-8}')!.eval(), closeTo(-2.0, 1e-12));
      expect(EduMathExpr.parse(r'\sin^2(x) + \cos^2(x)')!.eval({'x': 1.23}), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse(r'\sin x \cos x')!.eval({'x': 0.6}), closeTo(math.sin(0.6) * math.cos(0.6), 1e-12));
      expect(EduMathExpr.parse(r'2\cdot\ln(e^3)')!.eval(), closeTo(6.0, 1e-12));
      expect(EduMathExpr.parse(r'\left(x + 1\right)\left(x - 1\right)')!.eval({'x': 3}), closeTo(8.0, 1e-12));
      expect(EduMathExpr.parse(r'\log_{2}(8) + \log10(1000)')!.eval(), closeTo(6.0, 1e-12));
      expect(EduMathExpr.parse(r'\frac12 x')!.eval({'x': 10}), closeTo(5.0, 1e-12));
    });

    test('evaluates all supported elementary functions and domain checks', () {
      expect(EduMathExpr.parse('sin(pi/2)')!.eval(), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse('cos(pi)')!.eval(), closeTo(-1.0, 1e-12));
      expect(EduMathExpr.parse('tan(pi/4)')!.eval(), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse('asin(0.5)')!.eval(), closeTo(math.pi / 6, 1e-12));
      expect(EduMathExpr.parse('acos(0.5)')!.eval(), closeTo(math.pi / 3, 1e-12));
      expect(EduMathExpr.parse('atan(1)')!.eval(), closeTo(math.pi / 4, 1e-12));
      expect(EduMathExpr.parse('sinh(0)')!.eval(), closeTo(0.0, 1e-12));
      expect(EduMathExpr.parse('sinh(0.000001)')!.eval(), closeTo(1e-6, 1e-18));
      expect(EduMathExpr.parse('sinh(1E-6)')!.eval(), closeTo(1e-6, 1e-18));
      expect(EduMathExpr.parse('cosh(0)')!.eval(), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse('tanh(100)')!.eval(), closeTo(1.0, 1e-12));
      expect(EduMathExpr.parse('tanh(-100)')!.eval(), closeTo(-1.0, 1e-12));
      expect(EduMathExpr.parse('exp(2)')!.eval(), closeTo(math.exp(2), 1e-12));
      expect(EduMathExpr.parse('ln(e^4)')!.eval(), closeTo(4.0, 1e-12));
      expect(EduMathExpr.parse('log(e^2)')!.eval(), closeTo(2.0, 1e-12));
      expect(EduMathExpr.parse('log10(100)')!.eval(), closeTo(2.0, 1e-12));
      expect(EduMathExpr.parse('sqrt(16)')!.eval(), closeTo(4.0, 1e-12));
      expect(EduMathExpr.parse('abs(-7.5)')!.eval(), closeTo(7.5, 1e-12));
      expect(EduMathExpr.parse('|x - 5|')!.eval({'x': 2}), closeTo(3.0, 1e-12));
      expect(EduMathExpr.parse('floor(2.9)')!.eval(), closeTo(2.0, 1e-12));
      expect(EduMathExpr.parse('ceil(2.1)')!.eval(), closeTo(3.0, 1e-12));

      // Out-of-domain / poles return null safely.
      expect(EduMathExpr.parse('1/x')!.eval({'x': 0}), isNull);
      expect(EduMathExpr.parse('ln(x)')!.eval({'x': 0}), isNull);
      expect(EduMathExpr.parse('ln(x)')!.eval({'x': -1}), isNull);
      expect(EduMathExpr.parse('sqrt(x)')!.eval({'x': -1}), isNull);
      expect(EduMathExpr.parse('asin(x)')!.eval({'x': 1.5}), isNull);
      expect(EduMathExpr.parse('tan(pi/2)')!.eval(), isNull);
      expect(EduMathExpr.parse('x + y')!.eval({'x': 1}), isNull);
    });

    test('tracks variables accurately and enforces DoS / stack-overflow guards', () {
      final multi = EduMathExpr.parse('a * x^2 + b * t + k * n + pi + e + x_1');
      expect(multi, isNotNull);
      expect(multi!.variables, equals({'a', 'x', 'b', 't', 'k', 'n', 'x_1'}));

      // Max input length (512 chars).
      final tooLong = 'x+${'1+' * 260}1';
      expect(tooLong.length, greaterThan(EduMathExpr.maxInputLength));
      expect(EduMathExpr.parse(tooLong), isNull);

      // Max AST depth (40).
      final deepParens = '${'(' * 45}x${')' * 45}';
      expect(EduMathExpr.parse(deepParens), isNull);

      final deepSin = '${'sin(' * 42}x${')' * 42}';
      expect(EduMathExpr.parse(deepSin), isNull);

      final deepPow = List<String>.filled(45, '2').join('^');
      expect(EduMathExpr.parse(deepPow), isNull);

      // Max AST nodes (256) with shallow balanced tree exceeding 256 nodes.
      String buildBalanced(int leaves) {
        if (leaves == 1) return '1';
        final half = leaves ~/ 2;
        return '(${buildBalanced(half)}+${buildBalanced(leaves - half)})';
      }

      // 130 leaves => 130 + 129 = 259 nodes > 256, within 512 chars? Let's verify.
      final manyNodes = List<String>.filled(130, '1').join('+');
      expect(manyNodes.length, lessThanOrEqualTo(EduMathExpr.maxInputLength));
      expect(EduMathExpr.parse(manyNodes), isNull);

      // Smaller valid nested expression stays allowed.
      final okNested = buildBalanced(16);
      expect(EduMathExpr.parse(okNested)?.eval(), closeTo(16.0, 1e-12));

      // Malformed / prose inputs return null safely without throwing.
      for (final bad in <String>[
        '',
        '   ',
        '2 +',
        '* 2',
        '((x + 1)',
        '(x + 1))',
        '()',
        'sin()',
        'sin',
        '2..3',
        '3.',
        '1 2',
        'x 2',
        'hello',
        'hello world',
        'foo(x)',
        r'\unknown{x}',
        r'\frac{1}',
        'y = 2x - 1',
      ]) {
        expect(EduMathExpr.parse(bad), isNull, reason: 'Expected null for "$bad"');
      }
    });
  });

  group('EduMathExpr calculus engine', () {
    test('derivativeAt and numericDerivativeAt achieve high accuracy', () {
      // x^3 -> 3x^2
      final cubic = EduMathExpr.parse('x^3')!;
      expect(cubic.derivativeAt(2.0), closeTo(12.0, 1e-12));
      expect(cubic.numericDerivativeAt(2.0), closeTo(12.0, 1e-10));
      expect(cubic.derivativeAt(0.0), closeTo(0.0, 1e-12));

      // sin(x) -> cos(x)
      final sinExpr = EduMathExpr.parse('sin(x)')!;
      expect(sinExpr.derivativeAt(0.7), closeTo(math.cos(0.7), 1e-12));
      expect(sinExpr.numericDerivativeAt(0.7), closeTo(math.cos(0.7), 1e-10));

      // exp(2x) -> 2*exp(2x)
      final exp2x = EduMathExpr.parse('exp(2x)')!;
      expect(exp2x.derivativeAt(0.5), closeTo(2.0 * math.exp(1.0), 1e-12));
      expect(exp2x.numericDerivativeAt(0.5), closeTo(2.0 * math.exp(1.0), 1e-10));

      // ln(x) -> 1/x
      final lnExpr = EduMathExpr.parse('ln(x)')!;
      expect(lnExpr.derivativeAt(2.5), closeTo(0.4, 1e-12));
      expect(lnExpr.numericDerivativeAt(2.5), closeTo(0.4, 1e-10));

      // Composite chain rule + custom variable t.
      final comp = EduMathExpr.parse('atan(2t) + sqrt(t^2 + 1)')!;
      const t0 = 1.5;
      final expectedComp = 2.0 / (1.0 + 4.0 * t0 * t0) + t0 / math.sqrt(t0 * t0 + 1.0);
      expect(comp.derivativeAt(t0, variable: 't'), closeTo(expectedComp, 1e-12));

      // Variable exponent x^x -> x^x * (ln(x) + 1).
      final xx = EduMathExpr.parse('x^x')!;
      expect(xx.derivativeAt(2.0), closeTo(4.0 * (math.log(2.0) + 1.0), 1e-12));
      expect(xx.numericDerivativeAt(2.0), closeTo(4.0 * (math.log(2.0) + 1.0), 1e-10));

      // Inverse trig and hyperbolic derivatives.
      expect(EduMathExpr.parse('asin(x)')!.derivativeAt(0.5), closeTo(1.0 / math.sqrt(0.75), 1e-12));
      expect(EduMathExpr.parse('acos(x)')!.derivativeAt(0.5), closeTo(-1.0 / math.sqrt(0.75), 1e-12));
      expect(EduMathExpr.parse('tan(x)')!.derivativeAt(0.6), closeTo(1.0 / (math.cos(0.6) * math.cos(0.6)), 1e-12));
      expect(
        EduMathExpr.parse('tanh(x)')!.derivativeAt(0.5),
        closeTo(1.0 - math.pow((math.exp(1.0) - 1.0) / (math.exp(1.0) + 1.0), 2), 1e-12),
      );

      // Smooth piecewise-like x*|x| is differentiable at 0 (f'(0) = 0), while |x| is not.
      expect(EduMathExpr.parse('x * abs(x)')!.derivativeAt(0.0), closeTo(0.0, 1e-9));

      // Non-differentiable corner / domain errors return null.
      expect(EduMathExpr.parse('abs(x)')!.derivativeAt(0.0), isNull);
      expect(EduMathExpr.parse('sqrt(x)')!.derivativeAt(0.0), isNull);
      expect(EduMathExpr.parse('ln(x)')!.derivativeAt(-1.0), isNull);
      expect(EduMathExpr.parse('1/x')!.derivativeAt(0.0), isNull);
    });

    test('nthDerivativeAt is accurate up to order 6', () {
      final exp2x = EduMathExpr.parse('exp(2x)')!;
      for (var k = 0; k <= 6; k++) {
        final expected = math.pow(2.0, k).toDouble() * math.exp(0.6);
        expect(exp2x.nthDerivativeAt(0.3, k), closeTo(expected, 1e-11), reason: 'order $k');
      }

      final lnExpr = EduMathExpr.parse('ln(x)')!;
      // d^k/dx^k ln(x) at x=2 is (-1)^(k-1) * (k-1)! / 2^k
      final expectedLn = <double>[
        math.log(2.0),
        1.0 / 2.0,
        -1.0 / 4.0,
        2.0 / 8.0,
        -6.0 / 16.0,
        24.0 / 32.0,
        -120.0 / 64.0,
      ];
      for (var k = 0; k <= 6; k++) {
        expect(lnExpr.nthDerivativeAt(2.0, k), closeTo(expectedLn[k], 1e-12), reason: 'ln order $k');
      }

      final cubic = EduMathExpr.parse('x^3')!;
      expect(cubic.nthDerivativeAt(0.0, 3), closeTo(6.0, 1e-12));
      expect(cubic.nthDerivativeAt(0.0, 4), closeTo(0.0, 1e-12));
      expect(cubic.nthDerivativeAt(1.0, -1), isNull);
    });

    test('taylorCoefficients and evalTaylor accurately expand sin(x), exp(x), cos(x), and ln(x)', () {
      final sinExpr = EduMathExpr.parse('sin(x)')!;
      final sinCoeffs = sinExpr.taylorCoefficients(0.0, 5)!;
      expect(sinCoeffs, hasLength(6));
      expect(sinCoeffs[0], closeTo(0.0, 1e-14));
      expect(sinCoeffs[1], closeTo(1.0, 1e-14));
      expect(sinCoeffs[2], closeTo(0.0, 1e-14));
      expect(sinCoeffs[3], closeTo(-1.0 / 6.0, 1e-14));
      expect(sinCoeffs[4], closeTo(0.0, 1e-14));
      expect(sinCoeffs[5], closeTo(1.0 / 120.0, 1e-14));
      expect(evalTaylor(0.4, 0.0, sinCoeffs), closeTo(math.sin(0.4), 5e-7));

      final expExpr = EduMathExpr.parse('exp(x)')!;
      final expCoeffs = expExpr.taylorCoefficients(0.0, 6)!;
      expect(expCoeffs[0], closeTo(1.0, 1e-14));
      expect(expCoeffs[1], closeTo(1.0, 1e-14));
      expect(expCoeffs[2], closeTo(0.5, 1e-14));
      expect(expCoeffs[3], closeTo(1.0 / 6.0, 1e-14));
      expect(expCoeffs[4], closeTo(1.0 / 24.0, 1e-14));
      expect(expCoeffs[5], closeTo(1.0 / 120.0, 1e-14));
      expect(expCoeffs[6], closeTo(1.0 / 720.0, 1e-14));
      expect(EduMathExpr.evalTaylor(0.5, 0.0, expCoeffs), closeTo(math.exp(0.5), 3e-6));

      final cosExpr = EduMathExpr.parse('cos(x)')!;
      final cosCoeffs = cosExpr.taylorCoefficients(0.0, 6)!;
      expect(cosCoeffs[0], closeTo(1.0, 1e-14));
      expect(cosCoeffs[1], closeTo(0.0, 1e-14));
      expect(cosCoeffs[2], closeTo(-0.5, 1e-14));
      expect(cosCoeffs[3], closeTo(0.0, 1e-14));
      expect(cosCoeffs[4], closeTo(1.0 / 24.0, 1e-14));
      expect(cosCoeffs[5], closeTo(0.0, 1e-14));
      expect(cosCoeffs[6], closeTo(-1.0 / 720.0, 1e-14));
      expect(evalTaylor(0.5, 0.0, cosCoeffs), closeTo(math.cos(0.5), 2e-7));

      // Non-zero center: ln(x) centered at x = 1.
      final lnCoeffs = EduMathExpr.parse('ln(x)')!.taylorCoefficients(1.0, 5)!;
      expect(evalTaylor(1.2, 1.0, lnCoeffs), closeTo(math.log(1.2), 2e-5));
    });

    test('definiteIntegral (Composite Simpson) and riemannSum are accurate', () {
      // ∫[0, 2] 3x^2 dx = 8 (exact for degree <= 3).
      final quad = EduMathExpr.parse('3x^2')!;
      expect(quad.definiteIntegral(0.0, 2.0), closeTo(8.0, 1e-12));
      expect(quad.definiteIntegral(2.0, 0.0), closeTo(-8.0, 1e-12));
      expect(quad.definiteIntegral(1.0, 1.0), closeTo(0.0, 1e-12));

      // ∫[0, pi] sin(x) dx = 2.
      final sinExpr = EduMathExpr.parse('sin(x)')!;
      expect(sinExpr.definiteIntegral(0.0, math.pi), closeTo(2.0, 1e-6));

      // ∫[0, 1] exp(x) dx = e - 1.
      final expExpr = EduMathExpr.parse('exp(x)')!;
      expect(expExpr.definiteIntegral(0.0, 1.0), closeTo(math.e - 1.0, 1e-8));

      // Pole inside interval returns null.
      expect(EduMathExpr.parse('1/x')!.definiteIntegral(-1.0, 1.0), isNull);

      // Riemann sums for f(x) = x on [0, 2] with n = 4 (dx = 0.5):
      // left: 0.5*(0 + 0.5 + 1.0 + 1.5) = 1.5
      // midpoint: 0.5*(0.25 + 0.75 + 1.25 + 1.75) = 2.0
      // right: 0.5*(0.5 + 1.0 + 1.5 + 2.0) = 2.5
      final linear = EduMathExpr.parse('x')!;
      expect(linear.riemannSum(0.0, 2.0, 4, mode: 'left'), closeTo(1.5, 1e-12));
      expect(linear.riemannSum(0.0, 2.0, 4, mode: 'midpoint'), closeTo(2.0, 1e-12));
      expect(linear.riemannSum(0.0, 2.0, 4, mode: 'right'), closeTo(2.5, 1e-12));
      expect(linear.riemannSum(0.0, 2.0, 0), isNull);
      expect(linear.riemannSum(0.0, 2.0, 4, mode: 'trapezoid'), isNull);
    });
  });

  group('ExactRational', () {
    test('parses integers, decimals, fractions, percentages, and LaTeX identically', () {
      final a = ExactRational.tryParse('12/32');
      final b = ExactRational.tryParse('3/8');
      final c = ExactRational.tryParse('0.375');
      final d = ExactRational.tryParse('37.5%');
      final e = ExactRational.tryParse(r'\frac{12}{32}');
      final f = ExactRational.tryParse('３７．５％');

      expect(a, isNotNull);
      expect(a, equals(b));
      expect(b, equals(c));
      expect(c, equals(d));
      expect(d, equals(e));
      expect(e, equals(f));
      expect(a!.numerator, BigInt.from(3));
      expect(a.denominator, BigInt.from(8));
      expect(a.toString(), '3/8');
      expect(a.toDouble(), closeTo(0.375, 1e-15));
    });

    test('handles signs, arbitrary precision, and rejects invalid inputs', () {
      expect(ExactRational.tryParse('-12/32'), equals(ExactRational.tryParse('3/-8')));
      expect(ExactRational.tryParse('-12/-32'), equals(ExactRational.tryParse('3/8')));
      expect(ExactRational.tryParse('-(3/8)'), equals(ExactRational.tryParse('-0.375')));
      expect(ExactRational.tryParse('-0.0%'), equals(ExactRational.zero));
      expect(ExactRational.tryParse('.5'), equals(ExactRational.tryParse('50%')));

      // Exceeds IEEE-754 double precision: BigInt keeps exact distinction.
      final huge1 = ExactRational.tryParse('100000000000000000000001/100000000000000000000000')!;
      final huge2 = ExactRational.tryParse('1')!;
      expect(huge1 == huge2, isFalse);

      // Invalid inputs return null safely.
      expect(ExactRational.tryParse('5/0'), isNull);
      expect(ExactRational.tryParse('0/0'), isNull);
      expect(ExactRational.tryParse(''), isNull);
      expect(ExactRational.tryParse('2x'), isNull);
      expect(ExactRational.tryParse('50%%'), isNull);
      expect(ExactRational.tryParse('1/2/3'), isNull);
    });
  });

  group('EduMathVerifier.checkEquivalence', () {
    test('verifies exact rational equality with zero floating-point drift', () {
      final r1 = EduMathVerifier.checkEquivalence('12/32', '3/8');
      expect(r1.equivalent, isTrue);
      expect(r1.exactRational, isTrue);

      final r2 = EduMathVerifier.checkEquivalence('3/8', '0.375');
      expect(r2.equivalent, isTrue);
      expect(r2.exactRational, isTrue);

      final r3 = EduMathVerifier.checkEquivalence('0.375', '37.5%');
      expect(r3.equivalent, isTrue);
      expect(r3.exactRational, isTrue);

      final r4 = EduMathVerifier.checkEquivalence('12/32', '37.5%');
      expect(r4.equivalent, isTrue);
      expect(r4.exactRational, isTrue);

      // Expression-level exact rational arithmetic (0.1 + 0.2 == 0.3).
      final r5 = EduMathVerifier.checkEquivalence('0.1 + 0.2', '0.3');
      expect(r5.equivalent, isTrue);
      expect(r5.exactRational, isTrue);

      final r6 = EduMathVerifier.checkEquivalence('1/2 + 1/3', '5/6');
      expect(r6.equivalent, isTrue);
      expect(r6.exactRational, isTrue);

      // Exact mismatch beyond double precision.
      final r7 = EduMathVerifier.checkEquivalence('2^60', '2^60 + 1');
      expect(r7.equivalent, isFalse);
      expect(r7.exactRational, isTrue);

      final r8 = EduMathVerifier.checkEquivalence('1/3', '0.3333333');
      expect(r8.equivalent, isFalse);
      expect(r8.exactRational, isTrue);
    });

    test('verifies algebraic expression equivalence and trig identities', () {
      expect(EduMathVerifier.checkEquivalence('2(x-1)+1', '2x-1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('(x+1)(x-1)', 'x^2 - 1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('sin(x)^2+cos(x)^2', '1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence(r'\sin^2(x)+\cos^2(x)', '1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('exp(2x)', r'e^{2x}').equivalent, isTrue);
      expect(
        EduMathVerifier.checkEquivalence(r'\frac{1}{2}x^2 + 3\sin(2x)', '0.5*x^2 + 6*sin(x)*cos(x)').equivalent,
        isTrue,
      );
      expect(EduMathVerifier.checkEquivalence('sqrt(x^2)', '|x|').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('(x^2 - 1)/(x - 1)', 'x + 1').equivalent, isTrue);
    });

    test('verifies equivalent and non-equivalent equations', () {
      expect(EduMathVerifier.checkEquivalence('y-1=2(x-1)', 'y=2x-1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('2x - y = 1', 'y = 2x - 1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('2y = 4x - 2', 'y = 2x - 1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('x = (y + 1)/2', 'y = 2x - 1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('ｙ－１＝２（ｘ－１）', 'y=2x-1').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('x^2 + y^2 = 1', '2x^2 + 2y^2 - 2 = 0').equivalent, isTrue);

      // Non-equivalent equations.
      expect(EduMathVerifier.checkEquivalence('y = 2x', 'y = 2x - 1').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('y = x^2', 'y^2 = x^4').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('x = 2', 'x = -2').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('y = 2x - 1', 'z = 2x - 1').equivalent, isFalse);
    });

    test('detects non-equivalent expressions', () {
      expect(EduMathVerifier.checkEquivalence('2x', '2x-1').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('x^2', '2x').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('sqrt(x^2)', 'x').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('sin(x)', 'cos(x)').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('x + 2y', '2x + y').equivalent, isFalse);
    });

    test('returns null safely for malformed, prose, or undecidable inputs', () {
      expect(EduMathVerifier.checkEquivalence('', '2x').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('hello', 'hello').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('2x - 1', 'I do not know').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('2x +', '2x').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('a = b = c', 'a = c').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('y = 2x - 1', '2x - 1').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('1/0', '1/0').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('sqrt(-x^2 - 1)', '0').equivalent, isNull);
      // Domain mismatch on negative reals (ln(x^2) defined for x<0, 2*ln(x) not).
      expect(EduMathVerifier.checkEquivalence('ln(x^2)', '2*ln(x)').equivalent, isNull);
    });

    test('Wave-3B regressions: false constant equations, magnitude wipeout, overflow/underflow, inverse trig, log2x', () {
      // 1. False constant equations must NEVER be treated as equivalent.
      expect(EduMathVerifier.checkEquivalence('1 = 2', '3 = 99').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('2 + 2 = 5', '0 = 1').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('2 + 2 = 4', '1 + 3 = 4').equivalent, isTrue);

      // 2. Equation magnitude wipeout must return false (per-point ratio & sign check).
      expect(EduMathVerifier.checkEquivalence('x^10 = 1', 'x^10 = 2').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('exp(10*x) = 1', 'exp(10*x) = 1000000').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('exp(10*x) = 1', '2*exp(10*x) = 2').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('x^10 = 1', '3*x^10 - 3 = 0').equivalent, isTrue);

      // 3. Power overflow/underflow & exact integer overflow must NEVER falsely return true.
      expect(EduMathVerifier.checkEquivalence('x^1000', 'x^1002').equivalent, isNot(isTrue));
      expect(EduMathVerifier.checkEquivalence('x^4000', 'x^4002').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('(x/10)^1000', '(x/10)^1002').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('2^65', '2^65 + 1').equivalent, isNull);
      expect(EduMathVerifier.checkEquivalence('2^65 = 2^65 + 1', '1 = 1').equivalent, isNull);

      // 4. Inverse trig notation sin^-1 / \sin^{-1} / cos^-1 / tan^-1.
      expect(EduMathVerifier.checkEquivalence('sin^-1(x)', 'arcsin(x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence(r'\sin^{-1}(x)', 'asin(x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('cos^-1(x)', 'arccos(x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence(r'\tan^{-1}(x)', 'atan(x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('sin^-1(x)', '1/sin(x)').equivalent, isFalse);
      // Postfix power sin(x)^-1 stays reciprocal 1/sin(x).
      expect(EduMathVerifier.checkEquivalence('sin(x)^-1', '1/sin(x)').equivalent, isTrue);

      // 5. log2x vs log2(x) vs log(2x).
      expect(EduMathVerifier.checkEquivalence('log2x', 'log(2x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('log2x', 'log_2(x)').equivalent, isFalse);
      expect(EduMathVerifier.checkEquivalence('log2(x)', 'log_2(x)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('log2(x)', 'ln(x)/ln(2)').equivalent, isTrue);
      expect(EduMathVerifier.checkEquivalence('log2 x', 'log_2(x)').equivalent, isTrue);
    });
  });
}
