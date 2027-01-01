import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduBoardWritePace & proportional section timing', () {
    test('default normal pace is calmer than fast, and upstream pace is immediate (0ms)', () {
      const step = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '分步推导',
        formula: "f'(x)=2x",
        body: '把原函数按幂函数求导法则展开，再代入 x=1 得到切线斜率，最后写出点斜式方程。',
      );

      final slowMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.slow);
      final normalMs = EduBoardWritingNotifier.durationMsForStep(step);
      final fastMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.fast);
      final upstreamMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.upstream);

      expect(slowMs, greaterThan(normalMs));
      expect(normalMs, greaterThan(fastMs));
      expect(normalMs, inInclusiveRange(EduBoardWritePace.normal.minMs, EduBoardWritePace.normal.maxMs));
      expect(upstreamMs, 0);
      expect(EduBoardWritePace.upstream.description, contains('上游大模型'));

      // Real 120-char steps must NOT be crushed down to ~5s (which would race at >20 chars/s).
      const longStep = EduBoardStep(
        id: 's-real-long',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '切线方程完整推导',
        formula: "f'(x)=2x \\Rightarrow f'(1)=2",
        body: '第一步按幂函数求导法则写出导函数；第二步把切点横坐标代入导函数求得切线斜率；第三步确认切点纵坐标并带入点斜式方程，最后整理成斜截式。',
      );
      expect(EduBoardWritingNotifier.durationMsForStep(longStep), greaterThanOrEqualTo(10000));
      expect(
        EduBoardWritingNotifier.durationMsForStep(longStep, pace: EduBoardWritePace.slow),
        greaterThanOrEqualTo(16000),
      );
    });

    test('EduBoardWritePaceController hydrates persisted pace and respects race guard', () async {
      SharedPreferences.setMockInitialValues({'edu_board.write_pace.v1': 'slow'});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.normal);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.slow);

      // Local selection wins over stale disk value.
      final raceContainer = ProviderContainer();
      addTearDown(raceContainer.dispose);
      raceContainer.read(eduBoardWritePaceProvider.notifier).select(EduBoardWritePace.upstream);
      await Future<void>.delayed(Duration.zero);
      expect(raceContainer.read(eduBoardWritePaceProvider), EduBoardWritePace.upstream);
    });

    test('EduBoardPlayer respects injected pace preset including upstream 0ms', () {
      const step = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '推导',
        body: '这是一段包含多行讲解的板书内容，用来测试速度档位对书写时长的影响。',
      );
      final doc = EduBoardDoc(
        id: 'b-pace',
        title: 'Pace Test',
        columns: const [
          EduBoardColumn(
            id: 'c1',
            title: 'Col',
            steps: [step],
          ),
        ],
        steps: const [step],
      );

      final normalPlayer = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.normal)..start(nowMs: 0);
      final normalEffects = normalPlayer.onVoiceStarted('s1', nowMs: 100);
      final normalStart = normalEffects.whereType<EduPlayerStartWritingEffect>().single;
      expect(normalStart.durationMs, greaterThan(2600));

      final upstreamPlayer = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.upstream)..start(nowMs: 0);
      final upstreamEffects = upstreamPlayer.onVoiceStarted('s1', nowMs: 100);
      final upstreamStart = upstreamEffects.whereType<EduPlayerStartWritingEffect>().single;
      expect(upstreamStart.durationMs, 0);
    });

    testWidgets('EduBoardCard gives long multi-line body a majority of the writing timeline', (tester) async {
      const longStep = EduBoardStep(
        id: 's-long',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '求导',
        formula: r'\frac{d}{dx}(x^2) = 2x',
        body: '第一步先写出差商，第二步化简分子中的增量项，第三步令增量趋近于零得到导函数，第四步代入具体点求得切线斜率。',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 440,
              child: EduBoardCard(
                step: longStep,
                active: true,
                readingPhase: ReadAloudPhase.idle,
                // At 30% of the step, title + formula are done and body has just begun,
                // leaving ~70% of the step duration dedicated to the multi-line body.
                writeProgress: 0.30,
                writingActive: true,
                onSelect: () {},
                onReadStep: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bodyReveals = tester
          .widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal))
          .where((w) => !w.singleLine)
          .toList();
      // Last non-singleLine reveal is the body; it should still be early (< 25%) at wp=0.30.
      expect(bodyReveals.last.progress, inExclusiveRange(0.0, 0.25));
    });

    testWidgets('InterfacePage renders 4-tier 板书笔画速度 setting in EDU mode and hides it in non-EDU', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 6);

      final paceFinder = find.byKey(const ValueKey('edu-board-write-pace-segment'));
      await tester.scrollUntilVisible(paceFinder, 140, scrollable: find.byType(Scrollable).first);
      await pumpFrames(tester, 2);
      expect(paceFinder, findsOneWidget);
      expect(find.text('板书笔画速度'), findsOneWidget);
      expect(find.textContaining('上游大模型速度'), findsOneWidget);

      await tester.tap(find.text('最快'));
      await pumpFrames(tester, 3);
      final container = ProviderScope.containerOf(tester.element(paceFinder));
      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.upstream);

      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-board-write-pace-segment')), findsNothing);
    });
  });
}
