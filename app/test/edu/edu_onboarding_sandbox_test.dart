import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_sandbox.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

void main() {
  Widget wrap(Widget child, {bool dark = false, double textScale = 1.0}) {
    final theme = withTestFonts(applyEduStudioTheme(dark ? buildDarkTheme() : buildLightTheme()));
    return MaterialApp(
      theme: theme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: inner!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: child))),
    );
  }

  testWidgets('scrubbing live equation slider updates formula and notifies callback', (tester) async {
    final interacted = <String>[];
    await tester.pumpWidget(wrap(EduOnboardingSandbox(onInteracted: interacted.add)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-sandbox-formula-readout')), findsOneWidget);
    expect(find.text('已试 0/3'), findsOneWidget);

    final sliderFinder = find.byKey(const ValueKey('edu-sandbox-slider-a'));
    await tester.drag(sliderFinder, const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(interacted, contains('equation'));
    expect(find.text('已试 1/3'), findsOneWidget);
  });

  testWidgets('ink sandbox snaps wobbly circle cleanly via real EduShapeRecognizer', (tester) async {
    final interacted = <String>[];
    await tester.pumpWidget(wrap(EduOnboardingSandbox(onInteracted: interacted.add)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-sandbox-tab-ink')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-sandbox-demo-circle')));
    await tester.pumpAndSettle();

    expect(interacted, contains('ink'));
    final status = tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-ink-status'))).data ?? '';
    expect(status, contains('已规整为'));
  });

  testWidgets('derivation sandbox catches lost root x=0 and passes equivalent factoring', (tester) async {
    final interacted = <String>[];
    await tester.pumpWidget(wrap(EduOnboardingSandbox(onInteracted: interacted.add)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-sandbox-tab-derivation')));
    await tester.pumpAndSettle();

    // Classic lost-root mistake: dividing both sides of x^2 = x by x.
    await tester.tap(find.byKey(const ValueKey('edu-sandbox-deriv-x = 1')));
    await tester.pumpAndSettle();
    expect(interacted, contains('derivation'));
    expect(find.byKey(const ValueKey('edu-sandbox-deriv-result')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('edu-sandbox-deriv-result')),
        matching: find.textContaining('反例点：x = 0'),
      ),
      findsOneWidget,
    );

    // Equivalent factoring keeps both roots.
    await tester.tap(find.byKey(const ValueKey('edu-sandbox-deriv-x*(x - 1) = 0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('等价推导 ✓'), findsOneWidget);
  });

  testWidgets('renders cleanly with zero overflow across 320dp 2x compact, tablet, and desktop dark mode', (
    tester,
  ) async {
    for (final (size, compact, dark, scale) in [
      (const Size(320, 640), true, false, 2.0),
      (const Size(768, 1024), false, true, 1.0),
      (const Size(1280, 800), false, false, 1.0),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrap(
          EduOnboardingSandbox(compact: compact),
          dark: dark,
          textScale: scale,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow at $size compact=$compact dark=$dark scale=$scale');
    }
  });
}
