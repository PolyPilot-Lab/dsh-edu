// Unit, widget, and integration tests for DSH-EDU bookshelf PR-D1:
// 1. List <-> Icon Grid view mode switching, SharedPreferences persistence across
//    rebuilds, grid tile actions (open / long-press / right-click / `⋯` / multi-select),
//    and zero-overflow layout at 260-340dp widths with 1.35x text scaling.
// 2. Subject-level rename & archive/unarchive with reliable _commitPersisted disk-first
//    semantics, Codex C6 paper-identity preservation, and C6 anti-resurrection guard
//    when historical StudyLedger / whiteboard entries share the archived subject name.
// 3. Codex C7 sequential streaming bookshelf batch import: one-by-one lazy reading
//    under byte budget, single-pass analysis, partial-failure isolation, disk persistence,
//    end-to-end drawer wiring, and ZERO implicit chat/model sends.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/edu/edu_bookshelf_batch_import.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_paper_identity.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/attachment_files_ohos.dart';
import 'package:dsh_app/state/attachments.dart'
    show DraftAttachment, maxAttachments, maxFileBytes, maxImageBytes, maxMessageBytes;
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_views.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../support/test_fonts.dart';

class _ControllableBookshelfRepo extends EduBookshelfRepository {
  _ControllableBookshelfRepo({required EduBookshelfState initial}) : _disk = initial;

  EduBookshelfState _disk;
  bool failLoad = false;
  bool failSave = false;
  int saveCalls = 0;
  int? failSaveOnCall;

  @override
  Future<EduBookshelfState> load() async {
    if (failLoad) {
      throw const FileSystemException('simulated read failure');
    }
    return _disk;
  }

  @override
  Future<void> save(EduBookshelfState state) async {
    saveCalls++;
    if (failSave || (failSaveOnCall != null && saveCalls == failSaveOnCall)) {
      throw const FileSystemException('simulated write failure');
    }
    _disk = state;
  }

  @override
  Future<void> clear() async {
    _disk = EduBookshelfState.empty;
  }
}

const _mathExam = EduMaterialRecord(
  id: 'mat-math-exam',
  fileName: '高数期末卷A.pdf',
  format: 'pdf',
  importedAt: '2026-05-10T10:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '1. 求极限 lim(x->0) sin(x)/x。'),
    EduSourcePageRecord(pageNumber: 2, label: 'P.2', text: '2. 计算定积分 ∫_0^1 x^2 dx。'),
  ],
  questionCount: 2,
);

const _mathSlides = EduMaterialRecord(
  id: 'mat-math-slides',
  fileName: '多元微积分讲义.pptx',
  format: 'pptx',
  importedAt: '2026-05-10T11:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '偏导数与全微分的几何意义'),
  ],
  questionCount: 4,
);

const _mathDocx = EduMaterialRecord(
  id: 'mat-math-doc',
  fileName: '公式速查表.docx',
  format: 'docx',
  importedAt: '2026-05-10T11:30:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '常见泰勒展开式汇总'),
  ],
  questionCount: 0,
);

const _lawMaterial = EduMaterialRecord(
  id: 'mat-law-1',
  fileName: '商法案例汇编.txt',
  format: 'txt',
  importedAt: '2026-05-10T12:00:00Z',
  pages: [
    EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '1. 简述票据无因性原则。'),
  ],
  questionCount: 1,
);

EduBookshelfState _seedState() => const EduBookshelfState(
  activeSubjectId: 'subj-math',
  books: [
    EduSubjectBook(
      id: 'subj-math',
      name: '高等数学',
      materials: [_mathExam, _mathSlides, _mathDocx],
      boardIds: ['board-math-1'],
      updatedAt: '2026-05-10T11:30:00Z',
    ),
    EduSubjectBook(
      id: 'subj-law',
      name: '商法学',
      materials: [_lawMaterial],
      updatedAt: '2026-05-10T12:00:00Z',
    ),
  ],
);

Future<({ProviderContainer container, _ControllableBookshelfRepo repo})> _pumpHost(
  WidgetTester tester, {
  EduBookshelfState? initial,
  StudyLedger? ledger,
  List<EduBoardSnapshot>? boards,
  EduBatchImportSourceRunner? batchRunner,
  VoidCallback? onClose,
  Map<String, Object> mockPrefs = const {},
  Size size = const Size(1024, 768),
  double drawerWidth = 320,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
}) async {
  SharedPreferences.setMockInitialValues(mockPrefs);
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final repo = _ControllableBookshelfRepo(initial: initial ?? _seedState());
  final harness = ChatHarness(connected: false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...harness.overrides,
        eduEditionProvider.overrideWithValue(true),
        eduBookshelfRepoProvider.overrideWithValue(repo),
        studyLedgerProvider.overrideWith((ref) async => ledger ?? StudyLedger.empty),
        eduBoardSnapshotsProvider.overrideWith((ref) async => boards ?? const <EduBoardSnapshot>[]),
        if (batchRunner != null) eduBatchImportRunnerProvider.overrideWithValue(batchRunner),
      ],
      child: MaterialApp(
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
            width: drawerWidth,
            height: size.height,
            child: EduBookshelfDrawerHost(onClose: onClose ?? () {}),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
  return (container: container, repo: repo);
}

void main() {
  setUpAll(loadTestFonts);

  // ---------------------------------------------------------------------------
  // 1. View Mode Toggle (List <-> Icon Grid), Persistence & Narrow Layout
  // ---------------------------------------------------------------------------
  group('Bookshelf view mode switching & persistence', () {
    test('parseEduBookshelfViewMode and loadEduBookshelfViewMode fall back safely to list', () async {
      expect(parseEduBookshelfViewMode(null), EduBookshelfViewMode.list);
      expect(parseEduBookshelfViewMode(''), EduBookshelfViewMode.list);
      expect(parseEduBookshelfViewMode('corrupt_value'), EduBookshelfViewMode.list);
      expect(parseEduBookshelfViewMode('grid'), EduBookshelfViewMode.grid);

      SharedPreferences.setMockInitialValues({kEduBookshelfViewModePrefKey: 'invalid'});
      expect(await loadEduBookshelfViewMode(), EduBookshelfViewMode.list);

      await saveEduBookshelfViewMode(EduBookshelfViewMode.grid);
      expect(await loadEduBookshelfViewMode(), EduBookshelfViewMode.grid);
    });

    testWidgets('toggles list <-> grid, persists across rebuild, and supports grid tile actions + multi-select', (
      tester,
    ) async {
      await _pumpHost(tester, size: const Size(900, 760), drawerWidth: 320);

      // Default view mode is list; view toggle sits cleanly inside the `⋯` overflow menu.
      expect(find.byKey(const ValueKey('edu-drawer-more-actions')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-bookshelf-material-list-subj-math')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-bookshelf-material-grid-subj-math')), findsNothing);

      // Toggle to icon grid mode via overflow menu.
      await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-bookshelf-view-toggle')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-bookshelf-view-toggle')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-bookshelf-material-grid-subj-math')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-bookshelf-material-list-subj-math')), findsNothing);
      expect(find.byKey(const ValueKey('edu-material-grid-tile-mat-math-exam')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-grid-tile-mat-math-slides')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-grid-tile-mat-math-doc')), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);
      expect(find.text('PPT'), findsOneWidget);
      expect(find.text('DOCX'), findsOneWidget);

      // Verify preference persisted under edu_bookshelf.view_mode.v1.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kEduBookshelfViewModePrefKey), 'grid');

      // Tap grid tile opens source viewer.
      await tester.tap(find.byKey(const ValueKey('edu-material-mat-math-exam')));
      await tester.pumpAndSettle();
      expect(find.byType(EduSourceViewerSheet), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // Right-click grid tile opens context menu -> enter multi-select -> checkboxes shown in grid.
      await tester.tap(
        find.byKey(const ValueKey('edu-material-mat-math-exam')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-material-action-select')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-material-action-select')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-material-check-mat-math-exam')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-check-mat-math-slides')), findsOneWidget);
      expect(find.text('已选 1 份'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-material-mat-math-slides')));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 份'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-material-select-done')));
      await tester.pumpAndSettle();

      // Long-press grid tile opens action sheet (strictly material-level: no renameSubject!).
      await tester.longPress(find.byKey(const ValueKey('edu-material-mat-math-exam')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-material-action-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-material-action-delete')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-subject-action-rename')), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Rebuild from scratch with the same persisted SharedPreferences -> restores grid automatically.
      final persisted = prefs.getString(kEduBookshelfViewModePrefKey)!;
      await _pumpHost(
        tester,
        mockPrefs: {kEduBookshelfViewModePrefKey: persisted},
        size: const Size(900, 760),
        drawerWidth: 320,
      );
      expect(find.byKey(const ValueKey('edu-bookshelf-material-grid-subj-math')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-bookshelf-material-list-subj-math')), findsNothing);

      // Toggle back to list via overflow menu.
      await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-bookshelf-view-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-bookshelf-material-list-subj-math')), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getString(kEduBookshelfViewModePrefKey), 'list');
    });

    testWidgets('zero overflow in 260dp narrow drawer with 1.35x text scale in grid, multi-select, and archived zone', (
      tester,
    ) async {
      const stressState = EduBookshelfState(
        activeSubjectId: 'subj-long',
        books: [
          EduSubjectBook(
            id: 'subj-long',
            name: '高等数学（拔尖班综合复习与冲刺）',
            materials: [
              EduMaterialRecord(
                id: 'm1',
                fileName: '多元微积分讲义与易错题精编汇总版.pptx',
                format: 'pptx',
                importedAt: '2026-05-10T10:00:00Z',
                pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '内容')],
                questionCount: 12,
              ),
              EduMaterialRecord(
                id: 'm2',
                fileName: '高数期末模拟卷A.pdf',
                format: 'pdf',
                importedAt: '2026-05-10T10:00:00Z',
                pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '内容')],
                questionCount: 18,
              ),
              EduMaterialRecord(
                id: 'm3',
                fileName: '板书照片截图.png',
                format: 'png',
                importedAt: '2026-05-10T10:00:00Z',
                pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '内容')],
                questionCount: 1,
              ),
              EduMaterialRecord(
                id: 'm4',
                fileName: '错题整理笔记.md',
                format: 'md',
                importedAt: '2026-05-10T10:00:00Z',
                pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: '内容')],
                questionCount: 5,
              ),
            ],
            updatedAt: '2026-05-10T10:00:00Z',
          ),
          EduSubjectBook(
            id: 'subj-arch',
            name: '大一上学期线性代数（已结课归档）',
            materials: [_lawMaterial],
            archived: true,
            updatedAt: '2026-05-10T09:00:00Z',
          ),
        ],
      );

      for (final brightness in Brightness.values) {
        for (final width in [260.0, 280.0, 340.0]) {
          await _pumpHost(
            tester,
            initial: stressState,
            mockPrefs: {kEduBookshelfViewModePrefKey: 'grid'},
            size: Size(width, 760),
            drawerWidth: width,
            textScale: 1.35,
            brightness: brightness,
          );
          expect(find.byKey(const ValueKey('edu-bookshelf-material-grid-subj-long')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'grid mode overflow at $width ($brightness)');

          // Expand archived section and verify zero overflow.
          await tester.ensureVisible(find.byKey(const ValueKey('edu-archived-subjects-toggle')));
          await tester.tap(find.byKey(const ValueKey('edu-archived-subjects-toggle')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('edu-archived-subject-unarchive-subj-arch')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'archived section overflow at $width ($brightness)');

          // Enter multi-select in grid view and verify zero overflow.
          await tester.ensureVisible(find.byKey(const ValueKey('edu-material-more-m1')));
          await tester.tap(find.byKey(const ValueKey('edu-material-more-m1')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('edu-material-action-select')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('edu-material-selection-header')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'grid multi-select overflow at $width ($brightness)');
        }
      }
    });
  });

  // ---------------------------------------------------------------------------
  // 2. Subject Rename & Archive / Unarchive (Codex C6 regressions)
  // ---------------------------------------------------------------------------
  group('Subject rename & archive reliability (Codex C6)', () {
    testWidgets('renaming subject preserves material id/fileName/paperTag and fails safely when disk save throws', (
      tester,
    ) async {
      final (:container, :repo) = await _pumpHost(tester);

      final beforeMat = container.read(eduBookshelfProvider).bookById('subj-math')!.materials.first;
      final beforePaperTag = beforeMat.paperTag;
      expect(beforePaperTag, eduPaperTag(_mathExam.fileName, _mathExam.pages.map((p) => p.text)));

      // 1. Open subject menu via `⋯`, verify subject-level actions, and test disk-failure safety.
      repo.failSave = true;
      await tester.tap(find.byKey(const ValueKey('edu-subject-more-subj-math')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-subject-action-rename')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-subject-action-batch-import')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-subject-action-archive')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-subject-action-rename')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-subject-rename-dialog')), findsOneWidget);
      expect(find.textContaining(kEduSubjectRenameBoundaryNote), findsOneWidget);

      // Collision with existing subject name 「商法学」 is rejected in dialog.
      await tester.enterText(find.byKey(const ValueKey('edu-subject-rename-field')), '商法学');
      await tester.tap(find.byKey(const ValueKey('edu-subject-rename-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-subject-rename-dialog')), findsOneWidget);
      expect(find.textContaining('已存在同名科目'), findsOneWidget);

      // Enter valid new name while disk write fails -> memory stays untouched & error shown.
      await tester.enterText(find.byKey(const ValueKey('edu-subject-rename-field')), '高等数学（上）');
      await tester.tap(find.byKey(const ValueKey('edu-subject-rename-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-subject-rename-error')), findsOneWidget);
      expect(container.read(eduBookshelfProvider).bookById('subj-math')!.name, '高等数学');
      expect((await repo.load()).bookById('subj-math')!.name, '高等数学');

      // 2. Allow disk write to succeed -> display name updates while material id/fileName/paperTag stay identical.
      repo.failSave = false;
      await tester.tap(find.byKey(const ValueKey('edu-subject-more-subj-math')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-subject-action-rename')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('edu-subject-rename-field')), '高等数学（上）');
      await tester.tap(find.byKey(const ValueKey('edu-subject-rename-confirm')));
      await tester.pumpAndSettle();

      final updatedBook = container.read(eduBookshelfProvider).bookById('subj-math')!;
      expect(updatedBook.name, '高等数学（上）');
      expect((await repo.load()).bookById('subj-math')!.name, '高等数学（上）');
      final afterMat = updatedBook.materials.first;
      expect(afterMat.id, beforeMat.id);
      expect(afterMat.fileName, beforeMat.fileName);
      expect(afterMat.pages, beforeMat.pages);
      expect(afterMat.paperTag, beforePaperTag);
    });

    testWidgets(
      'C6 anti-resurrection: archiving subject with same-name StudyLedger & board records removes it from active shelf and restores via one-tap unarchive',
      (tester) async {
        const ledger = StudyLedger(
          items: [
            StudyLedgerItem(
              key: '高等数学/期末卷-T1',
              subject: '高等数学',
              title: '期末卷-T1',
              sessionId: 's1',
              status: StudyItemStatus.assistedOrGap,
              assisted: true,
              updatedAt: '2026-05-10T10:00:00Z',
            ),
            StudyLedgerItem(
              key: '商法学/案例-T1',
              subject: '商法学',
              title: '案例-T1',
              sessionId: 's2',
              status: StudyItemStatus.unattempted,
              assisted: false,
              updatedAt: '2026-05-10T11:00:00Z',
            ),
          ],
        );
        const boards = [
          EduBoardSnapshot(
            id: 'board-math-1',
            title: '分部积分推导',
            subject: '高等数学',
            rawBoardJson: '{}',
            stepCount: 3,
            updatedAt: '2026-05-10T10:30:00Z',
          ),
        ];

        final (:container, :repo) = await _pumpHost(
          tester,
          ledger: ledger,
          boards: boards,
        );

        // Before archiving: both subjects and 高等数学's ledger item appear in active shelf.
        expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-ledger-item-高等数学/期末卷-T1')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-archived-subjects-section')), findsNothing);

        // Persistence failure during archive keeps subject active and reports error.
        repo.failSave = true;
        await tester.tap(
          find.byKey(const ValueKey('edu-subject-header-subj-math')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-subject-action-archive')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edu-subject-archive-error')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsOneWidget);
        expect(container.read(eduBookshelfProvider).bookById('subj-math')!.archived, isFalse);

        // Now allow save to succeed and archive 高等数学 via long-press sheet.
        repo.failSave = false;
        await tester.longPress(find.byKey(const ValueKey('edu-subject-header-subj-math')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-subject-action-archive')));
        await tester.pumpAndSettle();

        // CRITICAL C6 ASSERTION: 高等数学 MUST NOT appear in active bookshelf
        // (neither its bookshelf card nor a resurrected ledger-/board- bucket!).
        expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsNothing);
        expect(find.byKey(const ValueKey('edu-subject-card-ledger-高等数学')), findsNothing);
        expect(find.byKey(const ValueKey('edu-subject-card-board-subj-高等数学')), findsNothing);
        expect(find.byKey(const ValueKey('ledger-subject-高等数学')), findsNothing);
        expect(find.byKey(const ValueKey('edu-subject-card-subj-law')), findsOneWidget);
        expect((await repo.load()).bookById('subj-math')!.archived, isTrue);

        // Collapsible 「已归档科目（1）」 zone appears at bottom.
        expect(find.byKey(const ValueKey('edu-archived-subjects-section')), findsOneWidget);
        expect(find.text('已归档科目（1）'), findsOneWidget);

        // Expand and test unarchive disk-failure safety first.
        await tester.tap(find.byKey(const ValueKey('edu-archived-subjects-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edu-archived-subject-subj-math')), findsOneWidget);
        expect(find.text('3 份资料 · 1 条白板笔记'), findsOneWidget);
        expect(find.textContaining('块白板'), findsNothing);

        repo.failSave = true;
        await tester.tap(find.byKey(const ValueKey('edu-archived-subject-unarchive-subj-math')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('edu-subject-unarchive-error')), findsOneWidget);
        expect(container.read(eduBookshelfProvider).bookById('subj-math')!.archived, isTrue);

        // Allow save to succeed and unarchive in one tap.
        repo.failSave = false;
        await tester.tap(find.byKey(const ValueKey('edu-archived-subject-unarchive-subj-math')));
        await tester.pumpAndSettle();

        // Subject is restored cleanly along with its materials and ledger items.
        expect(find.byKey(const ValueKey('edu-subject-card-subj-math')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-archived-subjects-section')), findsNothing);
        expect((await repo.load()).bookById('subj-math')!.archived, isFalse);
      },
    );

    testWidgets('archiving the only remaining active subject still keeps archived recovery zone accessible', (
      tester,
    ) async {
      const singleBookState = EduBookshelfState(
        activeSubjectId: 'subj-only',
        books: [
          EduSubjectBook(
            id: 'subj-only',
            name: '大学物理',
            materials: [_lawMaterial],
            updatedAt: '2026-05-10T10:00:00Z',
          ),
        ],
      );
      const ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '大学物理/电磁学-T1',
            subject: '大学物理',
            title: '电磁学-T1',
            sessionId: 's1',
            status: StudyItemStatus.unattempted,
            assisted: false,
            updatedAt: '2026-05-10T10:00:00Z',
          ),
        ],
      );

      await _pumpHost(tester, initial: singleBookState, ledger: ledger);
      await tester.tap(find.byKey(const ValueKey('edu-subject-more-subj-only')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-subject-action-archive')));
      await tester.pumpAndSettle();

      // Active shelf has no 大学物理 card, and 已归档科目（1） is reachable to unarchive.
      expect(find.byKey(const ValueKey('edu-subject-card-subj-only')), findsNothing);
      expect(find.byKey(const ValueKey('edu-subject-card-ledger-大学物理')), findsNothing);
      expect(find.text('已归档科目（1）'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-archived-subjects-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-archived-subject-unarchive-subj-only')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-subject-card-subj-only')), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 3. Sequential Streaming Batch Import (Codex C7 regressions)
  // ---------------------------------------------------------------------------
  group('Sequential streaming batch import (Codex C7)', () {
    test('processes 3 files strictly sequentially, analyzes each once, enforces byte cap, and isolates failures', () async {
      final repo = _ControllableBookshelfRepo(initial: EduBookshelfState.empty);
      final container = ProviderContainer(
        overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      final timeline = <String>[];
      final analyzeCounts = <String, int>{};
      var oversizedChunksEmitted = 0;

      final sources = <EduBatchImportSource>[
        EduBatchImportSource(
          fileName: '高数练习1.txt',
          openRead: () async* {
            timeline.add('read:1');
            yield Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) sin(x)/x。\n答案：1'));
          },
        ),
        EduBatchImportSource(
          fileName: '超大文件.txt',
          // Omit declaredSizeBytes to test streaming mid-read enforcement!
          openRead: () async* {
            timeline.add('read:2');
            for (var i = 0; i < 10; i++) {
              oversizedChunksEmitted++;
              yield Uint8List(512);
            }
          },
        ),
        EduBatchImportSource(
          fileName: '损坏试卷.pdf',
          openRead: () async* {
            timeline.add('read:3');
            yield Uint8List.fromList(utf8.encode('NOT_A_VALID_PDF_STREAM'));
          },
        ),
        EduBatchImportSource(
          fileName: '微积分笔记2.md',
          openRead: () async* {
            timeline.add('read:4');
            yield Uint8List.fromList(utf8.encode('# 第二章 导数\n1. 求 f(x)=x^3 的导数？'));
          },
        ),
      ];

      final report = await EduBookshelfBatchImporter.importSources(
        bookshelf: notifier,
        subjectName: '高等数学',
        sources: sources,
        maxFileBytes: 1024, // 1 KB cap for fast streaming budget test.
        analyze: ({required fileName, required bytes, required maxChars}) {
          timeline.add('analyze:$fileName');
          analyzeCounts[fileName] = (analyzeCounts[fileName] ?? 0) + 1;
          return EduMaterialIntakePipeline.analyze(
            fileName: fileName,
            bytes: bytes,
            maxChars: maxChars,
          );
        },
      );

      // Total = 4: 2 succeeded, 2 failed (1 oversized + 1 corrupt PDF).
      expect(report.total, 4);
      expect(report.succeeded.map((s) => s.fileName), ['高数练习1.txt', '微积分笔记2.md']);
      expect(report.failed.map((f) => f.fileName), ['超大文件.txt', '损坏试卷.pdf']);
      expect(report.failed[0].reason, contains('上限'));
      expect(report.failed[1].reason, contains('PDF'));

      // Oversized stream cancelled immediately at chunk 3 (1536 > 1024), NOT reading all 10 chunks!
      expect(oversizedChunksEmitted, lessThanOrEqualTo(3));

      // Strict sequential processing: file 1 analyzed BEFORE file 2 is even read;
      // oversized file 2 is NEVER passed to analyze; every parsed file analyzed strictly ONCE.
      expect(timeline, [
        'read:1',
        'analyze:高数练习1.txt',
        'read:2',
        'read:3',
        'analyze:损坏试卷.pdf',
        'read:4',
        'analyze:微积分笔记2.md',
      ]);
      expect(analyzeCounts, {
        '高数练习1.txt': 1,
        '损坏试卷.pdf': 1,
        '微积分笔记2.md': 1,
      });

      // Both succeeded materials persisted to bookshelf state & disk repo.
      final savedBook = (await repo.load()).bookByName('高等数学')!;
      expect(savedBook.materials.map((m) => m.fileName), ['高数练习1.txt', '微积分笔记2.md']);
    });

    testWidgets(
      'drawer batch import persists 2 valid + reports 1 corrupt failure, sends ZERO chat messages, and allows opening immediately',
      (tester) async {
        var closedDrawer = false;
        final sources = [
          EduBatchImportSource.fromBytes(
            fileName: '线性代数模拟1.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 求矩阵 A=[[1,2],[3,4]] 的行列式？')),
          ),
          EduBatchImportSource.fromBytes(
            fileName: '线性代数模拟2.md',
            bytes: Uint8List.fromList(utf8.encode('1. 证明实对称矩阵不同特征值对应的特征向量正交。')),
          ),
          EduBatchImportSource.fromBytes(
            fileName: '损坏扫描件.pdf',
            bytes: Uint8List.fromList(utf8.encode('corrupted-pdf-bytes')),
          ),
        ];

        final (:container, :repo) = await _pumpHost(
          tester,
          initial: const EduBookshelfState(
            activeSubjectId: 'subj-la',
            books: [
              EduSubjectBook(
                id: 'subj-la',
                name: '线性代数',
                updatedAt: '2026-05-10T10:00:00Z',
              ),
            ],
          ),
          onClose: () => closedDrawer = true,
          batchRunner: (consume) => consume(sources),
        );

        // Trigger batch import via subject menu 「批量导入到此科目」.
        await tester.tap(find.byKey(const ValueKey('edu-subject-more-subj-la')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-subject-action-batch-import')));
        await tester.pumpAndSettle();

        // Clear summary notice shown with succeeded count + subject + failed filename & reason.
        expect(find.byKey(const ValueKey('edu-batch-import-summary')), findsOneWidget);
        expect(find.textContaining('已导入 2 份到「线性代数」，1 份失败：损坏扫描件.pdf'), findsOneWidget);

        // Both valid materials persisted on disk and rendered in the bookshelf.
        final persisted = (await repo.load()).bookById('subj-la')!;
        expect(persisted.materials.map((m) => m.fileName), ['线性代数模拟1.txt', '线性代数模拟2.md']);
        expect(find.text('线性代数模拟1.txt'), findsOneWidget);
        expect(find.text('线性代数模拟2.md'), findsOneWidget);

        // CRITICAL C7 ASSERTION: ZERO chat messages staged or sent automatically!
        expect(container.read(composeInboxProvider), isEmpty);
        expect(container.read(composerInsertProvider), isNull);
        expect(closedDrawer, isFalse);

        // Learner can immediately tap an imported material to view its source pages.
        final firstId = persisted.materials.first.id;
        await tester.tap(find.byKey(ValueKey('edu-material-$firstId')));
        await tester.pumpAndSettle();
        expect(find.byType(EduSourceViewerSheet), findsOneWidget);
        expect(find.textContaining('求矩阵 A=[[1,2],[3,4]] 的行列式'), findsOneWidget);
      },
    );

    testWidgets('top-bar batch import lets learner pick target subject and imports with zero implicit chat send', (
      tester,
    ) async {
      final sources = [
        EduBatchImportSource.fromBytes(
          fileName: '热力学讲义.txt',
          bytes: Uint8List.fromList(utf8.encode('卡诺循环效率公式推导与例题。')),
        ),
      ];

      final (:container, :repo) = await _pumpHost(
        tester,
        batchRunner: (consume) => consume(sources),
      );

      await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-drawer-batch-import')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-batch-import-subject-dialog')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('edu-batch-import-subject-field')), '大学物理');
      await tester.tap(find.byKey(const ValueKey('edu-batch-import-subject-confirm')));
      await tester.pumpAndSettle();

      expect(find.text('已导入 1 份到「大学物理」'), findsOneWidget);
      final physBook = (await repo.load()).bookByName('大学物理')!;
      expect(physBook.materials.map((m) => m.fileName), ['热力学讲义.txt']);
      // Newly created target subject is expanded immediately so its material is directly visible.
      expect(find.byKey(ValueKey('edu-material-${physBook.materials.first.id}')), findsOneWidget);
      expect(container.read(composeInboxProvider), isEmpty);
      expect(container.read(composerInsertProvider), isNull);
    });

    test('#99 safety: failed initial shelf read blocks batch import and subject archive/rename from overwriting saved disk state', () async {
      final repo = _ControllableBookshelfRepo(initial: _seedState())..failLoad = true;
      final container = ProviderContainer(
        overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);

      // Subject rename/archive refuse to overwrite unread disk state.
      await expectLater(
        notifier.renameSubject('subj-math', '新名称'),
        throwsA(isA<EduBookshelfReadException>()),
      );
      await expectLater(
        notifier.archiveSubjectByName('高等数学', true),
        throwsA(isA<EduBookshelfReadException>()),
      );

      // Batch import reports clear read-failure reason without overwriting disk.
      final report = await EduBookshelfBatchImporter.importSources(
        bookshelf: notifier,
        subjectName: '大学物理',
        sources: [
          EduBatchImportSource.fromBytes(
            fileName: '力学.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 简述牛顿第二定律。')),
          ),
        ],
      );
      expect(report.succeeded, isEmpty);
      expect(report.failed, hasLength(1));
      expect(report.failed.single.reason, contains('书架暂时无法读取'));
      expect(repo.saveCalls, 0);

      // Once disk read recovers, saved materials are intact and batch import merges cleanly.
      repo.failLoad = false;
      final recovered = await EduBookshelfBatchImporter.importSources(
        bookshelf: notifier,
        subjectName: '大学物理',
        sources: [
          EduBatchImportSource.fromBytes(
            fileName: '力学.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 简述牛顿第二定律。')),
          ),
        ],
      );
      expect(recovered.succeeded, hasLength(1));
      final disk = await repo.load();
      expect(disk.bookById('subj-math')!.materials, hasLength(3));
      expect(disk.bookByName('大学物理')!.materials.map((m) => m.fileName), ['力学.txt']);
    });

    test('batch import reports disk write failure per file, does not mutate memory, and survives reload', () async {
      final repo = _ControllableBookshelfRepo(initial: _seedState())..failSaveOnCall = 2;
      final container = ProviderContainer(
        overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);
      await notifier.ready;

      final report = await EduBookshelfBatchImporter.importSources(
        bookshelf: notifier,
        subjectName: '大学物理',
        sources: [
          EduBatchImportSource.fromBytes(
            fileName: '第一份成功.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 求匀加速运动位移公式。')),
          ),
          EduBatchImportSource.fromBytes(
            fileName: '第二份写盘失败.txt',
            bytes: Uint8List.fromList(utf8.encode('2. 简述动量守恒条件。')),
          ),
          EduBatchImportSource.fromBytes(
            fileName: '第三份恢复成功.txt',
            bytes: Uint8List.fromList(utf8.encode('3. 写出能量守恒表达式。')),
          ),
        ],
      );

      expect(report.succeeded.map((s) => s.fileName), ['第一份成功.txt', '第三份恢复成功.txt']);
      expect(report.failed.map((f) => f.fileName), ['第二份写盘失败.txt']);
      expect(report.failed.single.reason, contains('写入本地书架失败'));

      // In-memory state matches persisted disk state (failed file never leaked into memory).
      final inMemory = container.read(eduBookshelfProvider).bookByName('大学物理')!;
      expect(inMemory.materials.map((m) => m.fileName), ['第一份成功.txt', '第三份恢复成功.txt']);

      // Reloading into a fresh container confirms persistence matches the report exactly.
      final reloaded = ProviderContainer(
        overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)],
      );
      addTearDown(reloaded.dispose);
      await reloaded.read(eduBookshelfProvider.notifier).ready;
      final diskBook = reloaded.read(eduBookshelfProvider).bookByName('大学物理')!;
      expect(diskBook.materials.map((m) => m.fileName), ['第一份成功.txt', '第三份恢复成功.txt']);
    });

    test('OHOS batch import runner respects AttachmentFileStore native caps (9 / 200MiB / 400MiB / 20MiB)', () async {
      Map<Object?, Object?>? capturedPickArgs;
      var released = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        OhosAttachmentFiles.channel,
        (call) async {
          if (call.method == 'pick') {
            capturedPickArgs = call.arguments as Map<Object?, Object?>?;
            return const <Object?>[];
          }
          if (call.method == 'release') {
            released = true;
            return null;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          OhosAttachmentFiles.channel,
          null,
        );
      });

      final runner = createEduBatchImportRunner(operatingSystem: 'ohos');
      final result = await runner((sources) async {
        fail('consumeSources must not be called for empty selection');
      });

      expect(result, isNull);
      expect(released, isTrue);
      expect(capturedPickArgs, isNotNull);
      expect(capturedPickArgs!['limit'], inInclusiveRange(1, maxAttachments));
      expect(capturedPickArgs!['maxFileBytes'], inInclusiveRange(1, maxFileBytes));
      expect(capturedPickArgs!['maxTotalBytes'], inInclusiveRange(1, maxMessageBytes));
      expect(capturedPickArgs!['maxImageBytes'], inInclusiveRange(1, maxImageBytes));
      expect(capturedPickArgs!['allowEmpty'], isFalse);
    });

    test('archiving 白板笔记 suppresses unfiled board snapshots without resurrecting the group', () {
      const shelf = EduBookshelfState(
        books: [
          EduSubjectBook(
            id: 'subj-unfiled',
            name: '白板笔记',
            updatedAt: '2026-05-10T10:00:00Z',
            archived: true,
          ),
        ],
      );
      final unfiledBoard = EduBoardSnapshot(
        id: 'board-unfiled-1',
        title: '未分科草稿白板',
        subject: null,
        stepCount: 2,
        inkStrokeCount: 0,
        revealedCount: 2,
        rawBoardJson: '{}',
        updatedAt: '2026-05-10T12:00:00Z',
      );
      final blankSubjectBoard = EduBoardSnapshot(
        id: 'board-unfiled-2',
        title: '空白科目白板',
        subject: '   ',
        stepCount: 1,
        inkStrokeCount: 0,
        revealedCount: 1,
        rawBoardJson: '{}',
        updatedAt: '2026-05-10T12:05:00Z',
      );

      final grouped = buildEduBookshelfSectionsForTest(
        bookshelf: shelf,
        ledger: StudyLedger.empty,
        archivedBoards: [unfiledBoard, blankSubjectBoard],
        now: DateTime.utc(2026, 5, 11),
      );

      expect(grouped.active, isEmpty);
      expect(grouped.archived.map((a) => a.name), ['白板笔记']);
    });

    test('renaming a subject preserves stable ledgerSubject across reload, grouping, undo, and legacy re-import', () async {
      final repo = _ControllableBookshelfRepo(initial: _seedState());
      final container = ProviderContainer(
        overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(eduBookshelfProvider.notifier);
      await notifier.ready;

      expect(await notifier.renameSubject('subj-math', '微积分（重命名）'), isTrue);
      expect(await notifier.renameSubject('subj-math', '微积分终版'), isTrue);

      final renamed = container.read(eduBookshelfProvider).bookById('subj-math')!;
      expect(renamed.name, '微积分终版');
      expect(renamed.effectiveLedgerSubject, '高等数学');

      // JSON roundtrip preserves ledgerSubject.
      final decoded = EduSubjectBook.fromJson(renamed.toJson());
      expect(decoded.effectiveLedgerSubject, '高等数学');

      // Historical ledger under pre-rename name merges into renamed group without duplicating 高等数学.
      const historicalLedger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/高数期末卷A.pdf/1',
            subject: '高等数学',
            title: '第 1 题',
            sessionId: 'sess-rename',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-05-10T10:00:00Z',
          ),
        ],
      );
      final grouped = buildEduBookshelfSectionsForTest(
        bookshelf: container.read(eduBookshelfProvider),
        ledger: historicalLedger,
        archivedBoards: const [],
        now: DateTime.utc(2026, 5, 11),
      );
      expect(grouped.active.map((g) => g.name), ['微积分终版', '商法学']);
      expect(grouped.active.first.ledgerItems, hasLength(1));

      // Delete + re-import of legacy material in renamed book retains legacy key ownership & stable ledgerSubject.
      final removed = await notifier.removeMaterials('subj-math', {_mathExam.id});
      expect(removed, hasLength(1));
      final reimported = await EduMaterialIntakePipeline.persistToBookshelf(
        bookshelf: notifier,
        subjectName: '微积分终版',
        analyzed: EduMaterialIntakePipeline.analyze(
          fileName: _mathExam.fileName,
          rawText: '1. 求极限 lim(x->0) sin(x)/x。\n2. 计算定积分 ∫_0^1 x^2 dx。',
        ),
        strictPersist: true,
      );
      expect(reimported.fileName, _mathExam.fileName);
      final afterReimport = container.read(eduBookshelfProvider).bookById('subj-math')!;
      expect(afterReimport.effectiveLedgerSubject, '高等数学');
      expect(afterReimport.materials.any((m) => m.id == reimported.id), isTrue);
    });

    testWidgets(
      'E2E chat intake after subject rename hides old ledger alias and keeps pre-rename ledger subject key',
      (tester) async {
        usePhoneView(tester);
        mockClipboard(tester);
        const paperName = '高数期末卷A.txt';
        const paperBody = '1. 求极限 lim(x->0) sin(x)/x。\n参考答案：1\n2. 计算定积分 ∫_0^1 x^2 dx。\n参考答案：1/3';
        const legacyTxtMaterial = EduMaterialRecord(
          id: 'mat-math-legacy-txt',
          fileName: paperName,
          format: 'txt',
          importedAt: '2026-05-10T10:00:00Z',
          pages: [EduSourcePageRecord(pageNumber: 1, label: 'P.1', text: paperBody)],
          questionCount: 2,
          scopedKeys: false,
        );
        final renamedState = EduBookshelfState(
          activeSubjectId: 'subj-math',
          books: [
            _seedState().bookById('subj-math')!.copyWith(
              name: '微积分终版',
              ledgerSubject: '高等数学',
              materials: const [legacyTxtMaterial, _mathSlides, _mathDocx],
            ),
            _seedState().bookById('subj-law')!,
          ],
        );
        const historicalLedger = StudyLedger(
          items: [
            StudyLedgerItem(
              key: '高等数学/高数期末卷A.txt/1',
              subject: '高等数学',
              title: '第 1 题',
              sessionId: 'sess-prev',
              status: StudyItemStatus.viewed,
              assisted: false,
              updatedAt: '2026-05-10T10:00:00Z',
            ),
          ],
        );
        final repo = _ControllableBookshelfRepo(initial: renamedState);
        final harness = ChatHarness();
        harness.picker.files = [
          DraftAttachment(name: paperName, bytes: Uint8List.fromList(utf8.encode(paperBody))),
        ];

        await tester.pumpWidget(
          testApp(
            const ChatScreen(),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
              eduBookshelfRepoProvider.overrideWithValue(repo),
              studyLedgerProvider.overrideWith((ref) async => historicalLedger),
            ],
          ),
        );
        await pumpFrames(tester, 8);

        final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
        await container.read(eduBookshelfProvider.notifier).ready;
        await pumpFrames(tester, 4);

        // Open ChatScreen intake sheet from StudyDesk.
        tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
        await pumpFrames(tester, 6);
        expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);

        // Old ledger subject name '高等数学' must NOT appear as a separate selectable chip; only '微积分终版' appears.
        final sheet = find.byType(EduMaterialIntakeSheet);
        expect(find.descendant(of: sheet, matching: find.text('微积分终版')), findsOneWidget);
        expect(find.descendant(of: sheet, matching: find.text('高等数学')), findsNothing);

        // Re-import the original exam under the renamed subject and inspect the staged payload.
        await tester.tap(find.text('选择文件'));
        await pumpFrames(tester, 6);
        await tester.tap(find.text('开始试做'));
        await pumpFrames(tester, 8);

        final draft = container.read(draftStoreProvider).drafts['new']!;
        expect(draft.attachments, hasLength(1));
        final staged = utf8.decode(draft.attachments.single.bytes);
        // Outgoing ledger subject & legacy key preserve '高等数学' so re-importing never bypasses earlier viewed state.
        expect(staged, contains('科目：高等数学'));
        expect(staged, contains('「高等数学/$paperName·第1题」'));
        expect(staged, isNot(contains('微积分终版')));
        expect(staged, isNot(contains('参考答案：1')));
        // No duplicate book created under old name.
        final shelf = container.read(eduBookshelfProvider);
        expect(shelf.books, hasLength(2));
        expect(shelf.bookById('subj-math')!.name, '微积分终版');
        expect(shelf.bookById('subj-math')!.effectiveLedgerSubject, '高等数学');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets(
      'E2E drawer batch import after subject rename excludes old ledger name and never resurrects duplicate book',
      (tester) async {
        final renamedState = EduBookshelfState(
          activeSubjectId: 'subj-math',
          books: [
            _seedState().bookById('subj-math')!.copyWith(
              name: '微积分终版',
              ledgerSubject: '高等数学',
            ),
            _seedState().bookById('subj-law')!,
          ],
        );
        const historicalLedger = StudyLedger(
          items: [
            StudyLedgerItem(
              key: '高等数学/高数期末卷A.pdf/1',
              subject: '高等数学',
              title: '第 1 题',
              sessionId: 'sess-prev',
              status: StudyItemStatus.assistedOrGap,
              assisted: true,
              updatedAt: '2026-05-10T10:00:00Z',
            ),
          ],
        );
        final sources = [
          EduBatchImportSource.fromBytes(
            fileName: '补充习题.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 求导数 d/dx (x^3)。')),
          ),
        ];

        final (:container, :repo) = await _pumpHost(
          tester,
          initial: renamedState,
          ledger: historicalLedger,
          batchRunner: (consume) => consume(sources),
        );

        await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-drawer-batch-import')));
        await tester.pumpAndSettle();

        final dialog = find.byKey(const ValueKey('edu-batch-import-subject-dialog'));
        expect(dialog, findsOneWidget);
        // Batch import picker must NOT expose pre-rename ledger subject '高等数学' as a separate subject.
        expect(find.descendant(of: dialog, matching: find.text('微积分终版')), findsWidgets);
        expect(find.descendant(of: dialog, matching: find.text('高等数学')), findsNothing);

        // Even if the user manually types the old name '高等数学', batch import routes into the existing renamed book.
        await tester.enterText(find.byKey(const ValueKey('edu-batch-import-subject-field')), '高等数学');
        await tester.tap(find.byKey(const ValueKey('edu-batch-import-subject-confirm')));
        await tester.pumpAndSettle();

        final persisted = await repo.load();
        expect(persisted.books, hasLength(2));
        final mathBook = persisted.bookById('subj-math')!;
        expect(mathBook.name, '微积分终版');
        expect(mathBook.effectiveLedgerSubject, '高等数学');
        expect(mathBook.materials.any((m) => m.fileName == '补充习题.txt'), isTrue);
      },
    );

    test('desk subject chips merge renamed ledger alias counts and exclude archived subjects and aliases', () {
      final shelf = EduBookshelfState(
        activeSubjectId: 'subj-math',
        books: [
          _seedState().bookById('subj-math')!.copyWith(
            name: '微积分终版',
            ledgerSubject: '高等数学',
          ),
          _seedState().bookById('subj-law')!.copyWith(
            name: '商法总论',
            ledgerSubject: '商法学',
            archived: true,
          ),
          const EduSubjectBook(
            id: 'subj-phys',
            name: '大学物理',
            updatedAt: '2026-05-10T10:00:00Z',
            archived: true,
          ),
        ],
      );
      const ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/高数期末卷A.pdf/1',
            subject: '高等数学',
            title: '第 1 题',
            sessionId: 'sess-1',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-05-01T10:00:00Z',
            nextReviewAt: '2026-05-10T00:00:00Z',
          ),
          StudyLedgerItem(
            key: '微积分终版/新讲义.pdf/2',
            subject: '微积分终版',
            title: '第 2 题',
            sessionId: 'sess-2',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-05-10T10:00:00Z',
            nextReviewAt: '2026-05-20T00:00:00Z',
          ),
          StudyLedgerItem(
            key: '商法学/商法案例汇编.txt/1',
            subject: '商法学',
            title: '旧商法题',
            sessionId: 'sess-3',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-05-09T10:00:00Z',
            nextReviewAt: '2026-05-10T00:00:00Z',
          ),
          StudyLedgerItem(
            key: '商法总论/商法案例汇编.txt/2',
            subject: '商法总论',
            title: '归档商法题',
            sessionId: 'sess-4',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-05-09T10:00:00Z',
          ),
          StudyLedgerItem(
            key: '大学物理/力学.pdf/1',
            subject: '大学物理',
            title: '归档物理题',
            sessionId: 'sess-5',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-05-09T10:00:00Z',
          ),
          StudyLedgerItem(
            key: '线性代数/矩阵.pdf/1',
            subject: '线性代数',
            title: '未归档账本题',
            sessionId: 'sess-6',
            status: StudyItemStatus.assistedOrGap,
            assisted: true,
            updatedAt: '2026-05-09T10:00:00Z',
          ),
        ],
      );

      final chips = buildEduDeskSubjectsForTest(shelf, ledger, DateTime.utc(2026, 5, 11));
      expect(chips.map((c) => c.name), ['微积分终版', '线性代数']);
      final mathChip = chips.first;
      expect(mathChip.id, 'subj-math');
      expect(mathChip.pendingCount, 2);
      expect(mathChip.dueRetestCount, 1);
      expect(chips.any((c) => c.name == '高等数学'), isFalse);
      expect(chips.any((c) => c.name == '商法学' || c.name == '商法总论' || c.name == '大学物理'), isFalse);
    });

    testWidgets(
      'quick sprint on a renamed subject uses effectiveLedgerSubject so pre-rename assisted history is triaged first',
      (tester) async {
        usePhoneView(tester);
        mockClipboard(tester);
        final renamedMath = _seedState().bookById('subj-math')!.copyWith(
          name: '微积分终版',
          ledgerSubject: '高等数学',
          materials: const [_mathExam],
        );
        final renamedState = EduBookshelfState(
          activeSubjectId: 'subj-math',
          books: [renamedMath, _seedState().bookById('subj-law')!],
        );
        final questions = eduSprintQuestionsForBook(renamedMath);
        expect(questions, hasLength(2));
        final q1Key = eduLedgerKeyForQuestion(subject: '高等数学', question: questions[0]);
        final q2Key = eduLedgerKeyForQuestion(subject: '高等数学', question: questions[1]);
        final historicalLedger = StudyLedger(
          items: [
            StudyLedgerItem(
              key: q1Key,
              subject: '高等数学',
              title: '第 1 题',
              sessionId: 'sess-prev',
              status: StudyItemStatus.independentPass,
              assisted: false,
              updatedAt: '2026-05-09T10:00:00Z',
            ),
            StudyLedgerItem(
              key: q2Key,
              subject: '高等数学',
              title: '第 2 题',
              sessionId: 'sess-prev',
              status: StudyItemStatus.assistedOrGap,
              assisted: true,
              updatedAt: '2026-05-10T10:00:00Z',
            ),
          ],
        );
        final repo = _ControllableBookshelfRepo(initial: renamedState);
        final harness = ChatHarness();

        await tester.pumpWidget(
          testApp(
            const ChatScreen(),
            overrides: [
              ...harness.overrides,
              eduEditionProvider.overrideWithValue(true),
              eduBookshelfRepoProvider.overrideWithValue(repo),
              studyLedgerProvider.overrideWith((ref) async => historicalLedger),
            ],
          ),
        );
        await pumpFrames(tester, 8);

        final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
        await container.read(eduBookshelfProvider.notifier).ready;
        await pumpFrames(tester, 4);

        tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
        await pumpFrames(tester, 6);
        expect(find.textContaining('微积分终版'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-30')));
        await pumpFrames(tester, 8);

        final sprint = container.read(eduSprintControllerProvider);
        expect(sprint, isNotNull);
        expect(sprint!.subject, '高等数学');
        // Q2 had an assisted record under pre-rename '高等数学', so it must be triaged ahead of passed Q1.
        expect(sprint.currentQuestion?.numberLabel, '2');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets(
      'drawer batch import keeps accurate success summary when post-import setActiveSubject disk write fails',
      (tester) async {
        // Start with subj-law active so batch-importing into 高等数学 triggers setActiveSubject('subj-math')
        // on save call #2 (after material persistence succeeds on save call #1).
        final initial = _seedState().copyWith(activeSubjectId: 'subj-law');
        final sources = [
          EduBatchImportSource.fromBytes(
            fileName: '高数补漏卷.txt',
            bytes: Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) (1+x)^(1/x)。')),
          ),
        ];

        final (:container, :repo) = await _pumpHost(
          tester,
          initial: initial,
          batchRunner: (consume) => consume(sources),
        );
        repo.failSaveOnCall = 2;

        await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-drawer-batch-import')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('edu-batch-import-subject-field')), '高等数学');
        await tester.tap(find.byKey(const ValueKey('edu-batch-import-subject-confirm')));
        await tester.pumpAndSettle();

        // Must NOT misreport a file-read failure; must show the accurate import summary SnackBar.
        expect(find.byKey(const ValueKey('edu-batch-import-error')), findsNothing);
        expect(find.byKey(const ValueKey('edu-batch-import-summary')), findsOneWidget);
        expect(find.textContaining('已导入 1 份到「高等数学」'), findsOneWidget);
        expect(find.textContaining('当前科目切换未保存'), findsOneWidget);

        // Reloading from disk confirms the imported file was durably persisted despite active-subject write failure.
        final reloaded = await repo.load();
        expect(
          reloaded.bookById('subj-math')!.materials.any((m) => m.fileName == '高数补漏卷.txt'),
          isTrue,
        );
      },
    );
  });
}
