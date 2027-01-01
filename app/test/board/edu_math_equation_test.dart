import 'package:dsh_app/board/edu_math_expr.dart';
import 'package:flutter_test/flutter_test.dart';

void _checkBothWays(String a, String b, bool? expected) {
  for (final (left, right) in [(a, b), (b, a)]) {
    final result = EduMathVerifier.checkEquivalence(left, right);
    expect(result.equivalent, expected, reason: '$left ↔ $right: ${result.reason}');
  }
}

void main() {
  test('exact expression witnesses survive cancellation and shared poles', () {
    const lost = '(10^20+1-10^20)';
    const shifted = '(x+$lost)/(x*x)';
    _checkBothWays('1/x', shifted, false);
    _checkBothWays('1/x', '(x+0.00000000000001)/(x*x)', false);
    _checkBothWays('1/(x-1)', '(x-1+$lost)/((x-1)*(x-1))', false);
    // Every integer probe is either a root of this perturbation or a pole.
    _checkBothWays('1/x', '(x+(x^2-1)*(x^2-4)*$lost)/(x*x)', false);
    _checkBothWays('1/x', '1/x+$lost/x', false);
    _checkBothWays('1/(x+y)', '(x+y+$lost)/((x+y)*(x+y))', false);
    _checkBothWays('1/x', 'x/(x*x)', true);
    _checkBothWays('1/x', '(x+(10^20-10^20))/(x*x)', true);
    _checkBothWays('1/x', '10^20*x/(10^20*x*x)', true);
    _checkBothWays(shifted, shifted, true);
    expect(EduMathVerifier.checkEquivalence('1/x', '(x-1)/(x*(x-1))').equivalent, isFalse);
    expect(EduMathVerifier.checkEquivalence('(x-1)/(x*(x-1))', '1/x').equivalent, isTrue);
  });

  test('multivariate residuals cannot be certified by matching a line or a finite set of probes', () {
    // At (1000, 1) the right side is zero while 1/x is 0.001. Every y=x+1 probe agrees.
    _checkBothWays('1/x', '(x+(y-x-1)*(x/1000)^4)/(x*x)', false);
    _checkBothWays('1/x', '(x+(y-x-1)*(z-x-2)*(x/1000)^4)/(x*x)', false);
    _checkBothWays('x+y', 'x+y+(y-x-1)*(x/1000)^4', false);
    // Even off that line every integer probe is a root or a pole.
    const vanishes = '(x^2-1)*(x^2-4)*(y-x-1)*(x/100000)^4';
    _checkBothWays('1/x', '(x+$vanishes)/(x*x)', false);
    _checkBothWays('1/x', '1/x+$vanishes', null);
    _checkBothWays('1/(x+y)', '(x+y+(10^20-10^20))/((x+y)*(x+y))', true);
    _checkBothWays('x*(y+z)', 'x*y+z*x', true);
  });

  test('bare radicals retain exact digits and unproven precision-sensitive calls require self-check', () {
    const lost = '(10^20+1-10^20)';
    const invalid = 'sin(sqrt(0.3-0.30000000000000001))';
    _checkBothWays('sqrt(0.3)', 'sqrt(0.30000000000000001)', false);
    _checkBothWays('sqrt(0.25)', '0.50000000000000001', false);
    _checkBothWays('sqrt(0.3)', 'sqrt(0.1+0.2)', true);
    _checkBothWays(invalid, invalid, null);
    _checkBothWays('sin(x)', 'sin(x)+$lost', false);
    _checkBothWays('sin(x)', 'sin(x+$lost)', null);
    _checkBothWays('sin(x)', 'sin(x+10^-20)', null);
    _checkBothWays('sin(0.3)', 'sin(0.30000000000000001)', null);
    _checkBothWays('sin(x+$lost)', 'sin(x+$lost)', true);
    _checkBothWays('sin(x)^14', 'sin(x)^14', true);
  });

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

  test('a rounded denominator factor must be proven nonzero before cancellation', () {
    for (final zero in ['10^20+1-10^20-1', '1E20+1-1E20-1']) {
      final undefined = '-1/(x*($zero))';
      _checkBothWays('1/x', undefined, null);
      _checkBothWays(undefined, undefined, null);
      _checkBothWays('1', '-1/($zero)', null);
    }
    _checkBothWays('1/x', 'cos(pi/2)/(x*cos(pi/2))', null);
    _checkBothWays('1/(x-0.3)', '1/(x-0.30000000000000001)', null);
    _checkBothWays('1/x', '2/(x*(3-1))', true);
    _checkBothWays('1/x', 'sqrt(2)/(x*sqrt(2))', true);
    _checkBothWays('1/x', '1E-21/(x*1E-21)', true);
  });

  test('an identically zero variable denominator has no valid samples, even against itself', () {
    const d = '(10^20+x-10^20-x)';
    _checkBothWays('1/$d=0', '2/$d=0', null);
    _checkBothWays('1/$d=0', '1/$d=0', null);
    _checkBothWays('1/$d', '1/$d', null);
    _checkBothWays('1/(1-x)', '1/(1+$d)', null);
    _checkBothWays('1/(x-y)', '2/(2*(x-y))', true);
  });

  test('constant equations cancel exact terms and require proof for a numeric tie', () {
    const zero = '9007199254740992+1-9007199254740993';
    _checkBothWays('1=1', '$zero=cos(0)', false);
    _checkBothWays('1=1', '$zero=sin(0)', true);
    _checkBothWays('$zero+sin(x)=0', 'sin(x)=0', true);
    _checkBothWays('9007199254740992E0+1-9007199254740993E0+sin(x)=0', 'sin(x)=0', true);
    _checkBothWays('1=1', 'sqrt(0.3)=sqrt(0.30000000000000001)', null);
    _checkBothWays('1=1', 'sqrt(0.3)=sqrt(0.1+0.2)', true);
    const invalid = 'sqrt(0.3-0.30000000000000001)';
    _checkBothWays('1=1', '$invalid=$invalid', null);
    _checkBothWays('1=1', 'sqrt(0.3)=sqrt(0.3)+1E-22', false);
    _checkBothWays('1=1', '1/(10^20+1-10^20-1)=-cos(0)', null);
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
