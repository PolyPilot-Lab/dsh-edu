import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_fences.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/board/edu_lab_calculus_spec.dart';
import 'package:flutter_test/flutter_test.dart';

const _streamBoardJson = r'''{
  "id": "calc_ibp_1",
  "title": "分部积分与切线推导",
  "subject": "高等数学",
  "ledgerKey": "calc.ibp.01",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "主推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "审题与公式",
          "body": "计算 $\\int x e^x dx$，记住 \"反对幂指三\" 口诀与大括号 {u, dv}。",
          "formula": "\\int u\\,dv = uv - \\int v\\,du + \\frac{0}{1}",
          "why": "乘积积分优先拆成 u 和 dv。",
          "say": "我们先看原题和分部积分公式。",
          "cues": [
            {"kind": "circle", "target": "formula", "note": "核心公式 {ibp}"}
          ]
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "选定 u 与 dv",
          "body": "令 $u = x$, $dv = e^x dx$，矩阵测试末尾双反斜杠\\\\",
          "formula": "\\begin{pmatrix} 1 & 2 \\\\ 3 & 4 \\end{pmatrix},\\quad du = dx",
          "lab": {"type": "tangent", "coefficient": 1, "power": 2, "at": 1, "label": "切线嵌套标签"}
        }
      ]
    },
    {
      "id": "c2",
      "title": "收尾验证",
      "steps": [
        {
          "id": "s3",
          "kind": "result",
          "title": "得到最终结果",
          "body": "代入公式并化简。",
          "formula": "\\int x e^x dx = (x - 1)e^x + C",
          "ui": {
            "v": 2,
            "type": "stack",
            "title": "嵌套 UI 标题不应泄漏",
            "children": [{"type": "plot", "x": [-2, 2], "fn": [{"name": "xe^x", "expr": "x * exp(x)"}]}]
          }
        }
      ]
    }
  ]
}''';

EduBoardDoc _makeBaseBoard() {
  final doc = parseEduBoard(r'''
{
  "id": "base_board",
  "title": "定积分推导",
  "subject": "高数",
  "ledgerKey": "calc.int",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "主线推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "原题",
          "body": "计算定积分",
          "formula": "\\int_0^1 x^2 dx",
          "say": "第一步看原题。"
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "找原函数",
          "body": "幂函数积分法则",
          "formula": "F(x) = \\frac{1}{3}x^3",
          "why": "导数还原",
          "say": "第二步求原函数。",
          "cues": [
            {"kind": "underline", "target": "formula", "note": "系数三分之一"}
          ]
        }
      ]
    },
    {
      "id": "c2",
      "title": "结果与自检",
      "steps": [
        {
          "id": "s3",
          "kind": "result",
          "title": "代入上下限",
          "body": "牛顿-莱布尼茨公式",
          "formula": "F(1) - F(0) = \\frac{1}{3}"
        }
      ]
    }
  ]
}
''');
  expect(doc, isNotNull);
  return doc!;
}

void _assertBoardInvariants(EduBoardDoc doc) {
  final seenStepIds = <String>{};
  final seenColIds = <String>{};
  var expectedOrder = 0;

  for (final (colIdx, col) in doc.columns.indexed) {
    expect(seenColIds.add(col.id), isTrue, reason: 'Duplicate column ID: ${col.id}');
    expect(col.steps, isNotEmpty, reason: 'Empty column found: ${col.id}');
    for (final step in col.steps) {
      expect(seenStepIds.add(step.id), isTrue, reason: 'Duplicate step ID: ${step.id}');
      expect(step.columnIndex, colIdx, reason: 'Wrong columnIndex on ${step.id}');
      expect(step.order, expectedOrder, reason: 'Non-contiguous order on ${step.id}');
      expect(doc.steps[expectedOrder].id, step.id);
      expectedOrder++;
    }
  }
  expect(doc.steps.length, expectedOrder);
}

void main() {
  test('numbering leaves fenced Markdown examples intact and out of the archive', () {
    const card = '```dsh-board\n{"steps":[{"body":"example"}]}\n```';
    for (final outer in ['````', '~~~']) {
      final example = '${outer}markdown\n$card\n$card\n$outer';
      expect(numberEduBoardCards(example), example);
      expect(parseStreamingEduBoard(example), isNull);
      expect(extractLatestEduBoard([example]), isNull);
      expect(extractEduBoardsFromMessage(example), isEmpty);
      expect(completedEduBoardFences(example, fallbackId: 'row'), isEmpty);
      final mixed = '$card\n$example\n$card';
      expect(numberEduBoardCards(mixed), '$card\n$example\n${card.replaceFirst('dsh-board', 'dsh-board dsh-card=1')}');
      expect(completedEduBoardFences(mixed, fallbackId: 'row').map((doc) => doc.id), ['row', 'row_2']);
      expect(parseStreamingEduBoard(mixed, fallbackId: 'row')?.doc.id, 'row_2');
      expect(extractEduBoardsFromMessage(mixed, fallbackId: 'row').last.id, 'row_2');
      expect(extractLatestEduBoard([mixed], fallbackId: 'active')?.id, 'active');
      expect(parseStreamingEduBoard('${outer}markdown\n$card\n$card'), isNull);
    }
  });

  test('list examples, quoted examples and over-indented closers follow the rendered Markdown', () {
    const real = '```dsh-board\n{"steps":[{"body":"actual"}]}\n```';
    for (final outer in ['````', '~~~']) {
      for (final (marker, indent) in [('- ', '  '), ('1. ', '   '), ('> ', '> '), ('- - ', '    ')]) {
        final example = [
          '$marker${outer}markdown',
          '$indent```dsh-board',
          '$indent{"steps":[{"body":"example"}]}',
          '$indent```',
          '$indent$outer',
        ].join('\n');
        expect(parseStreamingEduBoard(example), isNull, reason: example);
        expect(extractLatestEduBoard([example]), isNull, reason: example);
        final text = '$example\n\n$real';
        expect(numberEduBoardCards(text), text);
        expect(completedEduBoardFences(text, fallbackId: 'row').single.id, 'row');
        expect(parseStreamingEduBoard(text)?.doc.steps.single.body, 'actual');
      }
      final deep = '${outer}markdown\n    $outer\n$real\n$outer';
      expect(parseStreamingEduBoard(deep), isNull);
      expect(extractLatestEduBoard([deep]), isNull);
      expect(completedEduBoardFences(deep, fallbackId: 'row'), isEmpty);
    }
  });

  test('real boards in containers keep their own ordinal and trailing text', () {
    const text = '- ```dsh-board\n  {"steps":[{"body":"first"}]}\n  ```\n\n'
        '> ~~~dsh-board\r\n> {"steps":[{"body":"second"}]}\r\n> ~~~\r\nAfter';
    final docs = completedEduBoardFences(text, fallbackId: 'row').toList();
    expect(docs.map((doc) => doc.id), ['row', 'row_2']);
    expect(docs.map((doc) => doc.steps.single.body), ['first', 'second']);
    expect(parseStreamingEduBoard(text)?.fence?.trailing, 'After');
    expect(numberEduBoardCards(text), contains('> ~~~dsh-board dsh-card=1'));
  });

  test('split can follow a done stream before the Markdown closer, while the archive waits', () {
    const stream = '```dsh-board-stream\n{"type":"step","body":"first"}\n{"type":"done"}';
    const next = '```dsh-board\n{"steps":[{"body":"second"}]}\n```';
    expect(completedEduBoardFences(stream, fallbackId: 'row'), isEmpty);
    expect(completedEduBoardFences(stream, fallbackId: 'row', acceptStreamDone: true).single.id, 'row');
    const mixed = '$stream\n```\n$next';
    expect(completedEduBoardFences(mixed, fallbackId: 'row').map((doc) => doc.id), ['row', 'row_2']);
    expect(extractEduBoardsFromMessage(mixed, fallbackId: 'row').single.id, 'row_2');
  });

  group('edu_board_stream — incremental streaming parser', () {
    test('character-by-character markdown fence stream emits step 1 mid-stream and finishes cleanly', () {
      const fullMarkdown = '好，我们一步一步看这道分部积分题：\n\n```dsh-board\n$_streamBoardJson\n```\n\n看懂的话可以试着自己算一遍！';
      final expectedFinal = parseEduBoard(_streamBoardJson)!;

      final step1EndMarker = fullMarkdown.indexOf('"id": "s2"');
      final step2TitleEnd = fullMarkdown.indexOf('"body": "令');
      final step2LabLabelPos = fullMarkdown.indexOf('"切线嵌套标签"') + '"切线嵌套标签"'.length;
      final closeFenceStart = fullMarkdown.lastIndexOf('```');

      var sawOneStep = false;
      var sawTwoSteps = false;
      var sawPendingStep2Title = false;
      var sawComplete = false;
      var maxCompletedSteps = 0;

      for (var i = 1; i <= fullMarkdown.length; i++) {
        final prefix = fullMarkdown.substring(0, i);
        final snap = parseStreamingEduBoard(prefix, fallbackId: 'fallback_msg');

        if (snap == null) {
          // Once step 1 has appeared, streaming should NEVER regress back to null (even mid closing fence!).
          expect(maxCompletedSteps, 0, reason: 'Regressed to null at char $i');
          continue;
        }

        _assertBoardInvariants(snap.doc);
        expect(snap.completedStepCount, snap.doc.steps.length);
        expect(snap.completedStepCount, greaterThanOrEqualTo(maxCompletedSteps), reason: 'Step count regressed at $i');
        maxCompletedSteps = snap.completedStepCount;

        if (i < closeFenceStart + 3) {
          expect(snap.isComplete, isFalse, reason: 'Marked complete before closing fence at char $i');
        }

        if (snap.completedStepCount == 1 && i <= step1EndMarker) {
          sawOneStep = true;
          expect(snap.isComplete, isFalse);
          expect(snap.doc.id, 'calc_ibp_1');
          expect(snap.doc.title, '分部积分与切线推导');
          expect(snap.doc.subject, '高等数学');
          expect(snap.doc.ledgerKey, 'calc.ibp.01');
          expect(snap.doc.revealStepByStep, isTrue);
          expect(snap.doc.steps[0].formula, r'\int u\,dv = uv - \int v\,du + \frac{0}{1}');
          expect(snap.doc.steps[0].body, r'计算 $\int x e^x dx$，记住 "反对幂指三" 口诀与大括号 {u, dv}。');
          expect(snap.doc.steps[0].cues, hasLength(1));
          expect(snap.doc.steps[0].cues.first.stepId, 's1');
        }

        if (i >= step2TitleEnd && i < step2LabLabelPos && snap.completedStepCount == 1) {
          expect(snap.pendingStepTitle, '选定 u 与 dv');
          sawPendingStep2Title = true;
        }

        if (snap.completedStepCount == 2 && !snap.isComplete) {
          sawTwoSteps = true;
          expect(snap.doc.steps[1].lab, isA<EduLabTangent>());
          expect(snap.doc.steps[1].body, endsWith(r'\'));
          expect(snap.doc.steps[1].formula, contains(r'\\'));
          // While column 2's first step is still streaming (even inside nested "ui"),
          // pendingStepTitle never leaks the nested UI title.
          expect(snap.pendingStepTitle, isNot('嵌套 UI 标题不应泄漏'));
        }

        if (snap.isComplete) {
          sawComplete = true;
          expect(snap.pendingStepTitle, isNull);
          expect(snap.completedStepCount, expectedFinal.steps.length);
          expect(snap.doc.id, expectedFinal.id);
          expect(snap.doc.title, expectedFinal.title);
          expect(snap.doc.columns.length, expectedFinal.columns.length);
          expect(snap.doc.steps.map((s) => s.id).toList(), expectedFinal.steps.map((s) => s.id).toList());
          expect(snap.doc.steps[2].uiJson, isNotNull);
        }
      }

      expect(sawOneStep, isTrue, reason: 'Step 1 should appear before step 2 starts');
      expect(sawPendingStep2Title, isTrue, reason: 'Pending step 2 title should appear while step 2 streams');
      expect(sawTwoSteps, isTrue, reason: 'Step 2 with nested lab & LaTeX should appear before step 3');
      expect(sawComplete, isTrue, reason: 'Stream should transition to isComplete: true after closing fence');
    });

    test('raw JSON (top-level steps & no fence) streams incrementally and completes on final brace', () {
      const rawJson = r'''{
  "title": "极坐标换元",
  "subject": "微积分",
  "reveal": "all",
  "steps": [
    {"id": "a1", "kind": "concept", "title": "坐标变换", "formula": "x = r\\cos\\theta", "body": "直角坐标转极坐标"},
    {"id": "a2", "kind": "result", "title": "雅可比行列式", "formula": "dx\\,dy = r\\,dr\\,d\\theta", "body": "别漏掉因子 r"}
  ]
}''';

      var sawPartial = false;
      var sawPendingTitle = false;

      for (var i = 1; i <= rawJson.length; i++) {
        final snap = parseStreamingEduBoard(rawJson.substring(0, i), fallbackId: 'raw_fb');
        if (snap == null) continue;
        _assertBoardInvariants(snap.doc);

        if (i < rawJson.length) {
          expect(snap.isComplete, isFalse);
          if (snap.completedStepCount == 1) {
            sawPartial = true;
            expect(snap.doc.revealStepByStep, isFalse);
            expect(snap.doc.id, 'raw_fb');
            if (snap.pendingStepTitle == '雅可比行列式') {
              sawPendingTitle = true;
            }
          }
        } else {
          expect(snap.isComplete, isTrue);
          expect(snap.completedStepCount, 2);
          expect(snap.pendingStepTitle, isNull);
          expect(snap.doc.steps[1].formula, r'dx\,dy = r\,dr\,d\theta');
        }
      }

      expect(sawPartial, isTrue);
      expect(sawPendingTitle, isTrue);
    });

    test('supports NDJSON line mode (raw with done sentinel and fenced dsh-board-stream)', () {
      const ndjsonLines = [
        r'{"type":"header","id":"nd_1","title":"泰勒展开","subject":"高数","ledgerKey":"calc.taylor","reveal":"step"}',
        r'{"type":"column","id":"col_a","title":"一阶与二阶"}',
        r'''{"type":"step","id":"t1","kind":"concept","title":"线性逼近","formula":"f(x) \\approx f(0) + f'(0)x","body":"切线近似"}''',
        r'{"type":"step","columnId":"col_b","columnTitle":"余项分析","id":"t1","kind":"note","title":"佩亚诺余项","body":"重名 ID 自动去重","formula":"o(x^n)"}',
      ];

      // Header alone -> null (0 steps complete)
      expect(parseStreamingEduBoard(ndjsonLines[0]), isNull);

      // Header + column + 1 step + truncated step 2 -> 1 complete step + pendingStepTitle
      final partialRaw = '${ndjsonLines[0]}\n${ndjsonLines[1]}\n${ndjsonLines[2]}\n{"type":"step","title":"正在写二阶项","body":"还没写完';
      final snap1 = parseStreamingEduBoard(partialRaw);
      expect(snap1, isNotNull);
      expect(snap1!.isComplete, isFalse);
      expect(snap1.completedStepCount, 1);
      expect(snap1.pendingStepTitle, '正在写二阶项');
      expect(snap1.doc.id, 'nd_1');
      expect(snap1.doc.title, '泰勒展开');
      expect(snap1.doc.ledgerKey, 'calc.taylor');
      expect(snap1.doc.columns.single.id, 'col_a');
      expect(snap1.doc.columns.single.title, '一阶与二阶');

      // Raw NDJSON with explicit done sentinel -> isComplete: true, 2 columns, duplicate ID disambiguated
      final doneRaw = '${ndjsonLines.join('\n')}\n{"type":"done"}';
      final snapDone = parseStreamingEduBoard(doneRaw);
      expect(snapDone, isNotNull);
      expect(snapDone!.isComplete, isTrue);
      expect(snapDone.completedStepCount, 2);
      expect(snapDone.pendingStepTitle, isNull);
      expect(snapDone.doc.columns, hasLength(2));
      _assertBoardInvariants(snapDone.doc);

      // Fenced ```dsh-board-stream: open -> false, closed -> true
      final openFenced = '开始流式板书：\n```dsh-board-stream\n${ndjsonLines.join('\n')}';
      final snapOpenFence = parseStreamingEduBoard(openFenced);
      expect(snapOpenFence, isNotNull);
      expect(snapOpenFence!.isComplete, isFalse);
      expect(snapOpenFence.completedStepCount, 2);

      final closedFenced = '$openFenced\n```\n讲完了。';
      final snapClosedFence = parseStreamingEduBoard(closedFenced);
      expect(snapClosedFence, isNotNull);
      expect(snapClosedFence!.isComplete, isTrue);
      expect(snapClosedFence.completedStepCount, 2);
    });

    test('ignores dsh-board-cue and dsh-board-patch fences and handles tilde/CRLF fences', () {
      const onlyCueAndPatch = '''
好的，我圈一下公式并开一个分支：

```dsh-board-cue
{"kind":"circle","stepId":"s1","note":"看这里"}
```

```dsh-board-patch
{"op":"append_step","steps":[{"title":"补充","body":"内容"}]}
```
''';
      expect(parseStreamingEduBoard(onlyCueAndPatch), isNull);

      const tildeCrlf = '前文\r\n~~~dsh-board\r\n{"title":"波浪围栏","steps":[{"id":"x1","title":"步1","body":"内容"}]}\r\n~~~\r\n';
      final snap = parseStreamingEduBoard(tildeCrlf);
      expect(snap, isNotNull);
      expect(snap!.isComplete, isTrue);
      expect(snap.doc.title, '波浪围栏');
    });

    test('never throws on malformed, truncated, or >64KB inputs', () {
      final weirdInputs = <String>[
        '',
        '   ',
        '普通聊天文本',
        '```dsh-board',
        '```dsh-board\n',
        '```dsh-board\n{',
        '```dsh-board\n{"title":"a\\',
        '```dsh-board\n{"title":"\\u12',
        '```dsh-board\n{{{[[["""',
        '{"title": , "steps": [123, null, {"bad": }]}',
        'null',
        '[]',
        '12345',
      ];
      for (final input in weirdInputs) {
        expect(() => parseStreamingEduBoard(input), returnsNormally);
        expect(parseStreamingEduBoard(input), isNull);
      }

      // Respects 64KB cap strictly.
      final oversized = '{"title":"大白板","steps":[{"id":"s1","title":"1","body":"${'a' * (64 * 1024)}"}]}';
      expect(oversized.length, greaterThan(64 * 1024));
      expect(parseStreamingEduBoard(oversized), isNull);
      expect(parseStreamingEduBoard('```dsh-board\n$oversized'), isNull);
    });
  });

  group('edu_board_patch — extraction, TTS stripping, and spatial branching', () {
    test('extractEduBoardPatches parses single object, arrays, wrappers, and multiple fences safely', () {
      const reply = '''
我来直接在白板旁帮你展开讲这个负号怎么来的！

```dsh-board-patch
{
  "op": "branch_from",
  "fromStepId": "s2",
  "branchTitle": "为什么系数是 1/3",
  "label": "追问推导",
  "steps": [
    {"id": "b1", "kind": "concept", "title": "求导检验", "formula": "(x^3)' = 3x^2", "body": "乘回 1/3 恰好抵消 3"}
  ]
}
```

另外再补一条自检题：

~~~dsh-board-patch
[
  {
    "op": "append_step",
    "columnId": "c2",
    "steps": [
      {"id": "s4", "kind": "check", "title": "举一反三", "body": "试试算 x^3 从 0 到 1 的积分"}
    ]
  },
  {
    "op": "update_step",
    "stepId": "s2",
    "why": "求导验证法最稳妥",
    "cues": [{"kind": "circle", "target": "formula", "note": "注意 1/3"}]
  }
]
~~~

```dsh-board-patch
{ broken json ignored safely
```
''';

      final ops = extractEduBoardPatches(reply);
      expect(ops, hasLength(3));
      expect(ops[0], isA<EduBoardBranchFromPatch>());
      expect(ops[1], isA<EduBoardAppendStepPatch>());
      expect(ops[2], isA<EduBoardUpdateStepPatch>());

      // Wrapper format {"patches": [...]}
      const wrapped = '''
```dsh-board-patch
{"patches":[{"op":"replace_step","stepId":"s1","step":{"title":"新原题","body":"计算 x^2 积分","formula":"\\\\int_0^1 x^2 dx"}}]}
```
''';
      final wrappedOps = extractEduBoardPatches(wrapped);
      expect(wrappedOps, hasLength(1));
      expect(wrappedOps.single, isA<EduBoardReplaceStepPatch>());
    });

    test('stripEduBoardPatchFences removes closed and streaming trailing patch fences while preserving prose & other fences', () {
      const closedReply = '''
好的，我在右边新开一栏帮你拆解！

```dsh-board-patch
{"op":"append_step","steps":[{"title":"补充","body":"细节"}]}
```

你可以拖动白板看看新列。
''';
      expect(
        stripEduBoardPatchFences(closedReply),
        '好的，我在右边新开一栏帮你拆解！\n\n你可以拖动白板看看新列。',
      );

      const streamingReply = '''
这一步很关键，我直接加到白板上：

```dsh-board-patch
{"op":"branch_from","fromStepId":"s2","branchTitle":"正在输出''';
      expect(stripEduBoardPatchFences(streamingReply), '这一步很关键，我直接加到白板上：');

      // Must NOT strip dsh-board or dsh-board-cue fences.
      const mixedReply = '''
口语说明

```dsh-board-cue
{"kind":"circle","stepId":"s1"}
```

```dsh-board-patch
{"op":"append_step","steps":[{"title":"补","body":"ok"}]}
```
''';
      final stripped = stripEduBoardPatchFences(mixedReply);
      expect(stripped, contains('dsh-board-cue'));
      expect(stripped, isNot(contains('dsh-board-patch')));
    });

    test('append_step appends to explicit column or last column and disambiguates duplicate IDs', () {
      final base = _makeBaseBoard();
      final result = applyEduBoardPatches(base, [
        const EduBoardAppendStepPatch(
          columnId: 'c1',
          steps: [
            // Collides with existing 's2' -> must be disambiguated!
            EduBoardStepDraft(id: 's2', kind: EduStepKind.note, title: '易错提醒', body: '常数 C 在定积分里会消掉'),
            EduBoardStepDraft(id: 's_extra', kind: EduStepKind.hint, title: '几何直觉', body: '曲边梯形面积'),
          ],
        ),
        const EduBoardAppendStepPatch(
          // Null columnId -> appends to last column (c2)
          steps: [
            EduBoardStepDraft(id: 's3', kind: EduStepKind.check, title: '小练习', body: '把上限改成 2 试试'),
          ],
        ),
      ]);

      _assertBoardInvariants(result.doc);
      // Base doc was not mutated.
      expect(base.steps, hasLength(3));
      expect(base.columns[0].steps, hasLength(2));

      expect(result.doc.columns, hasLength(2));
      expect(result.doc.columns[0].steps, hasLength(4));
      expect(result.doc.columns[1].steps, hasLength(2));
      expect(result.doc.steps, hasLength(6));
      expect(result.addedStepIds, hasLength(3));
      // Duplicate IDs were disambiguated cleanly (never collided with 's2' or 's3').
      expect(result.addedStepIds[0], isNot('s2'));
      expect(result.addedStepIds[1], 's_extra');
      expect(result.addedStepIds[2], isNot('s3'));
      expect(result.focusStepId, result.addedStepIds[2]);
    });

    test('branch_from creates side branch column, records EduBoardBranchLink, and preserves existing links', () {
      final base = _makeBaseBoard();
      const priorLink = EduBoardBranchLink(fromStepId: 's1', toColumnId: 'c2', label: '已有链接');

      final firstBranch = applyEduBoardPatches(
        base,
        const [
          EduBoardBranchFromPatch(
            fromStepId: 's2',
            branchTitle: '幂函数求导逆推',
            label: '追问：为何 1/3',
            steps: [
              EduBoardStepDraft(id: 's2', kind: EduStepKind.concept, title: '逆向求导', formula: r"(x^3)' = 3x^2"),
              EduBoardStepDraft(id: 'b_check', kind: EduStepKind.check, title: '配系数', body: '两边同除以 3'),
            ],
          ),
        ],
        existingLinks: const [priorLink],
      );

      _assertBoardInvariants(firstBranch.doc);
      expect(firstBranch.doc.columns, hasLength(3));
      expect(firstBranch.doc.columns[2].title, '幂函数求导逆推');
      expect(firstBranch.doc.columns[2].steps, hasLength(2));
      // Existing columns & steps kept their exact original orders (0, 1, 2).
      expect(firstBranch.doc.steps[0].id, 's1');
      expect(firstBranch.doc.steps[1].id, 's2');
      expect(firstBranch.doc.steps[2].id, 's3');
      // New branch steps got contiguous orders 3 and 4, and duplicate ID 's2' was disambiguated.
      expect(firstBranch.doc.steps[3].order, 3);
      expect(firstBranch.doc.steps[3].id, isNot('s2'));
      expect(firstBranch.doc.steps[4].order, 4);
      expect(firstBranch.doc.steps[4].id, 'b_check');
      expect(firstBranch.focusStepId, firstBranch.doc.steps[3].id);
      expect(firstBranch.addedStepIds, [firstBranch.doc.steps[3].id, 'b_check']);

      expect(firstBranch.branchLinks, hasLength(2));
      expect(firstBranch.branchLinks[0], priorLink);
      expect(
        firstBranch.branchLinks[1],
        EduBoardBranchLink(
          fromStepId: 's2',
          toColumnId: firstBranch.doc.columns[2].id,
          label: '追问：为何 1/3',
        ),
      );

      // Second follow-up branching from the SAME step (addressed via 1-based ordinal alias "2")
      // creates a second distinct branch column and defaults link label to branchTitle.
      final secondBranch = applyEduBoardPatches(
        firstBranch.doc,
        const [
          EduBoardBranchFromPatch(
            fromStepId: '2',
            branchTitle: '黎曼和几何视角',
            steps: [
              EduBoardStepDraft(
                kind: EduStepKind.concept,
                title: '中点矩形逼近',
                body: '用矩形面积和逼近曲线下面积',
                lab: EduLabIntegral(coefficient: 1, power: 2, lower: 0, upper: 1),
              ),
            ],
          ),
        ],
        existingLinks: firstBranch.branchLinks,
      );

      _assertBoardInvariants(secondBranch.doc);
      expect(secondBranch.doc.columns, hasLength(4));
      expect(secondBranch.branchLinks, hasLength(3));
      expect(secondBranch.branchLinks.last.fromStepId, 's2');
      expect(secondBranch.branchLinks.last.toColumnId, secondBranch.doc.columns[3].id);
      expect(secondBranch.branchLinks.last.toColumnId, isNot(firstBranch.doc.columns[2].id));
      expect(secondBranch.branchLinks.last.label, '黎曼和几何视角');
    });

    test('update_step updates body/formula/why/say/cues in place and safely ignores unknown stepId', () {
      final base = _makeBaseBoard();
      final res = applyEduBoardPatches(base, const [
        EduBoardUpdateStepPatch(
          stepId: 's2',
          body: '更清晰的幂函数原函数说明',
          formula: r'F(x) = \frac{x^3}{3} + C',
          why: '因为求导会把指数 3 落下来',
          say: '记住指数加一再除以新指数。',
          cues: [
            EduBoardCue(id: 'raw_1', kind: EduCueKind.arrow, target: EduCueTarget.formula, note: '指数+1'),
          ],
        ),
        EduBoardUpdateStepPatch(
          stepId: 'does_not_exist',
          body: '应被安全忽略',
        ),
      ]);

      _assertBoardInvariants(res.doc);
      expect(res.addedStepIds, isEmpty);
      expect(res.focusStepId, 's2');

      final updated = res.doc.steps[1];
      expect(updated.id, 's2');
      expect(updated.order, 1);
      expect(updated.columnIndex, 0);
      expect(updated.title, '找原函数'); // untouched
      expect(updated.kind, EduStepKind.derivation); // untouched
      expect(updated.body, '更清晰的幂函数原函数说明');
      expect(updated.formula, r'F(x) = \frac{x^3}{3} + C');
      expect(updated.why, '因为求导会把指数 3 落下来');
      expect(updated.say, '记住指数加一再除以新指数。');
      expect(updated.cues, hasLength(1));
      expect(updated.cues.single.stepId, 's2');
      expect(updated.cues.single.note, '指数+1');

      // Omitting cues preserves existing cues; explicit empty list clears cues.
      final keepCuesOps = extractEduBoardPatches(
        '```dsh-board-patch\n{"op":"update_step","stepId":"s2","why":"保留原有批注"}\n```',
      );
      final kept = applyEduBoardPatches(res.doc, keepCuesOps);
      expect(kept.doc.steps[1].cues, hasLength(1));
      expect(kept.doc.steps[1].why, '保留原有批注');

      final clearCuesOps = extractEduBoardPatches(
        '```dsh-board-patch\n{"op":"update_step","stepId":"s2","patch":{"cues":[]}}\n```',
      );
      final cleared = applyEduBoardPatches(kept.doc, clearCuesOps);
      expect(cleared.doc.steps[1].cues, isEmpty);

      // Empty patch list is an identity no-op.
      final noop = applyEduBoardPatches(base, const []);
      expect(noop.doc, same(base));
      expect(noop.addedStepIds, isEmpty);
      expect(noop.focusStepId, isNull);
    });

    test('replace_step preserves order & column, disambiguates colliding IDs, and relinks branches', () {
      final base = _makeBaseBoard();
      const existingLinks = [
        EduBoardBranchLink(fromStepId: 's2', toColumnId: 'c2', label: '原链接'),
      ];

      // Replace s2 in place keeping ID (null draft.id)
      final sameIdRes = applyEduBoardPatches(
        base,
        const [
          EduBoardReplaceStepPatch(
            stepId: 's2',
            step: EduBoardStepDraft(
              kind: EduStepKind.hint,
              title: '换用分部思路提示',
              body: '先猜一个导数是 x^2 的函数',
              formula: r'\frac{d}{dx}(\frac{x^3}{3}) = x^2',
            ),
          ),
        ],
        existingLinks: existingLinks,
      );

      _assertBoardInvariants(sameIdRes.doc);
      expect(sameIdRes.doc.steps, hasLength(3));
      expect(sameIdRes.doc.steps[1].id, 's2');
      expect(sameIdRes.doc.steps[1].order, 1);
      expect(sameIdRes.doc.steps[1].columnIndex, 0);
      expect(sameIdRes.doc.steps[1].kind, EduStepKind.hint);
      expect(sameIdRes.doc.steps[1].title, '换用分部思路提示');
      expect(sameIdRes.focusStepId, 's2');
      expect(sameIdRes.branchLinks.single.fromStepId, 's2');

      // Replace s2 with a new ID that collides with 's1' -> disambiguated + link updated!
      final renamedRes = applyEduBoardPatches(
        base,
        const [
          EduBoardReplaceStepPatch(
            stepId: 's2',
            step: EduBoardStepDraft(
              id: 's1', // collides with step 0
              title: '全新第二步',
              body: '全新推导内容',
            ),
          ),
        ],
        existingLinks: existingLinks,
      );

      _assertBoardInvariants(renamedRes.doc);
      expect(renamedRes.doc.steps[0].id, 's1');
      final newStepId = renamedRes.doc.steps[1].id;
      expect(newStepId, isNot('s1'));
      expect(renamedRes.doc.steps[1].order, 1);
      expect(renamedRes.focusStepId, newStepId);
      expect(renamedRes.branchLinks.single.fromStepId, newStepId);
    });

    test('chained patches in one batch resolve newly added steps and maintain all invariants', () {
      final base = _makeBaseBoard();
      final result = applyEduBoardPatches(base, const [
        EduBoardAppendStepPatch(
          columnId: 'c1',
          steps: [
            EduBoardStepDraft(id: 's_chain', title: '中间引理', body: '初版正文'),
          ],
        ),
        EduBoardUpdateStepPatch(
          stepId: 's_chain',
          body: '修订后的引理正文',
          formula: 'a^2 + b^2 = c^2',
        ),
        EduBoardBranchFromPatch(
          fromStepId: 's_chain',
          branchTitle: '引理证明分支',
          steps: [
            EduBoardStepDraft(id: 'p1', title: '证明第一步', body: '构造直角三角形'),
          ],
        ),
      ]);

      _assertBoardInvariants(result.doc);
      final chainStep = result.doc.steps.firstWhere((s) => s.id == 's_chain');
      expect(chainStep.body, '修订后的引理正文');
      expect(chainStep.formula, 'a^2 + b^2 = c^2');
      expect(result.branchLinks.single.fromStepId, 's_chain');
      expect(result.addedStepIds, ['s_chain', 'p1']);
      expect(result.focusStepId, 'p1');
    });

    test('QA-B Bug 4: applyEduBoardPatches preserves all step metadata across update_step and normalization, and parses draft metadata', () {
      final richBase = parseEduBoard(r'''
{
  "id": "meta_board",
  "title": "含全部元数据的白板",
  "subject": "高等数学",
  "columns": [
    {
      "id": "c1",
      "title": "主推导",
      "steps": [
        {
          "id": "s1",
          "kind": "concept",
          "title": "原页与先猜后看",
          "body": "先猜一猜导数结果。",
          "formula": "(x^2)' = 2x",
          "say": "先看原页再猜一猜系数。",
          "scratchpad": true,
          "predict": {
            "question": "系数是多少？",
            "options": ["1", "2"],
            "correctIndex": 1,
            "revealExplanation": "指数落下来做系数"
          },
          "sourceRef": {
            "file": "高数上册.pdf",
            "page": "P.42",
            "quote": "幂函数求导法则",
            "maskedAnswer": "2x"
          },
          "closedBook": {
            "variantKey": "meta_board_v1",
            "stem": "求 x^3 在 x=1 处的导数",
            "kind": "calculation",
            "expectedAnswer": "3",
            "hint": "指数 3 降到前面"
          },
          "cues": [
            {"kind": "circle", "target": "formula", "atPhrase": "猜一猜系数", "note": "看系数"}
          ]
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "待局部更新步骤",
          "body": "旧正文",
          "formula": "f'(x)=2x",
          "allowScratchpad": true,
          "sourceRef": {"file": "讲义.pptx", "page": "P.8"},
          "predict": {
            "question": "斜率正负？",
            "options": ["正", "负"],
            "correctIndex": 0
          },
          "closedBook": {
            "variantKey": "meta_board_v2",
            "stem": "求 2x^2 的导数",
            "expectedAnswer": "4x"
          },
          "cues": [
            {"kind": "underline", "target": "formula", "atPhrase": "求导", "note": "斜率"}
          ]
        }
      ]
    }
  ]
}
''')!;

      final origS1 = richBase.steps[0];
      final origS2 = richBase.steps[1];
      expect(origS1.predict, isNotNull);
      expect(origS1.sourceRef, isNotNull);
      expect(origS1.closedBook, isNotNull);
      expect(origS1.allowScratchpad, isTrue);
      expect(origS1.cuePhrases, isNotEmpty);

      // Apply update_step on s2 AND append_step with full metadata parsed from JSON.
      final ops = extractEduBoardPatches(r'''
```dsh-board-patch
[
  {
    "op": "update_step",
    "stepId": "s2",
    "body": "修订后的正文"
  },
  {
    "op": "append_step",
    "columnId": "c1",
    "steps": [
      {
        "id": "s3_patch",
        "kind": "check",
        "title": "补丁新增带完整元数据步骤",
        "body": "独立闭卷练一题",
        "formula": "(x^4)' = 4x^3",
        "allowScratchpad": true,
        "sourceRef": {"file": "习题集.pdf", "page": "P.19", "quote": "变式题"},
        "predict": {"question": "次数降为几？", "options": ["3", "4"], "correctIndex": 0},
        "closedBook": {
          "variantKey": "meta_board_v3",
          "stem": "求 x^4 在 x=1 处的导数",
          "expectedAnswer": "4"
        },
        "cues": [
          {"kind": "circle", "target": "formula", "atPhrase": "独立闭卷", "note": "四次变三次"}
        ]
      }
    ]
  }
]
```
''');
      expect(ops, hasLength(2));

      final patched = applyEduBoardPatches(richBase, ops);
      _assertBoardInvariants(patched.doc);

      // Untouched step s1 preserved EVERY metadata field through final normalization loop!
      final afterS1 = patched.doc.steps[0];
      expect(afterS1.cuePhrases, origS1.cuePhrases);
      expect(afterS1.predict?.question, origS1.predict?.question);
      expect(afterS1.sourceRef, origS1.sourceRef);
      expect(afterS1.closedBook, origS1.closedBook);
      expect(afterS1.allowScratchpad, isTrue);

      // Updated step s2 got new body while preserving EVERY existing metadata field!
      final afterS2 = patched.doc.steps[1];
      expect(afterS2.body, '修订后的正文');
      expect(afterS2.cuePhrases, origS2.cuePhrases);
      expect(afterS2.predict?.question, origS2.predict?.question);
      expect(afterS2.sourceRef, origS2.sourceRef);
      expect(afterS2.closedBook, origS2.closedBook);
      expect(afterS2.allowScratchpad, isTrue);

      // Appended draft step s3_patch parsed and bound ALL metadata fields cleanly!
      final afterS3 = patched.doc.steps[2];
      expect(afterS3.id, 's3_patch');
      expect(afterS3.allowScratchpad, isTrue);
      expect(afterS3.sourceRef?.file, '习题集.pdf');
      expect(afterS3.sourceRef?.page, 'P.19');
      expect(afterS3.predict?.question, '次数降为几？');
      expect(afterS3.closedBook?.variantKey, 'meta_board_v3');
      expect(afterS3.closedBook?.expectedAnswer, '4');
      expect(afterS3.cues, hasLength(1));
      expect(afterS3.cuePhrases[afterS3.cues.single.id], '独立闭卷');
    });

    test('EduBoardDoc.effectiveLedgerKey resolves explicit, subject/title, and fallback keys canonically', () {
      const explicit = EduBoardDoc(
        id: 'b1',
        title: '导数切线',
        subject: '高数',
        ledgerKey: '  高数/T1  ',
        columns: [],
        steps: [],
      );
      expect(explicit.effectiveLedgerKey, '高数/T1');

      const withSubject = EduBoardDoc(
        id: 'b2',
        title: ' 贝叶斯公式 ',
        subject: ' 概率论 ',
        columns: [],
        steps: [],
      );
      expect(withSubject.effectiveLedgerKey, '概率论/贝叶斯公式');

      const withoutSubject = EduBoardDoc(
        id: 'b3',
        title: '零点定理',
        columns: [],
        steps: [],
      );
      expect(withoutSubject.effectiveLedgerKey, '未分科/零点定理');

      const blankTitle = EduBoardDoc(
        id: 'board_id_fallback',
        title: '   ',
        columns: [],
        steps: [],
      );
      expect(blankTitle.effectiveLedgerKey, '未分科/board_id_fallback');
    });

    test('QA-C P1-6: separate EduBoardArchive instances pointing at the same folder serialize writes without index races', () async {
      final tempRoot = Directory.systemTemp.createTempSync('edu_archive_cross_instance_');
      addTearDown(() {
        if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
      });

      final dirA = Directory('${tempRoot.path}${Platform.pathSeparator}shared_boards');
      // Include redundant `.` and trailing separator to verify path normalization hits the same static queue.
      final dirB = Directory('${tempRoot.path}${Platform.pathSeparator}.${Platform.pathSeparator}shared_boards${Platform.pathSeparator}');

      final archiveA = EduBoardArchive(rootDir: () async => dirA);
      final archiveB = EduBoardArchive(rootDir: () async => dirB);

      // Fire 20 interleaved saves across two distinct archive instances concurrently.
      final futures = <Future<EduBoardSnapshot>>[];
      for (var i = 0; i < 10; i++) {
        futures.add(
          archiveA.saveSnapshot(
            EduBoardSnapshot(
              id: 'a_$i',
              title: 'Board A $i',
              subject: '高数',
              rawBoardJson: '{"title":"Board A $i","steps":[{"title":"s","body":"b"}]}',
              stepCount: 1,
              updatedAt: '2026-06-01T10:00:${i.toString().padLeft(2, '0')}.000Z',
            ),
          ),
        );
        futures.add(
          archiveB.saveSnapshot(
            EduBoardSnapshot(
              id: 'b_$i',
              title: 'Board B $i',
              subject: '线代',
              rawBoardJson: '{"title":"Board B $i","steps":[{"title":"s","body":"b"}]}',
              stepCount: 1,
              updatedAt: '2026-06-01T10:01:${i.toString().padLeft(2, '0')}.000Z',
            ),
          ),
        );
      }
      await Future.wait(futures);

      final listed = await archiveA.listSnapshots();
      expect(listed, hasLength(20));
      expect(listed.map((s) => s.id).toSet(), hasLength(20));

      final tmps = dirA.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.tmp'));
      expect(tmps, isEmpty);
    });

    test('QA-C P2-2: exporter _fmtNum handles non-finite and extreme finite doubles without throwing', () {
      final step1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.concept,
        title: '极大区间与无穷',
        body: '检验安全格式化',
        lab: EduLabExprCalculus(
          EduLabExprCalculusSpec(
            mode: EduCalculusMode.tangent,
            expr: 'x^2',
            at: 1e20,
            xMin: -1e308,
            xMax: 1e308,
          ),
        ),
      );
      const step2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.concept,
        title: '非有限数防护',
        body: '检验非有限数',
        lab: EduLabTangent(coefficient: double.nan, power: 2, at: double.infinity),
      );
      final extremeDoc = EduBoardDoc(
        id: 'extreme_nums',
        title: '极端数值导出测试',
        columns: [
          EduBoardColumn(
            id: 'c1',
            title: '一',
            steps: [step1, step2],
          ),
        ],
        steps: [step1, step2],
      );

      expect(() => exportBoardToMarkdown(extremeDoc), returnsNormally);
      expect(() => exportBoardToHtml(extremeDoc), returnsNormally);
      final md = exportBoardToMarkdown(extremeDoc);
      expect(md, contains('极端数值导出测试'));
      expect(md, isNot(contains('NaN')));
      expect(md, isNot(contains('Infinity')));
    });
  });

  group('fast fence scanner & incremental streaming cache parity', () {
    test('a complete JSON board retains branch links before the closing fence arrives', () {
      const payload = '{"columns":[{"id":"root","steps":[{"id":"s1","body":"first"}]},'
          '{"id":"branch","steps":[{"body":"other"}]}],"branchLinks":[{"from":"s1","to":"branch"}]}';
      for (final tag in ['dsh-board', 'dsh-board-stream']) {
        final open = parseStreamingEduBoard('```$tag\n$payload\n')!;
        expect(open.isComplete, isFalse);
        expect(open.doc.steps, hasLength(2));
        expect(open.doc.branchLinks.single.fromStepId, 's1');
        expect(open.doc.branchLinks.single.toColumnId, 'branch');
      }
    });

    test('a list item starting with an open board fence keeps its streaming preview', () {
      for (final marker in ['- ', '* ', '+ ', '1. ', '12) ']) {
        final indent = ' ' * marker.length;
        const payload = r'{"steps":[{"body":"求 $x$ 的值"},';
        final source = '$marker```dsh-board\n$indent$payload';
        final fences = extractEduBoardFences(source);
        expect(fences, hasLength(1), reason: marker);
        expect(fences.single.payload, payload);
        expect(fences.single.isClosed, isFalse);
        expect(parseStreamingEduBoard(source)?.doc.steps.single.body, r'求 $x$ 的值');
      }
    });

    test('extractEduBoardFences fast path matches Plusparse AST output identically across Markdown edge cases', () {
      const cases = <String>[
        '普通开场\n```dsh-board\n{"title":"T","steps":[{"body":"a"}]}\n```\n后续文字',
        '```dsh-board\n{"title":"流式中","steps":[{"body":"a"}',
        '```dsh-board\n{"title":"流式尾换行","steps":[{"body":"a"}]}\n',
        '```dsh-board',
        '```dsh-board\n```',
        '```dsh-board\n\n```',
        '```dsh-board   \n{"steps":[{"body":"space-info"}]}\n```   \n尾注',
        '~~~dsh-board-stream\n{"title":"流"}\n{"body":"步1"}\n~~~\n',
        '````markdown\n```dsh-board\n{"steps":[{"body":"nested"}]}\n```\n````\n```dsh-board\n{"steps":[{"body":"real"}]}\n```',
        '~~~markdown\n```dsh-board\n{"steps":[{"body":"nested"}]}\n```\n~~~\n```dsh-board\n{"steps":[{"body":"real"}]}\n```',
        '```python\nprint("```dsh-board")\n```\n```dsh-board\n{"steps":[{"body":"after-code"}]}\n```',
        '- 列表项\n\n```dsh-board\n{"steps":[{"body":"after-list"}]}\n```',
        '- 列表内\n  ```dsh-board\n  {"steps":[{"body":"in-list"}]}\n  ```',
        '> ```dsh-board\n> {"steps":[{"body":"in-quote"}]}\n> ```',
        '<details><summary>折叠</summary>\n\n```dsh-board\n{"steps":[{"body":"in-details"}]}\n```\n\n</details>',
        '前文\r\n```dsh-board\r\n{"steps":[{"body":"crlf"}]}\r\n```\r\n后文',
        '第一块\n```dsh-board\n{"steps":[{"body":"1"}]}\n```\n第二块\n```dsh-board\n{"steps":[{"body":"2"}]}\n```\n```dsh-board-cue\n{"kind":"focus","stepId":"s1"}\n```',
        '```dsh-board\n{"steps":[{"body":"a"}]}\n\n```',
      ];

      for (final sample in cases) {
        clearEduBoardFenceCache();
        final fastOrFallback = extractEduBoardFences(sample);
        final reference = extractEduBoardFencesViaPlusparse(sample);
        expect(fastOrFallback, reference, reason: 'Mismatch for sample:\n$sample');
        // Second call hits bounded LRU cache and returns identical unmodifiable list.
        final cached = extractEduBoardFences(sample);
        expect(identical(cached, fastOrFallback), isTrue);
      }
    });

    test('parseStreamingEduBoard caches exact calls, isolates fallbackIds, and streams incrementally with parity', () {
      clearEduBoardStreamCaches();
      const fullFence = '好，我们直接看推导：\n```dsh-board\n$_streamBoardJson\n```';

      // Stream character-by-character chunks (every 17 chars) across the full multi-column board.
      var lastCount = 0;
      for (var end = 20; end < fullFence.length; end += 17) {
        final partial = fullFence.substring(0, end);
        final snap = parseStreamingEduBoard(partial, fallbackId: 'row_a');
        if (snap != null) {
          expect(snap.completedStepCount, greaterThanOrEqualTo(lastCount));
          lastCount = snap.completedStepCount;
          _assertBoardInvariants(snap.doc);
          // Same call hits snapshot cache.
          final repeat = parseStreamingEduBoard(partial, fallbackId: 'row_a');
          expect(identical(repeat, snap), isTrue);
        }
      }

      // Different fallbackId must NOT collide in cache.
      final closedA = parseStreamingEduBoard(fullFence, fallbackId: 'row_a');
      final closedB = parseStreamingEduBoard(fullFence, fallbackId: 'row_b');
      expect(closedA, isNotNull);
      expect(closedB, isNotNull);
      expect(closedA!.isComplete, isTrue);
      expect(closedA.completedStepCount, 3);
      expect(closedB!.completedStepCount, 3);
      expect(identical(closedA, closedB), isFalse);

      // Multi-object NDJSON without stream hint still parses every object (not truncated at object 1).
      const untaggedNdjson = '{"title":"多行","steps":[{"id":"s1","body":"一"}]}\n{"id":"s2","body":"二"}';
      final ndSnap = parseStreamingEduBoard(untaggedNdjson);
      expect(ndSnap, isNotNull);
      expect(ndSnap!.completedStepCount, 2);
    });
  });
}
