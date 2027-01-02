import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/desktop/ui/desktop_title_bar.dart' show desktopUsesMeta;
import 'package:dsh_app/edu/edu_cheatsheet_exporter.dart';
import 'package:dsh_app/edu/edu_feynman_session.dart';
import 'package:dsh_app/edu/edu_focus_timer.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/account_notices_state.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/session_search.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/account/account_page.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/focus_hygiene.dart';
import 'package:dsh_app/ui/edu/edu_command_palette.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_focus_pill.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/edu/edu_pdf_page_picker.dart';
import 'package:dsh_app/ui/settings/appearance/appearance_page.dart';
import 'package:dsh_app/ui/settings/search/settings_search_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/shell/adaptive/adaptive_layout.dart';
import 'package:dsh_app/ui/shell/adaptive/open_detail.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/session_search_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/web/dsh_web_launcher.dart' show NoDshWeb, dshWebAccessProvider;
import 'package:dsh_client/dsh_client.dart'
    show AccountNotification, AccountNotificationAction, AccountNotificationTarget;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show FixedSession, testApp;
import '../desktop/support.dart';
import '../search/support.dart';
import '../shell/adaptive/support.dart';
import '../shell/golden_harness.dart';
import '../support/test_fonts.dart';

const _sampleBoardJson = r'''{
  "id": "focus-test-board",
  "title": "导数切线",
  "reveal": "all",
  "columns": [
    {
      "id": "c1",
      "title": "推导",
      "steps": [
        {
          "id": "s1",
          "kind": "concept",
          "title": "求导",
          "body": "计算切线斜率"
        }
      ]
    }
  ]
}''';

class _SeededAccountNotices extends AccountNoticesController {
  _SeededAccountNotices(this._initial);

  final List<AccountNotification> _initial;

  @override
  List<AccountNotification> build() => _initial;

  @override
  void displayed(String id) {}

  @override
  void acted(String id) {
    state = [
      for (final notice in state)
        if (notice.id != id) notice,
    ];
  }
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _sendDesktopCommand(WidgetTester tester, LogicalKeyboardKey key) async {
  final modifier = desktopUsesMeta ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(modifier);
  await _pumpFrames(tester);
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });
  tearDown(thawClocks);

  group('Scoped editable-focus dismissal preserves focus scopes and desktop shortcuts', () {
    testWidgets('dismissEditableFocus only unfocuses editable text fields and never climbs out of FocusScopeNode', (
      tester,
    ) async {
      final scopeNode = FocusScopeNode(debugLabel: 'inner-scope');
      final hostFocus = FocusNode(debugLabel: 'shortcut-host');
      final fieldFocus = FocusNode(debugLabel: 'editable-field');
      final selectableFocus = FocusNode(debugLabel: 'selectable-text');
      addTearDown(() {
        scopeNode.dispose();
        hostFocus.dispose();
        fieldFocus.dispose();
        selectableFocus.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FocusScope(
              node: scopeNode,
              child: Column(
                children: [
                  Focus(focusNode: hostFocus, child: const SizedBox(width: 10, height: 10)),
                  TextField(focusNode: fieldFocus),
                  SelectableText('只读文本', focusNode: selectableFocus),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Focusing an editable TextField: dismissEditableFocus releases it to its enclosing FocusScopeNode.
      fieldFocus.requestFocus();
      await tester.pump();
      expect(fieldFocus.hasFocus, isTrue);
      expect(dismissEditableFocus(), isTrue);
      await tester.pump();
      expect(fieldFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, same(scopeNode));
      expect(scopeNode.hasFocus, isTrue);

      // Calling dismissEditableFocus again on a FocusScopeNode must NOT climb to rootScope.
      expect(dismissEditableFocus(), isFalse);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(scopeNode));
      expect(scopeNode.hasFocus, isTrue);

      // Non-editable Focus node (e.g. DesktopFrame shortcut host) must remain focused.
      hostFocus.requestFocus();
      await tester.pump();
      expect(hostFocus.hasFocus, isTrue);
      expect(dismissEditableFocus(), isFalse);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(hostFocus));

      // Read-only SelectableText must not be cleared.
      selectableFocus.requestFocus();
      await tester.pump();
      expect(selectableFocus.hasFocus, isTrue);
      expect(dismissEditableFocus(), isFalse);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(selectableFocus));
    });

    testWidgets(
      'opening split whiteboard on desktop preserves DesktopShortcuts from launch focus and after composer focus',
      (tester) async {
        useDesktop(tester, const Size(1280, 800));

        await tester.pumpWidget(
          desktopApp(
            overrides: [
              ...desktopOverrides(session: 's1'),
              eduEditionProvider.overrideWithValue(true),
              studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
            ],
          ),
        );
        await _pumpFrames(tester);

        // 1. From initial launch focus (DesktopFrame's autofocus host, no TextField focused):
        // tapping the header whiteboard button opens split whiteboard without detaching DesktopShortcuts.
        await tester.tap(find.byTooltip('打开无限白板'));
        await _pumpFrames(tester);
        expect(find.byType(EduBoardPage), findsOneWidget);

        await _sendDesktopCommand(tester, LogicalKeyboardKey.comma);
        expect(find.byType(SettingsScreen), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(tester);
        expect(find.byType(SettingsScreen), findsNothing);

        // 2. Close split whiteboard, focus the real chat composer, then reopen split whiteboard
        // (first call unfocuses composer to the route FocusScopeNode; a repeated non-route open
        // leaves that scope intact so DesktopShortcuts stays active).
        final closeSplitBoard = find.descendant(
          of: find.byType(EduBoardPage),
          matching: find.byTooltip('收起白板'),
        );
        await tester.tap(closeSplitBoard);
        await _pumpFrames(tester);
        final composerField = find.byType(TextField).first;
        await tester.tap(composerField);
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.tap(find.byTooltip('打开无限白板'));
        await _pumpFrames(tester);
        expect(find.byType(EduBoardPage), findsOneWidget);
        expect(tester.testTextInput.isVisible, isFalse);

        // Close and reopen twice more while primaryFocus is already a FocusScopeNode:
        // raw primaryFocus?.unfocus() climbs out of ChatScreen's route scope and DesktopFrame's
        // inner section FocusScope into homeRouteScope (above DesktopShortcuts), killing shortcuts.
        final chatContext = tester.element(find.byType(ChatScreen));
        for (var i = 0; i < 2; i++) {
          await tester.tap(closeSplitBoard);
          await _pumpFrames(tester);
          await tester.tap(find.byTooltip('打开无限白板'));
          await _pumpFrames(tester);
          expect(FocusScope.of(chatContext).hasFocus, isTrue, reason: 'cycle $i must stay inside chat route scope');
        }

        // DesktopShortcuts must still open SessionSearchPage on Ctrl/Cmd+K.
        await _sendDesktopCommand(tester, LogicalKeyboardKey.keyK);
        expect(find.byType(SessionSearchPage), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(tester);
        expect(find.byType(SessionSearchPage), findsNothing);
      },
    );

    testWidgets('HomeShell non-route drawer open and DSH Web rail action keep route FocusScope focused', (
      tester,
    ) async {
      // 900x700 is WindowClass.expanded with sidebarFits=false -> shows AdaptiveRail (rail-web)
      // while keeping overlay drawer behavior for onMenu.
      useWindow(tester, const Size(900, 700));
      final chatFocus = FocusNode();
      addTearDown(chatFocus.dispose);
      late VoidCallback openDrawer;

      await tester.pumpWidget(
        testApp(
          HomeShell(
            chatBuilder: (onMenu) {
              openDrawer = onMenu;
              return Scaffold(
                body: Center(
                  child: TextField(key: const ValueKey('home-chat-input'), focusNode: chatFocus),
                ),
              );
            },
          ),
          brightness: Brightness.light,
          overrides: [
            ...homeOverrides(session: 's1', prefs: const LayoutPrefs(loaded: true, sidebarOpen: false, panelOpen: false)),
            eduEditionProvider.overrideWithValue(false),
            dshWebAccessProvider.overrideWithValue(const NoDshWeb('offline')),
          ],
        ),
      );
      await _pumpFrames(tester);

      final homeContext = tester.element(find.byType(HomeShell));
      chatFocus.requestFocus();
      await tester.pump();
      expect(chatFocus.hasFocus, isTrue);

      // Opening the overlay drawer unfocuses the editable field without escaping HomeShell's FocusScope.
      openDrawer();
      await _pumpFrames(tester);
      expect(chatFocus.hasFocus, isFalse);
      expect(FocusScope.of(homeContext).hasFocus, isTrue);
      expect(FocusManager.instance.primaryFocus, isNot(FocusManager.instance.rootScope));

      // Tapping the scrim closes the drawer while keeping HomeShell's FocusScope active.
      await tester.tapAt(const Offset(800, 350));
      await _pumpFrames(tester);
      expect(FocusScope.of(homeContext).hasFocus, isTrue);

      // Triggering DrawerDestination.web (NoDshWeb shows a snackbar without pushing a route)
      // when primaryFocus is already HomeShell's FocusScopeNode must not climb to rootScope.
      await tester.tap(find.byKey(const ValueKey('rail-web')));
      await _pumpFrames(tester);
      expect(find.text('offline'), findsOneWidget);
      expect(FocusScope.of(homeContext).hasFocus, isTrue);
      expect(FocusManager.instance.primaryFocus, isNot(FocusManager.instance.rootScope));
    });
  });

  group('Real route-transition focus hygiene across touched production surfaces', () {
    Future<({FocusNode homeFocus, String? Function() picked})> pumpSearchHost(WidgetTester tester) async {
      final homeFocus = FocusNode();
      addTearDown(homeFocus.dispose);
      String? pickedId;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduEditionProvider.overrideWithValue(true),
            localConnectionProvider.overrideWith(FakeConnection.new),
            sessionsProvider.overrideWith(() => SearchSessions(sampleSearchSessions(), const [])),
            sessionContentSearchProvider.overrideWithValue(FakeContentSearch()),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: withTestFonts(buildDarkTheme()),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    TextField(key: const ValueKey('home-field'), focusNode: homeFocus),
                    ElevatedButton(
                      onPressed: () async => pickedId = await showSessionSearch(context),
                      child: const Text('打开搜索'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      homeFocus.requestFocus();
      await tester.pump();
      expect(homeFocus.hasFocus, isTrue);

      await tester.tap(find.text('打开搜索'));
      await tester.pumpAndSettle();
      expect(homeFocus.hasFocus, isFalse);

      return (homeFocus: homeFocus, picked: () => pickedId);
    }

    testWidgets(
      'showSessionSearch unfocuses home input, PopScope unfocuses search on pop frame, and back does not revive home',
      (tester) async {
        final host = await pumpSearchHost(tester);

        final searchPageElement = tester.element(find.byType(SessionSearchPage));
        final searchField = tester.widget<TextField>(
          find.descendant(of: find.byType(SessionSearchPage), matching: find.byType(TextField)),
        );
        expect(searchField.focusNode?.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(searchField.decoration?.hintText, '搜索科目、课题与历史记录');
        expect(find.byType(SearchResultTile), findsWidgets);

        await tester.tap(find.byTooltip(searchPageElement.l10n.commonBack));
        // Assert immediately on the pop frame while SessionSearchPage is still mounted
        // (before reverse transition completion triggers State.dispose).
        await tester.pump();
        expect(find.byType(SessionSearchPage), findsOneWidget);
        expect(searchField.focusNode?.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        await tester.pumpAndSettle();
        expect(find.byType(SessionSearchPage), findsNothing);
        expect(host.homeFocus.hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
        expect(tester.testTextInput.isVisible, isFalse);
        expect(host.picked(), isNull);
      },
    );

    testWidgets('SessionSearchPage Escape and result pick both unfocus via PopScope without reviving home input', (
      tester,
    ) async {
      final host = await pumpSearchHost(tester);
      final searchField = tester.widget<TextField>(
        find.descendant(of: find.byType(SessionSearchPage), matching: find.byType(TextField)),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(SessionSearchPage), findsOneWidget);
      expect(searchField.focusNode?.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.pumpAndSettle();
      expect(find.byType(SessionSearchPage), findsNothing);
      expect(host.homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(host.picked(), isNull);

      host.homeFocus.requestFocus();
      await tester.pump();
      expect(host.homeFocus.hasFocus, isTrue);

      await tester.tap(find.text('打开搜索'));
      await tester.pumpAndSettle();
      final secondSearchField = tester.widget<TextField>(
        find.descendant(of: find.byType(SessionSearchPage), matching: find.byType(TextField)),
      );
      await tester.enterText(find.byType(TextField).last, '登录');
      await tester.pump();
      await tester.tap(find.text('修复登录按钮重复提交'));
      await tester.pump();
      expect(find.byType(SessionSearchPage), findsOneWidget);
      expect(secondSearchField.focusNode?.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.pumpAndSettle();
      expect(find.byType(SessionSearchPage), findsNothing);
      expect(host.picked(), 's1');
      expect(host.homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets(
      'HomeShell persistent sidebar opens SettingsSearchPage without reviving chat focus, unfocuses on result drill-down, and PopScope unfocuses before dispose',
      (tester) async {
        useWindow(tester, const Size(1024, 768));
        final chatFocus = FocusNode();
        addTearDown(chatFocus.dispose);

        await tester.pumpWidget(
          testApp(
            HomeShell(
              chatBuilder: (_) => Scaffold(
                body: Center(
                  child: TextField(key: const ValueKey('sidebar-chat-field'), focusNode: chatFocus),
                ),
              ),
            ),
            brightness: Brightness.light,
            overrides: [
              ...homeOverrides(session: 's1', prefs: const LayoutPrefs(loaded: true, sidebarOpen: true)),
              eduEditionProvider.overrideWithValue(true),
              studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
            ],
          ),
        );
        await _pumpFrames(tester);

        chatFocus.requestFocus();
        await tester.pump();
        expect(chatFocus.hasFocus, isTrue);

        // Long-pressing the settings button in IdentityBar triggers HomeShell._openDestination(settingsSearch)
        // directly while chatFocus still holds editable focus.
        await tester.longPress(find.bySemanticsLabel('设置'));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsSearchPage), findsOneWidget);
        expect(chatFocus.hasFocus, isFalse);

        final searchField = tester.widget<TextField>(
          find.descendant(of: find.byType(SettingsSearchPage), matching: find.byType(TextField)),
        );
        expect(searchField.focusNode?.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        // Forward drill-down into a settings search result must release _focus so Back does not revive the keyboard.
        await tester.enterText(
          find.descendant(of: find.byType(SettingsSearchPage), matching: find.byType(TextField)),
          '深色模式',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('设置 › 外观 › 主题'));
        await tester.pumpAndSettle();
        expect(find.byType(AppearancePage), findsOneWidget);
        expect(searchField.focusNode?.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        Navigator.of(tester.element(find.byType(AppearancePage))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(AppearancePage), findsNothing);
        expect(searchField.focusNode?.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // Re-focus settings search, then pop: PopScope must unfocus on the pop frame before State.dispose().
        searchField.focusNode!.requestFocus();
        await tester.pump();
        expect(searchField.focusNode?.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        Navigator.of(tester.element(find.byType(SettingsSearchPage))).pop();
        await tester.pump();
        expect(find.byType(SettingsSearchPage), findsOneWidget);
        expect(searchField.focusNode?.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        await _pumpFrames(tester);
        expect(find.byType(SettingsSearchPage), findsNothing);
        expect(chatFocus.hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, isNot(chatFocus));
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );

    testWidgets(
      'tapping real EduBoardBlock on phone pushes EduBoardPage, unfocuses sibling input, and does not revive it on pop',
      (tester) async {
        usePhoneSurface(tester);
        final homeFocus = FocusNode();
        addTearDown(homeFocus.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [eduEditionProvider.overrideWithValue(true)],
            child: MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('zh'),
              theme: withTestFonts(buildDarkTheme()),
              home: Scaffold(
                body: ListView(
                  children: [
                    TextField(key: const ValueKey('board-host-input'), focusNode: homeFocus),
                    const EduBoardBlock(source: _sampleBoardJson),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        homeFocus.requestFocus();
        await tester.pump();
        expect(homeFocus.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.tap(find.text('导数切线'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(EduBoardPage), findsOneWidget);
        expect(homeFocus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        final boardContext = tester.element(find.byType(EduBoardPage));
        expect(FocusScope.of(boardContext).hasFocus, isTrue);

        Navigator.of(boardContext).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(EduBoardPage), findsNothing);
        expect(homeFocus.hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, isNot(homeFocus));
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );

    testWidgets('openAdaptiveDetail dismisses editable focus on both phone page and medium sheet presentations', (
      tester,
    ) async {
      for (final (label, size, expectedPresentation) in [
        ('phone', const Size(390, 844), DetailPresentation.page),
        ('medium', const Size(700, 900), DetailPresentation.sheet),
      ]) {
        useWindow(tester, size);
        final homeFocus = FocusNode(debugLabel: 'detail-home-$label');
        addTearDown(homeFocus.dispose);
        DetailPresentation? opened;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentSessionProvider.overrideWith(() => FixedSession('s1')),
              layoutPrefsProvider.overrideWith(() => FixedLayoutPrefs(const LayoutPrefs(loaded: true))),
            ],
            child: MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('zh'),
              theme: withTestFonts(buildDarkTheme()),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      TextField(key: ValueKey('detail-input-$label'), focusNode: homeFocus),
                      ElevatedButton(
                        onPressed: () {
                          opened = openAdaptiveDetail(
                            context,
                            sessionId: 's1',
                            page: (_) => const Scaffold(body: Center(child: Text('详情页'))),
                            sheet: (_) => const Material(child: Center(child: Text('详情弹层'))),
                          );
                        },
                        child: const Text('打开详情'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        homeFocus.requestFocus();
        await tester.pump();
        expect(homeFocus.hasFocus, isTrue, reason: label);

        await tester.tap(find.text('打开详情'));
        await tester.pumpAndSettle();
        expect(opened, expectedPresentation, reason: label);
        expect(homeFocus.hasFocus, isFalse, reason: label);
        expect(tester.testTextInput.isVisible, isFalse, reason: label);

        final detailText = expectedPresentation == DetailPresentation.page ? '详情页' : '详情弹层';
        Navigator.of(tester.element(find.text(detailText))).pop();
        await tester.pumpAndSettle();
        expect(homeFocus.hasFocus, isFalse, reason: label);
        expect(FocusManager.instance.primaryFocus, isNot(homeFocus), reason: label);
        expect(tester.testTextInput.isVisible, isFalse, reason: label);
      }
    });

    testWidgets(
      'AccountNoticeCard pushes AccountPage without reviving chat focus and delayed drawer close keeps AccountPage scope focused',
      (tester) async {
        usePhoneSurface(tester);
        final chatFocus = FocusNode();
        addTearDown(chatFocus.dispose);

        const notice = AccountNotification(
          id: 'notice-1',
          createdAt: '2026-10-23T12:00:00Z',
          displayUntil: null,
          title: '账号提醒',
          body: '请查看账号状态',
          actions: [
            AccountNotificationAction(
              label: '前往账号',
              style: 'primary',
              target: AccountNotificationTarget.account,
            ),
          ],
        );

        await tester.pumpWidget(
          testApp(
            HomeShell(
              initiallyOpen: true,
              chatBuilder: (_) => Scaffold(
                body: Center(
                  child: TextField(key: const ValueKey('notice-chat-field'), focusNode: chatFocus),
                ),
              ),
            ),
            brightness: Brightness.light,
            overrides: [
              ...homeOverrides(session: 's1', prefs: const LayoutPrefs(loaded: true, sidebarOpen: false)),
              eduEditionProvider.overrideWithValue(true),
              studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
              accountNoticesProvider.overrideWith(() => _SeededAccountNotices(const [notice])),
            ],
          ),
        );
        await _pumpFrames(tester);

        // Even if the underlying chat input currently holds focus, tapping AccountNoticeCard's
        // account action releases editable focus before pushing AccountPage.
        chatFocus.requestFocus();
        await tester.pump();
        expect(chatFocus.hasFocus, isTrue);

        await tester.tap(find.text('前往账号'));
        await _pumpFrames(tester);
        expect(find.byType(AccountPage), findsOneWidget);
        expect(chatFocus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // Let the delayed drawer close (AppMotion.slow) fire while AccountPage is on top:
        // HomeShell._slideClosed must snap behind without detaching AccountPage's FocusScope.
        await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
        await _pumpFrames(tester, 10);
        final accountContext = tester.element(find.byType(AccountPage));
        expect(FocusScope.of(accountContext).hasFocus, isTrue);
        expect(FocusManager.instance.primaryFocus, isNot(FocusManager.instance.rootScope));

        Navigator.of(accountContext).pop();
        await _pumpFrames(tester);
        expect(find.byType(AccountPage), findsNothing);
        expect(chatFocus.hasFocus, isFalse);
        expect(FocusManager.instance.primaryFocus, isNot(chatFocus));
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );
  });

  group('Transparent and custom-chrome EDU bottom sheets suppress global floating drag handle', () {
    Future<void> verifyNoFloatingHandle(
      WidgetTester tester,
      Future<void> Function(BuildContext context) openSheet,
    ) async {
      usePhoneSurface(tester);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: withTestFonts(buildDarkTheme()),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => openSheet(context),
                child: const Text('打开弹层'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('打开弹层'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(sheet.showDragHandle, isFalse);
    }

    testWidgets('showEduMicroRetestSheet disables system drag handle', (tester) async {
      await verifyNoFloatingHandle(
        tester,
        (context) => showEduMicroRetestSheet(
          context,
          enableCountdownTimer: false,
          items: [
            EduMicroRetestItem(
              id: 'math/q1',
              subject: '高数',
              prompt: '计算 lim(x->0) sin(x)/x',
              expectedAnswer: '1',
            ),
          ],
        ),
      );
    });

    testWidgets('showEduFeynmanSheet disables system drag handle', (tester) async {
      final session = EduFeynmanSession.standalone(
        title: '拉格朗日中值定理',
        referenceExplanation: '闭区间连续，开区间可导。',
      );
      await verifyNoFloatingHandle(
        tester,
        (context) => showEduFeynmanSheet(context, initialSession: session),
      );
    });

    testWidgets('showEduFocusControlSheet disables system drag handle', (tester) async {
      final controller = EduFocusTimerController();
      addTearDown(controller.dispose);
      await verifyNoFloatingHandle(
        tester,
        (context) => showEduFocusControlSheet(context, controller: controller),
      );
    });

    testWidgets('showEduPdfPagePicker disables system drag handle', (tester) async {
      await verifyNoFloatingHandle(
        tester,
        (context) => showEduPdfPagePicker(
          context,
          fileName: 'notes.pdf',
          pdfBytes: Uint8List.fromList('%PDF-1.7'.codeUnits),
          desktopOverride: true,
        ),
      );
    });

    testWidgets('showEduCheatSheetPreviewSheet disables system drag handle', (tester) async {
      await verifyNoFloatingHandle(
        tester,
        (context) => showEduCheatSheetPreviewSheet(
          context,
          entries: const [
            EduCheatSheetEntry(
              subject: '高等数学',
              title: '等价无穷小',
              formula: 'sin(x) ~ x',
              keyIdea: '加减法不可随意替换',
              masteryScore: 0.4,
            ),
          ],
        ),
      );
    });

    testWidgets('EduBoardPage closed-book gate modal disables system drag handle', (tester) async {
      usePhoneSurface(tester);
      final doc = parseEduBoard(r'''{
        "id": "closed_book_handle_test",
        "title": "闭卷弹层测试",
        "subject": "高等数学",
        "reveal": "all",
        "columns": [
          {
            "id": "c1",
            "title": "推导",
            "steps": [
              {
                "id": "s1",
                "kind": "concept",
                "title": "分数换小数",
                "body": "分子分母同乘 125",
                "closedBook": {
                  "variantKey": "cb_v1",
                  "stem": "计算 3/8 的小数形式",
                  "kind": "calculation",
                  "expectedAnswer": "3/8",
                  "hint": "0.375"
                }
              }
            ]
          }
        ]
      }''')!;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(true)],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: withTestFonts(buildDarkTheme()),
            home: EduBoardPage(doc: doc),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-closed-book')));
      await tester.pumpAndSettle();

      final sheet = tester.widget<BottomSheet>(find.byType(BottomSheet));
      expect(sheet.showDragHandle, isFalse);
    });
  });
}
