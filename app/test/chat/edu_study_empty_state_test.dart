// DSH-EDU empty chat state: the 「继续上次」 study capsule follows the local
// ledger (hidden with no record), the three starter cards stay clean on a
// small screen with large text.

import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const _ledger = StudyLedger(
  items: [
    StudyLedgerItem(
      key: '高数/期末卷-3',
      subject: '高数',
      title: '期末卷-3',
      sessionId: 's1',
      status: StudyItemStatus.assistedOrGap,
      assisted: true,
      updatedAt: '2026-12-31T10:00:00Z',
    ),
    StudyLedgerItem(
      key: '商法/第2页-案例1',
      subject: '商法',
      title: '第2页-案例1',
      sessionId: 's2',
      status: StudyItemStatus.selfChecked,
      assisted: false,
      updatedAt: '2026-12-31T09:00:00Z',
    ),
  ],
);

Widget _state({required StudyLedger ledger, ValueChanged<StudyLedgerItem>? onResume, double textScale = 1}) =>
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(
            alignment: const Alignment(0, -0.25),
            child: SingleChildScrollView(
              child: ChatEmptyState(
                connected: true,
                onSuggestion: (_) {},
                suggestions: eduDefaultSuggestions,
                tips: eduDefaultTips(),
                onResumeLast: onResume ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );

List<Override> _overrides(StudyLedger ledger) => [
  studyLedgerProvider.overrideWith((ref) async => ledger),
];

void main() {
  testWidgets('shows 继续上次：科目·题号 from the ledger and taps resume', (tester) async {
    usePhoneView(tester);
    StudyLedgerItem? resumed;
    await tester.pumpWidget(
      testApp(_state(ledger: _ledger, onResume: (item) => resumed = item), overrides: _overrides(_ledger)),
    );
    await pumpFrames(tester, 8);

    expect(find.byKey(const ValueKey('edu-resume-last')), findsOneWidget);
    expect(find.text('继续上次：高数·期末卷-3'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-resume-last')));
    await tester.pump();
    expect(resumed?.key, '高数/期末卷-3');
  });

  testWidgets('hides the capsule when the ledger has no record', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(testApp(_state(ledger: StudyLedger.empty), overrides: _overrides(StudyLedger.empty)));
    await pumpFrames(tester, 8);

    expect(find.byKey(const ValueKey('edu-resume-last')), findsNothing);
    expect(find.textContaining('继续上次'), findsNothing);
    // Starter cards remain available.
    expect(find.text('发/拍一道卡住的题'), findsOneWidget);
    expect(find.text('直接查讲义原页'), findsOneWidget);
    expect(find.text('期末按科看待独立过'), findsOneWidget);
    expect(find.text('交互白板教程'), findsOneWidget);
  });

  testWidgets('hides the capsule when the empty state was not wired for resume', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: Center(child: ChatEmptyState(connected: true, onSuggestion: _noop, suggestions: eduDefaultSuggestions))),
        overrides: _overrides(_ledger),
      ),
    );
    await pumpFrames(tester, 8);
    expect(find.byKey(const ValueKey('edu-resume-last')), findsNothing);
  });

  testWidgets('no overflow on a narrow screen at large text with the capsule and cards', (tester) async {
    usePhoneView(tester);
    tester.view.physicalSize = const Size(320, 640) * 2;
    await tester.pumpWidget(
      testApp(_state(ledger: _ledger, textScale: 1.8), overrides: _overrides(_ledger)),
    );
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('edu-resume-last')), findsOneWidget);
  });

  testWidgets('compactRail renders eduDefaultSuggestions including 交互白板教程 at 256dp with zero overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(256, 818);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(
            child: ChatEmptyState(
              connected: true,
              onSuggestion: _noop,
              suggestions: eduDefaultSuggestions,
              tips: eduDefaultTips(),
              compactRail: true,
              onResumeLast: (_) {},
            ),
          ),
        ),
        overrides: _overrides(_ledger),
      ),
    );
    await pumpFrames(tester, 8);
    expect(tester.takeException(), isNull);
    expect(find.text('交互白板教程'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-resume-last')), findsOneWidget);
  });

  testWidgets('wide tablet renders EduBoardHeroTile above 3 study quick cards and wires open & lecture CTAs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 818);
    addTearDown(tester.view.reset);

    var opens = 0;
    var lectures = 0;
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: Scaffold(
              body: SingleChildScrollView(
                child: ChatEmptyState(
                  connected: true,
                  onSuggestion: _noop,
                  suggestions: eduDefaultSuggestions,
                  tips: eduDefaultTips(),
                  onOpenBoard: () => opens++,
                  onStartBoardLecture: () => lectures++,
                  onResumeLast: (_) {},
                ),
              ),
            ),
          ),
        ),
        brightness: Brightness.dark,
        overrides: _overrides(_ledger),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('edu-board-hero-tile')), findsOneWidget);
    expect(find.byType(EduBoardHeroTile), findsOneWidget);
    expect(find.text('发/拍一道卡住的题'), findsOneWidget);
    expect(find.text('直接查讲义原页'), findsOneWidget);
    expect(find.text('期末按科看待独立过'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
    await tester.pump();
    expect(opens, 1);

    await tester.tap(find.byKey(const ValueKey('edu-board-hero-start-lecture')));
    await tester.pump();
    expect(lectures, 1);
  });
}

void _noop(ChatSuggestion _) {}
