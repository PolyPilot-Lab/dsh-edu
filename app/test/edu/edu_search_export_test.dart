import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_cheatsheet_exporter.dart';
import 'package:dsh_app/edu/edu_knowledge_search.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_command_palette.dart';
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

Widget _wrapStudio(Widget child, {Brightness brightness = Brightness.light}) {
  final theme = applyEduStudioTheme(testTheme(brightness));
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Scaffold(body: Center(child: child)),
  );
}

EduBoardDoc _sampleBoardDoc() {
  const step1 = EduBoardStep(
    id: 'step_1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.concept,
    title: '微积分：分部积分法',
    body: '选择反对幂三指顺序确定 u 与 dv，将复杂乘积积分转化为更简单的积分形式。',
    formula: r'\int u\,dv = uv - \int v\,du',
    why: '合理选择 u 可使 du 降阶，避免越积越复杂',
    sourceRef: EduStepSourceRef(file: '高等数学讲义.pdf', page: 'P.42', quote: '分部积分法是乘积求导法则的逆运算。'),
  );
  const step2 = EduBoardStep(
    id: 'step_2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.note,
    title: '易错点：边界符号与常数 C',
    body: '连续两次分部积分时切勿漏掉外层负号，不定积分结尾务必补常数 C。',
    formula: r'\int x \sin(x)\,dx = -x\cos(x) + \sin(x) + C',
  );
  return const EduBoardDoc(
    id: 'board_ibp_01',
    title: '分部积分专题',
    subject: '高等数学',
    ledgerKey: '高等数学/分部积分-1',
    columns: [
      EduBoardColumn(id: 'col_1', title: '核心公式与陷阱', steps: [step1, step2]),
    ],
    steps: [step1, step2],
  );
}

EduMaterialRecord _sampleMaterial() => const EduMaterialRecord(
  id: 'mat_la_01',
  fileName: '线性代数期末讲义.pdf',
  format: 'pdf',
  importedAt: '2026-12-20T10:00:00Z',
  questionCount: 12,
  pages: [
    EduSourcePageRecord(
      pageNumber: 14,
      label: 'P.14',
      text: '设 A 为 n 阶实对称矩阵，则 A 的不同特征值对应的特征向量彼此正交，且可正交对角化 (Matrix Eigenvalues)。',
    ),
    EduSourcePageRecord(pageNumber: 15, label: 'P.15', text: '二次型配方法与正定矩阵的顺序主子式判定准则：各阶顺序主子式均严格大于零。'),
  ],
);

StudyLedger _sampleLedger() => const StudyLedger(
  items: [
    StudyLedgerItem(
      key: '高等数学/分部积分-1',
      subject: '高等数学',
      title: '分部积分-1',
      sessionId: 'sess-calc-1',
      status: StudyItemStatus.assistedOrGap,
      assisted: true,
      updatedAt: '2026-12-30T14:00:00Z',
      sourceRef: '高等数学讲义.pdf P.42',
      boardId: 'board_ibp_01',
      mistake: '第二次分部积分展开时遗漏负号',
      note: '按反对幂指三选 u',
    ),
    StudyLedgerItem(
      key: '线性代数/特征值对角化-2',
      subject: '线性代数',
      title: '特征值对角化-2',
      sessionId: 'sess-la-2',
      status: StudyItemStatus.independentPass,
      assisted: false,
      reviewStage: 2,
      updatedAt: '2026-12-30T15:00:00Z',
      sourceRef: '线性代数期末讲义.pdf P.14',
      note: '特征向量需施密特正交化并单位化',
    ),
    StudyLedgerItem(
      key: '概率统计/贝叶斯公式-3',
      subject: '概率统计',
      title: '贝叶斯公式-3',
      sessionId: 'sess-prob-3',
      status: StudyItemStatus.needsReview,
      assisted: false,
      updatedAt: '2026-12-30T16:00:00Z',
      mistake: '分母全概率漏掉互补事件分支',
      note: '先画条件概率树再写后验概率',
    ),
  ],
);

EduKnowledgeSearchIndex _buildRichIndex() {
  final index = EduKnowledgeSearchIndex();
  index.addDefaultCommands();
  index.addBoardDoc(_sampleBoardDoc().copyWith(revealStepByStep: false));
  index.addBookshelfMaterial(_sampleMaterial(), subject: '线性代数', bookId: 'book_la');
  index.addStudyLedger(_sampleLedger());
  return index;
}

void main() {
  group('eduTokenizeSearchText', () {
    test('generates overlapping CJK bigrams and unigrams for Chinese text', () {
      final tokens = eduTokenizeSearchText('分部积分');
      expect(tokens, containsAllInOrder(['分部', '部积', '积分', '分', '部', '积']));
      expect(tokens.toSet(), equals({'分部', '部积', '积分', '分', '部', '积'}));
    });

    test('lowercases Latin/number words and preserves math identifiers alongside CJK', () {
      final tokens = eduTokenizeSearchText(r'求 \sin(x) + \cos(x) 与 Matrix2D 特征值');
      expect(tokens, containsAll(['sin', 'x', 'cos', 'matrix2d', '特征', '征值', '求', '与']));
    });

    test('normalizes full-width Latin digits/letters and handles punctuation cleanly', () {
      expect(eduTokenizeSearchText('Ｍａｔｒｉｘ３  λ_1'), containsAll(['matrix3', 'λ_1']));
      expect(eduTokenizeSearchText('   ... --- !!!  '), isEmpty);
    });
  });

  group('EduKnowledgeSearchIndex (Okapi BM25)', () {
    test('prediction search shows the question without gated content, even in direct documents', () {
      final board = parseEduBoard(r'''{
        "id":"predict", "title":"求导", "reveal":"all",
        "steps":[
          {"id":"media", "title":"先猜系数", "body":"先猜一猜导数结果。", "formula":"(x^2)' = 2x",
            "why":"ReasonSecret", "say":"VoiceSecret",
            "lab":{"type":"tangent","power":2,"at":1},
            "sourceRef":{"file":"讲义.pdf","page":"P.42","quote":"QuoteSecret","maskedAnswer":"AnswerSecret"},
            "closedBook":{"stem":"RetestSecret","expectedAnswer":"KeySecret","hint":"HintSecret"},
            "predict":{"question":"系数是多少？","options":["1","2"],"correctIndex":1,"revealExplanation":"ProofSecret"}},
          {"id":"text", "title":"再猜一次", "body":"BodySecret",
            "predict":{"question":"哪种方法？","options":["甲","乙"]}}
        ]
      }''')!;
      final index = EduKnowledgeSearchIndex()..addBoardDoc(board);
      expect(index.search('系数').single.snippet, contains('系数是多少'));
      expect(index.search('哪种方法').single.snippet, contains('哪种方法'));
      final hidden = RegExp('2x|Secret|切线可动实验');
      for (final hit in index.search('')) {
        expect(hit.snippet, isNot(matches(hidden)));
      }
      for (final step in board.steps) {
        final direct = EduSearchDocument.fromBoardStep(board, step);
        expect(direct.body, step.predict!.question);
        expect(direct.metadata, isNot(contains('formula')));
        expect([direct.title, direct.subtitle, direct.tags, direct.metadata].join(), isNot(matches(hidden)));
      }
      for (final query in ['2x', 'VoiceSecret', 'BodySecret', '切线可动实验']) {
        expect(index.search(query), isEmpty, reason: query);
      }
    });

    test('board search stops at the first unrecorded assist, including on reveal-all boards', () {
      for (final kind in ['hint', 'result']) {
        final board = parseEduBoard('''{
          "title":"题目", "reveal":"all", "steps":[
            {"title":"原题","body":"PublicStem","formula":"PublicFormula","say":"VoiceSecret",
              "sourceRef":{"file":"讲义.pdf","page":"P.42","quote":"QuoteSecret","maskedAnswer":"AnswerSecret"}},
            {"kind":"$kind","title":"TitleSecret","body":"BodySecret","formula":"FormulaSecret"},
            {"title":"AfterSecret","body":"LaterSecret"}
          ]
        }''')!;
        final index = EduKnowledgeSearchIndex()..addBoardDoc(board);
        final doc = index.search('').single.document;
        expect(doc.body, contains('PublicStem'));
        expect(doc.body, isNot(contains('Secret')));
        expect(index.search('PublicFormula').single.document.metadata['formula'], 'PublicFormula');
        expect(index.search('TitleSecret'), isEmpty);
        expect(index.search('LaterSecret'), isEmpty);
        for (final step in board.steps.skip(1)) {
          final direct = EduSearchDocument.fromBoardStep(board, step);
          expect(direct.metadata, isNot(contains('stepId')));
          expect(
            [direct.title, direct.body, direct.subtitle, direct.tags, direct.metadata].join(),
            isNot(contains('Secret')),
          );
        }
        final blocked = board.copyWith(steps: board.steps.skip(1).toList());
        expect(EduSearchDocument.fromBoardDoc(blocked).single.metadata, isNot(contains('stepId')));
      }
    });

    test('replacing an open board removes previously indexed steps outside its initial reveal', () {
      final board = _sampleBoardDoc();
      final index = EduKnowledgeSearchIndex()
        ..addBoardDoc(board.copyWith(revealStepByStep: false))
        ..addBoardDoc(board.copyWith(id: 'other', revealStepByStep: false));
      expect(index.search('sin'), hasLength(2));
      index.addBoardDoc(board);
      expect(index.search('sin').single.document.metadata['boardId'], 'other');
      expect(index.search('').where((hit) => hit.document.metadata['boardId'] == board.id), hasLength(1));
      expect(EduSearchDocument.fromBoardStep(board, board.steps.last).metadata, isNot(contains('formula')));
    });

    test('masked source search excludes quoted CSV answers from browse, matches and direct pages', () {
      final material = _sampleMaterial().copyWith(
        fileName: '练习.csv',
        format: 'csv',
        pages: const [EduSourcePageRecord(pageNumber: 8, text: '"题目","答案","解析"\n"最大行星？","木星","气态巨行星"')],
      );
      final index = EduKnowledgeSearchIndex()..addBookshelfMaterial(material, bookId: 'geography');
      final direct = EduSearchDocument.fromSourcePage(material, material.pages.single);
      expect(direct.body, contains('最大行星'));
      expect(direct.body, isNot(matches(RegExp('木星|气态巨行星'))));
      for (final query in ['', '最大行星']) {
        final hit = index.search(query).single;
        expect(hit.document.body, direct.body);
        expect(hit.document.metadata['bookId'], 'geography');
        expect(hit.document.metadata['pageNumber'], 8);
        expect(hit.document.subtitle, contains('[P.8 原页]'));
        expect(hit.snippet, contains('最大行星'));
        expect(hit.snippet, isNot(matches(RegExp('木星|气态巨行星'))));
      }
      expect(index.search('木星'), isEmpty);
      expect(index.search('气态'), isEmpty);
      // A BM25 query can still match the public bigram 行星 from the stem.
      for (final hit in index.search('气态巨行星')) {
        expect(hit.snippet, isNot(contains('气态')));
      }
    });

    test('per-question answers stay out of multi-page search even without an aggregate answer key', () {
      final material = _sampleMaterial().copyWith(
        pages: const [
          EduSourcePageRecord(pageNumber: 1, text: '1. 求函数的导数？\n答案：HiddenAlpha'),
          EduSourcePageRecord(pageNumber: 2, text: '2. 求函数的积分？\n答案：HiddenBeta'),
        ],
      );
      final index = EduKnowledgeSearchIndex()..addBookshelfMaterial(material);
      expect(index.search('导数').single.document.metadata['pageNumber'], 1);
      expect(index.search('积分').single.document.metadata['pageNumber'], 2);
      for (final page in material.pages) {
        expect(EduSearchDocument.fromSourcePage(material, page).body, isNot(contains('Hidden')));
      }
      expect(index.search('HiddenAlpha'), isEmpty);
      expect(index.search('HiddenBeta'), isEmpty);
    });

    test('masked source search handles cross-page keys and quoted answer continuations', () {
      final material = _sampleMaterial().copyWith(
        pages: const [
          EduSourcePageRecord(pageNumber: 1, text: '1. 太阳系中最大的行星是哪颗？\n参考答案'),
          EduSourcePageRecord(pageNumber: 2, text: '1. JupiterSecret'),
        ],
      );
      final index = EduKnowledgeSearchIndex()..addBookshelfMaterial(material);
      expect(index.search('JupiterSecret'), isEmpty);
      expect(index.search('太阳系').single.document.metadata['pageNumber'], 1);
      expect(EduSearchDocument.fromSourcePage(material, material.pages.last).body, isNot(contains('JupiterSecret')));

      final split = material.copyWith(
        fileName: '试卷.csv',
        format: 'csv',
        pages: const [
          EduSourcePageRecord(pageNumber: 3, text: '题目,答案\n最大行星？,"第一行'),
          EduSourcePageRecord(pageNumber: 4, text: '2. 木星？\n末行"\n地球的卫星？,月球\n\n3. 计算1+1？\n答案：2'),
        ],
      );
      final csv = EduKnowledgeSearchIndex()..addBookshelfMaterial(split);
      expect(csv.search('地球的卫星').single.document.metadata['pageNumber'], 4);
      expect(csv.search('月球'), isEmpty);
      expect(csv.search('木星'), isEmpty);
      expect(csv.search('').map((hit) => hit.snippet).join(), isNot(matches(RegExp('第一行|木星|末行|月球'))));
      final malformed = split.copyWith(
        pages: const [EduSourcePageRecord(pageNumber: 5, text: '"题目","答案","解析"\n"最大行星？","SECRET","未闭合')],
      );
      expect(EduSearchDocument.fromSourcePage(malformed, malformed.pages.single).body, isNot(contains('SECRET')));
    });

    test('title match beats body-only match', () {
      final index = EduKnowledgeSearchIndex(
        documents: const [
          EduSearchDocument(
            id: 'body_doc',
            kind: EduSearchKind.boardStep,
            title: '通用微积分推导模板',
            body: '这一步演示分部积分的核心展开步骤与变形技巧。',
          ),
          EduSearchDocument(
            id: 'title_doc',
            kind: EduSearchKind.boardStep,
            title: '分部积分核心推导',
            body: '通用微积分推导模板与变形技巧说明。',
          ),
        ],
      );

      final hits = index.search('分部积分');
      expect(hits, hasLength(2));
      expect(hits.first.document.id, 'title_doc');
      expect(hits.first.score, greaterThan(hits[1].score));
    });

    test('rare term beats common term under BM25 IDF', () {
      final index = EduKnowledgeSearchIndex(
        documents: const [
          EduSearchDocument(
            id: 'doc_rare',
            kind: EduSearchKind.materialPage,
            title: '线性代数专题笔记',
            body: 'eigenvalue computation in orthogonal decomposition.',
          ),
          EduSearchDocument(
            id: 'doc_common_1',
            kind: EduSearchKind.materialPage,
            title: '微积分专题笔记一',
            body: 'calculus limits and continuity review.',
          ),
          EduSearchDocument(
            id: 'doc_common_2',
            kind: EduSearchKind.materialPage,
            title: '微积分专题笔记二',
            body: 'calculus derivatives and chain rule practice.',
          ),
          EduSearchDocument(
            id: 'doc_common_3',
            kind: EduSearchKind.materialPage,
            title: '微积分专题笔记三',
            body: 'calculus series convergence criteria.',
          ),
        ],
      );

      final hits = index.search('calculus eigenvalue');
      expect(hits, isNotEmpty);
      expect(hits.first.document.id, 'doc_rare');
      expect(hits.first.score, greaterThan(hits[1].score));
    });

    test('Chinese partial query "分部积分" matches "微积分：分部积分法" and filters incidental unigram noise', () {
      final index = EduKnowledgeSearchIndex(
        documents: const [
          EduSearchDocument(
            id: 'incidental',
            kind: EduSearchKind.materialPage,
            title: '分数与面积计算',
            body: '本节讨论部分图形面积拆分与分数化简。',
          ),
          EduSearchDocument(
            id: 'partial_bigram',
            kind: EduSearchKind.materialPage,
            title: '线性积分变换导论',
            body: '介绍定积分与拉普拉斯积分变换性质。',
          ),
          EduSearchDocument(id: 'target', kind: EduSearchKind.boardStep, title: '微积分：分部积分法', body: '利用乘积求导逆运算化简复杂积分。'),
        ],
      );

      final hits = index.search('分部积分');
      expect(hits, isNotEmpty);
      expect(hits.first.document.id, 'target');
      // Incidental unigram-only doc should not pollute multi-char CJK query results.
      expect(hits.map((h) => h.document.id), isNot(contains('incidental')));
      expect(hits.first.titleMatchRanges, isNotEmpty);
      final highlightedTitles = [
        for (final r in hits.first.titleMatchRanges) hits.first.document.title.substring(r.$1, r.$2),
      ];
      expect(highlightedTitles, contains('分部积分'));

      // Single-character CJK query still works when no bigrams exist in query.
      final singleCharHits = index.search('积');
      expect(singleCharHits.map((h) => h.document.id), containsAll(['target', 'incidental']));
    });

    test('extracts contextual snippet <= 120 chars centered around match with valid highlight spans', () {
      final longBody =
          '${'前置背景概念推导与符号约定说明文字重复填充。' * 10}'
          '关键定理：利用分部积分法求解含指数与三角函数乘积的不定积分。'
          '${'后续习题拓展练习与数值检验说明文字重复填充。' * 10}';

      final index = EduKnowledgeSearchIndex(
        documents: [
          EduSearchDocument(id: 'long_doc', kind: EduSearchKind.materialPage, title: '高等数学讲义长页', body: longBody),
        ],
      );

      final hits = index.search('分部积分法');
      expect(hits, hasLength(1));
      final hit = hits.single;
      expect(hit.snippet.length, lessThanOrEqualTo(120));
      expect(hit.snippet, contains('分部积分法'));
      expect(hit.matchRanges, isNotEmpty);

      var prevEnd = -1;
      for (final (start, end) in hit.matchRanges) {
        expect(start, greaterThanOrEqualTo(0));
        expect(end, greaterThan(start));
        expect(end, lessThanOrEqualTo(hit.snippet.length));
        expect(start, greaterThanOrEqualTo(prevEnd));
        prevEnd = end;
      }
      final matchedText = hit.matchRanges.map((r) => hit.snippet.substring(r.$1, r.$2)).join();
      expect(matchedText, contains('分部积分'));
    });

    test('indexes EduBoardDoc, EduMaterialRecord, and StudyLedgerItem with filtering', () {
      final index = _buildRichIndex();

      // Whiteboard step search via formula token `sin`
      final sinHits = index.search('sin', kind: EduSearchKind.boardStep);
      expect(sinHits, isNotEmpty);
      expect(sinHits.first.document.metadata['boardId'], 'board_ibp_01');

      // Bookshelf material page search via English token `matrix`
      final matrixHits = index.search('matrix', kind: EduSearchKind.materialPage);
      expect(matrixHits, hasLength(1));
      expect(matrixHits.single.document.metadata['pageNumber'], 14);
      expect(matrixHits.single.document.metadata['fileName'], '线性代数期末讲义.pdf');

      // Study ledger item search via Chinese mistake keywords + subject filter
      final ledgerHits = index.search('全概率', kind: EduSearchKind.ledgerItem, subject: '概率统计');
      expect(ledgerHits, hasLength(1));
      expect(ledgerHits.single.document.metadata['ledgerKey'], '概率统计/贝叶斯公式-3');

      // Prefix search works for live typing and exact match outranks prefix-only
      final prefixHits = index.search('matr');
      expect(prefixHits, isNotEmpty);
      expect(prefixHits.first.document.id, 'material:mat_la_01:p14');
    });

    test('defaultStudioCommands keeps search recall for 待独立过 alongside 待复测', () {
      final index = EduKnowledgeSearchIndex(documents: EduSearchDocument.defaultStudioCommands());
      expect(index.search('待复测').map((h) => h.document.id), contains('cmd:start_flash_retest'));
      expect(index.search('待独立过').map((h) => h.document.id), contains('cmd:start_flash_retest'));
    });
  });

  group('EduCheatSheetExporter', () {
    test('current exposure keeps a historical pass weak until a fresh variant succeeds', () async {
      final root = await Directory.systemTemp.createTemp('edu-search-ledger-');
      addTearDown(() => root.delete(recursive: true));
      final file = File.fromUri(root.uri.resolve('ledger.json'));
      final writer = StudyLedgerLocalWriter.forFile(resolveFile: () async => file);
      for (final viewed in [true, false]) {
        final key = viewed ? '数学/行星轨道' : '数学/圆周运动';
        final first = (await writer.recordIndependentPass(key: key)).item!;
        List<EduCheatSheetEntry> entries(StudyLedgerItem item) =>
            EduCheatSheetExporter.fromBoardDocsAndLedger(ledgerItems: [item]);
        expect(EduCheatSheetExporter.filterEntries(entries(first)), isEmpty);

        final exposed = (viewed ? await writer.recordView(key: key) : await writer.recordAssist(key: key)).item!;
        expect(exposed.status, StudyItemStatus.independentPass);
        expect(exposed.seenAnswer, viewed);
        expect(exposed.assisted, !viewed);
        final list = entries(exposed);
        final weak = EduCheatSheetExporter.filterEntries(list).single;
        final label = viewed ? '本轮已查看答案' : '本轮已受助';
        expect(weak.tags, contains(label));
        for (final text in [
          EduCheatSheetExporter.exportMarkdown(list),
          EduCheatSheetExporter.exportPrintableHtml(list),
          EduCheatSheetExporter.exportAnkiTsv(list),
        ]) {
          expect(text, contains(label));
        }
        expect((await writer.recordIndependentPass(key: '$key-变式', variantOf: key)).ok, isTrue);
        final cleared = StudyLedger.parse(await file.readAsString()).findByKey(key)!;
        expect(cleared.seenAnswer || cleared.assisted, isFalse);
        expect(EduCheatSheetExporter.filterEntries(entries(cleared)), isEmpty);
      }
    });

    test('merges boards and ledger items and filters weak items (< 0.85) by default', () {
      final entries = EduCheatSheetExporter.fromBoardDocsAndLedger(
        boards: [_sampleBoardDoc()],
        ledger: _sampleLedger(),
      );

      // 3 ledger items (board_ibp_01 merged into 高等数学/分部积分-1, so no duplicate board!)
      expect(entries, hasLength(3));
      final ibpEntry = entries.firstWhere((e) => e.title == '分部积分-1');
      expect(ibpEntry.formula, isNotNull);
      expect(ibpEntry.trapWarning, contains('负号'));
      expect(ibpEntry.masteryScore, lessThan(0.85));

      final weakOnly = EduCheatSheetExporter.filterEntries(entries);
      expect(weakOnly.map((e) => e.title), containsAll(['分部积分-1', '贝叶斯公式-3']));
      expect(weakOnly.map((e) => e.title), isNot(contains('特征值对角化-2')));
      // Weakest item sorted first (needsReview 0.25 < assistedOrGap 0.45)
      expect(weakOnly.first.title, '贝叶斯公式-3');

      final includeAll = EduCheatSheetExporter.filterEntries(entries, const EduCheatSheetOptions(onlyWeakItems: false));
      expect(includeAll, hasLength(3));
    });

    test('exports Markdown grouped by subject with formula blocks and pitfall callouts', () {
      final entries = [
        const EduCheatSheetEntry(
          subject: '高等数学',
          title: '分部积分法',
          formula: r'\int u\,dv = uv - \int v\,du',
          keyIdea: '按反对幂三指顺序选取 u',
          trapWarning: '连续分部积分勿漏外层负号',
          masteryScore: 0.40,
          sourceRef: '高等数学讲义.pdf P.42',
          tags: ['微积分', '必考'],
        ),
        const EduCheatSheetEntry(
          subject: '线性代数',
          title: '实对称矩阵正交对角化',
          formula: r'Q^T A Q = \Lambda',
          keyIdea: '不同特征值特征向量自动正交，重特征值需正交化',
          trapWarning: '忘记把特征向量单位化',
          masteryScore: 0.55,
          sourceRef: '线性代数期末讲义.pdf P.14',
        ),
        const EduCheatSheetEntry(subject: '线性代数', title: '已熟练掌握的行列式展开', keyIdea: '按零最多行展开', masteryScore: 0.96),
      ];

      final md = EduCheatSheetExporter.exportMarkdown(entries, const EduCheatSheetOptions(examTitle: '期末微积分与线代急救单页'));
      expect(md, contains('# 期末微积分与线代急救单页'));
      expect(md, contains('## 高等数学'));
      expect(md, contains('## 线性代数'));
      expect(md, contains(r'\int u\,dv = uv - \int v\,du'));
      expect(md, contains('> ⚠ 易错提醒：连续分部积分勿漏外层负号'));
      expect(md, contains('出处：高等数学讲义.pdf P.42'));
      expect(md, isNot(contains('已熟练掌握的行列式展开')));
    });

    test('exports zero-CDN 2-column printable HTML with strict XSS escaping', () {
      const xssPayload = '<script>alert(1)</script>';
      const imgPayload = '"><img src=x onerror="alert(\'xss\')">';
      final entries = [
        const EduCheatSheetEntry(
          subject: '安全测试 & <高数>',
          title: '恶意见证 $xssPayload',
          formula: 'a < b && c > d $xssPayload',
          keyIdea: '公式比较 x < y 且 $imgPayload',
          trapWarning: '警惕 $xssPayload 注入 & 引号 "test" \'ok\'',
          masteryScore: 0.30,
          sourceRef: '讲义 <P.1> "原页"',
          tags: ['<tag>', 'a&b'],
        ),
      ];

      final html = EduCheatSheetExporter.exportPrintableHtml(
        entries,
        const EduCheatSheetOptions(examTitle: '考前急救 $xssPayload', generatedAtLabel: '2026 <rev>'),
      );

      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains('@media print'));
      expect(html, contains('column-count: 2'));
      // Zero external CDN references
      expect(html, isNot(contains('http://')));
      expect(html, isNot(contains('https://')));
      // Strict HTML escaping: raw script/img tags must never appear
      expect(html, isNot(contains('<script>')));
      expect(html, isNot(contains('</script>')));
      expect(html, isNot(contains('<img')));
      expect(html, contains('&lt;script&gt;alert(1)&lt;/script&gt;'));
      expect(html, contains('&amp;'));
      expect(html, contains('&quot;'));
      expect(html, contains('&#39;'));
    });

    test('exports standards-compliant Anki TSV with exact 4 columns after tab/newline sanitization', () {
      final entries = [
        const EduCheatSheetEntry(
          subject: '高等\t数学\n(上)',
          title: '分部积分\t第1题\r\n带换行',
          formula: 'u = x\tdv = sin(x)dx\nresult < 0',
          keyIdea: '第一行思路\n第二行\t含制表符 & <script>alert(1)</script>',
          trapWarning: '易错点1\r\n易错点2\t勿忘常数C',
          masteryScore: 0.42,
          sourceRef: '讲义\tP.42\n原页',
          tags: ['微 积 分', '易错\t点', '重点\n题'],
        ),
        const EduCheatSheetEntry(subject: '概率统计', title: '贝叶斯公式', keyIdea: '后验等于先验乘似然除以全概率', masteryScore: 0.35),
      ];

      final tsv = EduCheatSheetExporter.exportAnkiTsv(entries);
      final lines = tsv.split('\n').where((l) => l.isNotEmpty).toList();
      expect(lines[0], '#separator:tab');
      expect(lines[1], '#html:true');
      expect(lines[2], '#tags column:4');

      final dataLines = lines.skip(3).toList();
      expect(dataLines, hasLength(2));
      for (final row in dataLines) {
        expect(row, isNot(contains('\r')));
        final cols = row.split('\t');
        expect(cols, hasLength(4), reason: 'Each Anki TSV row must have exact 4 columns: $row');
      }

      // Weakest item (0.35 贝叶斯公式) is emitted first; second row (0.42 分部积分)
      // verifies HTML escaping, tab stripping, and newline -> <br> sanitization.
      expect(dataLines[0], contains('贝叶斯公式'));
      final sanitizedCols = dataLines[1].split('\t');
      expect(sanitizedCols[0], contains('<br>'));
      expect(sanitizedCols[1], contains('&lt;script&gt;alert(1)&lt;/script&gt;'));
      expect(sanitizedCols[1], isNot(contains('<script>')));
      expect(sanitizedCols[2], contains('⚠'));
      expect(sanitizedCols[2], contains('<br>'));
      // Tags column has no tabs and merges internal whitespace into underscores
      expect(sanitizedCols[3], contains('dsh-edu'));
      expect(sanitizedCols[3], contains('weak'));
      expect(sanitizedCols[3], contains('微_积_分'));
    });
  });

  group('EduCommandPalette widget tests', () {
    testWidgets('palette browse and search never render a masked answer or explanation', (tester) async {
      _setViewport(tester, const Size(900, 700));
      final index = EduKnowledgeSearchIndex()
        ..addBookshelfMaterial(
          _sampleMaterial().copyWith(
            pages: const [EduSourcePageRecord(pageNumber: 1, text: '1. 最大行星？\n答案：木星\n解析：气态巨行星')],
          ),
        );
      await tester.pumpWidget(_wrapStudio(EduCommandPalette(index: index)));
      await tester.pumpAndSettle();
      for (final query in ['', '最大行星']) {
        if (query.isNotEmpty) {
          await tester.enterText(find.byKey(const Key('edu_command_palette_input')), query);
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('最大行星', findRichText: true), findsWidgets);
        expect(find.textContaining(RegExp('木星|气态巨行星'), findRichText: true), findsNothing);
        expect(find.bySemanticsLabel(RegExp('木星|气态巨行星')), findsNothing);
      }
    });

    testWidgets('supports live filtering, category switching, and empty state recovery', (tester) async {
      _setViewport(tester, const Size(900, 700));
      final index = _buildRichIndex();

      await tester.pumpWidget(_wrapStudio(EduCommandPalette(index: index)));
      await tester.pumpAndSettle();

      // Default browse view shows built-in commands & badge pills
      expect(find.text('导出考前急救单页'), findsOneWidget);
      expect(find.text('导出 Anki 牌组'), findsOneWidget);
      expect(find.text('⌘K'), findsOneWidget);
      expect(find.text('↑↓'), findsOneWidget);

      // Category chip switching -> 讲义 (materialPage)
      await tester.tap(find.byKey(const Key('edu_command_palette_filter_materialPage')));
      await tester.pumpAndSettle();
      expect(find.text('线性代数期末讲义.pdf · P.14'), findsOneWidget);
      expect(find.text('导出考前急救单页'), findsNothing);

      // Switch back to 全部 and type Chinese query "分部积分"
      await tester.tap(find.byKey(const Key('edu_command_palette_filter_all')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('edu_command_palette_input')), '分部积分');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('edu_command_palette_hit_board:board_ibp_01:step_1')), findsOneWidget);

      // Enter query with zero matches -> shows calm empty state + reset action
      await tester.enterText(find.byKey(const Key('edu_command_palette_input')), '不存在的量子拓扑定理XYZ');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('edu_command_palette_empty')), findsOneWidget);
      expect(find.textContaining('未找到与「不存在的量子拓扑定理XYZ」匹配的条目'), findsOneWidget);

      await tester.tap(find.text('清除筛选并显示全部'));
      await tester.pumpAndSettle();
      expect(find.text('导出考前急救单页'), findsOneWidget);
    });

    testWidgets('keyboard ArrowDown + Enter selects second item and Escape closes palette', (tester) async {
      _setViewport(tester, const Size(900, 700));
      final index = EduKnowledgeSearchIndex(
        documents: [
          EduSearchDocument.command(id: 'cmd_first', title: '第一条指令', subtitle: '首项'),
          EduSearchDocument.command(id: 'cmd_second', title: '第二条指令', subtitle: '次项'),
          EduSearchDocument.command(id: 'cmd_third', title: '第三条指令', subtitle: '三项'),
        ],
      );

      EduSearchHit? selectedHit;
      var closeCount = 0;

      await tester.pumpWidget(
        _wrapStudio(
          EduCommandPalette(index: index, onSelectResult: (hit) => selectedHit = hit, onClose: () => closeCount += 1),
        ),
      );
      await tester.pumpAndSettle();

      // Move down once to select the second command, then press Enter
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(selectedHit, isNotNull);
      expect(selectedHit!.document.id, 'cmd:cmd_second');

      // ArrowUp wraps cleanly and Escape triggers onClose
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closeCount, 1);
    });

    testWidgets('showEduCommandPalette modal opens, selects hit, and pops cleanly', (tester) async {
      _setViewport(tester, const Size(1024, 768));
      final index = _buildRichIndex();
      EduSearchHit? callbackHit;
      EduSearchHit? returnedHit;

      await tester.pumpWidget(
        _wrapStudio(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                returnedHit = await showEduCommandPalette(
                  context,
                  index: index,
                  onSelectResult: (hit) => callbackHit = hit,
                );
              },
              child: const Text('打开面板'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开面板'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('edu_command_palette_input')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('edu_command_palette_input')), 'Anki');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(callbackHit?.document.metadata['commandId'], 'export_anki_deck');
      expect(returnedHit?.document.metadata['commandId'], 'export_anki_deck');
      expect(find.byKey(const Key('edu_command_palette_input')), findsNothing);
    });

    testWidgets('EduCheatSheetPreviewSheet switches formats and copies without error', (tester) async {
      _setViewport(tester, const Size(768, 900));
      mockClipboard(tester);
      final entries = EduCheatSheetExporter.fromBoardDocsAndLedger(
        boards: [_sampleBoardDoc()],
        ledger: _sampleLedger(),
      );

      await tester.pumpWidget(
        _wrapStudio(SizedBox(width: 640, height: 540, child: EduCheatSheetPreviewSheet(entries: entries))),
      );
      await tester.pumpAndSettle();

      // Default HTML preview contains doctype
      expect(find.textContaining('<!DOCTYPE html>'), findsOneWidget);

      // Switch to Anki TSV
      await tester.tap(find.text('Anki TSV'));
      await tester.pumpAndSettle();
      expect(find.textContaining('#separator:tab'), findsOneWidget);

      // Switch to Markdown
      await tester.tap(find.text('Markdown'));
      await tester.pumpAndSettle();
      expect(find.textContaining('## 高等数学'), findsOneWidget);

      // Copy button updates confirmation label
      await tester.tap(find.byKey(const Key('edu_cheatsheet_copy_btn')));
      await tester.pump();
      expect(find.text('已复制到剪贴板'), findsOneWidget);

      // Flush the 2s confirmation reset timer cleanly
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('EduCommandPalette responsive & theme matrix (zero overflow)', () {
    final viewports = <({String name, Size size})>[
      (name: '360x640 narrow phone', size: const Size(360, 640)),
      (name: '768x1024 tablet', size: const Size(768, 1024)),
      (name: '1280x800 desktop', size: const Size(1280, 800)),
    ];

    for (final vp in viewports) {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final mode = brightness == Brightness.dark ? 'dark' : 'light';
        testWidgets('${vp.name} in $mode theme renders palette and export preview with zero overflow', (tester) async {
          _setViewport(tester, vp.size);
          final index = _buildRichIndex();
          final entries = EduCheatSheetExporter.fromBoardDocsAndLedger(
            boards: [_sampleBoardDoc()],
            ledger: _sampleLedger(),
          );

          await tester.pumpWidget(
            _wrapStudio(
              EduCommandPalette(index: index, cheatSheetEntries: entries, onClose: () {}),
              brightness: brightness,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Also exercise query state with highlight spans at this viewport
          await tester.enterText(find.byKey(const Key('edu_command_palette_input')), '分部积分');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Open quick export preview sheet and verify zero overflow too
          await tester.tap(find.byKey(const Key('edu_command_palette_export_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
