import 'dart:async';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_cheatsheet_exporter.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_cheatsheet_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<Object?, Object?>?;
      final text = args?['text'] as String?;
      if (text != null) copied.add(text);
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

Widget _wrapStudio(Widget child, {Brightness brightness = Brightness.light, double textScale = 1.0}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: applyEduStudioTheme(testTheme(brightness)),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: Scaffold(body: child),
);

List<EduCheatSheetEntry> _sampleEntries() => const [
  EduCheatSheetEntry(
    subject: '线性代数',
    title: '实对称矩阵正交对角化',
    formula: r'Q^T A Q = \Lambda',
    keyIdea: '不同特征值对应的特征向量正交，重特征值需先正交化再单位化。',
    masteryScore: 0.92,
    sourceRef: '线代讲义.pdf P.14',
  ),
  EduCheatSheetEntry(
    subject: '概率统计',
    title: '贝叶斯后验概率',
    keyIdea: '先画出完备事件组树状图，再把目标分支除以全概率之和。',
    examTrapWarnings: ['分母全概率漏写互补事件', '条件概率方向写反'],
    masteryScore: 0.25,
    sourceRef: '概率论笔记.pdf P.9',
  ),
  EduCheatSheetEntry(
    subject: '高等数学',
    title: '分部积分法',
    formula: r'\int u\,dv = uv - \int v\,du',
    firstStepHints: ['见乘积积分先按反对幂指三选 u', '高次多项式配三角/指数优先令多项式为 u'],
    keyIdea: '利用乘积求导逆运算把被积函数逐步降阶。',
    trapWarning: '连续两次分部积分勿漏外层负号',
    examTrapWarnings: ['不定积分结尾补常数 C'],
    masteryScore: 0.45,
    sourceRef: '高数讲义.pdf P.42',
  ),
];

void main() {
  group('EduCheatSheetExporter firstStepHints & examTrapWarnings', () {
    test('renders firstStepHints and examTrapWarnings across Markdown, XSS-escaped HTML, and 4-col Anki TSV', () {
      const xss = '<script>alert("x")</script>';
      const img = '"><img src=x onerror=alert(1)>';
      final entries = [
        EduCheatSheetEntry(
          subject: '高等数学',
          title: '换元积分 $xss',
          formula: r'\int f(g(x))g^\prime(x)\,dx',
          firstStepHints: ['看到复合结构先凑微分 $xss', '带根号优先三角代换\t含制表符\n换行'],
          keyIdea: '把内层函数设为 u 简化积分',
          trapWarning: '定积分换元必须同步改上下限',
          examTrapWarnings: ['回代原变量勿遗漏 $img', '定积分换元必须同步改上下限'],
          masteryScore: 0.35,
          sourceRef: '高数 P.55',
        ),
      ];
      final options = EduCheatSheetOptions(
        examTitle: '考前急救单',
        firstStepHints: ['审题先圈条件与未知量 $xss'],
        examTrapWarnings: ['检查定义域与端点开闭 $img'],
      );

      final md = EduCheatSheetExporter.exportMarkdown(entries, options);
      expect(md, contains('## 第一步触发词速览'));
      expect(md, contains('审题先圈条件与未知量'));
      expect(md, contains('## 考场易错陷阱总览'));
      expect(md, contains('检查定义域与端点开闭'));
      expect(md, contains('**第一步触发词**：看到复合结构先凑微分'));
      expect(md, contains('> ⚠ 易错提醒：定积分换元必须同步改上下限；回代原变量勿遗漏'));
      // Duplicate trap between trapWarning and examTrapWarnings is deduplicated.
      expect('定积分换元必须同步改上下限'.allMatches(md).length, 1);

      final html = EduCheatSheetExporter.exportPrintableHtml(entries, options);
      expect(html, contains('column-count: 2'));
      expect(html, contains('@media print'));
      expect(html, contains('first-step-callout'));
      expect(html, contains('highlight-first-steps'));
      expect(html, contains('highlight-traps'));
      expect(html, isNot(contains('<script>')));
      expect(html, isNot(contains('<img')));
      expect(html, isNot(contains('http://')));
      expect(html, isNot(contains('https://')));
      expect(html, contains('&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;'));

      final tsv = EduCheatSheetExporter.exportAnkiTsv(entries, options);
      final lines = tsv.split('\n').where((l) => l.isNotEmpty).toList();
      expect(lines.take(3), ['#separator:tab', '#html:true', '#tags column:4']);
      final dataRow = lines[3];
      expect(dataRow, isNot(contains('\r')));
      final cols = dataRow.split('\t');
      expect(cols, hasLength(4));
      expect(cols[1], contains('<b>第一步：</b>'));
      expect(cols[1], contains('&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;'));
      expect(cols[1], isNot(contains('<script>')));
      expect(cols[2], contains('定积分换元必须同步改上下限'));
      expect(cols[2], contains('回代原变量勿遗漏'));
      expect(cols[2], isNot(contains('<img')));
    });

    test('fromBoardDocsAndLedger extracts hint steps into firstStepHints without duplicating traps', () {
      const steps = [
        EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.hint,
          title: '第一步判断型别',
          body: '先代入确认是否为 0/0 或 ∞/∞ 未定式',
        ),
        EduBoardStep(
          id: 's2',
          columnIndex: 0,
          order: 1,
          kind: EduStepKind.concept,
          title: '上下分别求导',
          body: '满足条件后对分子分母分别求导',
          formula: r'\lim \frac{f(x)}{g(x)} = \lim \frac{f^\prime(x)}{g^\prime(x)}',
        ),
        EduBoardStep(
          id: 's3',
          columnIndex: 0,
          order: 2,
          kind: EduStepKind.note,
          title: '误用条件',
          body: '非未定式不可强行求导',
        ),
      ];
      const board = EduBoardDoc(
        id: 'board_hints',
        title: '洛必达法则',
        subject: '高等数学',
        ledgerKey: '高等数学/洛必达-1',
        columns: [EduBoardColumn(id: 'c1', title: '推导', steps: steps)],
        steps: steps,
      );
      const ledger = StudyLedger(
        items: [
          StudyLedgerItem(
            key: '高等数学/洛必达-1',
            subject: '高等数学',
            title: '洛必达-1',
            sessionId: 's1',
            status: StudyItemStatus.needsReview,
            assisted: false,
            updatedAt: '2026-12-30T14:00:00Z',
            boardId: 'board_hints',
            mistake: '忘记检验 0/0 条件',
          ),
        ],
      );

      final entries = EduCheatSheetExporter.fromBoardDocsAndLedger(boards: [board], ledger: ledger);
      expect(entries, hasLength(1));
      final e = entries.single;
      expect(e.effectiveFirstStepHints, ['第一步判断型别：先代入确认是否为 0/0 或 ∞/∞ 未定式']);
      expect(e.effectiveTrapWarnings, ['忘记检验 0/0 条件', '误用条件：非未定式不可强行求导']);
      // Joined legacy trapWarning must not produce duplicate items in effectiveTrapWarnings.
      final md = EduCheatSheetExporter.exportMarkdown(entries);
      expect('忘记检验 0/0 条件'.allMatches(md).length, 1);
      expect('误用条件：非未定式不可强行求导'.allMatches(md).length, 1);

      // Updating examTrapWarnings via copyWith must not duplicate prior traps.
      final extended = e.copyWith(examTrapWarnings: [...e.effectiveTrapWarnings, '无穷大极限漏判型别']);
      expect(extended.effectiveTrapWarnings, ['忘记检验 0/0 条件', '误用条件：非未定式不可强行求导', '无穷大极限漏判型别']);
      expect(extended.trapWarning, '忘记检验 0/0 条件；误用条件：非未定式不可强行求导；无穷大极限漏判型别');

      // Equivalent legacy trapWarning and structured examTrapWarnings entries compare equal.
      const legacyOnly = EduCheatSheetEntry(
        subject: '高等数学',
        title: '洛必达法则',
        keyIdea: '上下分别求导',
        trapWarning: '忘记检验 0/0 条件',
        masteryScore: 0.4,
      );
      const structuredOnly = EduCheatSheetEntry(
        subject: '高等数学',
        title: '洛必达法则',
        keyIdea: '上下分别求导',
        examTrapWarnings: ['忘记检验 0/0 条件'],
        masteryScore: 0.4,
      );
      expect(legacyOnly, structuredOnly);
      expect(legacyOnly.hashCode, structuredOnly.hashCode);
    });
  });

  group('EduCheatSheetSheet widget & interaction tests', () {
    testWidgets('orders weakest-first and filters cleanly across 全部 / 仅薄弱与易错 / 含公式与第一步', (tester) async {
      _setViewport(tester, const Size(800, 900));
      final copied = _captureClipboard(tester);

      await tester.pumpWidget(_wrapStudio(EduCheatSheetSheet(entries: _sampleEntries())));
      await tester.pumpAndSettle();

      // Weakest-first order: 贝叶斯(25%) -> 分部积分(45%) -> 实对称矩阵(92%).
      final bayesY = tester.getTopLeft(find.text('贝叶斯后验概率')).dy;
      final ibpY = tester.getTopLeft(find.text('分部积分法')).dy;
      final symY = tester.getTopLeft(find.text('实对称矩阵正交对角化')).dy;
      expect(bayesY, lessThan(ibpY));
      expect(ibpY, lessThan(symY));

      // Switch to 仅薄弱与易错 -> hides mastered entry without traps.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-filter-weakAndTraps')));
      await tester.pumpAndSettle();
      expect(find.text('贝叶斯后验概率'), findsOneWidget);
      expect(find.text('分部积分法'), findsOneWidget);
      expect(find.text('实对称矩阵正交对角化'), findsNothing);

      // Switch to 含公式与第一步 -> hides entry with neither formula nor first-step hints.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-filter-formulasAndFirstSteps')));
      await tester.pumpAndSettle();
      expect(find.text('贝叶斯后验概率'), findsNothing);
      expect(find.text('分部积分法'), findsOneWidget);
      expect(find.text('实对称矩阵正交对角化'), findsOneWidget);

      // Export reflects the active filter (WYSIWYG).
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-export-kind-markdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-copy-btn')));
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      expect(copied.single, contains('分部积分法'));
      expect(copied.single, contains('实对称矩阵正交对角化'));
      expect(copied.single, isNot(contains('贝叶斯后验概率')));
    });

    testWidgets('Cloze mode hides answers by default, reveals on tap, tracks honest self-check tally, and resets', (
      tester,
    ) async {
      _setViewport(tester, const Size(800, 960));

      await tester.pumpWidget(_wrapStudio(EduCheatSheetSheet(entries: _sampleEntries())));
      await tester.pumpAndSettle();

      // Cloze starts ON by default: formulas, first steps, key ideas, and traps are masked.
      expect(find.text('挡住重点考自己 · 已开启'), findsOneWidget);
      expect(find.text('独立想起 0 / 翻看提示 0'), findsOneWidget);
      expect(find.text('考前自检统计 · 不计入「独立过」'), findsOneWidget);
      expect(find.textContaining(r'\int u\,dv'), findsNothing);
      expect(find.textContaining('先画出完备事件组树状图'), findsNothing);

      // Card 0 is 贝叶斯后验概率: tapping its keyIdea cloze pill reveals it and logs 翻看提示 1.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-cloze-0-keyIdea')));
      await tester.pumpAndSettle();
      expect(find.textContaining('先画出完备事件组树状图'), findsOneWidget);
      expect(find.text('独立想起 0 / 翻看提示 1'), findsOneWidget);

      // Once peeked, tapping 独立想起 on card 0 cannot retroactively upgrade peeked -> recalled.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-recalled-0')));
      await tester.pumpAndSettle();
      expect(find.text('独立想起 0 / 翻看提示 1'), findsOneWidget);

      // Card 1 is 分部积分法: tapping 独立想起 before peeking increments 独立想起 1 and reveals formula/firstStep/trap for verification.
      final recallCard1 = find.byKey(const ValueKey('edu-cheatsheet-recalled-1'));
      await tester.ensureVisible(recallCard1);
      await tester.tap(recallCard1);
      await tester.pumpAndSettle();
      expect(find.text('独立想起 1 / 翻看提示 1'), findsOneWidget);
      expect(find.textContaining(r'\int u\,dv = uv - \int v\,du'), findsOneWidget);
      expect(find.textContaining('见乘积积分先按反对幂指三选 u'), findsOneWidget);

      // Honest downgrade: if verification reveals a slip, tapping 翻看提示 downgrades recalled -> peeked.
      final peekCard1 = find.byKey(const ValueKey('edu-cheatsheet-peeked-1'));
      await tester.ensureVisible(peekCard1);
      await tester.tap(peekCard1);
      await tester.pumpAndSettle();
      expect(find.text('独立想起 0 / 翻看提示 2'), findsOneWidget);

      // Reset re-covers everything and resets tally to 0 / 0.
      final resetBtn = find.byKey(const ValueKey('edu-cheatsheet-reset'));
      await tester.ensureVisible(resetBtn);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(find.text('独立想起 0 / 翻看提示 0'), findsOneWidget);
      expect(find.textContaining(r'\int u\,dv = uv - \int v\,du'), findsNothing);

      // Turning Cloze OFF unveils all entries openly.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-cloze-toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining(r'\int u\,dv = uv - \int v\,du'), findsOneWidget);
      expect(find.textContaining('先画出完备事件组树状图'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-cloze-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-recalled-0')));
      await tester.pumpAndSettle();
      expect(find.text('独立想起 0 / 翻看提示 3'), findsOneWidget);
    });

    testWidgets('open-view filters preserve prior recall and only lock entries that were exposed', (tester) async {
      _setViewport(tester, const Size(800, 960));
      await tester.pumpWidget(_wrapStudio(EduCheatSheetSheet(entries: _sampleEntries())));
      Future<void> tap(String id) async {
        final target = find.byKey(ValueKey('edu-cheatsheet-$id'));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('recalled-0');
      await tap('filter-weakAndTraps');
      await tap('cloze-toggle');
      await tap('cloze-toggle');
      expect(find.text('独立想起 1 / 翻看提示 1'), findsOneWidget);
      await tap('reset');
      await tap('cloze-toggle');
      await tap('filter-formulasAndFirstSteps');
      await tap('cloze-toggle');
      expect(find.text('独立想起 0 / 翻看提示 3'), findsOneWidget);
    });

    testWidgets('1-tap offline export copies all 3 formats and handles async save callback + errors safely', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 900));
      final copied = _captureClipboard(tester);
      final savedCalls = <(EduCheatSheetExportKind, String, String)>[];
      final saveCompleter = Completer<String?>();
      var shouldThrow = false;

      await tester.pumpWidget(
        _wrapStudio(
          EduCheatSheetSheet(
            entries: _sampleEntries(),
            options: const EduCheatSheetOptions(examTitle: '期末微积分急救单'),
            onSaveExport: (kind, fileName, content) async {
              savedCalls.add((kind, fileName, content));
              if (shouldThrow) throw StateError('disk full');
              return saveCompleter.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Copy A4 printable HTML (default format).
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-copy-btn')));
      await tester.pumpAndSettle();
      expect(copied.last, contains('<!DOCTYPE html>'));
      expect(copied.last, contains('column-count: 2'));
      expect(find.byKey(const ValueKey('edu-cheatsheet-export-status')), findsOneWidget);

      // 2. Copy Markdown.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-export-kind-markdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-copy-btn')));
      await tester.pumpAndSettle();
      expect(copied.last, contains('# 期末微积分急救单'));
      expect(copied.last, contains('**第一步触发词**：'));

      // 3. Copy Anki TSV and test re-entrant save guard.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-export-kind-ankiTsv')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-copy-btn')));
      await tester.pumpAndSettle();
      expect(copied.last, contains('#separator:tab'));
      expect(copied.last, contains('#tags column:4'));

      // Tap save twice while first save is pending -> only 1 callback invocation.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-save-btn')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-save-btn')));
      await tester.pump();
      expect(savedCalls, hasLength(1));
      expect(savedCalls.single.$1, EduCheatSheetExportKind.ankiTsv);
      expect(savedCalls.single.$2, endsWith('.tsv'));

      saveCompleter.complete('已保存到本地下载目录');
      await tester.pumpAndSettle();
      expect(find.text('已保存到本地下载目录'), findsOneWidget);

      // Error path surfaces calm fallback message without throwing.
      shouldThrow = true;
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-save-btn')));
      await tester.pumpAndSettle();
      expect(find.text('文件保存失败，可改用一键复制'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('masks global hints & traps while Cloze is ON, deduplicates them, and resets cleanly', (
      tester,
    ) async {
      _setViewport(tester, const Size(800, 960));
      await tester.pumpWidget(
        _wrapStudio(
          EduCheatSheetSheet(
            entries: _sampleEntries(),
            options: const EduCheatSheetOptions(
              firstStepHints: ['先判型再变形', '先判型再变形'],
              examTrapWarnings: ['检查积分上下限与符号', '检查积分上下限与符号'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sheet-level hints & traps must NOT leak in plain text while Cloze mode is ON.
      expect(find.textContaining('先判型再变形'), findsNothing);
      expect(find.textContaining('检查积分上下限与符号'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-global-cloze-firstStep')));
      await tester.pumpAndSettle();
      expect(find.text('• 先判型再变形'), findsOneWidget);
      expect(find.textContaining('检查积分上下限与符号'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-global-cloze-trap')));
      await tester.pumpAndSettle();
      expect(find.text('⚠ 检查积分上下限与符号'), findsOneWidget);

      // Global highlights do not inflate per-card self-check counters; reset hides them again.
      expect(find.text('独立想起 0 / 翻看提示 0'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-reset')));
      await tester.pumpAndSettle();
      expect(find.textContaining('先判型再变形'), findsNothing);
      expect(find.textContaining('检查积分上下限与符号'), findsNothing);
    });

    testWidgets('empty-state reset invalidates stale export status and didUpdateWidget prunes removed tallies', (
      tester,
    ) async {
      _setViewport(tester, const Size(800, 900));
      final saveCompleter = Completer<String?>();
      const masteredNoFormula = [
        EduCheatSheetEntry(
          subject: '概率统计',
          title: '大数定律',
          keyIdea: '样本均值依概率收敛于期望',
          masteryScore: 0.95,
        ),
      ];

      await tester.pumpWidget(
        _wrapStudio(
          EduCheatSheetSheet(
            entries: masteredNoFormula,
            initialFilter: EduCheatSheetFilter.weakAndTraps,
            onSaveExport: (_, _, _) => saveCompleter.future,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Start saving while filtered view is empty, then return to all via empty-state CTA.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-save-btn')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-empty-show-all')));
      await tester.pumpAndSettle();
      saveCompleter.complete('已保存 0 条');
      await tester.pumpAndSettle();

      expect(find.text('大数定律'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-cheatsheet-export-status')), findsNothing);

      // Mark entry recalled, then replace entries via parent rebuild -> stale count is pruned.
      await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-recalled-0')));
      await tester.pumpAndSettle();
      expect(find.text('独立想起 1 / 翻看提示 0'), findsOneWidget);

      await tester.pumpWidget(
        _wrapStudio(
          EduCheatSheetSheet(entries: [_sampleEntries().first]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('独立想起 0 / 翻看提示 0'), findsOneWidget);
    });

    testWidgets('sanitizes dotted and supplementary-Unicode exam titles in export filenames', (tester) async {
      _setViewport(tester, const Size(800, 900));
      final names = <String>[];

      for (final title in ['../.env', '...', '${'a' * 39}🎓extra']) {
        await tester.pumpWidget(
          _wrapStudio(
            EduCheatSheetSheet(
              key: ValueKey(title),
              entries: _sampleEntries(),
              options: EduCheatSheetOptions(examTitle: title),
              onSaveExport: (_, fileName, _) async {
                names.add(fileName);
                return 'ok';
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-save-btn')));
        await tester.pumpAndSettle();
      }

      expect(names[0], 'env.html');
      expect(names[1], 'edu_cram_sheet.html');
      expect(names[2], '${'a' * 39}🎓.html');
      for (final name in names) {
        expect(name.startsWith('.'), isFalse);
        expect(name.contains('..'), isFalse);
        // Valid UTF-16: no unpaired surrogates.
        for (final unit in name.runes) {
          expect(unit < 0xD800 || unit > 0xDFFF, isTrue);
        }
      }
    });

    testWidgets('showEduCheatSheetSheet disables duplicate drag handle on phone and uses side drawer on desktop', (
      tester,
    ) async {
      for (final (size, expectSideDrawer) in [(const Size(390, 844), false), (const Size(1100, 800), true)]) {
        _setViewport(tester, size);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: applyEduStudioTheme(testTheme(Brightness.light)).copyWith(
              bottomSheetTheme: const BottomSheetThemeData(showDragHandle: true),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showEduCheatSheetSheet(context, entries: _sampleEntries()),
                    child: const Text('打开急救单'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开急救单'));
        await tester.pumpAndSettle();
        final sheetFinder = find.byType(EduCheatSheetSheet);
        expect(sheetFinder, findsOneWidget);
        final sheetWidget = tester.widget<EduCheatSheetSheet>(sheetFinder);
        expect(sheetWidget.isSideDrawer, expectSideDrawer);
        if (!expectSideDrawer) {
          final route = ModalRoute.of(tester.element(sheetFinder))! as ModalBottomSheetRoute<void>;
          expect(route.showDragHandle, isFalse);
        }

        await tester.tap(find.byKey(const ValueKey('edu-cheatsheet-close')));
        await tester.pumpAndSettle();
        expect(find.byType(EduCheatSheetSheet), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('renders with zero overflow across narrow, landscape, high text scale, long subjects, and Cloze OFF', (
      tester,
    ) async {
      final longSubjectEntries = [
        ..._sampleEntries(),
        const EduCheatSheetEntry(
          subject: '超长学科名称数学分析与高等代数综合专题复习',
          title: '拉格朗日乘数法与边界极值',
          formula: r'\nabla f = \lambda \nabla g',
          firstStepHints: ['先构造拉格朗日函数再列驻点方程'],
          keyIdea: '边界条件与内部驻点必须分别检验',
          examTrapWarnings: ['遗漏退化约束条件下的边界点'],
          masteryScore: 0.3,
        ),
      ];
      final cases = [
        (const Size(360, 640), 1.0, Brightness.light, true),
        (const Size(360, 640), 1.0, Brightness.dark, false),
        (const Size(320, 568), 1.3, Brightness.light, false),
        (const Size(667, 360), 1.0, Brightness.dark, false),
        (const Size(768, 1024), 1.0, Brightness.light, true),
        (const Size(1280, 800), 1.0, Brightness.dark, false),
      ];

      for (final (size, scale, brightness, clozeOn) in cases) {
        _setViewport(tester, size);
        await tester.pumpWidget(
          _wrapStudio(
            EduCheatSheetSheet(
              entries: longSubjectEntries,
              initialClozeEnabled: clozeOn,
              options: const EduCheatSheetOptions(
                firstStepHints: ['先判型再变形'],
                examTrapWarnings: ['检查积分上下限与符号'],
              ),
              onSaveExport: (_, _, _) async => '已保存',
            ),
            brightness: brightness,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        final appliedScale = MediaQuery.textScalerOf(tester.element(find.byType(EduCheatSheetSheet))).scale(10);
        expect(appliedScale, closeTo(scale * 10, 0.01));
        expect(tester.takeException(), isNull, reason: 'Overflow on $size / ${scale}x / $brightness / cloze=$clozeOn');
      }
    });
  });
}
