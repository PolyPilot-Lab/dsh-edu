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
