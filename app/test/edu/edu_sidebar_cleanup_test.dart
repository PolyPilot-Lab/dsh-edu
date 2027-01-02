import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedBookshelfNotifier extends EduBookshelfNotifier {
  _FixedBookshelfNotifier(this.initial);

  final EduBookshelfState initial;

  @override
  EduBookshelfState build() => initial;

  void setShelf(EduBookshelfState next) => state = next;
}

class _StoppedRuntime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() =>
      const LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.installed));

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'SessionsDrawer auto-collapses to 1 expanded subject, hides duplicate 我的书桌 & idle 学伴已就绪 on Home Desk, and omits 已导入',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 844);
      addTearDown(tester.view.reset);

      final harness = ChatHarness(
        states: {
          's1': const ChatState(loading: false, title: '微积分求导'),
        },
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2026, 12, 31, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      const bookshelf = EduBookshelfState(
        activeSubjectId: 'subj-ai',
        books: [
          EduSubjectBook(
            id: 'subj-math',
            name: '高数 / 线代',
            updatedAt: '2026-12-31T10:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-img',
                fileName: 'Screenshot_20270101.png',
                format: 'image',
                importedAt: '2026-12-31T10:00:00Z',
                questionCount: 0,
              ),
            ],
          ),
          EduSubjectBook(
            id: 'subj-ai',
            name: '人工智能',
            updatedAt: '2026-12-31T09:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-ai',
                fileName: '第4章-生成式人工智能.pdf',
                format: 'pdf',
                importedAt: '2026-12-31T09:00:00Z',
                questionCount: 4,
              ),
            ],
          ),
          EduSubjectBook(
            id: 'subj-sig',
            name: '信号与系统',
            updatedAt: '2026-12-31T08:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-sig',
                fileName: '傅里叶变换.pdf',
                format: 'pdf',
                importedAt: '2026-12-31T08:00:00Z',
                questionCount: 2,
              ),
            ],
          ),
        ],
      );

      // Every single subject has pending ledger items — auto-collapse must STILL expand only activeSubjectId.
      const ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高数 / 线代/T1',
            subject: '高数 / 线代',
            title: 'T1',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-31T10:00:00Z',
          ),
          StudyLedgerItem(
            key: '人工智能/T2',
            subject: '人工智能',
            title: 'T2',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-31T09:00:00Z',
          ),
          StudyLedgerItem(
            key: '信号与系统/T3',
            subject: '信号与系统',
            title: 'T3',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-31T08:00:00Z',
          ),
        ],
      );

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(
              width: 300,
              child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
            ),
          ),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            workspacesProvider.overrideWith(_FakeWorkspaces.new),
            eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(bookshelf)),
            studyLedgerProvider.overrideWith((ref) async => ledger),
          ],
        ),
      );
      await pumpFrames(tester, 8);

      // On Home Desk (currentSession == null):
      // 1. No duplicate 我的书桌 studio header or idle 学伴已就绪 footer text.
      expect(find.byKey(const ValueKey('edu-bookshelf-header')), findsNothing);
      expect(find.byKey(const ValueKey('edu-drawer-go-desk')), findsNothing);
      expect(find.text('学伴已就绪'), findsNothing);

      // 2. Only activeSubjectId ('subj-ai') is expanded; others are auto-collapsed.
      expect(find.byKey(const ValueKey('edu-material-mat-ai')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-mat-img')), findsNothing);
      expect(find.byKey(const ValueKey('edu-material-mat-sig')), findsNothing);

      // 3. Plain Chinese labels replace jargon.
      expect(find.text('待练 (3)'), findsOneWidget);
      expect(find.text('待复测 (3)'), findsNothing);
      expect(find.text('需再练'), findsOneWidget);
      expect(find.text('◐ 受助或有漏'), findsNothing);

      // 4. Merged toolbar: 导入资料 + overflow menu button (not 3 exposed icon buttons).
      expect(find.text('导入资料'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-drawer-more-actions')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-drawer-add-subject')), findsNothing);
      expect(find.byKey(const ValueKey('edu-drawer-batch-import')), findsNothing);

      // 5. Expanding 高数 / 线代 shows Screenshot without useless 已导入 meta text
      //    and clean Semantics (no trailing comma) in BOTH list and icon-grid modes.
      await tester.tap(find.byKey(const ValueKey('edu-subject-header-subj-math')));
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-material-mat-img')), findsOneWidget);
      expect(find.text('已导入'), findsNothing);
      expect(find.bySemanticsLabel('Screenshot_20270101.png'), findsOneWidget);

      // Verify overflow menu trigger exposes button semantics + label, and toggle to grid view.
      final moreFinder = find.byKey(const ValueKey('edu-drawer-more-actions'));
      final moreSem = tester.getSemantics(moreFinder);
      expect(moreSem.label, contains('更多操作'));
      expect(moreSem.flagsCollection.isButton, isTrue);
      await tester.tap(moreFinder);
      await pumpFrames(tester, 6);
      await tester.tap(find.byKey(const ValueKey('edu-bookshelf-view-toggle')));
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-material-grid-tile-mat-img')), findsOneWidget);
      expect(find.text('已导入'), findsNothing);
      expect(find.bySemanticsLabel('Screenshot_20270101.png，图片'), findsOneWidget);

      // 6. Entering an active session reveals the 回书桌 studio header shortcut,
      //    and tapping 回书桌 clears currentSessionProvider and closes the drawer.
      var closeCalls = 0;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(
              width: 300,
              child: SessionsDrawer(onClose: () => closeCalls++, onOpen: (_) {}),
            ),
          ),
          overrides: [
            ...harness.overrides,
            eduEditionProvider.overrideWithValue(true),
            workspacesProvider.overrideWith(_FakeWorkspaces.new),
            eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(bookshelf)),
            studyLedgerProvider.overrideWith((ref) async => ledger),
          ],
        ),
      );
      await pumpFrames(tester, 6);
      final container = ProviderScope.containerOf(tester.element(find.byType(SessionsDrawer)));
      container.read(currentSessionProvider.notifier).select('s1');
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-bookshelf-header')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-drawer-go-desk')), findsOneWidget);
      expect(find.text('回书桌'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-drawer-go-desk')));
      await pumpFrames(tester, 6);
      expect(container.read(currentSessionProvider), isNull);
      expect(closeCalls, 1);
    },
  );

  testWidgets(
    'external activeSubjectId switch and archiving the only expanded subject auto-collapse cleanly and clear consumed focus',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 844);
      addTearDown(tester.view.reset);

      const shelfInitial = EduBookshelfState(
        activeSubjectId: 'subj-a',
        books: [
          EduSubjectBook(
            id: 'subj-a',
            name: '高等数学',
            updatedAt: '2026-12-31T10:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-a',
                fileName: '高数讲义.pdf',
                format: 'pdf',
                importedAt: '2026-12-31T10:00:00Z',
              ),
            ],
          ),
          EduSubjectBook(
            id: 'subj-b',
            name: '线性代数',
            updatedAt: '2026-12-31T09:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-b',
                fileName: '线代讲义.pdf',
                format: 'pdf',
                importedAt: '2026-12-31T09:00:00Z',
              ),
            ],
          ),
          EduSubjectBook(
            id: 'subj-c',
            name: '概率论',
            updatedAt: '2026-12-31T08:00:00Z',
            materials: [
              EduMaterialRecord(
                id: 'mat-c',
                fileName: '概率讲义.pdf',
                format: 'pdf',
                importedAt: '2026-12-31T08:00:00Z',
              ),
            ],
          ),
        ],
      );

      final showDrawer = ValueNotifier<bool>(true);
      addTearDown(showDrawer.dispose);

      await tester.pumpWidget(
        testApp(
          ValueListenableBuilder<bool>(
            valueListenable: showDrawer,
            builder: (_, open, _) => Scaffold(
              body: open
                  ? SizedBox(
                      width: 300,
                      child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
                    )
                  : const Text('closed'),
            ),
          ),
          overrides: [
            ...ChatHarness(connected: false, runtime: _StoppedRuntime.new).overrides,
            eduEditionProvider.overrideWithValue(true),
            workspacesProvider.overrideWith(_FakeWorkspaces.new),
            eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(shelfInitial)),
            studyLedgerProvider.overrideWith((_) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 8);

      final container = ProviderScope.containerOf(tester.element(find.byType(SessionsDrawer)));
      final notifier = container.read(eduBookshelfProvider.notifier) as _FixedBookshelfNotifier;

      // Stopped local runtime (non-ok tone) still shows StatusDot + status label in IdentityBar.
      expect(find.byType(StatusDot), findsWidgets);
      expect(find.text(appL10n.commonStopped), findsOneWidget);

      // Focus subject A from Home Desk (consumed once), then manually expand B.
      container.read(eduBookshelfFocusSubjectProvider.notifier).focus('subj-a');
      await pumpFrames(tester, 4);
      expect(container.read(eduBookshelfFocusSubjectProvider)?.consumed, isTrue);

      await tester.tap(find.byKey(const ValueKey('edu-subject-header-subj-b')));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu-material-mat-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-mat-b')), findsOneWidget);

      // External activeSubjectId change (e.g. import/new subject C) overrides
      // _userTouchedExpansion, collapses A & B, expands only C, and clears consumed focus.
      notifier.setShelf(shelfInitial.copyWith(activeSubjectId: 'subj-c'));
      await pumpFrames(tester, 6);
      expect(container.read(eduBookshelfFocusSubjectProvider), isNull);
      expect(find.byKey(const ValueKey('edu-material-mat-c')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-mat-a')), findsNothing);
      expect(find.byKey(const ValueKey('edu-material-mat-b')), findsNothing);

      // Archiving the only expanded subject (C) with a stale/missing activeSubjectId
      // falls back to subjects.first (A) instead of leaving 0 expanded subjects.
      notifier.setShelf(
        EduBookshelfState(
          activeSubjectId: 'stale-missing',
          books: [
            shelfInitial.books[0],
            shelfInitial.books[1],
            shelfInitial.books[2].copyWith(archived: true),
          ],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-material-mat-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-mat-c')), findsNothing);

      // Closing and reopening the phone drawer respects the active subject without reverting to stale focus.
      notifier.setShelf(shelfInitial.copyWith(activeSubjectId: 'subj-b'));
      showDrawer.value = false;
      await pumpFrames(tester, 4);
      showDrawer.value = true;
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-material-mat-b')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-mat-a')), findsNothing);
    },
  );

  testWidgets('overflow menu opens with zero overflow at 320dp and 2.5x text scale', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    const shelf = EduBookshelfState(
      activeSubjectId: 'subj-a',
      books: [EduSubjectBook(id: 'subj-a', name: '高等数学', updatedAt: '2026-12-31T10:00:00Z')],
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SizedBox(
            width: 280,
            child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
          ),
        ),
        overrides: [
          ...ChatHarness().overrides,
          eduEditionProvider.overrideWithValue(true),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(shelf)),
          studyLedgerProvider.overrideWith((_) async => StudyLedger.empty),
        ],
      ),
    );
    await pumpFrames(tester, 6);

    await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
    await pumpFrames(tester, 6);
    expect(tester.takeException(), isNull);
    final batchText = find.text('批量导入');
    expect(batchText, findsOneWidget);
    expect(MediaQuery.textScalerOf(tester.element(batchText)).scale(10), closeTo(25.0, 0.01));
    expect(find.text('新建科目'), findsOneWidget);
  });
}
