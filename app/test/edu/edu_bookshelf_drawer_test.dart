// Widget tests for the DSH-EDU 「我的书桌 · 科目书架」 drawer body:
// 3-pill studio tab switching, expandable notebook subject cards, material /
// whiteboard / ledger callbacks, exam countdown & due-retest pills, warm
// study empty state CTAs, and zero overflow at narrow drawer widths (260–340dp)
// across light & dark themes.

import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

const _mathMaterial1 = EduDrawerMaterialItem(
  id: 'mat-math-1',
  fileName: '高数期末模拟卷A.pdf',
  pageCount: 6,
  questionCount: 18,
);

const _mathMaterial2 = EduDrawerMaterialItem(
  id: 'mat-math-2',
  fileName: '多元微积分讲义与易错题精编汇总版.pptx',
  pageCount: 42,
  questionCount: 12,
);

const _mathBoard1 = EduDrawerBoardItem(
  id: 'brd-math-1',
  title: '分部积分与换元推导',
  stepCount: 5,
  inkCount: 12,
);

const _mathBoard2 = EduDrawerBoardItem(
  id: 'brd-math-2',
  title: '泰勒展开余项估计',
  stepCount: 3,
  inkCount: 0,
);

const _lawMaterial1 = EduDrawerMaterialItem(
  id: 'mat-law-1',
  fileName: '商法案例汇编.pdf',
  pageCount: 10,
  questionCount: 8,
);

const _lawBoard1 = EduDrawerBoardItem(
  id: 'brd-law-1',
  title: '票据无因性关系图',
  stepCount: 4,
  inkCount: 7,
);

const _mathLedger = [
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
];

const _lawLedger = [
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
];

const _sampleSubjects = [
  EduDrawerSubjectGroup(
    id: 'subj-math',
    name: '高等数学',
    daysUntilExam: 3,
    dueRetestCount: 2,
    materials: [_mathMaterial1, _mathMaterial2],
    boards: [_mathBoard1, _mathBoard2],
    ledgerItems: _mathLedger,
  ),
  EduDrawerSubjectGroup(
    id: 'subj-law',
    name: '商法学',
    daysUntilExam: 14,
    dueRetestCount: 0,
    materials: [_lawMaterial1],
    boards: [_lawBoard1],
    ledgerItems: _lawLedger,
  ),
];

Future<void> _pumpDrawer(
  WidgetTester tester, {
  required List<EduDrawerSubjectGroup> subjects,
  double width = 300,
  double height = 760,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  EduDrawerTab initialTab = EduDrawerTab.bookshelf,
  EduDrawerTab? selectedTab,
  ValueChanged<EduDrawerTab>? onTabChanged,
  VoidCallback? onImportMaterial,
  VoidCallback? onAddSubject,
  VoidCallback? onTrySampleBoard,
  ValueChanged<EduDrawerMaterialItem>? onOpenMaterial,
  ValueChanged<EduDrawerBoardItem>? onOpenBoard,
  ValueChanged<StudyLedgerItem>? onOpenLedgerItem,
  ValueChanged<EduDrawerSubjectGroup>? onStartRetest,
  VoidCallback? onStartMicroRetest,
  Set<String>? initialExpandedSubjectIds,
  Widget? chatsFallback,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: withTestFonts(buildLightTheme()),
      darkTheme: withTestFonts(buildDarkTheme()),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: height,
          child: EduBookshelfDrawerBody(
            subjects: subjects,
            initialTab: initialTab,
            selectedTab: selectedTab,
            onTabChanged: onTabChanged,
            onImportMaterial: onImportMaterial,
            onAddSubject: onAddSubject,
            onTrySampleBoard: onTrySampleBoard,
            onOpenMaterial: onOpenMaterial,
            onOpenBoard: onOpenBoard,
            onOpenLedgerItem: onOpenLedgerItem,
            onStartRetest: onStartRetest,
            onStartMicroRetest: onStartMicroRetest,
            initialExpandedSubjectIds: initialExpandedSubjectIds,
            chatsFallback: chatsFallback ??
                const Center(
                  key: ValueKey('fallback-chats-list'),
                  child: Text('原始对话列表占位'),
                ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('switches cleanly between 书架 / 待练习 / 对话 tabs', (tester) async {
    final tabChanges = <EduDrawerTab>[];
    await _pumpDrawer(
      tester,
      subjects: _sampleSubjects,
      onTabChanged: tabChanges.add,
    );

    // Top studio switch renders 3 tabs with combined work count (3 pending + 2 due retest = 5).
    expect(find.text('我的书桌 · 科目书架'), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('待练 (5)'), findsOneWidget);
    expect(find.bySemanticsLabel('待练，3 题待练，2 题待复测'), findsOneWidget);
    expect(find.text('对话'), findsOneWidget);

    // Starts on 书架: subject books and top action bar are visible; chatsFallback hidden.
    expect(find.byKey(const ValueKey('edu-drawer-import-material')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsOneWidget);
    expect(find.byKey(const ValueKey('fallback-chats-list')), findsNothing);

    // Switch to 待练习: ONLY pending items & due-retest indicators grouped by subject.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
    await tester.pumpAndSettle();
    expect(tabChanges, [EduDrawerTab.pending]);

    // Pending items present; passed/self-checked items, materials, and boards are hidden.
    expect(find.byKey(const ValueKey('edu-pending-subject-subj-math')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-subject-subj-law')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-item-高数/期末卷-T2')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-item-高数/期末卷-T3')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-item-商法/第4章')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-retest-subj-math')), findsOneWidget);

    expect(find.byKey(const ValueKey('edu-pending-item-高数/期末卷-T1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-pending-item-商法/第2页-案例1')), findsNothing);
    expect(find.text('✓ 已过关'), findsNothing);
    expect(find.text('已自核'), findsNothing);
    expect(find.byKey(const ValueKey('edu-material-mat-math-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-brd-math-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-drawer-import-material')), findsNothing);

    // Switch to 对话: chatsFallback passes through untouched.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-chats')));
    await tester.pumpAndSettle();
    expect(tabChanges, [EduDrawerTab.pending, EduDrawerTab.chats]);
    expect(find.byKey(const ValueKey('fallback-chats-list')), findsOneWidget);
    expect(find.text('原始对话列表占位'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-list')), findsNothing);

    // Switch back to 书架.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-bookshelf')));
    await tester.pumpAndSettle();
    expect(tabChanges, [EduDrawerTab.pending, EduDrawerTab.chats, EduDrawerTab.bookshelf]);
    expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsOneWidget);
    expect(find.byKey(const ValueKey('fallback-chats-list')), findsNothing);
  });

  testWidgets('expands & collapses subject notebooks and shows exam countdown & due-retest pills', (tester) async {
    await _pumpDrawer(tester, subjects: _sampleSubjects);

    // Both notebooks show their spine color bar & metadata pills.
    expect(find.byKey(const ValueKey('edu-subject-spine-subj-math')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-subject-spine-subj-law')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-subject-exam-subj-math')), findsOneWidget);
    expect(find.text('3 天后考'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-subject-retest-subj-math')), findsOneWidget);
    expect(find.text('2 题待复测'), findsOneWidget);
    expect(find.text('2 题待过'), findsOneWidget);

    expect(find.byKey(const ValueKey('edu-subject-exam-subj-law')), findsOneWidget);
    expect(find.text('14 天后考'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-subject-retest-subj-law')), findsNothing);
    expect(find.text('1 题待过'), findsOneWidget);

    // First subject is expanded by default; second subject is collapsed.
    expect(find.byKey(const ValueKey('edu-material-mat-math-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-brd-math-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-ink-brd-math-1')), findsOneWidget);
    expect(find.text('12笔'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-ink-brd-math-2')), findsNothing);
    expect(find.byKey(const ValueKey('edu-ledger-item-高数/期末卷-T1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-mat-law-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-ledger-item-商法/第4章')), findsNothing);

    // Expand second subject (商法学) to reveal its material, board, and all remaining status marks.
    await tester.tap(find.byKey(const ValueKey('edu-subject-header-subj-law')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-mat-law-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-brd-law-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-ink-brd-law-1')), findsOneWidget);
    expect(find.text('7笔'), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-ledger-item-商法/第2页-案例1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-ledger-item-商法/第4章')), findsOneWidget);

    // Plain Chinese ledger status labels render cleanly in the sidebar.
    expect(find.text('✓ 已过关'), findsOneWidget);
    expect(find.text('需再练'), findsOneWidget);
    expect(find.text('未做'), findsOneWidget);
    expect(find.text('已自核'), findsOneWidget);
    expect(find.text('缺资料'), findsOneWidget);
    expect(find.text('◐ 受助或有漏'), findsNothing);

    // Collapse first subject (高等数学).
    await tester.tap(find.byKey(const ValueKey('edu-subject-header-subj-math')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-mat-math-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-brd-math-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-ledger-item-高数/期末卷-T1')), findsNothing);
  });

  testWidgets('fires import, add-subject, material, board, ledger, and retest callbacks', (tester) async {
    var imports = 0;
    var addSubjects = 0;
    EduDrawerMaterialItem? openedMaterial;
    EduDrawerBoardItem? openedBoard;
    StudyLedgerItem? openedLedger;
    EduDrawerSubjectGroup? startedRetest;

    await _pumpDrawer(
      tester,
      subjects: _sampleSubjects,
      onImportMaterial: () => imports++,
      onAddSubject: () => addSubjects++,
      onOpenMaterial: (m) => openedMaterial = m,
      onOpenBoard: (b) => openedBoard = b,
      onOpenLedgerItem: (item) => openedLedger = item,
      onStartRetest: (subj) => startedRetest = subj,
    );

    await tester.tap(find.byKey(const ValueKey('edu-drawer-import-material')));
    await tester.pump();
    expect(imports, 1);

    await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
    await tester.pumpAndSettle();
    expect(addSubjects, 1);

    await tester.tap(find.byKey(const ValueKey('edu-subject-retest-subj-math')));
    await tester.pump();
    expect(startedRetest, _sampleSubjects.first);

    await tester.tap(find.byKey(const ValueKey('edu-material-mat-math-1')));
    await tester.pump();
    expect(openedMaterial, _mathMaterial1);

    await tester.tap(find.byKey(const ValueKey('edu-board-brd-math-1')));
    await tester.pump();
    expect(openedBoard, _mathBoard1);

    await tester.tap(find.byKey(const ValueKey('edu-ledger-item-高数/期末卷-T2')));
    await tester.pump();
    expect(openedLedger, _mathLedger[1]);

    // Also verify tapping a ledger item from the 待练习 tab triggers onOpenLedgerItem.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-pending-item-高数/期末卷-T3')));
    await tester.pump();
    expect(openedLedger, _mathLedger[2]);
  });

  testWidgets('shows warm study invitation empty state with import & sample board CTAs (not 没有对话)', (tester) async {
    var imports = 0;
    var samples = 0;

    await _pumpDrawer(
      tester,
      subjects: const [],
      onImportMaterial: () => imports++,
      onTrySampleBoard: () => samples++,
    );

    expect(find.byKey(const ValueKey('edu-bookshelf-empty')), findsOneWidget);
    expect(find.text('摆上书桌'), findsOneWidget);
    expect(find.text('导入试卷或课件，分科收录，逐题过关'), findsOneWidget);
    expect(find.text('导入资料'), findsWidgets);
    expect(find.text('示例白板'), findsOneWidget);
    expect(find.textContaining('没有对话'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('edu-empty-import-cta')));
    await tester.pump();
    expect(imports, 1);

    await tester.tap(find.byKey(const ValueKey('edu-empty-sample-board-cta')));
    await tester.pump();
    expect(samples, 1);

    // Pending tab shows neutral empty copy when there are zero ledger records.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-pending-empty')), findsOneWidget);
    expect(find.text('暂无待练题目'), findsOneWidget);
    expect(find.text('导入资料或开始做题后，待练与待复测题目会汇总在这里。'), findsOneWidget);
    expect(find.text('全部已过关'), findsNothing);
    expect(find.text('当前没有待复测的题目。'), findsNothing);
  });

  testWidgets('pending tab shows 全部已过关 when all ledger items passed and sums pending + due counts cleanly', (
    tester,
  ) async {
    const allPassedSubjects = [
      EduDrawerSubjectGroup(
        id: 'subj-math',
        name: '高等数学',
        ledgerItems: [
          StudyLedgerItem(
            key: '高数/T1',
            subject: '高等数学',
            title: 'T1',
            sessionId: 's1',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2026-12-31T08:00:00Z',
          ),
        ],
      ),
    ];
    await _pumpDrawer(tester, subjects: allPassedSubjects);
    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
    await tester.pumpAndSettle();
    expect(find.text('全部已过关'), findsOneWidget);
    expect(find.text('当前没有待练或待复测的题目。'), findsOneWidget);

    const mixedSubjects = [
      EduDrawerSubjectGroup(
        id: 'subj-math',
        name: '高等数学',
        ledgerItems: [
          StudyLedgerItem(
            key: '高数/T1',
            subject: '高等数学',
            title: 'T1',
            sessionId: 's1',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-12-31T08:00:00Z',
          ),
        ],
      ),
      EduDrawerSubjectGroup(
        id: 'subj-phys',
        name: '大学物理',
        dueRetestCount: 4,
        ledgerItems: [
          StudyLedgerItem(
            key: '物理/T1',
            subject: '大学物理',
            title: 'T1',
            sessionId: 's2',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2026-12-31T08:00:00Z',
          ),
        ],
      ),
    ];
    await _pumpDrawer(tester, subjects: mixedSubjects);
    expect(find.text('待练 (5)'), findsOneWidget);
    expect(find.bySemanticsLabel('待练，1 题待练，4 题待复测'), findsOneWidget);
  });

  testWidgets('shows due-retest-only subject in 待练习 tab even when ledger has 0 pending items', (tester) async {
    EduDrawerSubjectGroup? retested;
    const subjects = [
      EduDrawerSubjectGroup(
        id: 'subj-phys',
        name: '大学物理',
        daysUntilExam: 0,
        dueRetestCount: 4,
        ledgerItems: [
          StudyLedgerItem(
            key: '大学物理/电磁学-T1',
            subject: '大学物理',
            title: '电磁学-T1',
            sessionId: 's9',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2026-12-31T08:00:00Z',
          ),
        ],
      ),
    ];

    await _pumpDrawer(
      tester,
      subjects: subjects,
      onStartRetest: (s) => retested = s,
    );

    expect(find.text('今日考试'), findsOneWidget);
    expect(find.text('4 题待复测'), findsOneWidget);
    expect(find.text('✓ 全部过关'), findsOneWidget);
    expect(find.text('待复测 (4)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-pending-subject-subj-phys')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-pending-retest-subj-phys')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-pending-retest-subj-phys')));
    await tester.pump();
    expect(retested, subjects.first);
  });

  testWidgets('zero overflow at 260dp, 280dp, and 340dp widths on both light & dark themes', (tester) async {
    const narrowSubjects = [
      EduDrawerSubjectGroup(
        id: 'subj-long',
        name: '高等数学（工科拔尖班微积分与线性代数综合复习）',
        daysUntilExam: 3,
        dueRetestCount: 12,
        materials: [_mathMaterial2, _mathMaterial1],
        boards: [
          EduDrawerBoardItem(
            id: 'brd-long',
            title: '格林公式与高斯散度定理几何直观推导及边界条件讨论',
            stepCount: 14,
            inkCount: 28,
          ),
        ],
        ledgerItems: [
          StudyLedgerItem(
            key: '高数/2026秋季期中压轴大题第三小问证明',
            subject: '高数',
            title: '2026秋季期中压轴大题第三小问证明',
            sessionId: '',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-12-31T10:05:00Z',
          ),
          StudyLedgerItem(
            key: '高数/期末模拟卷-第18题',
            subject: '高数',
            title: '期末模拟卷-第18题',
            sessionId: '',
            status: StudyItemStatus.independentPass,
            assisted: false,
            updatedAt: '2026-12-31T10:06:00Z',
          ),
        ],
      ),
    ];

    for (final brightness in Brightness.values) {
      for (final width in [260.0, 280.0, 340.0]) {
        await _pumpDrawer(
          tester,
          subjects: narrowSubjects,
          width: width,
          brightness: brightness,
          textScale: width == 280.0 ? 1.35 : 1.0,
          onImportMaterial: () {},
          onAddSubject: () {},
          onOpenMaterial: (_) {},
          onOpenBoard: (_) {},
          onOpenLedgerItem: (_) {},
          onStartRetest: (_) {},
          onStartMicroRetest: () {},
        );
        expect(tester.takeException(), isNull, reason: 'bookshelf overflow at $width ($brightness)');

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'pending overflow at $width ($brightness)');

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-chats')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'chats overflow at $width ($brightness)');
      }

      // Also verify empty state at 280dp in both light & dark themes.
      await _pumpDrawer(
        tester,
        subjects: const [],
        width: 280,
        height: 520,
        brightness: brightness,
        textScale: 1.3,
        onImportMaterial: () {},
        onTrySampleBoard: () {},
      );
      expect(tester.takeException(), isNull, reason: 'empty state overflow at 280 ($brightness)');
    }
  });

  testWidgets('pending tab shows 闭卷复测 CTA banner when wired and fires callback on tap', (tester) async {
    var microRetestTaps = 0;

    await _pumpDrawer(
      tester,
      subjects: _sampleSubjects,
      initialTab: EduDrawerTab.pending,
      onStartMicroRetest: () => microRetestTaps++,
    );

    final cta = find.byKey(const ValueKey('edu-pending-micro-retest-cta'));
    expect(cta, findsOneWidget);
    expect(find.text('闭卷复测'), findsOneWidget);
    expect(find.textContaining('2 题到期复测'), findsOneWidget);
    expect(find.textContaining('3 题待练习'), findsOneWidget);

    await tester.tap(cta);
    await tester.pump();
    expect(microRetestTaps, 1);

    // Hidden when callback is not wired, even with pending subjects.
    await _pumpDrawer(
      tester,
      subjects: _sampleSubjects,
      initialTab: EduDrawerTab.pending,
    );
    expect(find.byKey(const ValueKey('edu-pending-micro-retest-cta')), findsNothing);

    // Hidden when no pending work remains.
    await _pumpDrawer(
      tester,
      subjects: const [],
      initialTab: EduDrawerTab.pending,
      onStartMicroRetest: () => microRetestTaps++,
    );
    expect(find.byKey(const ValueKey('edu-pending-micro-retest-cta')), findsNothing);
  });

  testWidgets(
    'board section eyebrow avoids duplicate prefix and narrow 232dp board rows stay aligned without overflow',
    (tester) async {
      const subjects = [
        EduDrawerSubjectGroup(
          id: 'subj-boards',
          name: '高等数学',
          boards: [
            EduDrawerBoardItem(
              id: 'brd-timed',
              title: '导数与切线直觉',
              stepCount: 5,
              revealedCount: 2,
              inkCount: 8,
              updatedAtLabel: '5分钟前',
            ),
            EduDrawerBoardItem(
              id: 'brd-timeless-partial',
              title: '泰勒展开余项估计',
              stepCount: 5,
              revealedCount: 2,
              inkCount: 128,
            ),
            EduDrawerBoardItem(
              id: 'brd-timeless-full',
              title: '格林公式边界条件讨论',
              stepCount: 14,
              inkCount: 128,
            ),
          ],
        ),
      ];

      for (final brightness in Brightness.values) {
        for (final width in [232.0, 260.0]) {
          await _pumpDrawer(
            tester,
            subjects: subjects,
            width: width,
            brightness: brightness,
            textScale: 1.35,
            onOpenBoard: (_) {},
          );
          expect(tester.takeException(), isNull, reason: 'overflow at ${width}dp ($brightness)');

          // Subject summary keeps '3 条白板笔记', while the '白板笔记' eyebrow shows numeric '3' only.
          expect(find.text('3 条白板笔记'), findsOneWidget);
          expect(tester.widget<Text>(find.byKey(const ValueKey('edu-subject-pending-subj-boards'))).data, '3 条白板笔记');
          final eyebrowRow = find.ancestor(of: find.text('白板笔记'), matching: find.byType(Row)).first;
          final eyebrowCount = find.descendant(of: eyebrowRow, matching: find.text('3'));
          expect(eyebrowCount, findsOneWidget);
          expect(find.descendant(of: eyebrowRow, matching: find.textContaining('条白板笔记')), findsNothing);
          expect(
            tester.getRect(find.text('白板笔记')).right,
            lessThanOrEqualTo(tester.getRect(eyebrowCount).left - 5.5),
          );

          // Step progress uses unified 12dp font size in both stacked and single-line layouts.
          final timedProgress = find.byKey(const ValueKey('edu-board-progress-brd-timed'));
          final partialProgress = find.byKey(const ValueKey('edu-board-progress-brd-timeless-partial'));
          final fullProgress = find.byKey(const ValueKey('edu-board-progress-brd-timeless-full'));
          expect(tester.widget<Text>(timedProgress).style?.fontSize, 12);
          expect(tester.widget<Text>(partialProgress).style?.fontSize, 12);
          expect(tester.widget<Text>(fullProgress).style?.fontSize, 12);

          // Timeless board with partial progress stacks metadata beneath its title so '已讲 2/5步' has full width.
          expect(
            tester.getRect(partialProgress).top,
            greaterThanOrEqualTo(tester.getRect(find.text('泰勒展开余项估计')).bottom),
          );
        }
      }
    },
  );
}
