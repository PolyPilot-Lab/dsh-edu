import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_desk_glass.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

const _sampleLedger = StudyLedger(
  items: [
    StudyLedgerItem(
      key: '高数/第3题',
      subject: '高数',
      title: '第3题',
      sessionId: 'sess-math-3',
      status: StudyItemStatus.assistedOrGap,
      assisted: true,
      updatedAt: '2026-12-31T16:30:00Z',
    ),
    StudyLedgerItem(
      key: '线代/矩阵特征值-1',
      subject: '线代',
      title: '矩阵特征值-1',
      sessionId: 'sess-la-1',
      status: StudyItemStatus.independentPass,
      assisted: false,
      updatedAt: '2026-12-31T12:00:00Z',
    ),
  ],
);

const _sampleSubjects = <EduDeskSubjectChip>[
  EduDeskSubjectChip(id: 'calc', name: '高等数学', pendingCount: 4, dueRetestCount: 1, daysUntilExam: 3, materialCount: 6),
  EduDeskSubjectChip(
    id: 'linear',
    name: '线性代数',
    pendingCount: 2,
    dueRetestCount: 1,
    daysUntilExam: 12,
    materialCount: 4,
  ),
  EduDeskSubjectChip(id: 'prob', name: '概率统计', pendingCount: 0, dueRetestCount: 0, daysUntilExam: 0, materialCount: 5),
];

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

Widget _wrapDesk(
  Widget desk, {
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  double textScale = 1.0,
  bool unboundedScrollHost = false,
  ThemeData? customTheme,
}) {
  Widget body = Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations, textScaler: TextScaler.linear(textScale)),
      child: unboundedScrollHost
          ? Align(
              alignment: const Alignment(0, -0.25),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [desk]),
              ),
            )
          : desk,
    ),
  );

  if (customTheme != null) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: customTheme,
      home: Scaffold(body: body),
    );
  }

  return testApp(Scaffold(body: body), brightness: brightness);
}

void main() {
  group('eduStudyDeskGreeting', () {
    test('returns deterministic concise study headings across all times of day without generic chatbot copy', () {
      final samples = <DateTime, String>{
        DateTime(2026, 4, 12, 7, 30): '早安',
        DateTime(2026, 4, 12, 10, 15): '上午好',
        DateTime(2026, 4, 12, 12, 30): '午安',
        DateTime(2026, 4, 12, 15, 0): '下午好',
        DateTime(2026, 4, 12, 19, 45): '晚上好',
        DateTime(2026, 4, 12, 23, 15): '夜深了',
        DateTime(2026, 4, 13, 1, 10): '夜深了',
      };

      for (final entry in samples.entries) {
        final greeting = eduStudyDeskGreeting(entry.key);
        expect(greeting.headline, entry.value);
        expect(greeting.headline, isNot(contains('今天想做点什么')));
        expect(greeting.subtitle, isEmpty);
        expect(greeting.compactHeadline, isNotEmpty);
        expect(greeting.eyebrow, isNotEmpty);
      }
    });
  });

  for (final width in [599.0, 600.0, 1280.0]) {
    testWidgets('native timed practice opens exactly once at width $width', (tester) async {
      _setViewport(tester, Size(width, 1200));
      var starts = 0;
      final prompts = <String>[];
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            onStartSprint: () => starts++,
            onQuickPrompt: prompts.add,
          ),
          disableAnimations: true,
        ),
      );
      final action = find.byKey(EduStudyDesk.starterSprintKey);
      expect(action, findsOneWidget);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pump();
      expect(starts, 1);
      expect(prompts, isEmpty);
    });
  }

  for (final width in [390.0, 600.0, 1280.0]) {
    testWidgets('empty desk with onStartSprint still renders 考前复习 starter at width $width', (tester) async {
      _setViewport(tester, Size(width, 1200));
      var starts = 0;
      final prompts = <String>[];
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: StudyLedger.empty,
            subjects: const [],
            onToggleStepHint: () {},
            onSearchSource: () {},
            onStartSprint: () => starts++,
            onQuickPrompt: prompts.add,
          ),
          disableAnimations: true,
        ),
      );
      final action = find.byKey(EduStudyDesk.starterSprintKey);
      expect(action, findsOneWidget);
      expect(find.text('考前复习'), findsOneWidget);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pump();
      expect(starts, 1);
      expect(prompts, isEmpty);
    });
  }

  testWidgets('standalone English sprint button uses Exam review matching 考前复习', (tester) async {
    _setViewport(tester, const Size(1024, 900));
    var starts = 0;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('en'),
        theme: testTheme(Brightness.light),
        home: Scaffold(
          body: EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            onStartSprint: () => starts++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(EduStudyDesk.starterSprintKey), findsOneWidget);
    expect(find.text('Exam review'), findsOneWidget);
    expect(find.text('Timed practice'), findsNothing);
    await tester.tap(find.byKey(EduStudyDesk.starterSprintKey));
    await tester.pump();
    expect(starts, 1);
  });

  for (final variant in [EduDeskTheme.soft, EduDeskTheme.bamboo]) {
    for (final width in [390.0, 1280.0]) {
      testWidgets('whiteboard on dark ${variant.name} has readable actions at $width', (tester) async {
        _setViewport(tester, Size(width, 1000));
        final theme = applyEduStudioTheme(buildDarkTheme(), variant: variant);
        await tester.pumpWidget(
          _wrapDesk(
            EduStudyDesk(
              ledger: StudyLedger.empty,
              subjects: const [],
              boardSurface: EduBoardSurface.whiteboard,
              onOpenBoard: () {},
              onStartBoardLecture: () {},
              onStartSprint: () {},
            ),
            customTheme: theme,
            disableAnimations: true,
          ),
        );
        await tester.pump();
        final compact = width < 600;
        final title = tester.widget<Text>(find.text('互动白板').first);
        final bg = compact
            ? theme.colorScheme.surfaceContainer
            : EduBoardTilePalette.of(EduBoardSurface.whiteboard).boardBg;
        expect(contrastRatio(title.style!.color!, bg), greaterThanOrEqualTo(4.5));
        final open = find.byKey(compact ? EduStudyDesk.compactBoardOpenKey : const ValueKey('edu-board-hero-open'));
        final button = tester.widget<OutlinedButton>(open);
        final fill = Color.alphaBlend(button.style!.backgroundColor!.resolve({})!, bg);
        final label = button.style!.foregroundColor!.resolve({})!;
        expect(contrastRatio(label, fill), greaterThanOrEqualTo(4.5));
        final icon = find.descendant(of: open, matching: find.byType(Icon)).first;
        final iconColor = tester.widget<Icon>(icon).color ?? IconTheme.of(tester.element(icon)).color!;
        expect(contrastRatio(iconColor, fill), greaterThanOrEqualTo(3));
        expect(find.byKey(EduStudyDesk.starterSprintKey), findsNothing);
      });
    }
  }

  group('EduStudyDesk viewports & themes (zero overflow)', () {
    final viewports = <({String name, Size size, bool compactRail})>[
      (name: '256dp split rail', size: const Size(256, 768), compactRail: true),
      (name: '390x844 phone', size: const Size(390, 844), compactRail: false),
      (name: '1024x768 tablet', size: const Size(1024, 768), compactRail: false),
      (name: '1280x818 desktop', size: const Size(1280, 818), compactRail: false),
    ];

    for (final vp in viewports) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final themeLabel = brightness == Brightness.dark ? 'dark' : 'light';
        testWidgets('${vp.name} renders cleanly in $themeLabel theme with zero overflow', (tester) async {
          _setViewport(tester, vp.size);
          await tester.pumpWidget(
            _wrapDesk(
              EduStudyDesk(
                ledger: _sampleLedger,
                subjects: _sampleSubjects,
                compactRail: vp.compactRail,
                connected: true,
                now: DateTime(2026, 4, 12, 15, 20),
                onOpenBoard: () {},
                onStartBoardLecture: () {},
                onImportMaterial: () {},
                onStartSprint: () {},
                onToggleStepHint: () {},
                onSearchSource: () {},
                onResumeLast: (_) {},
                onOpenSubject: (_) {},
                onQuickPrompt: (_) {},
                onOpenDueRetest: () {},
              ),
              brightness: brightness,
              disableAnimations: true,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('今天想做点什么？'), findsNothing);
          expect(find.text('下午好'), findsOneWidget);
          expect(find.text('继续：高数·第3题'), findsOneWidget);
          expect(find.text('待复测 (2)'), findsOneWidget);
          expect(find.text('高等数学'), findsOneWidget);
          expect(find.text('解题提示'), findsOneWidget);
          expect(find.text('查找讲义原文'), findsOneWidget);
          expect(find.text('考前复习'), findsOneWidget);

          if (vp.compactRail) {
            expect(find.byType(EduBoardHeroTile), findsNothing);
            expect(find.byKey(EduStudyDesk.importCardKey), findsOneWidget);
          } else if (vp.size.width < 600) {
            expect(find.byType(EduBoardHeroTile), findsNothing);
            expect(find.byKey(EduStudyDesk.importPrimaryKey), findsOneWidget);
            expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsOneWidget);
          } else {
            expect(find.byType(EduBoardHeroTile), findsOneWidget);
            expect(find.byKey(EduStudyDesk.importCardKey), findsOneWidget);
            // Tablet (1024) & desktop (1280) render board hero and intake card side-by-side.
            final boardRect = tester.getRect(find.byKey(EduStudyDesk.boardHeroKey));
            final intakeRect = tester.getRect(find.byKey(EduStudyDesk.importCardKey));
            expect(intakeRect.left, greaterThanOrEqualTo(boardRect.right));
          }
        });
      }
    }

    testWidgets('256dp compactRail harmonizes with chalkboard rail theme without overflow', (tester) async {
      _setViewport(tester, const Size(256, 768));
      final chalkboardTheme = eduBoardRailTheme(testTheme(Brightness.dark), EduBoardSurface.chalkboard);

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            compactRail: true,
            boardSurface: EduBoardSurface.chalkboard,
            now: DateTime(2026, 4, 12, 23, 0),
            onImportMaterial: () {},
            onQuickPrompt: (_) {},
            onStartSprint: () {},
          ),
          customTheme: chalkboardTheme,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('夜深了'), findsOneWidget);
      expect(find.byKey(EduStudyDesk.importCardKey), findsOneWidget);
    });

    testWidgets('handles large text scale (1.5x) on phone and rail and unbounded scroll host cleanly', (tester) async {
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onImportMaterial: () {},
            onStartSprint: () {},
            onResumeLast: (_) {},
            onOpenSubject: (_) {},
            onQuickPrompt: (_) {},
            onOpenDueRetest: () {},
          ),
          textScale: 1.5,
          unboundedScrollHost: true,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      _setViewport(tester, const Size(256, 768));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            compactRail: true,
            now: DateTime(2026, 4, 12, 15, 0),
            onImportMaterial: () {},
            onStartSprint: () {},
            onResumeLast: (_) {},
            onOpenSubject: (_) {},
            onQuickPrompt: (_) {},
            onOpenDueRetest: () {},
          ),
          textScale: 1.5,
          unboundedScrollHost: true,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('degrades gracefully under plain ThemeData without DshColors extension', (tester) async {
      _setViewport(tester, const Size(1024, 768));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            now: DateTime(2026, 4, 12, 10, 0),
            onOpenBoard: () {},
            onImportMaterial: () {},
          ),
          customTheme: ThemeData.light(useMaterial3: true),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(EduBoardHeroTile), findsOneWidget);
    });
  });

  group('EduStudyDesk status strip, shelf & callbacks', () {
    testWidgets('wires resume, due retest, subject chips, import and board on desktop', (tester) async {
      _setViewport(tester, const Size(1280, 818));

      StudyLedgerItem? resumed;
      String? openedSubject;
      final prompts = <String>[];
      var boardOpens = 0;
      var boardLectures = 0;
      var imports = 0;
      var sprints = 0;
      var hints = 0;
      var searches = 0;
      var dueRetests = 0;

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () => boardOpens++,
            onStartBoardLecture: () => boardLectures++,
            onImportMaterial: () => imports++,
            onStartSprint: () => sprints++,
            onToggleStepHint: () => hints++,
            onSearchSource: () => searches++,
            onResumeLast: (item) => resumed = item,
            onOpenSubject: (id) => openedSubject = id,
            onQuickPrompt: prompts.add,
            onOpenDueRetest: () => dueRetests++,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      // Resume last pill
      await tester.tap(find.byKey(EduStudyDesk.resumePillKey));
      await tester.pump();
      expect(resumed?.key, '高数/第3题');

      // Due retest warm amber pill
      await tester.tap(find.byKey(EduStudyDesk.dueRetestPillKey));
      await tester.pump();
      expect(dueRetests, 1);

      // Whiteboard hero actions
      await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
      await tester.pump();
      expect(boardOpens, 1);

      await tester.tap(find.byKey(const ValueKey('edu-board-hero-start-lecture')));
      await tester.pump();
      expect(boardLectures, 1);

      // Tactile intake card
      await tester.tap(find.byKey(EduStudyDesk.importCardKey));
      await tester.pump();
      expect(imports, 1);

      // Subject shelf chips + countdown/pending metadata
      expect(find.text('3天后考'), findsOneWidget);
      expect(find.text('今日考'), findsOneWidget);
      expect(find.text('待练 4 · 复测 1'), findsOneWidget);
      expect(find.text('5 份资料'), findsOneWidget);
      await tester.tap(find.byKey(EduStudyDesk.subjectChipKey('linear')));
      await tester.pump();
      expect(openedSubject, 'linear');

      // 3 focused study starter pills
      await tester.tap(find.byKey(EduStudyDesk.starterHintKey));
      await tester.pump();
      await tester.tap(find.byKey(EduStudyDesk.starterSourceKey));
      await tester.pump();
      expect(hints, 1);
      expect(searches, 1);
      expect(prompts, isEmpty);

      await tester.tap(find.byKey(EduStudyDesk.starterSprintKey));
      await tester.pump();
      expect(sprints, 1);
    });

    testWidgets('wires phone primary import CTA and compact board card actions', (tester) async {
      _setViewport(tester, const Size(390, 844));

      var imports = 0;
      var boardOpens = 0;
      var boardLectures = 0;
      String? fallbackSprintPrompt;

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: StudyLedger.empty,
            subjects: const [],
            now: DateTime(2026, 4, 12, 22, 30),
            onOpenBoard: () => boardOpens++,
            onStartBoardLecture: () => boardLectures++,
            onImportMaterial: () => imports++,
            onQuickPrompt: (prompt) => fallbackSprintPrompt = prompt,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      // Status pills are hidden when there is nothing to resume or retest.
      expect(find.byKey(EduStudyDesk.resumePillKey), findsNothing);
      expect(find.byKey(EduStudyDesk.dueRetestPillKey), findsNothing);

      // Empty subject shelf displays the subtle 1-line guidance copy.
      expect(find.byKey(EduStudyDesk.subjectShelfEmptyKey), findsOneWidget);
      expect(find.text('导入资料后按科目整理'), findsOneWidget);

      await tester.tap(find.byKey(EduStudyDesk.importPrimaryKey));
      await tester.pump();
      expect(imports, 1);

      await tester.tap(find.byKey(EduStudyDesk.compactBoardLectureKey));
      await tester.pump();
      expect(boardLectures, 1);

      await tester.tap(find.byKey(EduStudyDesk.compactBoardOpenKey));
      await tester.pump();
      expect(boardOpens, 1);

      for (final label in ['解题提示', '查找讲义原文', '考前复习']) {
        expect(find.text(label), findsNothing);
      }
      expect(fallbackSprintPrompt, isNull);
    });

    testWidgets('preserves connectionBanner when disconnected and blocks desk callbacks until connected', (
      tester,
    ) async {
      _setViewport(tester, const Size(1024, 768));

      var reconnectTapped = 0;
      var importTapped = 0;
      var dueTapped = 0;

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            connected: false,
            connectionBanner: FilledButton(
              key: const ValueKey('custom-reconnect-banner'),
              onPressed: () => reconnectTapped++,
              child: const Text('引擎启动中 · 重新连接'),
            ),
            now: DateTime(2026, 4, 12, 15, 0),
            onImportMaterial: () => importTapped++,
            onOpenDueRetest: () => dueTapped++,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('custom-reconnect-banner')), findsOneWidget);
      expect(find.text('引擎启动中 · 重新连接'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('custom-reconnect-banner')));
      await tester.pump();
      expect(reconnectTapped, 1);

      // Study actions stay inactive while disconnected.
      await tester.tap(find.byKey(EduStudyDesk.importCardKey));
      await tester.tap(find.byKey(EduStudyDesk.dueRetestPillKey));
      await tester.pump();
      expect(importTapped, 0);
      expect(dueTapped, 0);
    });

    testWidgets('shows calm built-in disconnected notice when disconnected with no custom banner', (tester) async {
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _wrapDesk(EduStudyDesk(connected: false, now: DateTime(2026, 4, 12, 15, 0)), disableAnimations: true),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(EduStudyDesk.disconnectedBannerKey), findsOneWidget);
    });

    testWidgets('respects reduced motion (MediaQuery.disableAnimations) with zero looping animation', (tester) async {
      _setViewport(tester, const Size(1280, 818));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onStartBoardLecture: () {},
            onImportMaterial: () {},
          ),
          disableAnimations: true,
        ),
      );

      // If EduBoardHeroTile or FadeSlideIn kept a looping ticker alive, pumpAndSettle would time out.
      final frames = await tester.pumpAndSettle();
      expect(frames, lessThanOrEqualTo(3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('wires all callbacks cleanly inside 256dp compactRail', (tester) async {
      _setViewport(tester, const Size(256, 768));

      StudyLedgerItem? resumed;
      String? subjectId;
      String? quickPrompt;
      var imports = 0;
      var sprints = 0;
      var dueRetests = 0;

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            compactRail: true,
            dueRetestCount: 5,
            now: DateTime(2026, 4, 12, 19, 30),
            onImportMaterial: () => imports++,
            onStartSprint: () => sprints++,
            onResumeLast: (item) => resumed = item,
            onOpenSubject: (id) => subjectId = id,
            onQuickPrompt: (p) => quickPrompt = p,
            onOpenDueRetest: () => dueRetests++,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('待复测 (5)'), findsOneWidget);

      await tester.tap(find.byKey(EduStudyDesk.resumePillKey));
      await tester.tap(find.byKey(EduStudyDesk.dueRetestPillKey));
      await tester.tap(find.byKey(EduStudyDesk.importCardKey));
      await tester.tap(find.byKey(EduStudyDesk.subjectChipKey('calc')));
      await tester.tap(find.byKey(EduStudyDesk.starterHintKey));
      await tester.tap(find.byKey(EduStudyDesk.starterSprintKey));
      await tester.pump();

      expect(resumed?.key, '高数/第3题');
      expect(dueRetests, 1);
      expect(imports, 1);
      expect(subjectId, 'calc');
      expect(quickPrompt, contains('只提示下一步'));
      expect(sprints, 1);
    });

    testWidgets('intermediate 640dp tablet width stacks horizontal intake strip below EduBoardHeroTile', (
      tester,
    ) async {
      _setViewport(tester, const Size(640, 818));
      var imports = 0;

      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onStartBoardLecture: () {},
            onImportMaterial: () => imports++,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final boardRect = tester.getRect(find.byKey(EduStudyDesk.boardHeroKey));
      final intakeRect = tester.getRect(find.byKey(EduStudyDesk.importCardKey));
      expect(intakeRect.top, greaterThanOrEqualTo(boardRect.bottom));

      await tester.tap(find.byKey(EduStudyDesk.importCardKey));
      await tester.pump();
      expect(imports, 1);
    });

    testWidgets('runs smoothly with live animations enabled across desktop and phone', (tester) async {
      _setViewport(tester, const Size(1280, 818));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            boardSurface: EduBoardSurface.whiteboard,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onStartBoardLecture: () {},
            onImportMaterial: () {},
          ),
          disableAnimations: false,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      expect(tester.takeException(), isNull);

      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            boardSurface: EduBoardSurface.gridPaper,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onStartBoardLecture: () {},
            onImportMaterial: () {},
          ),
          disableAnimations: false,
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      expect(tester.takeException(), isNull);
    });

    test('EduDeskSubjectChip value equality and copyWith work deterministically', () {
      const a = EduDeskSubjectChip(
        id: 'calc',
        name: '高等数学',
        pendingCount: 3,
        dueRetestCount: 1,
        daysUntilExam: 5,
        materialCount: 2,
      );
      final b = a.copyWith(pendingCount: 4, clearDaysUntilExam: true);
      expect(a == a.copyWith(), isTrue);
      expect(a.hashCode, a.copyWith().hashCode);
      expect(b.pendingCount, 4);
      expect(b.daysUntilExam, isNull);
      expect(b == a, isFalse);
    });

    testWidgets('hideSubjectShelf and hideImportCard suppress duplicate shelf and dropzone card cleanly', (
      tester,
    ) async {
      // Wide classic light & dark themes (non-simplified so hero tile badge row renders).
      for (final theme in [buildLightTheme(), buildDarkTheme()]) {
        _setViewport(tester, const Size(1024, 768));
        await tester.pumpWidget(
          _wrapDesk(
            EduStudyDesk(
              ledger: _sampleLedger,
              subjects: _sampleSubjects,
              hideSubjectShelf: true,
              hideImportCard: true,
              now: DateTime(2026, 4, 12, 15, 0),
              onOpenBoard: () {},
              onStartBoardLecture: () {},
              onImportMaterial: () {},
            ),
            customTheme: theme,
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(EduBoardHeroTile), findsOneWidget);
        expect(find.byKey(EduStudyDesk.importCardKey), findsNothing);
        expect(find.text('科目书架'), findsNothing);
        expect(find.byKey(EduStudyDesk.subjectChipKey('calc')), findsNothing);
        // Redundant eyebrow, subtitle, and hero surface-mode tag strings are all gone.
        expect(find.textContaining('午后自习'), findsNothing);
        expect(find.textContaining('4月12日'), findsNothing);
        expect(find.textContaining('导入试卷后，先隐藏答案试着做一遍'), findsNothing);
        expect(find.text('暖白纸面'), findsNothing);
        expect(find.text('深色黑板'), findsNothing);
        expect(find.textContaining('跟着板书一步步推导'), findsNothing);
        expect(
          find.text('逐笔板书、手写验算，随时追问'),
          EduDeskGlass.simplified(theme) ? findsNothing : findsOneWidget,
        );
      }

      // Directly mount EduBoardHeroTile on non-simplified chalkboard surface to ensure
      // the dropped '深色黑板' tag never returns when palette.isDark is true.
      await tester.pumpWidget(
        _wrapDesk(
          EduBoardHeroTile(
            surface: EduBoardSurface.chalkboard,
            onOpen: () {},
            onStartLecture: () {},
          ),
          customTheme: buildLightTheme(),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('逐笔板书、手写验算，随时追问'), findsOneWidget);
      expect(find.text('深色黑板'), findsNothing);
      expect(find.text('暖白纸面'), findsNothing);
      expect(find.textContaining('跟着板书一步步推导'), findsNothing);

      // Narrow/phone width (< 600dp, e.g. 880x600 desktop pane with open sidebar):
      // hideImportCard also suppresses _PhoneImportPrimaryAction and compact board omits surface tag.
      _setViewport(tester, const Size(480, 760));
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: _sampleSubjects,
            hideSubjectShelf: true,
            hideImportCard: true,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onStartBoardLecture: () {},
            onImportMaterial: () {},
          ),
          customTheme: buildLightTheme(),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsOneWidget);
      expect(find.byKey(EduStudyDesk.importPrimaryKey), findsNothing);
      expect(find.text('暖白板'), findsNothing);
      expect(find.text('护眼黑板'), findsNothing);
    });

    testWidgets('subject shelf displays real count and omits filler 已整理 text for empty subjects', (tester) async {
      _setViewport(tester, const Size(1024, 768));
      const subjects = [
        EduDeskSubjectChip(id: 'empty-sub', name: 'Algebra'),
        ..._sampleSubjects,
      ];
      await tester.pumpWidget(
        _wrapDesk(
          EduStudyDesk(
            ledger: _sampleLedger,
            subjects: subjects,
            now: DateTime(2026, 4, 12, 15, 0),
            onOpenBoard: () {},
            onOpenSubject: (_) {},
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('4 科'), findsOneWidget);
      expect(find.text('Algebra'), findsOneWidget);
      expect(find.text('已整理'), findsNothing);
    });
  });
}
