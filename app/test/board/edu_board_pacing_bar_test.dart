import 'package:dsh_app/edu/edu_lesson_pacing.dart';
import 'package:dsh_app/ui/board/edu_board_pacing_bar.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('interactive pacing bar transitions depth, queues during busy state, shows check reminder, undo & reset', (
    tester,
  ) async {
    var paceState = const EduLessonPaceState(activeStepIndex: 2);
    var busy = false;
    final emittedCommands = <EduPaceCommand>[];
    late StateSetter rebuildHost;

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuildHost = setState;
              return Center(
                child: EduBoardPacingBar(
                  state: paceState,
                  busy: busy,
                  onPaceChanged: (transition) {
                    emittedCommands.add(transition.command);
                    setState(() => paceState = transition.state);
                  },
                  onUndo: () => setState(() => paceState = paceState.undo()),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initial default state: 重点过.
    expect(find.text('重点过'), findsOneWidget);
    expect(find.text('快点'), findsOneWidget);
    expect(find.text('慢点'), findsOneWidget);
    expect(find.text('来一道'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-pacing-reset')), findsNothing);

    // Tap `快点` -> 精简过.
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-faster')));
    await tester.pumpAndSettle();
    expect(find.text('精简过'), findsOneWidget);
    expect(emittedCommands.last.action, EduPaceAction.compress);
    expect(find.byKey(const ValueKey('edu-board-pacing-reset')), findsOneWidget);

    // Tap `快点` again while `精简过` -> 精简过 · 收尾.
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-faster')));
    await tester.pumpAndSettle();
    expect(find.text('精简过 · 收尾'), findsOneWidget);
    expect(emittedCommands.last.action, EduPaceAction.wrapUp);

    // Enter busy state (streaming): taps MUST STILL queue locally without blocking!
    rebuildHost(() => busy = true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-pacing-queued-badge')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-slower')));
    await tester.pumpAndSettle();
    expect(find.text('重点过'), findsOneWidget);
    expect(find.text('已排队 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-question')));
    await tester.pumpAndSettle();
    expect(find.text('已排队 2'), findsOneWidget);
    expect(find.text('来一道 (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-pacing-check-reminder')), findsOneWidget);
    expect(find.textContaining('保留第 3 步进度'), findsOneWidget);
    expect(paceState.queuedCommands, hasLength(2));

    // Undo removes the queued check request cleanly (both counter and queued badge).
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-pacing-check-reminder')), findsNothing);
    expect(find.text('已排队 1'), findsOneWidget);
    expect(paceState.queuedCommands, hasLength(1));

    // Reset returns to default state cleanly.
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-slower')));
    await tester.pumpAndSettle();
    expect(find.text('拆细讲'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-reset')));
    await tester.pumpAndSettle();
    expect(find.text('重点过'), findsOneWidget);
    expect(paceState.isDefault, isTrue);
  });

  testWidgets('disabled state suppresses taps while busy state permits queuing', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduBoardPacingBar(
            state: const EduLessonPaceState(),
            enabled: false,
            onPaceChanged: (_) => tapped++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-faster')));
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-slower')));
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-question')));
    await tester.pump();
    expect(tapped, 0);
  });

  testWidgets('stays overflow-free across compact phone and tablet widths, light & dark/chalk themes, and 1.3x text scale', (
    tester,
  ) async {
    final busyState = const EduLessonPaceState(activeStepIndex: 4)
        .slower(queueIfBusy: true)
        .state
        .requestOneQuestion(queueIfBusy: true)
        .state;

    for (final brightness in Brightness.values) {
      for (final width in [300.0, 360.0, 720.0]) {
        await tester.binding.setSurfaceSize(Size(width, 640));
        await tester.pumpWidget(
          MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            darkTheme: withTestFonts(buildDarkTheme()),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(8),
                child: EduBoardPacingBar(
                  state: busyState,
                  busy: true,
                  onPaceChanged: (_) {},
                  onUndo: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'RenderFlex overflow at width=$width brightness=$brightness',
        );
      }
    }
    await tester.binding.setSurfaceSize(null);
  });
}
