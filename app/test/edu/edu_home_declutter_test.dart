import 'dart:async';

import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../desktop/support.dart' show desktopApp, desktopOverrides, useDesktop;
import '../shell/adaptive/support.dart' show freezeClocks, thawClocks;

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedLayoutPrefs extends LayoutPrefsController {
  _FixedLayoutPrefs({this.initialSidebarOpen = true});

  final bool initialSidebarOpen;

  @override
  LayoutPrefs build() => LayoutPrefs(sidebarOpen: initialSidebarOpen, panelOpen: false, loaded: true);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);
}

class _FixedBookshelfNotifier extends EduBookshelfNotifier {
  _FixedBookshelfNotifier(this.initial, {this.onSetActive});

  final EduBookshelfState initial;
  final Future<void> Function(String? subjectId)? onSetActive;

  @override
  EduBookshelfState build() => initial;

  @override
  Future<void> setActiveSubject(String? subjectId) async {
    if (onSetActive != null) {
      await onSetActive!(subjectId);
    }
    state = state.copyWith(activeSubjectId: subjectId);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ModelChip effort suffix hygiene', () {
    testWidgets('hides · 不思考 on header ModelChip in EDU mode for off/none/blank', (tester) async {
      final harness = ChatHarness();
      for (final offValue in ['off', 'none', 'OFF', '  ']) {
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: Center(
                child: ModelChip(
                  selection: ModelSelection(
                    provider: 'deepseek',
                    model: 'deepseek-v41-flash',
                    reasoningEffort: offValue,
                  ),
                  onSelected: (_) {},
                ),
              ),
            ),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
            ],
          ),
        );
        await pumpFrames(tester);

        expect(find.text('V41 Flash'), findsOneWidget);
        expect(find.textContaining('不思考'), findsNothing);
      }
    });

    testWidgets('keeps · 不思考 on header ModelChip when eduEditionProvider is false', (tester) async {
      final harness = ChatHarness();
      for (final offValue in ['off', 'none']) {
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: Center(
                child: ModelChip(
                  selection: ModelSelection(
                    provider: 'deepseek',
                    model: 'deepseek-v41-flash',
                    reasoningEffort: offValue,
                  ),
                  onSelected: (_) {},
                ),
              ),
            ),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(false),
            ],
          ),
        );
        await pumpFrames(tester);

        expect(find.textContaining('V41 Flash'), findsOneWidget);
        expect(find.textContaining('不思考'), findsOneWidget);
      }
    });

    testWidgets('keeps · 高 suffix on header ModelChip when active thinking depth is selected', (tester) async {
      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Center(
              child: ModelChip(
                selection: const ModelSelection(
                  provider: 'deepseek',
                  model: 'deepseek-v4-pro',
                  reasoningEffort: 'high',
                ),
                onSelected: (_) {},
              ),
            ),
          ),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      expect(find.textContaining('V4 Pro'), findsOneWidget);
      expect(find.textContaining('高'), findsOneWidget);
    });
  });

  group('ChatHeader hideIdleStatus', () {
    testWidgets('a completed turn keeps its live announcement without visually flashing idle status', (tester) async {
      await tester.pumpWidget(testApp(
        const Scaffold(
          body: ChatHeader(
            title: '代数',
            status: HeaderStatus(StatusTone.ok, '学伴在线', spoken: '讲解已结束'),
            hideIdleStatus: true,
          ),
        ),
        overrides: ChatHarness().overrides,
      ));
      await pumpFrames(tester);
      expect(find.bySemanticsLabel('讲解已结束'), findsOneWidget);
      expect(find.text('学伴在线'), findsNothing);
      expect(find.byType(StatusDot), findsNothing);
    });

    testWidgets('omits idle ok status line when hideIdleStatus is true, shows warn, sessionStatus, and detail', (
      tester,
    ) async {
      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '我的书桌',
                status: HeaderStatus(StatusTone.ok, '学伴在线'),
                hideIdleStatus: true,
              ),
            ),
          ),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      expect(find.text('我的书桌'), findsOneWidget);
      expect(find.text('学伴在线'), findsNothing);
      expect(find.byType(StatusDot), findsNothing);

      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '我的书桌',
                status: HeaderStatus(StatusTone.warn, '连接已断开'),
                hideIdleStatus: true,
              ),
            ),
          ),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);

      expect(find.text('连接已断开'), findsOneWidget);
      expect(find.byType(StatusDot), findsOneWidget);

      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '我的书桌',
                status: HeaderStatus(StatusTone.ok, '学伴在线'),
                sessionStatus: HeaderStatus(StatusTone.busy, '正在板书'),
                hideIdleStatus: true,
              ),
            ),
          ),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);
      expect(find.textContaining('正在板书'), findsOneWidget);

      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '我的书桌',
                status: HeaderStatus(StatusTone.ok, '学伴在线'),
                detail: '中继连接',
                hideIdleStatus: true,
              ),
            ),
          ),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester);
      expect(find.textContaining('中继连接'), findsOneWidget);
    });
  });

  group('HomeShell EDU Home Desk declutter', () {
    testWidgets('a 320dp desk without a board card keeps the header board action', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(testApp(
        const HomeShell(),
        overrides: [
          ...ChatHarness().overrides,
          eduEditionProvider.overrideWithValue(true),
          workspacesProvider.overrideWith(_FakeWorkspaces.new),
          layoutPrefsProvider.overrideWith(() => _FixedLayoutPrefs(initialSidebarOpen: false)),
        ],
      ));
      await pumpFrames(tester, 8);
      expect(find.byType(EduStudyDesk), findsOneWidget);
      expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsNothing);
      expect(find.byKey(const ValueKey('chat-edu-board')).hitTestable(), findsOneWidget);
    });

    testWidgets(
      'hides duplicate board header button, subject shelf & intake card when sidebar is open, restores them when collapsed or in session',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1024, 768);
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
          activeSubjectId: 'subj-math',
          books: [
            EduSubjectBook(id: 'subj-math', name: '高等数学', updatedAt: '2026-12-31T10:00:00Z'),
            EduSubjectBook(id: 'subj-la', name: '线性代数', updatedAt: '2026-12-31T09:00:00Z'),
          ],
        );

        await tester.pumpWidget(
          testApp(
            MediaQuery(
              data: const MediaQueryData(size: Size(1024, 768), disableAnimations: true),
              child: const HomeShell(),
            ),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
              workspacesProvider.overrideWith(_FakeWorkspaces.new),
              layoutPrefsProvider.overrideWith(() => _FixedLayoutPrefs(initialSidebarOpen: true)),
              eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(bookshelf)),
            ],
          ),
        );
        await pumpFrames(tester, 8);

        final container = ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

        // On Home Desk with persistent sidebar open: zero duplicate shelf, intake card, board button, or idle status.
        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byKey(const ValueKey('persistent-sidebar')), findsOneWidget);
        expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
        expect(find.text('学伴在线'), findsNothing);
        expect(find.byKey(EduStudyDesk.importCardKey), findsNothing);
        expect(find.text('科目书架'), findsNothing);
        final other = find.byKey(const ValueKey('edu-subject-header-subj-la'));
        await tester.ensureVisible(other);
        await tester.tap(other);
        await pumpFrames(tester);
        expect(container.read(eduBookshelfProvider).activeSubjectId, 'subj-la');

        // Collapsing sidebar restores horizontal subject shelf & intake card on Home Desk.
        await container.read(layoutPrefsProvider.notifier).setSidebarOpen(false);
        await pumpFrames(tester, 8);

        expect(find.text('科目书架'), findsOneWidget);
        expect(find.text('2 科'), findsOneWidget);
        expect(find.byKey(EduStudyDesk.importCardKey), findsOneWidget);

        // Entering an active session brings back the header board toggle button,
        // and sidebar subject headers can expand AND collapse again without sticking.
        container.read(currentSessionProvider.notifier).select('s1');
        await pumpFrames(tester, 8);

        expect(find.byType(EduStudyDesk), findsNothing);
        expect(find.byKey(const ValueKey('chat-edu-board')), findsOneWidget);

        await container.read(layoutPrefsProvider.notifier).setSidebarOpen(true);
        await pumpFrames(tester, 8);
        final mathHeader = find.byKey(const ValueKey('edu-subject-header-subj-math'));
        final mathSemantics = find.ancestor(of: mathHeader, matching: find.byType(Semantics)).first;
        await tester.ensureVisible(mathHeader);
        expect(tester.widget<Semantics>(mathSemantics).properties.expanded, isFalse);
        await tester.tap(mathHeader);
        await pumpFrames(tester, 4);
        expect(container.read(eduBookshelfProvider).activeSubjectId, 'subj-la');
        expect(tester.widget<Semantics>(mathSemantics).properties.expanded, isTrue);
        await tester.tap(mathHeader);
        await pumpFrames(tester, 4);
        expect(tester.widget<Semantics>(mathSemantics).properties.expanded, isFalse);
      },
    );

    testWidgets('constrained 320dp pane inside a 1024dp viewport keeps header board action', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 768);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        testApp(
          const Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 320, height: 768, child: ChatScreen()),
          ),
          overrides: [
            ...ChatHarness().overrides,
            eduEditionProvider.overrideWithValue(true),
            workspacesProvider.overrideWith(_FakeWorkspaces.new),
          ],
        ),
      );
      await pumpFrames(tester, 8);

      expect(find.byType(EduStudyDesk), findsOneWidget);
      expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsNothing);
      expect(find.byType(EduBoardHeroTile), findsNothing);
      expect(find.byKey(const ValueKey('chat-edu-board')).hitTestable(), findsOneWidget);
    });

    testWidgets('DesktopFrame unfolded sidebar hides desk shelf & import card and syncs subject selection cleanly', (
      tester,
    ) async {
      freezeClocks();
      addTearDown(thawClocks);
      mockClipboard(tester);

      const bookshelf = EduBookshelfState(
        activeSubjectId: 'subj-math',
        books: [
          EduSubjectBook(id: 'subj-math', name: '高等数学', updatedAt: '2026-12-31T10:00:00Z'),
          EduSubjectBook(id: 'subj-la', name: '线性代数', updatedAt: '2026-12-31T09:00:00Z'),
        ],
      );
      const ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/T1',
            subject: '高等数学',
            title: 'T1',
            sessionId: '',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-12-31T10:00:00Z',
          ),
          StudyLedgerItem(
            key: '线性代数/T2',
            subject: '线性代数',
            title: 'T2',
            sessionId: '',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-12-31T09:00:00Z',
          ),
        ],
      );

      for (final size in [const Size(1280, 800), DesktopWindow.minimumSize]) {
        SharedPreferences.setMockInitialValues({});
        useDesktop(tester, size);
        final firstFail = Completer<void>();
        var laAttempts = 0;

        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey(size),
            child: desktopApp(
              overrides: [
                ...desktopOverrides(session: null),
                eduEditionProvider.overrideWithValue(true),
                studyLedgerProvider.overrideWith((_) async => ledger),
                eduBookshelfProvider.overrideWith(
                  () => _FixedBookshelfNotifier(
                    bookshelf,
                    onSetActive: (id) async {
                      if (id == 'subj-la' && laAttempts++ == 0) {
                        await firstFail.future;
                        throw StateError('transient io failure');
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 48));
        }

        final container = ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.text('科目书架'), findsNothing);
        expect(find.byKey(EduStudyDesk.importCardKey), findsNothing);
        expect(find.byKey(EduStudyDesk.importPrimaryKey), findsNothing);

        // Only the active subject starts expanded (#158); tapping the inactive subject
        // expands and triggers selection, and a second tap while the first write is still
        // pending re-triggers selection without collapsing it.
        final laHeader = find.byKey(const ValueKey('edu-subject-header-subj-la'));
        await tester.ensureVisible(laHeader);
        await tester.tap(laHeader);
        await tester.pump();
        // Queue a newer selection before the first attempt fails: stale error must not toast.
        await tester.tap(laHeader);
        await tester.pump();
        firstFail.complete();
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 48));
        }
        expect(container.read(eduBookshelfProvider).activeSubjectId, 'subj-la');
        expect(find.text('科目切换失败，请重试'), findsNothing);

        // Folding DesktopSidebar restores the Home Desk shelf and import entry.
        await tester.tap(find.byTooltip('收起侧栏').first);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 48));
        }
        expect(find.text('科目书架'), findsOneWidget);
        final hasImport =
            find.byKey(EduStudyDesk.importCardKey).evaluate().isNotEmpty ||
            find.byKey(EduStudyDesk.importPrimaryKey).evaluate().isNotEmpty;
        expect(hasImport, isTrue);
      }
    });
  });
}
