import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _Shelf extends EduBookshelfRepository {
  _Shelf(this.saved);

  final EduBookshelfState saved;

  @override
  Future<EduBookshelfState> load() async => EduBookshelfState.parse(saved.toJsonString());
}

const _missing = '第 2 页未提取到文字，请核对原件';

Future<ProviderContainer> _reopen(
  WidgetTester tester,
  List<EduSourcePageRecord> pages, {
  String? warning = _missing,
  bool phone = true,
}) async {
  if (phone) usePhoneView(tester);
  SharedPreferences.setMockInitialValues({});
  final material = EduMaterialRecord(
    id: 'sample',
    fileName: '数与式 · 练习.pdf',
    format: 'pdf',
    importedAt: '2026-12-31',
    pages: pages,
    warning: warning,
  );
  final shelf = EduBookshelfState(
    books: [
      EduSubjectBook(id: 'book', name: '数学', updatedAt: '2026-12-31', materials: [material]),
    ],
  );
  await tester.pumpWidget(
    testApp(
      Scaffold(body: EduBookshelfDrawerHost(onClose: () {})),
      overrides: [
        ...ChatHarness().overrides,
        eduBookshelfRepoProvider.overrideWithValue(_Shelf(shelf)),
        workspacesProvider.overrideWith(_Workspaces.new),
        studyLedgerProvider.overrideWith((_) async => StudyLedger.empty),
        eduBoardSnapshotsProvider.overrideWith((_) async => []),
      ],
    ),
  );
  await pumpFrames(tester, 8);
  final host = find.byType(EduBookshelfDrawerHost);
  final container = ProviderScope.containerOf(tester.element(host));
  await tester.tap(find.byKey(const ValueKey('edu-material-sample')));
  await pumpFrames(tester);
  expect(find.byType(EduSourceViewerSheet), findsOneWidget);
  return container;
}

void main() {
  testWidgets('mixed PDF warning stays separate from question cards and board prompts', (tester) async {
    final container = await _reopen(tester, const [
      EduSourcePageRecord(pageNumber: 1, label: '第 1 页', text: '1. 把 3/8 写成百分数。\n答案：37.5%'),
      EduSourcePageRecord(pageNumber: 3, label: '第 3 页', text: '2. 若 x + 7 = 19，求 x 的值。\n答案：x = 12'),
    ]);
    expect(find.text(_missing), findsOneWidget);
    expect(
      find.descendant(of: find.byType(EduSourceViewerSheet), matching: find.text('数与式 · 练习.pdf')),
      findsOneWidget,
    );
    expect(find.text('第 1 页 – 第 3 页'), findsOneWidget);
    expect(find.text('查看第 1 题答案'), findsOneWidget);
    expect(find.text('第 3 页'), findsOneWidget);
    expect(find.textContaining('37.5%'), findsNothing);
    await tester.tap(find.text('白板讲解'));
    await pumpFrames(tester);
    final prompt = container.read(composerInsertProvider)!.token;
    expect(prompt, contains('百分数'));
    expect(prompt, isNot(contains(_missing)));
    expect(prompt, isNot(contains('37.5%')));
  });

  testWidgets('a wide plain-text viewer retains both the warning and the readable excerpt', (tester) async {
    final warning = '第 ${List.generate(199, (i) => i + 2).join('、')} 页未提取到文字，请核对原件；仅处理了前 200 页';
    await _reopen(
      tester,
      const [EduSourcePageRecord(pageNumber: 1, text: '分数可以用来表示整体的一部分。')],
      warning: warning,
      phone: false,
    );
    expect(find.text(warning), findsOneWidget);
    await tester.ensureVisible(find.byType(SelectableText));
    await pumpFrames(tester);
    expect(find.textContaining('分数可以', findRichText: true), findsWidgets);
    expect(tester.widget<EduSourceViewerSheet>(find.byType(EduSourceViewerSheet)).isSideDrawer, isTrue);
  });

  testWidgets('an intact document keeps its total page count', (tester) async {
    await _reopen(tester, const [
      EduSourcePageRecord(pageNumber: 1, text: '第一部分'),
      EduSourcePageRecord(pageNumber: 2, text: '第二部分'),
    ], warning: null);
    expect(find.text('P.1 · 共 2 页'), findsOneWidget);
    expect(find.text(_missing), findsNothing);
  });

  testWidgets('a scan-only warning is shown once and never sent as source text', (tester) async {
    final container = await _reopen(tester, const [], warning: kEduPdfScannedWarning);
    expect(find.text(kEduPdfScannedWarning, findRichText: true), findsOneWidget);
    expect(find.text('当前原页暂无可提取的文字内容。'), findsNothing);
    await tester.tap(find.text('白板讲解'));
    await pumpFrames(tester);
    expect(container.read(composerInsertProvider)!.token, isNot(contains(kEduPdfScannedWarning)));
  });
}
