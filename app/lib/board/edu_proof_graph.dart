// Automatic theorem-dependency & proof-structure DAG engine for DSH-EDU
// infinite whiteboard documents (EduBoardDoc).
//
// Pure Dart + dart:ui geometry only — ZERO imports from lib/ui/ to obey
// test/arch/import_direction_test.dart.

import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

import 'edu_board_cue.dart';
import 'edu_board_model.dart';
import 'edu_board_patch.dart' show EduBoardBranchLink;

/// Semantic proof-structure role automatically inferred for a whiteboard step.
enum EduProofRole {
  /// 已知 / 假设 / 题设条件.
  premise,

  /// 定义 / 引理 / 预备性质.
  definition,

  /// 关键推导 / 恒等变形 / 递推演进.
  derivation,

  /// 核验 / 边界条件 / 易错警示.
  check,

  /// 结论 / 定理 / 证毕.
  conclusion,

  /// 支路 / 反例 / 分情形展开.
  branch;

  /// Full Chinese pedagogical role label.
  String get label => switch (this) {
    EduProofRole.premise => '已知/假设',
    EduProofRole.definition => '定义/引理',
    EduProofRole.derivation => '关键推导',
    EduProofRole.check => '核验/边界',
    EduProofRole.conclusion => '结论/定理',
    EduProofRole.branch => '支路/反例',
  };

  /// Compact badge label for proof graph cards.
  String get shortLabel => switch (this) {
    EduProofRole.premise => '已知',
    EduProofRole.definition => '引理',
    EduProofRole.derivation => '推导',
    EduProofRole.check => '核验',
    EduProofRole.conclusion => '结论',
    EduProofRole.branch => '支路',
  };
}

/// Origin/semantics of a directed dependency edge in [EduProofGraph].
enum EduProofEdgeKind {
  /// Explicit dependency edge from `EduCueKind.link` or caller-provided [EduProofLink].
  explicit,

  /// Spatial side-branch link from [EduBoardBranchLink].
  branch,

  /// Implicit sequential progression within a single [EduBoardColumn].
  sequential;

  String get label => switch (this) {
    EduProofEdgeKind.explicit => '显式依赖',
    EduProofEdgeKind.branch => '支路展开',
    EduProofEdgeKind.sequential => '顺承推导',
  };

  int get _priority => switch (this) {
    EduProofEdgeKind.explicit => 0,
    EduProofEdgeKind.branch => 1,
    EduProofEdgeKind.sequential => 2,
  };
}

/// Optional explicit step-to-step dependency input supplementing links inside [EduBoardDoc].
final class EduProofLink {
  const EduProofLink({required this.fromStepId, required this.toStepId, this.label});

  final String fromStepId;
  final String toStepId;
  final String? label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduProofLink && fromStepId == other.fromStepId && toStepId == other.toStepId && label == other.label;

  @override
  int get hashCode => Object.hash(fromStepId, toStepId, label);
}

/// Deterministic Sugiyama layered-layout geometry parameters.
final class EduProofLayoutConfig {
  const EduProofLayoutConfig({
    this.nodeWidth = 224.0,
    this.minNodeHeight = 92.0,
    this.maxNodeHeight = 124.0,
    this.horizontalGap = 36.0,
    this.verticalGap = 64.0,
    this.padding = 40.0,
    this.barycenterSweeps = 4,
  }) : assert(nodeWidth > 0),
       assert(minNodeHeight > 0),
       assert(maxNodeHeight >= minNodeHeight),
       assert(horizontalGap >= 0),
       assert(verticalGap >= 0),
       assert(padding >= 0),
       assert(barycenterSweeps >= 0);

  final double nodeWidth;
  final double minNodeHeight;
  final double maxNodeHeight;
  final double horizontalGap;
  final double verticalGap;
  final double padding;
  final int barycenterSweeps;
}

/// One positioned proof node inside [EduProofGraph].
final class EduProofNode {
  const EduProofNode({
    required this.id,
    required this.step,
    required this.role,
    required this.layer,
    required this.orderInLayer,
    required this.rect,
    required this.inDegree,
    required this.outDegree,
    required this.isOnCriticalPath,
    required this.columnId,
    required this.columnTitle,
    this.compactFormula,
    this.snippet = '',
  });

  final String id;
  final EduBoardStep step;
  final EduProofRole role;

  /// 0-based Sugiyama topological layer (`layer(from) < layer(to)` for every DAG edge).
  final int layer;

  /// 0-based horizontal slot index within [layer].
  final int orderInLayer;

  /// Deterministic world-space card rectangle (guaranteed non-overlapping across all nodes).
  final Rect rect;

  final int inDegree;
  final int outDegree;
  final bool isOnCriticalPath;
  final String columnId;
  final String columnTitle;

  /// Compact Unicode-normalized single-line formula preview, if [step.formula] is present.
  final String? compactFormula;

  /// Clean single-line prose excerpt derived from [step.body] or [step.why].
  final String snippet;

  String get title => step.title;
}

/// One directed dependency edge inside [EduProofGraph].
final class EduProofEdge {
  const EduProofEdge({
    required this.id,
    required this.fromId,
    required this.toId,
    required this.kind,
    this.label,
    required this.isOnCriticalPath,
  });

  final String id;
  final String fromId;
  final String toId;
  final EduProofEdgeKind kind;
  final String? label;
  final bool isOnCriticalPath;

  EduProofEdge copyWith({bool? isOnCriticalPath, String? label, EduProofEdgeKind? kind}) => EduProofEdge(
    id: id,
    fromId: fromId,
    toId: toId,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    isOnCriticalPath: isOnCriticalPath ?? this.isOnCriticalPath,
  );
}

/// Immutable theorem-dependency & proof-structure DAG with Sugiyama layout,
/// critical path, and fast transitive upstream/downstream queries.
final class EduProofGraph {
  EduProofGraph({
    required this.boardId,
    required this.title,
    this.subject,
    required List<EduProofNode> nodes,
    required List<EduProofEdge> edges,
    required List<EduProofEdge> brokenCycleEdges,
    required List<List<EduProofNode>> layers,
    required List<String> criticalPathNodeIds,
    required Set<String> criticalPathEdgeIds,
    required this.canvasSize,
    required this.bounds,
  }) : nodes = List.unmodifiable(nodes),
       edges = List.unmodifiable(edges),
       brokenCycleEdges = List.unmodifiable(brokenCycleEdges),
       layers = List.unmodifiable([for (final l in layers) List<EduProofNode>.unmodifiable(l)]),
       criticalPathNodeIds = List.unmodifiable(criticalPathNodeIds),
       criticalPathEdgeIds = Set.unmodifiable(criticalPathEdgeIds),
       _nodesById = Map.unmodifiable({for (final n in nodes) n.id: n}),
       _directParents = _buildAdjacency(nodes, edges, incoming: true),
       _directChildren = _buildAdjacency(nodes, edges, incoming: false);

  final String boardId;
  final String title;
  final String? subject;

  /// All proof nodes ordered deterministically by `(layer, orderInLayer)`.
  final List<EduProofNode> nodes;

  /// All acyclic directed dependency edges (`layer(from) < layer(to)`).
  final List<EduProofEdge> edges;

  /// Back-edges and self-loops deterministically removed during cycle breaking.
  final List<EduProofEdge> brokenCycleEdges;

  /// Nodes grouped by Sugiyama layer index `0..layerCount - 1`.
  final List<List<EduProofNode>> layers;

  /// Ordered node IDs along the longest premise-to-conclusion critical proof path.
  final List<String> criticalPathNodeIds;

  /// Edge IDs belonging to [criticalPathNodeIds].
  final Set<String> criticalPathEdgeIds;

  /// Full padded world canvas size suitable for `InteractiveViewer`.
  final Size canvasSize;

  /// Tight bounding rectangle enclosing all placed [nodes] (`Rect.zero` if empty).
  final Rect bounds;

  final Map<String, EduProofNode> _nodesById;
  final Map<String, List<String>> _directParents;
  final Map<String, List<String>> _directChildren;
  final Map<String, Set<String>> _upstreamCache = {};
  final Map<String, Set<String>> _downstreamCache = {};

  bool get isEmpty => nodes.isEmpty;
  bool get isNotEmpty => nodes.isNotEmpty;
  int get layerCount => layers.length;

  /// Looks up a node by step ID, or `null` if absent.
  EduProofNode? nodeById(String id) => _nodesById[id];

  /// Direct prerequisite node IDs with edges pointing into [nodeId].
  List<String> directParentsOf(String nodeId) => _directParents[nodeId] ?? const [];

  /// Direct dependent node IDs with edges pointing out of [nodeId].
  List<String> directChildrenOf(String nodeId) => _directChildren[nodeId] ?? const [];

  /// Full transitive closure of all prerequisite node IDs upstream of [nodeId]
  /// (excluding [nodeId] itself).
  Set<String> upstreamOf(String nodeId) {
    if (!_nodesById.containsKey(nodeId)) return const <String>{};
    return _upstreamCache.putIfAbsent(nodeId, () => _collectClosure(nodeId, _directParents));
  }

  /// Full transitive closure of all dependent node IDs downstream of [nodeId]
  /// (excluding [nodeId] itself).
  Set<String> downstreamOf(String nodeId) {
    if (!_nodesById.containsKey(nodeId)) return const <String>{};
    return _downstreamCache.putIfAbsent(nodeId, () => _collectClosure(nodeId, _directChildren));
  }

  /// IDs of all edges participating in any upstream prerequisite path ending at [nodeId].
  Set<String> upstreamEdgesOf(String nodeId) {
    if (!_nodesById.containsKey(nodeId)) return const <String>{};
    final upstream = upstreamOf(nodeId);
    if (upstream.isEmpty) return const <String>{};
    final result = <String>{};
    for (final e in edges) {
      if (upstream.contains(e.fromId) && (e.toId == nodeId || upstream.contains(e.toId))) {
        result.add(e.id);
      }
    }
    return Set.unmodifiable(result);
  }

  /// IDs of all edges participating in any downstream consequence path starting from [nodeId].
  Set<String> downstreamEdgesOf(String nodeId) {
    if (!_nodesById.containsKey(nodeId)) return const <String>{};
    final downstream = downstreamOf(nodeId);
    if (downstream.isEmpty) return const <String>{};
    final result = <String>{};
    for (final e in edges) {
      if ((e.fromId == nodeId || downstream.contains(e.fromId)) && downstream.contains(e.toId)) {
        result.add(e.id);
      }
    }
    return Set.unmodifiable(result);
  }

  static Map<String, List<String>> _buildAdjacency(
    List<EduProofNode> nodes,
    List<EduProofEdge> edges, {
    required bool incoming,
  }) {
    final map = <String, List<String>>{for (final n in nodes) n.id: <String>[]};
    for (final e in edges) {
      if (incoming) {
        map[e.toId]?.add(e.fromId);
      } else {
        map[e.fromId]?.add(e.toId);
      }
    }
    return Map.unmodifiable({for (final entry in map.entries) entry.key: List<String>.unmodifiable(entry.value)});
  }

  static Set<String> _collectClosure(String startId, Map<String, List<String>> adjacency) {
    final visited = <String>{};
    final queue = Queue<String>();
    for (final next in adjacency[startId] ?? const <String>[]) {
      if (visited.add(next)) queue.addLast(next);
    }
    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      for (final next in adjacency[cur] ?? const <String>[]) {
        if (visited.add(next)) queue.addLast(next);
      }
    }
    return Set.unmodifiable(visited);
  }
}

/// Builds a strict, Sugiyama-laid-out [EduProofGraph] directly from an [EduBoardDoc].
abstract final class EduProofGraphBuilder {
  /// Extracts nodes, edges, roles, cycle-free DAG topology, critical proof path,
  /// and non-overlapping Sugiyama layered coordinates from [doc].
  static EduProofGraph fromBoardDoc(
    EduBoardDoc doc, {
    List<EduProofLink> extraLinks = const [],
    List<EduBoardBranchLink> extraBranchLinks = const [],
    EduProofLayoutConfig config = const EduProofLayoutConfig(),
  }) {
    if (doc.steps.isEmpty) {
      return EduProofGraph(
        boardId: doc.id,
        title: doc.title,
        subject: doc.subject,
        nodes: const [],
        edges: const [],
        brokenCycleEdges: const [],
        layers: const [],
        criticalPathNodeIds: const [],
        criticalPathEdgeIds: const {},
        canvasSize: Size.zero,
        bounds: Rect.zero,
      );
    }

    // 1. Index steps & columns deterministically.
    final steps = List<EduBoardStep>.of(doc.steps)..sort((a, b) => a.order.compareTo(b.order));
    final stepById = <String, EduBoardStep>{for (final s in steps) s.id: s};
    final orderIndexById = <String, int>{for (var i = 0; i < steps.length; i++) steps[i].id: i};

    final colById = <String, EduBoardColumn>{for (final c in doc.columns) c.id: c};
    final colInfoByStepId = <String, ({String id, String title})>{};
    for (var i = 0; i < doc.columns.length; i++) {
      final col = doc.columns[i];
      for (final s in col.steps) {
        colInfoByStepId[s.id] = (id: col.id, title: col.title);
      }
    }
    for (final s in steps) {
      colInfoByStepId.putIfAbsent(s.id, () {
        if (s.columnIndex >= 0 && s.columnIndex < doc.columns.length) {
          final col = doc.columns[s.columnIndex];
          return (id: col.id, title: col.title);
        }
        return (id: 'c${s.columnIndex + 1}', title: '第 ${s.columnIndex + 1} 栏');
      });
    }

    // 2. Collect raw directed edges (deduplicated per ordered pair, preserving highest priority).
    final rawEdges = <(String, String), _RawEdge>{};
    final brokenSelfLoops = <EduProofEdge>[];
    var seqCounter = 0;

    void addCandidate(String fromId, String toId, EduProofEdgeKind kind, String? label) {
      if (!stepById.containsKey(fromId) || !stepById.containsKey(toId)) return;
      final cleanLabel = _cleanStr(label);
      if (fromId == toId) {
        brokenSelfLoops.add(
          EduProofEdge(
            id: 'cycle_${fromId}__$toId',
            fromId: fromId,
            toId: toId,
            kind: kind,
            label: cleanLabel,
            isOnCriticalPath: false,
          ),
        );
        return;
      }
      final key = (fromId, toId);
      final existing = rawEdges[key];
      if (existing == null) {
        rawEdges[key] = _RawEdge(
          fromId: fromId,
          toId: toId,
          kind: kind,
          label: cleanLabel,
          insertionOrder: seqCounter++,
        );
      } else {
        final betterKind = kind._priority < existing.kind._priority ? kind : existing.kind;
        final betterLabel = existing.label ?? cleanLabel;
        rawEdges[key] = _RawEdge(
          fromId: fromId,
          toId: toId,
          kind: betterKind,
          label: betterLabel,
          insertionOrder: existing.insertionOrder,
        );
      }
    }

    // 2a. Explicit step-to-step edges from EduCueKind.link cues.
    for (final step in steps) {
      for (final cue in step.cues) {
        if (cue.kind != EduCueKind.link) continue;
        final rawTo = cue.toStepId;
        if (rawTo == null || rawTo.trim().isEmpty) continue;
        final fromStep = cue.resolveStep(doc) ?? step;
        final toStep = _resolveStepReference(doc, steps, stepById, rawTo);
        if (toStep == null) continue;
        addCandidate(fromStep.id, toStep.id, EduProofEdgeKind.explicit, cue.note);
      }
    }

    // 2b. Caller-supplied explicit dependency links.
    for (final link in extraLinks) {
      final fromStep = _resolveStepReference(doc, steps, stepById, link.fromStepId);
      final toStep = _resolveStepReference(doc, steps, stepById, link.toStepId);
      if (fromStep == null || toStep == null) continue;
      addCandidate(fromStep.id, toStep.id, EduProofEdgeKind.explicit, link.label);
    }

    // 2c. Spatial branch links (doc.branchLinks + extraBranchLinks).
    final branchColumnIds = <String>{};
    final branchLabelByColId = <String, String?>{};
    final allBranchLinks = <EduBoardBranchLink>[...doc.branchLinks, ...extraBranchLinks];
    for (final link in allBranchLinks) {
      final fromStep = _resolveStepReference(doc, steps, stepById, link.fromStepId);
      final toCol = colById[link.toColumnId];
      if (fromStep == null || toCol == null || toCol.steps.isEmpty) continue;
      branchColumnIds.add(toCol.id);
      branchLabelByColId.putIfAbsent(toCol.id, () => _cleanStr(link.label));
      addCandidate(fromStep.id, toCol.steps.first.id, EduProofEdgeKind.branch, link.label);
    }

    // 2d. Implicit sequential edges within each column.
    if (doc.columns.isNotEmpty) {
      for (final col in doc.columns) {
        for (var i = 0; i + 1 < col.steps.length; i++) {
          addCandidate(col.steps[i].id, col.steps[i + 1].id, EduProofEdgeKind.sequential, null);
        }
      }
    } else {
      // Fallback when a synthetic EduBoardDoc only populates doc.steps.
      final byCol = <int, List<EduBoardStep>>{};
      for (final s in steps) {
        byCol.putIfAbsent(s.columnIndex, () => <EduBoardStep>[]).add(s);
      }
      for (final colSteps in byCol.values) {
        colSteps.sort((a, b) => a.order.compareTo(b.order));
        for (var i = 0; i + 1 < colSteps.length; i++) {
          addCandidate(colSteps[i].id, colSteps[i + 1].id, EduProofEdgeKind.sequential, null);
        }
      }
    }

    // 3. Deterministic iterative 3-color DFS back-edge removal -> GUARANTEED strict DAG.
    final dagResult = _breakCyclesDeterministically(
      steps: steps,
      orderIndexById: orderIndexById,
      candidates: rawEdges.values.toList(),
    );
    final dagEdges = dagResult.kept;
    final brokenEdges = <EduProofEdge>[
      ...brokenSelfLoops,
      for (final r in dagResult.removed)
        EduProofEdge(
          id: 'cycle_${r.fromId}__${r.toId}',
          fromId: r.fromId,
          toId: r.toId,
          kind: r.kind,
          label: r.label,
          isOnCriticalPath: false,
        ),
    ];

    // 4. Build adjacency & degrees on the strict DAG.
    final inEdges = <String, List<_RawEdge>>{for (final s in steps) s.id: <_RawEdge>[]};
    final outEdges = <String, List<_RawEdge>>{for (final s in steps) s.id: <_RawEdge>[]};
    for (final e in dagEdges) {
      outEdges[e.fromId]!.add(e);
      inEdges[e.toId]!.add(e);
    }

    // 5. Classify semantic proof role for every node.
    final roles = <String, EduProofRole>{};
    final lastOrder = steps.last.order;
    for (final step in steps) {
      final colId = colInfoByStepId[step.id]!.id;
      roles[step.id] = classifyStep(
        step,
        isBranchColumn: branchColumnIds.contains(colId),
        branchLabel: branchLabelByColId[colId],
        inDegree: inEdges[step.id]!.length,
        outDegree: outEdges[step.id]!.length,
        isLastOverall: step.order == lastOrder,
      );
    }

    // 6. Kahn topological sort (deterministic min-heap / priority order by step.order).
    final topoOrder = _topologicalSort(steps, orderIndexById, inEdges, outEdges);

    // 7. Critical proof path (longest directed path in DAG, tie-breaking toward premise -> conclusion backbone).
    final critical = _computeCriticalPath(
      topoOrder: topoOrder,
      roles: roles,
      orderIndexById: orderIndexById,
      inEdges: inEdges,
    );
    final criticalNodeSet = critical.nodeIds.toSet();
    final criticalEdgeKeys = <(String, String)>{
      for (var i = 0; i + 1 < critical.nodeIds.length; i++) (critical.nodeIds[i], critical.nodeIds[i + 1]),
    };

    // 8. Sugiyama Stage 1: Longest-path layer assignment (guarantees layer(u) < layer(v)).
    final layerOf = _assignLayers(topoOrder: topoOrder, roles: roles, inEdges: inEdges, outEdges: outEdges);

    // 9. Sugiyama Stage 2: Barycenter crossing-reduction sweeps.
    final orderedLayers = _orderLayersWithBarycenter(
      steps: steps,
      layerOf: layerOf,
      inEdges: inEdges,
      outEdges: outEdges,
      sweeps: config.barycenterSweeps,
    );

    // 10. Sugiyama Stage 3: Deterministic non-overlapping Rect coordinate assignment.
    final compactFormulas = <String, String?>{
      for (final s in steps) s.id: s.formula == null ? null : compactMathPreview(s.formula!),
    };
    final snippets = <String, String>{for (final s in steps) s.id: _compactSnippet(s)};
    final layoutResult = _assignCoordinates(
      orderedLayers: orderedLayers,
      inEdges: inEdges,
      outEdges: outEdges,
      compactFormulas: compactFormulas,
      snippets: snippets,
      config: config,
    );

    // 11. Materialize immutable nodes & edges.
    final finalNodes = <EduProofNode>[];
    final finalLayers = <List<EduProofNode>>[];
    for (var l = 0; l < orderedLayers.length; l++) {
      final layerNodes = <EduProofNode>[];
      for (var slot = 0; slot < orderedLayers[l].length; slot++) {
        final step = orderedLayers[l][slot];
        final colInfo = colInfoByStepId[step.id]!;
        final node = EduProofNode(
          id: step.id,
          step: step,
          role: roles[step.id]!,
          layer: l,
          orderInLayer: slot,
          rect: layoutResult.rects[step.id]!,
          inDegree: inEdges[step.id]!.length,
          outDegree: outEdges[step.id]!.length,
          isOnCriticalPath: criticalNodeSet.contains(step.id),
          columnId: colInfo.id,
          columnTitle: colInfo.title,
          compactFormula: compactFormulas[step.id],
          snippet: snippets[step.id]!,
        );
        layerNodes.add(node);
        finalNodes.add(node);
      }
      finalLayers.add(layerNodes);
    }

    final finalEdges = <EduProofEdge>[];
    final criticalEdgeIds = <String>{};
    for (final e in dagEdges) {
      final edgeId = 'e_${e.fromId}__${e.toId}';
      final onCritical = criticalEdgeKeys.contains((e.fromId, e.toId));
      if (onCritical) criticalEdgeIds.add(edgeId);
      finalEdges.add(
        EduProofEdge(
          id: edgeId,
          fromId: e.fromId,
          toId: e.toId,
          kind: e.kind,
          label: e.label,
          isOnCriticalPath: onCritical,
        ),
      );
    }

    return EduProofGraph(
      boardId: doc.id,
      title: doc.title,
      subject: doc.subject,
      nodes: finalNodes,
      edges: finalEdges,
      brokenCycleEdges: brokenEdges,
      layers: finalLayers,
      criticalPathNodeIds: critical.nodeIds,
      criticalPathEdgeIds: criticalEdgeIds,
      canvasSize: layoutResult.canvasSize,
      bounds: layoutResult.bounds,
    );
  }

  /// Automatically classifies one [EduBoardStep] into an [EduProofRole] using
  /// its [EduStepKind], Chinese/English title & body cues, branch context, and position.
  static EduProofRole classifyStep(
    EduBoardStep step, {
    bool isBranchColumn = false,
    String? branchLabel,
    int inDegree = 0,
    int outDegree = 0,
    bool isLastOverall = false,
  }) {
    final title = step.title.trim();
    final titleLower = title.toLowerCase();
    final body = '${step.body}\n${step.why ?? ''}'.trim();
    final bodyLower = body.toLowerCase();
    final branchText = (branchLabel ?? '').trim().toLowerCase();

    // Strong title cues take top precedence; when a title mentions multiple roles
    // (e.g. "关键推导：费马引理推出导数为零" or "引理：由已知条件推导"), the earliest
    // semantic cue in the heading wins.
    final titleRole = _earliestTitleCueRole(title, titleLower);
    if (titleRole != null) {
      if (titleRole == EduProofRole.derivation && outDegree == 0 && _matchesAny(bodyLower, _terminalProofBodyCues)) {
        return EduProofRole.conclusion;
      }
      if (titleRole == EduProofRole.derivation && isBranchColumn) {
        return EduProofRole.branch;
      }
      return titleRole;
    }
    if (_matchesAny(branchText, _strongBranchLabelCues) &&
        step.kind != EduStepKind.check &&
        step.kind != EduStepKind.note &&
        step.kind != EduStepKind.result) {
      return EduProofRole.branch;
    }

    // Direct step.kind mappings for unambiguous pedagogical kinds.
    switch (step.kind) {
      case EduStepKind.problem:
        return EduProofRole.premise;
      case EduStepKind.result:
        return EduProofRole.conclusion;
      case EduStepKind.concept:
        return EduProofRole.definition;
      case EduStepKind.check:
      case EduStepKind.note:
        return EduProofRole.check;
      case EduStepKind.hint:
        if (isBranchColumn) return EduProofRole.branch;
        if (_matchesAny(bodyLower, _checkBodyCues)) return EduProofRole.check;
        if (_matchesAny(bodyLower, _definitionBodyCues)) return EduProofRole.definition;
        return EduProofRole.derivation;
      case EduStepKind.derivation:
        break;
    }

    // Body cues for generic derivation steps.
    if (_matchesAny(bodyLower, _terminalProofBodyCues) && outDegree == 0) {
      return EduProofRole.conclusion;
    }
    if (_matchesAny(bodyLower, _branchBodyCues)) {
      return EduProofRole.branch;
    }
    if (_matchesAny(bodyLower, _checkBodyCues)) {
      return EduProofRole.check;
    }
    if (_matchesAny(bodyLower, _definitionBodyCues)) {
      return EduProofRole.definition;
    }
    if (inDegree == 0 && (_matchesAny(bodyLower, _premiseBodyCues) || _startsWithSetKeyword(body))) {
      return EduProofRole.premise;
    }
    if (isBranchColumn) {
      return EduProofRole.branch;
    }
    if (inDegree > 0 && outDegree == 0 && isLastOverall && _matchesAny(bodyLower, _softConclusionBodyCues)) {
      return EduProofRole.conclusion;
    }
    return EduProofRole.derivation;
  }

  /// Formats a LaTeX formula string into a compact single-line mathematical preview
  /// suitable for crisp graph cards without overflow.
  static String compactMathPreview(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    // Strip outer $ delimiters if present.
    if (s.startsWith(r'$$') && s.endsWith(r'$$') && s.length > 4) {
      s = s.substring(2, s.length - 2).trim();
    } else if (s.startsWith(r'$') && s.endsWith(r'$') && s.length > 2) {
      s = s.substring(1, s.length - 1).trim();
    }
    // Collapse matrix environments to a compact inline tag.
    s = s.replaceAll(RegExp(r'\\begin\{[a-zA-Z*]+\}'), '[');
    s = s.replaceAll(RegExp(r'\\end\{[a-zA-Z*]+\}'), ']');
    s = s.replaceAll(r'\\', '; ');
    s = s.replaceAll('&', ', ');
    // Convert simple \frac{a}{b} -> (a)/(b).
    s = s.replaceAllMapped(RegExp(r'\\frac\{([^{}]+)\}\{([^{}]+)\}'), (m) => '(${m[1]})/(${m[2]})');
    s = s.replaceAllMapped(RegExp(r'\\sqrt\{([^{}]+)\}'), (m) => '√(${m[1]})');
    s = s.replaceAllMapped(RegExp(r'\\vec\{([^{}]+)\}'), (m) => '${m[1]}⃗');
    s = s.replaceAllMapped(RegExp(r'\\(?:text|mathrm|mathbf|operatorname)\{([^{}]+)\}'), (m) => m[1]!);
    for (final entry in _latexSymbols.entries) {
      s = s.replaceAll(entry.key, entry.value);
    }
    s = s.replaceAll(RegExp(r'\\left|\\right|\\,|\\;|\\:|\\!'), ' ');
    s = s.replaceAll(RegExp(r'[{}]'), '');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  static String _compactSnippet(EduBoardStep step) {
    final source = step.body.trim().isNotEmpty ? step.body.trim() : (step.why ?? '').trim();
    if (source.isEmpty) return '';
    var text = source
        .replaceAll(RegExp(r'\$\$[\s\S]*?\$\$'), ' ')
        .replaceAll(RegExp(r'\$([^$]+)\$'), r'$1')
        .replaceAll(RegExp(r'[*_`#>]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.length > 64) {
      text = '${text.substring(0, 63)}…';
    }
    return text;
  }

  static EduBoardStep? _resolveStepReference(
    EduBoardDoc doc,
    List<EduBoardStep> steps,
    Map<String, EduBoardStep> stepById,
    String rawRef,
  ) {
    final needle = rawRef.trim();
    if (needle.isEmpty) return null;
    final exact = stepById[needle];
    if (exact != null) return exact;
    for (final s in steps) {
      if (s.id.endsWith('_$needle')) return s;
    }
    final alias = _stepAliasRe.firstMatch(needle);
    if (alias != null) {
      final idx = int.tryParse(alias.group(1)!);
      if (idx != null && idx >= 1 && idx <= doc.steps.length) {
        return doc.steps[idx - 1];
      }
    }
    return null;
  }

  static ({List<_RawEdge> kept, List<_RawEdge> removed}) _breakCyclesDeterministically({
    required List<EduBoardStep> steps,
    required Map<String, int> orderIndexById,
    required List<_RawEdge> candidates,
  }) {
    // Group outgoing candidates per source node in deterministic order:
    // sequential/branch/explicit edges ordered so forward edges in teaching order
    // are explored first and backward-pointing edges are preferentially broken.
    final outMap = <String, List<_RawEdge>>{for (final s in steps) s.id: <_RawEdge>[]};
    for (final e in candidates) {
      outMap[e.fromId]!.add(e);
    }
    for (final list in outMap.values) {
      list.sort((a, b) {
        final aForward = orderIndexById[a.fromId]! < orderIndexById[a.toId]! ? 0 : 1;
        final bForward = orderIndexById[b.fromId]! < orderIndexById[b.toId]! ? 0 : 1;
        final forwardCmp = aForward.compareTo(bForward);
        if (forwardCmp != 0) return forwardCmp;
        final kindCmp = a.kind._priority.compareTo(b.kind._priority);
        if (kindCmp != 0) return kindCmp;
        final toCmp = orderIndexById[a.toId]!.compareTo(orderIndexById[b.toId]!);
        if (toCmp != 0) return toCmp;
        return a.insertionOrder.compareTo(b.insertionOrder);
      });
    }

    // Iterative 3-color DFS: 0 = unvisited, 1 = on recursion stack, 2 = finished.
    final color = <String, int>{for (final s in steps) s.id: 0};
    final kept = <_RawEdge>[];
    final removed = <_RawEdge>[];
    final stack = <_DfsFrame>[];

    for (final root in steps) {
      if (color[root.id] != 0) continue;
      color[root.id] = 1;
      stack.add(_DfsFrame(root.id, 0));

      while (stack.isNotEmpty) {
        final top = stack.last;
        final edges = outMap[top.nodeId]!;
        if (top.edgeCursor >= edges.length) {
          color[top.nodeId] = 2;
          stack.removeLast();
          continue;
        }
        final edge = edges[top.edgeCursor++];
        final targetColor = color[edge.toId]!;
        if (targetColor == 1) {
          // Back-edge to an ancestor currently on the DFS stack -> break cycle!
          removed.add(edge);
        } else {
          kept.add(edge);
          if (targetColor == 0) {
            color[edge.toId] = 1;
            stack.add(_DfsFrame(edge.toId, 0));
          }
        }
      }
    }

    // Keep edges in deterministic order.
    kept.sort((a, b) {
      final fromCmp = orderIndexById[a.fromId]!.compareTo(orderIndexById[b.fromId]!);
      if (fromCmp != 0) return fromCmp;
      final toCmp = orderIndexById[a.toId]!.compareTo(orderIndexById[b.toId]!);
      if (toCmp != 0) return toCmp;
      return a.insertionOrder.compareTo(b.insertionOrder);
    });

    return (kept: kept, removed: removed);
  }

  static List<String> _topologicalSort(
    List<EduBoardStep> steps,
    Map<String, int> orderIndexById,
    Map<String, List<_RawEdge>> inEdges,
    Map<String, List<_RawEdge>> outEdges,
  ) {
    final remainingIn = <String, int>{for (final s in steps) s.id: inEdges[s.id]!.length};
    final ready = <String>[
      for (final s in steps)
        if (remainingIn[s.id] == 0) s.id,
    ];
    final result = <String>[];

    while (ready.isNotEmpty) {
      ready.sort((a, b) => orderIndexById[a]!.compareTo(orderIndexById[b]!));
      final u = ready.removeAt(0);
      result.add(u);
      for (final e in outEdges[u]!) {
        final nextIn = remainingIn[e.toId]! - 1;
        remainingIn[e.toId] = nextIn;
        if (nextIn == 0) {
          ready.add(e.toId);
        }
      }
    }
    return result;
  }

  static ({List<String> nodeIds}) _computeCriticalPath({
    required List<String> topoOrder,
    required Map<String, EduProofRole> roles,
    required Map<String, int> orderIndexById,
    required Map<String, List<_RawEdge>> inEdges,
  }) {
    if (topoOrder.isEmpty) return (nodeIds: const []);

    final pathLen = <String, int>{};
    final startsPremise = <String, bool>{};
    final nonBranchCount = <String, int>{};
    final prevNode = <String, String?>{};

    for (final id in topoOrder) {
      final role = roles[id]!;
      final isNonBranch = role != EduProofRole.branch ? 1 : 0;
      final parents = inEdges[id]!;
      if (parents.isEmpty) {
        pathLen[id] = 1;
        startsPremise[id] = role == EduProofRole.premise;
        nonBranchCount[id] = isNonBranch;
        prevNode[id] = null;
        continue;
      }

      String? bestParent;
      var bestLen = -1;
      var bestPremise = false;
      var bestNonBranch = -1;

      for (final edge in parents) {
        final p = edge.fromId;
        final candLen = pathLen[p]! + 1;
        final candPremise = startsPremise[p]!;
        final candNonBranch = nonBranchCount[p]! + isNonBranch;
        final better =
            bestParent == null ||
            candLen > bestLen ||
            (candLen == bestLen && candPremise && !bestPremise) ||
            (candLen == bestLen && candPremise == bestPremise && candNonBranch > bestNonBranch) ||
            (candLen == bestLen &&
                candPremise == bestPremise &&
                candNonBranch == bestNonBranch &&
                orderIndexById[p]! < orderIndexById[bestParent]!);
        if (better) {
          bestParent = p;
          bestLen = candLen;
          bestPremise = candPremise;
          bestNonBranch = candNonBranch;
        }
      }

      pathLen[id] = bestLen;
      startsPremise[id] = bestPremise;
      nonBranchCount[id] = bestNonBranch;
      prevNode[id] = bestParent;
    }

    // Select the terminal node maximizing path length, breaking ties toward conclusion & premise backbone.
    String bestEnd = topoOrder.first;
    for (final id in topoOrder.skip(1)) {
      final cmpLen = pathLen[id]!.compareTo(pathLen[bestEnd]!);
      if (cmpLen > 0) {
        bestEnd = id;
        continue;
      }
      if (cmpLen < 0) continue;

      final idConclusion = roles[id] == EduProofRole.conclusion ? 1 : 0;
      final bestConclusion = roles[bestEnd] == EduProofRole.conclusion ? 1 : 0;
      if (idConclusion != bestConclusion) {
        if (idConclusion > bestConclusion) bestEnd = id;
        continue;
      }
      final idPrem = startsPremise[id]! ? 1 : 0;
      final bestPrem = startsPremise[bestEnd]! ? 1 : 0;
      if (idPrem != bestPrem) {
        if (idPrem > bestPrem) bestEnd = id;
        continue;
      }
      final idNb = nonBranchCount[id]!;
      final bestNb = nonBranchCount[bestEnd]!;
      if (idNb != bestNb) {
        if (idNb > bestNb) bestEnd = id;
        continue;
      }
      if (orderIndexById[id]! < orderIndexById[bestEnd]!) {
        bestEnd = id;
      }
    }

    final reversed = <String>[];
    String? cur = bestEnd;
    while (cur != null) {
      reversed.add(cur);
      cur = prevNode[cur];
    }
    return (nodeIds: reversed.reversed.toList());
  }

  static Map<String, int> _assignLayers({
    required List<String> topoOrder,
    required Map<String, EduProofRole> roles,
    required Map<String, List<_RawEdge>> inEdges,
    required Map<String, List<_RawEdge>> outEdges,
  }) {
    final layerOf = <String, int>{};

    // Longest-path layering from sources -> strictly guarantees layer(u) < layer(v).
    for (final id in topoOrder) {
      final parents = inEdges[id]!;
      if (parents.isEmpty) {
        layerOf[id] = 0;
      } else {
        var maxParentLayer = 0;
        for (final edge in parents) {
          final pl = layerOf[edge.fromId]!;
          if (pl > maxParentLayer) maxParentLayer = pl;
        }
        layerOf[id] = maxParentLayer + 1;
      }
    }

    // Pull late-introduced non-premise source lemmas closer to their earliest dependent
    // to reduce edge span while strictly preserving layer(from) < layer(to).
    for (final id in topoOrder) {
      if (inEdges[id]!.isNotEmpty || outEdges[id]!.isEmpty) continue;
      if (roles[id] == EduProofRole.premise) continue;
      var minChildLayer = 1 << 30;
      for (final edge in outEdges[id]!) {
        final cl = layerOf[edge.toId]!;
        if (cl < minChildLayer) minChildLayer = cl;
      }
      if (minChildLayer > 1 && minChildLayer < (1 << 30)) {
        layerOf[id] = minChildLayer - 1;
      }
    }

    // Normalize minimum layer back to 0 in case all roots shifted.
    if (layerOf.isNotEmpty) {
      var minLayer = 1 << 30;
      for (final l in layerOf.values) {
        if (l < minLayer) minLayer = l;
      }
      if (minLayer > 0) {
        for (final k in layerOf.keys.toList()) {
          layerOf[k] = layerOf[k]! - minLayer;
        }
      }
    }

    return layerOf;
  }

  static List<List<EduBoardStep>> _orderLayersWithBarycenter({
    required List<EduBoardStep> steps,
    required Map<String, int> layerOf,
    required Map<String, List<_RawEdge>> inEdges,
    required Map<String, List<_RawEdge>> outEdges,
    required int sweeps,
  }) {
    var maxLayer = 0;
    for (final l in layerOf.values) {
      if (l > maxLayer) maxLayer = l;
    }

    final layers = List<List<EduBoardStep>>.generate(maxLayer + 1, (_) => <EduBoardStep>[]);
    for (final s in steps) {
      layers[layerOf[s.id]!].add(s);
    }
    for (final layer in layers) {
      layer.sort((a, b) {
        final colCmp = a.columnIndex.compareTo(b.columnIndex);
        return colCmp != 0 ? colCmp : a.order.compareTo(b.order);
      });
    }

    if (layers.length <= 1 || sweeps <= 0) return layers;

    Map<String, double> normalizedPositions() {
      final pos = <String, double>{};
      for (final layer in layers) {
        final n = layer.length;
        for (var i = 0; i < n; i++) {
          pos[layer[i].id] = (i + 0.5) / n;
        }
      }
      return pos;
    }

    void sortLayerByNeighbors(int layerIndex, {required bool useParents}) {
      final layer = layers[layerIndex];
      if (layer.length <= 1) return;
      final pos = normalizedPositions();
      final scores = <String, double>{};
      final origSlot = <String, int>{};

      for (var i = 0; i < layer.length; i++) {
        final step = layer[i];
        origSlot[step.id] = i;
        final edges = useParents ? inEdges[step.id]! : outEdges[step.id]!;
        if (edges.isEmpty) {
          scores[step.id] = pos[step.id]!;
        } else {
          var sum = 0.0;
          for (final e in edges) {
            final neighborId = useParents ? e.fromId : e.toId;
            sum += pos[neighborId]!;
          }
          scores[step.id] = sum / edges.length;
        }
      }

      layer.sort((a, b) {
        final diff = scores[a.id]! - scores[b.id]!;
        if (diff.abs() > 1e-6) return diff < 0 ? -1 : 1;
        final slotCmp = origSlot[a.id]!.compareTo(origSlot[b.id]!);
        return slotCmp != 0 ? slotCmp : a.order.compareTo(b.order);
      });
    }

    List<List<EduBoardStep>> snapshot() => [for (final l in layers) List<EduBoardStep>.of(l)];

    var best = snapshot();
    var bestCrossings = _countLayerCrossings(layers, outEdges);

    for (var s = 0; s < sweeps; s++) {
      // Downward sweep: order by parent barycenters.
      for (var l = 1; l < layers.length; l++) {
        sortLayerByNeighbors(l, useParents: true);
      }
      final downCrossings = _countLayerCrossings(layers, outEdges);
      if (downCrossings < bestCrossings) {
        bestCrossings = downCrossings;
        best = snapshot();
      }
      // Upward sweep: order by child barycenters.
      for (var l = layers.length - 2; l >= 0; l--) {
        sortLayerByNeighbors(l, useParents: false);
      }
      final upCrossings = _countLayerCrossings(layers, outEdges);
      if (upCrossings < bestCrossings) {
        bestCrossings = upCrossings;
        best = snapshot();
      }
      if (bestCrossings == 0) break;
    }

    return best;
  }

  static int _countLayerCrossings(List<List<EduBoardStep>> layers, Map<String, List<_RawEdge>> outEdges) {
    final slotById = <String, int>{};
    final layerById = <String, int>{};
    for (var l = 0; l < layers.length; l++) {
      for (var i = 0; i < layers[l].length; i++) {
        slotById[layers[l][i].id] = i;
        layerById[layers[l][i].id] = l;
      }
    }

    var crossings = 0;
    for (var l = 0; l + 1 < layers.length; l++) {
      final adjacentEdges = <(int, int)>[];
      for (final node in layers[l]) {
        final uSlot = slotById[node.id]!;
        for (final e in outEdges[node.id]!) {
          if (layerById[e.toId] == l + 1) {
            adjacentEdges.add((uSlot, slotById[e.toId]!));
          }
        }
      }
      for (var i = 0; i < adjacentEdges.length; i++) {
        final (u1, v1) = adjacentEdges[i];
        for (var j = i + 1; j < adjacentEdges.length; j++) {
          final (u2, v2) = adjacentEdges[j];
          if ((u1 < u2 && v1 > v2) || (u1 > u2 && v1 < v2)) {
            crossings++;
          }
        }
      }
    }
    return crossings;
  }

  static ({Map<String, Rect> rects, Size canvasSize, Rect bounds}) _assignCoordinates({
    required List<List<EduBoardStep>> orderedLayers,
    required Map<String, List<_RawEdge>> inEdges,
    required Map<String, List<_RawEdge>> outEdges,
    required Map<String, String?> compactFormulas,
    required Map<String, String> snippets,
    required EduProofLayoutConfig config,
  }) {
    final nodeHeights = <String, double>{};
    final layerHeights = <double>[];
    var maxLayerWidth = 0.0;

    for (final layer in orderedLayers) {
      var maxH = config.minNodeHeight;
      for (final step in layer) {
        final h = _estimateNodeHeight(
          step: step,
          compactFormula: compactFormulas[step.id],
          snippet: snippets[step.id]!,
          config: config,
        );
        nodeHeights[step.id] = h;
        if (h > maxH) maxH = h;
      }
      layerHeights.add(maxH);
      final w = layer.isEmpty ? 0.0 : layer.length * config.nodeWidth + (layer.length - 1) * config.horizontalGap;
      if (w > maxLayerWidth) maxLayerWidth = w;
    }

    final canvasWidth = math.max(config.nodeWidth + config.padding * 2, maxLayerWidth + config.padding * 2);
    final layerY = <double>[];
    var curY = config.padding;
    for (var l = 0; l < orderedLayers.length; l++) {
      layerY.add(curY);
      curY += layerHeights[l];
      if (l + 1 < orderedLayers.length) {
        curY += config.verticalGap;
      }
    }
    final canvasHeight = curY + config.padding;

    // Initial centered horizontal coordinates per layer.
    final xPos = <String, double>{};
    for (final layer in orderedLayers) {
      if (layer.isEmpty) continue;
      final layerW = layer.length * config.nodeWidth + (layer.length - 1) * config.horizontalGap;
      final startX = (canvasWidth - layerW) / 2;
      for (var i = 0; i < layer.length; i++) {
        xPos[layer[i].id] = startX + i * (config.nodeWidth + config.horizontalGap);
      }
    }

    // Gentle neighbor-alignment pass with guaranteed non-overlapping separation.
    void alignLayer(List<EduBoardStep> layer, {required bool towardParents}) {
      if (layer.isEmpty) return;
      final minX = config.padding;
      final maxX = canvasWidth - config.padding - config.nodeWidth;
      final stepPitch = config.nodeWidth + config.horizontalGap;

      final desired = <double>[];
      for (final node in layer) {
        final edges = towardParents ? inEdges[node.id]! : outEdges[node.id]!;
        if (edges.isEmpty) {
          desired.add(xPos[node.id]!);
        } else {
          var sum = 0.0;
          for (final e in edges) {
            sum += xPos[towardParents ? e.fromId : e.toId]!;
          }
          desired.add((sum / edges.length).clamp(minX, maxX));
        }
      }

      // Enforce strictly non-overlapping left-to-right spacing.
      desired[0] = desired[0].clamp(minX, maxX);
      for (var i = 1; i < desired.length; i++) {
        desired[i] = math.max(desired[i], desired[i - 1] + stepPitch);
      }
      // Pull back inside right boundary while preserving exact minimum separation.
      if (desired.last > maxX) {
        desired[desired.length - 1] = maxX;
        for (var i = desired.length - 2; i >= 0; i--) {
          desired[i] = math.min(desired[i], desired[i + 1] - stepPitch);
        }
      }

      for (var i = 0; i < layer.length; i++) {
        xPos[layer[i].id] = desired[i];
      }
    }

    for (var l = 1; l < orderedLayers.length; l++) {
      alignLayer(orderedLayers[l], towardParents: true);
    }
    for (var l = orderedLayers.length - 2; l >= 0; l--) {
      alignLayer(orderedLayers[l], towardParents: false);
    }

    final rects = <String, Rect>{};
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (var l = 0; l < orderedLayers.length; l++) {
      final top = layerY[l];
      final layerH = layerHeights[l];
      for (final step in orderedLayers[l]) {
        final h = nodeHeights[step.id]!;
        // Vertically center shorter nodes within their layer band for clean alignment.
        final y = top + (layerH - h) / 2;
        final rect = Rect.fromLTWH(xPos[step.id]!, y, config.nodeWidth, h);
        rects[step.id] = rect;
        if (rect.left < minX) minX = rect.left;
        if (rect.top < minY) minY = rect.top;
        if (rect.right > maxX) maxX = rect.right;
        if (rect.bottom > maxY) maxY = rect.bottom;
      }
    }

    final bounds = rects.isEmpty ? Rect.zero : Rect.fromLTRB(minX, minY, maxX, maxY);
    return (rects: rects, canvasSize: Size(canvasWidth, canvasHeight), bounds: bounds);
  }

  static double _estimateNodeHeight({
    required EduBoardStep step,
    required String? compactFormula,
    required String snippet,
    required EduProofLayoutConfig config,
  }) {
    final hasFormula = compactFormula != null && compactFormula.isNotEmpty;
    var h = 66.0; // header badge row + single-line title + vertical padding
    if (!hasFormula && step.title.length > 11) h += 20.0;
    if (hasFormula) {
      h += 28.0;
    } else if (snippet.isNotEmpty) {
      h += 22.0;
    }
    return h.clamp(config.minNodeHeight, config.maxNodeHeight);
  }

  static EduProofRole? _earliestTitleCueRole(String title, String titleLower) {
    int? bestPos;
    EduProofRole? bestRole;

    void consider(EduProofRole role, List<String> keywords) {
      for (final k in keywords) {
        final idx = titleLower.indexOf(k);
        if (idx >= 0 && (bestPos == null || idx < bestPos!)) {
          bestPos = idx;
          bestRole = role;
        }
      }
    }

    // Order defines deterministic tie-breaking only when two cues start at the exact same index.
    consider(EduProofRole.branch, _branchTitleCues);
    consider(EduProofRole.conclusion, _conclusionTitleCues);
    consider(EduProofRole.check, _checkTitleCues);
    consider(EduProofRole.definition, _definitionTitleCues);
    consider(EduProofRole.premise, _premiseTitleCues);
    if (_startsWithSetKeyword(title) && (bestPos == null || 0 < bestPos!)) {
      bestPos = 0;
      bestRole = EduProofRole.premise;
    }
    consider(EduProofRole.derivation, _derivationTitleCues);
    return bestRole;
  }

  static bool _matchesAny(String lower, List<String> keywords) {
    for (final k in keywords) {
      if (lower.contains(k)) return true;
    }
    return false;
  }

  static bool _startsWithSetKeyword(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return trimmed.startsWith('不妨设') ||
        trimmed.startsWith('设 ') ||
        trimmed.startsWith('设x') ||
        trimmed.startsWith('设f') ||
        trimmed.startsWith(r'设$') ||
        trimmed.startsWith('令');
  }

  static String? _cleanStr(String? s) {
    if (s == null) return null;
    final trimmed = s.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

final class _RawEdge {
  const _RawEdge({
    required this.fromId,
    required this.toId,
    required this.kind,
    required this.label,
    required this.insertionOrder,
  });

  final String fromId;
  final String toId;
  final EduProofEdgeKind kind;
  final String? label;
  final int insertionOrder;
}

final class _DfsFrame {
  _DfsFrame(this.nodeId, this.edgeCursor);

  final String nodeId;
  int edgeCursor;
}

final _stepAliasRe = RegExp(r'^(?:s|step)[_-]?(\d+)$', caseSensitive: false);

const List<String> _branchTitleCues = [
  '反例',
  '支路',
  '旁支',
  '分支',
  '另解',
  '情形',
  '情况',
  '特例',
  'counterexample',
  'branch',
  'alternative',
];

const List<String> _strongBranchLabelCues = ['反例', '支路', '旁支', '分支', '另解', 'counterexample', 'branch'];

const List<String> _conclusionTitleCues = [
  '结论',
  '定理',
  '推论',
  '证毕',
  '得证',
  '综上',
  '最终答案',
  'conclusion',
  'theorem',
  'corollary',
  'q.e.d',
  'qed',
];

const List<String> _checkTitleCues = [
  '核验',
  '检验',
  '验算',
  '边界',
  '易错',
  '自检',
  '陷阱',
  '退化',
  '验证',
  'check',
  'verify',
  'boundary',
  'edge case',
  'pitfall',
];

const List<String> _definitionTitleCues = [
  '定义',
  '引理',
  '公理',
  '命题',
  '性质',
  '记号',
  '概念',
  'lemma',
  'definition',
  'axiom',
  'proposition',
];

const List<String> _premiseTitleCues = ['已知', '假设', '题设', '前提', '条件', '原题', 'given', 'assume', 'hypothesis', 'premise'];

const List<String> _derivationTitleCues = ['推导', '因此', '变形', '化简', '代入', '展开', '放缩', '证明', 'derivation', 'derive'];

const List<String> _terminalProofBodyCues = ['证毕', 'q.e.d', '∎', '命题得证', '定理得证', '综上得证', '由此得证'];

const List<String> _branchBodyCues = ['反例', '另解', '分情况讨论', 'counterexample'];

const List<String> _checkBodyCues = ['易错', '边界条件', '边界情形', '核验', '验算', '检验边界', '注意检验'];

const List<String> _definitionBodyCues = ['引理', '定义', 'definition', 'lemma'];

const List<String> _premiseBodyCues = ['已知', '假设', '题设', '不妨设'];

const List<String> _softConclusionBodyCues = ['结论', '综上', '故定理成立', '最终得'];

const Map<String, String> _latexSymbols = {
  r'\quad': '  ',
  r'\qquad': '  ',
  r'\Rightarrow': '⇒',
  r'\Leftarrow': '⇐',
  r'\Leftrightarrow': '⇔',
  r'\implies': '⇒',
  r'\iff': '⇔',
  r'\to': '→',
  r'\rightarrow': '→',
  r'\mapsto': '↦',
  r'\int': '∫',
  r'\sum': '∑',
  r'\prod': '∏',
  r'\infty': '∞',
  r'\partial': '∂',
  r'\nabla': '∇',
  r'\forall': '∀',
  r'\exists': '∃',
  r'\in': '∈',
  r'\notin': '∉',
  r'\subset': '⊂',
  r'\subseteq': '⊆',
  r'\cup': '∪',
  r'\cap': '∩',
  r'\emptyset': '∅',
  r'\leq': '≤',
  r'\le': '≤',
  r'\geq': '≥',
  r'\ge': '≥',
  r'\neq': '≠',
  r'\ne': '≠',
  r'\approx': '≈',
  r'\equiv': '≡',
  r'\pm': '±',
  r'\cdot': '·',
  r'\times': '×',
  r'\div': '÷',
  r'\alpha': 'α',
  r'\beta': 'β',
  r'\gamma': 'γ',
  r'\delta': 'δ',
  r'\Delta': 'Δ',
  r'\epsilon': 'ε',
  r'\varepsilon': 'ε',
  r'\theta': 'θ',
  r'\lambda': 'λ',
  r'\mu': 'μ',
  r'\pi': 'π',
  r'\sigma': 'σ',
  r'\Sigma': 'Σ',
  r'\phi': 'φ',
  r'\omega': 'ω',
  r'\Omega': 'Ω',
  r'\det': 'det',
  r'\lim': 'lim',
  r'\sin': 'sin',
  r'\cos': 'cos',
  r'\tan': 'tan',
  r'\ln': 'ln',
  r'\log': 'log',
  r'\exp': 'exp',
};
