import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/common/pressable.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(
  Widget child, {
  double width = 520,
  bool darkTheme = false,
  bool disableAnimations = false,
}) {
  return MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: darkTheme ? buildDarkTheme() : buildLightTheme(),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _drawStroke(
  WidgetTester tester,
  Finder canvasFinder,
  Offset startDeltaFromTopLeft,
  Offset endDeltaFromTopLeft, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
  int pointer = 1,
}) async {
  final topLeft = tester.getTopLeft(canvasFinder);
  final start = topLeft + startDeltaFromTopLeft;
  final end = topLeft + endDeltaFromTopLeft;
  final gesture = await tester.startGesture(start, pointer: pointer, kind: kind);
  await tester.pump();
  for (var i = 1; i <= 5; i++) {
    final t = i / 5;
    await gesture.moveTo(Offset.lerp(start, end, t)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduBoardScratchpad', () {
    testWidgets('expands and collapses cleanly while preserving drawn strokes', (tester) async {
      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 's1',
            promptHint: '先求出 f\'(x) 再代入 x=1',
            onSubmitForCheck: (_, _) {},
          ),
        ),
      );

      // Initially collapsed.
      expect(find.text('我的演算纸'), findsOneWidget);
      expect(find.text('先求出 f\'(x) 再代入 x=1'), findsOneWidget);
      expect(find.byKey(EduBoardScratchpad.canvasKey('s1')), findsNothing);
      expect(find.text('批改这一步'), findsNothing);

      // Expand.
      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s1')));
      await tester.pumpAndSettle();

      expect(find.byKey(EduBoardScratchpad.canvasKey('s1')), findsOneWidget);
      expect(find.text('批改这一步'), findsOneWidget);
      expect(find.text('写完关键一步，点「批改」只点破第一处错'), findsOneWidget);

      // Draw a stroke, then collapse.
      await _drawStroke(
        tester,
        find.byKey(EduBoardScratchpad.canvasKey('s1')),
        const Offset(50, 45),
        const Offset(180, 52),
      );
      expect(find.text('1 笔'), findsOneWidget);

      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s1')));
      await tester.pumpAndSettle();

      expect(find.byKey(EduBoardScratchpad.canvasKey('s1')), findsNothing);
      expect(find.text('已写 1 笔 · 点击继续演算'), findsOneWidget);

      // Re-expand: stroke persists.
      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('s1')));
      await tester.pumpAndSettle();
      expect(find.byKey(EduBoardScratchpad.canvasKey('s1')), findsOneWidget);
      expect(find.text('1 笔'), findsOneWidget);
    });

    testWidgets('non-collapsible mode renders expanded without toggle', (tester) async {
      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 'fixed',
            collapsible: false,
            initiallyExpanded: false,
            onSubmitForCheck: (_, _) {},
          ),
        ),
      );

      expect(find.byKey(EduBoardScratchpad.canvasKey('fixed')), findsOneWidget);
      expect(find.byKey(EduBoardScratchpad.toggleKey('fixed')), findsNothing);
      expect(find.text('批改这一步'), findsOneWidget);
    });

    testWidgets('draws blue/red strokes, supports swept & inverted-stylus erase, and locks board pan', (tester) async {
      final lockEvents = <bool>[];
      List<EduInkStroke>? submittedStrokes;
      Size? submittedSize;

      await tester.pumpWidget(
        _harness(
          EduBoardGestureLock(
            onLockChanged: lockEvents.add,
            child: EduBoardScratchpad(
              stepId: 's2',
              initiallyExpanded: true,
              onSubmitForCheck: (strokes, size) {
                submittedStrokes = strokes;
                submittedSize = size;
              },
            ),
          ),
        ),
      );

      final canvasFinder = find.byKey(EduBoardScratchpad.canvasKey('s2'));

      // 1. Blue stroke (default tool).
      await _drawStroke(tester, canvasFinder, const Offset(50, 40), const Offset(190, 40), pointer: 10);
      expect(lockEvents, contains(true));
      expect(lockEvents.last, isFalse);

      // 2. Red stroke.
      await tester.tap(find.byKey(EduBoardScratchpad.redPenKey('s2')));
      await tester.pumpAndSettle();
      await _drawStroke(tester, canvasFinder, const Offset(50, 110), const Offset(190, 110), pointer: 11);

      await tester.tap(find.byKey(EduBoardScratchpad.submitKey('s2')));
      await tester.pumpAndSettle();
      expect(submittedStrokes, isNotNull);
      expect(submittedStrokes!.map((s) => s.kind).toList(), [EduInkKind.blue, EduInkKind.red]);
      expect(submittedSize, isNotNull);
      expect(submittedSize!.width, greaterThan(0));
      expect(submittedSize!.height, greaterThan(0));

      // 3. Swept eraser across the blue stroke only.
      await tester.tap(find.byKey(EduBoardScratchpad.eraserKey('s2')));
      await tester.pumpAndSettle();
      await _drawStroke(tester, canvasFinder, const Offset(110, 20), const Offset(110, 62), pointer: 12);

      await tester.tap(find.byKey(EduBoardScratchpad.submitKey('s2')));
      await tester.pumpAndSettle();
      expect(submittedStrokes!.map((s) => s.kind).toList(), [EduInkKind.red]);

      // 4. Switch back to blue pen, then erase the red stroke with inverted stylus.
      await tester.tap(find.byKey(EduBoardScratchpad.bluePenKey('s2')));
      await tester.pumpAndSettle();
      await _drawStroke(
        tester,
        canvasFinder,
        const Offset(110, 95),
        const Offset(110, 128),
        kind: PointerDeviceKind.invertedStylus,
        pointer: 13,
      );
      expect(find.text('1 笔'), findsNothing);
    });

    testWidgets('supports undo, redo, clear, and restores cleared strokes on undo', (tester) async {
      final serializedSnapshots = <String>[];
      List<EduInkStroke>? lastSubmitted;

      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 's3',
            initiallyExpanded: true,
            onInkChanged: serializedSnapshots.add,
            onSubmitForCheck: (strokes, _) => lastSubmitted = strokes,
          ),
        ),
      );

      final canvasFinder = find.byKey(EduBoardScratchpad.canvasKey('s3'));
      Pressable submitPressable() => tester.widget<Pressable>(
        find.descendant(
          of: find.byKey(EduBoardScratchpad.submitKey('s3')),
          matching: find.byType(Pressable),
        ),
      );

      // Submit is initially disabled.
      expect(submitPressable().enabled, isFalse);

      // Draw two strokes.
      await _drawStroke(tester, canvasFinder, const Offset(48, 42), const Offset(150, 42), pointer: 20);
      await _drawStroke(tester, canvasFinder, const Offset(48, 92), const Offset(150, 92), pointer: 21);
      expect(find.text('2 笔'), findsOneWidget);
      expect(submitPressable().enabled, isTrue);
      expect(serializedSnapshots, hasLength(2));

      // Undo -> 1 stroke.
      await tester.tap(find.byKey(EduBoardScratchpad.undoKey('s3')));
      await tester.pumpAndSettle();
      expect(find.text('1 笔'), findsOneWidget);

      // Redo -> 2 strokes.
      await tester.tap(find.byKey(EduBoardScratchpad.redoKey('s3')));
      await tester.pumpAndSettle();
      expect(find.text('2 笔'), findsOneWidget);

      // Clear -> 0 strokes, submit disabled again.
      await tester.tap(find.byKey(EduBoardScratchpad.clearKey('s3')));
      await tester.pumpAndSettle();
      expect(find.text('2 笔'), findsNothing);
      expect(submitPressable().enabled, isFalse);
      expect(serializedSnapshots.last, '[]');

      // Undo after clear restores both strokes and re-enables submit.
      await tester.tap(find.byKey(EduBoardScratchpad.undoKey('s3')));
      await tester.pumpAndSettle();
      expect(find.text('2 笔'), findsOneWidget);
      expect(submitPressable().enabled, isTrue);

      await tester.tap(find.byKey(EduBoardScratchpad.submitKey('s3')));
      await tester.pumpAndSettle();
      expect(lastSubmitted, hasLength(2));
    });

    testWidgets('serializes ink via onInkChanged and restores cleanly via initialInkJson', (tester) async {
      final emitted = <String>[];

      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 's4',
            initiallyExpanded: true,
            onInkChanged: emitted.add,
            onSubmitForCheck: (_, _) {},
          ),
        ),
      );

      // No spurious callback on initial mount.
      expect(emitted, isEmpty);

      await _drawStroke(
        tester,
        find.byKey(EduBoardScratchpad.canvasKey('s4')),
        const Offset(45, 50),
        const Offset(170, 75),
        pointer: 30,
      );
      expect(emitted, hasLength(1));

      final verifier = EduInkController()..loadJson(emitted.single);
      expect(verifier.strokes, hasLength(1));
      expect(verifier.strokes.single.points.length, greaterThanOrEqualTo(2));

      // Mount a fresh scratchpad seeded with initialInkJson.
      final restoredEmitted = <String>[];
      List<EduInkStroke>? restoredSubmit;
      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 's4-restored',
            initiallyExpanded: true,
            initialInkJson: emitted.single,
            onInkChanged: restoredEmitted.add,
            onSubmitForCheck: (strokes, _) => restoredSubmit = strokes,
          ),
        ),
      );

      expect(restoredEmitted, isEmpty);
      expect(find.text('1 笔'), findsOneWidget);

      await tester.tap(find.byKey(EduBoardScratchpad.submitKey('s4-restored')));
      await tester.pumpAndSettle();
      expect(restoredSubmit, isNotNull);
      expect(restoredSubmit, hasLength(1));
      expect(restoredSubmit!.single.points.length, verifier.strokes.single.points.length);
    });

    testWidgets('submit pill stays disabled until at least 1 stroke is drawn and emits payload', (tester) async {
      var submitCount = 0;
      List<EduInkStroke> capturedStrokes = const [];
      Size capturedSize = Size.zero;

      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 's5',
            initiallyExpanded: true,
            onSubmitForCheck: (strokes, size) {
              submitCount++;
              capturedStrokes = strokes;
              capturedSize = size;
            },
          ),
        ),
      );

      // Tapping while empty does nothing.
      await tester.tap(find.text('批改这一步'));
      await tester.pumpAndSettle();
      expect(submitCount, 0);

      // Draw one stroke.
      await _drawStroke(
        tester,
        find.byKey(EduBoardScratchpad.canvasKey('s5')),
        const Offset(55, 65),
        const Offset(210, 95),
        pointer: 40,
      );

      // Now tapping 「批改这一步」 succeeds with non-empty stroke list & valid canvas size.
      await tester.tap(find.text('批改这一步'));
      await tester.pumpAndSettle();
      expect(submitCount, 1);
      expect(capturedStrokes, isNotEmpty);
      expect(capturedStrokes.first.points.length, greaterThanOrEqualTo(2));
      expect(capturedSize.width, greaterThan(200));
      expect(capturedSize.height, closeTo(196.0, 0.5));
    });

    testWidgets('renders whiteboard, gridPaper, and dark chalkboard at narrow (320px) & wide widths with zero overflow',
        (tester) async {
      for (final surface in EduBoardSurface.values) {
        for (final width in const [320.0, 620.0]) {
          final id = '${surface.name}-${width.toInt()}';
          await tester.pumpWidget(
            _harness(
              EduBoardScratchpad(
                stepId: id,
                surface: surface,
                promptHint: '写出化简后的中间结果',
                initiallyExpanded: true,
                onSubmitForCheck: (_, _) {},
              ),
              width: width,
              darkTheme: surface.isDarkBoard,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull, reason: 'No overflow on $surface at ${width}px');
          expect(find.text('我的演算纸'), findsOneWidget);
          expect(find.text('批改这一步'), findsOneWidget);
          expect(find.text('写完关键一步，点「批改」只点破第一处错'), findsOneWidget);

          // Draw a stroke to verify stroke counter chip + painted strokes also have zero overflow.
          await _drawStroke(
            tester,
            find.byKey(EduBoardScratchpad.canvasKey(id)),
            const Offset(42, 48),
            const Offset(150, 74),
            pointer: 50 + surface.index * 10 + width.toInt(),
          );
          expect(tester.takeException(), isNull, reason: 'No overflow after drawing on $surface at ${width}px');
          expect(find.text('1 笔'), findsOneWidget);
        }
      }
    });

    testWidgets('respects MediaQuery disableAnimations during expand and collapse', (tester) async {
      await tester.pumpWidget(
        _harness(
          EduBoardScratchpad(
            stepId: 'reduced-motion',
            surface: EduBoardSurface.chalkboard,
            initiallyExpanded: false,
            onSubmitForCheck: (_, _) {},
          ),
          width: 320,
          darkTheme: true,
          disableAnimations: true,
        ),
      );

      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('reduced-motion')));
      // Single pump is enough when animations are disabled.
      await tester.pump();
      expect(find.byKey(EduBoardScratchpad.canvasKey('reduced-motion')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(EduBoardScratchpad.toggleKey('reduced-motion')));
      await tester.pump();
      expect(find.byKey(EduBoardScratchpad.canvasKey('reduced-motion')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
