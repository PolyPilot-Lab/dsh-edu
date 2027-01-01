import 'package:dsh_app/board/edu_math_expr.dart';
import 'package:flutter_test/flutter_test.dart';

void _checkBothWays(String a, String b, bool? expected) {
  for (final (left, right) in [(a, b), (b, a)]) {
    final result = EduMathVerifier.checkEquivalence(left, right);
    expect(result.equivalent, expected, reason: '$left ↔ $right: ${result.reason}');
  }
}

void main() {
  test('a shared offset cannot hide a nonzero residual or change its roots', () {
    for (final offset in ['10^10', '10^20']) {
      _checkBothWays('$offset+sin(x)=$offset', '0=0', false);
      _checkBothWays('$offset+sin(1)=$offset', '0=0', false);
      _checkBothWays('$offset=$offset-sin(x)', 'sin(x)=0', true);
    }
    _checkBothWays('1+1E-21*sin(x)=1', '0=0', false);
    _checkBothWays('sin(x)^2+cos(x)^2=1', '0=0', true);
    _checkBothWays('sin(x)^2+cos(x)^2+1E-21=1+1E-21', '0=0', true);
  });

  test('absolute value and exponential equations reduce to exact real roots', () {
    _checkBothWays('abs(x)=2', 'x²=4', true);
    _checkBothWays('2=abs(x-1)', '(x-1)^2=4', true);
    _checkBothWays('abs(x)=-2', 'x²=4', false);
    _checkBothWays('abs(x)=2', 'x=2', false);
    _checkBothWays('exp(x)=1', 'x=0', true);
    _checkBothWays('1=exp(x-3)', 'x=3', true);
    _checkBothWays('exp(x)=1', 'x=1', false);
  });

  test('varying residual ratios and signs alone cannot disprove equal solution sets', () {
    _checkBothWays('sin(x)=0', 'sin(x)^2=0', null);
    _checkBothWays('exp(2*x)=4', 'exp(x)=2', null);
    _checkBothWays('x^2+y^2=0', '(x^2+y^2)^2=0', null);
  });

  test('underflow cannot manufacture a root or an identity', () {
    _checkBothWays('exp(-1000*x^2)=0', 'exp(-x^2)=0', null);
    _checkBothWays('1E-120*sin(x)*1E-120*1E-120=0', '0=0', null);
  });

  test('a point satisfying only one equation still disproves equivalence', () {
    _checkBothWays('exp(10*x)=1', 'exp(10*x)=1000000', false);
    _checkBothWays('y=x^2', 'y^2=x^4', false);
    _checkBothWays('y=2x-1', 'z=2x-1', false);
  });
}
