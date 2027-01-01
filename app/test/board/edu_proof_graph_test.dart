import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart' show EduBoardBranchLink;
import 'package:dsh_app/board/edu_proof_graph.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_proof_graph_view.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a rich multi-column proof document for testing DAG extraction,
/// Sugiyama layering, critical path, upstream/downstream spotlighting, and UI.
///
/// Structure:
///   Col 1 (主证明):
///     s1 (已知/假设) -> s2 (定义/引理) -> s3 (关键推导) -> s4 (结论/定理)
///   Col 2 (独立引理栏):
///     s5 (引理: 柯西不等式) --[explicit cue link]--> s3
///   Col 3 (支路/反例栏, branchLink from s2):
///     s6 (反例: 退化情形) -> s7 (核验/边界: 易错检查)
EduBoardDoc _buildTheoremDoc() {
  const s1 = EduBoardStep(
    id: 's1_given',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: '已知条件与假设',
    body: r'已知函数 $f(x)$ 在 $[a, b]$ 上连续，在 $(a, b)$ 内可导，且 $f(a)=f(b)$。',
    formula: r'f \in C[a,b],\quad f(a) = f(b)',
  );
  const s2 = EduBoardStep(
    id: 's2_def',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.concept,
    title: '定义辅助函数与极值引理',
    body: '由闭区间连续函数最值定理，存在极大值点或极小值点。',
    formula: r'M = \max_{x \in [a,b]} f(x),\quad m = \min_{x \in [a,b]} f(x)',
  );
  const s3 = EduBoardStep(
    id: 's3_deriv',
    columnIndex: 0,
    order: 2,
    kind: EduStepKind.derivation,
    title: '关键推导：费马引理推出导数为零',
    body: r'因此对内部极值点 $\xi \in (a,b)$，左右导数异号而相等，故导数为零。',
    formula: r"f'_+(\xi) \le 0 \le f'_-(\xi) \Rightarrow f'(\xi) = 0",
  );
  const s4 = EduBoardStep(
    id: 's4_concl',
    columnIndex: 0,
    order: 3,
    kind: EduStepKind.result,
    title: '结论：罗尔中值定理得证',
    body: r"综上存在 $\xi \in (a,b)$ 使得 $f'(\xi) = 0$，证毕。",
    formula: r"\exists \xi \in (a,b),\quad f'(\xi) = 0",
  );
  const s5 = EduBoardStep(
    id: 's5_lemma',
    columnIndex: 1,
    order: 4,
    kind: EduStepKind.concept,
    title: '引理：内部极值点导数性质',
    body: '若函数在开区间内点取得局部极值且可导，则该点导数必为零。',
    formula: r"f(\xi) \ge f(x) \Rightarrow f'(\xi) = 0",
    cues: [
      EduBoardCue(
        id: 'cue_lemma_to_deriv',
        kind: EduCueKind.link,
        stepId: 's5_lemma',
        toStepId: 's3_deriv',
        note: '引用费马引理',
      ),
    ],
  );
  const s6 = EduBoardStep(
    id: 's6_branch',
    columnIndex: 2,
    order: 5,
    kind: EduStepKind.derivation,
    title: '反例：端点不可导的支路讨论',
    body: r'若去掉可导条件，如 $f(x)=|x|$ 在 $[-1,1]$ 上无零导点。',
    formula: r'f(x) = |x|,\quad x \in [-1,1]',
  );
  const s7 = EduBoardStep(
    id: 's7_check',
    columnIndex: 2,
    order: 6,
    kind: EduStepKind.check,
    title: '核验：边界与常函数退化情形',
    body: r'易错点：常函数 $f(x)=c$ 时任意内点均满足结论，边界端点不计入开区间。',
  );

  return const EduBoardDoc(
    id: 'doc_rolle_theorem',
    title: '罗尔中值定理 · 证明结构',
    subject: '高等数学',
    columns: [
      EduBoardColumn(id: 'col_main', title: '1. 主证明链', steps: [s1, s2, s3, s4]),
      EduBoardColumn(id: 'col_lemma', title: '2. 预备引理', steps: [s5]),
      EduBoardColumn(id: 'col_branch', title: '3. 反例与边界核验', steps: [s6, s7]),
    ],
    steps: [s1, s2, s3, s4, s5, s6, s7],
    branchLinks: [EduBoardBranchLink(fromStepId: 's2_def', toColumnId: 'col_branch', label: '条件缺失反例')],
  );
}

EduBoardDoc _linkedColumns(String target, {String? source, String left = 'a', String right = 'b'}) =>
    parseEduBoardMap({
      'id': 'links',
      'columns': [
        {
          'id': 'left',
          'steps': [
            {
              'id': left,
              'body': 'First',
              'cues': [
                {'kind': 'link', 'stepId': ?source, 'toStepId': target},
              ],
            },
          ],
        },
        {
          'id': 'right',
          'steps': [
            {'id': right, 'body': 'Second'},
          ],
        },
      ],
    })!;

Widget _wrapHarness(Widget child, {required Size size, bool dark = false}) {
  final base = dark ? buildDarkTheme() : buildLightTheme();
  return MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: applyEduStudioTheme(base),
    home: MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: true),
      child: Scaffold(
        body: SizedBox(width: size.width, height: size.height, child: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduProofGraphBuilder (Pure DAG & Sugiyama Engine)', () {
    test('extracts multi-column doc with explicit cue links, branch links, and roles', () {
      final doc = _buildTheoremDoc();
      final graph = EduProofGraphBuilder.fromBoardDoc(doc);

      expect(graph.isEmpty, isFalse);
      expect(graph.nodes, hasLength(7));
      expect(graph.brokenCycleEdges, isEmpty);

      // Verify automatic role classification across all 6 EduProofRole values.
      expect(graph.nodeById('s1_given')!.role, EduProofRole.premise);
      expect(graph.nodeById('s2_def')!.role, EduProofRole.definition);
      expect(graph.nodeById('s3_deriv')!.role, EduProofRole.derivation);
      expect(graph.nodeById('s4_concl')!.role, EduProofRole.conclusion);
      expect(graph.nodeById('s5_lemma')!.role, EduProofRole.definition);
      expect(graph.nodeById('s6_branch')!.role, EduProofRole.branch);
      expect(graph.nodeById('s7_check')!.role, EduProofRole.check);

      // Verify all expected edges:
      // col_main sequential: s1->s2, s2->s3, s3->s4
      // explicit cue link: s5->s3 (with label)
      // branch link: s2->s6 (with label)
      // col_branch sequential: s6->s7
      expect(graph.edges, hasLength(6));
      final explicitEdge = graph.edges.firstWhere((e) => e.fromId == 's5_lemma' && e.toId == 's3_deriv');
      expect(explicitEdge.kind, EduProofEdgeKind.explicit);
      expect(explicitEdge.label, '引用费马引理');

      final branchEdge = graph.edges.firstWhere((e) => e.fromId == 's2_def' && e.toId == 's6_branch');
      expect(branchEdge.kind, EduProofEdgeKind.branch);
      expect(branchEdge.label, '条件缺失反例');
    });

    test('a missing cue target never becomes a step number or a suffix match', () {
      for (final doc in [
        _linkedColumns('s2'),
        _linkedColumns('end', left: 'left_end', right: 'right_end'),
        _linkedColumns('end', right: 'right_end'),
      ]) {
        final graph = EduProofGraphBuilder.fromBoardDoc(doc);
        expect(graph.edges, isEmpty);
        expect(graph.brokenCycleEdges, isEmpty);
      }
    });

    test('an unresolved explicit cue source never falls back to the containing step', () {
      final doc = _linkedColumns('b', source: 'missing');
      expect(doc.steps.first.cues.single.resolveStep(doc), isNull);
      expect(EduProofGraphBuilder.fromBoardDoc(doc).edges, isEmpty);
    });

    test('real cross-column links use canvas source resolution and exact destination IDs', () {
      for (final doc in [
        _linkedColumns('b'),
        _linkedColumns('b', source: 'step_1'),
        _linkedColumns('b', source: 'start', left: 'left_start'),
        _linkedColumns('end', left: 'left_end', right: 'end'),
      ]) {
        final edge = EduProofGraphBuilder.fromBoardDoc(doc).edges.single;
        expect(edge.fromId, doc.steps.first.id);
        expect(edge.toId, doc.steps.last.id);
        expect(edge.kind, EduProofEdgeKind.explicit);
      }
    });

    test('caller links and branch anchors require actual step IDs', () {
      final doc = _linkedColumns('missing', left: 'left_end');
      final graph = EduProofGraphBuilder.fromBoardDoc(
        doc,
        extraLinks: const [
          EduProofLink(fromStepId: 'end', toStepId: 'b'),
          EduProofLink(fromStepId: 'left_end', toStepId: 's2'),
        ],
        extraBranchLinks: const [EduBoardBranchLink(fromStepId: 's1', toColumnId: 'right')],
      );
      expect(graph.edges, isEmpty);
      expect(graph.brokenCycleEdges, isEmpty);
    });

    test('formula previews preserve grouped powers, indices and unknown TeX', () {
      expect(EduProofGraphBuilder.compactMathPreview(r'x^{n+1}'), 'x^(n+1)');
      expect(EduProofGraphBuilder.compactMathPreview(r'a_{i+j}'), 'a_(i+j)');
      expect(EduProofGraphBuilder.compactMathPreview(r'A \subseteq B'), 'A ⊆ B');
      expect(EduProofGraphBuilder.compactMathPreview(r'\frac{a}{b}^{n+1}'), '((a)/(b))^(n+1)');
      expect(EduProofGraphBuilder.compactMathPreview(r'\begin{pmatrix}a&b\\c&d\end{pmatrix}'), '[a, b; c, d]');
      for (final source in [
        r'\custom{x^{n+1}}',
        r'\intensity{x}',
        r'\frac{1}{\sqrt{x}}',
        r'\vec{a+b}',
        r'\begin{cases}a&b\\c&d\end{cases}',
        r'x^{n+1',
      ]) {
        expect(EduProofGraphBuilder.compactMathPreview(source), source);
      }
    });

    test('inline formulas keep captures and mathematical punctuation inside Markdown prose', () {
      final doc = parseEduBoardMap({
        'steps': [
          {'body': r'**Given** $a_i > 0$ and $x^{n+1}$, use $a_i * x$.'},
        ],
      })!;
      final node = EduProofGraphBuilder.fromBoardDoc(doc).nodes.single;
      expect(node.snippet, 'Given a_i > 0 and x^(n+1), use a_i * x.');
    });

    test('guarantees Sugiyama layer monotonicity (layer(from) < layer(to)) and zero overlapping rects', () {
      final doc = _buildTheoremDoc();
      final graph = EduProofGraphBuilder.fromBoardDoc(doc);

      // Strict layer monotonicity for every directed edge.
      for (final edge in graph.edges) {
        final from = graph.nodeById(edge.fromId)!;
        final to = graph.nodeById(edge.toId)!;
        expect(
          from.layer,
          lessThan(to.layer),
          reason: 'Edge ${edge.fromId} -> ${edge.toId} must point strictly downward across layers.',
        );
        expect(from.rect.bottom, lessThan(to.rect.top));
      }

      // Pairwise non-overlapping Rect check across all placed nodes.
      for (var i = 0; i < graph.nodes.length; i++) {
        for (var j = i + 1; j < graph.nodes.length; j++) {
          final a = graph.nodes[i];
          final b = graph.nodes[j];
          expect(
            a.rect.overlaps(b.rect),
            isFalse,
            reason: 'Nodes ${a.id} (${a.rect}) and ${b.id} (${b.rect}) must not overlap.',
          );
        }
      }

      expect(graph.canvasSize.width, greaterThan(0));
      expect(graph.canvasSize.height, greaterThan(0));
      expect(graph.bounds.isEmpty, isFalse);
    });

    test('computes exact transitive upstreamOf and downstreamOf closures', () {
      final doc = _buildTheoremDoc();
      final graph = EduProofGraphBuilder.fromBoardDoc(doc);

      // s3_deriv depends on s2_def, s1_given (transitive), and s5_lemma.
      expect(graph.upstreamOf('s3_deriv'), {'s1_given', 's2_def', 's5_lemma'});
      expect(graph.downstreamOf('s3_deriv'), {'s4_concl'});

      // s2_def has upstream {s1_given} and downstream {s3_deriv, s4_concl, s6_branch, s7_check}.
      expect(graph.upstreamOf('s2_def'), {'s1_given'});
      expect(graph.downstreamOf('s2_def'), {'s3_deriv', 's4_concl', 's6_branch', 's7_check'});

      // Root premise s1_given has 0 upstream and 5 downstream (everything except s5_lemma).
      expect(graph.upstreamOf('s1_given'), isEmpty);
      expect(graph.downstreamOf('s1_given'), {'s2_def', 's3_deriv', 's4_concl', 's6_branch', 's7_check'});

      // Terminal conclusion s4_concl has 4 upstream and 0 downstream.
      expect(graph.upstreamOf('s4_concl'), {'s1_given', 's2_def', 's3_deriv', 's5_lemma'});
      expect(graph.downstreamOf('s4_concl'), isEmpty);

      // Unknown step ID returns empty safely.
      expect(graph.upstreamOf('nonexistent'), isEmpty);
      expect(graph.downstreamOf('nonexistent'), isEmpty);
    });

    test('extracts critical proof path preferring premise-to-conclusion longest backbone', () {
      final doc = _buildTheoremDoc();
      final graph = EduProofGraphBuilder.fromBoardDoc(doc);

      // Both s1->s2->s3->s4 (len 4, ends at conclusion) and s1->s2->s6->s7 (len 4, ends at check/branch)
      // have length 4; critical path deterministically chooses the premise -> conclusion theorem backbone.
      expect(graph.criticalPathNodeIds, ['s1_given', 's2_def', 's3_deriv', 's4_concl']);
      expect(graph.criticalPathEdgeIds, {'e_s1_given__s2_def', 'e_s2_def__s3_deriv', 'e_s3_deriv__s4_concl'});
      expect(graph.nodeById('s1_given')!.isOnCriticalPath, isTrue);
      expect(graph.nodeById('s4_concl')!.isOnCriticalPath, isTrue);
      expect(graph.nodeById('s6_branch')!.isOnCriticalPath, isFalse);
      expect(graph.nodeById('s5_lemma')!.isOnCriticalPath, isFalse);
    });

    test('breaks self-loops, 2-cycles, and multi-hop cycles deterministically into a strict DAG', () {
      const a = EduBoardStep(
        id: 'a',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.problem,
        title: '已知 A',
        body: '起点条件 A',
        cues: [
          // Self-loop a -> a
          EduBoardCue(id: 'self_a', kind: EduCueKind.link, stepId: 'a', toStepId: 'a'),
        ],
      );
      const b = EduBoardStep(
        id: 'b',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.derivation,
        title: '推导 B',
        body: '由 A 推出 B',
        cues: [
          // 2-cycle back-edge b -> a
          EduBoardCue(id: 'back_ba', kind: EduCueKind.link, stepId: 'b', toStepId: 'a'),
        ],
      );
      const c = EduBoardStep(
        id: 'c',
        columnIndex: 0,
        order: 2,
        kind: EduStepKind.derivation,
        title: '推导 C',
        body: '由 B 推出 C',
      );
      const d = EduBoardStep(
        id: 'd',
        columnIndex: 0,
        order: 3,
        kind: EduStepKind.result,
        title: '结论 D',
        body: '由 C 推出结论 D',
        cues: [
          // Multi-hop back-edge d -> b and d -> a
          EduBoardCue(id: 'back_db', kind: EduCueKind.link, stepId: 'd', toStepId: 'b'),
          EduBoardCue(id: 'back_da', kind: EduCueKind.link, stepId: 'd', toStepId: 'a'),
        ],
      );

      const cyclicDoc = EduBoardDoc(
        id: 'cyclic_doc',
        title: '含环依赖测试',
        columns: [
          EduBoardColumn(id: 'c1', title: '主栏', steps: [a, b, c, d]),
        ],
        steps: [a, b, c, d],
      );

      final graph1 = EduProofGraphBuilder.fromBoardDoc(cyclicDoc);
      final graph2 = EduProofGraphBuilder.fromBoardDoc(cyclicDoc);

      // Must terminate cleanly, break all 4 cyclic/self edges, and preserve forward chain a->b->c->d.
      expect(graph1.nodes, hasLength(4));
      expect(graph1.brokenCycleEdges, hasLength(4));
      expect(graph1.edges.map((e) => '${e.fromId}->${e.toId}').toList(), ['a->b', 'b->c', 'c->d']);

      // Strict DAG property: every surviving edge moves strictly forward in layers.
      for (final edge in graph1.edges) {
        expect(graph1.nodeById(edge.fromId)!.layer, lessThan(graph1.nodeById(edge.toId)!.layer));
      }

      // Deterministic across repeated runs.
      expect(
        graph1.nodes.map((n) => (n.id, n.layer, n.orderInLayer, n.rect)).toList(),
        graph2.nodes.map((n) => (n.id, n.layer, n.orderInLayer, n.rect)).toList(),
      );

      // Upstream/downstream queries never infinite-loop.
      expect(graph1.upstreamOf('d'), {'a', 'b', 'c'});
      expect(graph1.downstreamOf('a'), {'b', 'c', 'd'});
    });

    test('handles extraLinks, crossing reduction on diamond graphs, empty, and single-step boards', () {
      // Empty board.
      const emptyDoc = EduBoardDoc(id: 'empty', title: '空白板', columns: [], steps: []);
      final emptyGraph = EduProofGraphBuilder.fromBoardDoc(emptyDoc);
      expect(emptyGraph.isEmpty, isTrue);
      expect(emptyGraph.nodes, isEmpty);
      expect(emptyGraph.edges, isEmpty);
      expect(emptyGraph.criticalPathNodeIds, isEmpty);
      expect(emptyGraph.canvasSize, Size.zero);

      // Single-step board.
      const singleStep = EduBoardStep(
        id: 'only_step',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.problem,
        title: '唯一已知步骤',
        body: '单独一步测试',
      );
      const singleDoc = EduBoardDoc(
        id: 'single',
        title: '单步白板',
        columns: [
          EduBoardColumn(id: 'c1', title: '主栏', steps: [singleStep]),
        ],
        steps: [singleStep],
      );
      final singleGraph = EduProofGraphBuilder.fromBoardDoc(singleDoc);
      expect(singleGraph.nodes, hasLength(1));
      expect(singleGraph.edges, isEmpty);
      expect(singleGraph.criticalPathNodeIds, ['only_step']);
      expect(singleGraph.nodeById('only_step')!.isOnCriticalPath, isTrue);
      expect(singleGraph.upstreamOf('only_step'), isEmpty);
      expect(singleGraph.downstreamOf('only_step'), isEmpty);

      // Crossed bipartite graph (p0 -> q1, p1 -> q0): barycenter sweep untangles crossings.
      const p0 = EduBoardStep(id: 'p0', columnIndex: 0, order: 0, kind: EduStepKind.problem, title: '已知 0', body: '0');
      const p1 = EduBoardStep(id: 'p1', columnIndex: 1, order: 1, kind: EduStepKind.problem, title: '已知 1', body: '1');
      const q0 = EduBoardStep(id: 'q0', columnIndex: 0, order: 2, kind: EduStepKind.result, title: '结论 0', body: '0');
      const q1 = EduBoardStep(id: 'q1', columnIndex: 1, order: 3, kind: EduStepKind.result, title: '结论 1', body: '1');
      const crossDoc = EduBoardDoc(
        id: 'cross',
        title: '交叉消解测试',
        columns: [
          EduBoardColumn(id: 'c0', title: '栏 0', steps: [p0]),
          EduBoardColumn(id: 'c1', title: '栏 1', steps: [p1]),
          EduBoardColumn(id: 'c2', title: '栏 2', steps: [q0]),
          EduBoardColumn(id: 'c3', title: '栏 3', steps: [q1]),
        ],
        steps: [p0, p1, q0, q1],
      );
      final untangled = EduProofGraphBuilder.fromBoardDoc(
        crossDoc,
        extraLinks: const [
          EduProofLink(fromStepId: 'p0', toStepId: 'q1', label: '推导 A'),
          EduProofLink(fromStepId: 'p1', toStepId: 'q0', label: '推导 B'),
        ],
      );
      expect(untangled.layerCount, 2);
      // After barycenter sweep, p0 aligns with q1 and p1 aligns with q0 (zero crossings).
      expect(untangled.nodeById('p0')!.orderInLayer, untangled.nodeById('q1')!.orderInLayer);
      expect(untangled.nodeById('p1')!.orderInLayer, untangled.nodeById('q0')!.orderInLayer);
    });

    test('classifyStep resolves earliest heading cue and compactMathPreview formats LaTeX cleanly', () {
      const derivMentioningLemma = EduBoardStep(
        id: 'd1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '关键推导：由费马引理推出极值导数为零',
        body: '展开讨论',
      );
      expect(EduProofGraphBuilder.classifyStep(derivMentioningLemma), EduProofRole.derivation);

      const lemmaMentioningGiven = EduBoardStep(
        id: 'l1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '引理：由已知条件推导的局部单调性',
        body: '性质说明',
      );
      expect(EduProofGraphBuilder.classifyStep(lemmaMentioningGiven), EduProofRole.definition);

      const terminalQed = EduBoardStep(
        id: 'c1',
        columnIndex: 0,
        order: 2,
        kind: EduStepKind.derivation,
        title: '最后一步收尾',
        body: '由此得到等式成立，证毕。',
      );
      expect(
        EduProofGraphBuilder.classifyStep(terminalQed, inDegree: 1, outDegree: 0, isLastOverall: true),
        EduProofRole.conclusion,
      );

      expect(
        EduProofGraphBuilder.compactMathPreview(r'\frac{a+b}{2} \ge \sqrt{ab} \Rightarrow \Delta \le 0'),
        '(a+b)/(2) ≥ √(ab) ⇒ Δ ≤ 0',
      );
    });
  });

  group('EduProofGraphView (Interactive Academic Studio Widget)', () {
    testWidgets(
      'renders all nodes & edges, supports 1-tap spotlight inspector, jump callback, and critical path toggle',
      (tester) async {
        final doc = _buildTheoremDoc();
        String? jumpedStepId;
        String? lastSelectedId;

        await tester.pumpWidget(
          _wrapHarness(
            EduProofGraphView(
              doc: doc,
              onJumpToStep: (id) => jumpedStepId = id,
              onNodeSelected: (id) => lastSelectedId = id,
            ),
            size: const Size(1280, 800),
          ),
        );
        await tester.pumpAndSettle();

        // Edge painter canvas & all 7 nodes rendered.
        expect(find.byKey(EduProofGraphView.edgeCanvasKey), findsOneWidget);
        for (final step in doc.steps) {
          expect(find.byKey(EduProofGraphView.nodeKey(step.id)), findsOneWidget);
        }
        expect(find.byKey(EduProofGraphView.inspectorStripKey), findsNothing);

        // Tap s3_deriv -> upstream {s1_given, s2_def, s5_lemma} (3), downstream {s4_concl} (1).
        await tester.tap(find.byKey(EduProofGraphView.nodeKey('s3_deriv')));
        await tester.pumpAndSettle();

        expect(lastSelectedId, 's3_deriv');
        expect(find.byKey(EduProofGraphView.inspectorStripKey), findsOneWidget);
        expect(find.text('前置依赖 3 步 · 推导影响 1 步'), findsOneWidget);
        expect(find.text('跳转到该步'), findsOneWidget);

        // Verify unrelated branch node s6_branch dimmed to 0.28 opacity while s3_deriv stays 1.0.
        final dimmedOpacity = tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.byKey(EduProofGraphView.nodeKey('s6_branch')), matching: find.byType(AnimatedOpacity)),
        );
        expect(dimmedOpacity.opacity, closeTo(0.28, 0.001));

        final activeOpacity = tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.byKey(EduProofGraphView.nodeKey('s3_deriv')), matching: find.byType(AnimatedOpacity)),
        );
        expect(activeOpacity.opacity, 1.0);

        // Tap "跳转到该步" invokes onJumpToStep with exact stepId.
        await tester.tap(find.byKey(EduProofGraphView.jumpToStepButtonKey));
        await tester.pumpAndSettle();
        expect(jumpedStepId, 's3_deriv');

        // Tap s2_def -> upstream {s1_given} (1), downstream {s3_deriv, s4_concl, s6_branch, s7_check} (4).
        await tester.tap(find.byKey(EduProofGraphView.nodeKey('s2_def')));
        await tester.pumpAndSettle();
        expect(find.text('前置依赖 1 步 · 推导影响 4 步'), findsOneWidget);

        // Clear selection via inspector close button.
        await tester.tap(find.byKey(EduProofGraphView.clearSelectionButtonKey));
        await tester.pumpAndSettle();
        expect(find.byKey(EduProofGraphView.inspectorStripKey), findsNothing);
        expect(lastSelectedId, isNull);

        // Toggle "主干证明链" on -> critical path cards stay 1.0, branch node softens.
        await tester.tap(find.byKey(EduProofGraphView.criticalPathToggleKey));
        await tester.pumpAndSettle();
        expect(find.text('主干'), findsNWidgets(4));

        final branchDuringCritical = tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.byKey(EduProofGraphView.nodeKey('s6_branch')), matching: find.byType(AnimatedOpacity)),
        );
        expect(branchDuringCritical.opacity, lessThan(0.5));

        // Toggle "主干证明链" back off -> all cards return to 1.0.
        await tester.tap(find.byKey(EduProofGraphView.criticalPathToggleKey));
        await tester.pumpAndSettle();
        expect(find.text('主干'), findsNothing);
        final branchRestored = tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.byKey(EduProofGraphView.nodeKey('s6_branch')), matching: find.byType(AnimatedOpacity)),
        );
        expect(branchRestored.opacity, 1.0);

        // Zoom in and reset view button work without error.
        await tester.tap(find.byKey(EduProofGraphView.zoomInButtonKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(EduProofGraphView.resetViewButtonKey));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders empty state gracefully without errors', (tester) async {
      const emptyDoc = EduBoardDoc(id: 'empty', title: '空白证明', columns: [], steps: []);
      await tester.pumpWidget(_wrapHarness(const EduProofGraphView(doc: emptyDoc), size: const Size(360, 640)));
      await tester.pumpAndSettle();

      expect(find.text('暂无可解析的证明步骤'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('responsive zero-overflow across 360x640, 768x1024, 1280x800 in light and dark themes', (tester) async {
      final doc = _buildTheoremDoc();
      const viewports = [Size(360, 640), Size(768, 1024), Size(1280, 800)];

      for (final dark in [false, true]) {
        for (final size in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            _wrapHarness(
              EduProofGraphView(
                doc: doc,
                initialSelectedStepId: 's3_deriv',
                initialShowCriticalPath: true,
                onJumpToStep: (_) {},
              ),
              size: size,
              dark: dark,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(EduProofGraphView.inspectorStripKey), findsOneWidget);
          expect(find.text('前置依赖 3 步 · 推导影响 1 步'), findsOneWidget);
          expect(find.text('跳转到该步'), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: 'Zero overflow/exception required at ${size.width}x${size.height} (dark=$dark).',
          );
        }
      }
    });
  });
}
