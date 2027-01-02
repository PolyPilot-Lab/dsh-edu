import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_cheatsheet_exporter.dart';
import 'package:dsh_app/edu/edu_feynman_session.dart';
import 'package:dsh_app/edu/edu_focus_timer.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/session_search.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/edu/edu_command_palette.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_focus_pill.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/edu/edu_pdf_page_picker.dart';
import 'package:dsh_app/ui/settings/search/settings_search_page.dart';
import 'package:dsh_app/ui/shell/session_search_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../search/support.dart';
import '../shell/golden_harness.dart';
import '../support/test_fonts.dart';

EduBoardDoc _sampleBoardDoc() {
  const step = EduBoardStep(
    id: 's1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.concept,
    title: '求导',
    body: '计算切线斜率',
  );
  return const EduBoardDoc(
    id: 'focus-test-board',
    title: '导数切线',
    columns: [
      EduBoardColumn(id: 'c1', title: '推导', steps: [step]),
    ],
    steps: [step],
  );
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Soft-keyboard focus hygiene across EDU navigation', () {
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

    testWidgets('opening SessionSearchPage unfocuses home input, autofocuses search, and back does not revive home', (
      tester,
    ) async {
      final host = await pumpSearchHost(tester);

      // Search input still receives autofocus after unfocusing the underlying route.
      final searchField = tester.widget<TextField>(
        find.descendant(of: find.byType(SessionSearchPage), matching: find.byType(TextField)),
      );
      expect(searchField.focusNode?.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      // Concise EDU empty state without duplicating the placeholder or wrapping a widow char.
      expect(find.text('搜索学习记录'), findsOneWidget);
      expect(find.text('按课题标题与讲解内容查找'), findsOneWidget);

      await tester.tap(find.byTooltip(appL10n.commonBack));
      await tester.pumpAndSettle();
      expect(host.homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(host.picked(), isNull);
    });

    testWidgets('Escape pops SessionSearchPage and picking a result returns its id without reviving home input', (
      tester,
    ) async {
      final host = await pumpSearchHost(tester);

      // Escape key works cleanly through PopScope and does not revive home input.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SessionSearchPage), findsNothing);
      expect(host.homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(host.picked(), isNull);

      // Re-focus home input, reopen search, and pick a result.
      host.homeFocus.requestFocus();
      await tester.pump();
      expect(host.homeFocus.hasFocus, isTrue);

      await tester.tap(find.text('打开搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '登录');
      await tester.pump();
      await tester.tap(find.text('修复登录按钮重复提交'));
      await tester.pumpAndSettle();

      expect(find.byType(SessionSearchPage), findsNothing);
      expect(host.picked(), 's1');
      expect(host.homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(host.homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('SettingsSearchPage autofocuses search and popping unfocuses without reviving home input', (
      tester,
    ) async {
      final homeFocus = FocusNode();
      addTearDown(homeFocus.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduEditionProvider.overrideWithValue(true),
            localConnectionProvider.overrideWith(FakeConnection.new),
            sessionsProvider.overrideWith(() => SearchSessions(const [], const [])),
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
                      onPressed: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        Navigator.of(context).push(SettingsSearchPage.route());
                      },
                      child: const Text('打开设置搜索'),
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

      await tester.tap(find.text('打开设置搜索'));
      await tester.pumpAndSettle();
      expect(homeFocus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);

      Navigator.of(tester.element(find.byType(SettingsSearchPage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsSearchPage), findsNothing);
      expect(homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('pushing EduBoardPage after unfocus gives board route focus and does not revive home input on pop', (
      tester,
    ) async {
      final homeFocus = FocusNode();
      addTearDown(homeFocus.dispose);
      final doc = _sampleBoardDoc();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(true)],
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
                      onPressed: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        Navigator.of(context).push(EduBoardPage.route(doc: doc));
                      },
                      child: const Text('打开白板'),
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

      await tester.tap(find.text('打开白板'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(homeFocus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      final boardContext = tester.element(find.byType(EduBoardPage));
      expect(FocusScope.of(boardContext).hasFocus, isTrue);

      Navigator.of(boardContext).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(homeFocus.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNot(homeFocus));
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('mounting EduBoardPage(embedded: true) beside a focused sibling TextField does not steal focus', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);

      final siblingFocus = FocusNode();
      addTearDown(siblingFocus.dispose);
      final doc = _sampleBoardDoc();
      var showSplit = false;
      late StateSetter setHostState;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(true)],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: withTestFonts(buildDarkTheme()),
            home: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return Scaffold(
                  body: Row(
                    children: [
                      SizedBox(
                        width: 360,
                        child: TextField(key: const ValueKey('sibling-composer'), focusNode: siblingFocus),
                      ),
                      if (showSplit) Expanded(child: EduBoardPage(doc: doc, embedded: true)),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      siblingFocus.requestFocus();
      await tester.pump();
      expect(siblingFocus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      // Auto-mounting or remounting the split-pane whiteboard must not steal the sibling composer's focus.
      setHostState(() => showSplit = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(siblingFocus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });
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
