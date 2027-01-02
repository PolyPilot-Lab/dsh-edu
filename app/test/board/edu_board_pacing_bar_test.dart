import 'package:dsh_app/edu/edu_lesson_pacing.dart';
import 'package:dsh_app/ui/board/edu_board_pacing_bar.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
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

    // Reset returns to default state cleanly and supersedes prior queued commands.
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-slower')));
    await tester.pumpAndSettle();
    expect(find.text('拆细讲'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-reset')));
    await tester.pumpAndSettle();
    expect(find.text('重点过'), findsOneWidget);
    expect(paceState.isDefault, isTrue);
    expect(paceState.queuedCommands.map((c) => c.action).toList(), [EduPaceAction.reset]);
  });

  testWidgets('disabled state suppresses taps (even when busy) while enabled busy state permits queuing', (tester) async {
    var tapped = 0;
    var undone = 0;
    final nonDefaultState = const EduLessonPaceState().slower().state;

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduBoardPacingBar(
            state: nonDefaultState,
            busy: true,
            enabled: false,
            onPaceChanged: (_) => tapped++,
            onUndo: () => undone++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-faster')));
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-slower')));
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-question')));
    expect(find.byKey(const ValueKey('edu-board-pacing-undo')), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-pacing-reset')), findsNothing);
    await tester.pump();
    expect(tapped, 0);
    expect(undone, 0);

    // Enabled + busy queues directives cleanly without blocking.
    EduPaceTransition? queuedTransition;
    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduBoardPacingBar(
            state: nonDefaultState,
            busy: true,
            enabled: true,
            onPaceChanged: (t) => queuedTransition = t,
            onUndo: () => undone++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-board-pacing-question')));
    await tester.pump();
    expect(queuedTransition, isNotNull);
    expect(queuedTransition!.state.queuedCommands.single.action, EduPaceAction.oneQuestion);
  });

  testWidgets('chalk override switches surface palette independently of ambient theme brightness', (tester) async {
    // chalk: true inside a LIGHT theme must resolve a dark chalk surface & light ink.
    await tester.pumpWidget(
      MaterialApp(
        theme: applyEduStudioTheme(withTestFonts(buildLightTheme())),
        home: Scaffold(
          body: EduBoardPacingBar(
            state: const EduLessonPaceState(),
            chalk: true,
            onPaceChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chalkContainer = tester.widget<Container>(find.byKey(const ValueKey('edu-board-pacing-bar')));
    final chalkBg = (chalkContainer.decoration! as BoxDecoration).color!;
    expect(chalkBg.computeLuminance(), lessThan(0.15));

    // chalk: false inside a DARK theme must resolve a light ivory surface & dark ink.
    await tester.pumpWidget(
      MaterialApp(
        theme: applyEduStudioTheme(withTestFonts(buildDarkTheme())),
        home: Scaffold(
          body: EduBoardPacingBar(
            state: const EduLessonPaceState(),
            chalk: false,
            onPaceChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final lightContainer = tester.widget<Container>(find.byKey(const ValueKey('edu-board-pacing-bar')));
    final lightBg = (lightContainer.decoration! as BoxDecoration).color!;
    expect(lightBg.computeLuminance(), greaterThan(0.70));
  });

  testWidgets('stays overflow-free across compact phone and tablet widths, light & dark/chalk themes, longest badges, and high text scale', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final busyState = const EduLessonPaceState(activeStepIndex: 4)
        .slower(queueIfBusy: true)
        .state
        .slower(queueIfBusy: true)
        .state
        .slower(queueIfBusy: true)
        .state
        .requestOneQuestion(queueIfBusy: true)
        .state;
    final wrapUpBusyNoQueue = const EduLessonPaceState(activeStepIndex: 2).faster().state.faster().state;

    for (final state in [busyState, wrapUpBusyNoQueue]) {
      for (final brightness in Brightness.values) {
        for (final width in [260.0, 300.0, 360.0, 720.0]) {
          await tester.binding.setSurfaceSize(Size(width, 640));
          await tester.pumpWidget(
            MaterialApp(
              theme: applyEduStudioTheme(withTestFonts(buildLightTheme())),
              darkTheme: applyEduStudioTheme(withTestFonts(buildDarkTheme())),
              themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)),
                child: child!,
              ),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(8),
                  child: EduBoardPacingBar(
                    state: state,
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
            reason: 'RenderFlex overflow at width=$width brightness=$brightness state=${state.depth.name}',
          );
        }
      }
    }
  });
}
