import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_sandbox.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

void main() {
  Widget wrap(
    Widget child, {
    bool dark = false,
    double textScale = 1.0,
    ScrollController? scrollController,
    bool addExtraScrollHeight = false,
  }) {
    final theme = withTestFonts(applyEduStudioTheme(dark ? buildDarkTheme() : buildLightTheme()));
    return MaterialApp(
      theme: theme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: inner!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          controller: scrollController,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                child,
                if (addExtraScrollHeight) const SizedBox(height: 900),
              ],
            ),
          ),
        ),
      ),
    );
  }

  group('boundary equation roots', () {
    test('reports both real roots including off-plot roots at a=0.2, h=±2.5 and handles a<=0', () {
      // a = 0.2, h = +2.5 -> x = 2.5 ± sqrt(10) ≈ -0.662, +5.662 (out of [-4.5, 5.5])
      final rightRoots = computeSandboxParabolaRoots(a: 0.2, h: 2.5);
      expect(rightRoots.length, 2);
      expect(rightRoots[0], closeTo(-0.66227766, 1e-5));
      expect(rightRoots[1], closeTo(5.66227766, 1e-5));
      final rightTextZh = formatSandboxParabolaRoots(a: 0.2, h: 2.5, xMin: -4.5, xMax: 5.5, english: false);
      expect(rightTextZh, '-0.7, 5.7（窗外）');
      final rightTextEn = formatSandboxParabolaRoots(a: 0.2, h: 2.5, xMin: -4.5, xMax: 5.5, english: true);
      expect(rightTextEn, '-0.7, 5.7 (off-plot)');

      // a = 0.2, h = -2.5 -> x = -2.5 ± sqrt(10) ≈ -5.662 (off-plot), +0.662
      final leftRoots = computeSandboxParabolaRoots(a: 0.2, h: -2.5);
      expect(leftRoots.length, 2);
      expect(leftRoots[0], closeTo(-5.66227766, 1e-5));
      expect(leftRoots[1], closeTo(0.66227766, 1e-5));
      final leftTextZh = formatSandboxParabolaRoots(a: 0.2, h: -2.5, xMin: -4.5, xMax: 5.5, english: false);
      expect(leftTextZh, '-5.7（窗外）, 0.7');
      expect(formatSandboxParabolaFormula(a: 0.2, h: -2.5), 'y = 0.2(x + 2.5)² - 2');

      // a < 0 or a == 0 -> no real roots for a*(x-h)^2 - 2 = 0
      expect(computeSandboxParabolaRoots(a: -0.2, h: 0.0), isEmpty);
      expect(computeSandboxParabolaRoots(a: 0.0, h: 1.0), isEmpty);
      expect(formatSandboxParabolaRoots(a: -0.2, h: 0.0, xMin: -4.5, xMax: 5.5, english: false), '无实根');
      expect(formatSandboxParabolaRoots(a: -0.2, h: 0.0, xMin: -4.5, xMax: 5.5, english: true), 'No real roots');
    });

    testWidgets('dragging sliders to boundary values updates off-plot roots and deduplicates onInteracted', (
      tester,
    ) async {
      final interacted = <String>[];
      await tester.pumpWidget(wrap(EduOnboardingSandbox(onInteracted: interacted.add)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-sandbox-formula-readout')), findsOneWidget);
      expect(find.text('已试 0/3'), findsOneWidget);

      // Drag slider 'a' smoothly in many increments to near 0.2 (should emit onInteracted('equation') ONLY ONCE).
      final sliderA = find.byKey(const ValueKey('edu-sandbox-slider-a'));
      final sliderABox = tester.getRect(sliderA);
      // min=-2.0, max=2.5, span=4.5 -> 0.2 is at fraction (2.2/4.5) ≈ 0.489
      final gesture = await tester.startGesture(sliderABox.center);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      // Drag slider 'h' all the way right to +2.5.
      final sliderH = find.byKey(const ValueKey('edu-sandbox-slider-h'));
      await tester.drag(sliderH, const Offset(300, 0));
      await tester.pumpAndSettle();

      // Must NOT spam persistence callback on every slider drag tick.
      expect(interacted.where((id) => id == 'equation').length, 1);
      expect(find.text('已试 1/3'), findsOneWidget);

      // Programmatically drive exact boundary a=0.2, h=2.5 and a=0.2, h=-2.5 via Slider.onChanged to verify readout.
      final aWidget = tester.widget<Slider>(sliderA);
      final hWidget = tester.widget<Slider>(sliderH);
      aWidget.onChanged!(0.2);
      hWidget.onChanged!(2.5);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-roots-readout'))).data,
        '实根：-0.7, 5.7（窗外）',
      );

      hWidget.onChanged!(-2.5);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-roots-readout'))).data,
        '实根：-5.7（窗外）, 0.7',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-formula-readout'))).data,
        'y = 0.2(x + 2.5)² - 2',
      );

      // Negative a -> no real roots.
      aWidget.onChanged!(-1.0);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-roots-readout'))).data,
        '实根：无实根',
      );
      // Still only 1 recorded equation interaction across all drags/updates.
      expect(interacted.where((id) => id == 'equation').length, 1);
    });
  });

  group('ink sandbox real gestures inside scrollable narrow viewport', () {
    testWidgets('slow vertical line stroke inside ScrollView is NOT stolen by scrolling and snaps to line', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final interacted = <String>[];

      await tester.pumpWidget(
        wrap(
          EduOnboardingSandbox(compact: true, onInteracted: interacted.add),
          scrollController: scrollController,
          addExtraScrollHeight: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(scrollController.position.maxScrollExtent, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('edu-sandbox-tab-ink')));
      await tester.pumpAndSettle();

      final canvasFinder = find.byKey(const ValueKey('edu-sandbox-ink-canvas'));
      final rect = tester.getRect(canvasFinder);
      final start = Offset(rect.center.dx, rect.top + 16);

      // Slow vertical stroke (12 steps x 7px with 40ms spacing) that a standard PanGestureRecognizer loses to ScrollView.
      final stroke = await tester.startGesture(start);
      for (var i = 0; i < 12; i++) {
        await stroke.moveBy(const Offset(0.3, 7.0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await stroke.up();
      await tester.pumpAndSettle();

      // Parent ScrollView must NOT have scrolled.
      expect(scrollController.offset, 0.0);
      expect(interacted.where((id) => id == 'ink').length, 1);
      final status = tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-ink-status'))).data ?? '';
      expect(status, contains('已规整为'));
      expect(status, contains('直线'));
    });

    testWidgets('R2: pointer down + 3 moves (0.3, 7) then cancel clears stroke and NEVER triggers ink', (
      tester,
    ) async {
      final interacted = <String>[];
      await tester.pumpWidget(
        wrap(
          EduOnboardingSandbox(
            initialToy: EduSandboxToy.ink,
            compact: true,
            onInteracted: interacted.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final canvasFinder = find.byKey(const ValueKey('edu-sandbox-ink-canvas'));
      final rect = tester.getRect(canvasFinder);
      final start = Offset(rect.center.dx, rect.top + 16);

      final stroke = await tester.startGesture(start);
      for (var i = 0; i < 3; i++) {
        await stroke.moveBy(const Offset(0.3, 7.0));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await stroke.cancel();
      await tester.pumpAndSettle();

      expect(interacted, isEmpty);
      expect(find.byKey(const ValueKey('edu-sandbox-clear-ink')), findsNothing);
      final status = tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-ink-status'))).data ?? '';
      expect(status, isNot(contains('已规整为')));
      expect(find.text('已试 0/3'), findsOneWidget);
    });

    testWidgets('ink sandbox demo circle snaps cleanly via real EduShapeRecognizer', (tester) async {
      final interacted = <String>[];
      await tester.pumpWidget(wrap(EduOnboardingSandbox(onInteracted: interacted.add)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-sandbox-tab-ink')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-sandbox-demo-circle')));
      await tester.pumpAndSettle();

      expect(interacted, ['ink']);
      final status = tester.widget<Text>(find.byKey(const ValueKey('edu-sandbox-ink-status'))).data ?? '';
      expect(status, contains('已规整为'));
    });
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
    expect(interacted, ['derivation']);
    expect(find.byKey(const ValueKey('edu-sandbox-deriv-result')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('edu-sandbox-deriv-result')),
        matching: find.textContaining('反例点：x = 0'),
      ),
      findsOneWidget,
    );

    // Equivalent factoring keeps both roots and does not re-emit onInteracted.
    await tester.tap(find.byKey(const ValueKey('edu-sandbox-deriv-x*(x - 1) = 0')));
    await tester.pumpAndSettle();
    expect(find.textContaining('等价推导 ✓'), findsOneWidget);
    expect(interacted.where((id) => id == 'derivation').length, 1);
  });

  testWidgets('R2: English derivation wrong options render pure English with distinct root diagnostics', (
    tester,
  ) async {
    final cjkRe = RegExp(r'[\u4e00-\u9fff]');
    await tester.pumpWidget(
      wrap(
        const EduOnboardingSandbox(initialToy: EduSandboxToy.derivation, english: true),
      ),
    );
    await tester.pumpAndSettle();

    Future<String> selectAndRead(String expr) async {
      await tester.tap(find.byKey(ValueKey('edu-sandbox-deriv-$expr')));
      await tester.pumpAndSettle();
      final resultBox = find.byKey(const ValueKey('edu-sandbox-deriv-result'));
      expect(resultBox, findsOneWidget);
      final texts = tester
          .widgetList<Text>(find.descendant(of: resultBox, matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .join(' ');
      expect(texts, isNotEmpty);
      expect(cjkRe.hasMatch(texts), isFalse, reason: 'Unexpected Chinese in English derivation result ($expr): $texts');
      return texts;
    }

    // Divide by x -> explicitly diagnoses dropping root x = 0.
    final divideText = await selectAndRead('x = 1');
    expect(divideText, contains('Dividing by x'));
    expect(divideText, contains('x = 0'));
    expect(divideText, isNot(contains('Sign flip')));

    // Sign flip -> explicitly diagnoses root shifting from x = 1 to x = -1 (NOT dividing by x!).
    final signFlipText = await selectAndRead('x^2 + x = 0');
    expect(signFlipText, contains('Sign flip'));
    expect(signFlipText, contains('x = 1'));
    expect(signFlipText, contains('x = -1'));
    expect(signFlipText, isNot(contains('Dividing by x')));

    // Equivalent factoring -> passes cleanly in English.
    final factorText = await selectAndRead('x*(x - 1) = 0');
    expect(factorText, contains('Equivalent step'));
  });

  testWidgets('renders cleanly with zero overflow across 320dp 2x English/Chinese compact, tablet, and desktop dark', (
    tester,
  ) async {
    final paneKeys = {
      EduSandboxToy.equation: const ValueKey('edu-sandbox-equation-pane'),
      EduSandboxToy.ink: const ValueKey('edu-sandbox-ink-pane'),
      EduSandboxToy.derivation: const ValueKey('edu-sandbox-derivation-pane'),
    };
    for (final (size, compact, dark, scale, english) in [
      (const Size(320, 640), true, false, 2.0, false),
      (const Size(320, 640), true, false, 2.0, true),
      (const Size(320, 640), true, true, 2.0, true),
      (const Size(768, 1024), false, true, 1.0, false),
      (const Size(1280, 800), false, false, 1.0, true),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      for (final toy in EduSandboxToy.values) {
        await tester.pumpWidget(
          wrap(
            EduOnboardingSandbox(
              key: ValueKey('sandbox-${size.width}x${size.height}-$dark-$english-${toy.id}'),
              initialToy: toy,
              compact: compact,
              english: english,
            ),
            dark: dark,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(paneKeys[toy]!),
          findsOneWidget,
          reason: 'Expected pane for toy=$toy at $size dark=$dark english=$english',
        );
        if (toy == EduSandboxToy.derivation) {
          final wrongChip = find.byKey(const ValueKey('edu-sandbox-deriv-x = 1'));
          await tester.ensureVisible(wrongChip);
          await tester.tap(wrongChip);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('edu-sandbox-deriv-result')), findsOneWidget);
        }
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow at $size toy=$toy compact=$compact dark=$dark scale=$scale english=$english',
        );
      }
    }
  });
}
