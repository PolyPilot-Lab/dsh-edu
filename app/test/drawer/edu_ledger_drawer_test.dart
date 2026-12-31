// DSH-EDU drawer: 「全部原序 / 待独立过」 filter the local study ledger,
// subjects show their pending count, each item its minimal status mark, and
// tapping opens the item's conversation or drafts a continue prompt. With no
// ledger record the ordinary conversation list still shows.

import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/common/capsule_chip.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_filter_bar.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_client/dsh_client.dart' show SessionProjections, SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

const _ledger = StudyLedger(
  items: [
    StudyLedgerItem(
      key: '高数/期末卷-T1',
      subject: '高数',
      title: '期末卷-T1',
      sessionId: 's1',
      status: StudyItemStatus.independentPass,
      assisted: false,
      updatedAt: '2026-12-31T10:00:00Z',
    ),
    StudyLedgerItem(
      key: '高数/期末卷-T2',
      subject: '高数',
      title: '期末卷-T2',
      sessionId: '',
      status: StudyItemStatus.assistedOrGap,
      assisted: true,
      updatedAt: '2026-12-31T10:05:00Z',
      note: '链式求导卡步',
    ),
    StudyLedgerItem(
      key: '高数/期末卷-T3',
      subject: '高数',
      title: '期末卷-T3',
      sessionId: '',
      status: StudyItemStatus.unattempted,
      assisted: false,
      updatedAt: '2026-12-31T10:02:00Z',
    ),
    StudyLedgerItem(
      key: '商法/第2页-案例1',
      subject: '商法',
      title: '第2页-案例1',
      sessionId: '',
      status: StudyItemStatus.selfChecked,
      assisted: false,
      updatedAt: '2026-12-31T09:00:00Z',
    ),
    StudyLedgerItem(
      key: '商法/第4章',
      subject: '商法',
      title: '第4章',
      sessionId: '',
      status: StudyItemStatus.missingSource,
      assisted: false,
      updatedAt: '2026-12-31T09:30:00Z',
    ),
  ],
);

class _RecordingSession extends CurrentSessionController {
  _RecordingSession(this.initial);

  final String? initial;

  @override
  String? build() => initial;

  @override
  void select(String? sessionId) => state = sessionId;
}

SessionSummary _session(String id, String title) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime(2026, 12, 31, 9),
  running: false,
  blank: false,
  agentAvailable: false,
  projections: SessionProjections(1, {'title': title}),
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required StudyLedger ledger,
  List<SessionSummary>? sessions,
  double textScale = 1,
  Size? size,
}) async {
  SharedPreferences.setMockInitialValues({});
  usePhoneSurface(tester);
  if (size != null) tester.view.physicalSize = size * 2;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: const Scaffold(
        body: Column(
          children: [
            DrawerFilterBar(),
            Expanded(child: _DrawerList()),
          ],
        ),
      ),
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => ledger),
        sessionsProvider.overrideWith(() => FakeSessions(sessions ?? const [])),
        currentSessionProvider.overrideWith(() => _RecordingSession(null)),
        pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
        unreadSessionIdsProvider.overrideWithValue(const {}),
      ],
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return ProviderScope.containerOf(tester.element(find.byType(DrawerFilterBar)));
}

/// DrawerSessionList needs a close callback; the widget itself is const-free,
/// so a thin wrapper keeps the test tree readable.
class _DrawerList extends StatelessWidget {
  const _DrawerList();

  @override
  Widget build(BuildContext context) => DrawerSessionList(onClose: () {}, now: sampleNow);
}

void main() {
  testWidgets('subjects show pending counts and each item its minimal status mark', (tester) async {
    await _pump(tester, ledger: _ledger);
    expect(find.text('全部原序'), findsOneWidget);
    expect(find.text('待独立过 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-subject-高数')), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-subject-商法')), findsOneWidget);
    expect(find.text('2 题待独立过'), findsOneWidget);
    expect(find.text('1 题待独立过'), findsOneWidget);
    expect(find.text('○ 未做'), findsOneWidget);
    expect(find.text('◐ 受助或有漏'), findsOneWidget);
    expect(find.text('✓ 独立过'), findsOneWidget);
    expect(find.text('？ 缺资料'), findsOneWidget);
    expect(find.text('已自核'), findsOneWidget);
  });

  testWidgets('待独立过 filters the question list to pending items; 全部原序 restores it', (tester) async {
    await _pump(tester, ledger: _ledger);
    await tester.tap(find.widgetWithText(CapsuleChoiceChip, '待独立过 3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T1')), findsNothing);
    expect(find.byKey(const ValueKey('ledger-item-商法/第2页-案例1')), findsNothing);
    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T2')), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T3')), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-item-商法/第4章')), findsOneWidget);
    expect(find.text('✓ 独立过'), findsNothing);
    expect(find.text('已自核'), findsNothing);

    await tester.tap(find.widgetWithText(CapsuleChoiceChip, '全部原序'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T1')), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-item-商法/第2页-案例1')), findsOneWidget);
  });

  testWidgets('tapping an item opens its listed session, else drafts a continue prompt', (tester) async {
    final container = await _pump(
      tester,
      ledger: _ledger,
      sessions: [_session('s1', '高数期末复习')],
    );

    await tester.tap(find.byKey(const ValueKey('ledger-item-高数/期末卷-T1')));
    await tester.pump();
    expect(container.read(currentSessionProvider), 's1');
    expect(container.read(composerInsertProvider), isNull);

    await tester.tap(find.byKey(const ValueKey('ledger-item-高数/期末卷-T2')));
    await tester.pump();
    expect(container.read(currentSessionProvider), isNull);
    final insert = container.read(composerInsertProvider);
    expect(insert, isNotNull);
    expect(insert!.sessionId, isNull);
    expect(insert.token, contains('高数/期末卷-T2'));
  });

  testWidgets('no ledger record: the ordinary conversation list still shows', (tester) async {
    await _pump(
      tester,
      ledger: StudyLedger.empty,
      sessions: [_session('s1', '高数期末复习'), _session('s2', '商法案例课')],
    );
    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T1')), findsNothing);
    expect(find.text('高数期末复习'), findsOneWidget);
    expect(find.text('商法案例课'), findsOneWidget);
    expect(find.text('全部原序'), findsOneWidget);
    expect(find.text('待独立过'), findsOneWidget);
  });

  testWidgets('no overflow on a small screen at large text', (tester) async {
    await _pump(tester, ledger: _ledger, size: const Size(320, 640), textScale: 1.8);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('ledger-item-高数/期末卷-T2')), findsOneWidget);
  });
}
