import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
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
  _FixedBookshelfNotifier(this.initial);

  final EduBookshelfState initial;

  @override
  EduBookshelfState build() => initial;

  @override
  Future<void> setActiveSubject(String? subjectId) async => state = state.copyWith(activeSubjectId: subjectId);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ModelChip effort suffix hygiene', () {
    testWidgets('hides · 不思考 on header ModelChip when reasoningEffort is off or none', (tester) async {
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
            overrides: harness.overrides,
          ),
        );
        await pumpFrames(tester);

        expect(find.text('V41 Flash'), findsOneWidget);
        expect(find.textContaining('不思考'), findsNothing);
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
    testWidgets('a completed turn keeps its live announcement even on a healthy host', (tester) async {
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
    });

    testWidgets('omits idle ok status line when hideIdleStatus is true, shows warn/session status', (tester) async {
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

        // Entering an active session brings back the header board toggle button.
        container.read(currentSessionProvider.notifier).select('s1');
        await pumpFrames(tester, 8);

        expect(find.byType(EduStudyDesk), findsNothing);
        expect(find.byKey(const ValueKey('chat-edu-board')), findsOneWidget);
      },
    );
  });
}
