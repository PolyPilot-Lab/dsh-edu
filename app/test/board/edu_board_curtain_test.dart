import 'dart:async';
import 'dart:io';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_cheatsheet_exporter.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_curtain.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/edu/edu_cheatsheet_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: buildLightTheme(),
  home: Scaffold(
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: child,
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real board waits for exposure, retries and shares only the visible steps with the cram sheet', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(960, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('edu-board-gate-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File.fromUri(dir.uri.resolve('ledger.json'));
    await StudyLedgerLocalWriter.forFile(resolveFile: () async => file).recordAssist(
      key: 'other/question',
      sessionId: 'other',
      note: 'SecretUnrelatedNote',
    );
    final pending = Completer<File?>();
    var writes = 0;
    final writer = StudyLedgerLocalWriter.forFile(
      resolveFile: () async => switch (++writes) {
        1 => pending.future,
        2 => throw const FileSystemException('no storage'),
        _ => file,
      },
    );
    final container = ProviderContainer(
      overrides: [
        studyLedgerFileProvider.overrideWith((_) => file),
        studyLedgerWriterProvider.overrideWithValue(writer),
      ],
    );
    addTearDown(container.dispose);
    final doc = parseEduBoardMap({
      'id': 'tracked-board',
      'title': '复测白板',
      'ledgerKey': 'math/original',
      'steps': [
        {
          'id': 'first',
          'kind': 'concept',
          'body': 'VisibleDerivation',
          'closedBook': {
            'variantKey': 'math/variant',
            'stem': '1+1=?',
            'expectedAnswer': '2',
            'hint': 'PrivateHint',
          },
        },
        {'id': 'second', 'kind': 'result', 'body': 'SecretBody', 'formula': 'SecretFormula'},
      ],
    })!;
    final results = <EduClosedBookResult>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: EduBoardPage(doc: doc, study: EduBoardStudy(container, 'session'), onClosedBookResult: results.add),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String id) async {
      final target = find.byKey(ValueKey(id));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('edu-board-closed-book');
    final gate = find.byType(EduClosedBookGatePanel);
    final route = ModalRoute.of(tester.element(gate))! as ModalBottomSheetRoute<void>;
    expect(route.barrierColor.a, 1);
    expect(route.enableDrag, isFalse);
    final preview = find.descendant(of: gate, matching: find.textContaining('VisibleDerivation'));
    const peek = 'edu-board-curtain-peek-btn';
    await tester.tap(find.byKey(const ValueKey(peek)));
    await tester.tap(find.byKey(const ValueKey(peek)));
    await tester.pump();
    expect(writes, 1);
    expect(preview, findsNothing);
    expect(results, isEmpty);
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('辅助记录未保存，请重试。'), findsOneWidget);
    expect(preview, findsNothing);
    await tap(peek);
    expect(writes, 2);
    expect(preview, findsNothing);
    expect(results, isEmpty);
    await tap(peek);
    expect(writes, 3);
    expect(results.single.outcome, EduGateOutcome.peekedHint);
    expect(preview, findsOneWidget);
    expect(find.descendant(of: gate, matching: find.textContaining('Secret')), findsNothing);
    final ledger = StudyLedger.parse(file.readAsStringSync());
    for (final key in ['math/original', 'math/variant']) {
      expect(ledger.findByKey(key)?.assisted, isTrue);
    }
    await tap('edu-board-curtain-recover-btn');
    expect(preview, findsNothing);
    expect(find.text('PrivateHint'), findsNothing);
    await tap(peek);
    expect(results, hasLength(1));
    await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '2');
    await tester.pump();
    await tap('edu-closed-book-submit');
    expect(results.last.outcome, EduGateOutcome.peekedHint);
    expect(writes, 3);
    await tap('edu-closed-book-open-cheatsheet');
    final sheet = tester.widget<EduCheatSheetSheet>(find.byType(EduCheatSheetSheet));
    expect(sheet.entries.single.keyIdea, contains('VisibleDerivation'));
    final exported = EduCheatSheetExporter.exportMarkdown(sheet.entries);
    expect(exported, isNot(contains('Secret')));
    expect(exported, isNot(contains('PrivateHint')));

    await tap('edu-cheatsheet-close');
    await tap('edu-closed-book-done-close');
    await tap('edu-board-closed-book');
    expect(find.text('PrivateHint'), findsNothing);
    await tap(peek);
    expect(preview, findsOneWidget);
    await tap('edu-board-curtain-recover-btn');
    final previousWrites = writes;
    final selected = container.read(currentSessionProvider);
    container.read(currentSessionProvider.notifier)
      ..select('other')
      ..select(selected);
    await tap(peek);
    expect(preview, findsNothing);
    expect(writes, previousWrites);
  });

  group('EduBoardCurtain', () {
    testWidgets('defaults to covered ON, obscures hidden board, and logs peek strictly ONCE irreversibly', (
      tester,
    ) async {
      var peekLogs = 0;
      var hiddenButtonTaps = 0;
      final coverageEvents = <bool>[];

      await tester.pumpWidget(
        _wrap(
          EduBoardCurtain(
            onPeekLogged: () => peekLogs++,
            onCoverageChanged: coverageEvents.add,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('白板核心推导：∫u dv = uv - ∫v du'),
                TextButton(
                  key: const ValueKey('hidden-board-btn'),
                  onPressed: () => hiddenButtonTaps++,
                  child: const Text('白板内部按钮'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default covered=true: shield visible, hidden derivation not rendered/exposed.
      expect(find.byKey(const ValueKey('edu-board-curtain-shield')), findsOneWidget);
      expect(find.text('闭卷作答中 · 白板推导已遮盖'), findsOneWidget);
      expect(find.text('看一眼白板（将记入辅助）'), findsOneWidget);
      expect(find.text('白板核心推导：∫u dv = uv - ∫v du'), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-curtain-peeked-badge')), findsNothing);
      expect(peekLogs, 0);
      expect(hiddenButtonTaps, 0);

      // Tap 看一眼白板（将记入辅助） -> reveals board, fires onPeekLogged ONCE, shows irreversible badge.
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-peek-btn')));
      await tester.pumpAndSettle();

      expect(peekLogs, 1);
      expect(coverageEvents, [false]);
      expect(find.byKey(const ValueKey('edu-board-curtain-shield')), findsNothing);
      expect(find.text('白板核心推导：∫u dv = uv - ∫v du'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-curtain-peeked-badge')), findsOneWidget);
      expect(find.text('已看白板 · 本题记为带提示过'), findsOneWidget);

      // Tapping 重新盖住白板 re-covers the board while keeping the peeked badge permanently visible.
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-recover-btn')));
      await tester.pumpAndSettle();

      expect(coverageEvents, [false, true]);
      expect(find.byKey(const ValueKey('edu-board-curtain-shield')), findsOneWidget);
      expect(find.text('白板核心推导：∫u dv = uv - ∫v du'), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-curtain-peeked-badge')), findsOneWidget);
      expect(find.text('已看白板 · 本题记为带提示过'), findsOneWidget);

      // Peeking a 2nd time reveals again without double-firing onPeekLogged.
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-peek-btn')));
      await tester.pumpAndSettle();
      expect(peekLogs, 1);
      expect(find.text('白板核心推导：∫u dv = uv - ∫v du'), findsOneWidget);
      expect(find.text('已看白板 · 本题记为带提示过'), findsOneWidget);
    });

    testWidgets('initiallyPeeked shows badge immediately and does not double-log on lift', (tester) async {
      var peekLogs = 0;
      await tester.pumpWidget(
        _wrap(
          EduBoardCurtain(
            initiallyPeeked: true,
            onPeekLogged: () => peekLogs++,
            child: const Text('白板推导内容'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-board-curtain-shield')), findsOneWidget);
      expect(find.text('已看白板 · 本题记为带提示过'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-peek-btn')));
      await tester.pumpAndSettle();
      expect(peekLogs, 0);
      expect(find.text('白板推导内容'), findsOneWidget);
    });

    testWidgets('renders cleanly across all 3 EduBoardSurface presets in bounded and unbounded layouts', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final surface in EduBoardSurface.values) {
        // Bounded canvas (e.g. full-screen whiteboard host).
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 340,
                height: 240,
                child: EduBoardCurtain(surface: surface, child: const Center(child: Text('公式画布'))),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Bounded overflow on $surface');

        // Unbounded scroll card.
        await tester.pumpWidget(
          _wrap(EduBoardCurtain(surface: surface, child: const Text('推导预览'))),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Unbounded overflow on $surface');
      }
    });
  });

  group('EduClosedBookGatePanel curtain integration & post-gate actions', () {
    const calcTask = EduClosedBookTask(
      variantKey: 'ibp-v2',
      originalKey: '高等数学/分部积分-1',
      stem: '计算 12 / 32 的最简分数。',
      kind: EduVariantKind.calculation,
      expectedAnswer: '3/8',
      hint: '分子分母同除以 4',
    );

    testWidgets('a late approval cannot lift the next task curtain or accept a pending answer', (tester) async {
      final pending = Completer<bool>();
      final results = <EduClosedBookResult>[];
      Widget gate(EduClosedBookTask task) => _wrap(
        EduClosedBookGatePanel(
          task: task,
          boardPreview: const Text('Preview'),
          beforePeekBoard: () => pending.future,
          onCompleted: results.add,
        ),
      );
      await tester.pumpWidget(gate(calcTask));
      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-peek-btn')));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(results, isEmpty);
      await tester.pumpWidget(gate(const EduClosedBookTask(variantKey: 'next', originalKey: 'other', stem: 'Next')));
      pending.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Preview'), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-curtain-peeked-badge')), findsNothing);
    });

    testWidgets('peeking embedded EduBoardCurtain irreversibly blocks independentPass even after re-covering', (
      tester,
    ) async {
      var boardPeeks = 0;
      var hintPeeks = 0;
      final completed = <EduClosedBookResult>[];

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            surface: EduBoardSurface.chalkboard,
            boardPreview: const Padding(
              padding: EdgeInsets.all(10),
              child: Text('原白板推导：12/32 = (12÷4)/(32÷4) = 3/8'),
            ),
            onPeekBoard: () => boardPeeks++,
            onPeekHint: () => hintPeeks++,
            onCompleted: completed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Whiteboard preview starts covered by default.
      expect(find.text('闭卷作答中 · 白板推导已遮盖'), findsOneWidget);
      expect(find.text('原白板推导：12/32 = (12÷4)/(32÷4) = 3/8'), findsNothing);

      // Peek board via curtain -> fires onPeekBoard ONCE and shows locked notice.
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-peek-btn')));
      await tester.pumpAndSettle();
      expect(boardPeeks, 1);
      expect(hintPeeks, 0);
      expect(find.text('原白板推导：12/32 = (12÷4)/(32÷4) = 3/8'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);
      expect(find.text(calcTask.hint!), findsNothing);

      // Re-cover curtain, then submit exact right answer -> MUST NOT earn independentPass!
      await tester.tap(find.byKey(const ValueKey('edu-board-curtain-recover-btn')));
      await tester.pumpAndSettle();
      expect(find.text(calcTask.hint!), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      final submit = find.byKey(const ValueKey('edu-closed-book-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(completed, hasLength(1));
      expect(completed.single.outcome, EduGateOutcome.peekedHint);
      expect(completed.single.outcome, isNot(EduGateOutcome.independentPass));
      expect(find.text('已看白板 · 本题记为带提示过'), findsOneWidget);
      expect(find.text('✓ 独立过 · 已加入明日复测'), findsNothing);
    });

    testWidgets('standalone onPeekBoard button locks independentPass when no inline preview is provided', (
      tester,
    ) async {
      var boardPeeks = 0;
      final completed = <EduClosedBookResult>[];

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            onPeekBoard: () => boardPeeks++,
            onCompleted: completed.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-closed-book-peek-board')));
      await tester.pumpAndSettle();
      expect(boardPeeks, 1);
      expect(find.byKey(const ValueKey('edu-closed-book-peek-board')), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(completed.single.outcome, EduGateOutcome.peekedHint);
      expect(completed.single.outcome, isNot(EduGateOutcome.independentPass));
    });

    testWidgets('post-gate summary opens EduCheatSheetSheet and triggers Feynman teach-back callback', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var feynmanTaps = 0;
      const sampleEntries = [
        EduCheatSheetEntry(
          subject: '高等数学',
          title: '分部积分急救卡',
          formula: r'\int u\,dv = uv - \int v\,du',
          firstStepHints: ['按反对幂指三选 u'],
          keyIdea: '乘积求导逆运算',
          masteryScore: 0.4,
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          EduClosedBookGatePanel(
            task: calcTask,
            cheatSheetEntries: sampleEntries,
            onOpenFeynman: () => feynmanTaps++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('edu-closed-book-calc-input')), '3/8');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-submit')));
      await tester.pumpAndSettle();

      expect(find.text('✓ 独立过 · 已加入明日复测'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-closed-book-open-feynman')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-closed-book-open-cheatsheet')), findsOneWidget);

      // Tap Feynman bridge trigger.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-open-feynman')));
      await tester.pump();
      expect(feynmanTaps, 1);

      // Tap 考前急救单 -> launches EduCheatSheetSheet modal.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-open-cheatsheet')));
      await tester.pumpAndSettle();
      expect(find.byType(EduCheatSheetSheet), findsOneWidget);
      expect(find.text('分部积分急救卡'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-close')));
      await tester.pumpAndSettle();
      expect(find.byType(EduCheatSheetSheet), findsNothing);
    });
  });

  group('EduBoardStudy tracked curtain & ledger anti-self-deception', () {
    test('openTrackedGate persists board peek to ledger and blocks independentPass even if caller tries to pass', () async {
      final dir = await Directory.systemTemp.createTemp('edu-curtain-ledger-');
      addTearDown(() => dir.delete(recursive: true));
      final ledgerFile = File.fromUri(dir.uri.resolve('ledger.json'));
      final container = ProviderContainer(
        overrides: [studyLedgerFileProvider.overrideWith((ref) async => ledgerFile)],
      );
      addTearDown(container.dispose);

      const steps = [
        EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.hint,
          title: '选 u 顺序',
          body: '反对幂指三',
        ),
      ];
      const doc = EduBoardDoc(
        id: 'board_calc_curtain',
        title: '分部积分',
        subject: '高等数学',
        ledgerKey: '高等数学/分部积分-1',
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: steps)],
        steps: steps,
      );

      final study = EduBoardStudy(container, 'sess-1');
      final binding = study.openTrackedGate(doc, variantKey: '高等数学/分部积分-v2');
      expect(binding.peekedBoard, isFalse);

      // First peek logs exposure to both variant and original keys; repeated calls are idempotent.
      expect(await binding.onPeekBoard(), isTrue);
      expect(await binding.onPeekBoard(), isTrue);
      expect(binding.peekedBoard, isTrue);

      final afterPeek = StudyLedger.parse(await ledgerFile.readAsString());
      expect(afterPeek.findByKey('高等数学/分部积分-1')?.assisted, isTrue);
      expect(afterPeek.findByKey('高等数学/分部积分-v2')?.assisted, isTrue);

      // Even if a caller attempts to persist independentPass after peeking, binding downgrades it.
      final err = await binding.saveOutcome(
        const EduClosedBookResult(
          variantKey: '高等数学/分部积分-v2',
          originalKey: '高等数学/分部积分-1',
          outcome: EduGateOutcome.independentPass,
          studentAnswer: '3/8',
        ),
      );
      expect(err, isNull);

      final afterSave = StudyLedger.parse(await ledgerFile.readAsString());
      expect(afterSave.findByKey('高等数学/分部积分-1')?.status, isNot(StudyItemStatus.independentPass));
      expect(afterSave.findByKey('高等数学/分部积分-v2')?.status, isNot(StudyItemStatus.independentPass));
      expect(afterSave.findByKey('高等数学/分部积分-v2')?.assisted, isTrue);

      // Direct ledger attempt on the peeked variant is also blocked by StudyLedgerLocalWriter.
      final blocked = await container.read(studyLedgerWriterProvider).recordIndependentPass(
        key: '高等数学/分部积分-v2',
        variantOf: '高等数学/分部积分-1',
      );
      expect(blocked.ok, isFalse);
      expect(blocked.blocked, 'assisted_attempt');
    });

    test('openTrackedGate without peek still records clean independentPass and builds cram entries', () async {
      final dir = await Directory.systemTemp.createTemp('edu-curtain-clean-');
      addTearDown(() => dir.delete(recursive: true));
      final ledgerFile = File.fromUri(dir.uri.resolve('ledger.json'));
      final container = ProviderContainer(
        overrides: [studyLedgerFileProvider.overrideWith((ref) async => ledgerFile)],
      );
      addTearDown(container.dispose);

      const steps = [
        EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.hint,
          title: '先锁定样本空间',
          body: '把已知事件作为新分母',
        ),
      ];
      const doc = EduBoardDoc(
        id: 'board_clean_pass',
        title: '条件概率',
        subject: '概率统计',
        ledgerKey: '概率统计/条件概率-1',
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: steps)],
        steps: steps,
      );

      final study = EduBoardStudy(container, 'sess-2');
      final binding = study.openTrackedGate(doc, variantKey: '概率统计/条件概率-v2');
      final err = await binding.saveOutcome(
        const EduClosedBookResult(
          variantKey: '概率统计/条件概率-v2',
          originalKey: '概率统计/条件概率-1',
          outcome: EduGateOutcome.independentPass,
          studentAnswer: '3/8',
        ),
      );
      expect(err, isNull);

      final ledger = StudyLedger.parse(await ledgerFile.readAsString());
      expect(ledger.findByKey('概率统计/条件概率-v2')?.status, StudyItemStatus.independentPass);

      final entries = study.buildCheatSheetEntries(doc, ledger: ledger);
      expect(entries, isNotEmpty);
      expect(entries.any((e) => e.effectiveFirstStepHints.isNotEmpty), isTrue);
    });

    test('recordCurtainPeek without variantKey marks original ledger key assisted', () async {
      final dir = await Directory.systemTemp.createTemp('edu-curtain-orig-');
      addTearDown(() => dir.delete(recursive: true));
      final ledgerFile = File.fromUri(dir.uri.resolve('ledger.json'));
      final container = ProviderContainer(
        overrides: [studyLedgerFileProvider.overrideWith((ref) async => ledgerFile)],
      );
      addTearDown(container.dispose);

      const doc = EduBoardDoc(
        id: 'board_feynman_peek',
        title: '拉格朗日中值定理',
        subject: '高等数学',
        ledgerKey: '高等数学/拉格朗日-1',
        columns: [],
        steps: [],
      );
      final study = EduBoardStudy(container, 'sess-3');
      expect(await study.recordCurtainPeek(doc), isTrue);

      final ledger = StudyLedger.parse(await ledgerFile.readAsString());
      final item = ledger.findByKey('高等数学/拉格朗日-1');
      expect(item, isNotNull);
      expect(item!.assisted, isTrue);
      expect(item.status, StudyItemStatus.assistedOrGap);
    });
  });
}
