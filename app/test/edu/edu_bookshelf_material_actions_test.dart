// Widget & integration tests for DSH-EDU bookshelf material actions:
// long-press sheet, desktop right-click (onSecondaryTapDown), `⋯` menu button,
// confirmation dialog boundary copy, multi-select batch delete + surgical undo,
// persistence-failure non-swallowing regression, source-viewer top delete entry,
// and narrow-width (260–340dp) zero-overflow layouts across light & dark themes.

import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_material_actions.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../support/test_fonts.dart';

class _ControllableBookshelfRepo extends EduBookshelfRepository {
  _ControllableBookshelfRepo({required EduBookshelfState initial}) : _disk = initial;

  EduBookshelfState _disk;
  bool failSave = false;
  int saveCalls = 0;

  @override
  Future<EduBookshelfState> load() async => _disk;

  @override
  Future<void> save(EduBookshelfState state) async {
    saveCalls++;
    if (failSave) {
      throw const FileSystemException('simulated write failure');
    }
    _disk = state;
  }

  @override
  Future<void> clear() async {
    _disk = EduBookshelfState.empty;
  }
}

const _mat1 = EduMaterialRecord(
  id: 'mat-1',
  fileName: '高数期末卷A.pdf',
  format: 'pdf',
  importedAt: '2026-05-10T10:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '1. 求极限 lim(x->0) sin(x)/x。'),
  ],
  questionCount: 1,
);

const _mat2 = EduMaterialRecord(
  id: 'mat-2',
  fileName: '线性代数讲义.pptx',
  format: 'pptx',
  importedAt: '2026-05-10T11:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '特征值与特征向量定义'),
  ],
  questionCount: 4,
);

const _mat3 = EduMaterialRecord(
  id: 'mat-3',
  fileName: '商法案例选编.pdf',
  format: 'pdf',
  importedAt: '2026-05-10T12:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '票据无因性原则'),
  ],
  questionCount: 2,
);

EduBookshelfState _seedState() => const EduBookshelfState(
  activeSubjectId: 'subj-math',
  books: [
    EduSubjectBook(
      id: 'subj-math',
      name: '高等数学',
      materials: [_mat1, _mat2],
      updatedAt: '2026-05-10T11:00:00Z',
    ),
    EduSubjectBook(
      id: 'subj-law',
      name: '商法学',
      materials: [_mat3],
      updatedAt: '2026-05-10T12:00:00Z',
    ),
  ],
);

Future<({ProviderContainer container, _ControllableBookshelfRepo repo})> _pumpHost(
  WidgetTester tester, {
  EduBookshelfState? initial,
  Size size = const Size(1024, 768),
  double drawerWidth = 320,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final repo = _ControllableBookshelfRepo(initial: initial ?? _seedState());
  final harness = ChatHarness(connected: false);
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: SizedBox(
          width: drawerWidth,
          height: size.height,
          child: EduBookshelfDrawerHost(onClose: () {}),
        ),
      ),
      overrides: [
        ...harness.overrides,
        eduEditionProvider.overrideWithValue(true),
        eduBookshelfRepoProvider.overrideWithValue(repo),
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        eduBoardSnapshotsProvider.overrideWith((ref) async => const <EduBoardSnapshot>[]),
      ],
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
  return (container: container, repo: repo);
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('long-press sheet supports viewSource and reliable delete with surgical undo', (tester) async {
    final (:container, :repo) = await _pumpHost(tester, size: const Size(390, 844), drawerWidth: 320);

    // 1. Long-press material -> open source viewer via 「查看原页」.
    await tester.longPress(find.byKey(const ValueKey('edu-material-mat-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-action-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-action-select')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-action-delete')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-material-action-view')));
    await tester.pumpAndSettle();
    expect(find.byType(EduSourceViewerSheet), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(EduSourceViewerSheet), findsNothing);

    // 2. Long-press material -> 「删除资料」 -> confirmation dialog states boundary clearly.
    await tester.longPress(find.byKey(const ValueKey('edu-material-mat-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-action-delete')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-material-delete-dialog')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('edu-material-delete-dialog')),
        matching: find.textContaining(kEduMaterialDeleteBoundaryNote),
      ),
      findsOneWidget,
    );

    // Cancel keeps material intact.
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsOneWidget);

    // Confirm removes material from both UI and disk.
    await tester.longPress(find.byKey(const ValueKey('edu-material-mat-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-action-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsNothing);
    expect(find.byKey(const ValueKey('edu-material-mat-2')), findsOneWidget);
    expect((await repo.load()).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2']);
    expect(find.byKey(const ValueKey('edu-material-delete-undo-bar')), findsOneWidget);

    // Add a new material while Undo SnackBar is still shown; Undo must preserve it!
    const addedDuringUndo = EduMaterialRecord(
      id: 'mat-added',
      fileName: '新导入高数补充卷.pdf',
      format: 'pdf',
      importedAt: '2026-05-10T13:00:00Z',
    );
    await container.read(eduBookshelfProvider.notifier).addMaterial('subj-math', addedDuringUndo);
    await tester.pumpAndSettle();

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();

    final idsAfterUndo = (await repo.load()).bookById('subj-math')!.materials.map((m) => m.id).toList();
    expect(idsAfterUndo, containsAll(['mat-1', 'mat-2', 'mat-added']));
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-mat-added')), findsOneWidget);
  });

  testWidgets('desktop right-click (onSecondaryTapDown) opens context menu and deletes reliably', (tester) async {
    final (:container, :repo) = await _pumpHost(tester);

    final target = find.byKey(const ValueKey('edu-material-mat-1'));
    await tester.tap(target, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-material-action-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-action-select')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-action-delete')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-material-action-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsNothing);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2']);
    expect((await repo.load()).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2']);
  });

  testWidgets('`⋯` button enters multi-select mode, batch-deletes in one save, and restores via Undo', (tester) async {
    final (:container, :repo) = await _pumpHost(tester);

    // Tap `⋯` on mat-1 -> enter 「多选管理」.
    await tester.tap(find.byKey(const ValueKey('edu-material-more-mat-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-action-select')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu-material-selection-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-selection-bottom-bar')), findsOneWidget);
    expect(find.text('已选 1 份'), findsOneWidget);
    expect(find.text('批量删除 (1)'), findsOneWidget);

    // Also select mat-2 by tapping its chip in multi-select mode.
    await tester.tap(find.byKey(const ValueKey('edu-material-mat-2')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 份'), findsOneWidget);
    expect(find.text('批量删除 (2)'), findsOneWidget);

    // Test 全选 / 取消全选 (3 materials total across math + law).
    await tester.tap(find.byKey(const ValueKey('edu-material-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 份'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-material-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 份'), findsOneWidget);

    // Re-select mat-1 and mat-2, then batch delete.
    await tester.tap(find.byKey(const ValueKey('edu-material-mat-1')));
    await tester.tap(find.byKey(const ValueKey('edu-material-mat-2')));
    await tester.pumpAndSettle();
    expect(find.text('批量删除 (2)'), findsOneWidget);

    final savesBefore = repo.saveCalls;
    await tester.tap(find.byKey(const ValueKey('edu-material-batch-delete')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('edu-material-delete-dialog')),
        matching: find.textContaining(kEduMaterialDeleteBoundaryNote),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();

    // Single atomic persistence write, selection mode exits, both deleted from UI and disk.
    expect(repo.saveCalls - savesBefore, 1);
    expect(find.byKey(const ValueKey('edu-material-selection-bottom-bar')), findsNothing);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials, isEmpty);
    expect((await repo.load()).bookById('subj-math')!.materials, isEmpty);
    expect(find.text('已从书架移除 2 份资料'), findsOneWidget);

    // Undo restores both materials in a single write.
    final savesBeforeUndo = repo.saveCalls;
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(repo.saveCalls - savesBeforeUndo, 1);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-1', 'mat-2']);
    expect((await repo.load()).bookById('subj-math')!.materials.map((m) => m.id), ['mat-1', 'mat-2']);
  });

  testWidgets('persistence failure keeps memory state intact and shows error instead of false success', (tester) async {
    final (:container, :repo) = await _pumpHost(tester);
    repo.failSave = true;

    await tester.tap(find.byKey(const ValueKey('edu-material-more-mat-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-action-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();

    // Material is NOT removed from UI or store, error SnackBar is shown, NO undo SnackBar.
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsOneWidget);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-1', 'mat-2']);
    expect(find.byKey(const ValueKey('edu-material-delete-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-delete-undo-bar')), findsNothing);

    // Now allow delete to succeed, then fail during Undo -> Undo reports failure without faking restore.
    repo.failSave = false;
    await tester.tap(find.byKey(const ValueKey('edu-material-more-mat-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-action-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsNothing);

    repo.failSave = true;
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-undo-error')), findsOneWidget);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2']);
  });

  testWidgets('EduSourceViewerSheet header delete button confirms, handles failure, and closes on success with Undo', (
    tester,
  ) async {
    final (:container, :repo) = await _pumpHost(tester);

    // Open material in source viewer.
    await tester.tap(find.byKey(const ValueKey('edu-material-mat-1')));
    await tester.pumpAndSettle();
    expect(find.byType(EduSourceViewerSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-source-viewer-delete')), findsOneWidget);

    // 1. Cancel keeps viewer open & material intact.
    await tester.tap(find.byKey(const ValueKey('edu-source-viewer-delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-delete-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(EduSourceViewerSheet), findsOneWidget);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-1', 'mat-2']);

    // 2. Failing save keeps viewer open, shows error SnackBar, and preserves state.
    repo.failSave = true;
    await tester.tap(find.byKey(const ValueKey('edu-source-viewer-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byType(EduSourceViewerSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-material-delete-error')), findsOneWidget);
    expect(container.read(eduBookshelfProvider).bookById('subj-math')!.materials.map((m) => m.id), ['mat-1', 'mat-2']);

    // 3. Succeeding save closes viewer, removes material, and Undo restores it.
    repo.failSave = false;
    await tester.tap(find.byKey(const ValueKey('edu-source-viewer-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-material-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.byType(EduSourceViewerSheet), findsNothing);
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsNothing);
    expect((await repo.load()).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2']);
    expect(find.byKey(const ValueKey('edu-material-delete-undo-bar')), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-material-mat-1')), findsOneWidget);
    expect((await repo.load()).bookById('subj-math')!.materials.map((m) => m.id), ['mat-2', 'mat-1']);
  });

  testWidgets('zero overflow at 260dp, 280dp (1.35x text), and 340dp with manage menu & multi-select active', (
    tester,
  ) async {
    const subjects = [
      EduDrawerSubjectGroup(
        id: 'subj-long',
        name: '高等数学（拔尖班综合复习）',
        materials: [
          EduDrawerMaterialItem(
            id: 'm1',
            fileName: '多元微积分讲义与易错题精编汇总版.pptx',
            pageCount: 42,
            questionCount: 12,
          ),
          EduDrawerMaterialItem(
            id: 'm2',
            fileName: '高数期末模拟卷A.pdf',
            pageCount: 6,
            questionCount: 18,
          ),
        ],
      ),
    ];

    for (final brightness in Brightness.values) {
      for (final width in [260.0, 280.0, 340.0]) {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = Size(width * 2, 760 * 2);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: withTestFonts(buildLightTheme()),
            darkTheme: withTestFonts(buildDarkTheme()),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(width == 280.0 ? 1.35 : 1.0),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SizedBox(
                width: width,
                height: 760,
                child: EduBookshelfDrawerBody(
                  key: ValueKey('drawer-$brightness-$width'),
                  subjects: subjects,
                  chatsFallback: const SizedBox.shrink(),
                  onOpenMaterial: (_) {},
                  onDeleteMaterial: (_, _) async => true,
                  onDeleteMaterials: (_) async => true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'normal mode overflow at $width ($brightness)');

        // Enter multi-select mode and verify header + checkboxes + bottom bar have zero overflow.
        await tester.tap(find.byKey(const ValueKey('edu-material-more-m1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-material-action-select')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edu-material-selection-header')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-material-selection-bottom-bar')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'multi-select overflow at $width ($brightness)');

        // Exit multi-select mode cleanly.
        await tester.tap(find.byKey(const ValueKey('edu-material-select-done')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edu-material-more-m1')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'exit multi-select overflow at $width ($brightness)');
      }
    }
  });
}
