import 'package:dsh_app/board/edu_math_expr.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

bool? _verify(String reference, String answer) => EduMathVerifier.checkEquivalence(reference, answer).equivalent;

Future<List<EduClosedBookResult>> _submit(
  WidgetTester tester,
  String expected, {
  String? calculation,
  int? index,
  List<String> options = const ['1', '2'],
}) async {
  final results = <EduClosedBookResult>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: EduClosedBookGatePanel(
            task: EduClosedBookTask(
              variantKey: 'variant',
              originalKey: 'original',
              stem: '求解',
              kind: calculation == null ? EduVariantKind.choice : EduVariantKind.calculation,
              options: options,
              expectedAnswer: expected,
              correctOptionIndex: index,
            ),
            verifier: _verify,
            onCompleted: results.add,
          ),
        ),
      ),
    ),
  );
  if (calculation == null) {
    await tester.tap(find.byKey(const ValueKey('edu-closed-book-option-1')));
  } else {
    await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), calculation);
  }
  await tester.pump();
  final submit = find.byKey(const ValueKey('edu-closed-book-submit'));
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle();
  return results;
}

void main() {
  test('equations cannot discard or introduce a root by cancellation', () {
    expect(_verify('x=0', 'x^2/x=0'), isFalse);
    expect(_verify('x^2/x=0', 'x=0'), isFalse);
    expect(_verify('x=37', '(x-37)^2/(x-37)=0'), isFalse);
    expect(_verify('x=2', '(2*x-4)^2/(2*x-4)=0'), isFalse);
    expect(_verify('x=0', 'x^2*x^-1=0'), isFalse);
    expect(_verify('x', 'x^2/x'), isNot(isTrue));
    expect(_verify('x^2-2=0', '(x^2-2)^2/(x^2-2)=0'), isNot(isTrue));
    expect(_verify('1/x=1', '2/x=2'), isTrue);
  });

  test('piecewise branches outside the fixed sample range cannot earn credit', () {
    expect(_verify('x', 'abs(x+10)-10'), isFalse);
    expect(_verify('x', 'abs(x+3000)-3000'), isFalse);
    expect(_verify('x', 'sqrt((x+23)^2)-23'), isFalse);
    expect(_verify('x', 'abs(x+y+100)-100-y'), isNot(isTrue));
    expect(_verify('sqrt((x+23)^2)', 'abs(x+23)'), isTrue);
  });

  test('shared absolute-value boundaries must preserve the sampled equation ratio', () {
    // Exactly one equation in each pair has the root -11, outside the sample range.
    for (final (a, b) in [
      ('abs(x+10)=1', '2*abs(x+10)=x+11'),
      ('3*abs(x+10)=3', '2*abs(x+10)=x+11'),
      ('abs(x+10)=x+10', '(abs(x+10)-(x+10))*(x+11)=0'),
    ]) {
      expect(_verify(a, b), isNull);
      expect(_verify(b, a), isNull);
    }
    expect(_verify('3*abs(x+10)=3', '2*abs(x+10)=2'), isTrue);
    expect(_verify('2=2*abs(x+10)', '3*abs(x+10)=3'), isTrue);
    expect(_verify('abs(x+10)=abs(x+10)', '2*abs(x+10)=2*abs(x+10)'), isTrue);
  });

  test('roundoff after constant cancellation cannot supply an equation scale', () {
    const equation = 'abs(x+10)-1=0';
    for (final factor in ['0.1+0.2-0.3', '0.3+(-0.1-0.2)']) {
      final rounded = '($factor)*(abs(x+10)-1)=0';
      expect(_verify(rounded, equation), isNull);
      expect(_verify(equation, rounded), isNull);
    }
    const lost = '(0.1+0.2-0.30000000000000004)*(abs(x+10)-1)=0';
    const identity = '(1-1)*(abs(x+10)-1)=0';
    expect(_verify(lost, identity), isNull);
    expect(_verify(identity, lost), isNull);
    expect(_verify(identity, identity), isTrue);
  });

  test('small equation scales preserve branch checks and proportionality in both directions', () {
    for (final scale in ['0.00000000001', '0.000000000000000000001']) {
      final a = '$scale*(abs(x+10)-1)=0';
      final lostRoot = '$scale*(2*abs(x+10)-x-11)=0';
      expect(_verify(a, lostRoot), isNull);
      expect(_verify(lostRoot, a), isNull);
      for (final same in ['$scale*(2*abs(x+10)-2)=0', '3*abs(x+10)=3']) {
        expect(_verify(a, same), isTrue);
        expect(_verify(same, a), isTrue);
      }
      final first = '$scale*(sin(x)-1)=0';
      final second = '$scale*(sin(x)-2)=0';
      expect(_verify(first, second), isNot(isTrue));
      expect(_verify(second, first), isNot(isTrue));
    }
  });

  test('zero sets survive exact radical boundaries, trig poles and shared branch roots', () {
    for (final (a, b, expected) in [
      ('sqrt(x-0.3)=0', 'sqrt(x-(0.1+0.2))=0', true),
      ('0=sqrt(x-0.3)', 'sqrt(x-0.30000000000000001)=0', false),
      ('sqrt(x-0.3)=1', 'sqrt(x-0.3)=0', false),
      ('1/(cos(x)*cos(x))', '1+tan(x)^2', true),
      ('tan(x)=0', 'sin(x)/cos(x)=0', true),
      ('tan(x)=0', 'sin(x)/cos(x)*(1-x/100000000)=0', null),
      ('tan(x)=0', '(1-x/1000000000000)*tan(x)=0', null),
      // Both residuals vanish at the first left probe (-20). Only the first equation also has -11.
      ('(x+20)*abs(x+10)=x+20', '2*(x+20)*abs(x+10)=(x+20)*(x+11)', null),
      ('(x+20)*abs(x+10)=x+20', '2*(x+20)*abs(x+10)=2*(x+20)', true),
    ]) {
      expect(_verify(a, b), expected, reason: '$a vs $b');
      expect(_verify(b, a), expected, reason: '$b vs $a');
    }
    expect(_verify('1+tan(x)^2', 'sin(x)/(sin(x)*cos(x)*cos(x))'), isFalse);
  });

  test('a shared denominator cannot hide an extra root in the equation residual', () {
    for (final scale in ['10^12', '1E+14']) {
      const a = '1/(x*x)=-1';
      final b = '($scale-x)/x^2=x-$scale';
      expect(_verify(a, b), isNot(isTrue));
      expect(_verify(b, a), isNot(isTrue));
    }
    expect(_verify('1/(x*x)=-1', '2/x^2=-2'), isTrue);
    expect(_verify('y/x=2', '2*y/x=4'), isTrue);
  });

  test('shared zeros can mask every probe on the other absolute-value branch', () {
    const p = '0.00000000001*(x+40)*(x+30)';
    const a = '$p*(abs(x+20)-1)=0';
    const b = '$p*(abs(x+20)+x+18)=0';
    // At -21 only a vanishes. The probes at -40 and -30 are zeros of p.
    expect(_verify(a, b), isNull);
    expect(_verify(b, a), isNull);
    expect(_verify(a, '3*$p*abs(x+20)=3*$p'), isTrue);
  });

  test('scaled radical zeros retain the exact decimal boundary', () {
    const a = 'sqrt(x-0.3)=0';
    const b = '2*sqrt(x-0.30000000000000001)=0';
    expect(_verify(a, b), isFalse);
    expect(_verify(b, a), isFalse);
    expect(_verify(a, '0=-sqrt(x-(0.1+0.2))/3'), isTrue);
    expect(_verify(a, 'sqrt(x-0.30)*(1/3)=0'), isTrue);
    expect(_verify(a, '0*sqrt(x-0.3)=0'), isNot(isTrue));
  });

  test('zero denominators cannot be dropped as constant factors', () {
    const valid = '(x-1)/x=0';
    for (final d in ['0*x', 'x*(1-1)', '(x+1)^2-x^2-2*x-1']) {
      final invalid = '(x-1)/($d)=0';
      expect(_verify(invalid, valid), isNot(isTrue));
      expect(_verify(valid, invalid), isNot(isTrue));
      expect(_verify(invalid, invalid), isNot(isTrue));
    }
  });

  test('apparent identities need an exact residual and the same domain', () {
    // Cancelling identical terms leaves 0 = 0 versus 1E-13 = 0.
    expect(_verify('sin(x)=sin(x)', 'sin(x)+1E-13=sin(x)'), isFalse);
    expect(_verify('sin(x)+1E-13=sin(x)', 'sin(x)=sin(x)'), isFalse);
    expect(_verify('0*sqrt(x-0.3)=0', '0*sqrt(x-0.30000000000000001)=0'), isNull);
    expect(_verify('0*sin(x)=1', '0*sin(x)=2'), isFalse);
    expect(_verify('sin(x)^2+cos(x)^2=1', 'x=x'), isTrue);
    expect(_verify('sqrt((x+23)^2)=1', 'abs(x+23)=1'), isTrue);
    expect(_verify('exp(x)=exp(x)', 'x=x'), isTrue);
  });

  test('a small leading coefficient cannot hide a distant root or change an expression', () {
    for (final scale in ['100000000', '1000000000000', '1E+14']) {
      expect(_verify('t=2', '(t-2)*(1-t/$scale)=0'), isFalse);
      expect(_verify('(t-2)*(1-t/$scale)=0', 't=2'), isFalse);
      expect(_verify('t', 't+t^2/$scale'), isFalse);
    }
    expect(_verify('x=0', 'x*(1+1E-12*x)=0'), isFalse);
    expect(_verify('x=1', 'x=1.00000000000000001'), isFalse);
    expect(_verify('x=1', 'x+1E-200=1'), isNull);
    expect(_verify('t', 't+t^13/1E30'), isNull);
  });

  test('polynomial equations compare distinct real roots, including repeated and irrational roots', () {
    expect(_verify('t=3', '(t-3)^4=0'), isTrue);
    expect(_verify('x^3=8', 'x=2'), isTrue);
    expect(_verify('x^2=2', '-(x^2-2)^3*(x^2+4)=0'), isTrue);
    expect(_verify('x^2=2', '(x^2-2)^2*(x^2-4)=0'), isFalse);
    expect(_verify('x^2+1=0', 'x^4+2=0'), isTrue);
    expect(_verify('x=x', '(x+1)^2=x^2+2*x+1'), isTrue);
    expect(_verify('x=x', 'x^2+1=0'), isFalse);
    expect(_verify('0.25*x=1', '(x-4)^2/3=0'), isTrue);
    expect(_verify('x^2=1', 'x^2=4'), isFalse);
    expect(_verify('x', 'x^3'), isFalse);
  });

  test('a trigonometric pole cannot silently remove an expression value or a solution', () {
    expect(_verify('sin(x)', 'cos(x)*tan(x)'), isFalse);
    expect(_verify('sin(2*x)=-1', 'tan(2*x)*cos(2*x)=-1'), isFalse);
    expect(_verify('cos(x)*tan(x)=1', 'sin(x)=1'), isFalse);
    expect(_verify('1', 'cos(x)*sec(x)'), isFalse);
    expect(_verify('cos(x)=1', 'cot(x)*sin(x)=1'), isFalse);
    expect(_verify('sin(x^2)=1', 'tan(x^2)*cos(x^2)=1'), isNull);
    expect(_verify('tan(x)', 'sin(x)/cos(x)'), isTrue);
    expect(_verify('csc(x)', '1/sin(x)'), isTrue);
    expect(_verify('tan(x)=0', '2*tan(x)=0'), isTrue);
    expect(_verify('tan(x)*cos(x)', 'sin(x)'), isTrue);
  });

  test('constant contradictions, precision limits and explicit trig denominators stay conservative', () {
    expect(_verify('0*x+1=2', '0*x+3=99'), isFalse);
    expect(_verify('x-x=4', 'x=x+4'), isFalse);
    expect(_verify('x-x=0', '2*x=x+x'), isTrue);
    expect(_verify('1E-65*x=1', 'x=1E65'), isTrue);
    expect(_verify('1E-512*x=1', 'x=1E65'), isNull);
    expect(_verify('1E-9223372036854775808*x=0', 'x=0'), isNull);
    expect(_verify('sin(x)=1', 'sin(x)/cos(x)*cos(x)=1'), isFalse);
    expect(_verify('sin(x)/cos(x)=1', 'tan(x)=1'), isTrue);
  });

  testWidgets('the closed-book gate rejects a solution lost at a tangent pole', (tester) async {
    expect(await _submit(tester, 'sin(x)=1', calculation: 'tan(x)*cos(x)=1'), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('the closed-book gate rejects an extra root outside numerical samples', (tester) async {
    expect(await _submit(tester, 'x=0', calculation: 'x*(1-x/100000000)=0'), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('equivalent real roots can earn independent credit', (tester) async {
    final results = await _submit(tester, 'x=1', calculation: 'x^3=1');
    expect(results.single.outcome, EduGateOutcome.independentPass);
  });

  testWidgets('a lost solution is rejected by the gate', (tester) async {
    expect(await _submit(tester, 'x=0', calculation: 'x^2/x=0'), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('ambiguous real domain requires self-check, never an automatic pass', (tester) async {
    final results = await _submit(tester, 'ln(x^2)', calculation: '2*ln(x)');
    final button = find.byKey(const ValueKey('edu-closed-book-self-complete'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(results.single.outcome, EduGateOutcome.selfChecked);
  });

  testWidgets('matching undefined expressions cannot earn independent credit', (tester) async {
    expect(await _submit(tester, '1/0', calculation: '1/0'), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-self-complete')), findsOneWidget);
  });

  testWidgets('exact assigned values still pass if the verifier expects a bare number', (tester) async {
    final results = await _submit(tester, '1/2', calculation: 'k=0.5');
    expect(results.single.outcome, EduGateOutcome.independentPass);
  });

  testWidgets('incorrect prose options are graded without relying on algebra', (tester) async {
    expect(await _submit(tester, '北京', options: ['北京', '南京']), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('an answer letter takes precedence over numerical option text', (tester) async {
    final results = await _submit(tester, 'B');
    expect(results.single.outcome, EduGateOutcome.independentPass);
    expect(results.single.studentAnswer, '2');
  });

  testWidgets('full-width parenthesized answer letters use the same option index', (tester) async {
    final results = await _submit(tester, '（Ｂ）');
    expect(results.single.outcome, EduGateOutcome.independentPass);
  });

  testWidgets('an explicit option index takes precedence over the letter', (tester) async {
    expect(await _submit(tester, 'B', index: 0), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('a valid letter key is not a second accepted answer via option text', (tester) async {
    expect(await _submit(tester, 'A', options: ['0', 'A']), isEmpty);
    expect(find.byKey(const ValueKey('edu-closed-book-wrong-card')), findsOneWidget);
  });

  testWidgets('full content comparison still works for mathematical options', (tester) async {
    final results = await _submit(tester, '4/2');
    expect(results.single.outcome, EduGateOutcome.independentPass);
  });
}
